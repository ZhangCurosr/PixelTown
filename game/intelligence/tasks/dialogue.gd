## Godot 4.5+ · res://tests/test_ai_dialogue_e2e.tscn
## P0 resident free-dialogue task controller binding whitelisted 3-fact context, queue, cache,
## action guard, and grounded offline fallback with cancellation on modal close or resident switch.
extends RefCounted

const AiGateway = preload("res://intelligence/ai_gateway.gd")
const AiQueue = preload("res://intelligence/ai_queue.gd")
const AiBudget = preload("res://intelligence/ai_budget.gd")
const AiRouter = preload("res://intelligence/ai_router.gd")
const AiCache = preload("res://intelligence/ai_cache.gd")
const AiFallback = preload("res://intelligence/ai_fallback.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const CharacterContext = preload("res://intelligence/context/character_context.gd")
const ActionValidator = preload("res://intelligence/validation/action_validator.gd")

const MAX_DIALOGUE_FACTS: int = 3

var gateway: AiGateway
var queue: AiQueue
var budget: AiBudget
var router: AiRouter
var cache: AiCache
var fallback: AiFallback

var remote_enabled: bool = false
var remote_adapter: Object = null
var current_resident_id: int = 0
var _active_req_meta: Dictionary = {} # request_id -> {resident_id, context, facts_version, model_id, cb}


func _init() -> void:
	gateway = AiGateway.new()
	queue = AiQueue.new(gateway)
	budget = AiBudget.new()
	router = AiRouter.new()
	cache = AiCache.new()
	fallback = AiFallback.new()


func reset_session(new_session_id: String, step: int = 0, ctx_ver: int = 1) -> int:
	_active_req_meta.clear()
	cache.invalidate_all()
	return queue.reset_session(new_session_id, step, ctx_ver)


func set_active_resident(rid: int) -> void:
	if current_resident_id != rid:
		cancel_all("resident_switched")
		current_resident_id = rid


func cancel_all(reason: String = "modal_closed") -> void:
	for rid_v in _active_req_meta.keys().duplicate():
		var req_id: String = str(rid_v)
		_active_req_meta.erase(req_id)
		queue.cancel(req_id, reason)


func cancel_request(request_id: String, reason: String = "caller_cancelled") -> Dictionary:
	_active_req_meta.erase(request_id)
	return queue.cancel(request_id, reason)


## Extracts at most 3 grounded facts/events visible to this character.
static func pick_top_3_facts(ctx: Dictionary) -> Array[Dictionary]:
	var picked: Array[Dictionary] = []
	var evs: Variant = ctx.get("visible_events", [])
	if evs is Array:
		for e_v in evs as Array:
			if picked.size() >= MAX_DIALOGUE_FACTS:
				break
			if e_v is Dictionary:
				picked.append({
					"kind": "event",
					"source_id": str((e_v as Dictionary).get("source_id", "")),
					"source_type": str((e_v as Dictionary).get("source_type", "firsthand")),
					"summary": str((e_v as Dictionary).get("summary", "")),
				})
	var facts: Variant = ctx.get("known_facts", {})
	if facts is Dictionary:
		var fkeys: Array = (facts as Dictionary).keys()
		fkeys.sort()
		for fk in fkeys:
			if picked.size() >= MAX_DIALOGUE_FACTS:
				break
			picked.append({"kind": "fact", "key": str(fk), "value": (facts as Dictionary)[fk]})
	return picked


## Generates a resident-grounded offline reply strictly bounded by that resident's identity and known facts.
static func build_grounded_offline_reply(ctx: Dictionary, question: String) -> String:
	var ch: Dictionary = ctx.get("character", {}) if ctx.get("character") is Dictionary else {}
	var cname: String = str(ch.get("name", "镇民"))
	var jtype: String = str(ch.get("job_type", ""))
	var role_label: String = jtype if not jtype.is_empty() else "巡镇拓荒"
	var top3: Array[Dictionary] = pick_top_3_facts(ctx)

	var has_upstream_flood := false
	var fact_notes: Array[String] = []
	for item in top3:
		if str(item.get("kind", "")) == "event":
			var sum_s: String = str(item.get("summary", ""))
			fact_notes.append(sum_s)
			if sum_s.contains("上游") or sum_s.contains("涨水") or sum_s.contains("雨"):
				has_upstream_flood = true
		else:
			fact_notes.append("%s=%s" % [str(item.get("key", "")), str(item.get("value", ""))])

	if question.contains("河"):
		if has_upstream_flood:
			return "%s：我收到「%s」的消息才赶去河边查看；下游情况还没亲眼见过，得走到桥边核实后才敢下结论。" % [
				cname,
				"；".join(fact_notes),
			]
		return "%s：我平时主要忙「%s」，并没有收到上游涨水消息，也没见过下游桥况，只在附近照常走动。" % [
			cname,
			role_label,
		]

	if fact_notes.is_empty():
		return "%s（%s）：目前手头照常运转，还没有新的公开消息。" % [cname, role_label]
	return "%s（%s）：眼下只知这几件确切事——%s。" % [cname, role_label, "；".join(fact_notes)]


## Starts a non-blocking interactive dialogue request; supports deferred remote completion or instant offline fallback.
func ask_async(
	resident_id: int,
	question: String,
	snapshot: Dictionary,
	on_done: Callable = Callable(),
	now_msec: int = -1,
	defer_remote: bool = false
) -> Dictionary:
	current_resident_id = resident_id
	var ctx_res: Dictionary = CharacterContext.build_character_context(
		resident_id,
		snapshot,
		"character_dialogue",
		{"message": question}
	)
	if not bool(ctx_res.get("ok", false)):
		var fb_bad: Dictionary = AiResponse.make_response("", AiResponse.STATUS_FALLBACK, "", [], str(ctx_res.get("reason", "invalid_character")))
		if on_done.is_valid():
			on_done.call(fb_bad)
		return fb_bad

	var ctx: Dictionary = ctx_res["context"]
	var top3: Array[Dictionary] = pick_top_3_facts(ctx)
	ctx["top3_facts"] = top3
	var facts_ver: String = str(ctx_res["facts_version"])

	var caller_in: Dictionary = {
		"task": "character_dialogue",
		"character_id": resident_id,
		"priority": "interactive",
		"message": question,
		"input": {"facts_count": top3.size(), "facts_version": facts_ver},
		"strict_context": true,
	}
	var enq: Dictionary = queue.enqueue(caller_in, Callable(), now_msec)
	if not bool(enq.get("ok", false)):
		var r_err: Dictionary = enq.get("response", {})
		if on_done.is_valid():
			on_done.call(r_err)
		return r_err

	var req: Dictionary = enq["request"]
	var req_id: String = str(req["request_id"])

	# Determine remote eligibility
	var model_id: String = "local-rules-v1"
	var use_remote: bool = remote_enabled and remote_adapter != null
	if use_remote:
		var sel: Dictionary = router.select_model({"require_structured": false}, true, now_msec)
		if bool(sel.get("ok", false)):
			model_id = str(sel.get("model_id", model_id))
		elif remote_adapter.has_method("get_capabilities"):
			var caps: Dictionary = remote_adapter.call("get_capabilities")
			if not bool(caps.get("has_credentials", false)):
				use_remote = false
			else:
				model_id = str(caps.get("model_id", model_id))

		var b_chk: Dictionary = budget.can_consume("character_dialogue", now_msec)
		if not bool(b_chk.get("ok", false)):
			use_remote = false

	# Cache lookup only when remote mode active
	if use_remote:
		var cached: Dictionary = cache.lookup(req, facts_ver, model_id)
		if bool(cached.get("hit", false)):
			var c_resp: Dictionary = queue.complete_in_flight(req_id, {
				"status": AiResponse.STATUS_OK,
				"text": str(cached["response"]["text"]),
				"provider_id": "cache",
				"model_id": model_id,
			}, now_msec)
			c_resp["cached_hit"] = true
			if on_done.is_valid():
				on_done.call(c_resp)
			return c_resp

	_active_req_meta[req_id] = {
		"resident_id": resident_id,
		"context": ctx,
		"facts_version": facts_ver,
		"model_id": model_id,
		"question": question,
		"cb": on_done,
		"created_msec": int(req.get("created_msec", 0)),
	}

	if not use_remote:
		return _settle_offline(req_id, req, "remote_disabled_or_offline", now_msec)

	if defer_remote:
		return {"request_id": req_id, "status": "pending", "resident_id": resident_id, "top3_facts": top3}

	return dispatch_remote_now(req_id, now_msec)


func dispatch_remote_now(request_id: String, now_msec: int = -1) -> Dictionary:
	if not _active_req_meta.has(request_id):
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "cancelled_or_missing")
	var meta: Dictionary = _active_req_meta[request_id]
	var ctx: Dictionary = meta["context"]
	var req_snap: Dictionary = queue.gateway.get_queued_request(request_id)
	if req_snap.is_empty():
		_active_req_meta.erase(request_id)
		return AiResponse.make_response(request_id, AiResponse.STATUS_STALE, "", [], "not_active")

	budget.record_attempt("character_dialogue", now_msec)
	var min_ctx: Dictionary = {
		"request_id": request_id,
		"message": str(meta["question"]),
		"system_prompt": "你是%s，只根据这三条可见事实作答：%s" % [
			str((ctx.get("character", {}) as Dictionary).get("name", "镇民")),
			JSON.stringify(ctx.get("top3_facts", [])),
		],
		"require_structured": false,
	}
	var p_res: Dictionary = remote_adapter.call("invoke", min_ctx)
	return complete_remote_reply(request_id, p_res, now_msec)


func complete_remote_reply(request_id: String, p_res: Dictionary, now_msec: int = -1) -> Dictionary:
	if not _active_req_meta.has(request_id):
		return queue.complete_in_flight(request_id, {}, now_msec)
	var meta: Dictionary = _active_req_meta[request_id]
	_active_req_meta.erase(request_id)
	var rid: int = int(meta["resident_id"])
	var cb: Callable = meta.get("cb", Callable())

	if rid != current_resident_id:
		var stale_r: Dictionary = queue.cancel(request_id, "resident_switched_before_reply", now_msec)
		return stale_r

	if not bool(p_res.get("ok", false)):
		return _finish_with_offline(request_id, meta, str(p_res.get("error_type", "provider_error")), now_msec)

	var text: String = str(p_res.get("text", "")).strip_edges()
	# Reject embedded action JSON inside dialogue cleanly (zero side effects)
	if text.begins_with("{") and text.contains('"action"'):
		var v_chk := ActionValidator.validate_proposal({"request_id": request_id, "task": "character_dialogue", "character_id": rid}, text, meta["context"], {})
		if not bool(v_chk.get("ok", false)):
			return _finish_with_offline(request_id, meta, str(v_chk.get("reason", "dialogue_action_rejected")), now_msec)

	var resp: Dictionary = queue.complete_in_flight(request_id, {
		"status": AiResponse.STATUS_OK,
		"text": text,
		"provider_id": str(p_res.get("provider_id", "remote")),
		"model_id": str(p_res.get("model_id", meta["model_id"])),
		"usage": p_res.get("usage", {"known": false}),
	}, now_msec)
	resp["resident_id"] = rid
	resp["top3_facts"] = (meta["context"] as Dictionary).get("top3_facts", [])
	if str(resp.get("status", "")) == AiResponse.STATUS_OK:
		var q_req := {"session_id": queue.gateway.session_id, "character_id": rid, "task": "character_dialogue", "prompt_version": "v1", "schema_version": "v1", "message": meta["question"]}
		cache.put(q_req, str(meta["facts_version"]), str(meta["model_id"]), resp)
		if cb.is_valid():
			cb.call(resp)
	return resp


func _settle_offline(request_id: String, req: Dictionary, reason: String, now_msec: int) -> Dictionary:
	var meta: Dictionary = _active_req_meta.get(request_id, {})
	_active_req_meta.erase(request_id)
	return _finish_with_offline(request_id, meta, reason, now_msec, req)


func _finish_with_offline(request_id: String, meta: Dictionary, reason: String, now_msec: int, req_override: Dictionary = {}) -> Dictionary:
	var ctx: Dictionary = meta.get("context", {}) if meta.get("context") is Dictionary else {}
	var question: String = str(meta.get("question", ""))
	var rid: int = int(meta.get("resident_id", 0))
	var cb: Callable = meta.get("cb", Callable())
	var line: String = build_grounded_offline_reply(ctx, question)
	var req_obj: Dictionary = req_override if not req_override.is_empty() else {"request_id": request_id, "task": "character_dialogue"}
	var fb_res: Dictionary = fallback.handle_fallback(req_obj, reason, ctx)
	fb_res["text"] = line
	var settled: Dictionary = queue.complete_in_flight(request_id, {
		"status": AiResponse.STATUS_FALLBACK,
		"text": line,
		"reason": reason,
		"provider_id": "offline",
		"model_id": "local-rules-v1",
		"usage": fb_res.get("usage", {"known": false}),
	}, now_msec)
	settled["resident_id"] = rid
	settled["top3_facts"] = ctx.get("top3_facts", [])
	if str(settled.get("status", "")) == AiResponse.STATUS_FALLBACK and cb.is_valid():
		cb.call(settled)
	return settled
