## Godot 4.5+ · res://tests/test_ai_settings_e2e.tscn
## Device-level AI settings policy, provider consent disclosure, free-only price guard,
## and immediate queue cancellation on revoke/reset. Never stored inside world save files.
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
		"toggles": {
			"dialogue": true,
			"planning": true,
			"newspaper": true,
			"enterprise": true,
			"teaching": true,
		},
	}


static func sanitize_config(raw: Variant) -> Dictionary:
	var out: Dictionary = make_default_config()
	if not (raw is Dictionary):
		return out
	var d: Dictionary = raw as Dictionary
	out["ai_enabled"] = bool(d.get("ai_enabled", false))
	out["free_only"] = bool(d.get("free_only", true))
	out["provider_id"] = str(d.get("provider_id", "offline"))
	out["model_id"] = str(d.get("model_id", "local-rules-v1"))
	out["hourly_limit"] = clampi(int(d.get("hourly_limit", 100)), 0, 1000)
	out["max_concurrency"] = clampi(int(d.get("max_concurrency", 2)), 1, 8)
	out["timeout_seconds"] = clampi(int(d.get("timeout_seconds", 12)), 2, 60)
	out["offline_fallback"] = bool(d.get("offline_fallback", true))
	out["consent_given"] = bool(d.get("consent_given", false))
	if out["provider_id"] == "offline":
		out["ai_enabled"] = false
	var t_out: Dictionary = out["toggles"]
	if d.get("toggles") is Dictionary:
		var t_in: Dictionary = d["toggles"] as Dictionary
		for fk in ALL_FEATURE_KEYS:
			if t_in.has(fk):
				t_out[fk] = bool(t_in[fk])
	return out


static func build_data_scope_notice(provider_id: String, model_id: String) -> String:
	return "切换至 %s (%s) 时，仅发送当前角色可见的脱敏事实、摘要或问题文本；绝不上传完整世界存档、本地密钥或他户隐私账户。" % [provider_id, model_id]


## Evaluates switching provider/model with free-only pricing check and explicit player consent.
static func switch_provider(
	cfg: Dictionary,
	model_spec: Dictionary,
	player_consented: bool
) -> Dictionary:
	var pid: String = str(model_spec.get("provider_id", "")).strip_edges()
	var mid: String = str(model_spec.get("model_id", "")).strip_edges()
	var notice: String = build_data_scope_notice(pid, mid)

	if pid == "offline":
		var off_cfg: Dictionary = cfg.duplicate(true)
		off_cfg["ai_enabled"] = false
		off_cfg["provider_id"] = "offline"
		off_cfg["model_id"] = "local-rules-v1"
		return {"ok": true, "config": off_cfg, "notice": notice, "reason": "switched_offline"}

	if bool(cfg.get("free_only", true)) and not AiRouter.is_known_free_model(model_spec):
		return {
			"ok": false,
			"config": cfg.duplicate(true),
			"notice": notice,
			"reason": "unknown_or_paid_price_blocked",
			"error": "仅免费模式下无法启用未知价格或收费模型：%s" % mid,
		}

	if not player_consented:
		var kept: Dictionary = cfg.duplicate(true)
		kept["ai_enabled"] = false
		kept["consent_given"] = false
		kept["provider_id"] = "offline"
		kept["model_id"] = "local-rules-v1"
		return {
			"ok": false,
			"config": kept,
			"notice": notice,
			"reason": "consent_declined_kept_offline",
			"error": "未同意数据发送范围，已继续保持离线模式。",
		}

	var next_cfg: Dictionary = cfg.duplicate(true)
	next_cfg["provider_id"] = pid
	next_cfg["model_id"] = mid
	next_cfg["consent_given"] = true
	next_cfg["ai_enabled"] = true
	return {"ok": true, "config": next_cfg, "notice": notice, "reason": "switched_enabled"}


## Restores defaults (disables remote AI) and cancels any queued requests cleanly.
static func restore_defaults(queue: AiQueue = null) -> Dictionary:
	if queue != null:
		queue.reset_session("settings_reset", 0, 1)
	return make_default_config()


## Revokes remote authorization immediately and cancels queued requests.
static func revoke_authorization(cfg: Dictionary, queue: AiQueue = null) -> Dictionary:
	var out: Dictionary = cfg.duplicate(true)
	out["ai_enabled"] = false
	out["consent_given"] = false
	out["provider_id"] = "offline"
	out["model_id"] = "local-rules-v1"
	if queue != null:
		queue.reset_session("auth_revoked", 0, 1)
	return out
