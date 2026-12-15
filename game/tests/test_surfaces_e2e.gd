# Usage: godot --path game res://tests/test_surfaces_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 03-A through 03-F (surface validation, drag-build & cancel, bridge spans,
# weighted HaulRoute pathfinding, road speed ratios, mid-haul bridge removal, save/load, and screenshots).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

const TEST_WORLD_SEED: int = 20261214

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


func _make_dry_chunk(ctrl: Node, cpos: Vector2i) -> void:
	var cs: int = GameData.CHUNK_SIZE
	var arr := PackedInt32Array()
	arr.resize(cs * cs)
	arr.fill(0)
	ctrl.chunks[cpos] = arr


func _set_cell_terrain(ctrl: Node, cell: Vector2i, t: int) -> void:
	var cs: int = GameData.CHUNK_SIZE
	var cpos: Vector2i = ctrl._cell_to_chunk(cell)
	if not ctrl.chunks.has(cpos):
		_make_dry_chunk(ctrl, cpos)
	var lx: int = posmod(cell.x, cs)
	var ly: int = posmod(cell.y, cs)
	var arr: PackedInt32Array = ctrl.chunks[cpos]
	arr[ly * cs + lx] = t
	ctrl.chunks[cpos] = arr


func _count_surface_cells(ctrl: Node, surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> int:
	var matched: int = 0
	for c in SurfaceRules.compute_axis_line(start_cell, end_cell):
		if ctrl.surface_at(c) == surface_id:
			matched += 1
	return matched


func _clear_area_for_test(ctrl: Node) -> void:
	# Landmarks live outside occupancy/chunks; clear them so fixed test lanes stay buildable.
	ctrl._reset_landmarks_state()
	for r_id in ctrl.resource_nodes.keys().duplicate():
		var rn: Dictionary = ctrl.resource_nodes[r_id]
		ctrl.occupancy.erase(rn["cell"])
		if is_instance_valid(rn["node"]):
			(rn["node"] as Node).queue_free()
	ctrl.resource_nodes.clear()
	for b_id in ctrl.buildings.keys().duplicate():
		var b: Dictionary = ctrl.buildings[b_id]
		if str(b["type"]) != "campfire":
			ctrl.occupancy.erase(b["cell"])
			if is_instance_valid(b["node"]):
				(b["node"] as Node).queue_free()
			ctrl.buildings.erase(b_id)
			ctrl._index_building_remove(int(b_id), str(b["type"]))
	for cx in range(-2, 3):
		for cy in range(-2, 3):
			_make_dry_chunk(ctrl, Vector2i(cx, cy))
	ctrl.world_renderer._terrain_chunk_cache.clear()


func _run_all() -> void:
	# Pin the world seed so fresh settlements do not randomize terrain/landmarks per run.
	GameData.force_world_seed = TEST_WORLD_SEED
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	# --- 03-A: SurfaceRules validation, quote, negative coordinates ---
	_assert_eq("03A_reject_unexplored", SurfaceRules.validate_place("dirt_road", 0, false, false, "")["ok"], false)
	_assert_eq("03A_reject_water_flowerbed", SurfaceRules.validate_place("flowerbed", 1, true, false, "")["ok"], false)
	_assert_eq("03A_reject_occupied", SurfaceRules.validate_place("stone_road", 0, true, true, "")["ok"], false)
	_assert_eq("03A_reject_duplicate", SurfaceRules.validate_place("dirt_road", 0, true, false, "dirt_road")["ok"], false)
	_assert_eq("03A_bridge_2cell_quote_6wood", SurfaceRules.quote_cells("bridge", 2), {"wood": 6})
	var neg := Vector2i(-7, -19)
	_assert_eq("03A_neg_coord_roundtrip", SurfaceRules.key_to_cell(SurfaceRules.cell_to_key(neg)), neg)

	# --- 03-B & 03-C: Drag build, cancel, demolish confirm, save/load, bridge spans ---
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	_clear_area_for_test(ctrl)
	ctrl.resources["wood"] = 4
	ctrl.resources["stone"] = 100
	ctrl.resources["water"] = 50

	# 4 wood dragging 5 cells -> fails & deducts 0
	var r_5: Dictionary = ctrl.place_surface_line("dirt_road", Vector2i(2, 0), Vector2i(6, 0))
	_assert_eq("03B_4wood_drag5_fails", r_5["ok"], false)
	_assert_eq("03B_4wood_drag5_keeps_4wood", int(ctrl.resources["wood"]), 4)
	_assert_eq("03B_4wood_drag5_places_0", ctrl.surfaces.size(), 0)

	# 4 wood dragging 4 cells -> succeeds
	var r_4: Dictionary = ctrl.place_surface_line("dirt_road", Vector2i(2, 0), Vector2i(5, 0))
	_assert_eq("03B_4wood_drag4_ok", r_4["ok"], true)
	_assert_eq("03B_4wood_drag4_wood0", int(ctrl.resources["wood"]), 0)
	_assert_eq("03B_4wood_drag4_placed4", ctrl.surfaces.size(), 4)

	# Right-click cancel deducts 0
	ctrl.resources["wood"] = 10
	ctrl.selected_surface_id = "dirt_road"
	ctrl.is_dragging_surface = true
	ctrl.surface_drag_start = Vector2i(2, 2)
	ctrl.surface_drag_end = Vector2i(5, 2)
	var rmb := InputEventMouseButton.new()
	rmb.button_index = MOUSE_BUTTON_RIGHT
	rmb.pressed = true
	ctrl._unhandled_input(rmb)
	_assert_eq("03B_right_click_cancels", ctrl.is_dragging_surface, false)
	_assert_eq("03B_right_click_keeps_10wood", int(ctrl.resources["wood"]), 10)
	ctrl.selected_surface_id = ""

	# Save & reload -> cannot build house on road; remove 1 cell (confirm=true, no refund) -> buildable
	ctrl.resources["wood"] = 50
	var save_b: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	# Also inject a conflicting surface over campfire (0, 0) to verify building wins on load
	save_b["extensions"]["surfaces"]["items"].append({"cx": 0, "cy": 0, "type": "stone_road"})
	ctrl.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = save_b
	GameData.pending_load_save = true
	var ctrl2: Node = packed.instantiate()
	add_child(ctrl2)
	ctrl2.time_scale = 0.0
	_assert_eq("03B_conflict_building_wins", ctrl2.surface_at(Vector2i(0, 0)), "")
	_assert_eq("03B_reload_blocks_house_on_road", ctrl2.can_place_building("house", Vector2i(3, 0)), false)
	var wood_before_rm: int = int(ctrl2.resources["wood"])
	var rm_ask: Dictionary = ctrl2.remove_surface_at(Vector2i(3, 0), false)
	_assert_eq("03B_demolish_needs_confirm", rm_ask["needs_confirm"], true)
	var rm_ok: Dictionary = ctrl2.remove_surface_at(Vector2i(3, 0), true)
	_assert_eq("03B_demolish_confirmed_ok", rm_ok["ok"], true)
	_assert_eq("03B_demolish_no_refund", int(ctrl2.resources["wood"]), wood_before_rm)
	_assert_eq("03B_house_buildable_after_remove", ctrl2.can_place_building("house", Vector2i(3, 0)), true)
	ctrl2.queue_free()
	await get_tree().process_frame

	# --- 03-C: Bridge validation, cost, demolish guard, terrain stays water ---
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl3: Node = packed.instantiate()
	add_child(ctrl3)
	ctrl3.time_scale = 0.0
	_clear_area_for_test(ctrl3)
	for ry in range(-24, 36):
		_set_cell_terrain(ctrl3, Vector2i(4, ry), 1)
		_set_cell_terrain(ctrl3, Vector2i(5, ry), 1)
	# Also make a 6-wide channel at y=5 for >5 rejection, and land island at (5, 3) for mixed-land rejection
	for rx in range(4, 10):
		_set_cell_terrain(ctrl3, Vector2i(rx, 5), 1)
	_set_cell_terrain(ctrl3, Vector2i(5, 3), 0)
	ctrl3.world_renderer._terrain_chunk_cache.clear()
	ctrl3.resources["wood"] = 30

	_assert_eq("03C_reject_diagonal", ctrl3.validate_bridge_span(Vector2i(3, 0), Vector2i(6, 1))["ok"], false)
	_assert_eq("03C_reject_single_bank", ctrl3.validate_bridge_span(Vector2i(3, 0), Vector2i(4, 0))["ok"], false)
	_assert_eq("03C_reject_land_in_middle", ctrl3.validate_bridge_span(Vector2i(3, 3), Vector2i(6, 3))["ok"], false)
	_assert_eq("03C_reject_too_long_6", ctrl3.validate_bridge_span(Vector2i(3, 5), Vector2i(10, 5))["ok"], false)

	var br_res: Dictionary = ctrl3.place_surface_line("bridge", Vector2i(3, 0), Vector2i(6, 0))
	_assert_eq("03C_2water_bridge_ok", br_res["ok"], true)
	_assert_eq("03C_2water_bridge_costs_6wood", int(ctrl3.resources["wood"]), 24)
	_assert_eq("03C_reject_overlap_bridge", ctrl3.validate_bridge_span(Vector2i(3, 0), Vector2i(6, 0))["ok"], false)
	_assert_eq("03C_water_under_bridge_preserved", ctrl3.get_terrain_at(Vector2i(4, 0)), 1)

	# Place villager on bridge -> demolish must refuse; move off -> demolish clears both cells
	var v_br: Node2D = ctrl3.villagers[0]
	v_br.position = ctrl3._cell_to_world(Vector2i(4, 0))
	var rm_blocked: Dictionary = ctrl3.remove_surface_at(Vector2i(5, 0), true)
	_assert_eq("03C_block_demolish_while_occupied", rm_blocked["ok"], false)
	v_br.position = ctrl3._cell_to_world(Vector2i(2, 0))
	var rm_br: Dictionary = ctrl3.remove_surface_at(Vector2i(5, 0), true)
	_assert_eq("03C_demolish_bridge_ok", rm_br["ok"], true)
	_assert_eq("03C_demolish_clears_cell4", ctrl3.surface_at(Vector2i(4, 0)), "")
	_assert_eq("03C_demolish_clears_cell5", ctrl3.surface_at(Vector2i(5, 0)), "")

	# --- 03-D, 03-E, 03-F: Routing across river, 10 vs 12 stone road, waiting search count, timing ---
	# Closed river: impassable without bridge
	_assert_eq("03D_closed_river_unreachable", HaulRoute.find_route(ctrl3, Vector2i(2, 0), Vector2i(7, 0)).is_empty(), true)

	# Build bridge at y=0, spawn berry across river at (7, 0), verify route & haul delivery
	ctrl3.place_surface_line("bridge", Vector2i(3, 0), Vector2i(6, 0))
	var route_br: Array[Vector2i] = HaulRoute.find_route(ctrl3, Vector2i(2, 0), Vector2i(7, 0))
	_assert_true("03D_bridge_route_found", not route_br.is_empty(), "len=%d" % route_br.size())
	_assert_eq("03F_spawn_resource_blocked_on_bridge", ctrl3._spawn_resource_node("berry", Vector2i(4, 0), 20), -1)

	# 10-step plain (x=-12..-2 at y=-4) vs 12-step stone road detour (y=-4 -> -5 -> x=-12..-2 -> -4)
	ctrl3.territory_zones.append({"pos": ctrl3._cell_to_world(Vector2i(-7, -6)), "radius": 420.0, "bid": -1})
	ctrl3.territory_zones.append({"pos": ctrl3._cell_to_world(Vector2i(15, 0)), "radius": 380.0, "bid": -1})
	ctrl3._mark_territory_dirty()
	ctrl3.resources["stone"] = 100
	var stone_detour_res: Dictionary = ctrl3.place_surface_line("stone_road", Vector2i(-12, -5), Vector2i(-2, -5))
	_assert_eq("03F_detour_stone_road_placed", stone_detour_res.get("ok", false), true)
	_assert_eq("03F_detour_stone_road_covers_11_cells", _count_surface_cells(ctrl3, "stone_road", Vector2i(-12, -5), Vector2i(-2, -5)), 11)
	var route_12: Array[Vector2i] = HaulRoute.find_route(ctrl3, Vector2i(-12, -4), Vector2i(-2, -4))
	_assert_eq("03D_10_vs_12_picks_stone_detour", route_12.size(), 13) # 12 steps = 13 cells through y=-5

	# Fixed start (-12, -8) to goal (-2, -8) timing: plain vs full stone road
	_assert_eq("03F_timing_lane_clear_before_plain", _count_surface_cells(ctrl3, "", Vector2i(-12, -8), Vector2i(-2, -8)), 11)
	var v_time: Node2D = ctrl3.villagers[1]
	v_time.position = ctrl3._cell_to_world(Vector2i(-12, -8))
	v_time.state = v_time.State.HAULING
	v_time.target_pos = ctrl3._cell_to_world(Vector2i(-2, -8))
	v_time.carry_type = "wood"
	v_time.carry_amount = 2
	v_time._clear_route_cache()
	var plain_sec: float = 0.0
	var dt_step: float = 0.05
	while v_time.state == v_time.State.HAULING and plain_sec < 20.0:
		v_time._tick_ai(dt_step)
		plain_sec += dt_step

	var stone_timing_res: Dictionary = ctrl3.place_surface_line("stone_road", Vector2i(-12, -8), Vector2i(-2, -8))
	_assert_eq("03F_timing_stone_road_placed", stone_timing_res.get("ok", false), true)
	_assert_eq("03F_timing_stone_road_covers_11_cells", _count_surface_cells(ctrl3, "stone_road", Vector2i(-12, -8), Vector2i(-2, -8)), 11)
	v_time.position = ctrl3._cell_to_world(Vector2i(-12, -8))
	v_time.state = v_time.State.HAULING
	v_time.target_pos = ctrl3._cell_to_world(Vector2i(-2, -8))
	v_time.carry_type = "wood"
	v_time.carry_amount = 2
	v_time._clear_route_cache()
	var stone_sec: float = 0.0
	var stone_visited: Dictionary = {}
	var stone_off_road: Dictionary = {}
	while v_time.state == v_time.State.HAULING and stone_sec < 20.0:
		v_time._tick_ai(dt_step)
		stone_sec += dt_step
		var walked_cell: Vector2i = ctrl3._world_to_cell(v_time.position)
		stone_visited[walked_cell] = true
		if ctrl3.surface_at(walked_cell) != "stone_road":
			stone_off_road[walked_cell] = true
	_assert_eq("03F_timing_stone_walk_stays_on_stone_road", stone_off_road.size(), 0)
	_assert_true("03F_timing_stone_walk_covers_corridor", stone_visited.size() >= 10, "visited=%d" % stone_visited.size())
	var ratio: float = stone_sec / maxf(0.01, plain_sec)
	_assert_true("03F_stone_vs_plain_ratio_74pct", ratio >= 0.69 and ratio <= 0.79, "plain=%.2fs stone=%.2fs ratio=%.3f" % [plain_sec, stone_sec, ratio])

	# Mid-haul bridge removal -> keeps cargo, waits without spamming find_route, rebuild finishes once
	var food_before: int = int(ctrl3.resources["food"])
	v_br.position = ctrl3._cell_to_world(Vector2i(7, 0))
	v_br.state = v_br.State.HAULING
	v_br.target_pos = ctrl3._cell_to_world(Vector2i(0, 0))
	v_br.carry_type = "food"
	v_br.carry_amount = 4
	v_br._clear_route_cache()
	# Step onto bridge (x=5) for screenshot, then step back and remove bridge
	for _s in range(30):
		v_br._tick_ai(0.05)
	if not _capture_dir.is_empty():
		ctrl3.camera.position = ctrl3._cell_to_world(Vector2i(4, 0))
		ctrl3.camera.zoom = Vector2(1.0, 1.0)
		ctrl3.world_renderer.queue_redraw()
		await get_tree().process_frame
		await get_tree().process_frame
		var img_br: Image = get_viewport().get_texture().get_image()
		if img_br != null:
			img_br.save_png(_capture_dir.path_join("03f_villager_on_bridge.png"))

	v_br.position = ctrl3._cell_to_world(Vector2i(7, 0))
	ctrl3.remove_surface_at(Vector2i(4, 0), true)
	v_br._tick_ai(0.05)
	var searches_at_wait: int = v_br.route_search_count
	for _w in range(10):
		v_br._tick_ai(0.05)
	_assert_eq("03F_no_per_frame_research_while_waiting", v_br.route_search_count, searches_at_wait)
	_assert_eq("03D_cargo_preserved_while_blocked", v_br.carry_amount, 4)
	_assert_eq("03D_no_delivery_while_blocked", int(ctrl3.resources["food"]), food_before)

	# Rebuild bridge -> delivers 4 food once
	ctrl3.place_surface_line("bridge", Vector2i(3, 0), Vector2i(6, 0))
	for _f in range(260):
		if v_br.state != v_br.State.HAULING:
			break
		v_br._tick_ai(0.05)
	_assert_eq("03D_rebuilt_bridge_delivers_once", int(ctrl3.resources["food"]), food_before + 4)
	_assert_eq("03D_cargo_cleared_after_delivery", v_br.carry_amount, 0)

	# 03-E: Flowerbed query + straight/corner/cross/chunk-seam roads + gap screenshot
	ctrl3.resources["wood"] = 100
	ctrl3.resources["water"] = 100
	ctrl3.resources["stone"] = 100
	# Cross & chunk seam across x=14..18 (chunk border at x=16)
	ctrl3.place_surface_line("stone_road", Vector2i(13, 0), Vector2i(18, 0))
	ctrl3.place_surface_line("stone_road", Vector2i(16, -2), Vector2i(16, -1))
	ctrl3.place_surface_line("stone_road", Vector2i(16, 1), Vector2i(16, 2))
	ctrl3.place_surface_line("dirt_road", Vector2i(14, 2), Vector2i(15, 2))
	ctrl3.place_surface_line("flowerbed", Vector2i(14, -2), Vector2i(15, -2))
	_assert_eq("03E_flowerbed_query_count", ctrl3.get_flowerbeds_near(Vector2i(14, -1), 1).size(), 2)
	if not _capture_dir.is_empty():
		ctrl3.camera.position = ctrl3._cell_to_world(Vector2i(16, 0))
		ctrl3.world_renderer.queue_redraw()
		await get_tree().process_frame
		await get_tree().process_frame
		var img_roads: Image = get_viewport().get_texture().get_image()
		if img_roads != null:
			img_roads.save_png(_capture_dir.path_join("03e_roads_and_flowerbeds.png"))
		# Remove center cross cell (16, 0), pan away, pan back
		ctrl3.remove_surface_at(Vector2i(16, 0), true)
		ctrl3.camera.position = ctrl3._cell_to_world(Vector2i(-10, -10))
		await get_tree().process_frame
		ctrl3.camera.position = ctrl3._cell_to_world(Vector2i(16, 0))
		ctrl3.world_renderer.queue_redraw()
		await get_tree().process_frame
		await get_tree().process_frame
		var img_gap: Image = get_viewport().get_texture().get_image()
		if img_gap != null:
			img_gap.save_png(_capture_dir.path_join("03e_after_remove_and_pan.png"))

	# 03-F: Double save/load bridge count stays invariant
	var br_cnt_0: int = ctrl3.bridges.size()
	var s1: Dictionary = JSON.parse_string(JSON.stringify(ctrl3._build_save_dict())) as Dictionary
	ctrl3.queue_free()
	await get_tree().process_frame
	var c_r1: Node = packed.instantiate()
	GameData.cached_save_data = s1
	GameData.pending_load_save = true
	add_child(c_r1)
	_assert_eq("03F_reload1_bridge_count", c_r1.bridges.size(), br_cnt_0)
	var s2: Dictionary = JSON.parse_string(JSON.stringify(c_r1._build_save_dict())) as Dictionary
	c_r1.queue_free()
	await get_tree().process_frame
	var c_r2: Node = packed.instantiate()
	GameData.cached_save_data = s2
	GameData.pending_load_save = true
	add_child(c_r2)
	_assert_eq("03F_reload2_bridge_count", c_r2.bridges.size(), br_cnt_0)
	c_r2.queue_free()
	await get_tree().process_frame

	# 03-D: Fresh starter settlement 4 villagers can still gather
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c_fresh: Node = packed.instantiate()
	add_child(c_fresh)
	var any_gather: bool = false
	for v in c_fresh.villagers:
		v._pick_next_task()
		if v.state == v.State.GATHERING:
			any_gather = true
	_assert_true("03D_starter_villagers_can_gather", any_gather)
	c_fresh.queue_free()
	GameData.force_world_seed = -1

	if _failures.is_empty():
		print("ALL_03_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
