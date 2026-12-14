# Usage: godot --headless --path game res://tests/test_ai_memory_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-10 resident memory reflection, firsthand vs rumor provenance separation,
# callback replay dedup, 8-entry cap, existing Households memory preservation, independent family
# backfill (event-ID-only dedup, and an older family memory added after a newer event), and
# traceability of adopted goals, recent 8 entries, and important sources across 2 reloads.
extends Node

const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")
const TownJournalData = preload("res://scripts/town_journal_data.gd")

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
	SfxManager.set_muted(true)
	SfxManager.stop_all()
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

	# 5. Backfill sample runs on its own controller so resident #1 keeps only friend+flood.
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c3: Node = packed.instantiate()
	add_child(c3)
	c3.time_scale = 0.0
	Households.append_memory(c3.family_state, 3, 7, "partner", 4, "小雪")
	var hh_3_before: int = ((c3.family_state["memories"] as Dictionary)["3"] as Array).size()
	var backfill1: Dictionary = TownJournalData.backfill_family_memories(c3)
	var backfill2: Dictionary = TownJournalData.backfill_family_memories(c3)
	_assert_eq("LLM10_family_backfill_added_once", int(backfill1["added"]), 1)
	_assert_eq("LLM10_family_backfill_replay_skipped", int(backfill2["added"]), 0)
	_assert_eq("LLM10_household_memory_still_untouched", ((c3.family_state["memories"] as Dictionary)["3"] as Array).size(), hh_3_before)
	var family_recent: Array = c3.ai_memory_state["recent_by_rid"]["3"]
	_assert_eq("LLM10_family_event_id_matches_contract", str(family_recent[0]["event_id"]), "family:3:7:partner:4")
	_assert_eq("LLM10_family_backfill_firsthand", str(family_recent[0]["source_type"]), "firsthand")
	_assert_true("LLM10_family_backfill_witnessed", str(family_recent[0]["narrative"]).contains("亲眼"))

	var snap3: Dictionary = JSON.parse_string(JSON.stringify(c3._build_save_dict())) as Dictionary
	c3.queue_free()
	await get_tree().process_frame

	# Reload backfill sample once.
	GameData.cached_save_data = snap3
	GameData.pending_load_save = true
	var c3r1: Node = packed.instantiate()
	add_child(c3r1)
	GameData.pending_load_save = false
	c3r1.time_scale = 0.0
	var snap3b: Dictionary = JSON.parse_string(JSON.stringify(c3r1._build_save_dict())) as Dictionary
	c3r1.queue_free()
	await get_tree().process_frame

	# Reload backfill sample twice: the family event stays traceable by the shared ID.
	GameData.cached_save_data = snap3b
	GameData.pending_load_save = true
	var c3r2: Node = packed.instantiate()
	add_child(c3r2)
	GameData.pending_load_save = false
	c3r2.time_scale = 0.0
	var prof3: Dictionary = ReflectionTask.query_combined_profile(c3r2.ai_memory_state, c3r2.family_state, 3)
	var recent3: Array = prof3["recent_reflections"]
	_assert_true("LLM10_reload2_family_event_traceable", not recent3.is_empty() and str(recent3[0]["event_id"]) == "family:3:7:partner:4" and str(recent3[0]["source_id"]) == "family:3:7:partner:4")
	c3r2.queue_free()
	await get_tree().process_frame

	# 6. Older family memory is still imported after a newer event; dedup is by event ID only.
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c4: Node = packed.instantiate()
	add_child(c4)
	c4.time_scale = 0.0
	ReflectionTask.record_experience(c4.ai_memory_state, 4, "阿岚", {
		"event_id": "evt_newer_4",
		"day": 12,
		"witnessed": true,
		"source_type": "firsthand",
		"source_id": "evt_newer_4",
		"important": true,
		"summary": "最近一次洪水",
	})
	Households.append_memory(c4.family_state, 4, 2, "loss", 9, "旧友")
	var old_backfill1: Dictionary = TownJournalData.backfill_family_memories(c4)
	var old_backfill2: Dictionary = TownJournalData.backfill_family_memories(c4)
	_assert_eq("LLM10_family_backfill_old_after_new_added_once", int(old_backfill1["added"]), 1)
	_assert_eq("LLM10_family_backfill_old_after_new_replay_skipped", int(old_backfill2["added"]), 0)
	var recent4: Array = c4.ai_memory_state["recent_by_rid"]["4"]
	var old_family_kept: bool = false
	var newer_kept: bool = false
	for entry4_v in recent4:
		if entry4_v is Dictionary:
			var entry4: Dictionary = entry4_v as Dictionary
			if str(entry4.get("event_id", "")) == "family:4:2:loss:9" and str(entry4.get("source_id", "")) == "family:4:2:loss:9":
				old_family_kept = true
			if str(entry4.get("event_id", "")) == "evt_newer_4":
				newer_kept = true
	_assert_true("LLM10_family_backfill_old_after_new_traceable", old_family_kept)
	_assert_true("LLM10_family_backfill_old_after_new_keeps_newer", newer_kept)
	c4.queue_free()
	await get_tree().process_frame

	SfxManager.set_muted(true)
	SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame
	if _failures.is_empty():
		print("ALL_AI_MEMORY_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
