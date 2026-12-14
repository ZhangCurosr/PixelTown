## Godot 4.5+ · res://tests/test_ai_contract_e2e.tscn
## Unified game AI gateway managing request IDs, session epochs, deadlines, cancellation, and late replies.
## Contains no provider HTTP protocol code; delegates execution to injected adapters/queue in later cards.
extends RefCounted

const AiRequest = preload("res://intelligence/ai_request.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")

var session_id: String = "session_1"
var world_step: int = 0
var context_version: int = 1
var prompt_version: String = "v1"
var schema_version: String = "v1"

var _next_seq: int = 1
var _active_requests: Dictionary = {} # request_id -> req dict
var _settled_requests: Dictionary = {} # request_id -> status string
var _terminal_counts: Dictionary = {"ok": 0, "fallback": 0, "cancelled": 0, "stale": 0}
var _executor: Callable = Callable()


func set_executor(exec_fn: Callable) -> void:
	_executor = exec_fn


## Records the first terminal status for a request and keeps per-status counters.
func _record_terminal(request_id: String, status: String) -> void:
	if request_id.is_empty() or _settled_requests.has(request_id):
		return
	_settled_requests[request_id] = status
	_terminal_counts[status] = int(_terminal_counts.get(status, 0)) + 1


## Returns how many requests reached each terminal status (ok/fallback/cancelled/stale).
func get_terminal_counts() -> Dictionary:
	return _terminal_counts.duplicate()


## Returns the terminal status for a request, or an empty string while it is active/unknown.
func get_request_status(request_id: String) -> String:
	return str(_settled_requests.get(request_id, ""))


func reset_session(new_session_id: String, step: int = 0, ctx_ver: int = 1) -> int:
	var cancelled_count: int = cancel_session(session_id, "session_switched")
	session_id = new_session_id if not new_session_id.is_empty() else "session_%d" % _next_seq
	world_step = step
	context_version = ctx_ver
	return cancelled_count


func advance_context(step: int, ctx_ver: int = -1) -> void:
	world_step = step
	if ctx_ver >= 0:
		context_version = ctx_ver
	else:
		context_version += 1


func _allocate_request_id() -> String:
	var rid := "ai_req_%06d" % _next_seq
	_next_seq += 1
	return rid


func _now_ms(override_ms: int) -> int:
	return override_ms if override_ms >= 0 else Time.get_ticks_msec()


## Validates, snapshots, and registers a caller request; rejects invalid calls cleanly as fallback.
func submit(caller_input: Dictionary, now_msec: int = -1) -> Dictionary:
	var req_id: String = _allocate_request_id()
	var t_ms: int = _now_ms(now_msec)
	var val: Dictionary = AiRequest.validate_caller_input(caller_input)
	if not bool(val.get("ok", false)):
		var rsn: String = str(val.get("reason", "invalid_request"))
		_record_terminal(req_id, AiResponse.STATUS_FALLBACK)
		var fb_resp: Dictionary = AiResponse.make_response(req_id, AiResponse.STATUS_FALLBACK, "", [], rsn, {"session_id": session_id})
		return {"ok": false, "request_id": req_id, "request": {}, "response": fb_resp}

	var req: Dictionary = AiRequest.build_request(caller_input, {
		"request_id": req_id,
		"session_id": session_id,
		"world_step": world_step,
		"context_version": context_version,
		"prompt_version": prompt_version,
		"schema_version": schema_version,
		"now_msec": t_ms,
	})
	_active_requests[req_id] = req
	return {"ok": true, "request_id": req_id, "request": req.duplicate(true), "response": {}}


func get_queued_request(request_id: String) -> Dictionary:
	if not _active_requests.has(request_id):
		return {}
	return (_active_requests[request_id] as Dictionary).duplicate(true)


## Marks an active request cancelled and emits a cancelled response immediately.
## Cancelling an unknown or already-settled request returns stale without creating a new terminal state.
func cancel(request_id: String, reason: String = "caller_cancelled") -> Dictionary:
	if _settled_requests.has(request_id):
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "already_settled")
	if not _active_requests.has(request_id):
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "unknown_or_evicted_request")
	var req: Dictionary = _active_requests[request_id]
	req["cancelled"] = true
	_active_requests.erase(request_id)
	_record_terminal(request_id, AiResponse.STATUS_CANCELLED)
	return AiResponse.make_response(request_id, AiResponse.STATUS_CANCELLED, "", [], reason, {"session_id": session_id})


func cancel_session(target_session_id: String = "", reason: String = "session_closed") -> int:
	var count: int = 0
	for rid_v in _active_requests.keys().duplicate():
		var rid: String = str(rid_v)
		var req: Dictionary = _active_requests[rid]
		if target_session_id.is_empty() or str(req.get("session_id", "")) == target_session_id:
			req["cancelled"] = true
			_active_requests.erase(rid)
			_record_terminal(rid, AiResponse.STATUS_CANCELLED)
			count += 1
	return count


## Resolves an asynchronous/deferred outcome while enforcing stale, duplicate, cancelled,
## session, context-version, and real-time deadline checks. Version checks are always on.
func resolve_completion(request_id: String, outcome: Dictionary, now_msec: int = -1) -> Dictionary:
	var t_ms: int = _now_ms(now_msec)
	if _settled_requests.has(request_id):
		var prev_status: String = str(_settled_requests[request_id])
		return AiResponse.make_response(
			request_id,
			AiResponse.STATUS_STALE,
			"",
			[],
			"late_or_duplicate_reply_after_%s" % prev_status,
			{"session_id": session_id}
		)
	if not _active_requests.has(request_id):
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "unknown_or_evicted_request", {"session_id": session_id})

	var req: Dictionary = _active_requests[request_id]
	_active_requests.erase(request_id)

	if bool(req.get("cancelled", false)):
		_record_terminal(request_id, AiResponse.STATUS_CANCELLED)
		return AiResponse.make_response(request_id, AiResponse.STATUS_CANCELLED, "", [], "caller_cancelled", {"session_id": session_id})

	if str(req.get("session_id", "")) != session_id:
		_record_terminal(request_id, AiResponse.STATUS_STALE)
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "session_mismatch", {"session_id": session_id})

	if int(req.get("context_version", -1)) != context_version:
		_record_terminal(request_id, AiResponse.STATUS_STALE)
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "context_version_stale", {"session_id": session_id})

	if t_ms > int(req.get("deadline_msec", 0)):
		_record_terminal(request_id, AiResponse.STATUS_STALE)
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "deadline_expired", {"session_id": session_id})

	var status_val: String = str(outcome.get("status", AiResponse.STATUS_OK))
	if not AiResponse.VALID_STATUSES.has(status_val):
		status_val = AiResponse.STATUS_FALLBACK
	_record_terminal(request_id, status_val)
	var display_text: String = str(outcome.get("text", "")) if status_val == AiResponse.STATUS_OK or status_val == AiResponse.STATUS_FALLBACK else ""
	return AiResponse.make_response(
		request_id,
		status_val,
		display_text,
		outcome.get("candidates", []) if (status_val == AiResponse.STATUS_OK or status_val == AiResponse.STATUS_FALLBACK) and outcome.get("candidates") is Array else [],
		str(outcome.get("reason", "")),
		{
			"provider_id": str(outcome.get("provider_id", "")),
			"model_id": str(outcome.get("model_id", "")),
			"elapsed_ms": maxi(0, t_ms - int(req.get("created_msec", t_ms))),
			"usage": outcome.get("usage", {"known": false}),
			"session_id": session_id,
		}
	)


## Convenience synchronous request helper when a test/caller binds an executor Callable.
func request_sync(caller_input: Dictionary, now_msec: int = -1) -> Dictionary:
	var sub: Dictionary = submit(caller_input, now_msec)
	if not bool(sub.get("ok", false)):
		return sub["response"]
	var rid: String = str(sub["request_id"])
	if not _executor.is_valid():
		return resolve_completion(rid, {"status": AiResponse.STATUS_FALLBACK, "reason": "no_executor"}, now_msec)
	var out_v: Variant = _executor.call(sub["request"])
	var out_dict: Dictionary = out_v as Dictionary if out_v is Dictionary else {"status": AiResponse.STATUS_FALLBACK, "reason": "invalid_executor_return"}
	return resolve_completion(rid, out_dict, now_msec)
