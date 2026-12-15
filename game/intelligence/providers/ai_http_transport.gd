## Godot 4.5+ · res://tests/test_ai_provider_e2e.tscn
## Asynchronous, cancellable HTTP transport for AI provider requests.
## Runtime: Godot 4.8, no external packages.
## Does: turn a provider request spec into one HTTP POST, report the raw result through a
## callback on the main thread, and cancel the underlying HTTPRequest on demand.
## Does not: log headers, bodies, URLs containing secrets, or store credentials.
## Reads: injected request spec only. Writes: child HTTPRequest nodes on the host scene.
## Usage:
##   var transport := AiHttpTransport.new(self, {"timeout_seconds": 12})
##   transport.send("req_1", spec, func(raw: Dictionary) -> void: ...)
##   transport.cancel("req_1")
extends RefCounted

const MAX_BODY_BYTES: int = 1048576
const DEFAULT_TIMEOUT_SECONDS: float = 12.0

var _host: Node
var _default_timeout_seconds: float = DEFAULT_TIMEOUT_SECONDS
var _requests: Dictionary = {} # request_id -> {http, on_done, started_usec}
var _local_sender: Callable = Callable()
var _local_pending: Dictionary = {} # request_id -> {spec, on_done}


## host must be inside the scene tree for real HTTP. A test may inject a local sender instead.
func _init(host: Node = null, opts: Dictionary = {}) -> void:
	_host = host
	_default_timeout_seconds = clampf(float(opts.get("timeout_seconds", DEFAULT_TIMEOUT_SECONDS)), 1.0, 60.0)


## Test hook: replaces the network with a controlled in-process response.
## The sender receives {request_id, url, headers, body} and returns raw result dictionaries.
func set_local_sender(sender: Callable) -> void:
	_local_sender = sender


func has_local_sender() -> bool:
	return _local_sender.is_valid()


## Starts one request. Returns {ok, request_id} or {ok:false, reason}.
## The callback receives one raw result:
##   {status_code, body, elapsed_ms, timed_out, transport_error}
func send(request_id: String, spec: Dictionary, on_done: Callable) -> Dictionary:
	if request_id.strip_edges().is_empty():
		return {"ok": false, "reason": "missing_request_id"}
	if _requests.has(request_id):
		return {"ok": false, "reason": "duplicate_request_id"}
	var url: String = str(spec.get("url", "")).strip_edges()
	var url_check: Dictionary = _validate_url(url)
	if not bool(url_check.get("ok", false)):
		return {"ok": false, "reason": str(url_check.get("reason", "invalid_url"))}

	var headers: PackedStringArray = PackedStringArray()
	var raw_headers: Variant = spec.get("headers", [])
	if raw_headers is Array:
		for header_v in raw_headers as Array:
			var header: String = str(header_v).strip_edges()
			if not header.is_empty():
				headers.append(header)

	var body: String = ""
	var raw_body: Variant = spec.get("body", {})
	if raw_body is Dictionary:
		body = JSON.stringify(raw_body)
	elif raw_body is String:
		body = raw_body as String
	if body.to_utf8_buffer().size() > MAX_BODY_BYTES:
		return {"ok": false, "reason": "request_body_too_large"}

	var timeout_seconds: float = clampf(float(spec.get("timeout_seconds", _default_timeout_seconds)), 1.0, 60.0)
	if _local_sender.is_valid():
		_local_pending[request_id] = {"spec": spec.duplicate(true), "on_done": on_done}
		var local_raw: Variant = _local_sender.call({
			"request_id": request_id,
			"url": url,
			"headers": headers,
			"body": body,
		})
		var local_result: Dictionary = local_raw if local_raw is Dictionary else {"transport_error": "invalid_local_sender_result"}
		call_deferred("_finish_local", request_id, local_result)
		return {"ok": true, "request_id": request_id, "kind": "local"}

	if _host == null or not _host.is_inside_tree():
		return {"ok": false, "reason": "http_host_unavailable"}

	var http := HTTPRequest.new()
	http.timeout = timeout_seconds
	http.body_size_limit = MAX_BODY_BYTES
	http.max_redirects = 0
	# Threaded mode makes HTTPRequest.cancel_request() wait for the worker on the main
	# thread; the polling mode cancels immediately and keeps the frame responsive.
	http.use_threads = false
	_host.add_child(http)
	http.request_completed.connect(_on_http_completed.bind(request_id))
	var err: Error = http.request(url, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		http.queue_free()
		return {"ok": false, "reason": "http_start_failed_%d" % int(err)}

	_requests[request_id] = {
		"http": http,
		"on_done": on_done,
		"started_usec": Time.get_ticks_usec(),
	}
	return {"ok": true, "request_id": request_id, "kind": "http"}


## Cancels exactly one request. The callback is never called after cancellation.
func cancel(request_id: String) -> bool:
	if _local_pending.has(request_id):
		_local_pending.erase(request_id)
		return true
	if not _requests.has(request_id):
		return false
	var entry: Dictionary = _requests[request_id]
	_requests.erase(request_id)
	var http_v: Variant = entry.get("http")
	if http_v is HTTPRequest and is_instance_valid(http_v):
		var http: HTTPRequest = http_v as HTTPRequest
		http.cancel_request()
		http.queue_free()
	return true


func cancel_all() -> int:
	var ids: Array = _local_pending.keys()
	ids.append_array(_requests.keys())
	for id_v in ids:
		cancel(str(id_v))
	return ids.size()


func get_in_flight_count() -> int:
	return _requests.size() + _local_pending.size()


func _finish_local(request_id: String, raw: Dictionary) -> void:
	if not _local_pending.has(request_id):
		return
	var entry: Dictionary = _local_pending[request_id]
	_local_pending.erase(request_id)
	var on_done: Callable = entry.get("on_done", Callable())
	if on_done.is_valid():
		on_done.call(raw)


func _on_http_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray,
	request_id: String
) -> void:
	if not _requests.has(request_id):
		return
	var entry: Dictionary = _requests[request_id]
	_requests.erase(request_id)
	var http_v: Variant = entry.get("http")
	if http_v is HTTPRequest and is_instance_valid(http_v):
		(http_v as HTTPRequest).queue_free()

	var elapsed_ms: int = int((Time.get_ticks_usec() - int(entry.get("started_usec", Time.get_ticks_usec()))) / 1000)
	var raw: Dictionary = {
		"status_code": response_code,
		"body": body.get_string_from_utf8(),
		"elapsed_ms": maxi(0, elapsed_ms),
		"timed_out": result == HTTPRequest.RESULT_TIMEOUT,
		"transport_error": "",
	}
	if result == HTTPRequest.RESULT_TIMEOUT:
		raw["transport_error"] = "timeout"
	elif result != HTTPRequest.RESULT_SUCCESS:
		raw["transport_error"] = "http_result_%d" % result
		raw["status_code"] = 0
		raw["body"] = ""

	var on_done: Callable = entry.get("on_done", Callable())
	if on_done.is_valid():
		on_done.call(raw)


## Only https is allowed by default. Plain http is limited to loopback for local tests.
static func _validate_url(url: String) -> Dictionary:
	var lower: String = url.to_lower()
	if lower.begins_with("https://"):
		return {"ok": true, "reason": ""}
	if lower.begins_with("http://127.0.0.1:") or lower.begins_with("http://localhost:") or lower.begins_with("http://[::1]:"):
		return {"ok": true, "reason": ""}
	return {"ok": false, "reason": "insecure_or_invalid_url_blocked"}
