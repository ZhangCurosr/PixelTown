## Godot 4.5+ · res://tests/test_ai_validation_e2e.tscn
## Safe JSON parser and single-candidate proposal normalizer without C++ parse_string error spam.
extends RefCounted


static func parse_proposal(raw_text: String) -> Dictionary:
	var jp := JSON.new()
	if jp.parse(raw_text) != OK or not (jp.data is Dictionary):
		return {"ok": false, "reason": "invalid_json", "candidate": {}}

	var root: Dictionary = jp.data as Dictionary
	var action: String = str(root.get("action", root.get("goal", ""))).strip_edges()
	var candidates_v: Variant = root.get("candidates", [])
	var cand: Dictionary = {}
	if action.is_empty() and candidates_v is Array and not (candidates_v as Array).is_empty():
		var first_c: Variant = (candidates_v as Array)[0]
		if first_c is Dictionary:
			cand = (first_c as Dictionary).duplicate(true)
			action = str(cand.get("action", cand.get("goal", ""))).strip_edges()
	else:
		cand = root.duplicate(true)

	if action.is_empty():
		return {"ok": false, "reason": "missing_action", "candidate": {}}

	cand["action"] = action
	return {"ok": true, "reason": "", "candidate": cand}
