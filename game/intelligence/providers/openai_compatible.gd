## Godot 4.5+ · res://tests/test_ai_provider_e2e.tscn
## OpenAI-compatible Chat Completions protocol adapter (URL, auth, payload, cancellation, parsing).
## Receives minimal sanitized context only; no TownScene dependency or secret logging.
extends RefCounted

const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")

var provider_id: String = "openai_compatible"
var base_url: String = ""
var model_id: String = ""
var _api_key: String = ""
var _supports_structured: bool = true
var _cancelled_ids: Dictionary = {}
var _transport: Callable = Callable()
var _async_transport: Object = null


func _init(cfg: Dictionary = {}) -> void:
	provider_id = str(cfg.get("provider_id", "openai_compatible"))
	base_url = str(cfg.get("base_url", ""))
	model_id = str(cfg.get("model_id", ""))
	_api_key = str(cfg.get("api_key", ""))
	_supports_structured = bool(cfg.get("supports_structured_output", true))
	if cfg.get("transport") is Callable:
		_transport = cfg["transport"] as Callable
	if cfg.get("async_transport") is Object:
		_async_transport = cfg["async_transport"] as Object


func set_transport(fn: Callable) -> void:
	_transport = fn


func set_async_transport(transport: Object) -> void:
	_async_transport = transport


func has_async_transport() -> bool:
	return _async_transport != null and _async_transport.has_method("send")


func get_capabilities() -> Dictionary:
	return {
		"provider_id": provider_id,
		"model_id": model_id,
		"structured_output": _supports_structured,
		"streaming": false,
		"has_credentials": not _api_key.is_empty(),
		"async_transport": has_async_transport(),
		"sync_transport": _transport.is_valid(),
	}


func cancel_request(request_id: String) -> void:
	if not request_id.is_empty():
		_cancelled_ids[request_id] = true
	if _async_transport != null and _async_transport.has_method("cancel"):
		_async_transport.call("cancel", request_id)


func is_cancelled(request_id: String) -> bool:
	return bool(_cancelled_ids.get(request_id, false))


## Builds minimal HTTP payload without exposing local secrets or whole game saves.
func build_http_request_spec(minimal_ctx: Dictionary) -> Dictionary:
	var messages: Array[Dictionary] = [
		{"role": "system", "content": str(minimal_ctx.get("system_prompt", "你是像素小镇的居民，只根据已知事实作答。"))},
		{"role": "user", "content": str(minimal_ctx.get("message", ""))},
	]
	var body: Dictionary = {
		"model": model_id,
		"messages": messages,
		"temperature": float(minimal_ctx.get("temperature", 0.4)),
	}
	if minimal_ctx.has("max_tokens"):
		body["max_tokens"] = clampi(int(minimal_ctx.get("max_tokens", 64)), 1, 4096)
	if bool(minimal_ctx.get("require_structured", false)) and _supports_structured:
		body["response_format"] = {"type": "json_object"}
	return {
		"url": base_url,
		"headers": [
			"Content-Type: application/json",
			"Authorization: Bearer %s" % _api_key if not _api_key.is_empty() else "",
		],
		"body": body,
		"timeout_seconds": clampf(float(minimal_ctx.get("timeout_seconds", 12)), 1.0, 60.0),
	}


## Parses an HTTP response payload into normalized ProviderContract output, preserving unknown usage.
func parse_http_response(http_status: int, body_text: String, require_structured: bool = false, elapsed_ms: int = 0) -> Dictionary:
	if require_structured and not _supports_structured:
		return ProviderContract.make_provider_result(
			false,
			provider_id,
			model_id,
			"",
			ProviderContract.ERR_NO_STRUCTURED_OUTPUT,
			{"elapsed_ms": elapsed_ms, "reason": "provider_lacks_structured_output"}
		)

	var err_cls: String = ProviderContract.classify_http_status(http_status)
	if not err_cls.is_empty():
		return ProviderContract.make_provider_result(
			false,
			provider_id,
			model_id,
			"",
			err_cls,
			{"elapsed_ms": elapsed_ms, "reason": "http_%d_%s" % [http_status, err_cls]}
		)

	var jp := JSON.new()
	if jp.parse(body_text) != OK or not (jp.data is Dictionary):
		return ProviderContract.make_provider_result(
			false,
			provider_id,
			model_id,
			"",
			ProviderContract.ERR_BAD_RESPONSE,
			{"elapsed_ms": elapsed_ms, "reason": "invalid_json_body"}
		)

	var root: Dictionary = jp.data as Dictionary
	var choices_v: Variant = root.get("choices", [])
	if not (choices_v is Array) or (choices_v as Array).is_empty():
		return ProviderContract.make_provider_result(
			false,
			provider_id,
			model_id,
			"",
			ProviderContract.ERR_BAD_RESPONSE,
			{"elapsed_ms": elapsed_ms, "reason": "missing_choices"}
		)

	var first: Variant = (choices_v as Array)[0]
	var msg: Dictionary = (first as Dictionary).get("message", {}) if (first is Dictionary and (first as Dictionary).get("message") is Dictionary) else {}
	var text: String = str(msg.get("content", "")).strip_edges()
	if text.is_empty():
		return ProviderContract.make_provider_result(
			false,
			provider_id,
			model_id,
			"",
			ProviderContract.ERR_BAD_RESPONSE,
			{"elapsed_ms": elapsed_ms, "reason": "empty_assistant_content"}
		)

	var usage: Dictionary = {"known": false}
	if root.get("usage") is Dictionary:
		var u_raw: Dictionary = root["usage"] as Dictionary
		if u_raw.has("prompt_tokens") and u_raw.has("completion_tokens"):
			usage = {
				"known": true,
				"prompt_tokens": int(u_raw["prompt_tokens"]),
				"completion_tokens": int(u_raw["completion_tokens"]),
				"total_tokens": int(u_raw.get("total_tokens", int(u_raw["prompt_tokens"]) + int(u_raw["completion_tokens"]))),
			}

	var structured: Dictionary = {}
	if require_structured:
		var js := JSON.new()
		if js.parse(text) != OK or not (js.data is Dictionary):
			return ProviderContract.make_provider_result(
				false,
				provider_id,
				model_id,
				"",
				ProviderContract.ERR_NO_STRUCTURED_OUTPUT,
				{"elapsed_ms": elapsed_ms, "reason": "non_json_structured_reply", "usage": usage}
			)
		structured = js.data as Dictionary

	var cands: Array[Dictionary] = []
	if structured.get("candidates") is Array:
		for c_v in structured["candidates"]:
			if c_v is Dictionary:
				cands.append((c_v as Dictionary).duplicate(true))
	elif not structured.is_empty():
		cands.append(structured.duplicate(true))

	return ProviderContract.make_provider_result(
		true,
		provider_id,
		model_id,
		text,
		ProviderContract.ERR_NONE,
		{"elapsed_ms": elapsed_ms, "usage": usage, "structured": structured, "candidates": cands}
	)


## Dispatches minimal request to configured transport callable (or returns unconfigured auth/unavailable error).
func invoke(minimal_ctx: Dictionary) -> Dictionary:
	var req_id: String = str(minimal_ctx.get("request_id", ""))
	if is_cancelled(req_id):
		return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_UNAVAILABLE, {"reason": "request_cancelled"})
	var require_struct: bool = bool(minimal_ctx.get("require_structured", false))
	if require_struct and not _supports_structured:
		return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_NO_STRUCTURED_OUTPUT, {"reason": "provider_lacks_structured_output"})
	if not _transport.is_valid():
		if has_async_transport():
			return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_ASYNC_REQUIRED, {"reason": "caller_must_use_invoke_async"})
		if _api_key.is_empty():
			return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_AUTH, {"reason": "missing_api_key"})
		return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_UNAVAILABLE, {"reason": "no_transport_bound"})

	var spec: Dictionary = build_http_request_spec(minimal_ctx)
	var raw_res: Variant = _transport.call(spec)
	if is_cancelled(req_id):
		return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_UNAVAILABLE, {"reason": "request_cancelled"})
	if not (raw_res is Dictionary):
		return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_BAD_RESPONSE, {"reason": "invalid_transport_response"})
	return parse_transport_result(raw_res as Dictionary, require_struct)


## Starts a non-blocking request. The callback receives exactly one result in the same
## shape as invoke(), unless the request is cancelled first.
func invoke_async(minimal_ctx: Dictionary, on_done: Callable) -> void:
	var req_id: String = str(minimal_ctx.get("request_id", ""))
	if req_id.is_empty():
		_defer_failure(on_done, ProviderContract.ERR_BAD_RESPONSE, "missing_request_id")
		return
	if is_cancelled(req_id):
		return
	if not has_async_transport():
		_defer_failure(on_done, ProviderContract.ERR_ASYNC_REQUIRED, "no_async_transport_bound")
		return
	var require_struct: bool = bool(minimal_ctx.get("require_structured", false))
	if require_struct and not _supports_structured:
		_defer_failure(on_done, ProviderContract.ERR_NO_STRUCTURED_OUTPUT, "provider_lacks_structured_output")
		return

	var spec: Dictionary = build_http_request_spec(minimal_ctx)
	var transport: Object = _async_transport
	var cb := func(raw_v: Variant) -> void:
		if is_cancelled(req_id):
			return
		var raw: Dictionary = raw_v as Dictionary if raw_v is Dictionary else {"transport_error": "invalid_transport_response"}
		if on_done.is_valid():
			on_done.call(parse_transport_result(raw, require_struct))
	var start_v: Variant = transport.call("send", req_id, spec, cb)
	var start: Dictionary = start_v as Dictionary if start_v is Dictionary else {"ok": false, "reason": "invalid_transport_start"}
	if not bool(start.get("ok", false)):
		_defer_failure(on_done, ProviderContract.ERR_UNAVAILABLE, str(start.get("reason", "transport_start_failed")))


## Converts a raw transport dictionary into the provider result contract.
func parse_transport_result(raw: Dictionary, require_structured: bool = false) -> Dictionary:
	var elapsed_ms: int = int(raw.get("elapsed_ms", 0))
	if bool(raw.get("timed_out", false)):
		return ProviderContract.make_provider_result(false, provider_id, model_id, "", ProviderContract.ERR_TIMEOUT, {"elapsed_ms": elapsed_ms, "reason": "transport_timeout"})
	var transport_error: String = str(raw.get("transport_error", ""))
	if not transport_error.is_empty():
		var err_type: String = ProviderContract.ERR_UNAVAILABLE
		if transport_error == "timeout":
			err_type = ProviderContract.ERR_TIMEOUT
		elif transport_error == "cancelled":
			err_type = ProviderContract.ERR_CANCELLED
		return ProviderContract.make_provider_result(false, provider_id, model_id, "", err_type, {"elapsed_ms": elapsed_ms, "reason": transport_error})
	return parse_http_response(
		int(raw.get("status_code", 500)),
		str(raw.get("body", "")),
		require_structured,
		elapsed_ms
	)


func _defer_failure(on_done: Callable, error_type: String, reason: String) -> void:
	var res: Dictionary = ProviderContract.make_provider_result(false, provider_id, model_id, "", error_type, {"reason": reason})
	call_deferred("_emit_result", on_done, res)


func _emit_result(on_done: Callable, res: Dictionary) -> void:
	if on_done.is_valid():
		on_done.call(res)
