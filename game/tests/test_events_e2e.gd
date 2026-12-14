# Usage: godot --path game res://tests/test_events_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Runs 01-E end-to-end verification across days 1..6 for donate/decline/defer/reload paths,
# external enqueue_event deduplication, periodic picker hook, and _tick_events raid preservation.
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")
const DayScheduler = preload("res://core/scheduler/day_scheduler.gd")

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


func _setup_seeded_ctrl(packed: PackedScene, probe_saves: bool = false) -> Node:
	var ctrl: Node = packed.instantiate()
	if probe_saves:
		ctrl.set_script(load("res://tests/save_probe_controller.gd"))
	add_child(ctrl)
	ctrl._init_noise(202612)
	ctrl.resources["food"] = 20
	ctrl.resources["gold"] = 40
	return ctrl


func _read_storage_save() -> Dictionary:
	if not FileAccess.file_exists("user://pillowfort_storage.json"):
		return {}
	var f := FileAccess.open("user://pillowfort_storage.json", FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return {}
	var raw: Variant = (parsed as Dictionary).get(GameData.SAVE_KEY, {})
	return raw if raw is Dictionary else {}


func _has_half_day_snapshot(snapshots: Array) -> bool:
	for snap_v in snapshots:
		if not (snap_v is Dictionary):
			continue
		var snap: Dictionary = snap_v
		var exts: Dictionary = snap.get("extensions", {})
		var outpost: Dictionary = exts.get("outpost", {})
		if not bool(outpost.get("exists", false)):
			continue
		if int(outpost.get("last_settled_day", 0)) != int(snap.get("total_days_survived", 0)):
			return true
	return false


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
	await _run_arch11_inventory_tests(packed)
	await _run_arch13_scheduler_tests(packed)

	if _failures.is_empty():
		print("ALL_01_E_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)


func _run_arch11_inventory_tests(packed: PackedScene) -> void:
	# 1. Pure API: cap=100, cur=98, deposit 5 -> received=2, remaining=3
	var inv := {"wood": 98, "stone": 19, "gold": 98, "blueprint": 100}
	var dep := InventoryApi.deposit(inv, "wood", 5, 100)
	_assert_eq("ARCH11_cap100_98_plus_5_received", int(dep["received"]), 2)
	_assert_eq("ARCH11_cap100_98_plus_5_remaining", int(dep["remaining"]), 3)
	_assert_eq("ARCH11_cap100_98_plus_5_after", int(inv["wood"]), 100)

	# 2. Gold & blueprint bypass cap
	var dep_g := InventoryApi.deposit(inv, "gold", 50, 100)
	var dep_b := InventoryApi.deposit(inv, "blueprint", 5, 100)
	_assert_eq("ARCH11_gold_uncapped", int(dep_g["received"]), 50)
	_assert_eq("ARCH11_gold_remaining_0", int(dep_g["remaining"]), 0)
	_assert_eq("ARCH11_bp_uncapped", int(dep_b["received"]), 5)
	_assert_eq("ARCH11_bp_after_105", int(inv["blueprint"]), 105)

	# 3. Atomic multi-item debit: wood sufficient (30), stone short by 1 (19 vs 20) -> neither deducted
	inv["wood"] = 30
	var deb := InventoryApi.debit(inv, {"wood": 30, "stone": 20})
	_assert_eq("ARCH11_atomic_debit_rejected", bool(deb["ok"]), false)
	_assert_eq("ARCH11_atomic_wood_untouched", int(inv["wood"]), 30)
	_assert_eq("ARCH11_atomic_stone_untouched", int(inv["stone"]), 19)

	# 4. Full warehouse pending_rewards drains only once when space opens
	var c_inv: Node = _setup_seeded_ctrl(packed)
	var cap: int = int(c_inv.resource_cap)
	c_inv.resources["wood"] = cap
	c_inv.event_state["pending_rewards"] = {"wood": 5}
	c_inv.total_days_survived += 1
	c_inv._on_new_day_settled()
	_assert_eq("ARCH11_full_keeps_pending_5", int((c_inv.event_state["pending_rewards"] as Dictionary).get("wood", 0)), 5)

	c_inv.resources["wood"] = cap - 2
	c_inv.total_days_survived += 1
	c_inv._on_new_day_settled()
	_assert_eq("ARCH11_partial_fill_to_cap", int(c_inv.resources["wood"]), cap)
	_assert_eq("ARCH11_partial_rem_3", int((c_inv.event_state["pending_rewards"] as Dictionary).get("wood", 0)), 3)

	c_inv.resources["wood"] = cap - 10
	c_inv.total_days_survived += 1
	c_inv._on_new_day_settled()
	_assert_eq("ARCH11_final_3_granted_once", int(c_inv.resources["wood"]), cap - 7)
	_assert_eq("ARCH11_pending_cleared", (c_inv.event_state["pending_rewards"] as Dictionary).has("wood"), false)

	c_inv.total_days_survived += 1
	c_inv._on_new_day_settled()
	_assert_eq("ARCH11_no_second_grant", int(c_inv.resources["wood"]), cap - 7)
	c_inv.queue_free()
	await get_tree().process_frame


func _run_arch13_scheduler_tests(packed: PackedScene) -> void:
	# Same-day test with: pending_rewards + outpost arrival + outpost food shortage + active treaty + due followup (Day 5 periodic slot)
	var c_s: Node = _setup_seeded_ctrl(packed, true)
	c_s.total_days_survived = 4
	c_s.day_in_season = 4
	c_s.event_state["last_day"] = 4
	c_s.event_state["next_periodic_day"] = 5
	c_s.event_state["pending_rewards"] = {"stone": 4}
	c_s.resources["food"] = 20
	var stone_before := int(c_s.resources["stone"])

	# Outpost with arriving shipment (+6 wood on day 5) & 0 food (shortage on day 5)
	c_s.outpost_state = Outpost.make_default_state()
	c_s.outpost_state["exists"] = true
	c_s.outpost_state["name"] = "北坡分镇"
	c_s.outpost_state["route"] = "farm_outpost"
	c_s.outpost_state["founded_day"] = 1
	c_s.outpost_state["last_settled_day"] = 4
	c_s.outpost_state["stock"] = {"wood": 6, "stone": 0, "food": 0, "water": 10, "ore": 0}
	c_s.outpost_state["residents"] = [int(c_s.villagers[0].resident_id)]
	ShipmentRules.create_shipment(c_s.outpost_state, "to_main", "wood", 6, c_s.resources, 3)
	var wood_before := int(c_s.resources["wood"])

	# Active diplomacy treaty with ridge: daily give 4 food, receive 3 ore
	c_s.diplomacy_state = Diplomacy.make_default_state()
	c_s.diplomacy_state["factions"]["ridge"]["met"] = true
	c_s.diplomacy_state["factions"]["ridge"]["relation"] = 50
	c_s.sign_diplomacy_treaty("ridge")
	var ore_before := int(c_s.resources["ore"])
	var food_before := int(c_s.resources["food"])

	# Due followup event on Day 5 (occupies periodic slot)
	(c_s.event_state["scheduled"] as Array).append({
		"reservation_id": "",
		"event_id": "thanks",
		"due_day": 5,
		"source_instance_id": 99,
		"source_key": "arch13_followup",
		"payload": {},
	})

	# Landmark overflow rewards due during the same settlement (item 9): claiming must not
	# trigger its own half-day write before the outpost/treaty/followup phases finish.
	var lm_claim_id: String = str(c_s.landmarks_by_id.keys()[0])
	c_s.landmarks_by_id[lm_claim_id]["pending_rewards"] = {"gold": 5}
	var gold_before := int(c_s.resources["gold"])

	# Advance Day 4 -> Day 5 (day_in_season 5)
	var saves_before_day5: int = int(c_s.save_attempts)
	_advance_one_day(c_s)
	_assert_eq("ARCH13_day5_order", c_s.last_day_settlement_order, DayScheduler.DEFAULT_PHASE_ORDER)
	_assert_eq("ARCH13_day5_single_final_save", int(c_s.save_attempts) - saves_before_day5, 1)
	_assert_eq("ARCH13_no_half_day_snapshot", _has_half_day_snapshot(c_s.save_snapshots), false)
	var day5_snap: Dictionary = c_s.save_snapshots[-1]
	var day5_exts: Dictionary = day5_snap.get("extensions", {})
	_assert_eq("ARCH13_day5_saved_main_day", int(day5_snap.get("total_days_survived", 0)), 5)
	_assert_eq("ARCH13_day5_saved_outpost_day", int((day5_exts.get("outpost", {}) as Dictionary).get("last_settled_day", 0)), 5)
	_assert_eq("ARCH13_day5_saved_event_last_day", int((day5_exts.get("events", {}) as Dictionary).get("last_day", 0)), 5)
	_assert_eq("ARCH13_day5_saved_stone_plus4", int((day5_snap.get("resources", {}) as Dictionary).get("stone", 0)), stone_before + 4)
	_assert_eq("ARCH13_day5_saved_gold_plus5", int((day5_snap.get("resources", {}) as Dictionary).get("gold", 0)), gold_before + 5)
	var day5_lm_rec: Dictionary = {}
	for rec_v in ((day5_exts.get("landmarks", {}) as Dictionary).get("records", []) as Array):
		if rec_v is Dictionary and str((rec_v as Dictionary).get("id", "")) == lm_claim_id:
			day5_lm_rec = rec_v
			break
	_assert_eq("ARCH13_day5_saved_landmark_pending_cleared", (day5_lm_rec.get("pending_rewards", {}) as Dictionary).is_empty(), true)
	var disk_day5: Dictionary = _read_storage_save()
	_assert_eq("ARCH13_day5_disk_main_day", int(disk_day5.get("total_days_survived", 0)), 5)
	_assert_eq("ARCH13_day5_disk_outpost_day", int((((disk_day5.get("extensions", {}) as Dictionary).get("outpost", {})) as Dictionary).get("last_settled_day", 0)), 5)
	_assert_eq("ARCH13_pending_stone_plus4", int(c_s.resources["stone"]), stone_before + 4)
	_assert_eq("ARCH13_arrival_wood_plus6", int(c_s.resources["wood"]), wood_before + 6)
	_assert_eq("ARCH13_treaty_food_minus4", int(c_s.resources["food"]), food_before - 4)
	_assert_eq("ARCH13_treaty_ore_plus3", int(c_s.resources["ore"]), ore_before + 3)
	_assert_true("ARCH13_outpost_shortage_logged", str(c_s.outpost_state.get("last_daily_note", "")).contains("缺小麦"), str(c_s.outpost_state.get("last_daily_note", "")))
	_assert_eq("ARCH13_director_evaluated_day5", int(c_s.director_state.get("last_evaluated_day", 0)), 5)
	_assert_eq("ARCH13_only_1_pending_followup", (c_s.event_state["pending"] as Array).size(), 1)
	_assert_eq("ARCH13_pending_is_followup_thanks", str((c_s.event_state["pending"][0] as Dictionary).get("event_id", "")), "thanks")

	# Repeat same day -> deduped, zero extra changes
	var saves_before_repeat: int = int(c_s.save_attempts)
	var repeat_res: bool = c_s._on_new_day_settled()
	_assert_eq("ARCH13_same_day_deduped", repeat_res, false)
	_assert_eq("ARCH13_same_day_no_write", int(c_s.save_attempts) - saves_before_repeat, 0)
	_assert_eq("ARCH13_same_day_ore_unchanged", int(c_s.resources["ore"]), ore_before + 3)

	# Season rollover Day 5 -> Summer Day 1 (Day 6) settles once & reload keeps last_day=6 without re-settling
	var saves_before_day6: int = int(c_s.save_attempts)
	_advance_one_day(c_s)
	_assert_eq("ARCH13_season_changed_to_summer", int(c_s.season_index), 1)
	_assert_eq("ARCH13_day6_settled", int(c_s.event_state["last_day"]), 6)
	_assert_eq("ARCH13_day6_single_final_save", int(c_s.save_attempts) - saves_before_day6, 1)
	_assert_eq("ARCH13_day6_no_half_day_snapshot", _has_half_day_snapshot(c_s.save_snapshots), false)
	var ore_day6 := int(c_s.resources["ore"])
	var save_d6: Dictionary = _read_storage_save()
	_assert_eq("ARCH13_day6_disk_main_day", int(save_d6.get("total_days_survived", 0)), 6)
	_assert_eq("ARCH13_day6_disk_outpost_day", int((((save_d6.get("extensions", {}) as Dictionary).get("outpost", {})) as Dictionary).get("last_settled_day", 0)), 6)
	c_s.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = save_d6
	GameData.pending_load_save = true
	var c_rel: Node = packed.instantiate()
	add_child(c_rel)
	c_rel.time_scale = 0.0
	_assert_eq("ARCH13_reload_no_double_settle", c_rel._on_new_day_settled(), false)
	_assert_eq("ARCH13_reload_ore_unchanged", int(c_rel.resources["ore"]), ore_day6)
	_assert_eq("ARCH13_reload_outpost_day6", int((c_rel.outpost_state as Dictionary).get("last_settled_day", 0)), 6)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	c_rel.queue_free()
	await get_tree().process_frame

	# Pending event rewards are the only dirty phase: still one final write, no replay duplicate.
	var c_p: Node = _setup_seeded_ctrl(packed, true)
	c_p.total_days_survived = 4
	c_p.day_in_season = 4
	c_p.event_state["last_day"] = 4
	c_p.event_state["next_periodic_day"] = 99
	c_p.event_state["pending_rewards"] = {"stone": 4}
	c_p.family_state["last_dinner_day"] = 5
	c_p.festival_state["result"] = "skipped"
	c_p.festival_state["last_settled_key"] = Festivals.make_instance_key(c_p.year, c_p.season_index)
	var stone_before_pending := int(c_p.resources["stone"])
	var saves_before_pending: int = int(c_p.save_attempts)
	_advance_one_day(c_p)
	_assert_eq("ARCH13_pending_only_day5", int(c_p.total_days_survived), 5)
	_assert_eq("ARCH13_pending_only_single_save", int(c_p.save_attempts) - saves_before_pending, 1)
	_assert_eq("ARCH13_pending_only_stone_plus4", int(c_p.resources["stone"]), stone_before_pending + 4)
	_assert_eq("ARCH13_pending_only_cleared", (c_p.event_state["pending_rewards"] as Dictionary).has("stone"), false)
	var pending_disk: Dictionary = _read_storage_save()
	var pending_exts: Dictionary = pending_disk.get("extensions", {})
	_assert_eq("ARCH13_pending_only_disk_stone", int((pending_disk.get("resources", {}) as Dictionary).get("stone", 0)), stone_before_pending + 4)
	_assert_eq("ARCH13_pending_only_disk_cleared", ((pending_exts.get("events", {}) as Dictionary).get("pending_rewards", {}) as Dictionary).has("stone"), false)
	_assert_eq("ARCH13_pending_only_disk_last_day", int((pending_exts.get("events", {}) as Dictionary).get("last_day", 0)), 5)
	c_p.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = pending_disk
	GameData.pending_load_save = true
	var c_pr: Node = packed.instantiate()
	add_child(c_pr)
	c_pr.time_scale = 0.0
	_assert_eq("ARCH13_pending_reload_no_resettle", c_pr._on_new_day_settled(), false)
	_assert_eq("ARCH13_pending_reload_stone", int(c_pr.resources["stone"]), stone_before_pending + 4)
	_assert_eq("ARCH13_pending_reload_cleared", (c_pr.event_state["pending_rewards"] as Dictionary).has("stone"), false)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	c_pr.queue_free()
	await get_tree().process_frame
