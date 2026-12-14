# Usage: godot --path game res://tests/test_people_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 02-A through 02-E (resident_id persistence/migration, deterministic talents,
# manual assignments/conflicts/demolish cleanup, mastery batch XP & production multipliers, inspector UI,
# roster scroll preservation, and save UTF-8 byte count).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []
var _capture_dir: String = ""


const PetsOps = preload("res://scripts/controller/pets.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")
const ProductionApi = preload("res://modules/production/production_api.gd")
const PopulationApi = preload("res://modules/population/population_api.gd")
const AgentAiApi = preload("res://modules/intelligence/agent_ai_api.gd")
const OutpostOps = preload("res://scripts/controller/outpost.gd")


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
	_stop_audio()
	call_deferred("_run_all")


## Mutes and releases the shared BGM/SFX streams so the headless test exits without audio leaks.
func _stop_audio() -> void:
	if SfxManager == null:
		return
	SfxManager.set_muted(true)
	SfxManager.stop_all()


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
	await get_tree().process_frame
	await _run_arch16_id_and_rng_tests(packed)
	await _run_arch17_production_tests(packed)
	await _run_arch18_population_tests(packed)
	await _run_arch25_lod_tests(packed)
	await _run_arch27_agent_ai_tests(packed)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	_stop_audio()
	for _i in range(3):
		await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_02_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)


func _run_arch16_id_and_rng_tests(packed: PackedScene) -> void:
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c_base: Node = packed.instantiate()
	add_child(c_base)
	c_base.time_scale = 0.0
	c_base._init_noise(771122)
	c_base.chunks.clear()
	c_base._ensure_chunks_around(c_base.get_town_center_pos(), 2, 99)
	var t_0_0: int = int(c_base.get_terrain_at(Vector2i(0, 0)))
	var t_4_m3: int = int(c_base.get_terrain_at(Vector2i(4, -3)))
	var t_m6_5: int = int(c_base.get_terrain_at(Vector2i(-6, 5)))
	var base_save: Dictionary = JSON.parse_string(JSON.stringify(c_base._build_save_dict())) as Dictionary
	c_base.queue_free()
	await get_tree().process_frame

	# 1. Continuous 10-day weather sequence
	var c_cont: Node = _instantiate_from_save(packed, base_save)
	c_cont.time_scale = 0.0
	_assert_eq("ARCH16_terrain_0_0_preserved", int(c_cont.get_terrain_at(Vector2i(0, 0))), t_0_0)
	_assert_eq("ARCH16_terrain_4_m3_preserved", int(c_cont.get_terrain_at(Vector2i(4, -3))), t_4_m3)
	_assert_eq("ARCH16_terrain_m6_5_preserved", int(c_cont.get_terrain_at(Vector2i(-6, 5))), t_m6_5)

	for _d in range(10):
		c_cont._tick_time_and_seasons(c_cont.SECONDS_PER_DAY)
	var w_cont: Array[String] = c_cont.weather_history.duplicate()
	_assert_eq("ARCH16_cont_10_weather_days", w_cont.size(), 10)
	c_cont.queue_free()
	await get_tree().process_frame

	# 2. Reload mid-run + draw extra pet/economy RNGs -> must match next 10 weather rolls identically
	var c_rel1: Node = _instantiate_from_save(packed, base_save)
	c_rel1.time_scale = 0.0
	for _p in range(17):
		PetsOps.roll_pet_quirk(c_rel1)
	c_rel1.rng_streams.randf_stream("economy")
	for _d1 in range(5):
		c_rel1._tick_time_and_seasons(c_rel1.SECONDS_PER_DAY)
	var w_part1: Array[String] = c_rel1.weather_history.duplicate()
	var mid_save: Dictionary = JSON.parse_string(JSON.stringify(c_rel1._build_save_dict())) as Dictionary
	c_rel1.queue_free()
	await get_tree().process_frame

	var c_rel2: Node = _instantiate_from_save(packed, mid_save)
	c_rel2.time_scale = 0.0
	for _p2 in range(11):
		PetsOps.roll_pet_quirk(c_rel2)
	for _d2 in range(5):
		c_rel2._tick_time_and_seasons(c_rel2.SECONDS_PER_DAY)
	var w_combined: Array[String] = w_part1.duplicate()
	for wid in c_rel2.weather_history:
		w_combined.append(wid)
	_assert_eq("ARCH16_reload_weather_matches_continuous_10", w_combined, w_cont)
	c_rel2.queue_free()
	await get_tree().process_frame

	# 3. Different world seed has independent RNG streams
	var diff_save: Dictionary = base_save.duplicate(true)
	diff_save["world_seed"] = 998844
	if diff_save.get("extensions") is Dictionary:
		(diff_save["extensions"] as Dictionary).erase("rng_streams")
	var c_diff: Node = _instantiate_from_save(packed, diff_save)
	c_diff.time_scale = 0.0
	var s_a: Array[float] = []
	var s_b: Array[float] = []
	c_diff.rng_streams.init_from_world_seed(771122)
	for _i in range(5):
		s_a.append(c_diff.rng_streams.randf_stream("weather"))
	c_diff.rng_streams.init_from_world_seed(998844)
	for _j in range(5):
		s_b.append(c_diff.rng_streams.randf_stream("weather"))
	_assert_true("ARCH16_different_world_seeds_independent", s_a != s_b, "%s vs %s" % [str(s_a), str(s_b)])

	# 4. Resident depart -> spawn -> recall -> birth ID uniqueness + runtime node ID separation
	c_diff.resources["wood"] = 500
	c_diff.resources["stone"] = 500
	c_diff.resources["food"] = 500
	c_diff.resources["water"] = 500
	c_diff.resources["gold"] = 500
	c_diff.noble_rank_index = 2
	Diplomacy.mark_met(c_diff.diplomacy_state, "ridge", 1, false)
	var extra_v1: Node2D = c_diff._spawn_villager("迁出甲", c_diff.get_town_center_pos())
	var extra_v2: Node2D = c_diff._spawn_villager("迁出乙", c_diff.get_town_center_pos())
	var rid_out1: int = int(extra_v1.resident_id)
	var rid_out2: int = int(extra_v2.resident_id)
	var rt_id_before: int = int(extra_v1.get_meta("runtime_node_id", 0))
	_assert_true("ARCH16_runtime_node_id_positive", rt_id_before > 0, "rt=%d" % rt_id_before)

	var found_res: Dictionary = c_diff.found_outpost("北境分镇", "farm_outpost", [rid_out1, rid_out2])
	_assert_eq("ARCH16_found_outpost_ok", bool(found_res.get("ok", false)), true)
	var mid_born: Node2D = c_diff._spawn_villager("新镇民丙", c_diff.get_town_center_pos())
	var mid_rid: int = int(mid_born.resident_id)
	_assert_true("ARCH16_mid_spawn_not_reused", mid_rid > rid_out2, "mid=%d out2=%d" % [mid_rid, rid_out2])

	# Need >= 2 residents in outpost before recall; add 1 more or directly allow recall after adding to outpost
	var extra_v3: Node2D = c_diff._spawn_villager("补员丁", c_diff.get_town_center_pos())
	var snap3: Dictionary = {"resident_id": int(extra_v3.resident_id), "name": "补员丁", "trait_id": "", "talent_id": extra_v3.talent_id, "affinity": 0, "gifts_today": 0, "job_xp": {}, "birth_day": -1}
	c_diff.villagers.erase(extra_v3)
	extra_v3.queue_free()
	(c_diff.outpost_state["residents"] as Array).append(snap3)

	var rec_res: Dictionary = c_diff.recall_villager_from_outpost(rid_out1)
	_assert_eq("ARCH16_recall_ok", bool(rec_res.get("ok", false)), true)
	var recalled_v: Node2D = c_diff.get_villager_by_resident_id(rid_out1)
	_assert_true("ARCH16_recalled_keeps_persistent_rid", recalled_v != null and int(recalled_v.resident_id) == rid_out1, "rid=%d" % rid_out1)
	var newborn_after: int = IdAllocator.allocate_resident_id(c_diff.people_state)
	_assert_true("ARCH16_newborn_strictly_greater_after_recall", newborn_after > mid_rid and newborn_after != rid_out1 and newborn_after != rid_out2, "newborn=%d mid=%d" % [newborn_after, mid_rid])

	# Reload verifies persistent resident_id stays while runtime_node_id re-allocates cleanly from 1
	var id_save: Dictionary = JSON.parse_string(JSON.stringify(c_diff._build_save_dict())) as Dictionary
	c_diff.queue_free()
	await get_tree().process_frame
	var c_id_rel: Node = _instantiate_from_save(packed, id_save)
	c_id_rel.time_scale = 0.0
	var rel_rec: Node2D = c_id_rel.get_villager_by_resident_id(rid_out1)
	_assert_true("ARCH16_reload_preserves_resident_id", rel_rec != null and int(rel_rec.resident_id) == rid_out1, "rid=%d" % rid_out1)
	_assert_true("ARCH16_reload_new_runtime_node_id", rel_rec != null and int(rel_rec.get_meta("runtime_node_id", 0)) > 0, "rt=%s" % str(rel_rec.get_meta("runtime_node_id", 0) if rel_rec != null else 0))
	c_id_rel.queue_free()
	await get_tree().process_frame


func _run_arch17_production_tests(packed: PackedScene) -> void:
	# 1. Headless pure recipe tests (windmill: 3 food -> 3 flour in 6.0s)
	var b_wm := {"type": "windmill", "level": 1, "prod_timer": 0.0, "on_fire": false}
	var inv := {"food": 10, "flour": 0}
	var r_work := ProductionApi.tick_building_recipe(b_wm, 1.0, 0, {"worker_mult": 1.15}, inv, 100)
	_assert_approx("ARCH17_rule_worker_only_115", float(r_work["timer"]), 1.15)

	b_wm["prod_timer"] = 0.0
	var r_nb := ProductionApi.tick_building_recipe(b_wm, 1.0, 0, {"neighborhood_mult": 1.10}, inv, 100)
	_assert_approx("ARCH17_rule_nb_only_110", float(r_nb["timer"]), 1.10)

	b_wm["prod_timer"] = 0.0
	var r_pol := ProductionApi.tick_building_recipe(b_wm, 1.0, 0, {"policy_mult": 1.15}, inv, 100)
	_assert_approx("ARCH17_rule_policy_only_115", float(r_pol["timer"]), 1.15)

	b_wm["prod_timer"] = 0.0
	var combo_m := {"worker_mult": 1.15, "neighborhood_mult": 1.10, "policy_mult": 1.15}
	var panel_mult: float = ProductionApi.compute_effective_mult(combo_m)
	var r_combo := ProductionApi.tick_building_recipe(b_wm, 1.0, 0, combo_m, inv, 100)
	_assert_approx("ARCH17_rule_all3_matches_panel", float(r_combo["timer"]), panel_mult)

	# Complete 1 batch of flour
	b_wm["prod_timer"] = 5.5
	var r_done := ProductionApi.tick_building_recipe(b_wm, 1.0, 0, {}, inv, 100)
	_assert_eq("ARCH17_rule_flour_plus_3", int((r_done["produced"] as Dictionary).get("flour", 0)), 3)
	_assert_eq("ARCH17_rule_food_minus_3", int(inv["food"]), 7)
	_assert_eq("ARCH17_rule_inv_flour_3", int(inv["flour"]), 3)

	# Missing input
	var inv_short := {"food": 2, "flour": 0}
	b_wm["prod_timer"] = 5.5
	var r_short := ProductionApi.tick_building_recipe(b_wm, 1.0, 0, {}, inv_short, 100)
	_assert_eq("ARCH17_rule_shortage_halted", str(r_short["halted_reason"]), "missing_input")
	_assert_eq("ARCH17_rule_shortage_food_untouched", int(inv_short["food"]), 2)

	# Warehouse full
	var inv_full := {"food": 10, "flour": 50}
	b_wm["prod_timer"] = 5.5
	var r_full := ProductionApi.tick_building_recipe(b_wm, 1.0, 0, {}, inv_full, 50)
	_assert_eq("ARCH17_rule_full_halted", str(r_full["halted_reason"]), "warehouse_full")
	_assert_eq("ARCH17_rule_full_food_untouched", int(inv_full["food"]), 10)
	_assert_eq("ARCH17_rule_full_xp_0", int(r_full["grant_worker_xp"]), 0)

	# Winter halt check
	var b_crop := {"type": "farm", "level": 1, "prod_timer": 2.0, "on_fire": false}
	var w_recipe := {"input_cost": {}, "produce_type": "food", "produce_amount": 4, "produce_interval": 6.0, "winter_halt": true}
	var r_wint := ProductionApi.tick_building_recipe(b_crop, 2.0, 3, {}, inv, 100, w_recipe)
	_assert_eq("ARCH17_rule_winter_dormant", str(r_wint["halted_reason"]), "dormant_winter")
	_assert_approx("ARCH17_rule_winter_timer_paused", float(r_wint["timer"]), 2.0)

	# 2. Real scene verification (windmill, winter halt, panel vs timer, demolish/rebuild, save/reload first frame)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c: Node = packed.instantiate()
	add_child(c)
	c.time_scale = 0.0
	c.morale = 75.0 # morale work_mult == 1.0
	c.noble_rank_index = 1
	c.resources["food"] = 10
	c.resources["flour"] = 0
	var wm_cell := Vector2i(3, 3)
	var wm_bid: int = c._spawn_building("windmill", wm_cell, true)
	_assert_true("ARCH17_scene_windmill_spawned", wm_bid > 0, "bid=%d" % wm_bid)
	c.buildings[wm_bid]["prod_timer"] = 5.5
	c._tick_buildings(1.0)
	_assert_eq("ARCH17_scene_windmill_flour_3", int(c.resources["flour"]), 3)
	_assert_eq("ARCH17_scene_windmill_food_7", int(c.resources["food"]), 7)

	# Full warehouse in real scene
	c.resources["flour"] = c.resource_cap
	c.resources["food"] = 10
	c.buildings[wm_bid]["prod_timer"] = 5.5
	c._tick_buildings(1.0)
	_assert_true("ARCH17_scene_windmill_full_note", str(c.buildings[wm_bid]["status_note"]).contains("满"), str(c.buildings[wm_bid]["status_note"]))
	_assert_eq("ARCH17_scene_windmill_full_food_preserved", int(c.resources["food"]), 10)

	# Winter dormant farm vs frost_radish + badge
	var f_bid: int = c._spawn_building("farm", Vector2i(-3, 3), true)
	c.season_index = 3
	c.set_farm_crop(f_bid, "golden_wheat", true)
	c.buildings[f_bid]["prod_timer"] = 1.5
	c._tick_buildings(1.0)
	_assert_approx("ARCH17_scene_winter_farm_paused", float(c.buildings[f_bid]["prod_timer"]), 1.5)
	_assert_true("ARCH17_scene_winter_farm_note", str(c.buildings[f_bid]["status_note"]).contains("休眠冻停"), str(c.buildings[f_bid]["status_note"]))
	c.set_farm_crop(f_bid, "frost_radish", true)
	c.dispatch_choose_policy("test", "arch17_agri", "agriculture", "commit")
	var panel_f: float = float(c.get_building_production_speed_info(f_bid)["mult"])
	var rank_tech: float = 1.0 + float(GameData.get_noble_rank_def(c.noble_rank_index).get("prod_mult", 0.0))
	var expected_timer: float = panel_f * c.get_happiness_work_mult() * rank_tech
	c.buildings[f_bid]["prod_timer"] = 0.0
	c._tick_buildings(1.0)
	_assert_approx("ARCH17_scene_farm_timer_matches_panel", float(c.buildings[f_bid]["prod_timer"]), expected_timer)

	# Demolish & rebuild windmill on same cell
	c._demolish_building(wm_bid)
	var wm_bid2: int = c._spawn_building("windmill", wm_cell, true)
	_assert_true("ARCH17_scene_rebuild_new_bid", wm_bid2 > wm_bid, "b1=%d b2=%d" % [wm_bid, wm_bid2])
	_assert_approx("ARCH17_scene_rebuild_timer_zero", float(c.buildings[wm_bid2]["prod_timer"]), 0.0)

	# Save & reload first-frame check
	c.resources["food"] = 12
	c.resources["flour"] = 4
	var s_17: Dictionary = JSON.parse_string(JSON.stringify(c._build_save_dict())) as Dictionary
	c.queue_free()
	await get_tree().process_frame

	var c_rel: Node = _instantiate_from_save(packed, s_17)
	c_rel.time_scale = 0.0
	var rel_wm: int = c_rel._find_building_by_cell_and_type(wm_cell, "windmill")
	_assert_true("ARCH17_reload_windmill_found", rel_wm != -1, "bid=%d" % rel_wm)
	c_rel._tick_buildings(0.05)
	_assert_eq("ARCH17_reload_first_frame_flour_4", int(c_rel.resources["flour"]), 4)
	_assert_eq("ARCH17_reload_first_frame_food_12", int(c_rel.resources["food"]), 12)
	c_rel.queue_free()
	await get_tree().process_frame


func _run_arch18_population_tests(packed: PackedScene) -> void:
	# 1. Headless pure rule tests: separated domains, atomic carry delivery, dedup, kinship check
	var rec: Dictionary = PopulationApi.make_resident_record(7, "阿风", "industrious", 100, "artisan", {"bakery": 3}, 1, "wood", 4, "HAULING")
	_assert_eq("ARCH18_rule_identity_rid", int((rec["identity"] as Dictionary)["resident_id"]), 7)
	_assert_eq("ARCH18_rule_profession_talent", str((rec["profession"] as Dictionary)["talent_id"]), "artisan")
	_assert_eq("ARCH18_rule_carry_amount_4", int((rec["carry"] as Dictionary)["amount"]), 4)

	var carry_box: Dictionary = (rec["carry"] as Dictionary).duplicate()
	var inv := {"wood": 10}
	var d1: Dictionary = PopulationApi.deliver_carry(carry_box, inv, 100)
	_assert_eq("ARCH18_rule_deliver_once_ok", bool(d1["ok"]), true)
	_assert_eq("ARCH18_rule_deliver_once_qty_4", int(d1["delivered"]), 4)
	_assert_eq("ARCH18_rule_inv_wood_14", int(inv["wood"]), 14)
	var d2: Dictionary = PopulationApi.deliver_carry(carry_box, inv, 100)
	_assert_eq("ARCH18_rule_second_deliver_blocked", bool(d2["ok"]), false)
	_assert_eq("ARCH18_rule_inv_still_14", int(inv["wood"]), 14)

	var raw_assigns: Array = [
		{"cx": 2, "cy": 2, "type": "farm", "resident_id": 1},
		{"cx": 2, "cy": 2, "type": "farm", "resident_id": 2},
		{"cx": 4, "cy": 4, "type": "bakery", "resident_id": 1},
	]
	var clean_assigns: Array = PopulationApi.deduplicate_assignments(raw_assigns)
	_assert_eq("ARCH18_rule_dedup_assigns_1", clean_assigns.size(), 1)

	# 2. Real scene: offscreen carry 4 wood -> save/reload -> delivers once, kinship & single assignment preserved
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c: Node = packed.instantiate()
	add_child(c)
	c.time_scale = 0.0
	var f_bid: int = c._spawn_building("farm", Vector2i(3, -3), true)
	var v1: Node2D = c.get_villager_by_resident_id(1)
	var v2: Node2D = c.get_villager_by_resident_id(2)
	c.assign_villager_to_building(1, f_bid, true)
	c.family_state["partners"]["1"] = 2
	c.family_state["partners"]["2"] = 1

	v1.position = Vector2(360.0, 240.0)
	v1.target_pos = Vector2(360.0, 240.0)
	v1.carry_type = "wood"
	v1.carry_amount = 4
	v1.state = v1.State.HAULING
	c.camera.position = Vector2(-5000.0, -5000.0) # Push villager completely offscreen
	c.resources["wood"] = 20

	var s18: Dictionary = JSON.parse_string(JSON.stringify(c._build_save_dict())) as Dictionary
	c.queue_free()
	await get_tree().process_frame

	var c_rel: Node = _instantiate_from_save(packed, s18)
	c_rel.time_scale = 1.0
	c_rel.camera.position = Vector2(-5000.0, -5000.0)
	var rel_v1: Node2D = c_rel.get_villager_by_resident_id(1)
	_assert_true("ARCH18_offscreen_v1_retained", rel_v1 != null, "rid=1")
	if rel_v1 != null:
		var snap_rec: Dictionary = rel_v1.export_resident_record()
		_assert_eq("ARCH18_reload_carry_4", int((snap_rec["carry"] as Dictionary)["amount"]), 4)
		rel_v1.hunger = 95.0
		rel_v1.thirst = 95.0
		rel_v1.energy = 95.0
		rel_v1._process(0.25)
		rel_v1._process(0.25)
		_assert_eq("ARCH18_offscreen_delivered_once_24", int(c_rel.resources["wood"]), 24)
		_assert_eq("ARCH18_carry_cleared_after_delivery", int(rel_v1.carry_amount), 0)
	_assert_eq("ARCH18_kinship_partner_2_kept", Households.get_partner_rid(c_rel.family_state, 1), 2)
	_assert_eq("ARCH18_assignment_not_duplicated", (c_rel.people_state["assignments"] as Array).size(), 1)

	# Dead partner kinship cleanup + newborn ID must NOT inherit invalidated partner link
	c_rel.time_scale = 0.0
	var v_dead: Node2D = c_rel.get_villager_by_resident_id(2)
	c_rel.on_villager_died(v_dead, "测试故去")
	v_dead.queue_free()
	_assert_eq("ARCH18_dead_partner_cleared", Households.get_partner_rid(c_rel.family_state, 1), 0)
	var v_new: Node2D = c_rel._spawn_villager("新生儿", c_rel.get_town_center_pos())
	_assert_true("ARCH18_new_resident_not_reusing_dead_rid_2", int(v_new.resident_id) > 2, "new_rid=%d" % int(v_new.resident_id))
	_assert_eq("ARCH18_invalidated_kinship_never_points_new_rid", Households.get_partner_rid(c_rel.family_state, int(v_new.resident_id)), 0)
	var kin_chk: Dictionary = PopulationApi.verify_kinship_integrity(c_rel.family_state, [1, int(v_new.resident_id)])
	_assert_eq("ARCH18_kinship_integrity_clean", bool(kin_chk["ok"]), true)

	c_rel.queue_free()
	await get_tree().process_frame


func _run_arch25_lod_tests(packed: PackedScene) -> void:
	# 1. Tier classification & handoff structure (L0..L4)
	_assert_eq("ARCH25_lod_L0", PopulationApi.classify_lod_tier(true, false, true, false), PopulationApi.LOD_L0_FOCUSED)
	_assert_eq("ARCH25_lod_L1", PopulationApi.classify_lod_tier(false, true, true, false), PopulationApi.LOD_L1_VISIBLE)
	_assert_eq("ARCH25_lod_L2", PopulationApi.classify_lod_tier(false, false, true, false), PopulationApi.LOD_L2_OFFSCREEN_TOWN)
	_assert_eq("ARCH25_lod_L3", PopulationApi.classify_lod_tier(false, false, false, true), PopulationApi.LOD_L3_OUTPOST)
	_assert_eq("ARCH25_lod_L4", PopulationApi.classify_lod_tier(false, false, false, false), PopulationApi.LOD_L4_DISTANT)

	# 2. Same save across 4 camera scenarios: onscreen, pan away & back, zoom ping-pong, offscreen save/reload
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c_base: Node = packed.instantiate()
	add_child(c_base)
	c_base.time_scale = 0.0
	var f_bid: int = c_base._spawn_building("farm", Vector2i(3, -2), true)
	c_base.assign_villager_to_building(1, f_bid, true)
	c_base.family_state["partners"]["1"] = 2
	c_base.family_state["partners"]["2"] = 1
	var v1: Node2D = c_base.get_villager_by_resident_id(1)
	v1.position = Vector2(200.0, 200.0)
	v1.target_pos = Vector2(200.0, 200.0)
	v1.carry_type = "wood"
	v1.carry_amount = 4
	v1.state = v1.State.HAULING
	v1.hunger = 90.0
	v1.thirst = 90.0
	v1.energy = 90.0
	c_base.noble_rank_index = 2
	Diplomacy.mark_met(c_base.diplomacy_state, "ridge", 1, false)
	c_base.resources["wood"] = 45
	c_base.resources["stone"] = 100
	c_base.resources["food"] = 100
	c_base.resources["water"] = 100
	var r3_id: int = int(c_base.get_villager_by_resident_id(3).resident_id)
	var r4_id: int = int(c_base.get_villager_by_resident_id(4).resident_id)
	c_base._spawn_villager("镇守戊", c_base.get_town_center_pos())
	c_base._spawn_villager("镇守己", c_base.get_town_center_pos())
	c_base.found_outpost("南境分镇", "farm_outpost", [r3_id, r4_id])
	c_base.resources["wood"] = 15
	var l3_recs: Array[Dictionary] = OutpostOps.get_outpost_handoff_records(c_base)
	_assert_eq("ARCH25_L3_outpost_handoffs_2", l3_recs.size(), 2)
	if not l3_recs.is_empty():
		_assert_eq("ARCH25_L3_tier", str(l3_recs[0]["lod_tier"]), PopulationApi.LOD_L3_OUTPOST)

	var snap25: Dictionary = JSON.parse_string(JSON.stringify(c_base._build_save_dict())) as Dictionary
	c_base.queue_free()
	await get_tree().process_frame

	# Case A: Stay onscreen -> delivers 4 wood once
	var c_a: Node = _instantiate_from_save(packed, snap25)
	c_a.time_scale = 1.0
	var va: Node2D = c_a.get_villager_by_resident_id(1)
	va.hunger = 90.0
	va.thirst = 90.0
	c_a.camera.position = va.position
	va._process(0.1)
	va._process(0.1)
	_assert_eq("ARCH25_A_onscreen_wood_19", int(c_a.resources["wood"]), 19)
	c_a.queue_free()
	await get_tree().process_frame

	# Case B: Pan away (L2 buffers small dt < 0.4s) -> zoom ping-pong -> pan back (L1 flushes once, delivers once!)
	var c_b: Node = _instantiate_from_save(packed, snap25)
	c_b.time_scale = 1.0
	var vb: Node2D = c_b.get_villager_by_resident_id(1)
	vb.hunger = 90.0
	vb.thirst = 90.0
	c_b.camera.position = Vector2(9000.0, 9000.0)
	vb._process(0.1) # L2 buffers 0.1s (< 0.40s threshold)
	var ho_b: Dictionary = vb.export_lod_handoff()
	_assert_eq("ARCH25_B_handoff_L2", str(ho_b["lod_tier"]), PopulationApi.LOD_L2_OFFSCREEN_TOWN)
	_assert_approx("ARCH25_B_unsettled_01", float(ho_b["unsettled_dt"]), 0.1)
	# Zoom ping-pong offscreen then return onscreen
	c_b.camera.zoom = Vector2(0.5, 0.5)
	c_b.camera.zoom = Vector2(1.6, 1.6)
	c_b.camera.position = vb.position
	vb._process(0.1) # transitions L2 -> L1, delivers once
	vb._process(0.1)
	_assert_eq("ARCH25_B_return_wood_19", int(c_b.resources["wood"]), 19)
	_assert_eq("ARCH25_B_kinship_intact", Households.get_partner_rid(c_b.family_state, 1), 2)
	_assert_eq("ARCH25_B_assigns_1", (c_b.people_state["assignments"] as Array).size(), 1)
	c_b.queue_free()
	await get_tree().process_frame

	# Case C: L2 emergency interrupt (hunger < 42) is NOT throttled by low-frequency accumulator
	var c_c: Node = _instantiate_from_save(packed, snap25)
	c_c.time_scale = 1.0
	var vc: Node2D = c_c.get_villager_by_resident_id(1)
	c_c.camera.position = Vector2(9000.0, 9000.0)
	vc.hunger = 25.0
	c_c.resources["ration"] = 2
	vc._process(0.05) # even 0.05s < 0.4s must run immediately when urgent!
	_assert_eq("ARCH25_C_L2_urgent_ate_ration", int(c_c.resources["ration"]), 1)
	_assert_true("ARCH25_C_L2_urgent_hunger_restored", vc.hunger > 70.0, "h=%.1f" % vc.hunger)
	c_c.queue_free()
	await get_tree().process_frame

	# Case D: Offscreen save/reload -> delivers 4 wood once & settles exact 1 day across 28s
	var c_d0: Node = _instantiate_from_save(packed, snap25)
	c_d0.time_scale = 0.0
	c_d0.camera.position = Vector2(9000.0, 9000.0)
	var save_off: Dictionary = JSON.parse_string(JSON.stringify(c_d0._build_save_dict())) as Dictionary
	c_d0.queue_free()
	await get_tree().process_frame

	var c_d: Node = _instantiate_from_save(packed, save_off)
	c_d.time_scale = 1.0
	c_d.camera.position = Vector2(9000.0, 9000.0)
	var vd: Node2D = c_d.get_villager_by_resident_id(1)
	vd.hunger = 90.0
	vd.thirst = 90.0
	vd._process(0.5) # triggers L2 flush >= 0.4s -> delivers 4 wood once offscreen
	vd._process(0.5)
	_assert_eq("ARCH25_D_offscreen_reload_wood_19", int(c_d.resources["wood"]), 19)
	c_d._tick_time_and_seasons(c_d.SECONDS_PER_DAY)
	_assert_eq("ARCH25_D_settled_day_2", int(c_d.total_days_survived), 2)
	c_d.queue_free()
	await get_tree().process_frame


func _run_arch27_agent_ai_tests(packed: PackedScene) -> void:
	# 1. Exact Amu baseline arithmetic: 55, 40, 30 -> flood news 65 -> +3 hysteresis hold
	var cands: Array[Dictionary] = [
		{"id": "continue_build", "label": "继续盖房", "need_gain": 25.0, "preference": 10.0, "commitment": 20.0, "travel_cost": 0.0, "feasible": true},
		{"id": "check_river", "label": "去看河", "need_gain": 35.0, "preference": 15.0, "commitment": 0.0, "travel_cost": 10.0, "feasible": true, "message_topic": "flood_upstream"},
		{"id": "eat_food", "label": "去吃饭", "need_gain": 30.0, "preference": 5.0, "commitment": 0.0, "travel_cost": 5.0, "feasible": true},
	]
	var dec_base: Dictionary = AgentAiApi.decide_normal_work({"current_task_id": "", "known_messages": [], "commitments": {}}, cands, 10.0)
	var by_id: Dictionary = {}
	for row in dec_base["candidates"]:
		by_id[str(row["id"])] = float(row["score"])
	_assert_approx("ARCH27_amu_build_55", float(by_id.get("continue_build", -1.0)), 55.0)
	_assert_approx("ARCH27_amu_river_40", float(by_id.get("check_river", -1.0)), 40.0)
	_assert_approx("ARCH27_amu_eat_30", float(by_id.get("eat_food", -1.0)), 30.0)
	_assert_eq("ARCH27_amu_initial_pick", str(dec_base["chosen_id"]), "continue_build")
	_assert_approx("ARCH27_next_reeval_after_now", float(dec_base["next_reeval_time"]), 10.0 + AgentAiApi.NORMAL_REEVAL_SEC)

	# Upstream flood news (+25, relayed twice with same event_id -> counted once -> 65 >= 55 + 8 -> switches)
	var flood_msgs: Array[Dictionary] = [
		{"event_id": "evt_flood_01", "topic": "flood_upstream", "boost": 25.0, "source": "watchtower"},
		{"event_id": "evt_flood_01", "topic": "flood_upstream", "boost": 25.0, "source": "neighbor_relay"},
	]
	var dec_flood: Dictionary = AgentAiApi.decide_normal_work({"current_task_id": "continue_build", "known_messages": flood_msgs, "commitments": {}}, cands, 12.0)
	var by_id_f: Dictionary = {}
	for row in dec_flood["candidates"]:
		by_id_f[str(row["id"])] = float(row["score"])
	_assert_approx("ARCH27_amu_river_flood_65", float(by_id_f.get("check_river", -1.0)), 65.0)
	_assert_eq("ARCH27_amu_switches_on_10pt_gain", str(dec_flood["chosen_id"]), "check_river")
	_assert_eq("ARCH27_amu_switched_true", bool(dec_flood["switched"]), true)
	_assert_true("ARCH27_reason_cites_inputs", str(dec_flood["reason"]).contains("65.0") and str(dec_flood["reason"]).contains("evt_flood_01"), str(dec_flood["reason"]))

	# Hysteresis guard: +3 pts (58 vs 55) must NOT switch
	var cands_small: Array[Dictionary] = [
		{"id": "continue_build", "label": "继续盖房", "need_gain": 25.0, "preference": 10.0, "commitment": 20.0, "travel_cost": 0.0, "feasible": true},
		{"id": "minor_chore", "label": "顺手杂活", "need_gain": 38.0, "preference": 10.0, "commitment": 10.0, "travel_cost": 0.0, "feasible": true},
	]
	var dec_hold: Dictionary = AgentAiApi.decide_normal_work({"current_task_id": "continue_build", "known_messages": [], "commitments": {}}, cands_small, 14.0)
	_assert_eq("ARCH27_hysteresis_hold_plus3", str(dec_hold["chosen_id"]), "continue_build")
	_assert_eq("ARCH27_hysteresis_switched_false", bool(dec_hold["switched"]), false)

	# 2. Contention reservation & release
	var resv: Dictionary = {}
	var c1: Dictionary = AgentAiApi.claim_slot(resv, "warehouse:wood_last4", 1, 4, 4)
	var c2: Dictionary = AgentAiApi.claim_slot(resv, "warehouse:wood_last4", 2, 4, 4)
	_assert_eq("ARCH27_contention_first_ok", bool(c1["ok"]), true)
	_assert_eq("ARCH27_contention_second_blocked", bool(c2["ok"]), false)
	var freed: int = AgentAiApi.release_slot(resv, "warehouse:wood_last4", 1)
	_assert_eq("ARCH27_contention_release_4", freed, 4)
	var c2_after: Dictionary = AgentAiApi.claim_slot(resv, "warehouse:wood_last4", 2, 4, 4)
	_assert_eq("ARCH27_contention_second_after_release_ok", bool(c2_after["ok"]), true)

	# 3. Path failure wait condition + real scene offline & reload + rate telemetry
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 1.0
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	v1.ai_known_messages.append({"event_id": "evt_bridge", "topic": "flood_upstream", "boost": 15.0})
	v1.ai_commitments["gather_res"] = 10.0
	AgentAiApi.mark_waiting_condition(v1.ai_wait_state, "node_999", int(ctrl.surface_version), 2.0)
	_assert_eq("ARCH27_wait_blocked_same_ver", AgentAiApi.can_retry_wait(v1.ai_wait_state, "node_999", int(ctrl.surface_version)), false)
	_assert_eq("ARCH27_wait_unblocked_new_ver", AgentAiApi.can_retry_wait(v1.ai_wait_state, "node_999", int(ctrl.surface_version) + 1), true)
	AgentAiApi.claim_slot(ctrl.people_state.get("reservations", {}), "bridge_repair", 1, 1, 1)
	if not ctrl.people_state.has("reservations"):
		ctrl.people_state["reservations"] = {"bridge_repair": {"1": 1}}

	# Simulate 10.0s across town villagers and measure decisions/s and pathfinds/s
	for _tick in range(20):
		for v in ctrl.villagers:
			if is_instance_valid(v):
				v._process(0.5)
	var total_dec: int = 0
	var total_path: int = 0
	for v in ctrl.villagers:
		if is_instance_valid(v):
			total_dec += int(v.decision_count)
			total_path += int(v.route_search_count)
	print("ARCH27_PERF_RATE | sim_sec=10.0 | decisions=%d | pathfinds=%d | decisions_per_sec=%.2f | pathfinds_per_sec=%.2f" % [
		total_dec, total_path, float(total_dec) / 10.0, float(total_path) / 10.0
	])
	_assert_true("ARCH27_decisions_recorded", total_dec >= 1, "dec=%d" % total_dec)
	_assert_true("ARCH27_last_decision_has_reason", not str(v1.last_ai_decision.get("reason", "")).is_empty(), str(v1.last_ai_decision))

	# Emergency interrupt keeps priority over normal AI work
	var camp_bid: int = ctrl.get_buildings_of_type("campfire")[0]
	ctrl.buildings[camp_bid]["on_fire"] = true
	ctrl.resources["water"] = 10
	v1._pick_next_task()
	_assert_eq("ARCH27_emergency_fire_interrupts_normal", int(v1.state), int(v1.State.EXTINGUISHING))
	ctrl.buildings[camp_bid]["on_fire"] = false

	# Save & reload preserves AI state, long-wait marker, known messages, and reservations
	v1.ai_long_wait_sec = 7.5
	var snap27: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	ctrl.queue_free()
	await get_tree().process_frame

	var c_rel27: Node = _instantiate_from_save(packed, snap27)
	var v1_rel: Node2D = c_rel27.get_villager_by_resident_id(1)
	_assert_approx("ARCH27_reload_long_wait", float(v1_rel.ai_long_wait_sec), 7.5)
	_assert_eq("ARCH27_reload_known_msgs", int(v1_rel.ai_known_messages.size()), 1)
	_assert_approx("ARCH27_reload_commitment", float(v1_rel.ai_commitments.get("gather_res", 0.0)), 10.0)
	var rel_resv: Dictionary = c_rel27.people_state.get("reservations", {})
	var rel_c2: Dictionary = AgentAiApi.claim_slot(rel_resv, "bridge_repair", 2, 1, 1)
	_assert_eq("ARCH27_reload_reservation_still_blocks_other", bool(rel_c2["ok"]), false)
	c_rel27.queue_free()
	await get_tree().process_frame
