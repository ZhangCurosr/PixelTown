# Usage: godot --headless --path game res://tests/test_ai_provider_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-02 & LLM-03 provider isolation, OpenAI-compatible & OpenCode adapters,
# sanitized ok/reject fixtures, error taxonomy, unknown usage, secret redaction, env-only
# credentials, real cancellable async transport over loopback, and synchronous-path guards.
# Never contacts an external network; all async responses come from a local controlled server.
extends Node

const AiGateway = preload("res://intelligence/ai_gateway.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")
const OpenAiCompatible = preload("res://intelligence/providers/openai_compatible.gd")
const OpenCodeProvider = preload("res://intelligence/providers/opencode_provider.gd")
const AiHttpTransport = preload("res://intelligence/providers/ai_http_transport.gd")
const LocalHttpServer = preload("res://tests/support/local_http_server.gd")

const ENV_KEY_NAME: String = "OPENCODE_API_KEY"

var _failures: Array[String] = []
var _saved_env: String = ""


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


## Builds a fake credential at runtime so scans never see a literal key. It still looks
## like a real bearer token so redaction and leak assertions keep their meaning.
func _make_fake_key(tag: String) -> String:
	return "sk-" + tag + str(Time.get_ticks_usec())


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


func _wait_until(predicate: Callable, timeout_msec: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_msec
	while Time.get_ticks_msec() < deadline:
		if bool(predicate.call()):
			return true
		await get_tree().process_frame
	return bool(predicate.call())


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	_saved_env = OS.get_environment(ENV_KEY_NAME)
	var env_key: String = _make_fake_key("TESTENVONLY")
	OS.set_environment(ENV_KEY_NAME, env_key)

	var ok_fixture: String = _read_text("res://tests/fixtures/ai_provider/openai_ok_sample.json")
	var reject_429_fixture: String = _read_text("res://tests/fixtures/ai_provider/openai_reject_429_sample.json")
	_assert_true("LLM02_fixtures_loaded", not ok_fixture.is_empty() and not reject_429_fixture.is_empty())

	# 1. Identical gameplay request across OpenAiCompatible vs OpenCodeProvider adapters
	var gw := AiGateway.new()
	var dummy_key: String = _make_fake_key("TESTDUMMY")
	var openai_ad := OpenAiCompatible.new({
		"provider_id": "openai_compat_test",
		"base_url": "https://example.invalid/v1/chat/completions",
		"model_id": "test-chat-v1",
		"api_key": dummy_key,
		"transport": func(_spec: Dictionary) -> Dictionary:
			return {"status_code": 200, "body": ok_fixture, "elapsed_ms": 42},
	})
	var opencode_ad := OpenCodeProvider.new({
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
		"api_key": _make_fake_key("TESTTIMEOUT"),
		"model_id": "m1",
		"transport": func(_spec: Dictionary) -> Dictionary: return {"timed_out": true, "elapsed_ms": 12000},
	})
	var to_fail: Dictionary = to_ad.invoke({"request_id": "r_to", "message": "hi"})
	_assert_eq("LLM02_err_timeout", str(to_fail["error_type"]), ProviderContract.ERR_TIMEOUT)

	var bad_fail: Dictionary = openai_ad.parse_http_response(200, "{not json", false, 8)
	_assert_eq("LLM02_err_bad_response", str(bad_fail["error_type"]), ProviderContract.ERR_BAD_RESPONSE)

	var no_struct_ad := OpenAiCompatible.new({
		"api_key": _make_fake_key("TESTNOSTRUCT"),
		"model_id": "plain-text-model",
		"supports_structured_output": false,
	})
	var ns_fail: Dictionary = no_struct_ad.invoke({"request_id": "r_ns", "message": "hi", "require_structured": true})
	_assert_eq("LLM02_err_no_structured_output", str(ns_fail["error_type"]), ProviderContract.ERR_NO_STRUCTURED_OUTPUT)

	# 3. Secret redaction ensures keys never appear in reports/logs
	var redact_tag: String = "SECRETVALUE"
	var leaked_msg := "Authorization: Bearer %s failed" % _make_fake_key(redact_tag)
	var clean_msg: String = ProviderContract.redact_secrets(leaked_msg)
	_assert_eq("LLM02_redacted_no_bearer", clean_msg.contains(redact_tag), false)
	_assert_eq("LLM02_redacted_no_sk", clean_msg.contains("sk-"), false)

	# 4. LLM-03 credentials come from the environment only; config cannot inject a key.
	var env_probe := OpenCodeProvider.new()
	var env_info: Dictionary = env_probe.check_local_environment()
	print("LLM03_LOCAL_ENV | provider=%s | model=%s | has_credentials=%s | source=%s | remote_verified=%s | reason=%s" % [
		str(env_info["provider_id"]),
		str(env_info["model_id"]),
		str(env_info["has_credentials"]),
		str(env_info["credential_source"]),
		str(env_info["remote_verified"]),
		str(env_info["reason"]),
	])
	_assert_eq("LLM03_env_has_credentials", bool(env_info["has_credentials"]), true)
	_assert_eq("LLM03_env_no_secret_key_leaked", str(env_info).contains("sk-"), false)

	OS.set_environment(ENV_KEY_NAME, "")
	var injected_tag: String = "CONFIGINJECTED"
	var injected_key: String = _make_fake_key(injected_tag)
	var injected_probe := OpenCodeProvider.new({"api_key": injected_key})
	var injected_info: Dictionary = injected_probe.check_local_environment()
	_assert_eq("LLM03_config_key_ignored", bool(injected_info["has_credentials"]), false)
	var injected_call: Dictionary = injected_probe.invoke({"request_id": "r_injected", "message": "hi"})
	_assert_eq("LLM03_config_key_cannot_auth", str(injected_call["error_type"]), ProviderContract.ERR_AUTH)
	_assert_eq("LLM03_config_key_not_logged", str(injected_call).contains(injected_tag), false)
	OS.set_environment(ENV_KEY_NAME, env_key)

	# 5. An async-only adapter must reject the old synchronous path without blocking.
	var local_transport := AiHttpTransport.new(self, {"timeout_seconds": 3})
	local_transport.set_local_sender(func(_spec: Dictionary) -> Dictionary:
		return {"status_code": 200, "body": ok_fixture, "elapsed_ms": 9}
	)
	var async_ad := OpenAiCompatible.new({
		"provider_id": "local_async",
		"model_id": "async-model",
		"base_url": "https://example.invalid/v1/chat/completions",
		"api_key": _make_fake_key("TESTASYNC"),
		"async_transport": local_transport,
	})
	var t_sync_start: int = Time.get_ticks_usec()
	var sync_res: Dictionary = async_ad.invoke({"request_id": "r_sync", "message": "hi"})
	var sync_elapsed_ms: float = float(Time.get_ticks_usec() - t_sync_start) / 1000.0
	_assert_eq("LLM02_async_only_sync_rejected", str(sync_res["error_type"]), ProviderContract.ERR_ASYNC_REQUIRED)
	_assert_true("LLM02_async_only_sync_non_blocking", sync_elapsed_ms < 100.0, "%.3fms" % sync_elapsed_ms)

	# 6. Async result through the real transport state machine with a local sender.
	var async_results: Array[Dictionary] = []
	async_ad.invoke_async({"request_id": "r_async_local", "message": "hi"}, func(res: Dictionary) -> void:
		async_results.append(res)
	)
	var local_done: bool = await _wait_until(func() -> bool: return not async_results.is_empty(), 1000)
	_assert_true("LLM02_async_local_completed", local_done)
	if local_done:
		_assert_eq("LLM02_async_local_ok", bool(async_results[0]["ok"]), true)
		_assert_true("LLM02_async_local_text", str(async_results[0]["text"]).contains("上游连续降雨"))
		_assert_eq("LLM02_async_local_unknown_usage", bool((async_results[0]["usage"] as Dictionary).get("known", true)), false)
		_assert_eq("LLM02_async_local_no_secret", str(async_results[0]).contains("sk-"), false)

	# 7. Real HTTPRequest against a loopback server with a controlled fixture.
	var server := LocalHttpServer.new()
	add_child(server)
	var port: int = server.start(ok_fixture, 200, 0)
	_assert_true("LLM02_local_http_started", port > 0, "port=%d" % port)
	if port > 0:
		var http_transport := AiHttpTransport.new(self, {"timeout_seconds": 3})
		var http_ad := OpenAiCompatible.new({
			"provider_id": "loopback_http",
			"model_id": "loopback-model",
			"api_key": _make_fake_key("TESTLOOPBACK"),
			"base_url": "http://127.0.0.1:%d/v1/chat/completions" % port,
			"async_transport": http_transport,
		})
		var http_results: Array[Dictionary] = []
		http_ad.invoke_async({"request_id": "r_http", "message": "hi"}, func(res: Dictionary) -> void:
			http_results.append(res)
		)
		var http_done: bool = await _wait_until(func() -> bool: return not http_results.is_empty(), 3000)
		_assert_true("LLM02_async_http_completed", http_done)
		_assert_eq("LLM02_async_http_server_requests", server.requests_received, 1)
		if http_done:
			_assert_eq("LLM02_async_http_ok", bool(http_results[0]["ok"]), true)
			_assert_true("LLM02_async_http_text", str(http_results[0]["text"]).contains("上游连续降雨"))
			_assert_eq("LLM02_async_http_no_secret", str(http_results[0]).contains("sk-"), false)
			_assert_eq("LLM02_async_http_transport_idle", http_transport.get_in_flight_count(), 0)

	# 8. Cancellation: no callback after cancel, and the transport forgets the request.
	server.stop()
	port = server.start(ok_fixture, 200, 500)
	_assert_true("LLM02_cancel_server_started", port > 0, "port=%d" % port)
	if port > 0:
		var cancel_transport := AiHttpTransport.new(self, {"timeout_seconds": 3})
		var cancel_ad := OpenAiCompatible.new({
			"provider_id": "loopback_cancel",
			"model_id": "loopback-model",
			"api_key": _make_fake_key("TESTCANCEL"),
			"base_url": "http://127.0.0.1:%d/v1/chat/completions" % port,
			"async_transport": cancel_transport,
		})
		var cancel_results: Array[Dictionary] = []
		cancel_ad.invoke_async({"request_id": "r_cancel", "message": "hi"}, func(res: Dictionary) -> void:
			cancel_results.append(res)
		)
		var accepted: bool = await _wait_until(func() -> bool: return server.requests_received > 0, 1500)
		_assert_true("LLM02_cancel_request_reached_server", accepted)
		var cancel_start_us: int = Time.get_ticks_usec()
		cancel_ad.cancel_request("r_cancel")
		var cancel_elapsed_ms: float = float(Time.get_ticks_usec() - cancel_start_us) / 1000.0
		_assert_true("LLM02_cancel_non_blocking", cancel_elapsed_ms < 200.0, "%.3fms" % cancel_elapsed_ms)
		_assert_eq("LLM02_cancel_transport_idle_now", cancel_transport.get_in_flight_count(), 0)
		await get_tree().create_timer(0.7).timeout
		_assert_eq("LLM02_cancel_no_late_callback", cancel_results.size(), 0)

	# 9. Plain http outside loopback must be refused before any host work.
	var guard_transport := AiHttpTransport.new(null)
	var guard_res: Dictionary = guard_transport.send("r_guard", {"url": "http://example.com/v1", "body": {}}, Callable())
	_assert_eq("LLM02_insecure_url_blocked", str(guard_res.get("reason", "")), "insecure_or_invalid_url_blocked")

	server.stop()
	server.queue_free()
	OS.set_environment(ENV_KEY_NAME, _saved_env)
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_PROVIDER_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
