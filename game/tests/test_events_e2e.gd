# Usage: godot --path game res://tests/test_events_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Runs 01-E end-to-end verification across days 1..6 for donate/decline/defer/reload paths,
# external enqueue_event deduplication, periodic picker hook, and _tick_events raid preservation.
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []
var _capture_dir: String = ""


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
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			_capture_dir = arg.substr("--capture-dir=".length())
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	call_deferred("_run_all")


func _advance_one_day(ctrl: Node) -> void:
	ctrl.day_progress = 0.999
	ctrl._tick_time_and_seasons(0.1)


func _setup_seeded_ctrl(packed: PackedScene) -> Node:
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl._init_noise(202612)
	ctrl.resources["food"] = 20
	ctrl.resources["gold"] = 40
	return ctrl


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- Branch A: Donate on Day 2, Save Day 3, Reload, Claim on Day 4, Reload Claimed, Defer Day 5 -> Day 6 ---
	var ctrl_a: Node = _setup_seeded_ctrl(packed)
	_assert_eq("A_day1_pending", (ctrl_a.event_state["pending"] as Array).size(), 0)

	_advance_one_day(ctrl_a) # Day 2
	_assert_eq("A_day2_num", ctrl_a.total_days_survived, 2)
	var a_p2: Array = ctrl_a.event_state["pending"]
	_assert_eq("A_day2_letter_count", a_p2.size(), 1)
	_assert_eq("A_day2_letter_id", a_p2[0]["event_id"], "travelers")
	_assert_eq("A_day2_created_day", int(a_p2[0]["created_day"]), 2)

	var res_lend: Dictionary = ctrl_a.resolve_event(int(a_p2[0]["instance_id"]), "lend")
	_assert_eq("A_lend_ok", res_lend["ok"], true)
	_assert_eq("A_food_after_lend", int(ctrl_a.resources["food"]), 16)

	_advance_one_day(ctrl_a) # Day 3
	_assert_eq("A_day3_num", ctrl_a.total_days_survived, 3)
	_assert_eq("A_day3_pending_empty", (ctrl_a.event_state["pending"] as Array).size(), 0)
	_assert_eq("A_day3_scheduled_count", (ctrl_a.event_state["scheduled"] as Array).size(), 1)

	# Save on Day 3 and reload into fresh controller
	var day3_json: String = JSON.stringify(ctrl_a._build_save_dict())
	ctrl_a.queue_free()
	var ctrl_a2: Node = packed.instantiate()
	add_child(ctrl_a2)
	ctrl_a2._hydrate_from_save(JSON.parse_string(day3_json) as Dictionary)
	_assert_eq("A_reload_day3_num", ctrl_a2.total_days_survived, 3)
	_assert_eq("A_reload_day3_scheduled", (ctrl_a2.event_state["scheduled"] as Array).size(), 1)

	_advance_one_day(ctrl_a2) # Day 4
	_assert_eq("A_day4_num", ctrl_a2.total_days_survived, 4)
	var a_p4: Array = ctrl_a2.event_state["pending"]
	_assert_eq("A_day4_thanks_arrived", a_p4.size(), 1)
	_assert_eq("A_day4_thanks_id", a_p4[0]["event_id"], "thanks")
	_assert_eq("A_day4_thanks_day", int(a_p4[0]["created_day"]), 4)

	var res_gold: Dictionary = ctrl_a2.resolve_event(int(a_p4[0]["instance_id"]), "take_gold")
	_assert_eq("A_take_gold_ok", res_gold["ok"], true)
	_assert_eq("A_gold_after_claim", int(ctrl_a2.resources["gold"]), 52)

	# Reload claimed Day 4 save -> verify thanks does not re-fire
	var day4_claimed_json: String = JSON.stringify(ctrl_a2._build_save_dict())
	ctrl_a2.queue_free()
	var ctrl_a3: Node = packed.instantiate()
	add_child(ctrl_a3)
	ctrl_a3._hydrate_from_save(JSON.parse_string(day4_claimed_json) as Dictionary)
	_assert_eq("A_claimed_reload_pending_0", (ctrl_a3.event_state["pending"] as Array).size(), 0)
	_assert_eq("A_claimed_reload_scheduled_0", (ctrl_a3.event_state["scheduled"] as Array).size(), 0)
	_assert_eq("A_claimed_reload_gold_52", int(ctrl_a3.resources["gold"]), 52)

	# Day 5 periodic letter -> defer (keep unread/pending) through Day 6 season change
	_advance_one_day(ctrl_a3) # Day 5
	_assert_eq("A_day5_num", ctrl_a3.total_days_survived, 5)
	_assert_eq("A_day5_periodic_count", (ctrl_a3.event_state["pending"] as Array).size(), 1)
	var deferred_id: int = int(ctrl_a3.event_state["pending"][0]["instance_id"])

	_advance_one_day(ctrl_a3) # Day 6 (season 0 -> 1)
	_assert_eq("A_day6_num", ctrl_a3.total_days_survived, 6)
	_assert_eq("A_day6_deferred_preserved", (ctrl_a3.event_state["pending"] as Array).size(), 1)
	_assert_eq("A_day6_deferred_id_preserved", int(ctrl_a3.event_state["pending"][0]["instance_id"]), deferred_id)

	if not _capture_dir.is_empty():
		ctrl_a3._open_event_inbox_modal(1)
		await get_tree().process_frame
		await get_tree().process_frame
		var img_a: Image = get_viewport().get_texture().get_image()
		if img_a != null:
			img_a.save_png(_capture_dir.path_join("history_donate.png"))
		ctrl_a3.event_inbox_modal.close()

	var food_a: int = int(ctrl_a3.resources["food"])
	var gold_a: int = int(ctrl_a3.resources["gold"])
	ctrl_a3.queue_free()

	# --- Branch B: Decline on Day 2, Walk Days 1..6 ---
	var ctrl_b: Node = _setup_seeded_ctrl(packed)
	_advance_one_day(ctrl_b) # Day 2
	var b_p2: Array = ctrl_b.event_state["pending"]
	var res_dec: Dictionary = ctrl_b.resolve_event(int(b_p2[0]["instance_id"]), "decline")
	_assert_eq("B_decline_ok", res_dec["ok"], true)
	_advance_one_day(ctrl_b) # Day 3
	_advance_one_day(ctrl_b) # Day 4 (must NOT get thanks)
	_assert_eq("B_day4_no_thanks", (ctrl_b.event_state["pending"] as Array).size(), 0)
	_advance_one_day(ctrl_b) # Day 5
	_advance_one_day(ctrl_b) # Day 6
	var food_b: int = int(ctrl_b.resources["food"])
	var gold_b: int = int(ctrl_b.resources["gold"])

	_assert_eq("diff_food_donate_vs_decline", food_a - food_b, -4)
	_assert_eq("diff_gold_donate_vs_decline", gold_a - gold_b, 12)
	print("SUMMARY | donate(food=%d, gold=%d) vs decline(food=%d, gold=%d) | delta(food=%d, gold=%d)" % [food_a, gold_a, food_b, gold_b, food_a - food_b, gold_a - gold_b])

	if not _capture_dir.is_empty():
		ctrl_b._open_event_inbox_modal(1)
		await get_tree().process_frame
		await get_tree().process_frame
		var img_b: Image = get_viewport().get_texture().get_image()
		if img_b != null:
			img_b.save_png(_capture_dir.path_join("history_decline.png"))
		ctrl_b.event_inbox_modal.close()

	# --- External enqueue_event deduplication + Card 12 periodic_event_picker hook + _tick_events raid ---
	var ext1: int = ctrl_b.enqueue_event("site:ruin_alpha", "seed", {})
	var ext2: int = ctrl_b.enqueue_event("site:ruin_alpha", "seed", {})
	_assert_true("ext_first_enqueued", ext1 > 0, "id=%d" % ext1)
	_assert_eq("ext_second_deduped", ext2, -1)

	ctrl_b.periodic_event_picker = func(_day: int) -> String: return "seed"
	_assert_eq("picker_override_hook_works", ctrl_b._pick_periodic_event_id(8), "seed")

	ctrl_b.enemies.clear()
	ctrl_b.active_spawn_queue.clear()
	ctrl_b.raid_warning_timer = 0.0
	ctrl_b.next_wave_timer = 0.2
	ctrl_b._tick_events(0.3)
	_assert_true("tick_events_raid_preserved", ctrl_b.raid_warning_timer > 0.0, "raid_warning=%.2f" % ctrl_b.raid_warning_timer)

	ctrl_b.queue_free()

	if _failures.is_empty():
		print("ALL_01_E_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
