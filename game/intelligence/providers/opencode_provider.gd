## Godot 4.5+ · res://tests/test_ai_provider_e2e.tscn
## OpenCode personal/free provider adapter wrapping OpenAiCompatible without leaking credentials.
## Free pricing/distribution status is never hardcoded as guaranteed; caller checks env credentials.
extends RefCounted

const OpenAiCompatible = preload("res://intelligence/providers/openai_compatible.gd")
const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")

const DEFAULT_BASE_URL: String = "https://opencode.ai/zen/v1/chat/completions"
const DEFAULT_MODEL_ID: String = "opencode/muse-ember-1.1-free"
const ENV_KEY_NAME: String = "OPENCODE_API_KEY"

var _inner: OpenAiCompatible


func _init(cfg: Dictionary = {}) -> void:
	var env_key: String = OS.get_environment(ENV_KEY_NAME).strip_edges()
	var merged: Dictionary = {
		"provider_id": str(cfg.get("provider_id", "opencode")),
		"base_url": str(cfg.get("base_url", DEFAULT_BASE_URL)),
		"model_id": str(cfg.get("model_id", DEFAULT_MODEL_ID)),
		"api_key": str(cfg.get("api_key", env_key)),
		"supports_structured_output": bool(cfg.get("supports_structured_output", true)),
	}
	if cfg.get("transport") is Callable:
		merged["transport"] = cfg["transport"]
	_inner = OpenAiCompatible.new(merged)


func set_transport(fn: Callable) -> void:
	_inner.set_transport(fn)


func get_capabilities() -> Dictionary:
	var caps: Dictionary = _inner.get_capabilities()
	caps["pricing_status"] = "free_tier_unverified_per_session"
	caps["redistributable"] = false
	return caps


func cancel_request(request_id: String) -> void:
	_inner.cancel_request(request_id)


func invoke(minimal_ctx: Dictionary) -> Dictionary:
	return _inner.invoke(minimal_ctx)


## Inspects local runtime credential readiness without transmitting or logging any secret value.
func check_local_environment() -> Dictionary:
	var has_env: bool = not OS.get_environment(ENV_KEY_NAME).strip_edges().is_empty()
	return {
		"provider_id": _inner.provider_id,
		"model_id": _inner.model_id,
		"endpoint": _inner.base_url,
		"has_credentials": has_env,
		"env_var_name": ENV_KEY_NAME,
		"remote_verified": false,
		"reason": "ready_to_probe" if has_env else "missing_OPENCODE_API_KEY",
	}
