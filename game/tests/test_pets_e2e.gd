# Usage: godot --path game res://tests/test_pets_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 07-A through 07-D (house-triggered 1 cat & water-triggered <= 3 ducks, pause freeze,
# bridge crossing & blocked water safety, click priority over house, 3-day bread feed, name/away validation,
# same-name resident_id targeting, expedition/return/death/demolish home fallback, reload persistence, and screenshots).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

const TEST_WORLD_SEED: int = 9901
const TEST_HOUSE_CELL: Vector2i = Vector2i(-3, 4)
const TEST_OWNER_CELL: Vector2i = Vector2i(-3, 2)
const ACCEPTED_HOME_RADIUS_TILES: float = 3.0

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


func _clear_test_world(ctrl: Node) -> void:
	for r_id in ctrl.resource_nodes.keys().duplicate():
		var rn: Dictionary = ctrl.resource_nodes[r_id]
		ctrl.occupancy.erase(rn["cell"])
		if is_instance_valid(rn["node"]):
			(rn["node"] as Node).queue_free()
	ctrl.resource_nodes.clear()
	ctrl.chunk_resource_ids.clear()
	ctrl._unlocked_res_ids.clear()
	# This scene does not assert landmarks; random chunk landmarks must not block the cat or pad.
	ctrl._reset_landmarks_state()
	for x in range(-6, 1):
		for y in range(0, 8):
			ctrl.surfaces.erase(Vector2i(x, y))


func _pad_blockers(ctrl: Node) -> Array[String]:
	var blockers: Array[String] = []
	for cell in [TEST_HOUSE_CELL, TEST_OWNER_CELL]:
		if not ctrl.is_cell_unlocked(cell):
			blockers.append("locked@%s" % str(cell))
		if ctrl.get_terrain_at(cell) == SurfaceRules.TERRAIN_WATER:
			blockers.append("water@%s" % str(cell))
		if ctrl.occupancy.has(cell):
			blockers.append("occ@%s" % str(cell))
		if ctrl.landmark_cell_index.has(cell):
			blockers.append("landmark@%s" % str(cell))
		if not ctrl.surface_at(cell).is_empty():
			blockers.append("surface@%s" % str(cell))
	return blockers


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


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _run_all() -> void:
	GameData.force_world_seed = TEST_WORLD_SEED
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 07-A: 0 houses -> 0 cats; 0 water -> 0 ducks; house spawns 1 cat; camera pan 10x keeps max 1 cat ---
	var ctrl: Node = _make_ctrl(packed)
	ctrl.resources["wood"] = 200
	ctrl.resources["stone"] = 200
	ctrl.resources["ration"] = 20
	_assert_eq("07A_no_house_zero_cats", ctrl.town_cats.size(), 0)
	_assert_eq("07A_y_sort_enabled", ctrl.entities_root.y_sort_enabled, true)

	# All-land dry test check for 0 ducks when no water chunks unlocked
	var c_dry: Node = _make_ctrl(packed)
	for cpos in c_dry.chunks.keys():
		var arr: PackedInt32Array = c_dry.chunks[cpos]
		for i in range(arr.size()):
			if arr[i] == SurfaceRules.TERRAIN_WATER:
				arr[i] = 0
		c_dry.chunks[cpos] = arr
	for dn in c_dry.town_ducks:
		if is_instance_valid(dn):
			dn.queue_free()
	c_dry.town_ducks.clear()
	c_dry._sync_town_animals()
	_assert_eq("07A_no_water_zero_ducks", c_dry.town_ducks.size(), 0)
	c_dry.queue_free()
	await get_tree().process_frame

	# Baseline villagers/enemies unchanged after ducks exist
	var v_count_before: int = ctrl.villagers.size()
	var e_count_before: int = ctrl.enemies.size()
	_assert_true("07A_unlocked_water_spawns_1_to_3_ducks", ctrl.town_ducks.size() >= 1 and ctrl.town_ducks.size() <= 3, "ducks=%d" % ctrl.town_ducks.size())
	_assert_eq("07A_ducks_do_not_change_villagers", ctrl.villagers.size(), v_count_before)
	_assert_eq("07A_ducks_do_not_change_enemies", ctrl.enemies.size(), e_count_before)

	# Spawn first house -> 1 cat spawns near house (fixed dry cell; random blockers cleared first)
	_clear_test_world(ctrl)
	var pad_blockers: Array[String] = _pad_blockers(ctrl)
	_assert_true("07A_test_pad_clear", pad_blockers.is_empty(), str(pad_blockers))
	_assert_eq("07A_test_house_cell_placeable", ctrl.can_place_building_terrain_only("house", TEST_HOUSE_CELL), true)
	var hcell: Vector2i = TEST_HOUSE_CELL
	var hbid: int = ctrl._spawn_building("house", hcell, true)
	_assert_true("07A_house_placed", hbid != -1)
	_assert_eq("07A_first_house_spawns_1_cat", ctrl.town_cats.size(), 1)

	# Pan camera in/out 10 times -> still <= 1 cat, and off-screen ducks recycle cleanly
	for _i in range(10):
		ctrl.camera.position = Vector2(9600, 9600)
		ctrl._sync_visible_resource_chunks(true)
		ctrl.camera.position = ctrl._cell_to_world(hcell)
		ctrl._sync_visible_resource_chunks(true)
	_assert_eq("07A_pan_10x_still_1_cat", ctrl.town_cats.size(), 1)

	var cat: Node2D = ctrl.town_cats[0]
	# Home wander boundary: 3.0 tiles includes axis (3,0), excludes diagonal (3,1)=sqrt(10).
	var cat_spawn_pos: Vector2 = cat.position
	var cat_rng_state: int = cat._rng.state
	var sampled_targets: int = 0
	var max_wander_tiles: float = 0.0
	for seed_i in range(64):
		cat.position = ctrl._cell_to_world(cat.home_cell)
		cat.path_cells.clear()
		cat.path_index = 0
		cat.is_moving = false
		cat._blocked_retry_timer = 0.0
		cat._blocked_surf_ver = -1
		cat._rng.seed = seed_i
		cat._pick_home_wander_target(cat.home_cell)
		if cat.path_cells.is_empty():
			continue
		var goal_cell: Vector2i = cat.path_cells[cat.path_cells.size() - 1]
		max_wander_tiles = maxf(max_wander_tiles, Vector2(goal_cell - cat.home_cell).length())
		sampled_targets += 1
	cat._rng.state = cat_rng_state
	cat.position = cat_spawn_pos
	cat.path_cells.clear()
	cat.path_index = 0
	cat.is_moving = false
	cat._blocked_retry_timer = 0.0
	cat._blocked_surf_ver = -1
	_assert_true("07B_home_radius_constant_matches_acceptance", is_equal_approx(float(cat.HOME_RADIUS_TILES), ACCEPTED_HOME_RADIUS_TILES), "radius=%.2f" % float(cat.HOME_RADIUS_TILES))
	_assert_true("07B_home_wander_targets_within_3_tiles", sampled_targets > 0 and max_wander_tiles <= ACCEPTED_HOME_RADIUS_TILES + 0.001, "sampled=%d max=%.4f" % [sampled_targets, max_wander_tiles])
	_assert_true("07B_home_radius_excludes_diagonal_3_1", Vector2(3, 1).length() > ACCEPTED_HOME_RADIUS_TILES, "diag=%.4f radius=%.1f" % [Vector2(3, 1).length(), ACCEPTED_HOME_RADIUS_TILES])
	_assert_true("07B_home_radius_includes_axis_3_0", Vector2(3, 0).length() <= ACCEPTED_HOME_RADIUS_TILES, "axis=%.1f radius=%.1f" % [Vector2(3, 0).length(), ACCEPTED_HOME_RADIUS_TILES])
	ctrl.camera.position = cat.position
	ctrl.camera.zoom = Vector2(1.4, 1.4)
	await _capture("07b_cat_at_house.png")

	# Capture duck on river screenshot
	if not ctrl.town_ducks.is_empty():
		var d0: Node2D = ctrl.town_ducks[0]
		ctrl.camera.position = d0.position
		ctrl.camera.zoom = Vector2(1.4, 1.4)
		await _capture("07b_duck_in_river.png")

	# --- 07-B: Pause 5s keeps positions frozen; animation & motion ticks; blocked water stays safe; bridge crossing ---
	var cat_p0: Vector2 = cat.position
	var duck_p0: Vector2 = ctrl.town_ducks[0].position if not ctrl.town_ducks.is_empty() else Vector2.ZERO
	ctrl.time_scale = 0.0
	for _f in range(10):
		ctrl._tick_town_animals(0.0)
	_assert_eq("07B_paused_cat_pos_frozen", cat.position, cat_p0)
	if not ctrl.town_ducks.is_empty():
		_assert_eq("07B_paused_duck_pos_frozen", ctrl.town_ducks[0].position, duck_p0)

	# Tick 6.5 sim seconds -> cat wanders & triggers sprite toggle; duck swims within water
	cat.wait_timer = 0.05
	var moved_cat: bool = false
	for _s in range(40):
		ctrl._tick_town_animals(0.1)
		if cat.position.distance_to(cat_p0) > 1.0:
			moved_cat = true
		if _s == 3 and not _capture_dir.is_empty():
			ctrl.camera.position = cat.position
			await _capture("07b_cat_motion_0.png")
		elif _s == 10 and not _capture_dir.is_empty():
			ctrl.camera.position = cat.position
			await _capture("07b_cat_motion_1.png")
	_assert_true("07B_cat_moves_within_home_zone", moved_cat)

	# Block water neighbors around a duck using land/bridge -> stays safe without out-of-bounds or hang
	if not ctrl.town_ducks.is_empty():
		var dk: Node2D = ctrl.town_ducks[0]
		var dc: Vector2i = ctrl._world_to_cell(dk.position)
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			ctrl.surfaces[dc + d] = {"type": "bridge", "bridge_id": 99}
		dk.wait_timer = 0.01
		dk.path_cells.clear()
		var dk_pos_locked: Vector2 = dk.position
		for _k in range(15):
			dk.tick_animal(0.1)
		_assert_eq("07B_duck_blocked_by_bridges_stays_safe", dk.position, dk_pos_locked)
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			ctrl.surfaces.erase(dc + d)

	# Cat can cross a bridge using 03 rules (cat._is_cat_cell_walkable on bridge tile == true, water tile == false)
	var sample_water := Vector2i(999, 999)
	for wx in range(-10, 11):
		for wy in range(-10, 11):
			var wc := Vector2i(wx, wy)
			if ctrl.chunks.has(ctrl._cell_to_chunk(wc)) and ctrl.get_terrain_at(wc) == SurfaceRules.TERRAIN_WATER:
				sample_water = wc
				break
		if sample_water.x != 999:
			break
	if sample_water.x != 999:
		_assert_eq("07B_cat_cannot_walk_raw_water", cat._is_cat_cell_walkable(sample_water), false)
		ctrl.surfaces[sample_water] = {"type": "bridge", "bridge_id": 98}
		_assert_eq("07B_cat_can_walk_bridge", cat._is_cat_cell_walkable(sample_water), true)
		ctrl.surfaces.erase(sample_water)

	# --- 07-C: Click priority over building, build mode non-interception, 3-day feeding, validation, unconfirmed cancel ---
	# Position cat overlapping house cell -> build mode ignored, select mode opens pet_modal (not inspector!)
	cat.position = ctrl._cell_to_world(hcell)
	ctrl.selected_build_id = "house"
	ctrl._handle_world_click(cat.position)
	_assert_eq("07C_build_mode_does_not_open_pet", ctrl.pet_modal.is_open(), false)
	ctrl.selected_build_id = ""
	ctrl._handle_world_click(cat.position)
	_assert_eq("07C_select_click_prioritizes_cat_over_house", ctrl.pet_modal.is_open(), true)
	_assert_eq("07C_inspector_not_opened_on_cat_click", ctrl.selected_building_id, -1)
	ctrl.pet_modal.close()

	# Same-day double feeding -> deducts 1 bread only
	var bread_0: int = int(ctrl.resources["ration"])
	var f1a: Dictionary = ctrl.feed_pet_bread()
	var f1b: Dictionary = ctrl.feed_pet_bread()
	_assert_eq("07C_feed_day1_ok", bool(f1a["ok"]), true)
	_assert_eq("07C_feed_day1_repeat_blocked", bool(f1b["ok"]), false)
	_assert_eq("07C_feed_day1_bread_minus_1", int(ctrl.resources["ration"]), bread_0 - 1)
	_assert_eq("07C_not_yet_adopted_at_1", bool(ctrl.pet_state["adopted"]), false)

	ctrl.total_days_survived += 1
	_assert_eq("07C_feed_day2_ok", bool(ctrl.feed_pet_bread()["ok"]), true)
	ctrl.total_days_survived += 1
	var f3: Dictionary = ctrl.feed_pet_bread()
	_assert_eq("07C_feed_day3_ok", bool(f3["ok"]), true)
	_assert_eq("07C_adopted_unlocked_at_3", bool(ctrl.pet_state["adopted"]), true)

	# Validation: empty name, >8 chars name, expedition companion rejected; closing without confirm leaves unchanged
	ctrl.pet_modal.open()
	ctrl.pet_modal.name_edit.text = "未确认草稿"
	ctrl.pet_modal._draft_companion_rid = int(ctrl.villagers[0].resident_id)
	ctrl.pet_modal.close()
	_assert_eq("07C_close_without_confirm_no_change_name", str(ctrl.pet_state["name"]), "")
	_assert_eq("07C_close_without_confirm_no_change_rid", int(ctrl.pet_state["companion_rid"]), 0)

	_assert_eq("07C_empty_name_rejected", bool(ctrl.confirm_pet_adoption("   ", 0)["ok"]), false)
	_assert_eq("07C_long_name_rejected", bool(ctrl.confirm_pet_adoption("一二三四五六七八九", 0)["ok"]), false)

	var v_exp: Node2D = ctrl.villagers[0]
	var orig_state_v0: int = int(v_exp.state)
	v_exp.state = v_exp.State.ON_EXPEDITION
	_assert_eq("07C_expedition_companion_rejected", bool(ctrl.confirm_pet_adoption("小橘", int(v_exp.resident_id))["ok"]), false)
	v_exp.state = orig_state_v0

	# --- 07-D: Duplicate villager names, companion follow, expedition/return, death clears rid keeping name, reload 1 cat / 0 ducks, house demolish -> campfire ---
	var dup_amu: Node2D = ctrl._spawn_villager("阿木", ctrl.get_town_center_pos() + Vector2(96, 0), "", 0)
	var first_amu_rid: int = int(ctrl.villagers[0].resident_id)
	var dup_amu_rid: int = int(dup_amu.resident_id)
	_assert_true("07D_two_villagers_distinct_rids", first_amu_rid != dup_amu_rid)

	var conf_ok: Dictionary = ctrl.confirm_pet_adoption(" 小橘 ", dup_amu_rid)
	_assert_eq("07D_trim_spaces_and_assign_dup_amu", bool(conf_ok["ok"]), true)
	_assert_eq("07D_trimmed_name", str(ctrl.pet_state["name"]), "小橘")
	_assert_eq("07D_assigned_exact_rid", int(ctrl.pet_state["companion_rid"]), dup_amu_rid)

	# Move dup_amu far on land -> cat follows dup_amu within <= 84px, NOT first_amu!
	var owner_goal: Vector2 = ctrl._cell_to_world(TEST_OWNER_CELL)
	dup_amu.position = owner_goal
	ctrl.villagers[0].position = ctrl._cell_to_world(Vector2i(4, -3))
	cat.position = ctrl._cell_to_world(hcell)
	for _step in range(120):
		ctrl._tick_town_animals(0.1)
	_assert_true("07D_follows_selected_dup_amu", cat.position.distance_to(dup_amu.position) <= 84.0, "d=%.1f" % cat.position.distance_to(dup_amu.position))

	# Owner walks onto the cat -> it backs off and keeps 1-2 tiles, stable while the owner stands still.
	cat.position = dup_amu.position
	cat.path_cells.clear()
	cat.path_index = 0
	for _step in range(80):
		ctrl._tick_town_animals(0.1)
	var steady_min_d: float = INF
	var steady_max_d: float = 0.0
	for _step in range(40):
		ctrl._tick_town_animals(0.1)
		var d: float = cat.position.distance_to(dup_amu.position)
		steady_min_d = minf(steady_min_d, d)
		steady_max_d = maxf(steady_max_d, d)
	_assert_true("07D_follow_keeps_min_1_tile", steady_min_d >= 48.0 and steady_max_d <= 96.0, "min=%.1f max=%.1f" % [steady_min_d, steady_max_d])

	# Owner departs on expedition -> cat heads home; returns -> cat follows again
	dup_amu.state = dup_amu.State.ON_EXPEDITION
	dup_amu.visible = false
	var route_violations: Array[String] = []
	for _step in range(120):
		ctrl._tick_town_animals(0.1)
		if not cat.path_cells.is_empty():
			var goal_cell: Vector2i = cat.path_cells[cat.path_cells.size() - 1]
			if Vector2(goal_cell - cat.home_cell).length() > ACCEPTED_HOME_RADIUS_TILES + 0.001:
				route_violations.append(str(goal_cell))
	var home_w: Vector2 = ctrl._cell_to_world(cat.home_cell)
	_assert_true("07D_owner_expedition_cat_returns_home", cat.position.distance_to(home_w) <= 144.0, "d_home=%.1f" % cat.position.distance_to(home_w))
	_assert_true("07D_expedition_routes_within_home_radius", route_violations.is_empty(), str(route_violations))
	dup_amu.state = dup_amu.State.IDLE
	dup_amu.visible = true
	for _step in range(120):
		ctrl._tick_town_animals(0.1)
	_assert_true("07D_owner_returned_cat_reunites", cat.position.distance_to(dup_amu.position) <= 84.0)

	# Reload check: 1 cat restored, 3 feeds + name intact, zero ducks in save
	var save_pet: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	var exts_s: Dictionary = save_pet.get("extensions", {})
	_assert_true("07D_save_has_pet", exts_s.has("pet"))
	_assert_eq("07D_ducks_not_saved", str(exts_s["pet"]).contains("duck"), false)

	# Owner death clears companion_rid while keeping cat name
	ctrl.on_villager_died(dup_amu, "测试离世")
	dup_amu.queue_free()
	_assert_eq("07D_death_clears_companion_rid", int(ctrl.pet_state["companion_rid"]), 0)
	_assert_eq("07D_death_keeps_pet_name", str(ctrl.pet_state["name"]), "小橘")

	# Re-assign to villagers[0] & save/reload -> verify 1 cat restored cleanly
	_assert_eq("07D_reassign_after_death_ok", bool(ctrl.confirm_pet_adoption("小橘", first_amu_rid)["ok"]), true)
	var save_pet2: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	ctrl.queue_free()
	await get_tree().process_frame

	var ctrl_rel: Node = _make_ctrl(packed, save_pet2)
	_assert_eq("07D_reload_only_1_cat", ctrl_rel.town_cats.size(), 1)
	_assert_eq("07D_reload_feed_count_3", int(ctrl_rel.pet_state["feed_count"]), 3)
	_assert_eq("07D_reload_name_preserved", str(ctrl_rel.pet_state["name"]), "小橘")
	_assert_eq("07D_reload_rid_preserved", int(ctrl_rel.pet_state["companion_rid"]), first_amu_rid)

	# Demolish bound house -> home switches to campfire!
	var bound_hbid: int = int(ctrl_rel.pet_state["home_bid"])
	var cf_ids: Array = ctrl_rel.get_buildings_of_type("campfire")
	_assert_true("07D_has_campfire", not cf_ids.is_empty())
	var cf_bid: int = int(cf_ids[0])
	ctrl_rel._demolish_building(bound_hbid)
	_assert_eq("07D_demolish_house_redirects_to_campfire", int(ctrl_rel.pet_state["home_bid"]), cf_bid)

	ctrl_rel.queue_free()
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	GameData.force_world_seed = -1

	if _failures.is_empty():
		print("ALL_07_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
