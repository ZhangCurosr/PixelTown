## Godot 4.5+ · res://tests/test_ai_budget_e2e.tscn
## Free-first model router enforcing authorization, known-zero price in free_only mode, and rate-limit cooldowns.
## Never routes to paid or unknown-pricing endpoints when free_only=true.
extends RefCounted

const DEFAULT_RATE_LIMIT_COOLDOWN_MSEC: int = 60000

var _candidates: Array[Dictionary] = []
var _cooldowns: Dictionary = {} # "provider:model" -> until_msec


func set_models(models: Array) -> void:
	_candidates.clear()
	for m_v in models:
		if m_v is Dictionary:
			_candidates.append((m_v as Dictionary).duplicate(true))


static func _model_key(provider_id: String, model_id: String) -> String:
	return "%s:%s" % [provider_id, model_id]


func mark_rate_limited(provider_id: String, model_id: String, now_msec: int, cooldown_msec: int = DEFAULT_RATE_LIMIT_COOLDOWN_MSEC) -> void:
	_cooldowns[_model_key(provider_id, model_id)] = now_msec + maxi(1000, cooldown_msec)


func clear_cooldown(provider_id: String, model_id: String) -> void:
	_cooldowns.erase(_model_key(provider_id, model_id))


static func is_known_free_model(spec: Dictionary) -> bool:
	if not spec.has("price_input") or not spec.has("price_output"):
		return false
	var pi: Variant = spec["price_input"]
	var po: Variant = spec["price_output"]
	if not (pi is int or pi is float) or not (po is int or po is float):
		return false
	return is_zero_approx(float(pi)) and is_zero_approx(float(po))


## Selects the first eligible model honoring auth, free-only price checks, cooldowns, and required capability.
## Optional req.provider_id / req.model_id pin the selection to one identity, so a caller can verify
## that the adapter about to be invoked is the same model the router authorized.
func select_model(req: Dictionary, free_only: bool = true, now_msec: int = -1) -> Dictionary:
	var t_ms: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	var need_struct: bool = bool(req.get("require_structured", false))
	var want_pid: String = str(req.get("provider_id", ""))
	var want_mid: String = str(req.get("model_id", ""))
	var identity_filtered: bool = not want_pid.is_empty() or not want_mid.is_empty()
	var matched_identity: int = 0
	var rejected: Array[Dictionary] = []

	for m in _candidates:
		var pid: String = str(m.get("provider_id", ""))
		var mid: String = str(m.get("model_id", ""))
		var key: String = _model_key(pid, mid)
		if not want_pid.is_empty() and pid != want_pid:
			continue
		if not want_mid.is_empty() and mid != want_mid:
			continue
		matched_identity += 1
		if not bool(m.get("authorized", false)):
			rejected.append({"provider_id": pid, "model_id": mid, "reason": "unauthorized"})
			continue
		if int(_cooldowns.get(key, 0)) > t_ms:
			rejected.append({"provider_id": pid, "model_id": mid, "reason": "rate_limit_paused"})
			continue
		if free_only and not is_known_free_model(m):
			rejected.append({"provider_id": pid, "model_id": mid, "reason": "paid_or_unknown_price_blocked"})
			continue
		if need_struct and not bool(m.get("supports_structured_output", false)):
			rejected.append({"provider_id": pid, "model_id": mid, "reason": "no_structured_output"})
			continue
		return {
			"ok": true,
			"provider_id": pid,
			"model_id": mid,
			"is_free": is_known_free_model(m),
			"rejected": rejected,
		}

	var top_reason: String = str(rejected[0]["reason"]) if not rejected.is_empty() else "no_models_configured"
	if identity_filtered and matched_identity == 0:
		top_reason = "requested_model_not_configured"
	return {
		"ok": false,
		"reason": top_reason,
		"rejected": rejected,
	}
