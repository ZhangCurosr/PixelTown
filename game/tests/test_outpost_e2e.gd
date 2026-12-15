# Usage: godot --path game res://tests/test_outpost_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 15-A through 15-F (legacy empty quote invariance & 10/14 preservation,
# founding 50/30/30/30->20/10/10/10 & cat companion recall without death/grief, farm & 10-day mine + halt Day 11,
# 2-day transit, waiting_unload 2-day hold & return reload, full-pop recall block vs preserved XP/disjoint IDs,
# 10-day multi-save accounting conservation, empty main town gameover, 3x batch match, max save bytes & screenshots).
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
	ctrl._on_new_day_pastoral()
	ctrl._on_new_day_settled()


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _prep_eligible_ctrl(packed: PackedScene, rank_idx: int = 2) -> Node:
	var ctrl: Node = _make_ctrl(packed)
	ctrl.noble_rank_index = rank_idx
	Diplomacy.mark_met(ctrl.diplomacy_state, "ridge", 1, false)
	ctrl.resources["wood"] = 50
	ctrl.resources["stone"] = 30
	ctrl.resources["food"] = 30
	ctrl.resources["water"] = 30
	ctrl.resources["ore"] = 0
	return ctrl


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 15-A: Legacy quote invariance & Card 10/14 preservation across empty outpost ---
	var ctrl_a: Node = _make_ctrl(packed)
	ctrl_a.family_state["partners"]["1"] = 2
	ctrl_a.family_state["partners"]["2"] = 1
	ctrl_a.cave_state["last_run_id"] = 4
	ctrl_a.cave_state["active_run"] = {"run_id": 4, "landmark_id": "m1", "start_day": 1, "current_node": "shallow_mine", "oil": 5, "visited": {"entrance": true, "shallow_mine": true}, "bag_resources": {"ore": 3}, "bag_collectibles": {}, "path_log": ["entrance", "shallow_mine"]}
	var save_leg: Dictionary = ctrl_a._build_save_dict()
	(save_leg["extensions"] as Dictionary).erase("outpost")
	ctrl_a.queue_free()
	await get_tree().process_frame

	var ctrl_a2: Node = _make_ctrl(packed, save_leg)
	ctrl_a2.noble_rank_modal.open(2)
	await get_tree().process_frame
	_assert_true("15A_legacy_ui_shows_none", ctrl_a2.noble_rank_modal.terr_quote_lbl.text.contains("尚无分镇"))
	await _capture("15f_territory_tab.png")
	ctrl_a2.noble_rank_modal.close()

	var f_pre: int = int(ctrl_a2.resources["food"])
	var pop_pre: int = ctrl_a2.villagers.size()
	for _i in range(10):
		ctrl_a2.get_outpost_founding_quote()
	_assert_eq("15A_quote10_food_unchanged", int(ctrl_a2.resources["food"]), f_pre)
	_assert_eq("15A_quote10_pop_unchanged", ctrl_a2.villagers.size(), pop_pre)
	_assert_eq("15A_cave_preserved", int(ctrl_a2.cave_state["active_run"]["oil"]), 5)
	_assert_eq("15A_family_preserved", Households.get_partner_rid(ctrl_a2.family_state, 1), 2)
	ctrl_a2.queue_free()
	await get_tree().process_frame

	# --- 15-B & 15-C (Farm): Founding 50/30/30/30->20/10/10/10, no death/grief, pet home, farm 1-day 24f/18w ---
	var ctrl_b: Node = _prep_eligible_ctrl(packed)
	ctrl_b.pet_state["exists"] = true
	var r1: int = int(ctrl_b.villagers[0].resident_id)
	var r2: int = int(ctrl_b.villagers[1].resident_id)
	ctrl_b.pet_state["companion_rid"] = r1
	var fres: Dictionary = ctrl_b.found_outpost("青禾庄", "farm_outpost", [r1, r2])
	_assert_eq("15B_found_ok", bool(fres["ok"]), true)
	_assert_eq("15B_main_wood_20", int(ctrl_b.resources["wood"]), 20)
	_assert_eq("15B_main_stone_10", int(ctrl_b.resources["stone"]), 10)
	_assert_eq("15B_main_food_10", int(ctrl_b.resources["food"]), 10)
	_assert_eq("15B_main_water_10", int(ctrl_b.resources["water"]), 10)
	_assert_eq("15B_out_food_20", int(ctrl_b.outpost_state["stock"]["food"]), 20)
	_assert_eq("15B_out_water_20", int(ctrl_b.outpost_state["stock"]["water"]), 20)
	_assert_eq("15B_total_pop_4", ctrl_b.villagers.size() + (ctrl_b.outpost_state["residents"] as Array).size(), 4)
	_assert_eq("15B_lost_0", int(ctrl_b.villagers_lost), 0)
	_assert_eq("15B_pet_recalled_home", int(ctrl_b.pet_state["companion_rid"]), 0)
	_assert_eq("15B_duplicate_found_blocked", bool(ctrl_b.found_outpost("二号镇", "mine_outpost", [int(ctrl_b.villagers[0].resident_id), int(ctrl_b.villagers[1].resident_id)])["ok"]), false)
	_assert_eq("15B_same_day_no_prod", int(ctrl_b.outpost_state["stock"]["food"]), 20)

	_advance_day(ctrl_b, 2)
	_assert_eq("15C_farm_day1_food_24", int(ctrl_b.outpost_state["stock"]["food"]), 24)
	_assert_eq("15C_farm_day1_water_18", int(ctrl_b.outpost_state["stock"]["water"]), 18)
	ctrl_b.queue_free()
	await get_tree().process_frame

	# --- 15-C (Mine 10 days -> Day 11 halt) & 15-D (Transit, cap wait, return & reload) ---
	var ctrl_m: Node = _prep_eligible_ctrl(packed)
	var mr1: int = int(ctrl_m.villagers[0].resident_id)
	var mr2: int = int(ctrl_m.villagers[1].resident_id)
	ctrl_m.villagers[0].job_xp["iron_mine"] = 7
	ctrl_m.found_outpost("黑铁矿镇", "mine_outpost", [mr1, mr2])
	for d in range(2, 12):
		_advance_day(ctrl_m, d)
	_assert_eq("15C_mine_10d_food_0", int(ctrl_m.outpost_state["stock"]["food"]), 0)
	_assert_eq("15C_mine_10d_water_0", int(ctrl_m.outpost_state["stock"]["water"]), 0)
	_assert_eq("15C_mine_10d_ore_40", int(ctrl_m.outpost_state["stock"]["ore"]), 40)
	_advance_day(ctrl_m, 12) # Halted! No partial food/water/ore change
	_assert_eq("15C_day11_halt_ore_still_40", int(ctrl_m.outpost_state["stock"]["ore"]), 40)
	# Repeated modal open does NOT advance days
	ctrl_m.open_outpost_modal()
	await get_tree().process_frame
	ctrl_m.outpost_modal.close()
	ctrl_m.open_outpost_modal()
	await get_tree().process_frame
	_assert_eq("15C_open_no_day_advance", int(ctrl_m.total_days_survived), 12)
	ctrl_m.outpost_modal.close()

	# 15-D: Send 10 ore on Day 12 -> arrives Day 14 -> wait full cap Days 14..15 -> return -> reload -> arrive sender!
	var d_ship1: Dictionary = ctrl_m.dispatch_outpost_shipment("to_main", "ore", 10)
	_assert_eq("15D_ship_ok", bool(d_ship1["ok"]), true)
	var bid1: int = int((d_ship1["batch"] as Dictionary)["id"])
	_assert_eq("15D_same_day_outpost_ore_30", int(ctrl_m.outpost_state["stock"]["ore"]), 30)
	_assert_eq("15D_same_day_main_ore_0", int(ctrl_m.resources["ore"]), 0)

	ctrl_m.resources["ore"] = ctrl_m.resource_cap # Force full main warehouse!
	_advance_day(ctrl_m, 13)
	_assert_eq("15D_day13_still_in_transit", int(ctrl_m.resources["ore"]), ctrl_m.resource_cap)
	_advance_day(ctrl_m, 14) # Arrives at full cap -> waiting_unload!
	_assert_eq("15D_day14_waiting_unload", str(ctrl_m.outpost_state["shipments"][0]["status"]), "waiting_unload")
	_advance_day(ctrl_m, 15) # Waits a second day without losing cargo!
	_assert_eq("15D_day15_still_waiting_10", int(ctrl_m.outpost_state["shipments"][0]["qty"]), 10)

	var ret_s: Dictionary = ctrl_m.return_outpost_shipment(bid1)
	_assert_eq("15D_return_ok", bool(ret_s["ok"]), true)
	_assert_eq("15D_return_keeps_id", int((ret_s["batch"] as Dictionary)["id"]), bid1)
	var ret_save: Dictionary = ctrl_m._build_save_dict()
	ctrl_m.queue_free()
	await get_tree().process_frame
	var ctrl_m2: Node = _make_ctrl(packed, ret_save)
	_advance_day(ctrl_m2, 16)
	_advance_day(ctrl_m2, 17) # Returns back to outpost cleanly (+10 -> 40)
	_assert_eq("15D_returned_to_outpost_40", int(ctrl_m2.outpost_state["stock"]["ore"]), 40)
	_assert_eq("15D_shipments_empty_after_return", (ctrl_m2.outpost_state["shipments"] as Array).size(), 0)
	ctrl_m2.queue_free()
	await get_tree().process_frame

	# --- 15-E: Resident transfer / full-cap recall block / XP preservation / pastoral view / disjoint IDs ---
	var ctrl_e: Node = _prep_eligible_ctrl(packed)
	var er1: int = int(ctrl_e.villagers[0].resident_id)
	var er2: int = int(ctrl_e.villagers[1].resident_id)
	ctrl_e.villagers[0].job_xp["iron_mine"] = 12
	ctrl_e.found_outpost("林边分镇", "farm_outpost", [er1, er2])
	# Fill main town to pop_cap so recall MUST fail cleanly
	while ctrl_e.villagers.size() < ctrl_e.get_pop_cap():
		ctrl_e._spawn_villager("满员%d" % ctrl_e.villagers.size(), ctrl_e.get_town_center_pos())
	var rec_fail: Dictionary = ctrl_e.recall_villager_from_outpost(er1)
	_assert_eq("15E_full_pop_recall_blocked", bool(rec_fail["ok"]), false)
	_assert_eq("15E_full_pop_outpost_still_2", (ctrl_e.outpost_state["residents"] as Array).size(), 2)

	# Build a house (+2 pop cap) -> recall er1 succeeds preserving XP=12; cannot steal occupied jobs
	ctrl_e._spawn_building("house", Vector2i(3, 2), true)
	var rec_ok: Dictionary = ctrl_e.recall_villager_from_outpost(er1)
	_assert_eq("15E_recall_ok", bool(rec_ok["ok"]), true)
	var restored_v: Node2D = ctrl_e.get_villager_by_resident_id(er1)
	_assert_true("15E_restored_exists", restored_v != null)
	_assert_eq("15E_restored_xp_12", int(restored_v.job_xp["iron_mine"]), 12)

	# Check pastoral_modal shows remaining outpost resident er2 as [驻分镇]
	ctrl_e.pastoral_modal.open(0, restored_v)
	await get_tree().process_frame
	var has_outpost_tag: bool = false
	for btn_v in ctrl_e.pastoral_modal._roster_btn_map.values():
		if btn_v is Button and (btn_v as Button).text.contains("[驻分镇]"):
			has_outpost_tag = true
	_assert_true("15E_pastoral_shows_outpost_tag", has_outpost_tag)
	ctrl_e.pastoral_modal.close()

	# Save & reload -> disjoint resident IDs between main town and outpost
	var dis_save: Dictionary = ctrl_e._build_save_dict()
	ctrl_e.queue_free()
	await get_tree().process_frame
	var ctrl_dis: Node = _make_ctrl(packed, dis_save)
	var main_ids: Dictionary = {}
	for v in ctrl_dis.villagers:
		main_ids[int(v.resident_id)] = true
	var overlap: int = 0
	for ores in ctrl_dis.outpost_state["residents"]:
		if main_ids.has(int(ores["resident_id"])):
			overlap += 1
	_assert_eq("15E_disjoint_ids_overlap_0", overlap, 0)
	ctrl_dis.queue_free()
	await get_tree().process_frame

	# --- 15-F: 10-day cross-system run with Day 4 & Day 7 saves, conservation, 3x compare, max bytes, empty gameover ---
	var ctrl_f: Node = _prep_eligible_ctrl(packed)
	ctrl_f.world_seed = 777123
	ctrl_f._spawn_building("house", Vector2i(3, 2), true)
	var fr1: int = int(ctrl_f.villagers[0].resident_id)
	var fr2: int = int(ctrl_f.villagers[1].resident_id)
	ctrl_f.found_outpost("南岭矿镇", "mine_outpost", [fr1, fr2])

	var max_save_bytes: int = 0
	var trace_batches_1x: Array[String] = []
	for d in range(2, 12):
		if d == 3:
			var ds3: Dictionary = ctrl_f.dispatch_outpost_shipment("to_main", "ore", 4)
			if bool(ds3["ok"]):
				trace_batches_1x.append("d3:%d:%d" % [int(ds3["batch"]["arrive_day"]), int(ds3["batch"]["qty"])])
		if d == 4:
			# Save twice at Day 4 while cargo is in transit
			for _s in range(2):
				var sv4: Dictionary = ctrl_f._build_save_dict()
				max_save_bytes = maxi(max_save_bytes, JSON.stringify(sv4).to_utf8_buffer().size())
				ctrl_f.queue_free()
				await get_tree().process_frame
				ctrl_f = _make_ctrl(packed, sv4)
		if d == 6:
			var ds6: Dictionary = ctrl_f.dispatch_outpost_shipment("to_outpost", "food", 6)
			if bool(ds6["ok"]):
				trace_batches_1x.append("d6:%d:%d" % [int(ds6["batch"]["arrive_day"]), int(ds6["batch"]["qty"])])
		if d == 7:
			# Save twice at Day 7 while outpost cap is tested
			for _s2 in range(2):
				var sv7: Dictionary = ctrl_f._build_save_dict()
				max_save_bytes = maxi(max_save_bytes, JSON.stringify(sv7).to_utf8_buffer().size())
				ctrl_f.queue_free()
				await get_tree().process_frame
				ctrl_f = _make_ctrl(packed, sv7)

		# Verify daily ore conservation: prev(main+out+transit) + prod == cur(main+out+transit)
		var prev_ore_total: int = int(ctrl_f.resources["ore"]) + int(ctrl_f.outpost_state["stock"]["ore"]) + ShipmentRules.get_total_in_transit(ctrl_f.outpost_state, "ore")
		var active_pop_f: int = (ctrl_f.outpost_state["residents"] as Array).size()
		var has_food_water: bool = int(ctrl_f.outpost_state["stock"]["food"]) >= active_pop_f and int(ctrl_f.outpost_state["stock"]["water"]) >= active_pop_f
		var expected_ore_prod: int = mini(2 * active_pop_f, 100 - int(ctrl_f.outpost_state["stock"]["ore"])) if has_food_water else 0
		_advance_day(ctrl_f, d)
		var cur_ore_total: int = int(ctrl_f.resources["ore"]) + int(ctrl_f.outpost_state["stock"]["ore"]) + ShipmentRules.get_total_in_transit(ctrl_f.outpost_state, "ore")
		_assert_eq("15F_ore_conservation_d%d" % d, cur_ore_total, prev_ore_total + expected_ore_prod)
		if d == 10:
			var rec_f: Dictionary = ctrl_f.recall_villager_from_outpost(fr1)
			_assert_eq("15F_day10_recall_ok", bool(rec_f["ok"]), true)

	# Measure tab/modal open timing & capture OutpostModal screenshot
	var t0: int = Time.get_ticks_usec()
	ctrl_f.open_outpost_modal()
	await get_tree().process_frame
	var t1: int = Time.get_ticks_usec()
	print("OUTPOST_UI_PERF | open_ms=%.3f | max_save_bytes=%d | ledger_count=%d" % [float(t1 - t0) / 1000.0, max_save_bytes, (ctrl_f.outpost_state["ledger"] as Array).size()])
	_assert_true("15F_save_under_64kib", max_save_bytes < 65536, "bytes=%d" % max_save_bytes)
	await _capture("15f_outpost_modal.png")
	ctrl_f.outpost_modal.close()

	# Verify empty main town STILL triggers Game Over even with resident remaining at Outpost!
	for vx in ctrl_f.villagers.duplicate():
		ctrl_f.on_villager_died(vx, "清空")
		vx.is_dead = true
		vx.queue_free()
	await get_tree().process_frame
	_assert_eq("15F_empty_main_triggers_gameover", ctrl_f.is_game_over, true)
	ctrl_f.queue_free()
	await get_tree().process_frame

	# 3x speed run verifying identical shipment arrival days & quantities
	var ctrl_3x: Node = _prep_eligible_ctrl(packed)
	ctrl_3x.world_seed = 777123
	ctrl_3x.found_outpost("南岭矿镇", "mine_outpost", [int(ctrl_3x.villagers[0].resident_id), int(ctrl_3x.villagers[1].resident_id)])
	ctrl_3x.time_scale = 3.0
	var trace_batches_3x: Array[String] = []
	for d3x in range(2, 12):
		if d3x == 3:
			var b3: Dictionary = ctrl_3x.dispatch_outpost_shipment("to_main", "ore", 4)
			if bool(b3["ok"]):
				trace_batches_3x.append("d3:%d:%d" % [int(b3["batch"]["arrive_day"]), int(b3["batch"]["qty"])])
		if d3x == 6:
			var b6: Dictionary = ctrl_3x.dispatch_outpost_shipment("to_outpost", "food", 6)
			if bool(b6["ok"]):
				trace_batches_3x.append("d6:%d:%d" % [int(b6["batch"]["arrive_day"]), int(b6["batch"]["qty"])])
		ctrl_3x._process(0.05)
		_advance_day(ctrl_3x, d3x)
	_assert_eq("15F_3x_batch_match", trace_batches_3x, trace_batches_1x)
	ctrl_3x.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_15_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)
