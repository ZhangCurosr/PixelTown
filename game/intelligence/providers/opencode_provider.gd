## Godot 4.5+ · res://tests/test_ai_provider_e2e.tscn
## OpenCode personal/free provider adapter wrapping OpenAiCompatible without leaking credentials.
## Credentials are read from OPENCODE_API_KEY only; config dictionaries cannot inject a key.
## Free pricing/distribution status is never hardcoded as guaranteed; callers must check it.
extends RefCounted

const OpenAiCompatible = preload("res://intelligence/providers/openai_compatible.gd")
const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")

const DEFAULT_BASE_URL: String = "https://opencode.ai/zen/v1/chat/completions"
const DEFAULT_MODEL_ID: String = "opencode/muse-ember-1.1-free"
const ENV_KEY_NAME: String = "OPENCODE_API_KEY"

var _inner: OpenAiCompatible
var _price_input: Variant = null
var _price_output: Variant = null


func _init(cfg: Dictionary = {}) -> void:
	var env_key: String = OS.get_environment(ENV_KEY_NAME).strip_edges()
	var merged: Dictionary = {
		"provider_id": str(cfg.get("provider_id", "opencode")),
		"base_url": str(cfg.get("base_url", DEFAULT_BASE_URL)),
		"model_id": str(cfg.get("model_id", DEFAULT_MODEL_ID)),
		"api_key": env_key,
		"supports_structured_output": bool(cfg.get("supports_structured_output", true)),
	}
	_price_input = cfg.get("price_input", null)
	_price_output = cfg.get("price_output", null)
	if cfg.get("transport") is Callable:
		merged["transport"] = cfg["transport"]
	if cfg.get("async_transport") is Object:
		merged["async_transport"] = cfg["async_transport"]
	_inner = OpenAiCompatible.new(merged)


func set_transport(fn: Callable) -> void:
	_inner.set_transport(fn)


func set_async_transport(transport: Object) -> void:
	_inner.set_async_transport(transport)


func get_capabilities() -> Dictionary:
	var caps: Dictionary = _inner.get_capabilities()
	caps["pricing_status"] = get_pricing_status()
	caps["price_input"] = _price_input
	caps["price_output"] = _price_output
	caps["redistributable"] = false
	caps["remote_verified"] = false
	caps["credential_source"] = "environment"
	return caps


func get_pricing_status() -> String:
	if _price_input == null or _price_output == null:
		return "unknown"
	if not (_price_input is int or _price_input is float):
		return "unknown"
	if not (_price_output is int or _price_output is float):
		return "unknown"
	if is_zero_approx(float(_price_input)) and is_zero_approx(float(_price_output)):
		return "catalog_zero_unverified"
	return "paid"


func cancel_request(request_id: String) -> void:
	_inner.cancel_request(request_id)


func invoke(minimal_ctx: Dictionary) -> Dictionary:
	return _inner.invoke(minimal_ctx)


## Non-blocking variant used by the dialogue runtime. done receives the same result
## shape as invoke(), exactly once, unless the request is cancelled first.
func invoke_async(minimal_ctx: Dictionary, done: Callable) -> void:
	_inner.invoke_async(minimal_ctx, done)


## Inspects local runtime credential readiness without transmitting or logging any secret value.
func check_local_environment() -> Dictionary:
	var has_env: bool = not OS.get_environment(ENV_KEY_NAME).strip_edges().is_empty()
	return {
		"provider_id": _inner.provider_id,
		"model_id": _inner.model_id,
		"endpoint": _inner.base_url,
		"has_credentials": has_env,
		"env_var_name": ENV_KEY_NAME,
		"credential_source": "environment",
		"remote_verified": false,
		"reason": "ready_to_probe" if has_env else "missing_OPENCODE_API_KEY",
	}
