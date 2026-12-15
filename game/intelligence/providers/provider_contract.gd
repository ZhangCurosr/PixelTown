## Godot 4.5+ · res://tests/test_ai_provider_e2e.tscn
## Shared AI provider interface contract, error taxonomy, capability flags, and secret redaction.
## No TownScene dependencies.
extends RefCounted

const ERR_NONE: String = ""
const ERR_AUTH: String = "auth_error"
const ERR_RATE_LIMIT: String = "rate_limit"
const ERR_TIMEOUT: String = "timeout"
const ERR_BAD_RESPONSE: String = "bad_response"
const ERR_UNAVAILABLE: String = "service_unavailable"
const ERR_NO_STRUCTURED_OUTPUT: String = "no_structured_output"
const ERR_ASYNC_REQUIRED: String = "async_required"
const ERR_CANCELLED: String = "cancelled"


static func redact_secrets(raw_text: String) -> String:
	var out: String = raw_text
	var rx_bearer := RegEx.new()
	rx_bearer.compile("(?i)Bearer\\s+[A-Za-z0-9._\\-]{6,}")
	out = rx_bearer.sub(out, "Bearer [REDACTED]", true)
	var rx_sk := RegEx.new()
	rx_sk.compile("\\bsk-[A-Za-z0-9_\\-]{8,}\\b")
	out = rx_sk.sub(out, "[REDACTED_KEY]", true)
	return out


static func make_provider_result(
	ok: bool,
	provider_id: String,
	model_id: String,
	text: String = "",
	error_type: String = ERR_NONE,
	meta: Dictionary = {}
) -> Dictionary:
	var usage: Dictionary = {"known": false}
	if meta.get("usage") is Dictionary and bool((meta["usage"] as Dictionary).get("known", false)):
		usage = (meta["usage"] as Dictionary).duplicate(true)
	var structured: Dictionary = (meta["structured"] as Dictionary).duplicate(true) if meta.get("structured") is Dictionary else {}
	var candidates: Array[Dictionary] = []
	if meta.get("candidates") is Array:
		for c_v in meta["candidates"]:
			if c_v is Dictionary:
				candidates.append((c_v as Dictionary).duplicate(true))
	return {
		"ok": ok,
		"provider_id": provider_id,
		"model_id": model_id,
		"text": text,
		"structured": structured,
		"candidates": candidates,
		"error_type": error_type,
		"reason": str(meta.get("reason", error_type)),
		"elapsed_ms": maxi(0, int(meta.get("elapsed_ms", 0))),
		"usage": usage,
	}


static func classify_http_status(http_status: int) -> String:
	if http_status == 401 or http_status == 403:
		return ERR_AUTH
	if http_status == 429:
		return ERR_RATE_LIMIT
	if http_status == 408 or http_status == 504:
		return ERR_TIMEOUT
	if http_status == 503:
		return ERR_UNAVAILABLE
	if http_status >= 400 or http_status < 200:
		return ERR_BAD_RESPONSE
	return ERR_NONE
