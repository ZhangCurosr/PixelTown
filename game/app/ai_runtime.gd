## Godot 4.5+ · res://tests/test_ai_settings_e2e.tscn
## Device settings -> dialogue AI runtime.
## Runtime: Godot 4.8, no external packages.
## Does: read the device AI config before a dialogue question, enforce consent, model
## authorization, known-zero price, credentials, feature toggle and real-clock quota, and
## install a cancellable asynchronous provider adapter. Defaults to offline on every failure.
## Does not: store or log credentials, send whole saves, or perform network I/O at load time.
## Reads: user://ai_config.json (or the settings modal path), OPENCODE_API_KEY presence.
## Writes: only in-memory adapter state on the dialogue task.
## Usage:
##   AiRuntime.configure_dialogue(self, pastoral_modal.dialogue_task)
## Dialogue dispatch contract:
##   if remote_adapter != null and remote_adapter.has_method("invoke_async"):
##       remote_adapter.invoke_async(minimal_ctx, func(p_res): complete_remote_reply(id, p_res))
extends RefCounted

const AiSettings = preload("res://intelligence/ai_settings.gd")
const AiConfigStore = preload("res://app/ai_config_store.gd")
const AiBudget = preload("res://intelligence/ai_budget.gd")
const AiCache = preload("res://intelligence/ai_cache.gd")
const OpenCodeProvider = preload("res://intelligence/providers/opencode_provider.gd")
const AiHttpTransport = preload("res://intelligence/providers/ai_http_transport.gd")

const PROBE_SYSTEM_PROMPT: String = "这是连通性探针。只回复 OK，不要复述或索取任何私人数据。"


## Tracks the last quota reservation made by dialogue so a failed reservation can never
## silently turn into a sent request.
class BudgetGuard extends AiBudget:
	var last_record: Dictionary = {}
	var record_seq: int = 0
	var _consumed_seq: int = 0


	func record_attempt(task: String, now_msec: int = -1, override_task_cap: bool = false) -> Dictionary:
		var res: Dictionary = super.record_attempt(task, now_msec, override_task_cap)
		last_record = res.duplicate(true)
		record_seq += 1
		return res


	## Reuses dialogue's just-made reservation; consumes one itself if dialogue did not.
	func guard_dispatch(task: String, now_msec: int = -1) -> Dictionary:
		if record_seq > _consumed_seq:
			_consumed_seq = record_seq
			return last_record.duplicate(true)
		var res: Dictionary = record_attempt(task, now_msec)
		# This reservation belongs to this dispatch. Mark the sequence consumed so a
		# second direct call cannot reuse the same successful record as free quota.
		_consumed_seq = record_seq
		return res


## Normalizes cache request fields so lookups and puts built from different snapshots
## of the same question share one key. Facts version, character, task and model remain.
class CacheGuard extends AiCache:
	static func normalize_request(req: Dictionary) -> Dictionary:
		return {
			"session_id": str(req.get("session_id", "")),
			"character_id": int(req.get("character_id", 0)),
			"task": str(req.get("task", "")),
			"prompt_version": str(req.get("prompt_version", "v1")),
			"schema_version": str(req.get("schema_version", "v1")),
			"message": str(req.get("message", "")),
		}


	func put(req: Dictionary, facts_version: String, model_id: String, response: Dictionary) -> String:
		return super.put(normalize_request(req), facts_version, model_id, response)


	func lookup(req: Dictionary, facts_version: String, model_id: String) -> Dictionary:
		return super.lookup(normalize_request(req), facts_version, model_id)


## Async provider wrapper. Guarantees: no blocking invoke, one callback per uncancelled
## request, quota re-check immediately before send, and no callback after cancellation.
class RemoteAdapter extends RefCounted:
	var provider_id: String
	var model_id: String
	var pricing_status: String

	var _provider: Object
	var _budget_guard: BudgetGuard
	var _router: Object
	var _cancelled: Dictionary = {}
	var _in_flight: Dictionary = {}
	var _revoked: bool = false


	func _init(
		p_provider: Object,
		p_budget_guard: BudgetGuard,
		p_router: Object,
		p_provider_id: String,
		p_model_id: String,
		p_pricing_status: String
	) -> void:
		_provider = p_provider
		_budget_guard = p_budget_guard
		_router = p_router
		provider_id = p_provider_id
		model_id = p_model_id
		pricing_status = p_pricing_status


	func get_capabilities() -> Dictionary:
		var caps: Dictionary = _provider.call("get_capabilities")
		caps["authorized"] = not _revoked
		caps["free_price_verified"] = pricing_status == "catalog_zero_unverified"
		caps["pricing_status"] = pricing_status
		return caps


	func check_local_environment() -> Dictionary:
		return _provider.call("check_local_environment")


	## The old synchronous path must never block or fake a reply.
	func invoke(_minimal_ctx: Dictionary) -> Dictionary:
		return _failure("async_required", "caller_must_use_invoke_async")


	func invoke_async(minimal_ctx: Dictionary, done: Callable) -> void:
		var req_id: String = str(minimal_ctx.get("request_id", "")).strip_edges()
		if req_id.is_empty():
			_defer_failure("", done, "bad_response", "missing_request_id")
			return
		if _cancelled.has(req_id) or _revoked:
			return
		var gate: Dictionary = _dispatch_gate()
		if not bool(gate.get("ok", false)):
			_defer_failure(req_id, done, str(gate.get("error_type", "service_unavailable")), str(gate.get("reason", "policy_blocked")))
			return

		_in_flight[req_id] = true
		var cb := func(p_res_v: Variant) -> void:
			_in_flight.erase(req_id)
			if _cancelled.has(req_id) or _revoked:
				return
			var p_res: Dictionary = p_res_v as Dictionary if p_res_v is Dictionary else _failure("bad_response", "invalid_provider_result")
			if str(p_res.get("error_type", "")) == "rate_limit" and _router != null and _router.has_method("mark_rate_limited"):
				_router.call("mark_rate_limited", provider_id, model_id, Time.get_ticks_msec())
			if done.is_valid():
				done.call(p_res)
		_provider.call("invoke_async", minimal_ctx, cb)


	func cancel_request(request_id: String) -> void:
		if request_id.is_empty():
			return
		_cancelled[request_id] = true
		_in_flight.erase(request_id)
		_provider.call("cancel_request", request_id)


	func cancel_all() -> int:
		var ids: Array = _in_flight.keys()
		for id_v in ids:
			cancel_request(str(id_v))
		return ids.size()


	func revoke() -> void:
		_revoked = true
		cancel_all()


	func is_revoked() -> bool:
		return _revoked


	func get_in_flight_count() -> int:
		return _in_flight.size()


	func _dispatch_gate() -> Dictionary:
		if _revoked:
			return {"ok": false, "error_type": "service_unavailable", "reason": "auth_revoked"}
		var caps: Dictionary = _provider.call("get_capabilities")
		if not bool(caps.get("has_credentials", false)):
			return {"ok": false, "error_type": "auth_error", "reason": "missing_credentials"}
		if _budget_guard != null:
			var quota: Dictionary = _budget_guard.guard_dispatch("character_dialogue", Time.get_ticks_msec())
			if not bool(quota.get("ok", false)):
				return {"ok": false, "error_type": "rate_limit", "reason": "hourly_limit_reached:%s" % str(quota.get("reason", "quota_denied"))}
		if _router != null and _router.has_method("select_model"):
			var sel: Dictionary = _router.call("select_model", {"require_structured": false}, true, Time.get_ticks_msec())
			if not bool(sel.get("ok", false)):
				return {"ok": false, "error_type": "rate_limit", "reason": "router_blocked:%s" % str(sel.get("reason", "no_model"))}
		return {"ok": true, "reason": ""}


	func _defer_failure(req_id: String, done: Callable, error_type: String, reason: String) -> void:
		call_deferred("_emit_failure", req_id, done, error_type, reason)


	func _emit_failure(req_id: String, done: Callable, error_type: String, reason: String) -> void:
		if not req_id.is_empty() and (_cancelled.has(req_id) or _revoked):
			return
		if done.is_valid():
			done.call(_failure(error_type, reason))


	func _failure(error_type: String, reason: String) -> Dictionary:
		return {
			"ok": false,
			"provider_id": provider_id,
			"model_id": model_id,
			"text": "",
			"structured": {},
			"candidates": [],
			"error_type": error_type,
			"reason": reason,
			"elapsed_ms": 0,
			"usage": {"known": false},
		}


static var _states: Dictionary = {} # task instance id -> {adapter, budget_guard, policy_key, task_ref}
static var _live_adapters: Dictionary = {} # adapter instance id -> RemoteAdapter
static var _last_state: Dictionary = {}
static var _verified_models: Dictionary = {} # "provider:model" -> true (this process only)
static var _probe: Dictionary = {}


## Called by the dialogue owner before asking. Never sends a request by itself.
static func configure_dialogue(controller, dialogue_task) -> void:
	_configure(controller, dialogue_task, null)


## Test hook: inject a local sender Callable or a transport object with send().
static func configure_dialogue_with_transport(controller, dialogue_task, transport_override) -> void:
	_configure(controller, dialogue_task, transport_override)


static func get_last_state() -> Dictionary:
	return _last_state.duplicate(true)


static func get_active_adapter(dialogue_task) -> Object:
	if dialogue_task == null:
		return null
	var state: Dictionary = _states.get(dialogue_task.get_instance_id(), {})
	return state.get("adapter")


static func get_model_catalog() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for spec in AiSettings.get_known_models():
		var entry: Dictionary = spec
		var env_var: String = str(entry.get("env_var", ""))
		entry["has_credentials"] = true if env_var.is_empty() else not OS.get_environment(env_var).strip_edges().is_empty()
		entry["remote_verified"] = bool(_verified_models.get(_model_key(str(entry["provider_id"]), str(entry["model_id"])), false))
		out.append(entry)
	return out


static func evaluate_config(cfg: Dictionary) -> Dictionary:
	var policy: Dictionary = AiSettings.evaluate_remote_policy(cfg)
	if not bool(policy.get("ok", false)):
		return policy
	var toggles: Dictionary = cfg.get("toggles", {})
	if toggles is Dictionary and not bool((toggles as Dictionary).get("dialogue", true)):
		return {"ok": false, "reason": "dialogue_toggle_off"}
	var spec: Dictionary = policy["spec"]
	var env_var: String = str(spec.get("env_var", ""))
	if env_var.is_empty():
		return {"ok": false, "reason": "unknown_credentials_source", "spec": spec}
	if OS.get_environment(env_var).strip_edges().is_empty():
		return {"ok": false, "reason": "missing_credentials", "spec": spec}
	if str(spec.get("base_url", "")).strip_edges().is_empty():
		return {"ok": false, "reason": "unknown_endpoint", "spec": spec}
	return {"ok": true, "reason": "", "spec": spec}


## UI-facing status. Contains no credential value, only presence.
static func describe_status(controller, dialogue_task = null) -> Dictionary:
	var cfg: Dictionary = _load_config(controller)
	var policy: Dictionary = evaluate_config(cfg)
	var pid: String = str(cfg.get("provider_id", "offline"))
	var mid: String = str(cfg.get("model_id", "local-rules-v1"))
	var env_var: String = "OPENCODE_API_KEY"
	var spec: Dictionary = AiSettings.find_known_model(pid, mid)
	if not spec.is_empty():
		env_var = str(spec.get("env_var", env_var))
	var quota: Dictionary = {}
	if dialogue_task != null:
		var budget_v: Variant = dialogue_task.get("budget")
		if budget_v != null and budget_v.has_method("get_snapshot"):
			quota = budget_v.call("get_snapshot", Time.get_ticks_msec())
	return {
		"effective_enabled": bool(policy.get("ok", false)),
		"reason": str(policy.get("reason", "")),
		"reason_text": AiSettings.reason_text(str(policy.get("reason", ""))),
		"provider_id": pid,
		"model_id": mid,
		"credentials_present": not OS.get_environment(env_var).strip_edges().is_empty(),
		"credential_env_var": env_var,
		"remote_verified": bool(_verified_models.get(_model_key(pid, mid), false)),
		"free_only": bool(cfg.get("free_only", true)),
		"consent_given": bool(cfg.get("consent_given", false)),
		"hourly_limit": int(cfg.get("hourly_limit", 100)),
		"quota": quota,
	}


## Starts an explicit, short connectivity probe. Returns {ok:false, reason} without I/O
## when consent, authorization, price, credentials or quota do not all pass.
static func probe_provider(controller, on_done: Callable, transport_override = null) -> Dictionary:
	if not _probe.is_empty():
		return {"ok": false, "reason": "probe_in_progress", "error": AiSettings.reason_text("probe_in_progress")}
	var cfg: Dictionary = _load_config(controller)
	var policy: Dictionary = evaluate_config(cfg)
	if not bool(policy.get("ok", false)):
		var reason: String = str(policy.get("reason", "policy_blocked"))
		return {"ok": false, "reason": reason, "error": AiSettings.reason_text(reason)}
	var spec: Dictionary = policy["spec"]
	var transport: Object = _make_transport(controller, cfg, transport_override)
	var provider: Object = OpenCodeProvider.new({
		"provider_id": str(spec["provider_id"]),
		"model_id": str(spec["model_id"]),
		"base_url": str(spec["base_url"]),
		"supports_structured_output": bool(spec.get("supports_structured_output", true)),
		"price_input": spec.get("price_input", null),
		"price_output": spec.get("price_output", null),
	})
	provider.call("set_async_transport", transport)
	var req_id: String = "ai_probe_%d" % Time.get_ticks_usec()
	_probe = {
		"request_id": req_id,
		"provider": provider,
		"provider_id": str(spec["provider_id"]),
		"model_id": str(spec["model_id"]),
		"pricing_status": str(spec.get("pricing_status", "unknown")),
		"on_done": on_done,
	}
	provider.call("invoke_async", {
		"request_id": req_id,
		"message": "ping",
		"system_prompt": PROBE_SYSTEM_PROMPT,
		"require_structured": false,
		"temperature": 0.0,
		"max_tokens": 8,
		"timeout_seconds": int(cfg.get("timeout_seconds", 12)),
	}, _finish_probe)
	return {"ok": true, "request_id": req_id}


static func cancel_probe(request_id: String = "") -> bool:
	if _probe.is_empty():
		return false
	if not request_id.is_empty() and request_id != str(_probe.get("request_id", "")):
		return false
	var provider: Object = _probe["provider"]
	provider.call("cancel_request", str(_probe.get("request_id", "")))
	_probe.clear()
	return true


## Revokes all live bridges and in-flight requests immediately. Settings call this on
## revoke, reset and model switch so a late network reply can never reach the UI.
static func revoke_now(reason: String = "auth_revoked") -> void:
	for adapter_v in _live_adapters.values():
		if adapter_v != null:
			(adapter_v as Object).call("revoke")
	_live_adapters.clear()
	_verified_models.clear()
	cancel_probe()
	for task_id_v in _states.keys():
		var state: Dictionary = _states[task_id_v]
		state["adapter"] = null
		state["policy_key"] = ""
		var task_ref: WeakRef = state.get("task_ref")
		var task: Object = task_ref.get_ref() if task_ref != null else null
		if task != null:
			task.set("remote_adapter", null)
			task.set("remote_enabled", false)
			if task.has_method("cancel_all"):
				task.call("cancel_all", reason)
		_states[task_id_v] = state
	_last_state["effective_enabled"] = false
	_last_state["reason"] = reason


## Releases one dialogue task's bridge when its owner leaves the tree. Revokes only this
## task's adapter and in-flight work; other tasks keep their models and callbacks.
## Safe to call twice, with an already-released task, or with null.
static func release_dialogue(dialogue_task) -> void:
	if dialogue_task == null:
		return
	var task_id: int = dialogue_task.get_instance_id()
	var state: Dictionary = _states.get(task_id, {})
	var adapter_v: Variant = state.get("adapter")
	if adapter_v is Object and is_instance_valid(adapter_v):
		var adapter: Object = adapter_v as Object
		adapter.call("revoke")
		_live_adapters.erase(adapter.get_instance_id())
	_states.erase(task_id)
	# Drop queue entries and callbacks that belong to this task only.
	if dialogue_task.has_method("cancel_all"):
		dialogue_task.call("cancel_all", "task_released")
	dialogue_task.set("remote_adapter", null)
	dialogue_task.set("remote_enabled", false)


static func get_live_adapter_count() -> int:
	return _live_adapters.size()


static func _configure(controller, dialogue_task, transport_override) -> void:
	if dialogue_task == null:
		return
	var cfg: Dictionary = _load_config(controller)
	var task_id: int = dialogue_task.get_instance_id()
	var state: Dictionary = _states.get(task_id, {})
	state["task_ref"] = weakref(dialogue_task)

	var budget_guard: BudgetGuard = _ensure_budget_guard(dialogue_task, state)
	if budget_guard != null:
		budget_guard.hourly_total_cap = clampi(int(cfg.get("hourly_limit", 100)), 0, 1000)
	_ensure_cache_guard(dialogue_task, state)

	var pid: String = str(cfg.get("provider_id", "offline"))
	var mid: String = str(cfg.get("model_id", "local-rules-v1"))
	_apply_router_model(dialogue_task, cfg, pid, mid)

	var policy: Dictionary = evaluate_config(cfg)
	var policy_key: String = _policy_key(cfg, policy, transport_override)
	var old_adapter: Object = state.get("adapter")

	if bool(policy.get("ok", false)):
		if old_adapter == null or str(state.get("policy_key", "")) != policy_key:
			if old_adapter != null:
				old_adapter.call("revoke")
				_live_adapters.erase(old_adapter.get_instance_id())
			var adapter: RemoteAdapter = _build_adapter(controller, cfg, policy["spec"], budget_guard, dialogue_task, transport_override)
			_live_adapters[adapter.get_instance_id()] = adapter
			state["adapter"] = adapter
			old_adapter = adapter
		state["policy_key"] = policy_key
		dialogue_task.set("remote_adapter", old_adapter)
		dialogue_task.set("remote_enabled", true)
		_last_state = _summarize(cfg, policy, true)
	else:
		if old_adapter != null:
			old_adapter.call("revoke")
			_live_adapters.erase(old_adapter.get_instance_id())
		state["adapter"] = null
		state["policy_key"] = ""
		dialogue_task.set("remote_adapter", null)
		dialogue_task.set("remote_enabled", false)
		_last_state = _summarize(cfg, policy, false)

	_states[task_id] = state


static func _ensure_budget_guard(dialogue_task, state: Dictionary) -> BudgetGuard:
	var existing: Variant = state.get("budget_guard")
	if existing is BudgetGuard:
		return existing as BudgetGuard
	var current: Variant = dialogue_task.get("budget")
	if current is BudgetGuard:
		state["budget_guard"] = current
		return current as BudgetGuard
	if current is AiBudget:
		var guard := BudgetGuard.new()
		var old_budget: AiBudget = current as AiBudget
		guard.hourly_total_cap = old_budget.hourly_total_cap
		guard.tier_id = old_budget.tier_id
		guard.task_caps = old_budget.task_caps.duplicate(true)
		dialogue_task.set("budget", guard)
		state["budget_guard"] = guard
		return guard
	return null


static func _ensure_cache_guard(dialogue_task, state: Dictionary) -> void:
	var existing: Variant = state.get("cache_guard")
	if existing is CacheGuard:
		return
	var current: Variant = dialogue_task.get("cache")
	if current is CacheGuard:
		state["cache_guard"] = current
		return
	if current is AiCache:
		var guard := CacheGuard.new()
		dialogue_task.set("cache", guard)
		state["cache_guard"] = guard


static func _apply_router_model(dialogue_task, cfg: Dictionary, pid: String, mid: String) -> void:
	var router: Variant = dialogue_task.get("router")
	if router == null or not router.has_method("set_models"):
		return
	var spec: Dictionary = AiSettings.find_known_model(pid, mid)
	if spec.is_empty():
		router.call("set_models", [])
		return
	spec["authorized"] = bool(spec.get("authorized", false)) and bool(cfg.get("provider_authorized", false))
	router.call("set_models", [spec])


static func _build_adapter(
	controller,
	cfg: Dictionary,
	spec: Dictionary,
	budget_guard: BudgetGuard,
	dialogue_task,
	transport_override
) -> RemoteAdapter:
	var provider: Object = OpenCodeProvider.new({
		"provider_id": str(spec["provider_id"]),
		"model_id": str(spec["model_id"]),
		"base_url": str(spec["base_url"]),
		"supports_structured_output": bool(spec.get("supports_structured_output", true)),
		"price_input": spec.get("price_input", null),
		"price_output": spec.get("price_output", null),
	})
	var transport: Object = _make_transport(controller, cfg, transport_override)
	provider.call("set_async_transport", transport)
	var router: Variant = dialogue_task.get("router")
	return RemoteAdapter.new(
		provider,
		budget_guard,
		router,
		str(spec["provider_id"]),
		str(spec["model_id"]),
		str(spec.get("pricing_status", "unknown"))
	)


static func _make_transport(controller, cfg: Dictionary, transport_override) -> Object:
	var host: Node = controller if controller is Node and (controller as Node).is_inside_tree() else null
	if transport_override is Callable:
		var local := AiHttpTransport.new(host, {"timeout_seconds": int(cfg.get("timeout_seconds", 12))})
		local.set_local_sender(transport_override as Callable)
		return local
	if transport_override is Object and (transport_override as Object).has_method("send"):
		return transport_override as Object
	return AiHttpTransport.new(host, {"timeout_seconds": int(cfg.get("timeout_seconds", 12))})


static func _finish_probe(p_res_v: Variant) -> void:
	if _probe.is_empty():
		return
	var probe: Dictionary = _probe.duplicate(true)
	_probe.clear()
	var p_res: Dictionary = p_res_v as Dictionary if p_res_v is Dictionary else {"ok": false, "error_type": "bad_response", "reason": "invalid_provider_result"}
	var out: Dictionary = p_res.duplicate(true)
	var pid: String = str(probe.get("provider_id", ""))
	var mid: String = str(probe.get("model_id", ""))
	out["provider_id"] = pid
	out["model_id"] = mid
	out["pricing_status"] = str(probe.get("pricing_status", "unknown"))
	out["probe_at"] = Time.get_datetime_string_from_system(true)
	out["remote_verified"] = bool(p_res.get("ok", false))
	out["usage"] = p_res.get("usage", {"known": false})
	if not out.has("reason"):
		out["reason"] = str(p_res.get("error_type", ""))
	if bool(out["remote_verified"]):
		_verified_models[_model_key(pid, mid)] = true
	var cb: Callable = probe.get("on_done", Callable())
	if cb.is_valid():
		cb.call(out)


static func _summarize(cfg: Dictionary, policy: Dictionary, enabled: bool) -> Dictionary:
	var pid: String = str(cfg.get("provider_id", "offline"))
	var mid: String = str(cfg.get("model_id", "local-rules-v1"))
	var reason: String = str(policy.get("reason", ""))
	return {
		"effective_enabled": enabled,
		"reason": reason,
		"reason_text": AiSettings.reason_text(reason),
		"provider_id": pid,
		"model_id": mid,
		"free_only": bool(cfg.get("free_only", true)),
		"consent_given": bool(cfg.get("consent_given", false)),
		"hourly_limit": int(cfg.get("hourly_limit", 100)),
		"remote_verified": bool(_verified_models.get(_model_key(pid, mid), false)),
	}


static func _policy_key(cfg: Dictionary, policy: Dictionary, transport_override) -> String:
	return JSON.stringify({
		"ok": bool(policy.get("ok", false)),
		"reason": str(policy.get("reason", "")),
		"provider_id": str(cfg.get("provider_id", "")),
		"model_id": str(cfg.get("model_id", "")),
		"hourly_limit": int(cfg.get("hourly_limit", 100)),
		"timeout_seconds": int(cfg.get("timeout_seconds", 12)),
		"consent": bool(cfg.get("consent_given", false)),
		"override": transport_override != null,
	})


static func _model_key(provider_id: String, model_id: String) -> String:
	return "%s:%s" % [provider_id, model_id]


static func _config_path_for(controller) -> String:
	if controller != null:
		var modal: Variant = controller.get("ai_settings_modal")
		if modal is Object:
			var path: Variant = (modal as Object).get("config_path")
			if path is String and not (path as String).is_empty():
				return path as String
	return AiConfigStore.DEFAULT_CONFIG_PATH


static func _load_config(controller) -> Dictionary:
	var path: String = _config_path_for(controller)
	if controller != null and controller.has_method("load_ai_config"):
		return AiSettings.sanitize_config(controller.call("load_ai_config", path))
	return AiConfigStore.load_config(path)
