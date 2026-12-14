# Usage: godot --headless --path game res://tests/test_ai_provider_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-02 & LLM-03 provider adapter isolation, OpenAI-compatible & OpenCode adapters,
# sanitized ok/reject fixtures, auth/rate_limit/timeout/bad_response/no_structured_output errors,
# unknown usage preservation, secret redaction, and local OpenCode credential readiness check.
extends Node

const AiGateway = preload("res://intelligence/ai_gateway.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")
const OpenAiCompatible = preload("res://intelligence/providers/openai_compatible.gd")
const OpenCodeProvider = preload("res://intelligence/providers/opencode_provider.gd")

var _failures: Array[String] = []


func _assert_eq(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		print(msg)
		_failures.append(msg)


func _assert_true(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("PASS | %s | %s" % [label, detail])
	else:
		var msg := "FAIL | %s | %s" % [label, detail]
		print(msg)
		_failures.append(msg)


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var txt := f.get_as_text()
	f.close()
	return txt


func _run_gameplay_request(gw: AiGateway, adapter: Object) -> Dictionary:
	gw.set_executor(func(req: Dictionary) -> Dictionary:
		var min_ctx: Dictionary = {
			"request_id": req["request_id"],
			"message": req["message"],
			"require_structured": bool((req.get("input", {}) as Dictionary).get("require_structured", false)),
		}
		var p_res: Dictionary = adapter.invoke(min_ctx)
		if bool(p_res.get("ok", false)):
			return {
				"status": AiResponse.STATUS_OK,
				"text": str(p_res["text"]),
				"candidates": p_res.get("candidates", []),
				"provider_id": str(p_res["provider_id"]),
				"model_id": str(p_res["model_id"]),
				"usage": p_res["usage"],
			}
		return {
			"status": AiResponse.STATUS_FALLBACK,
			"reason": str(p_res.get("error_type", "provider_error")),
			"provider_id": str(p_res["provider_id"]),
			"model_id": str(p_res["model_id"]),
			"usage": p_res["usage"],
		}
	)
	return gw.request_sync({
		"task": "character_dialogue",
		"character_id": 1,
		"message": "河边安全吗？",
		"priority": "interactive",
	}, 1000)


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var ok_fixture: String = _read_text("res://tests/fixtures/ai_provider/openai_ok_sample.json")
	var reject_429_fixture: String = _read_text("res://tests/fixtures/ai_provider/openai_reject_429_sample.json")
	_assert_true("LLM02_fixtures_loaded", not ok_fixture.is_empty() and not reject_429_fixture.is_empty())

	# 1. Identical gameplay request across OpenAiCompatible vs OpenCodeProvider adapters
	var gw := AiGateway.new()
	var openai_ad := OpenAiCompatible.new({
		"provider_id": "openai_compat_test",
		"base_url": "https://example.invalid/v1/chat/completions",
		"model_id": "test-chat-v1",
		"api_key": "sk-TESTDUMMY1234567890",
		"transport": func(_spec: Dictionary) -> Dictionary:
			return {"status_code": 200, "body": ok_fixture, "elapsed_ms": 42},
	})
	var opencode_ad := OpenCodeProvider.new({
		"api_key": "sk-TESTDUMMY0987654321",
		"transport": func(_spec: Dictionary) -> Dictionary:
			return {"status_code": 200, "body": ok_fixture, "elapsed_ms": 55},
	})

	var r_a: Dictionary = _run_gameplay_request(gw, openai_ad)
	var r_b: Dictionary = _run_gameplay_request(gw, opencode_ad)
	_assert_eq("LLM02_swap_openai_ok", str(r_a["status"]), AiResponse.STATUS_OK)
	_assert_eq("LLM02_swap_opencode_ok", str(r_b["status"]), AiResponse.STATUS_OK)
	_assert_eq("LLM02_swap_same_gameplay_text", str(r_a["text"]), str(r_b["text"]))
	_assert_eq("LLM02_unknown_usage_stays_unknown", bool((r_a["usage"] as Dictionary).get("known", true)), false)

	# 2. Error taxonomy: auth(401), rate_limit(429 fixture), timeout, bad_response, no_structured_output
	var auth_fail: Dictionary = openai_ad.parse_http_response(401, '{"error":"unauthorized"}', false, 10)
	_assert_eq("LLM02_err_auth", str(auth_fail["error_type"]), ProviderContract.ERR_AUTH)

	var rl_fail: Dictionary = openai_ad.parse_http_response(429, reject_429_fixture, false, 12)
	_assert_eq("LLM02_err_rate_limit", str(rl_fail["error_type"]), ProviderContract.ERR_RATE_LIMIT)

	var to_ad := OpenAiCompatible.new({
		"api_key": "sk-TESTTIMEOUT123456",
		"model_id": "m1",
		"transport": func(_spec: Dictionary) -> Dictionary: return {"timed_out": true, "elapsed_ms": 12000},
	})
	var to_fail: Dictionary = to_ad.invoke({"request_id": "r_to", "message": "hi"})
	_assert_eq("LLM02_err_timeout", str(to_fail["error_type"]), ProviderContract.ERR_TIMEOUT)

	var bad_fail: Dictionary = openai_ad.parse_http_response(200, "{not json", false, 8)
	_assert_eq("LLM02_err_bad_response", str(bad_fail["error_type"]), ProviderContract.ERR_BAD_RESPONSE)

	var no_struct_ad := OpenAiCompatible.new({
		"api_key": "sk-TESTNOSTRUCT1234",
		"model_id": "plain-text-model",
		"supports_structured_output": false,
	})
	var ns_fail: Dictionary = no_struct_ad.invoke({"request_id": "r_ns", "message": "hi", "require_structured": true})
	_assert_eq("LLM02_err_no_structured_output", str(ns_fail["error_type"]), ProviderContract.ERR_NO_STRUCTURED_OUTPUT)

	# 3. Secret redaction ensures keys never appear in reports/logs
	var leaked_msg := "Authorization: Bearer sk-SECRETVALUE123456789 failed"
	var clean_msg: String = ProviderContract.redact_secrets(leaked_msg)
	_assert_eq("LLM02_redacted_no_bearer", clean_msg.contains("SECRETVALUE"), false)
	_assert_eq("LLM02_redacted_no_sk", clean_msg.contains("sk-"), false)

	# 4. LLM-03 local OpenCode environment inspection (never logs secret value; marks remote_verified=false unless probed)
	var env_probe := OpenCodeProvider.new()
	var env_info: Dictionary = env_probe.check_local_environment()
	print("LLM03_LOCAL_ENV | provider=%s | model=%s | has_credentials=%s | remote_verified=%s | reason=%s" % [
		str(env_info["provider_id"]),
		str(env_info["model_id"]),
		str(env_info["has_credentials"]),
		str(env_info["remote_verified"]),
		str(env_info["reason"]),
	])
	_assert_eq("LLM03_env_no_secret_key_leaked", str(env_info).contains("sk-"), false)

	if _failures.is_empty():
		print("ALL_AI_PROVIDER_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
