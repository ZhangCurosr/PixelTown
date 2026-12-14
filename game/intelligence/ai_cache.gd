## Godot 4.5+ · res://tests/test_ai_budget_e2e.tscn
## Deterministic AI response cache keyed by session, character, facts, prompt, schema, model, and input.
## Cache hits return display text/metadata only and never re-execute action proposals.
extends RefCounted

const MAX_ENTRIES: int = 256

var _entries: Dictionary = {} # cache_key -> cached record
var _order: Array[String] = []


static func compute_key(req: Dictionary, facts_version: String, model_id: String) -> String:
	var raw: String = JSON.stringify({
		"session_id": str(req.get("session_id", "")),
		"character_id": int(req.get("character_id", 0)),
		"task": str(req.get("task", "")),
		"facts_version": facts_version,
		"prompt_version": str(req.get("prompt_version", "v1")),
		"schema_version": str(req.get("schema_version", "v1")),
		"model_id": model_id,
		"message": str(req.get("message", "")),
		"input": req.get("input", {}),
	})
	return raw.sha256_text()


func put(req: Dictionary, facts_version: String, model_id: String, response: Dictionary) -> String:
	var key: String = compute_key(req, facts_version, model_id)
	var stored: Dictionary = response.duplicate(true)
	stored["cached_hit"] = true
	stored["can_execute_proposal"] = false
	if not _entries.has(key):
		_order.append(key)
		while _order.size() > MAX_ENTRIES:
			var oldest: String = _order.pop_front()
			_entries.erase(oldest)
	_entries[key] = stored
	return key


func lookup(req: Dictionary, facts_version: String, model_id: String) -> Dictionary:
	var key: String = compute_key(req, facts_version, model_id)
	if not _entries.has(key):
		return {"hit": false, "key": key, "response": {}}
	var out: Dictionary = (_entries[key] as Dictionary).duplicate(true)
	out["cached_hit"] = true
	out["can_execute_proposal"] = false
	return {"hit": true, "key": key, "response": out}


func invalidate_all() -> void:
	_entries.clear()
	_order.clear()
