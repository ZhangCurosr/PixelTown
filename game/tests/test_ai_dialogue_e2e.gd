# Usage: godot --headless --path game res://tests/test_ai_dialogue_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-09 free resident dialogue (3-fact context cap, river question with/without
# upstream message, random resident identity isolation, zero hallucinated downstream assertion,
# PastoralModal ask/cancel/Esc-close-only, resident switch/offline/restart non-crosstalk, and wait/frame times).
extends Node

const DialogueTask = preload("res://intelligence/tasks/dialogue.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const OpenAiCompatible = preload("res://intelligence/providers/openai_compatible.gd")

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
	var dt := DialogueTask.new()
	dt.gateway.reset_session("dlg_s1", 10, 1)

	# 1. With upstream message vs without upstream message on "你为什么去河边"
	var snap_with_msg: Dictionary = {
		"day": 5,
		"season_name": "春季",
		"residents": {
			"1": {
				"name": "阿木", "trait_id": "industrious", "talent_id": "artisan", "job_type": "farm",
				"affinity": 30, "known_facts": {"food": 40, "wood": 50, "water": 30, "weather": "小雨"},
			},
			"7": {
				"name": "阿青", "trait_id": "cheerful", "talent_id": "timber", "job_type": "lumber_camp",
				"affinity": 10, "known_facts": {"wood": 50, "weather": "晴"},
			},
		},
		"events": [
			{"source_id": "evt_up_rain", "source_type": "rumor", "audience": "private", "visible_to": [1], "summary": "听说上游连续降雨可能涨水", "day": 5},
			{"source_id": "evt_pub_1", "source_type": "announcement", "audience": "public", "summary": "春季农耕照常", "day": 5},
		],
	}

	var r_amu_msg := dt.ask_async(1, "你为什么去河边？", snap_with_msg, Callable(), 1000)
	_assert_eq("LLM09_top3_facts_capped_at_3", (r_amu_msg.get("top3_facts", []) as Array).size(), 3)
	_assert_true("LLM09_amu_cites_upstream", str(r_amu_msg["text"]).contains("上游"))
	_assert_true("LLM09_amu_does_not_claim_seen_downstream", str(r_amu_msg["text"]).contains("下游情况还没亲眼见过"))

	# Random resident #7 WITHOUT upstream message must read own identity ("阿青"/"lumber_camp"), NOT Amu's!
	var r_rand := dt.ask_async(7, "你为什么去河边？", snap_with_msg, Callable(), 1100)
	_assert_true("LLM09_random_reads_own_name", str(r_rand["text"]).contains("阿青"))
	_assert_eq("LLM09_random_no_hallucinated_amu", str(r_rand["text"]).contains("阿木"), false)
	_assert_eq("LLM09_random_no_upstream_flood", str(r_rand["text"]).contains("上游连续降雨"), false)
	_assert_true("LLM09_random_notes_unseen_downstream", str(r_rand["text"]).contains("没见过下游"))

	# 2. Controlled remote invocation timing + game frame responsiveness
	var ok_body := '{"id":"c1","choices":[{"message":{"role":"assistant","content":"阿木：听说上游连续降雨，我先去河边看标尺，下游情况还得去了才知。"}}]}'
	dt.remote_enabled = true
	dt.router.set_models([
		{"provider_id": "openai_test", "model_id": "test-free", "authorized": true, "price_input": 0.0, "price_output": 0.0, "supports_structured_output": false},
	])
	dt.remote_adapter = OpenAiCompatible.new({
		"provider_id": "openai_test", "model_id": "test-free", "api_key": "sk-TESTDIALOGUE123",
		"transport": func(_s: Dictionary) -> Dictionary: return {"status_code": 200, "body": ok_body, "elapsed_ms": 180},
	})
	var t0_us: int = Time.get_ticks_usec()
	var r_rem := dt.ask_async(1, "你为什么去河边？", snap_with_msg, Callable(), 1200)
	var frame_us: int = Time.get_ticks_usec() - t0_us
	print("LLM09_TIMING | sim_wait_ms=%d | game_dispatch_ms=%.3f" % [int(r_rem.get("elapsed_ms", 0)), float(frame_us) / 1000.0])
	_assert_eq("LLM09_controlled_remote_ok", str(r_rem["status"]), AiResponse.STATUS_OK)

	# 3. PastoralModal UI integration: ask -> waiting -> Esc closes ONLY PastoralModal -> switch resident -> reload
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0

	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	var v2: Node2D = ctrl.get_villager_by_resident_id(2)
	v1.ai_known_messages.append({"event_id": "evt_river_up", "source_type": "rumor", "summary": "上游昨夜降下暴雨"})

	ctrl.pastoral_modal.open(0, v1)
	_assert_eq("LLM09_modal_open_v1", int(ctrl.pastoral_modal.selected_resident_id), int(v1.resident_id))

	# Ask -> response arrives cleanly offline
	var ui_r1: Dictionary = ctrl.pastoral_modal.submit_resident_question("你为什么去河边？")
	_assert_eq("LLM09_ui_v1_replied", str(ui_r1["status"]), AiResponse.STATUS_FALLBACK)
	_assert_true("LLM09_ui_v1_label_updated", str(ctrl.pastoral_modal.chat_reply_lbl.text).contains("阿木") and str(ctrl.pastoral_modal.chat_reply_lbl.text).contains("上游"))

	# Simulate Esc key -> closes ONLY PastoralModal, does NOT open pause modal!
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	ctrl._unhandled_input(esc)
	_assert_eq("LLM09_esc_closed_pastoral", ctrl.pastoral_modal.is_open(), false)
	_assert_eq("LLM09_esc_did_not_open_pause", ctrl.pause_modal.visible if ctrl.pause_modal != null else false, false)

	# Re-open on v1 with deferred pending request, then switch to v2 -> old reply must NOT cross-talk!
	ctrl.pastoral_modal.open(0, v1)
	ctrl.pastoral_modal.dialogue_task.remote_enabled = true
	ctrl.pastoral_modal.dialogue_task.remote_adapter = dt.remote_adapter
	ctrl.pastoral_modal.dialogue_task.router = dt.router
	var pending_r: Dictionary = ctrl.pastoral_modal.submit_resident_question("稍后回答", true)
	var pending_id: String = str(pending_r.get("request_id", ""))
	_assert_eq("LLM09_ui_pending_status", str(pending_r["status"]), "pending")
	_assert_true("LLM09_ui_shows_waiting", str(ctrl.pastoral_modal.chat_status_lbl.text).contains("等待"))

	# Switch resident to v2 -> clears reply & cancels pending v1 request
	ctrl.pastoral_modal.open(0, v2)
	_assert_eq("LLM09_switch_cleared_reply", str(ctrl.pastoral_modal.chat_reply_lbl.text), "")
	var late_v1: Dictionary = ctrl.pastoral_modal.dialogue_task.complete_remote_reply(pending_id, {"ok": true, "text": "错误串台回复"})
	_assert_true("LLM09_late_v1_blocked_from_v2", str(late_v1["status"]) != AiResponse.STATUS_OK and not str(ctrl.pastoral_modal.chat_reply_lbl.text).contains("串台"))

	# Close modal & reload settlement -> clean new session, zero leftover reply
	ctrl.pastoral_modal.close()
	var snap09: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	ctrl.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = snap09
	GameData.pending_load_save = true
	var c_rel: Node = packed.instantiate()
	add_child(c_rel)
	GameData.pending_load_save = false
	c_rel.time_scale = 0.0
	c_rel.pastoral_modal.open(0, c_rel.get_villager_by_resident_id(2))
	_assert_eq("LLM09_reloaded_clean_chat_box", str(c_rel.pastoral_modal.chat_reply_lbl.text), "")
	var rel_r2: Dictionary = c_rel.pastoral_modal.submit_resident_question("你最近忙什么？")
	_assert_true("LLM09_reloaded_v2_answers_own_name", str(rel_r2["text"]).contains(str(c_rel.get_villager_by_resident_id(2).villager_name)))

	c_rel.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_DIALOGUE_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
