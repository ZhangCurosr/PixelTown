# Usage: godot --path game res://tests/test_people_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 02-A through 02-E (resident_id persistence/migration, deterministic talents,
# manual assignments/conflicts/demolish cleanup, mastery batch XP & production multipliers, inspector UI,
# roster scroll preservation, and save UTF-8 byte count).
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


func _assert_approx(label: String, actual: float, expected: float, tol: float = 0.001) -> void:
	if absf(actual - expected) <= tol:
		print("PASS | %s | actual=%.4f" % [label, actual])
	else:
		var msg := "FAIL | %s | actual=%.4f | expected=%.4f" % [label, actual, expected]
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


func _instantiate_from_save(packed: PackedScene, save_dict: Dictionary) -> Node:
	GameData.cached_save_data = save_dict.duplicate(true)
	GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	return ctrl


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	# --- 02-A: Legacy save with two "阿木", remove #2, recruit #3, reload with swapped array order ---
	var base_ctrl: Node = packed.instantiate()
	add_child(base_ctrl)
	var legacy_save: Dictionary = base_ctrl._build_save_dict()
	base_ctrl.queue_free()
	await get_tree().process_frame

	legacy_save["schemaVersion"] = 7
	legacy_save.erase("extensions")
	legacy_save["villagers_data"] = [
		{"name": "阿木", "trait_id": "industrious", "affinity": 10, "gifts_today": 0},
		{"name": "阿木", "trait_id": "cheerful", "affinity": 20, "gifts_today": 0},
	]
	var c_a1: Node = _instantiate_from_save(packed, legacy_save)
	_assert_eq("02A_legacy_amu1_id", int(c_a1.villagers[0].resident_id), 1)
	_assert_eq("02A_legacy_amu2_id", int(c_a1.villagers[1].resident_id), 2)

	# Remove #2 and recruit new villager -> must get #3
	var v2: Node2D = c_a1.villagers[1]
	c_a1.villagers.erase(v2)
	v2.queue_free()
	var v3: Node2D = c_a1._spawn_villager("阿青", c_a1.get_town_center_pos())
	_assert_eq("02A_recruit_after_remove_gets_3", int(v3.resident_id), 3)

	# Save, swap array order, reload via real GameData.pending_load_save path -> IDs follow each person
	var save_swapped: Dictionary = JSON.parse_string(JSON.stringify(c_a1._build_save_dict())) as Dictionary
	c_a1.queue_free()
	await get_tree().process_frame

	var vlist_sw: Array = save_swapped["villagers_data"]
	var tmp_v: Variant = vlist_sw[0]
	vlist_sw[0] = vlist_sw[1]
	vlist_sw[1] = tmp_v
	var c_a2: Node = _instantiate_from_save(packed, save_swapped)
	_assert_eq("02A_swapped_first_is_id3", int(c_a2.villagers[0].resident_id), 3)
	_assert_eq("02A_swapped_first_name", str(c_a2.villagers[0].villager_name), "阿青")
	_assert_eq("02A_swapped_second_is_id1", int(c_a2.villagers[1].resident_id), 1)
	_assert_eq("02A_swapped_second_name", str(c_a2.villagers[1].villager_name), "阿木")

	# --- 02-B: Deterministic talents & preserve trait_id + gift preferences ---
	var t_roll1: String = ProfessionRules.roll_talent(202612, 1)
	var t_roll2: String = ProfessionRules.roll_talent(202612, 1)
	var t_roll3: String = ProfessionRules.roll_talent(202612, 1)
	_assert_eq("02B_deterministic_talent_1_2", t_roll1, t_roll2)
	_assert_eq("02B_deterministic_talent_2_3", t_roll2, t_roll3)
	_assert_approx("02B_artisan_at_farm_is_1", ProfessionRules.compute_worker_speed_mult("artisan", "farm", 0), 1.0)
	_assert_approx("02B_artisan_at_bakery_is_115", ProfessionRules.compute_worker_speed_mult("artisan", "bakery", 0), 1.15)

	var v_ind: Node2D = c_a2.villagers[1]
	var fav_item: String = str(GameData.get_trait_by_id(str(v_ind.trait_id))["favorites"][0])
	var expected_pts: int = int(GameData.get_gift_reaction(str(v_ind.trait_id), fav_item)["points"])
	c_a2.specialty_crops[fav_item] = 2
	var aff_before: int = int(v_ind.affinity)
	c_a2.give_gift_to_villager(v_ind, fav_item)
	_assert_eq("02B_favorite_gift_affinity_delta", int(v_ind.affinity) - aff_before, expected_pts)
	c_a2.queue_free()
	await get_tree().process_frame

	# --- 02-C, 02-D, 02-E: Two same-name villagers rotating on one farm, conflict confirm, demolish clear, speed & XP ---
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl._init_noise(202612)
	for old_v in ctrl.villagers.duplicate():
		ctrl.villagers.erase(old_v)
		old_v.queue_free()
	ctrl.people_state = {"next_id": 1, "assignments": []}
	var va1: Node2D = ctrl._spawn_villager("阿木", ctrl.get_town_center_pos(), "industrious", 0, 1, "green_thumb", {"farm": 0, "iron_mine": 0, "bakery": 0})
	var va2: Node2D = ctrl._spawn_villager("阿木", ctrl.get_town_center_pos(), "cheerful", 0, 2, "artisan", {"farm": 0, "iron_mine": 0, "bakery": 0})

	var farm_cell := Vector2i(3, 1)
	var farm_bid: int = ctrl._spawn_building("farm", farm_cell, true)
	ctrl.buildings[farm_bid]["crop_id"] = "golden_wheat"
	ctrl.buildings[farm_bid]["auto_crop"] = false
	ctrl.morale = 60.0 # 0.55 + 60 * 0.0075 = 1.00 exact baseline
	ctrl.time_scale = 0.0
	ctrl.researched_techs.clear()
	ctrl.season_index = 0
	ctrl.celebration_buff_timer = 0.0
	ctrl._recompute_irrigation()
	ctrl.buildings[farm_bid]["is_irrigated"] = false

	# 1. Empty slot -> 1.0s timer
	ctrl._jobs_dirty = false
	va1.assign_job(-1, "")
	va2.assign_job(-1, "")
	ctrl.buildings[farm_bid]["prod_timer"] = 0.0
	ctrl._tick_buildings(1.0)
	_assert_approx("02E_empty_farm_1s_timer", float(ctrl.buildings[farm_bid]["prod_timer"]), 1.0)
	if not _capture_dir.is_empty():
		ctrl._select_building(farm_bid)
		await get_tree().process_frame
		await get_tree().process_frame
		var img_empty: Image = get_viewport().get_texture().get_image()
		if img_empty != null:
			img_empty.save_png(_capture_dir.path_join("02e_farm_empty.png"))

	# 2. Assign #1 阿木 (green_thumb, 0xp) -> conflict check when assigning #2
	var a1_res: Dictionary = ctrl.assign_villager_to_building(1, farm_bid, true)
	_assert_eq("02C_assign_v1_ok", a1_res["ok"], true)
	var a2_try: Dictionary = ctrl.assign_villager_to_building(2, farm_bid, false)
	_assert_eq("02C_conflict_requires_confirm", a2_try["needs_confirm"], true)
	_assert_eq("02C_only_one_holder_on_farm", ctrl.get_building_assignment_resident_id(farm_bid), 1)

	# 1s simulation with matching green_thumb (0xp) -> 1.15s
	ctrl.buildings[farm_bid]["prod_timer"] = 0.0
	ctrl._tick_buildings(1.0)
	_assert_approx("02E_talent_match_1s_timer", float(ctrl.buildings[farm_bid]["prod_timer"]), 1.15)
	if not _capture_dir.is_empty():
		ctrl._select_building(farm_bid)
		await get_tree().process_frame
		await get_tree().process_frame
		var img_tal: Image = get_viewport().get_texture().get_image()
		if img_tal != null:
			img_tal.save_png(_capture_dir.path_join("02e_farm_talent.png"))

	# 3. 02-D: Full warehouse must NOT gain XP; space available gains XP across 5 batches -> mult 1.25; 15 batches -> master 1.35
	ctrl.resources["food"] = ctrl.resource_cap
	ctrl.buildings[farm_bid]["prod_timer"] = 5.95
	ctrl._tick_buildings(0.1)
	_assert_eq("02D_full_warehouse_no_xp", int(va1.job_xp["farm"]), 0)

	ctrl.resources["food"] = 10
	for _b in range(5):
		ctrl.buildings[farm_bid]["prod_timer"] = 5.95
		ctrl._tick_buildings(0.1)
	_assert_eq("02D_after_5_batches_xp5", int(va1.job_xp["farm"]), 5)
	_assert_approx("02D_after_5_batches_mult_125", float(ctrl.get_building_production_speed_info(farm_bid)["mult"]), 1.25)

	# Swap #2 in with confirm=true, verify #1 leaves farm_bid and keeps 5 xp when swapping back
	var a2_conf: Dictionary = ctrl.assign_villager_to_building(2, farm_bid, true)
	_assert_eq("02C_confirm_swap_to_v2_ok", a2_conf["ok"], true)
	_assert_true("02C_v1_released_from_farm", int(va1.job_building_id) != farm_bid, "v1_job=%d" % int(va1.job_building_id))
	_assert_eq("02C_v2_assigned", va2.job_building_id, farm_bid)
	ctrl.assign_villager_to_building(1, farm_bid, true)
	_assert_eq("02D_v1_keeps_5xp_after_swap", int(va1.job_xp["farm"]), 5)

	# Expedition leaves assignment intact but bonus = 1.0x while away
	va1.state = va1.State.ON_EXPEDITION
	var away_info: Dictionary = ctrl.get_building_production_speed_info(farm_bid)
	_assert_eq("02C_expedition_not_on_duty", away_info["on_duty"], false)
	_assert_approx("02C_expedition_no_bonus", float(away_info["mult"]), 1.0)
	va1.state = va1.State.IDLE

	# Reach 15 batches -> master 1.35x, capture 3rd screenshot
	for _b2 in range(10):
		ctrl.buildings[farm_bid]["prod_timer"] = 5.95
		ctrl._tick_buildings(0.1)
	_assert_eq("02D_after_15_batches_xp15", int(va1.job_xp["farm"]), 15)
	ctrl.buildings[farm_bid]["prod_timer"] = 0.0
	ctrl._tick_buildings(1.0)
	_assert_approx("02E_master_match_1s_timer", float(ctrl.buildings[farm_bid]["prod_timer"]), 1.35)
	if not _capture_dir.is_empty():
		ctrl._select_building(farm_bid)
		await get_tree().process_frame
		await get_tree().process_frame
		var img_mas: Image = get_viewport().get_texture().get_image()
		if img_mas != null:
			img_mas.save_png(_capture_dir.path_join("02e_farm_master.png"))

	# Save before adding scroll-test extra villagers
	var save_02: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	var save_bytes: int = JSON.stringify(save_02).to_utf8_buffer().size()
	print("SAVE_UTF8_BYTES=%d" % save_bytes)
	_assert_true("save_under_64kib", save_bytes < 65536, "bytes=%d" % save_bytes)

	# Roster modal scroll preservation with overflowing list (12 villagers) & same-name selection
	for k in range(10):
		ctrl._spawn_villager("镇民%d" % k, ctrl.get_town_center_pos())
	ctrl._open_pastoral_modal(0, va2)
	await get_tree().process_frame
	ctrl.pastoral_modal.roster_scroll.scroll_vertical = 24
	ctrl.pastoral_modal.refresh()
	_assert_eq("02E_roster_scroll_preserved", ctrl.pastoral_modal.roster_scroll.scroll_vertical, 24)
	_assert_eq("02E_roster_selected_rid_2", ctrl.pastoral_modal.selected_resident_id, 2)
	ctrl.pastoral_modal.close()
	ctrl.queue_free()
	await get_tree().process_frame

	# Reload via real GameData.pending_load_save path -> XP and assignment preserved, +1 batch -> 16
	var ctrl_reloaded: Node = _instantiate_from_save(packed, save_02)
	var rel_v1: Node2D = ctrl_reloaded.get_villager_by_resident_id(1)
	var rel_farm_bid: int = ctrl_reloaded._find_building_by_cell_and_type(farm_cell, "farm")
	_assert_eq("02E_reload_v1_xp_15", int(rel_v1.job_xp["farm"]), 15)
	_assert_eq("02E_reload_v1_job_farm_bid", int(rel_v1.job_building_id), rel_farm_bid)
	ctrl_reloaded.resources["food"] = 10
	ctrl_reloaded.buildings[rel_farm_bid]["prod_timer"] = 5.95
	ctrl_reloaded._tick_buildings(0.1)
	_assert_eq("02E_reload_accumulates_to_16", int(rel_v1.job_xp["farm"]), 16)

	# Demolish farm -> rebuild on same cell does NOT inherit old manual assignment
	ctrl_reloaded._demolish_building(rel_farm_bid)
	_assert_eq("02C_demolish_clears_assignment", (ctrl_reloaded.people_state["assignments"] as Array).size(), 0)
	var rebuilt_bid: int = ctrl_reloaded._spawn_building("farm", farm_cell, true)
	ctrl_reloaded._sync_villager_jobs()
	_assert_eq("02C_rebuild_same_cell_not_inherited", ctrl_reloaded.get_building_assignment_resident_id(rebuilt_bid), 0)

	ctrl_reloaded.queue_free()
	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	if _failures.is_empty():
		print("ALL_02_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
