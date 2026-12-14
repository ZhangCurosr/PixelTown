# Usage: godot --path game res://tests/test_ai_plan_e2e.tscn [-- --capture-dir=PATH]
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies natural-language build planning (LLM-16): constraint-only model extraction,
# north riverside + preserve-forest 30-pop preview, missing-metric unknown duration, cancel no-op,
# pre-commit invalidation (occupied cell, lowered wood, session/save switch, repeat confirm),
# real confirm execution, unsolvable never-chop-forest explanation, road planning, and optional screenshots.
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

const PlacementOps = preload("res://scripts/controller/placement.gd")
const PersistenceOps = preload("res://scripts/controller/persistence.gd")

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
	_stop_audio()
	call_deferred("_run_all")


## Mutes and releases the shared BGM/SFX streams so the headless test exits without audio leaks.
func _stop_audio() -> void:
	if SfxManager == null:
		return
	SfxManager.set_muted(true)
	SfxManager.stop_all()


func _count_wood_nodes(scene: Node) -> int:
	var n: int = 0
	for rn in scene.resource_nodes.values():
		if str(rn.get("type", "")) == "wood":
			n += 1
	return n


func _ensure_north_riverbank_test_field(scene: Node) -> int:
	# Expand north territory radius enough to cover north riverside bands cleanly across seeds,
	# flush pending chunks so occupancy/trees stabilize, and plant oak trees for forest-avoidance.
	scene.territory_zones.clear()
	scene.territory_zones.append({"pos": scene.get_town_center_pos(), "radius": 1150.0, "bid": -1})
	scene._mark_territory_dirty()
	scene._ensure_chunks_around(scene.get_town_center_pos(), 4, 200)
	for _i in range(40):
		if scene._pending_chunks.is_empty():
			break
		await get_tree().process_frame

	var north_river_adj: int = 0
	var planted_oaks: int = 0
	for y in range(-22, 0):
		for x in range(-22, 23):
			var c := Vector2i(x, y)
			if not scene.is_cell_unlocked(c):
				continue
			if scene.get_terrain_at(c) == 1:
				continue
			if PlacementOps._cell_adjacent_to_water(scene, c):
				north_river_adj += 1
				if planted_oaks < 3 and not scene.occupancy.has(c) and scene.surface_at(c).is_empty() and not scene.landmark_cell_index.has(c):
					var rid: int = scene._spawn_resource_node("wood", c, 30)
					if rid != -1:
						planted_oaks += 1
	return north_river_adj


func _save_shot(filename: String) -> void:
	if _capture_dir.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(_capture_dir)
	var vp := get_viewport()
	if vp == null:
		return
	var img: Image = vp.get_texture().get_image()
	if img != null:
		var out_path := _capture_dir.path_join(filename)
		var err := img.save_png(out_path)
		_assert_eq("screenshot_saved:%s" % filename, err, OK)


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	GameData.force_world_seed = 202612
	var scene: Node = packed.instantiate()
	add_child(scene)
	await get_tree().process_frame
	GameData.force_world_seed = -1

	scene.time_scale = 0.0
	if scene.camera != null:
		scene.camera.position = scene.get_town_center_pos() + Vector2(0.0, -280.0)
		scene.camera.zoom = Vector2(0.75, 0.75)

	var north_adj: int = await _ensure_north_riverbank_test_field(scene)
	_assert_true("north_river_adjacent_cells_ready", north_adj >= 18, "count=%d" % north_adj)

	scene.resources["wood"] = 600
	scene.resources["stone"] = 300

	# 1. Model only structures constraints; forbidden coordinates/mutations are stripped cleanly.
	var smuggled_model := func(_p: String) -> Dictionary:
		return {
			"building_type": "house",
			"region": "north",
			"near_river": true,
			"preserve_forest": true,
			"target_pop_capacity": 30,
			"cells": [[99, 99], [-1, -2]],
			"chop_forest": true,
			"execute_now": true,
		}
	var occ_before: int = scene.occupancy.size()
	var wood_before: int = int(scene.resources["wood"])
	var stone_before: int = int(scene.resources["stone"])
	var pop_before: int = int(scene.get_pop_cap())
	var trees_before: int = _count_wood_nodes(scene)

	var p1: Dictionary = scene.preview_ai_build_plan("北区临河、保留森林、容纳 30 人", smuggled_model)
	_assert_eq("plan_ok", bool(p1.get("ok", false)), true)
	_assert_eq("model_never_picks_coords", bool(p1["constraints"].get("model_picked_coords", true)), false)
	_assert_true("stripped_forbidden_fields", (p1["constraints"].get("stripped_forbidden_fields", []) as Array).has("cells"), str(p1["constraints"]))
	_assert_eq("required_houses_30pop", int(p1.get("required_buildings", 0)), 15)
	_assert_eq("capacity_gain_30", int(p1.get("capacity_gain", 0)), 30)
	_assert_eq("cost_wood_240", int(p1.get("cost_wood", 0)), 240)
	_assert_eq("cost_stone_90", int(p1.get("cost_stone", 0)), 90)
	_assert_true("missing_duration_labeled_unknown", str(p1.get("estimated_duration", "")).contains("未知"), str(p1.get("estimated_duration", "")))
	_assert_eq("planned_cells_count_15", (p1.get("planned_cells", []) as Array).size(), 15)
	_assert_true("conflicts_logged_forest", int(p1.get("forest_preserved_count", 0)) >= 1 and (p1.get("conflicts", []) as Array).size() >= 1, "forest_skipped=%s" % str(p1.get("forest_preserved_count", 0)))

	# Validate every previewed cell satisfies north, riverside, dry, unoccupied, non-forest.
	var all_constraints_ok: bool = true
	for c_raw in p1.get("planned_cells", []):
		var c: Vector2i = c_raw
		if c.y >= 0 or scene.get_terrain_at(c) == 1 or scene.occupancy.has(c) or not PlacementOps._cell_adjacent_to_water(scene, c):
			all_constraints_ok = false
			break
	_assert_true("all_planned_cells_north_river_dry_free", all_constraints_ok)

	# Before confirmation: zero cells occupied & zero resources deducted.
	_assert_eq("preconfirm_occupancy_unchanged", scene.occupancy.size(), occ_before)
	_assert_eq("preconfirm_wood_unchanged", int(scene.resources["wood"]), wood_before)
	_assert_eq("preconfirm_stone_unchanged", int(scene.resources["stone"]), stone_before)
	_assert_eq("preconfirm_pop_unchanged", int(scene.get_pop_cap()), pop_before)

	# Allow world_renderer to redraw the blueprint preview, capture pre-confirm screenshot.
	await get_tree().process_frame
	await get_tree().process_frame
	_save_shot("01_before_confirm_preview.png")

	# 2. Cancel deducts zero resources and occupies zero cells.
	var cancel_res: Dictionary = scene.cancel_ai_build_plan()
	_assert_eq("cancel_ok", bool(cancel_res.get("ok", false)), true)
	_assert_eq("cancel_preview_cleared", scene.ai_plan_preview_cells.size(), 0)
	_assert_eq("cancel_wood_unchanged", int(scene.resources["wood"]), wood_before)
	_assert_eq("cancel_occupancy_unchanged", scene.occupancy.size(), occ_before)

	# 3a. Invalidation: target cell becomes occupied after preview.
	var p2: Dictionary = scene.preview_ai_build_plan("北区临河、保留森林、容纳 30 人")
	var steal_cell: Vector2i = p2["planned_cells"][0]
	var wall_id: int = scene._spawn_building("wall", steal_cell, true)
	_assert_true("test_wall_placed", wall_id != -1, str(steal_cell))
	var wood_after_wall: int = int(scene.resources["wood"])
	var inv_occ: Dictionary = scene.confirm_ai_build_plan(str(p2["plan_id"]))
	_assert_eq("inv_occupied_rejected", bool(inv_occ.get("ok", true)), false)
	_assert_eq("inv_occupied_reason", str(inv_occ.get("reason", "")), "cell_occupied_after_preview")
	_assert_eq("inv_occupied_no_wood_spent", int(scene.resources["wood"]), wood_after_wall)
	# Remove test wall cleanly before next check.
	if scene.buildings.has(wall_id):
		var wall_node: Node = scene.buildings[wall_id].get("node")
		if wall_node != null and is_instance_valid(wall_node):
			wall_node.queue_free()
		scene.buildings.erase(wall_id)
		scene.occupancy.erase(steal_cell)

	# 3b. Invalidation: resources drop below cost after preview.
	var p3: Dictionary = scene.preview_ai_build_plan("北区临河、保留森林、容纳 30 人")
	scene.resources["wood"] = 100
	var inv_res: Dictionary = scene.confirm_ai_build_plan(str(p3["plan_id"]))
	_assert_eq("inv_resource_drop_rejected", bool(inv_res.get("ok", true)), false)
	_assert_eq("inv_resource_drop_reason", str(inv_res.get("reason", "")), "insufficient_resources_after_preview")
	_assert_eq("inv_resource_drop_wood_intact", int(scene.resources["wood"]), 100)
	scene.resources["wood"] = 600

	# 3c. Invalidation: session/save switch invalidates previewed plan.
	var p4: Dictionary = scene.preview_ai_build_plan("北区临河、保留森林、容纳 30 人")
	scene.ai_session_id += 1
	var inv_sess: Dictionary = scene.confirm_ai_build_plan(str(p4["plan_id"]))
	_assert_eq("inv_session_switch_rejected", bool(inv_sess.get("ok", true)), false)
	_assert_eq("inv_session_switch_reason", str(inv_sess.get("reason", "")), "session_changed")
	# Also verify full save load clears active plan cleanly.
	var p4_load: Dictionary = scene.preview_ai_build_plan("北区临河、保留森林、容纳 30 人")
	var snap_save: Dictionary = PersistenceOps._build_save_dict(scene)
	PersistenceOps._hydrate_from_save(scene, snap_save)
	var inv_after_load: Dictionary = scene.confirm_ai_build_plan(str(p4_load["plan_id"]))
	_assert_eq("inv_after_hydrate_rejected", bool(inv_after_load.get("ok", true)), false)
	_assert_eq("inv_after_hydrate_reason", str(inv_after_load.get("reason", "")), "no_active_plan")

	# Re-apply north field & resources after hydrate.
	await _ensure_north_riverbank_test_field(scene)
	scene.time_scale = 0.0
	if scene.camera != null:
		scene.camera.position = scene.get_town_center_pos() + Vector2(0.0, -280.0)
		scene.camera.zoom = Vector2(0.75, 0.75)
	scene.resources["wood"] = 600
	scene.resources["stone"] = 300
	trees_before = _count_wood_nodes(scene)
	wood_before = int(scene.resources["wood"])
	stone_before = int(scene.resources["stone"])
	pop_before = int(scene.get_pop_cap())

	# 4. Confirmed execution builds 15 houses, deducts 240 wood / 90 stone, adds +30 pop_cap, keeps all trees!
	var p5: Dictionary = scene.preview_ai_build_plan("北区临河、保留森林、容纳 30 人")
	_assert_eq("confirm_precheck_ok", bool(p5.get("ok", false)), true)
	var exec_res: Dictionary = scene.confirm_ai_build_plan(str(p5["plan_id"]))
	_assert_eq("confirm_ok", bool(exec_res.get("ok", false)), true)
	_assert_eq("confirm_built_15_houses", int(exec_res.get("built_count", 0)), 15)
	_assert_eq("confirm_wood_deducted_240", int(scene.resources["wood"]), wood_before - 240)
	_assert_eq("confirm_stone_deducted_90", int(scene.resources["stone"]), stone_before - 90)
	_assert_eq("confirm_pop_cap_plus_30", int(scene.get_pop_cap()), pop_before + 30)
	_assert_eq("confirm_forest_trees_untouched", _count_wood_nodes(scene), trees_before)

	await get_tree().process_frame
	await get_tree().process_frame
	_save_shot("02_after_confirm_built.png")

	# Repeat confirmation of same plan is rejected without extra spend.
	var repeat_res: Dictionary = scene.confirm_ai_build_plan(str(p5["plan_id"]))
	_assert_eq("repeat_confirm_rejected", bool(repeat_res.get("ok", true)), false)
	_assert_eq("repeat_confirm_reason", str(repeat_res.get("reason", "")), "already_confirmed")
	_assert_eq("repeat_confirm_wood_unchanged", int(scene.resources["wood"]), wood_before - 240)

	# 5. Unsolvable constraints explain limited constraint and never auto-chop forests.
	var unsolvable: Dictionary = scene.preview_ai_build_plan("北区临河、保留森林、容纳 500 人")
	_assert_eq("unsolvable_rejected", bool(unsolvable.get("ok", true)), false)
	_assert_eq("unsolvable_flag", bool(unsolvable.get("solvable", true)), false)
	_assert_true("unsolvable_explains_constraints", (unsolvable.get("blocked_constraints", []) as Array).size() >= 1 and str(unsolvable.get("explanation", "")).contains("保留森林"), str(unsolvable.get("explanation", "")))
	_assert_eq("unsolvable_never_chops_forest", _count_wood_nodes(scene), trees_before)
	scene.cancel_ai_build_plan()

	# 6. Natural-language road surface planning works cleanly too (stone_road = 2 stone per tile).
	var stone_before_road: int = int(scene.resources["stone"])
	var road_plan: Dictionary = scene.preview_ai_build_plan("北区铺设道路 6 格")
	_assert_eq("road_plan_ok", bool(road_plan.get("ok", false)), true)
	_assert_eq("road_plan_type", str(road_plan.get("building_type", "")), "stone_road")
	_assert_eq("road_plan_count", int(road_plan.get("required_buildings", 0)), 6)
	var road_exec: Dictionary = scene.confirm_ai_build_plan(str(road_plan["plan_id"]))
	_assert_eq("road_confirm_ok", bool(road_exec.get("ok", false)), true)
	_assert_eq("road_stone_deducted", stone_before_road - int(scene.resources["stone"]), 12)

	scene.queue_free()
	await get_tree().process_frame
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	_stop_audio()
	for _i in range(3):
		await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_PLAN_TESTS_PASSED | count=50")
		get_tree().quit(0)
	else:
		print("SUMMARY | test_ai_plan_e2e FAILED count=%d" % _failures.size())
		get_tree().quit(1)
