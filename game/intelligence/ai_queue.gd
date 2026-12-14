## Godot 4.5+ · res://tests/test_ai_queue_e2e.tscn
## Non-blocking priority AI queue (P0..P5), interactive slot reservation, 12s deadline sweep, and dedup.
## Never blocks main loop or _process; delegates execution via non-blocking kick-off callable.
extends RefCounted

const AiGateway = preload("res://intelligence/ai_gateway.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")

const MAX_CONCURRENCY: int = 2
const INTERACTIVE_RESERVED_SLOTS: int = 1
const INTERACTIVE_PRIORITY_CUTOFF: int = 1 # P0, P1 can use reserved slot; P2..P5 cannot

var gateway: AiGateway
var _pending: Array[Dictionary] = [] # {"req": Dictionary, "cb": Callable}
var _in_flight: Dictionary = {} # request_id -> {"req": Dictionary, "cb": Callable, "started_msec": int}
var _starter: Callable = Callable()

var peak_concurrency: int = 0
var peak_background_concurrency: int = 0
var dispatch_order: Array[String] = []


func _init(p_gateway: AiGateway = null, p_starter: Callable = Callable()) -> void:
	gateway = p_gateway if p_gateway != null else AiGateway.new()
	_starter = p_starter


func set_starter(fn: Callable) -> void:
	_starter = fn


func _now_ms(override_ms: int) -> int:
	return override_ms if override_ms >= 0 else Time.get_ticks_msec()


## Enqueues a request in priority order (P0..P5) and immediately pumps eligible slots without blocking.
func enqueue(caller_input: Dictionary, on_done: Callable = Callable(), now_msec: int = -1) -> Dictionary:
	var t_ms: int = _now_ms(now_msec)
	var sub: Dictionary = gateway.submit(caller_input, t_ms)
	if not bool(sub.get("ok", false)):
		var fb_resp: Dictionary = sub.get("response", {})
		if on_done.is_valid():
			on_done.call(fb_resp)
		return {"ok": false, "request_id": str(sub.get("request_id", "")), "response": fb_resp}

	var req: Dictionary = sub["request"]
	var entry: Dictionary = {"req": req, "cb": on_done}
	_insert_sorted(entry)
	pump(t_ms)
	return {"ok": true, "request_id": str(sub["request_id"]), "request": req.duplicate(true)}


func _insert_sorted(entry: Dictionary) -> void:
	var prio: int = int((entry["req"] as Dictionary).get("priority", 3))
	var idx: int = _pending.size()
	for i in range(_pending.size()):
		var cur_p: int = int((_pending[i]["req"] as Dictionary).get("priority", 3))
		if prio < cur_p:
			idx = i
			break
	_pending.insert(idx, entry)


## Sweeps timed-out pending/in-flight items and dispatches highest-priority work respecting reserved slot.
func pump(now_msec: int = -1) -> Array[Dictionary]:
	var t_ms: int = _now_ms(now_msec)
	var dispatched: Array[Dictionary] = []

	# 1. Sweep expired in-flight tasks first to free slots
	for rid_v in _in_flight.keys().duplicate():
		var rid: String = str(rid_v)
		var slot: Dictionary = _in_flight[rid]
		var req: Dictionary = slot["req"]
		if t_ms > int(req.get("deadline_msec", 0)):
			_in_flight.erase(rid)
			var stale_resp: Dictionary = gateway.resolve_completion(rid, {}, t_ms)
			var cb: Callable = slot.get("cb", Callable())
			if cb.is_valid():
				cb.call(stale_resp)

	# 2. Sweep expired pending tasks
	for i in range(_pending.size() - 1, -1, -1):
		var p_req: Dictionary = _pending[i]["req"]
		if t_ms > int(p_req.get("deadline_msec", 0)):
			var exp_entry: Dictionary = _pending[i]
			_pending.remove_at(i)
			var exp_rid: String = str(p_req.get("request_id", ""))
			var exp_resp: Dictionary = gateway.resolve_completion(exp_rid, {}, t_ms)
			var exp_cb: Callable = exp_entry.get("cb", Callable())
			if exp_cb.is_valid():
				exp_cb.call(exp_resp)

	# 3. Dispatch eligible tasks while keeping interactive slot reserved from background tasks
	var bg_limit: int = maxi(1, MAX_CONCURRENCY - INTERACTIVE_RESERVED_SLOTS)
	var idx: int = 0
	while idx < _pending.size() and _in_flight.size() < MAX_CONCURRENCY:
		var cand: Dictionary = _pending[idx]
		var c_req: Dictionary = cand["req"]
		var rid: String = str(c_req["request_id"])
		# A request may have been settled through the gateway directly while it sat in this queue.
		if gateway.get_queued_request(rid).is_empty():
			_pending.remove_at(idx)
			continue
		var prio: int = int(c_req.get("priority", 3))
		var bg_running: int = 0
		for fl_v in _in_flight.values():
			if int(((fl_v as Dictionary)["req"] as Dictionary).get("priority", 3)) > INTERACTIVE_PRIORITY_CUTOFF:
				bg_running += 1
		if prio > INTERACTIVE_PRIORITY_CUTOFF and bg_running >= bg_limit:
			idx += 1
			continue

		_pending.remove_at(idx)
		_in_flight[rid] = {"req": c_req, "cb": cand["cb"], "started_msec": t_ms}
		peak_concurrency = maxi(peak_concurrency, _in_flight.size())
		var now_bg: int = 0
		for fl_v2 in _in_flight.values():
			if int(((fl_v2 as Dictionary)["req"] as Dictionary).get("priority", 3)) > INTERACTIVE_PRIORITY_CUTOFF:
				now_bg += 1
		peak_background_concurrency = maxi(peak_background_concurrency, now_bg)
		dispatch_order.append(rid)
		dispatched.append(c_req.duplicate(true))
		if _starter.is_valid():
			_starter.call(c_req.duplicate(true))

	return dispatched


## Settles an in-flight request once, ignoring late duplicate completions cleanly, and refills slots.
func complete_in_flight(request_id: String, raw_outcome: Dictionary, now_msec: int = -1) -> Dictionary:
	var t_ms: int = _now_ms(now_msec)
	var had_slot: bool = _in_flight.has(request_id)
	var cb: Callable = Callable()
	if had_slot:
		cb = (_in_flight[request_id] as Dictionary).get("cb", Callable())
		_in_flight.erase(request_id)
	else:
		for i in range(_pending.size()):
			if str((_pending[i]["req"] as Dictionary).get("request_id", "")) == request_id:
				cb = _pending[i].get("cb", Callable())
				_pending.remove_at(i)
				break

	var resp: Dictionary = gateway.resolve_completion(request_id, raw_outcome, t_ms)
	if str(resp.get("status", "")) != AiResponse.STATUS_STALE and cb.is_valid():
		cb.call(resp)
	pump(t_ms)
	return resp


## Cancels an active/pending request cleanly. By default the UI callback is dropped so closing a
## dialog never reopens it; pass notify_caller=true when a caller needs exactly one cancelled result.
func cancel(request_id: String, reason: String = "modal_closed", now_msec: int = -1, notify_caller: bool = false) -> Dictionary:
	var cb: Callable = Callable()
	if _in_flight.has(request_id):
		cb = (_in_flight[request_id] as Dictionary).get("cb", Callable())
	_in_flight.erase(request_id)
	for i in range(_pending.size() - 1, -1, -1):
		if str((_pending[i]["req"] as Dictionary).get("request_id", "")) == request_id:
			if not cb.is_valid():
				cb = _pending[i].get("cb", Callable())
			_pending.remove_at(i)
	var resp: Dictionary = gateway.cancel(request_id, reason)
	if notify_caller and cb.is_valid() and str(resp.get("status", "")) == AiResponse.STATUS_CANCELLED:
		cb.call(resp)
	pump(now_msec)
	return resp


## Drives deadline sweeps and eligible dispatches from the caller's timer/_process tick.
## It never waits for a network reply and can safely be called every frame.
func tick(now_msec: int = -1) -> Array[Dictionary]:
	return pump(now_msec)


## True while a request is queued or in flight in this queue.
func is_active_request(request_id: String) -> bool:
	if _in_flight.has(request_id):
		return true
	for entry in _pending:
		if str((entry["req"] as Dictionary).get("request_id", "")) == request_id:
			return true
	return false


func get_terminal_counts() -> Dictionary:
	return gateway.get_terminal_counts()


## Switches session/save: cancels all queued/in-flight work and guarantees late replies resolve stale.
func reset_session(new_session_id: String, step: int = 0, ctx_ver: int = 1) -> int:
	var dropped: int = _pending.size() + _in_flight.size()
	_pending.clear()
	_in_flight.clear()
	gateway.reset_session(new_session_id, step, ctx_ver)
	return dropped


func get_metrics() -> Dictionary:
	return {
		"pending_count": _pending.size(),
		"in_flight_count": _in_flight.size(),
		"peak_concurrency": peak_concurrency,
		"peak_background_concurrency": peak_background_concurrency,
		"dispatch_order": dispatch_order.duplicate(),
	}
