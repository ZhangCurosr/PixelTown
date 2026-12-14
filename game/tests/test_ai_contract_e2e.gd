# Usage: godot --headless --path game res://tests/test_ai_contract_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-01 AI request/response/gateway contracts (ok, fallback, cancelled, stale,
# missing character, expired deadline, late duplicate reply, and deep-copied input isolation).
extends Node

const AiRequest = preload("res://intelligence/ai_request.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const AiGateway = preload("res://intelligence/ai_gateway.gd")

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


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var gw := AiGateway.new()
	gw.reset_session("save_A", 42, 7)

	# 1. Valid dialogue request + deep-copy isolation against caller post-submit mutation
	var caller_payload: Dictionary = {
		"task": "character_dialogue",
		"character_id": 1024,
		"message": "你为什么喜欢秋天？",
		"priority": "interactive",
		"input": {"facts": ["wheat_harvest"], "nested": {"mood": "warm"}},
	}
	var sub_ok: Dictionary = gw.submit(caller_payload, 1000)
	_assert_eq("LLM01_valid_submit_ok", bool(sub_ok["ok"]), true)
	var rid_ok: String = str(sub_ok["request_id"])
	# Mutate caller dict AFTER queueing -> queued request must stay untouched!
	caller_payload["message"] = "TAMPERED"
	(caller_payload["input"] as Dictionary)["facts"].append("SECRET")
	((caller_payload["input"] as Dictionary)["nested"] as Dictionary)["mood"] = "corrupt"
	var queued_snap: Dictionary = gw.get_queued_request(rid_ok)
	_assert_eq("LLM01_isolated_message", str(queued_snap["message"]), "你为什么喜欢秋天？")
	_assert_eq("LLM01_isolated_nested_facts", (queued_snap["input"]["facts"] as Array).size(), 1)
	_assert_eq("LLM01_isolated_nested_mood", str(queued_snap["input"]["nested"]["mood"]), "warm")
	_assert_eq("LLM01_filled_session_id", str(queued_snap["session_id"]), "save_A")
	_assert_eq("LLM01_filled_world_step", int(queued_snap["world_step"]), 42)
	_assert_eq("LLM01_filled_context_version", int(queued_snap["context_version"]), 7)
	_assert_eq("LLM01_filled_prompt_version", str(queued_snap["prompt_version"]), "v1")
	_assert_eq("LLM01_filled_schema_version", str(queued_snap["schema_version"]), "v1")
	_assert_eq("LLM01_deadline_after_created", int(queued_snap["deadline_msec"]) > int(queued_snap["created_msec"]), true)

	var resp_ok: Dictionary = gw.resolve_completion(rid_ok, {
		"status": AiResponse.STATUS_OK,
		"text": "秋收时麦香四溢。",
		"candidates": [{"action": "smile", "reason": "harvest"}],
	}, 1150)
	_assert_eq("LLM01_ok_status", str(resp_ok["status"]), AiResponse.STATUS_OK)
	_assert_eq("LLM01_ok_request_id", str(resp_ok["request_id"]), rid_ok)
	_assert_eq("LLM01_ok_candidates_1", (resp_ok["candidates"] as Array).size(), 1)

	# Late duplicate response sharing same request_id -> must be stale!
	var resp_late_dup: Dictionary = gw.resolve_completion(rid_ok, {"status": AiResponse.STATUS_OK, "text": "LATE_ECHO"}, 1200)
	_assert_eq("LLM01_late_same_id_is_stale", str(resp_late_dup["status"]), AiResponse.STATUS_STALE)
	_assert_true("LLM01_late_reason_present", not str(resp_late_dup["reason"]).is_empty(), str(resp_late_dup["reason"]))

	# 2. Missing character -> fallback outcome
	var sub_no_char: Dictionary = gw.submit({"task": "character_dialogue", "message": "你好", "priority": "interactive"}, 1300)
	_assert_eq("LLM01_missing_char_rejected", bool(sub_no_char["ok"]), false)
	var resp_fb: Dictionary = sub_no_char["response"]
	_assert_eq("LLM01_missing_char_status_fallback", str(resp_fb["status"]), AiResponse.STATUS_FALLBACK)
	_assert_eq("LLM01_missing_char_reason", str(resp_fb["reason"]), "missing_character_id")

	# 3. Expired deadline -> stale outcome
	var sub_exp: Dictionary = gw.submit({"task": "character_dialogue", "character_id": 1, "message": "超时?", "timeout_msec": 500}, 2000)
	var rid_exp: String = str(sub_exp["request_id"])
	var resp_exp: Dictionary = gw.resolve_completion(rid_exp, {"status": AiResponse.STATUS_OK, "text": "too late"}, 2600)
	_assert_eq("LLM01_expired_status_stale", str(resp_exp["status"]), AiResponse.STATUS_STALE)
	_assert_eq("LLM01_expired_reason", str(resp_exp["reason"]), "deadline_expired")

	# 4. Cancelled request -> cancelled outcome, and late reply on same ID -> stale!
	var sub_can: Dictionary = gw.submit({"task": "character_dialogue", "character_id": 2, "message": "取消测试"}, 3000)
	var rid_can: String = str(sub_can["request_id"])
	var resp_can: Dictionary = gw.cancel(rid_can, "dialog_closed")
	_assert_eq("LLM01_cancel_status", str(resp_can["status"]), AiResponse.STATUS_CANCELLED)
	var resp_after_can: Dictionary = gw.resolve_completion(rid_can, {"status": AiResponse.STATUS_OK, "text": "ghost"}, 3100)
	_assert_eq("LLM01_after_cancel_late_is_stale", str(resp_after_can["status"]), AiResponse.STATUS_STALE)

	# 5. Session switch invalidates in-flight request from old save -> stale!
	var sub_old: Dictionary = gw.submit({"task": "character_dialogue", "character_id": 3, "message": "切档测试"}, 4000)
	var rid_old: String = str(sub_old["request_id"])
	var ev_cnt: int = gw.reset_session("save_B", 1, 1)
	_assert_eq("LLM01_session_switch_cancelled_1", ev_cnt, 1)
	var resp_old: Dictionary = gw.resolve_completion(rid_old, {"status": AiResponse.STATUS_OK, "text": "old_save"}, 4100)
	_assert_eq("LLM01_session_switch_late_is_stale", str(resp_old["status"]), AiResponse.STATUS_STALE)

	# Confirm all 4 terminal statuses are pairwise distinct
	var statuses: Dictionary = {
		AiResponse.STATUS_OK: true,
		AiResponse.STATUS_FALLBACK: true,
		AiResponse.STATUS_CANCELLED: true,
		AiResponse.STATUS_STALE: true,
	}
	_assert_eq("LLM01_four_distinct_statuses", statuses.size(), 4)

	if _failures.is_empty():
		print("ALL_AI_CONTRACT_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
