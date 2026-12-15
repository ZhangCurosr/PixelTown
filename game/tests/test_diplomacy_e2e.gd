# Usage: godot --path game res://tests/test_diplomacy_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 13-A through 13-E (mine_shaft->ridge while grove stays hidden, 2nd mine preserves rel,
# tab works with caravan away, legacy migration met-only, reject->manual aid=20, same-day single aid across both paths,
# queued diplomacy letters do not crowd out due followups, shortage aid does not start cooldown,
# Day7 treaty->Day8..10 runs->Day11 unlock, single active treaty, 20->+2/-5/+0=17 mixed & 20->26 full 12->9 run,
# Day2 reload dedup, 4-wheat contention, repeated open dedup, read-only met query & screenshots).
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


func _make_ctrl(packed: PackedScene, save_dict: Dictionary = {}) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		GameData.cached_save_data = JSON.parse_string(JSON.stringify(save_dict)) as Dictionary
		GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	return ctrl


func _advance_day(ctrl: Node, next_day: int) -> void:
	ctrl.total_days_survived = next_day
	ctrl.day_in_season = ((next_day - 1) % 10) + 1
	ctrl._on_new_day_settled()


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _spawn_test_landmark(ctrl: Node, lm_id: String, ltype: String, cell: Vector2i) -> void:
	var wpos: Vector2 = ctrl._cell_to_world(cell)
	ctrl.territory_zones.append({"pos": wpos, "radius": 180.0, "bid": -1})
	ctrl._register_landmark({
		"id": lm_id,
		"type": ltype,
		"cell": cell,
		"chunk": Vector2i(0, 0),
		"discovered": true,
		"outcome": "",
		"surveyed": false,
		"pending_rewards": {},
		"is_first_village": false,
	})


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 13-A: Mine -> Ridge met while Grove stays hidden, 2nd mine preserves relation, caravan-off UI & legacy ---
	var ctrl: Node = _make_ctrl(packed)
	ctrl.caravan_active = false
	_spawn_test_landmark(ctrl, "lm_mine_1", "mine_shaft", Vector2i(14, 4))
	_spawn_test_landmark(ctrl, "lm_mine_2", "mine_shaft", Vector2i(16, 4))
	_assert_eq("13A_ridge_not_met_initially", bool(ctrl.diplomacy_state["factions"]["ridge"]["met"]), false)
	ctrl.resolve_landmark_action("lm_mine_1", "survey")
	_assert_eq("13A_ridge_met_after_mine1", bool(ctrl.diplomacy_state["factions"]["ridge"]["met"]), true)
	_assert_eq("13A_grove_still_hidden", bool(ctrl.diplomacy_state["factions"]["grove"]["met"]), false)
	var met_list: Array[Dictionary] = ctrl.get_diplomacy_met_factions()
	_assert_eq("13E_readonly_met_count_1", met_list.size(), 1)
	_assert_eq("13E_readonly_met_id_ridge", str(met_list[0]["id"]), "ridge")

	ctrl.diplomacy_state["factions"]["ridge"]["relation"] = 12
	ctrl.resolve_landmark_action("lm_mine_2", "survey")
	_assert_eq("13A_second_mine_preserves_rel12", int(ctrl.diplomacy_state["factions"]["ridge"]["relation"]), 12)

	ctrl._open_caravan_market_modal(2)
	await get_tree().process_frame
	_assert_true("13A_modal_open_when_caravan_away", ctrl.caravan_market_modal.is_open())
	ctrl.caravan_market_modal.close()

	# Legacy save migration marks met without bonus
	var leg_save: Dictionary = ctrl._build_save_dict()
	(leg_save["extensions"] as Dictionary).erase("diplomacy")
	ctrl.queue_free()
	await get_tree().process_frame
	var ctrl_leg: Node = _make_ctrl(packed, leg_save)
	_assert_eq("13A_legacy_ridge_met", bool(ctrl_leg.diplomacy_state["factions"]["ridge"]["met"]), true)
	_assert_eq("13A_legacy_rel_0", int(ctrl_leg.diplomacy_state["factions"]["ridge"]["relation"]), 0)
	ctrl_leg.queue_free()
	await get_tree().process_frame

	# --- 13-B: Inbox decline -> manual aid=20, same-day single success, shortage no cooldown, full inbox queue priority ---
	var ctrl_b: Node = _make_ctrl(packed)
	ctrl_b.total_days_survived = 2
	ctrl_b.resources["ration"] = 2
	ctrl_b.resources["stone"] = 20
	# Test shortage does NOT trigger cooldown
	Diplomacy.mark_met(ctrl_b.diplomacy_state, "ridge", 2, true)
	ctrl_b._flush_queued_diplomacy_letters(2)
	var short_aid: Dictionary = ctrl_b.aid_diplomacy_faction("ridge")
	_assert_eq("13B_shortage_aid_fails", bool(short_aid["ok"]), false)
	_assert_eq("13B_shortage_no_cooldown", int(ctrl_b.diplomacy_state["factions"]["ridge"]["last_aid_day"]), 0)

	# Give ration, decline letter first, then manually aid -> reaches 20!
	ctrl_b.resources["ration"] = 10
	var r_letter_iid: int = int(ctrl_b.event_state["pending"][0]["instance_id"])
	ctrl_b.resolve_event(r_letter_iid, "decline")
	var man_aid1: Dictionary = ctrl_b.aid_diplomacy_faction("ridge")
	_assert_eq("13B_decline_then_manual_aid_ok", bool(man_aid1["ok"]), true)
	_assert_eq("13B_rel_20", int(ctrl_b.diplomacy_state["factions"]["ridge"]["relation"]), 20)
	# Same-day repeat aid blocked
	var man_aid_dup: Dictionary = ctrl_b.aid_diplomacy_faction("ridge")
	_assert_eq("13B_same_day_repeat_blocked", bool(man_aid_dup["ok"]), false)

	# Both paths same-day block: aid manually first, then try accepting contact letter on same day!
	var ov_id: String = str(ctrl_b.first_village_info.get("id", ""))
	ctrl_b.territory_zones.append({"pos": ctrl_b.landmarks_by_id[ov_id]["world_pos"], "radius": 180.0, "bid": -1})
	ctrl_b.resolve_landmark_action(ov_id, "salvage")
	var g_letter_iid: int = -1
	for p in ctrl_b.event_state["pending"]:
		if str(p["event_id"]) == "diplomacy_grove":
			g_letter_iid = int(p["instance_id"])
	_assert_true("13B_grove_letter_enqueued", g_letter_iid > 0)
	var man_grove: Dictionary = ctrl_b.aid_diplomacy_faction("grove")
	_assert_eq("13B_manual_grove_aid_ok", bool(man_grove["ok"]), true)
	var letter_grove: Dictionary = ctrl_b.resolve_event(g_letter_iid, "accept")
	_assert_eq("13B_letter_blocked_after_manual_same_day", bool(letter_grove["ok"]), false)
	_assert_eq("13B_grove_rel_still_20", int(ctrl_b.diplomacy_state["factions"]["grove"]["relation"]), 20)
	# Same-day second delivery with same source key won't double send
	var dup_key_seq: int = ctrl_b.enqueue_event("diplomacy_contact:ridge", "diplomacy_ridge", {})
	_assert_eq("13B_same_key_deduped", dup_key_seq, -1)

	# Full inbox: due followup on Day 4 takes precedence over queued diplomacy contact letter
	ctrl_b.diplomacy_state["factions"]["ridge"]["met"] = false
	ctrl_b.diplomacy_state["queued_letters"].clear()
	ctrl_b.diplomacy_state["delivered_letter_keys"].erase("diplomacy_contact:ridge")
	ctrl_b.event_state["pending"].clear()
	ctrl_b.event_state["history"].clear()
	ctrl_b.enqueue_event("fill1", "seed", {})
	ctrl_b.enqueue_event("fill2", "seed", {})
	ctrl_b.schedule_followup_event("fup_d4", "thanks", 4, {})
	Diplomacy.mark_met(ctrl_b.diplomacy_state, "ridge", 3, true)
	_advance_day(ctrl_b, 4)
	var has_thanks_d4: bool = false
	var has_ridge_d4: bool = false
	for p in ctrl_b.event_state["pending"]:
		if str(p["event_id"]) == "thanks":
			has_thanks_d4 = true
		if str(p["event_id"]) == "diplomacy_ridge":
			has_ridge_d4 = true
	_assert_eq("13B_due_followup_not_crowded_out", has_thanks_d4, true)
	_assert_eq("13B_queued_letter_waits_when_full", has_ridge_d4, false)
	_assert_eq("13B_ridge_still_in_queue", (ctrl_b.diplomacy_state["queued_letters"] as Array).has("ridge"), true)
	ctrl_b.queue_free()
	await get_tree().process_frame

	# --- 13-C & 13-D: Treaty Day 7 -> Days 8..10 -> Day 11 unlock; mixed 20->17 & pure 20->26 + reload dedup ---
	var ctrl_c: Node = _make_ctrl(packed)
	ctrl_c.total_days_survived = 7
	ctrl_c.day_in_season = 7
	Diplomacy.mark_met(ctrl_c.diplomacy_state, "ridge", 2, false)
	Diplomacy.mark_met(ctrl_c.diplomacy_state, "grove", 3, false)
	ctrl_c.diplomacy_state["factions"]["ridge"]["relation"] = 20
	ctrl_c.diplomacy_state["factions"]["grove"]["relation"] = 20
	ctrl_c.resources["food"] = 100
	ctrl_c.resources["ore"] = 0
	var base_mkt_wheat: Dictionary = ctrl_c.get_market_quote("food")

	var s7: Dictionary = ctrl_c.sign_diplomacy_treaty("ridge")
	_assert_eq("13C_sign_day7_ok", bool(s7["ok"]), true)
	_assert_eq("13C_start_day_8", int(s7["start_day"]), 8)
	_assert_eq("13C_end_day_10", int(s7["end_day"]), 10)
	_assert_eq("13C_day7_no_deduction", int(ctrl_c.resources["food"]), 100)
	_assert_eq("13C_second_faction_blocked", bool(ctrl_c.sign_diplomacy_treaty("grove")["ok"]), false)
	_assert_eq("13C_market_price_unchanged", ctrl_c.get_market_quote("food"), base_mkt_wheat)

	# Day 8 success (+2 -> 22, food 96, ore 3), save/reload on Day 8 -> must NOT double deduct on reload!
	_advance_day(ctrl_c, 8)
	_assert_eq("13D_day8_food_96", int(ctrl_c.resources["food"]), 96)
	_assert_eq("13D_day8_ore_3", int(ctrl_c.resources["ore"]), 3)
	_assert_eq("13D_day8_rel_22", int(ctrl_c.diplomacy_state["factions"]["ridge"]["relation"]), 22)
	var d8_save: Dictionary = ctrl_c._build_save_dict()
	ctrl_c.queue_free()
	await get_tree().process_frame
	var ctrl_c2: Node = _make_ctrl(packed, d8_save)
	ctrl_c2._on_new_day_settled()
	_assert_eq("13D_day8_reload_no_double_deduct", int(ctrl_c2.resources["food"]), 96)

	# Day 9 & Day 10 pure success -> total 12 wheat -> 9 ore -> rel 26, archived after Day 10!
	_advance_day(ctrl_c2, 9)
	_advance_day(ctrl_c2, 10)
	_assert_eq("13D_full_success_food_88", int(ctrl_c2.resources["food"]), 88)
	_assert_eq("13D_full_success_ore_9", int(ctrl_c2.resources["ore"]), 9)
	_assert_eq("13D_full_success_rel_26", int(ctrl_c2.diplomacy_state["factions"]["ridge"]["relation"]), 26)
	_assert_eq("13D_archived_after_3_runs", (ctrl_c2.diplomacy_state["active_treaty"] as Dictionary).is_empty(), true)

	# Capture Ridge full ledger screenshot
	ctrl_c2._open_caravan_market_modal(2)
	await get_tree().process_frame
	await _capture("13e_ridge_ledger.png")
	ctrl_c2.caravan_market_modal.close()

	# Day 11: sign Grove treaty & test mixed 20 -> success(+2=22) -> shortage(-5=17) -> warehouse_full(+0=17)!
	_advance_day(ctrl_c2, 11)
	var sg: Dictionary = ctrl_c2.sign_diplomacy_treaty("grove")
	_assert_eq("13C_day11_grove_sign_ok", bool(sg["ok"]), true)
	ctrl_c2.resources["stone"] = 10
	ctrl_c2.resources["wood"] = 10
	_advance_day(ctrl_c2, 12) # Day 12 success: stone 7, wood 15, rel 22
	_assert_eq("13D_mixed_day1_rel_22", int(ctrl_c2.diplomacy_state["factions"]["grove"]["relation"]), 22)
	ctrl_c2.resources["stone"] = 1 # Shortage! Even though rel drops < 20 (to 17), Day 14 still executes!
	_advance_day(ctrl_c2, 13) # Day 13 shortage: stone 1, wood 15, rel 17
	_assert_eq("13D_mixed_day2_shortage_rel_17", int(ctrl_c2.diplomacy_state["factions"]["grove"]["relation"]), 17)
	_assert_eq("13D_mixed_day2_stone_unchanged", int(ctrl_c2.resources["stone"]), 1)
	ctrl_c2.resources["stone"] = 10
	ctrl_c2.resources["wood"] = ctrl_c2.resource_cap # Warehouse full -> both untouched, rel unchanged (17), 3rd run archives!
	_advance_day(ctrl_c2, 14)
	_assert_eq("13D_mixed_day3_full_rel_17", int(ctrl_c2.diplomacy_state["factions"]["grove"]["relation"]), 17)
	_assert_eq("13D_mixed_day3_stone_10", int(ctrl_c2.resources["stone"]), 10)
	_assert_eq("13D_mixed_archived", (ctrl_c2.diplomacy_state["active_treaty"] as Dictionary).is_empty(), true)

	# Repeatedly opening modal must keep history deduplicated & capture Grove expired screenshot
	var gh_before: int = (ctrl_c2.diplomacy_state["factions"]["grove"]["history"] as Array).size()
	ctrl_c2._open_caravan_market_modal(2)
	await get_tree().process_frame
	ctrl_c2.caravan_market_modal.close()
	ctrl_c2._open_caravan_market_modal(2)
	await get_tree().process_frame
	var gh_cnt: int = (ctrl_c2.diplomacy_state["factions"]["grove"]["history"] as Array).size()
	_assert_eq("13E_reopen_dedup_history", gh_cnt, gh_before)
	await _capture("13e_grove_expired.png")
	ctrl_c2.queue_free()
	await get_tree().process_frame

	# --- 13-E: 4-wheat same-day contention (treaty takes first; festival & caravan order blocked by empty stock) ---
	var ctrl_e: Node = _make_ctrl(packed)
	ctrl_e.total_days_survived = 1
	ctrl_e.day_in_season = 1
	ctrl_e.season_index = 0 # Spring Sowing Fest costs 4 wheat ("food")
	Diplomacy.mark_met(ctrl_e.diplomacy_state, "ridge", 1, false)
	ctrl_e.diplomacy_state["factions"]["ridge"]["relation"] = 20
	ctrl_e.sign_diplomacy_treaty("ridge") # starts Day 2
	ctrl_e.resources["food"] = 4
	ctrl_e.caravan_active = true
	ctrl_e.caravan_orders.clear()
	ctrl_e.caravan_orders.append({"id": 99, "title": "收麦单", "req": {"food": 4}, "reward_gold": 25, "reward_prestige": 5, "completed": false})
	_advance_day(ctrl_e, 2) # Treaty settles FIRST -> food becomes 0
	_assert_eq("13E_4wheat_treaty_consumed_to_0", int(ctrl_e.resources["food"]), 0)
	var fest_try: Dictionary = ctrl_e.prepare_current_festival()
	var ord_try: bool = ctrl_e.complete_caravan_order(99)
	_assert_eq("13E_festival_blocked_no_double_spend", bool(fest_try["ok"]), false)
	_assert_eq("13E_caravan_order_blocked_no_double_spend", ord_try, false)
	_assert_eq("13E_final_food_0", int(ctrl_e.resources["food"]), 0)
	ctrl_e.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_13_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)
