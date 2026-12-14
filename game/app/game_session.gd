## Godot 4.5+ · Per-session command coordinator (dedup + revalidation + queued next-phase dispatch)
extends RefCounted

const PolicyApi = preload("res://modules/governance/policy_api.gd")
const GameQueries = preload("res://app/game_queries.gd")

const MAX_DEDUP_RECORDS: int = 256
const MAX_TRACE_ENTRIES: int = 128
const MAX_QUEUED_CHAIN: int = 16

var _state_port: Dictionary = {}
var _dedup_order: Array[String] = []
var _dedup_records: Dictionary = {}
var _queued_commands: Array[Dictionary] = []
var _is_dispatching: bool = false
var _next_auto_req_seq: int = 1
var command_trace: Array[Dictionary] = []


## Resets all session-scoped deduplication records, pending queues, and binds the active state port.
func reset(state_port: Dictionary = {}) -> void:
	_dedup_order.clear()
	_dedup_records.clear()
	_queued_commands.clear()
	command_trace.clear()
	_is_dispatching = false
	_next_auto_req_seq = 1
	_state_port = state_port


## Binds or updates the runtime state callbacks for this session without clearing dedup state.
func bind_state_port(state_port: Dictionary) -> void:
	_state_port = state_port


## Generates a unique session-scoped request id for callers that do not pass an external id.
func make_auto_request_id(prefix: String = "legacy") -> String:
	var rid := "%s:%d" % [prefix, _next_auto_req_seq]
	_next_auto_req_seq += 1
	return rid


## Returns the count of retained request deduplication entries in this session.
func get_dedup_count() -> int:
	return _dedup_records.size()


## Returns a deep-copied read-only policy snapshot from the bound session state.
func query_policy_snapshot() -> Dictionary:
	if _state_port.is_empty():
		return {}
	var get_policy: Callable = _state_port["get_policy_state"]
	var get_rank: Callable = _state_port["get_noble_rank"]
	var get_days: Callable = _state_port["get_total_days"]
	var get_res: Callable = _state_port["get_resources"]
	return GameQueries.get_policy_snapshot(
		get_policy.call() as Dictionary,
		int(get_rank.call()),
		int(get_days.call()),
		get_res.call() as Dictionary
	)


## Dispatches ChoosePolicy across preview and commit steps with per-session request deduplication.
func dispatch_choose_policy(actor: String, request_id: String, route_id: String, step: String = "commit") -> Dictionary:
	var norm_actor: String = actor.strip_edges()
	var norm_req: String = request_id.strip_edges()
	var norm_step: String = step.strip_edges().to_lower()

	if norm_actor.is_empty():
		return {"ok": false, "reason": "invalid_actor", "error": "缺少操作者"}
	if norm_step != "preview" and norm_step != "commit":
		return {"ok": false, "reason": "invalid_step", "error": "未知步骤：%s" % step}
	if _state_port.is_empty():
		return {"ok": false, "reason": "session_unbound", "error": "对局未绑定"}

	var get_policy: Callable = _state_port["get_policy_state"]
	var get_rank: Callable = _state_port["get_noble_rank"]
	var get_days: Callable = _state_port["get_total_days"]
	var get_res: Callable = _state_port["get_resources"]

	if norm_step == "preview":
		var res_dict: Dictionary = get_res.call() as Dictionary
		var prev := GameQueries.preview_choose_policy(
			get_policy.call() as Dictionary,
			route_id,
			int(get_rank.call()),
			int(get_days.call()),
			int(res_dict.get("gold", 0))
		)
		_record_trace(norm_actor, norm_req, route_id, "preview", prev)
		return prev

	if norm_req.is_empty():
		return {"ok": false, "reason": "missing_request_id", "error": "提交命令必须提供请求编号"}

	var fingerprint := "ChoosePolicy|%s|%s" % [norm_actor, route_id]
	if _dedup_records.has(norm_req):
		var rec: Dictionary = _dedup_records[norm_req]
		if str(rec.get("fingerprint", "")) != fingerprint:
			var conflict := {
				"ok": false,
				"reason": "request_id_conflict",
				"request_id": norm_req,
				"error": "请求编号冲突：相同编号不能用于不同内容",
			}
			_record_trace(norm_actor, norm_req, route_id, "conflict_rejected", conflict)
			return conflict
		var cached: Dictionary = (rec["result"] as Dictionary).duplicate(true)
		cached["deduplicated"] = true
		_record_trace(norm_actor, norm_req, route_id, "deduplicated", cached)
		return cached

	for q in _queued_commands:
		if str(q.get("request_id", "")) == norm_req:
			if str(q.get("fingerprint", "")) != fingerprint:
				var q_conflict := {
					"ok": false,
					"reason": "request_id_conflict",
					"request_id": norm_req,
					"error": "请求编号冲突：排队请求内容不一致",
				}
				_record_trace(norm_actor, norm_req, route_id, "conflict_rejected", q_conflict)
				return q_conflict
			return {"ok": true, "queued": true, "deduplicated": true, "request_id": norm_req, "route_id": route_id}

	if _is_dispatching:
		_queued_commands.append({
			"actor": norm_actor,
			"request_id": norm_req,
			"route_id": route_id,
			"fingerprint": fingerprint,
		})
		var queued_res := {
			"ok": true,
			"queued": true,
			"stage": "next_phase",
			"request_id": norm_req,
			"route_id": route_id,
		}
		_record_trace(norm_actor, norm_req, route_id, "queued_next_phase", queued_res)
		return queued_res

	_is_dispatching = true
	var primary_res: Dictionary = _execute_commit(norm_actor, norm_req, route_id, fingerprint)
	var processed_chain: int = 0
	while not _queued_commands.is_empty() and processed_chain < MAX_QUEUED_CHAIN:
		var next_cmd: Dictionary = _queued_commands.pop_front()
		processed_chain += 1
		var q_req := str(next_cmd["request_id"])
		var q_fp := str(next_cmd["fingerprint"])
		if _dedup_records.has(q_req):
			continue
		_execute_commit(str(next_cmd["actor"]), q_req, str(next_cmd["route_id"]), q_fp)
	_is_dispatching = false
	return primary_res


func _execute_commit(actor: String, request_id: String, route_id: String, fingerprint: String) -> Dictionary:
	var get_policy: Callable = _state_port["get_policy_state"]
	var get_rank: Callable = _state_port["get_noble_rank"]
	var get_days: Callable = _state_port["get_total_days"]
	var get_res: Callable = _state_port["get_resources"]
	var debit: Callable = _state_port["debit"]
	var ensure_policy_init: Callable = _state_port["ensure_policy_init"]
	var on_committed: Callable = _state_port["on_committed"]

	ensure_policy_init.call()
	var pstate: Dictionary = get_policy.call() as Dictionary
	var res_dict: Dictionary = get_res.call() as Dictionary
	var cur_gold: int = int(res_dict.get("gold", 0))

	var result: Dictionary = PolicyApi.choose(
		pstate,
		route_id,
		int(get_rank.call()),
		int(get_days.call()),
		cur_gold,
		debit
	).duplicate(true)
	result["actor"] = actor
	result["request_id"] = request_id
	result["step"] = "commit"
	result["deduplicated"] = false

	_store_dedup(request_id, fingerprint, result)
	_record_trace(actor, request_id, route_id, "committed" if bool(result.get("ok", false)) else "rejected", result)
	if bool(result.get("ok", false)) and on_committed.is_valid():
		on_committed.call(result)
	return result.duplicate(true)


func _store_dedup(request_id: String, fingerprint: String, result: Dictionary) -> void:
	if not _dedup_records.has(request_id):
		_dedup_order.append(request_id)
	_dedup_records[request_id] = {
		"fingerprint": fingerprint,
		"result": result.duplicate(true),
	}
	while _dedup_order.size() > MAX_DEDUP_RECORDS:
		var evict_id: String = _dedup_order.pop_front()
		_dedup_records.erase(evict_id)


func _record_trace(actor: String, request_id: String, route_id: String, outcome: String, res: Dictionary) -> void:
	command_trace.append({
		"actor": actor,
		"request_id": request_id,
		"route_id": route_id,
		"outcome": outcome,
		"ok": bool(res.get("ok", false)),
		"reason": str(res.get("reason", "")),
	})
	while command_trace.size() > MAX_TRACE_ENTRIES:
		command_trace.pop_front()
