## Godot 4.5+ · res://tests/test_ai_contract_e2e.tscn
## Canonical AI response contract distinguishing ok, fallback, cancelled, and stale outcomes.
## No network calls, provider protocols, or scene dependencies.
extends RefCounted

const STATUS_OK: String = "ok"
const STATUS_FALLBACK: String = "fallback"
const STATUS_CANCELLED: String = "cancelled"
const STATUS_STALE: String = "stale"

const VALID_STATUSES: Dictionary = {
	STATUS_OK: true,
	STATUS_FALLBACK: true,
	STATUS_CANCELLED: true,
	STATUS_STALE: true,
}


static func make_response(
	request_id: String,
	status: String,
	text: String = "",
	candidates: Array = [],
	reason: String = "",
	meta: Dictionary = {}
) -> Dictionary:
	var norm_status: String = status if VALID_STATUSES.has(status) else STATUS_FALLBACK
	var cand_copy: Array[Dictionary] = []
	for c_v in candidates:
		if c_v is Dictionary:
			cand_copy.append((c_v as Dictionary).duplicate(true))
	var proposal: Dictionary = cand_copy[0].duplicate(true) if not cand_copy.is_empty() else {}
	if meta.get("proposal") is Dictionary and proposal.is_empty():
		proposal = (meta["proposal"] as Dictionary).duplicate(true)
	return {
		"request_id": request_id,
		"status": norm_status,
		"text": text,
		"candidates": cand_copy,
		"proposal": proposal,
		"reason": reason,
		"provider_id": str(meta.get("provider_id", "")),
		"model_id": str(meta.get("model_id", "")),
		"elapsed_ms": int(meta.get("elapsed_ms", 0)),
		"usage": (meta["usage"] as Dictionary).duplicate(true) if meta.get("usage") is Dictionary else {"known": false},
		"session_id": str(meta.get("session_id", "")),
	}
