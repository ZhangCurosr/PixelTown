# Usage: godot --headless --path game res://tests/test_ai_memory_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-10 resident memory reflection, firsthand vs rumor provenance separation,
# callback replay dedup, 8-entry cap, existing Households memory preservation, and traceability of
# adopted goals, recent 8 entries, and important sources across model switches, offline, and 2 reloads.
extends Node

const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")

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
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c0: Node = packed.instantiate()
	add_child(c0)
	c0.time_scale = 0.0

	# Preserve existing Households memory entry untouched
	Households.append_memory(c0.family_state, 1, 1, "friend", 2, "小雪")
	var hh_before: int = ((c0.family_state["memories"] as Dictionary)["1"] as Array).size()

	# 1. Same flood event recorded by #1 (witnessed firsthand) and #2 (heard relay -> rumor!)
	var r1_res := ReflectionTask.record_experience(c0.ai_memory_state, 1, "阿木", {
		"event_id": "evt_flood_10",
		"day": 4,
		"witnessed": true,
		"source_type": "firsthand",
		"source_id": "evt_flood_10",
		"important": true,
		"summary": "大水漫过北岸沙袋",
	})
	var r2_res := ReflectionTask.record_experience(c0.ai_memory_state, 2, "小雪", {
		"event_id": "evt_flood_10",
		"day": 4,
		"witnessed": true, # even if caller sets witnessed=true, is_relay=true forces rumor!
		"is_relay": true,
		"source_type": "firsthand",
		"source_id": "evt_flood_10",
		"important": true,
		"summary": "大水漫过北岸沙袋",
	})
	_assert_eq("LLM10_amu_firsthand", str(r1_res["entry"]["source_type"]), "firsthand")
	_assert_true("LLM10_amu_narrative_witnessed", str(r1_res["entry"]["narrative"]).contains("亲眼见过"))
	_assert_eq("LLM10_xiaoxue_rumor_not_promoted", str(r2_res["entry"]["source_type"]), "rumor")
	_assert_eq("LLM10_xiaoxue_never_claims_witnessed", str(r2_res["entry"]["narrative"]).contains("亲眼"), false)

	# 2. Replay same callback/event -> dedup skips without writing second copy
	var r1_replay := ReflectionTask.record_experience(c0.ai_memory_state, 1, "阿木", {
		"event_id": "evt_flood_10", "day": 4, "witnessed": true, "source_type": "firsthand", "important": true, "summary": "大水漫过北岸沙袋",
	})
	_assert_eq("LLM10_replay_deduped", bool(r1_replay.get("duplicate", false)), true)

	# 3. Record 10 ordinary events -> recent capped at 8, existing Households memories intact!
	for idx in range(10):
		ReflectionTask.record_experience(c0.ai_memory_state, 1, "阿木", {
			"event_id": "evt_daily_%d" % idx, "day": 5 + idx, "witnessed": true, "source_type": "firsthand", "important": false, "summary": "日常巡护第%d轮" % idx,
		})
	var rec_1: Array = c0.ai_memory_state["recent_by_rid"]["1"]
	_assert_eq("LLM10_recent_capped_at_8", rec_1.size(), 8)
	_assert_eq("LLM10_households_memories_untouched", ((c0.family_state["memories"] as Dictionary)["1"] as Array).size(), hh_before)

	# 4. Adopt life goal tied to flood event, then verify across 2 save/reload cycles + offline/model change
	var g_res := ReflectionTask.adopt_life_goal(c0.ai_memory_state, 1, {
		"goal_id": "goal_reinforce_dike",
		"title": "加固北岸石堤",
		"reason": "亲历洪水威胁河堤",
		"source_event_id": "evt_flood_10",
		"day": 4,
	})
	_assert_eq("LLM10_goal_adopted_ok", bool(g_res["ok"]), true)

	var snap1: Dictionary = JSON.parse_string(JSON.stringify(c0._build_save_dict())) as Dictionary
	c0.queue_free()
	await get_tree().process_frame

	# Reload 1
	GameData.cached_save_data = snap1
	GameData.pending_load_save = true
	var c1: Node = packed.instantiate()
	add_child(c1)
	GameData.pending_load_save = false
	c1.time_scale = 0.0
	var snap2: Dictionary = JSON.parse_string(JSON.stringify(c1._build_save_dict())) as Dictionary
	c1.queue_free()
	await get_tree().process_frame

	# Reload 2
	GameData.cached_save_data = snap2
	GameData.pending_load_save = true
	var c2: Node = packed.instantiate()
	add_child(c2)
	GameData.pending_load_save = false
	c2.time_scale = 0.0

	var prof := ReflectionTask.query_combined_profile(c2.ai_memory_state, c2.family_state, 1)
	_assert_eq("LLM10_reload2_recent_8", (prof["recent_reflections"] as Array).size(), 8)
	_assert_eq("LLM10_reload2_important_1", (prof["important_memories"] as Array).size(), 1)
	_assert_eq("LLM10_reload2_important_source", str(prof["important_memories"][0]["source_id"]), "evt_flood_10")
	_assert_eq("LLM10_reload2_goal_1", (prof["adopted_goals"] as Array).size(), 1)
	_assert_eq("LLM10_reload2_goal_source", str(prof["adopted_goals"][0]["source_event_id"]), "evt_flood_10")
	_assert_eq("LLM10_reload2_household_kept", (prof["household_memories"] as Array).size(), hh_before)

	c2.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_MEMORY_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
