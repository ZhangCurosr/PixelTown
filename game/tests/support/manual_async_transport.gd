## Godot 4.8 test support. Manual async transport that never touches the network.
## The test decides when each request completes, so cancellation can be asserted exactly.
extends RefCounted

var sent: Array[Dictionary] = []
var cancelled: Array[String] = []
var _pending: Dictionary = {} # request_id -> Callable


func send(request_id: String, spec: Dictionary, on_done: Callable) -> Dictionary:
	sent.append({"request_id": request_id, "spec": spec.duplicate(true)})
	_pending[request_id] = on_done
	return {"ok": true, "request_id": request_id, "kind": "manual"}


func cancel(request_id: String) -> bool:
	cancelled.append(request_id)
	_pending.erase(request_id)
	return true


func cancel_all() -> int:
	for id_v in _pending.keys():
		cancelled.append(str(id_v))
	var count: int = _pending.size()
	_pending.clear()
	return count


func complete(request_id: String, raw: Dictionary) -> bool:
	if not _pending.has(request_id):
		return false
	var on_done: Callable = _pending[request_id]
	_pending.erase(request_id)
	if on_done.is_valid():
		on_done.call(raw)
	return true


func pending_count() -> int:
	return _pending.size()
