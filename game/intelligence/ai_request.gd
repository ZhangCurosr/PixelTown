## Godot 4.5+ · res://tests/test_ai_contract_e2e.tscn
## AI request builder, priority normalization, and deep-copied input isolation.
## No network calls, provider protocols, or scene dependencies.
extends RefCounted

const PRIORITY_NAMES: Dictionary = {
	"interactive": 0,
	"p0": 0,
	"question": 1,
	"p1": 1,
	"story": 2,
	"diplomacy": 2,
	"p2": 2,
	"planning": 3,
	"p3": 3,
	"summary": 4,
	"newspaper": 4,
	"p4": 4,
	"ambient": 5,
	"chatter": 5,
	"p5": 5,
}

const CHARACTER_REQUIRED_TASKS: Dictionary = {
	"character_dialogue": true,
	"dialogue": true,
	"reflection": true,
	"planning": true,
}

const DEFAULT_TIMEOUT_MSEC: int = 12000


static func normalize_priority(raw_prio: Variant) -> int:
	if raw_prio is int:
		return clampi(int(raw_prio), 0, 5)
	var key: String = str(raw_prio).strip_edges().to_lower()
	return int(PRIORITY_NAMES.get(key, 3))


static func validate_caller_input(caller_input: Dictionary) -> Dictionary:
	var task: String = str(caller_input.get("task", "")).strip_edges()
	if task.is_empty():
		return {"ok": false, "reason": "missing_task"}
	var cid: int = int(caller_input.get("character_id", 0))
	if CHARACTER_REQUIRED_TASKS.has(task) and cid <= 0:
		return {"ok": false, "reason": "missing_character_id"}
	return {"ok": true, "reason": ""}


## Deep-copies caller_input and stamps session, step, request_id, versions, and real-time deadline.
static func build_request(caller_input: Dictionary, gateway_meta: Dictionary) -> Dictionary:
	var copied_input: Dictionary = caller_input.duplicate(true)
	var task: String = str(copied_input.get("task", "character_dialogue")).strip_edges()
	var cid: int = int(copied_input.get("character_id", 0))
	var now_msec: int = int(gateway_meta.get("now_msec", 0))
	var timeout_ms: int = maxi(100, int(copied_input.get("timeout_msec", gateway_meta.get("timeout_msec", DEFAULT_TIMEOUT_MSEC))))

	var payload_dict: Dictionary = {}
	if copied_input.get("input") is Dictionary:
		payload_dict = (copied_input["input"] as Dictionary).duplicate(true)
	if copied_input.has("message") and not payload_dict.has("message"):
		payload_dict["message"] = str(copied_input["message"])

	return {
		"request_id": str(gateway_meta.get("request_id", "")),
		"task": task,
		"character_id": cid,
		"priority": normalize_priority(copied_input.get("priority", "interactive")),
		"message": str(copied_input.get("message", payload_dict.get("message", ""))),
		"input": payload_dict,
		"session_id": str(gateway_meta.get("session_id", "default")),
		"world_step": int(gateway_meta.get("world_step", 0)),
		"context_version": int(gateway_meta.get("context_version", 1)),
		"prompt_version": str(copied_input.get("prompt_version", gateway_meta.get("prompt_version", "v1"))),
		"schema_version": str(copied_input.get("schema_version", gateway_meta.get("schema_version", "v1"))),
		"target_version": int(copied_input.get("target_version", gateway_meta.get("target_version", -1))),
		"created_msec": now_msec,
		"deadline_msec": now_msec + timeout_ms,
		"strict_context": bool(copied_input.get("strict_context", false)),
		"cancelled": false,
	}
