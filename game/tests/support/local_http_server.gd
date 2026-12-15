## Godot 4.8 test support. Local loopback HTTP server with controlled responses.
## Does: accept one request at a time and reply with a fixed status/body after an optional delay.
## Does not: touch external networks, log request bodies, or write files.
## Usage:
##   var server := LocalHttpServer.new()
##   add_child(server)
##   var port := server.start(fixture_text, 200, 0)
extends Node

var port: int = -1
var requests_received: int = 0

var _server: TCPServer
var _peer: StreamPeerTCP
var _request_bytes: PackedByteArray = PackedByteArray()
var _headers_done: bool = false
var _content_length: int = 0
var _body: String = ""
var _status: int = 200
var _delay_msec: int = 0
var _ready_at_msec: int = 0
var _response_sent: bool = false


func start(p_body: String, p_status: int = 200, p_delay_msec: int = 0) -> int:
	stop()
	_body = p_body
	_status = p_status
	_delay_msec = maxi(0, p_delay_msec)
	requests_received = 0
	_response_sent = false
	_headers_done = false
	_request_bytes = PackedByteArray()
	_content_length = 0
	_server = TCPServer.new()
	var err: Error = _server.listen(0, "127.0.0.1")
	if err != OK:
		port = -1
		return -1
	port = _server.get_local_port()
	set_process(true)
	return port


func stop() -> void:
	set_process(false)
	if _peer != null:
		_peer.disconnect_from_host()
		_peer = null
	if _server != null:
		_server.stop()
		_server = null
	port = -1


func _process(_delta: float) -> void:
	if _server == null:
		return
	if _peer == null:
		if _server.is_connection_available():
			_peer = _server.take_connection()
			_request_bytes = PackedByteArray()
			_headers_done = false
			_content_length = 0
			_response_sent = false
		return
	_peer.poll()
	var status: int = _peer.get_status()
	if status != StreamPeerTCP.STATUS_CONNECTED:
		_peer = null
		return
	var available: int = _peer.get_available_bytes()
	if available > 0:
		var chunk: Array = _peer.get_data(available)
		if int(chunk[0]) == OK:
			_request_bytes.append_array(chunk[1])
	_parse_headers_if_needed()
	if not _headers_done or _response_sent:
		return
	if _request_bytes.size() < _body_start() + _content_length:
		return
	if _ready_at_msec == 0:
		_ready_at_msec = Time.get_ticks_msec() + _delay_msec
	if Time.get_ticks_msec() < _ready_at_msec:
		return
	_send_response()


func _parse_headers_if_needed() -> void:
	if _headers_done:
		return
	var header_end: int = _header_end_index()
	if header_end < 0:
		return
	_headers_done = true
	requests_received += 1
	_ready_at_msec = 0
	var header_text: String = _request_bytes.slice(0, header_end - 4).get_string_from_utf8()
	for line in header_text.split("\r\n"):
		if line.to_lower().begins_with("content-length:"):
			_content_length = int(line.split(":", true, 1)[1].strip_edges())


func _body_start() -> int:
	return _header_end_index()


func _header_end_index() -> int:
	for i in range(_request_bytes.size() - 3):
		if _request_bytes[i] == 13 and _request_bytes[i + 1] == 10 and _request_bytes[i + 2] == 13 and _request_bytes[i + 3] == 10:
			return i + 4
	return -1


func _send_response() -> void:
	_response_sent = true
	var body_bytes: PackedByteArray = _body.to_utf8_buffer()
	var head: String = "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [
		_status,
		"OK" if _status == 200 else "Error",
		body_bytes.size(),
	]
	var response: PackedByteArray = head.to_utf8_buffer()
	response.append_array(body_bytes)
	_peer.put_data(response)
	_peer.disconnect_from_host()
	_peer = null
