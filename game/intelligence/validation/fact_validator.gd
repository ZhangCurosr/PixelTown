## Godot 4.5+ · res://tests/test_ai_validation_e2e.tscn
## Verifies AI proposal character IDs and source_ids against the session's whitelisted context.
extends RefCounted


static func validate_facts(candidate: Dictionary, context: Dictionary, req: Dictionary) -> Dictionary:
	var expected_cid: int = int(req.get("character_id", 0))
	if candidate.has("character_id") and int(candidate["character_id"]) != expected_cid:
		return {"ok": false, "reason": "character_id_mismatch"}

	var cited_sources: Variant = candidate.get("source_ids", [])
	if cited_sources is Array and not (cited_sources as Array).is_empty():
		var visible_ids: Dictionary = {}
		var evs: Variant = context.get("visible_events", [])
		if evs is Array:
			for ev in evs as Array:
				if ev is Dictionary:
					var sid: String = str((ev as Dictionary).get("source_id", ""))
					if not sid.is_empty():
						visible_ids[sid] = true
		for s_v in cited_sources as Array:
			var s_str: String = str(s_v)
			if not visible_ids.has(s_str):
				return {"ok": false, "reason": "unverified_source_id:%s" % s_str}

	return {"ok": true, "reason": ""}
