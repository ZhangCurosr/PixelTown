## Godot 4.5+ · res://tests/test_ai_settings_e2e.tscn
## Device-level AI settings policy, provider consent disclosure, strict free-price guard,
## and immediate queue cancellation on revoke/reset. Never stored inside world save files.
## Credentials are never part of this config; providers read them from environment variables.
extends RefCounted

const AiRouter = preload("res://intelligence/ai_router.gd")
const AiQueue = preload("res://intelligence/ai_queue.gd")

const ALL_FEATURE_KEYS: Array[String] = [
	"dialogue",
	"planning",
	"newspaper",
	"enterprise",
	"teaching",
]

## Static catalog. Prices are the values observed on 2026-12-14 and are not a promise:
## runtime keeps remote_verified=false until an explicit probe succeeds this session.
const KNOWN_MODELS: Array[Dictionary] = [
	{
		"provider_id": "offline",
		"model_id": "local-rules-v1",
		"price_input": 0.0,
		"price_output": 0.0,
		"authorized": true,
		"supports_structured_output": true,
		"remote": false,
		"pricing_status": "local_free",
	},
	{
		"provider_id": "opencode",
		"model_id": "opencode/muse-ember-1.1-free",
		"price_input": 0.0,
		"price_output": 0.0,
		"authorized": true,
		"supports_structured_output": true,
		"remote": true,
		"pricing_status": "catalog_zero_unverified",
		"env_var": "OPENCODE_API_KEY",
		"base_url": "https://opencode.ai/zen/v1/chat/completions",
	},
	{
		"provider_id": "unknown_prov",
		"model_id": "mystery-unknown-price",
		"price_input": null,
		"price_output": null,
		"authorized": true,
		"supports_structured_output": false,
		"remote": true,
		"pricing_status": "unknown",
	},
	{
		"provider_id": "unauthed_prov",
		"model_id": "unauthed-model",
		"price_input": 0.0,
		"price_output": 0.0,
		"authorized": false,
		"supports_structured_output": false,
		"remote": true,
		"pricing_status": "catalog_zero_unverified",
	},
]


static func make_default_config() -> Dictionary:
	return {
		"ai_enabled": false,
		"free_only": true,
		"provider_id": "offline",
		"model_id": "local-rules-v1",
		"hourly_limit": 100,
		"max_concurrency": 2,
		"timeout_seconds": 12,
		"offline_fallback": true,
		"consent_given": false,
		"provider_authorized": false,
		"free_price_verified": false,
		"remote_verified": false,
		"toggles": {
			"dialogue": true,
			"planning": true,
			"newspaper": true,
			"enterprise": true,
			"teaching": true,
		},
	}


static func get_known_models() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for spec in KNOWN_MODELS:
		out.append((spec as Dictionary).duplicate(true))
	return out


static func find_known_model(provider_id: String, model_id: String) -> Dictionary:
	for spec in KNOWN_MODELS:
		if str(spec["provider_id"]) == provider_id and str(spec["model_id"]) == model_id:
			return (spec as Dictionary).duplicate(true)
	return {}


static func get_price_status(spec: Dictionary) -> String:
	if not spec.has("price_input") or not spec.has("price_output"):
		return "unknown"
	if spec["price_input"] == null or spec["price_output"] == null:
		return "unknown"
	if not (spec["price_input"] is int or spec["price_input"] is float):
		return "unknown"
	if not (spec["price_output"] is int or spec["price_output"] is float):
		return "unknown"
	if is_zero_approx(float(spec["price_input"])) and is_zero_approx(float(spec["price_output"])):
		return "catalog_zero_unverified"
	return "paid"


static func _is_true(value: Variant) -> bool:
	return value is bool and bool(value)


static func sanitize_config(raw: Variant) -> Dictionary:
	var out: Dictionary = make_default_config()
	if not (raw is Dictionary):
		return out
	var d: Dictionary = raw as Dictionary
	# Security flags accept a real boolean true only. Strings like "false", numbers like 1,
	# and missing values all leave the corresponding capability off.
	out["ai_enabled"] = _is_true(d.get("ai_enabled", false))
	out["free_only"] = _is_true(d.get("free_only", true))
	out["provider_id"] = str(d.get("provider_id", "offline")).strip_edges()
	out["model_id"] = str(d.get("model_id", "local-rules-v1")).strip_edges()
	out["hourly_limit"] = clampi(int(d.get("hourly_limit", 100)), 0, 1000)
	out["max_concurrency"] = clampi(int(d.get("max_concurrency", 2)), 1, 8)
	out["timeout_seconds"] = clampi(int(d.get("timeout_seconds", 12)), 2, 60)
	out["offline_fallback"] = d["offline_fallback"] if d.get("offline_fallback") is bool else true
	out["consent_given"] = _is_true(d.get("consent_given", false))
	out["provider_authorized"] = _is_true(d.get("provider_authorized", false))
	out["free_price_verified"] = _is_true(d.get("free_price_verified", false))
	# Verification is per session only; never trust a persisted "verified" flag.
	out["remote_verified"] = false

	if out["provider_id"].is_empty():
		out["provider_id"] = "offline"
	if out["model_id"].is_empty():
		out["model_id"] = "local-rules-v1"

	if out["provider_id"] == "offline":
		out["ai_enabled"] = false
		out["model_id"] = "local-rules-v1"
		out["provider_authorized"] = false
		out["free_price_verified"] = false

	var t_out: Dictionary = out["toggles"]
	if d.get("toggles") is Dictionary:
		var t_in: Dictionary = d["toggles"] as Dictionary
		for fk in ALL_FEATURE_KEYS:
			if t_in.has(fk) and t_in[fk] is bool:
				t_out[fk] = t_in[fk]

	var policy: Dictionary = evaluate_remote_policy(out)
	if not bool(policy.get("ok", false)):
		out["ai_enabled"] = false
		var reason: String = str(policy.get("reason", ""))
		if reason == "unknown_model" or reason == "model_unauthorized" or reason == "paid_or_unknown_price_blocked":
			out["provider_authorized"] = false
			out["free_price_verified"] = false
	return out


## Central policy gate shared by settings, runtime and tests.
static func evaluate_remote_policy(cfg: Dictionary) -> Dictionary:
	var pid: String = str(cfg.get("provider_id", "offline"))
	var mid: String = str(cfg.get("model_id", "local-rules-v1"))
	if not _is_true(cfg.get("ai_enabled", false)):
		return {"ok": false, "reason": "remote_disabled"}
	if pid == "offline":
		return {"ok": false, "reason": "offline_selected"}
	if not _is_true(cfg.get("consent_given", false)):
		return {"ok": false, "reason": "consent_missing"}
	if not _is_true(cfg.get("free_only", true)):
		return {"ok": false, "reason": "paid_mode_not_supported"}
	if int(cfg.get("hourly_limit", 100)) <= 0:
		return {"ok": false, "reason": "quota_disabled"}
	if not _is_true(cfg.get("free_price_verified", false)):
		return {"ok": false, "reason": "free_price_unverified"}
	if not _is_true(cfg.get("provider_authorized", false)):
		return {"ok": false, "reason": "provider_not_authorized"}
	var spec: Dictionary = find_known_model(pid, mid)
	if spec.is_empty():
		return {"ok": false, "reason": "unknown_model"}
	if not bool(spec.get("authorized", false)):
		return {"ok": false, "reason": "model_unauthorized"}
	if not AiRouter.is_known_free_model(spec):
		return {"ok": false, "reason": "paid_or_unknown_price_blocked"}
	return {"ok": true, "reason": "", "spec": spec}


static func build_data_scope_notice(provider_id: String, model_id: String) -> String:
	return "切换至 %s (%s) 时，仅发送当前角色可见的脱敏事实、摘要或问题文本；绝不上传完整世界存档、本地密钥或他户隐私账户。价格与可用限额需联网核实，未核实前保持离线。" % [provider_id, model_id]


static func reason_text(reason: String) -> String:
	match reason:
		"": return "就绪"
		"remote_disabled": return "远端未启用"
		"consent_missing": return "未同意发送范围"
		"paid_mode_not_supported": return "仅支持免费模型"
		"free_price_unverified": return "模型零价未确认"
		"provider_not_authorized": return "服务未授权"
		"offline_selected": return "当前为离线模型"
		"quota_disabled": return "额度已关闭"
		"unknown_model": return "模型不在已知免费目录"
		"model_unauthorized": return "模型未授权"
		"paid_or_unknown_price_blocked": return "价格未知或收费，已拒绝"
		"missing_credentials": return "缺少环境变量凭据"
		"dialogue_toggle_off": return "自由对话开关已关闭"
		"hourly_limit_reached": return "本小时额度已用尽"
		"quota_not_reserved": return "额度登记失败"
		"probe_in_progress": return "正在测试连接"
		_:
			return reason


## Evaluates switching provider/model with strict free-price and explicit player consent.
static func switch_provider(
	cfg: Dictionary,
	model_spec: Dictionary,
	player_consented: bool
) -> Dictionary:
	var base: Dictionary = sanitize_config(cfg)
	var pid: String = str(model_spec.get("provider_id", "")).strip_edges()
	var mid: String = str(model_spec.get("model_id", "")).strip_edges()
	var notice: String = build_data_scope_notice(pid, mid)

	if pid == "offline":
		var off_cfg: Dictionary = base.duplicate(true)
		off_cfg["ai_enabled"] = false
		off_cfg["provider_id"] = "offline"
		off_cfg["model_id"] = "local-rules-v1"
		off_cfg["consent_given"] = false
		off_cfg["provider_authorized"] = false
		off_cfg["free_price_verified"] = false
		return {"ok": true, "config": off_cfg, "notice": notice, "reason": "switched_offline"}

	if pid.is_empty() or mid.is_empty():
		return {
			"ok": false,
			"config": base.duplicate(true),
			"notice": notice,
			"reason": "unknown_model",
			"error": "模型编号为空，已继续保持离线模式。",
		}

	var known: Dictionary = find_known_model(pid, mid)
	if known.is_empty():
		return {
			"ok": false,
			"config": base.duplicate(true),
			"notice": notice,
			"reason": "unknown_model",
			"error": "模型不在已知免费目录，无法启用：%s" % mid,
		}
	if not bool(known.get("authorized", false)):
		return {
			"ok": false,
			"config": base.duplicate(true),
			"notice": notice,
			"reason": "model_unauthorized",
			"error": "模型未授权，无法启用：%s" % mid,
		}
	if not AiRouter.is_known_free_model(known):
		return {
			"ok": false,
			"config": base.duplicate(true),
			"notice": notice,
			"reason": "unknown_or_paid_price_blocked",
			"error": "仅免费模式下无法启用未知价格或收费模型：%s" % mid,
		}
	if not player_consented:
		var kept: Dictionary = base.duplicate(true)
		kept["ai_enabled"] = false
		kept["consent_given"] = false
		kept["provider_id"] = "offline"
		kept["model_id"] = "local-rules-v1"
		kept["provider_authorized"] = false
		kept["free_price_verified"] = false
		return {
			"ok": false,
			"config": kept,
			"notice": notice,
			"reason": "consent_declined_kept_offline",
			"error": "未同意数据发送范围，已继续保持离线模式。",
		}

	var next_cfg: Dictionary = base.duplicate(true)
	next_cfg["free_only"] = true
	next_cfg["provider_id"] = pid
	next_cfg["model_id"] = mid
	next_cfg["consent_given"] = true
	next_cfg["provider_authorized"] = true
	next_cfg["free_price_verified"] = true
	next_cfg["ai_enabled"] = true
	next_cfg["remote_verified"] = false
	var policy: Dictionary = evaluate_remote_policy(next_cfg)
	if not bool(policy.get("ok", false)):
		return {
			"ok": false,
			"config": base.duplicate(true),
			"notice": notice,
			"reason": str(policy.get("reason", "policy_blocked")),
			"error": "策略检查未通过：%s" % reason_text(str(policy.get("reason", ""))),
		}
	return {"ok": true, "config": sanitize_config(next_cfg), "notice": notice, "reason": "switched_enabled"}


## Restores defaults (disables remote AI) and cancels any queued requests cleanly.
static func restore_defaults(queue: AiQueue = null) -> Dictionary:
	if queue != null:
		queue.reset_session("settings_reset", 0, 1)
	return make_default_config()


## Revokes remote authorization immediately and cancels queued requests.
static func revoke_authorization(cfg: Dictionary, queue: AiQueue = null) -> Dictionary:
	var out: Dictionary = sanitize_config(cfg)
	out["ai_enabled"] = false
	out["consent_given"] = false
	out["provider_authorized"] = false
	out["free_price_verified"] = false
	out["remote_verified"] = false
	out["provider_id"] = "offline"
	out["model_id"] = "local-rules-v1"
	if queue != null:
		queue.reset_session("auth_revoked", 0, 1)
	return out
