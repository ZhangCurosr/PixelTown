# Usage: godot --path game res://tests/test_landmarks_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 05-A through 05-E (chunk determinism, first-ring village, fog discovery & shrink/re-expand dedupe,
# placement blocking, salvage/repair/double-click/daily thanks letter, well & mine actions, storage overflow pending rewards,
# legacy road-save compatibility, node mount/unmount hysteresis, double reload persistence, 100-chunk save size, and screenshots).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []
var _capture_dir: String = ""

const GeographyApi = preload("res://modules/geography/geography_api.gd")
const ExplorationApi = preload("res://modules/exploration/exploration_api.gd")
const HistoryApi = preload("res://modules/history/history_api.gd")
const ResourceSnapshot = preload("res://scripts/controller/resource_snapshot.gd")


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


func _make_empty_ctrl(packed: PackedScene, save_dict: Dictionary = {}) -> Node:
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


func _generate_chunks_in_order(ctrl: Node, seed_val: int, order: Array[Vector2i]) -> Array[String]:
	ctrl._init_noise(seed_val)
	ctrl.chunks.clear()
	ctrl._reset_landmarks_state()
	for rn in ctrl.resource_nodes.values():
		ctrl._unmount_resource_node_visual(rn)
	ctrl.resource_nodes.clear()
	ctrl.chunk_resource_ids.clear()
	ctrl.occupancy.clear()
	for cp in order:
		ctrl._generate_chunk(cp, true)
	var recs: Array[Dictionary] = ctrl.get_landmark_records()
	var sigs: Array[String] = []
	for r in recs:
		sigs.append("%s|%s|%d,%d" % [str(r["id"]), str(r["type"]), (r["cell"] as Vector2i).x, (r["cell"] as Vector2i).y])
	sigs.sort()
	return sigs


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 05-A: Forward vs reverse chunk generation determinism & negative coord uniqueness ---
	var c_det: Node = _make_empty_ctrl(packed)
	var order_fwd: Array[Vector2i] = []
	for cy in range(-2, 3):
		for cx in range(-2, 3):
			if cx == 0 and cy == 0:
				continue
			order_fwd.append(Vector2i(cx, cy))
	var order_rev: Array[Vector2i] = order_fwd.duplicate()
	order_rev.reverse()

	var sigs_fwd: Array[String] = _generate_chunks_in_order(c_det, 202612, order_fwd)
	var sigs_rev: Array[String] = _generate_chunks_in_order(c_det, 202612, order_rev)
	_assert_eq("05A_fwd_vs_rev_identical", sigs_fwd, sigs_rev)
	_assert_true("05A_nonzero_chunk_candidates", sigs_fwd.size() >= 1, "count=%d" % sigs_fwd.size())

	# Negative coord uniqueness across symmetric chunks
	var neg_ids: Dictionary = {}
	var dup_found: bool = false
	for s in sigs_fwd:
		var lid: String = s.split("|")[0]
		if neg_ids.has(lid):
			dup_found = true
		neg_ids[lid] = true
	_assert_eq("05A_negative_coords_no_dup", dup_found, false)

	# Verify river math stays intact on seed 202612
	c_det._init_noise(202612)
	var water_rows: int = 0
	for ry in range(-8, 9):
		for rx in range(-18, 19):
			if c_det.get_terrain_at(Vector2i(rx, ry)) == 1:
				water_rows += 1
				break
	_assert_true("05A_river_intact", water_rows >= 10, "water_rows=%d" % water_rows)
	c_det.queue_free()
	await get_tree().process_frame

	# Record first-ring old_village coordinates for 3 distinct seeds
	for seed_test in [10101, 202612, 778899]:
		var c_s: Node = _make_empty_ctrl(packed)
		c_s._init_noise(seed_test)
		c_s._reset_landmarks_state()
		c_s.chunks.clear()
		c_s.resource_nodes.clear()
		c_s.chunk_resource_ids.clear()
		c_s.occupancy.clear()
		c_s._ensure_chunks_around(c_s.get_town_center_pos(), 2, 30)
		c_s._spawn_starter_clusters()
		c_s._ensure_first_village_if_needed()
		var fv: Dictionary = c_s.first_village_info
		var fcell := Vector2i(int(fv.get("cx", 0)), int(fv.get("cy", 0)))
		var fdist: float = Vector2(float(fcell.x), float(fcell.y)).length()
		print("FIRST_VILLAGE | seed=%d | id=%s | cell=(%d,%d) | dist=%.2f" % [seed_test, str(fv.get("id", "")), fcell.x, fcell.y, fdist])
		_assert_true("05A_first_village_dist_%d" % seed_test, not fv.is_empty() and fdist >= 9.0 and fdist <= 18.0, "dist=%.2f" % fdist)
		c_s.queue_free()
		await get_tree().process_frame

	# --- 05-B & 05-C: Fog isolation, beacon reveal same frame, shrink & re-expand, click, salvage/repair ---
	# Pin the world seed: a fresh settlement otherwise randomizes, and some seeds place the first
	# village across water where no legal beacon cell can reach it, failing 05-B for unrelated reasons.
	GameData.force_world_seed = 20261214
	var ctrl: Node = _make_empty_ctrl(packed)
	GameData.force_world_seed = -1
	ctrl.resources["wood"] = 200
	ctrl.resources["stone"] = 200
	ctrl.resources["gold"] = 100
	ctrl.resources["blueprint"] = 5
	var fv_id: String = str(ctrl.first_village_info.get("id", ""))
	_assert_true("05B_has_first_village", not fv_id.is_empty())
	var fv_lm: Dictionary = ctrl.landmarks_by_id[fv_id]
	var fv_cell: Vector2i = fv_lm["cell"]
	var fv_world: Vector2 = ctrl._cell_to_world(fv_cell)

	_assert_eq("05B_starts_in_fog_locked", ctrl.is_cell_unlocked(fv_cell), false)
	_assert_eq("05B_starts_undiscovered", bool(fv_lm["discovered"]), false)
	_assert_eq("05B_no_visual_node_in_fog", fv_lm["node"], null)

	ctrl._handle_world_click(fv_world)
	_assert_eq("05B_fog_click_does_not_open_modal", ctrl.landmark_modal.is_open(), false)

	ctrl.camera.position = fv_world
	await _capture("05e_before_expand.png")

	# Pick a legal unlocked cell close to fv_cell to place a beacon
	var beacon_cell: Vector2i = Vector2i(0, 0)
	var best_d: float = 999999.0
	for y in range(-9, 10):
		for x in range(-9, 10):
			var c := Vector2i(x, y)
			if ctrl.can_place_building_terrain_only("beacon", c):
				var d: float = Vector2(c - fv_cell).length()
				if d < best_d:
					best_d = d
					beacon_cell = c
	var beacon_bid: int = ctrl._spawn_building("beacon", beacon_cell, false)
	_assert_true("05B_beacon_placed", beacon_bid != -1)
	_assert_eq("05B_revealed_same_frame_unlocked", ctrl.is_cell_unlocked(fv_cell), true)
	_assert_eq("05B_discovered_set_true", bool(fv_lm["discovered"]), true)
	_assert_true("05B_visible_node_mounted_same_frame", fv_lm["node"] != null and is_instance_valid(fv_lm["node"]))
	await _capture("05e_after_expand.png")

	# Demolish beacon (shrink back into fog), check node unmounts & rediscover stays silent
	ctrl._demolish_building(beacon_bid)
	_assert_eq("05B_shrink_re_locked", ctrl.is_cell_unlocked(fv_cell), false)
	_assert_eq("05B_shrink_unmounts_node", fv_lm["node"], null)
	ctrl.alert_label.text = ""
	var beacon_bid2: int = ctrl._spawn_building("beacon", beacon_cell, false)
	_assert_true("05B_reexpand_beacon_ok", beacon_bid2 != -1)
	_assert_eq("05B_reexpand_no_duplicate_discovery_alert", ctrl.alert_label.text.contains("拨开迷雾发现"), false)

	# Placement blocking checks on unlocked landmark cell
	var road_on_lm: Dictionary = ctrl.place_surface_line("dirt_road", fv_cell, fv_cell)
	_assert_eq("05B_block_road_on_landmark", bool(road_on_lm["ok"]), false)
	_assert_eq("05B_block_wall_on_landmark", ctrl.can_place_building_terrain_only("wall", fv_cell), false)
	_assert_eq("05B_block_house_on_landmark", ctrl.can_place_building("house", fv_cell), false)
	_assert_eq("05B_block_tree_on_landmark", ctrl._spawn_resource_node("wood", fv_cell, 20), -1)

	# Surface mode click on landmark should alert conflict & not open modal
	ctrl.selected_surface_id = "dirt_road"
	ctrl._handle_world_click(fv_world)
	_assert_eq("05B_surface_mode_click_no_modal", ctrl.landmark_modal.is_open(), false)
	ctrl.selected_surface_id = ""

	# Normal select mode opens modal; closing makes no decision
	ctrl._handle_world_click(fv_world)
	_assert_eq("05C_click_opens_modal", ctrl.landmark_modal.is_open(), true)
	ctrl.landmark_modal.close()
	_assert_eq("05C_close_keeps_undecided", str(ctrl.get_landmark_info(fv_id)["outcome"]), "")

	# Wood = 9 -> repair shows缺 1 木材
	var saved_wood: int = int(ctrl.resources["wood"])
	ctrl.resources["wood"] = 9
	ctrl.landmark_modal.open(fv_id)
	var acts_wood9: Array[Dictionary] = Landmarks.build_action_states(ctrl.get_landmark_info(fv_id), ctrl.resources)
	_assert_eq("05C_wood9_repair_disabled", bool(acts_wood9[1]["enabled"]), false)
	_assert_true("05C_wood9_shows_short_1", str(acts_wood9[1]["reason"]).contains("1"), str(acts_wood9[1]["reason"]))
	ctrl.landmark_modal.close()
	ctrl.resources["wood"] = saved_wood

	# Double-repair test on first village -> deducts once, schedules exactly 1 thanks next day
	var wood_before_rep: int = int(ctrl.resources["wood"])
	var stone_before_rep: int = int(ctrl.resources["stone"])
	var rep1: Dictionary = ctrl.resolve_landmark_action(fv_id, "repair")
	var rep2: Dictionary = ctrl.resolve_landmark_action(fv_id, "repair")
	_assert_eq("05C_repair_first_ok", bool(rep1["ok"]), true)
	_assert_eq("05C_repair_second_blocked", bool(rep2["ok"]), false)
	_assert_eq("05C_repair_deducts_wood_once", int(ctrl.resources["wood"]), wood_before_rep - 10)
	_assert_eq("05C_repair_deducts_stone_once", int(ctrl.resources["stone"]), stone_before_rep - 6)
	_assert_eq("05C_outpost_outcome", str(ctrl.get_landmark_info(fv_id)["outcome"]), "outpost")

	# Advance 1 full day -> exactly 1 thanks event
	ctrl.total_days_survived += 1
	ctrl._on_new_day_settled()
	var thanks_count: int = 0
	for ev in ctrl.event_state.get("pending", []):
		if ev is Dictionary and str(ev.get("source_key", "")) == "%s:repair" % fv_id:
			thanks_count += 1
	_assert_eq("05C_next_day_one_thanks_letter", thanks_count, 1)
	ctrl.camera.position = fv_world
	await _capture("05e_after_settle.png")

	# --- 05-C Salvage branch & 05-D Ancient Well (with full storage overflow) & Mine Shaft ---
	# Spawn unlocked synthetic test landmarks on empty dry cells inside beacon territory for deterministic 05-C salvage + 05-D
	var dry_cells: Array[Vector2i] = []
	for dx in range(-7, 8):
		for dy in range(-7, 8):
			var c := Vector2i(dx, dy)
			if ctrl.is_cell_unlocked(c) and ctrl._is_landmark_cell_legal(c):
				dry_cells.append(c)
			if dry_cells.size() >= 4:
				break
		if dry_cells.size() >= 4:
			break
	_assert_true("05D_found_4_dry_slots", dry_cells.size() >= 4)

	var lm_salv_id: String = Landmarks.make_landmark_id(ctrl._cell_to_chunk(dry_cells[0]), dry_cells[0])
	var lm_well1_id: String = Landmarks.make_landmark_id(ctrl._cell_to_chunk(dry_cells[1]), dry_cells[1])
	var lm_well2_id: String = Landmarks.make_landmark_id(ctrl._cell_to_chunk(dry_cells[2]), dry_cells[2])
	var lm_mine_id: String = Landmarks.make_landmark_id(ctrl._cell_to_chunk(dry_cells[3]), dry_cells[3])
	ctrl._register_landmark({"id": lm_salv_id, "type": "old_village", "cell": dry_cells[0], "discovered": true})
	ctrl._register_landmark({"id": lm_well1_id, "type": "ancient_well", "cell": dry_cells[1], "discovered": true})
	ctrl._register_landmark({"id": lm_well2_id, "type": "ancient_well", "cell": dry_cells[2], "discovered": true})
	ctrl._register_landmark({"id": lm_mine_id, "type": "mine_shaft", "cell": dry_cells[3], "discovered": true})

	# Salvage keeps ruins and disables repair
	var res_salv: Dictionary = ctrl.resolve_landmark_action(lm_salv_id, "salvage")
	_assert_eq("05C_salvage_ok", bool(res_salv["ok"]), true)
	_assert_eq("05C_salvage_outcome_ruins", str(ctrl.get_landmark_info(lm_salv_id)["outcome"]), "ruins")
	var acts_ruins: Array[Dictionary] = Landmarks.build_action_states(ctrl.get_landmark_info(lm_salv_id), ctrl.resources)
	_assert_eq("05C_repair_disabled_after_salvage", bool(acts_ruins[1]["enabled"]), false)

	# Ancient well full warehouse -> water stored in pending_rewards, blueprint mutually exclusive
	ctrl.resources["water"] = ctrl.resource_cap
	var res_well1: Dictionary = ctrl.resolve_landmark_action(lm_well1_id, "draw_water")
	_assert_eq("05D_well_draw_water_ok", bool(res_well1["ok"]), true)
	_assert_eq("05D_well_full_warehouse_pending", int(ctrl.get_landmark_info(lm_well1_id)["pending_rewards"].get("water", 0)), 8)
	var res_well1_bp: Dictionary = ctrl.resolve_landmark_action(lm_well1_id, "offer_gold")
	_assert_eq("05D_well_mutually_exclusive_after_water", bool(res_well1_bp["ok"]), false)
	ctrl.resources["water"] = maxi(0, ctrl.resource_cap - 10)
	var claimed_well: Dictionary = ctrl.claim_landmark_rewards(lm_well1_id)
	_assert_eq("05D_well_pending_claimed", int(claimed_well.get("water", 0)), 8)

	# Ancient well #2: gold -> blueprint mutually exclusive with water
	var bp_before: int = int(ctrl.resources["blueprint"])
	var g_before: int = int(ctrl.resources["gold"])
	var res_well2: Dictionary = ctrl.resolve_landmark_action(lm_well2_id, "offer_gold")
	_assert_eq("05D_well2_bp_ok", bool(res_well2["ok"]), true)
	_assert_eq("05D_well2_bp_plus_1", int(ctrl.resources["blueprint"]), bp_before + 1)
	_assert_eq("05D_well2_gold_minus_2", int(ctrl.resources["gold"]), g_before - 2)
	var res_well2_w: Dictionary = ctrl.resolve_landmark_action(lm_well2_id, "draw_water")
	_assert_eq("05D_well2_cannot_take_water_after_bp", bool(res_well2_w["ok"]), false)

	# Mine shaft survey gives 3 ore and sets surveyed
	var ore_before: int = int(ctrl.resources["ore"])
	var res_mine: Dictionary = ctrl.resolve_landmark_action(lm_mine_id, "survey")
	_assert_eq("05D_mine_survey_ok", bool(res_mine["ok"]), true)
	_assert_eq("05D_mine_ore_plus_3", int(ctrl.resources["ore"]), ore_before + 3)
	_assert_eq("05D_mine_surveyed_flag", bool(ctrl.get_landmark_info(lm_mine_id)["surveyed"]), true)
	ctrl.landmark_modal.open(lm_mine_id)
	_assert_true("05D_mine_reopen_shows_survey_record", ctrl.landmark_modal.status_lbl.text.contains("勘查记录"))
	ctrl.landmark_modal.close()

	# Read-only query copy safety
	var ro_list: Array[Dictionary] = ctrl.get_landmark_records()
	_assert_true("05D_readonly_query_nonempty", ro_list.size() >= 5)
	var ro_one: Dictionary = ctrl.get_landmark_info(lm_mine_id)
	ro_one["outcome"] = "tampered"
	_assert_eq("05D_readonly_does_not_mutate", str(ctrl.get_landmark_info(lm_mine_id)["outcome"]), "surveyed")

	# --- 05-E: Offscreen node unload/remount preserving state, double reload persistence, legacy save, 100-chunk byte check ---
	ctrl.camera.position = Vector2(9600, 9600)
	ctrl._sync_visible_resource_chunks(true)
	_assert_eq("05E_offscreen_unmounts_node", ctrl.landmarks_by_id[fv_id]["node"], null)
	_assert_eq("05E_offscreen_keeps_outcome", str(ctrl.get_landmark_info(fv_id)["outcome"]), "outpost")
	ctrl.camera.position = fv_world
	ctrl._sync_visible_resource_chunks(true)
	_assert_true("05E_pan_back_remounts_node", ctrl.landmarks_by_id[fv_id]["node"] != null)

	var gold_snapshot: int = int(ctrl.resources["gold"])
	var wood_snapshot: int = int(ctrl.resources["wood"])
	var save1: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	ctrl.queue_free()
	await get_tree().process_frame

	var ctrl_r1: Node = _make_empty_ctrl(packed, save1)
	_assert_eq("05E_reload1_outpost_intact", str(ctrl_r1.get_landmark_info(fv_id)["outcome"]), "outpost")
	_assert_eq("05E_reload1_gold_intact", int(ctrl_r1.resources["gold"]), gold_snapshot)
	_assert_eq("05E_reload1_wood_intact", int(ctrl_r1.resources["wood"]), wood_snapshot)
	var save2: Dictionary = JSON.parse_string(JSON.stringify(ctrl_r1._build_save_dict())) as Dictionary
	ctrl_r1.queue_free()
	await get_tree().process_frame

	var ctrl_r2: Node = _make_empty_ctrl(packed, save2)
	_assert_eq("05E_reload2_outpost_intact", str(ctrl_r2.get_landmark_info(fv_id)["outcome"]), "outpost")
	_assert_eq("05E_reload2_gold_intact", int(ctrl_r2.resources["gold"]), gold_snapshot)

	# 100 chunks explored -> measure save size in UTF-8 bytes
	for cy in range(-5, 5):
		for cx in range(-5, 5):
			ctrl_r2._generate_chunk(Vector2i(cx, cy), true)
	var json_100: String = JSON.stringify(ctrl_r2._build_save_dict())
	var bytes_100: int = json_100.to_utf8_buffer().size()
	print("SAVE_100CHUNKS_BYTES=%d" % bytes_100)
	_assert_true("05E_save_100chunks_under_64kib", bytes_100 < 65536, "bytes=%d" % bytes_100)
	ctrl_r2.queue_free()
	await get_tree().process_frame

	# Legacy save (v7, NO extensions.landmarks, WITH existing dirt road) -> road preserved!
	var c_leg_base: Node = _make_empty_ctrl(packed)
	var road_cell := Vector2i(3, 0)
	if c_leg_base.get_terrain_at(road_cell) == 1 or c_leg_base.occupancy.has(road_cell):
		for rx in range(2, 6):
			for ry in range(-3, 4):
				var rc := Vector2i(rx, ry)
				if c_leg_base.get_terrain_at(rc) != 1 and not c_leg_base.occupancy.has(rc):
					road_cell = rc
					break
	var road_res: Dictionary = c_leg_base.place_surface_line("dirt_road", road_cell, road_cell)
	_assert_eq("05E_legacy_setup_road_ok", bool(road_res["ok"]), true)
	var leg_save: Dictionary = JSON.parse_string(JSON.stringify(c_leg_base._build_save_dict())) as Dictionary
	(leg_save["extensions"] as Dictionary).erase("landmarks")
	c_leg_base.queue_free()
	await get_tree().process_frame

	var c_leg_load: Node = _make_empty_ctrl(packed, leg_save)
	_assert_eq("05E_legacy_road_preserved", c_leg_load.surface_at(road_cell), "dirt_road")
	_assert_true("05E_legacy_added_first_village", not c_leg_load.first_village_info.is_empty())
	var leg_fv_cell := Vector2i(int(c_leg_load.first_village_info["cx"]), int(c_leg_load.first_village_info["cy"]))
	_assert_true("05E_legacy_fv_not_on_road", leg_fv_cell != road_cell)
	c_leg_load.queue_free()
	await get_tree().process_frame
	await _run_arch19_geography_tests(packed)
	await _run_resource_snapshot_tests(packed)
	await _run_arch22_exploration_history_tests(packed)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	if _failures.is_empty():
		print("ALL_05_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)


func _run_arch19_geography_tests(packed: PackedScene) -> void:
	# 1. Pure GeographyApi negative, origin, and chunk-seam coordinate & chunk checks
	var cs: int = GameData.CHUNK_SIZE
	var ts: float = float(GameData.TILE_SIZE)
	var cells := [Vector2i(-1, -1), Vector2i(0, 0), Vector2i(cs - 1, cs)]
	for cell in cells:
		var w: Vector2 = GeographyApi.cell_to_world(cell, ts)
		_assert_eq("ARCH19_coord_rt_%d_%d" % [cell.x, cell.y], GeographyApi.world_to_cell(w, ts), cell)
	_assert_eq("ARCH19_neg_chunk", GeographyApi.cell_to_chunk(Vector2i(-1, -1), cs), Vector2i(-1, -1))
	_assert_eq("ARCH19_neg_local", GeographyApi.local_in_chunk(Vector2i(-1, -1), cs), Vector2i(cs - 1, cs - 1))
	_assert_eq("ARCH19_seam_chunk", GeographyApi.cell_to_chunk(Vector2i(cs - 1, cs), cs), Vector2i(0, 1))

	var gctx: Dictionary = GeographyApi.create_terrain_context(334455)
	var t_chunk_0: PackedInt32Array = GeographyApi.generate_chunk_tiles(gctx, Vector2i(0, 0), cs)
	var t_chunk_neg: PackedInt32Array = GeographyApi.generate_chunk_tiles(gctx, Vector2i(-1, -1), cs)
	_assert_eq("ARCH19_tile_origin_matches", int(t_chunk_0[0]), GeographyApi.compute_terrain_type(gctx, Vector2i(0, 0)))
	_assert_eq("ARCH19_tile_neg_matches", int(t_chunk_neg[(cs - 1) * cs + (cs - 1)]), GeographyApi.compute_terrain_type(gctx, Vector2i(-1, -1)))

	# 2. Real scene: zoom, pan out 2 rings, invalidate render cache, pan back -> terrain/harvested/bridge/landmark invariant
	var c: Node = _make_empty_ctrl(packed)
	c.time_scale = 0.0
	var t_neg_b: int = int(c.get_terrain_at(Vector2i(-1, -1)))
	var t_org_b: int = int(c.get_terrain_at(Vector2i(0, 0)))
	var t_seam_b: int = int(c.get_terrain_at(Vector2i(cs - 1, cs)))

	var target_rid: int = -1
	for rid_v in c.resource_nodes.keys():
		var rn: Dictionary = c.resource_nodes[rid_v]
		if int(rn.get("amount", 0)) >= 10:
			target_rid = int(rid_v)
			break
	_assert_true("ARCH19_found_resource_node", target_rid != -1, "rid=%d" % target_rid)
	var amt_before: int = int(c.resource_nodes[target_rid]["amount"])
	c.harvest_resource_node(target_rid, 4)
	var amt_after: int = int(c.resource_nodes[target_rid]["amount"])
	_assert_eq("ARCH19_harvested_minus_4", amt_after, amt_before - 4)

	# Register a synthetic bridge state & capture landmark id
	var br_cell := Vector2i(10, 10)
	c.bridges[br_cell] = {"id": 999, "cell": br_cell, "world_pos": c._cell_to_world(br_cell)}
	var lm_id_0: String = str(c.first_village_info.get("id", ""))
	_assert_true("ARCH19_has_landmark_id", not lm_id_0.is_empty(), lm_id_0)

	var nodes_home: int = c.entities_root.get_child_count()
	var mem_home: int = OS.get_static_memory_usage()

	# Zoom out & in, pan away 2+ chunk rings, invalidate visual caches
	c.camera.zoom = Vector2(0.6, 0.6)
	c._sync_visible_resource_chunks(true)
	c.camera.position = Vector2(7200.0, 7200.0)
	c._sync_visible_resource_chunks(true)
	await get_tree().process_frame
	var nodes_away: int = c.entities_root.get_child_count()
	var mem_away: int = OS.get_static_memory_usage()
	c.world_renderer.invalidate_render_caches()
	await get_tree().process_frame

	# Pan back to origin
	c.camera.zoom = Vector2(1.0, 1.0)
	c.camera.position = c.get_town_center_pos()
	c._sync_visible_resource_chunks(true)
	await get_tree().process_frame
	var nodes_back: int = c.entities_root.get_child_count()
	var mem_back: int = OS.get_static_memory_usage()
	print("ARCH19_NODES_MEM | nodes_home=%d away=%d back=%d | mem_home=%d away=%d back=%d" % [nodes_home, nodes_away, nodes_back, mem_home, mem_away, mem_back])

	_assert_eq("ARCH19_terrain_neg_invariant", int(c.get_terrain_at(Vector2i(-1, -1))), t_neg_b)
	_assert_eq("ARCH19_terrain_org_invariant", int(c.get_terrain_at(Vector2i(0, 0))), t_org_b)
	_assert_eq("ARCH19_terrain_seam_invariant", int(c.get_terrain_at(Vector2i(cs - 1, cs))), t_seam_b)
	_assert_eq("ARCH19_harvested_amt_preserved_after_cache_invalidation", int(c.resource_nodes[target_rid]["amount"]), amt_after)
	_assert_eq("ARCH19_bridge_id_preserved", int(c.bridges[br_cell]["id"]), 999)
	_assert_eq("ARCH19_landmark_id_preserved", str(c.first_village_info.get("id", "")), lm_id_0)
	_assert_true("ARCH19_nodes_bounded_on_return", nodes_back <= nodes_home + 4, "home=%d back=%d" % [nodes_home, nodes_back])

	c.queue_free()
	await get_tree().process_frame


func _resource_node_at(ctrl: Node, cell: Vector2i) -> Dictionary:
	var occ := int(ctrl.occupancy.get(cell, 0))
	if occ < 0 and ctrl.resource_nodes.has(-occ):
		return ctrl.resource_nodes[-occ]
	return {}


func _find_generated_node(ctrl: Node, min_amount: int, skip_cells: Dictionary = {}) -> int:
	for rid_v in ctrl.resource_nodes.keys():
		var rn: Dictionary = ctrl.resource_nodes[rid_v]
		if bool(rn.get("regrown", false)) or bool(rn.get("snapshot_starter", false)):
			continue
		if int(rn.get("amount", 0)) < min_amount:
			continue
		if skip_cells.has(rn["cell"]):
			continue
		return int(rid_v)
	return -1


func _find_chunk_node(ctrl: Node, cpos: Vector2i, min_amount: int, skip_cells: Dictionary = {}) -> int:
	if not ctrl.chunk_resource_ids.has(cpos):
		return -1
	for rid_v in ctrl.chunk_resource_ids[cpos]:
		var rid := int(rid_v)
		if not ctrl.resource_nodes.has(rid):
			continue
		var rn: Dictionary = ctrl.resource_nodes[rid]
		if int(rn.get("amount", 0)) < min_amount:
			continue
		if skip_cells.has(rn["cell"]):
			continue
		return rid
	return -1


func _save_with_resource_deltas(ctrl: Node) -> Dictionary:
	var save: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	_assert_true("ARCH16_save_has_resource_deltas", save.has("resource_deltas"), "keys=%d" % save.size())
	return save


func _load_saved_ctrl(packed: PackedScene, save: Dictionary) -> Node:
	return _make_empty_ctrl(packed, save)


func _stream_state_json(ctrl: Node, stream_name: String) -> String:
	var exported: Dictionary = ctrl.rng_streams.export_state()
	var streams: Dictionary = exported.get("streams", {})
	return JSON.stringify(streams.get(stream_name, {}))


func _regrown_signatures(ctrl: Node) -> Array[String]:
	var out: Array[String] = []
	for rid_v in ctrl.resource_nodes.keys():
		var rn: Dictionary = ctrl.resource_nodes[rid_v]
		if not bool(rn.get("regrown", false)):
			continue
		var cell: Vector2i = rn["cell"]
		out.append("%d,%d:%s:%d" % [cell.x, cell.y, str(rn["type"]), int(rn["amount"])])
	out.sort()
	return out


func _regrown_cell_set(ctrl: Node) -> Dictionary:
	var out: Dictionary = {}
	for rid_v in ctrl.resource_nodes.keys():
		var rn: Dictionary = ctrl.resource_nodes[rid_v]
		if bool(rn.get("regrown", false)):
			out["%d,%d" % [(rn["cell"] as Vector2i).x, (rn["cell"] as Vector2i).y]] = true
	return out


func _run_resource_snapshot_tests(packed: PackedScene) -> void:
	# --- ARCH-16/19: harvest -> save -> load twice, plus tombstones, regrowth, delayed chunks, map RNG ---
	GameData.force_world_seed = 20261214
	var c: Node = _make_empty_ctrl(packed)
	GameData.force_world_seed = -1
	var total_nodes: int = c.resource_nodes.size()
	var rid: int = _find_generated_node(c, 20)
	_assert_true("ARCH16_has_generated_node", rid != -1, "nodes=%d" % total_nodes)
	if rid == -1:
		c.queue_free()
		await get_tree().process_frame
		return

	var cell: Vector2i = c.resource_nodes[rid]["cell"]
	var rtype: String = str(c.resource_nodes[rid]["type"])
	var base_amount: int = int(c.resource_nodes[rid]["amount"])
	var starter_cell := Vector2i(999999, 999999)
	var starter_type := ""
	var starter_amount := 0
	for rid_v in c.resource_nodes.keys():
		var rn: Dictionary = c.resource_nodes[rid_v]
		if bool(rn.get("snapshot_starter", false)):
			starter_cell = rn["cell"]
			starter_type = str(rn["type"])
			starter_amount = int(rn["amount"])
			break
	_assert_true("ARCH16_has_starter_node", starter_type != "", "cell=%s" % str(starter_cell))

	c.harvest_resource_node(rid, 3)
	var expected_partial := base_amount - 3
	var save_partial := _save_with_resource_deltas(c)
	var deltas: Dictionary = (save_partial["resource_deltas"] as Dictionary).get("deltas", {})
	_assert_true("ARCH16_snapshot_is_sparse", deltas.size() * 2 < total_nodes, "deltas=%d nodes=%d" % [deltas.size(), total_nodes])
	var harvest_key := "%d,%d" % [cell.x, cell.y]
	_assert_eq("ARCH16_snapshot_partial_amount", int((deltas.get(harvest_key, {}) as Dictionary).get("a", -1)), expected_partial)
	var starter_key := "%d,%d" % [starter_cell.x, starter_cell.y]
	_assert_true("ARCH16_snapshot_keeps_starter", deltas.has(starter_key), starter_key)
	c.queue_free()
	await get_tree().process_frame

	var r1: Node = _load_saved_ctrl(packed, save_partial)
	var n1: Dictionary = _resource_node_at(r1, cell)
	_assert_eq("ARCH16_partial_reload1_type", str(n1.get("type", "")), rtype)
	_assert_eq("ARCH16_partial_reload1_amount", int(n1.get("amount", -1)), expected_partial)
	var st1: Dictionary = _resource_node_at(r1, starter_cell)
	_assert_eq("ARCH16_starter_reload1_type", str(st1.get("type", "")), starter_type)
	_assert_eq("ARCH16_starter_reload1_amount", int(st1.get("amount", -1)), starter_amount)
	var save_partial_2 := _save_with_resource_deltas(r1)
	r1.queue_free()
	await get_tree().process_frame

	var r2: Node = _load_saved_ctrl(packed, save_partial_2)
	_assert_eq("ARCH16_partial_reload2_amount", int(_resource_node_at(r2, cell).get("amount", -1)), expected_partial)
	var rid2: int = _find_generated_node(r2, 5, {cell: true})
	_assert_true("ARCH16_has_second_node", rid2 != -1)
	var cell2 := Vector2i(999999, 999999)
	if rid2 != -1:
		cell2 = r2.resource_nodes[rid2]["cell"]
		r2.harvest_resource_node(rid2, 9999)
	_assert_true("ARCH16_full_harvest_removes_node", _resource_node_at(r2, cell2).is_empty(), str(cell2))
	var save_full := _save_with_resource_deltas(r2)
	r2.queue_free()
	await get_tree().process_frame

	var r3: Node = _load_saved_ctrl(packed, save_full)
	_assert_eq("ARCH16_partial_survives_full_save", int(_resource_node_at(r3, cell).get("amount", -1)), expected_partial)
	_assert_true("ARCH16_tombstone_reload1", _resource_node_at(r3, cell2).is_empty(), str(cell2))
	_assert_eq("ARCH16_tombstone_occupancy_clear", int(r3.occupancy.get(cell2, 0)), 0)
	var save_full_2 := _save_with_resource_deltas(r3)
	r3.queue_free()
	await get_tree().process_frame

	var r4: Node = _load_saved_ctrl(packed, save_full_2)
	_assert_eq("ARCH16_partial_reload3_amount", int(_resource_node_at(r4, cell).get("amount", -1)), expected_partial)
	_assert_true("ARCH16_tombstone_reload2", _resource_node_at(r4, cell2).is_empty(), str(cell2))

	# Natural regrowth consumes only the map stream and survives repeated save/load.
	var weather_before := _stream_state_json(r4, "weather")
	var pets_before := _stream_state_json(r4, "pets")
	var map_before := _stream_state_json(r4, "map")
	var added := 0
	for _i in range(6):
		var count_before: int = r4.resource_nodes.size()
		r4._respawn_wild_resources(6)
		added += r4.resource_nodes.size() - count_before
		if added >= 3:
			break
	_assert_true("ARCH16_regrowth_added_nodes", added >= 1, "added=%d" % added)
	_assert_eq("ARCH16_regrowth_keeps_weather_stream",
		_stream_state_json(r4, "weather"), weather_before)
	_assert_eq("ARCH16_regrowth_keeps_pets_stream", _stream_state_json(r4, "pets"), pets_before)
	_assert_true("ARCH16_regrowth_uses_map_stream", _stream_state_json(r4, "map") != map_before)
	var regrown_at_save := _regrown_signatures(r4)
	_assert_true("ARCH16_regrowth_signatures", regrown_at_save.size() >= 1,
		"count=%d" % regrown_at_save.size())
	var save_regrow := _save_with_resource_deltas(r4)
	var map_at_save := _stream_state_json(r4, "map")
	var regrown_before_extra := _regrown_cell_set(r4)
	for _i in range(3):
		r4._respawn_wild_resources(6)
	var extra_on_live := _regrown_signatures(r4)
	var extra_on_live_only: Array[String] = []
	for sig in extra_on_live:
		var parts: PackedStringArray = sig.split(":")
		if not regrown_before_extra.has(parts[0]):
			extra_on_live_only.append(sig)
	var map_after_extra_live := _stream_state_json(r4, "map")
	r4.queue_free()
	await get_tree().process_frame

	var r5: Node = _load_saved_ctrl(packed, save_regrow)
	_assert_eq("ARCH16_map_stream_restored", _stream_state_json(r5, "map"), map_at_save)
	_assert_eq("ARCH16_regrown_nodes_reload1", _regrown_signatures(r5), regrown_at_save)
	var regrown_before_extra_load := _regrown_cell_set(r5)
	for _i in range(3):
		r5._respawn_wild_resources(6)
	var extra_on_load := _regrown_signatures(r5)
	var extra_on_load_only: Array[String] = []
	for sig in extra_on_load:
		var parts: PackedStringArray = sig.split(":")
		if not regrown_before_extra_load.has(parts[0]):
			extra_on_load_only.append(sig)
	_assert_eq("ARCH16_map_respawn_replay_matches", extra_on_load_only, extra_on_live_only)
	_assert_eq("ARCH16_map_stream_after_replay", _stream_state_json(r5, "map"), map_after_extra_live)
	var regrown_after_extra := _regrown_signatures(r5)
	var save_regrow_2 := _save_with_resource_deltas(r5)
	r5.queue_free()
	await get_tree().process_frame

	var r5b: Node = _load_saved_ctrl(packed, save_regrow_2)
	_assert_eq("ARCH16_regrown_nodes_reload2", _regrown_signatures(r5b), regrown_after_extra)
	r5b.queue_free()
	await get_tree().process_frame

	# A save from another world or a newer snapshot version must not carve holes.
	GameData.force_world_seed = 20261214
	var c_x: Node = _make_empty_ctrl(packed)
	GameData.force_world_seed = -1
	var base_at_cell: int = int(_resource_node_at(c_x, cell).get("amount", -1))
	_assert_eq("ARCH16_cross_base_before_restore", base_at_cell, base_amount)
	var mismatched: Dictionary = (save_full_2["resource_deltas"] as Dictionary).duplicate(true)
	mismatched["world_seed"] = int(mismatched["world_seed"]) + 1
	ResourceSnapshot.restore(c_x, mismatched)
	base_at_cell = int(_resource_node_at(c_x, cell).get("amount", -1))
	_assert_eq("ARCH16_cross_world_ignored", base_at_cell, base_amount)
	var pending_cross: Dictionary = c_x.get_meta(ResourceSnapshot.META_PENDING, {})
	_assert_eq("ARCH16_cross_world_no_pending", pending_cross.size(), 0)
	var future: Dictionary = (save_full_2["resource_deltas"] as Dictionary).duplicate(true)
	future["version"] = ResourceSnapshot.DELTA_VERSION + 1
	ResourceSnapshot.restore(c_x, future)
	base_at_cell = int(_resource_node_at(c_x, cell).get("amount", -1))
	_assert_eq("ARCH16_future_version_ignored", base_at_cell, base_amount)
	var pending_future: Dictionary = c_x.get_meta(ResourceSnapshot.META_PENDING, {})
	_assert_eq("ARCH16_future_version_no_pending", pending_future.size(), 0)
	c_x.queue_free()
	await get_tree().process_frame

	# Deltas for chunks that are not generated yet must survive two loads and apply on generation.
	GameData.force_world_seed = 20261214
	var c2: Node = _make_empty_ctrl(packed)
	GameData.force_world_seed = -1
	var far_cp := Vector2i(9999, 9999)
	var far_rid := -1
	for cp_v in [Vector2i(4, 4), Vector2i(4, 3), Vector2i(3, 4), Vector2i(5, 4)]:
		var cp: Vector2i = cp_v
		c2._generate_chunk(cp, true)
		far_rid = _find_chunk_node(c2, cp, 10)
		if far_rid != -1:
			far_cp = cp
			break
	_assert_true("ARCH19_delayed_far_node", far_rid != -1, str(far_cp))
	if far_rid != -1:
		var far_cell: Vector2i = c2.resource_nodes[far_rid]["cell"]
		var far_type: String = str(c2.resource_nodes[far_rid]["type"])
		var far_partial: int = int(c2.resource_nodes[far_rid]["amount"]) - 4
		c2.harvest_resource_node(far_rid, 4)
		var far_skip: Dictionary = {far_cell: true}
		var far_rid2: int = _find_chunk_node(c2, far_cp, 1, far_skip)
		var far_cell2 := Vector2i(999999, 999999)
		if far_rid2 != -1:
			far_cell2 = c2.resource_nodes[far_rid2]["cell"]
			c2.harvest_resource_node(far_rid2, 9999)
		_assert_true("ARCH19_delayed_far_tombstone_node", far_rid2 != -1, str(far_cell2))
		var save_delay := _save_with_resource_deltas(c2)
		c2.queue_free()
		await get_tree().process_frame

		var r6: Node = _load_saved_ctrl(packed, save_delay)
		_assert_true("ARCH19_delayed_chunk_absent", not r6.chunks.has(far_cp), str(far_cp))
		var pending6: Dictionary = r6.get_meta(ResourceSnapshot.META_PENDING, {})
		_assert_true("ARCH19_delayed_pending_after_load", pending6.size() >= 1,
			"pending=%d" % pending6.size())
		var save_delay_2 := _save_with_resource_deltas(r6)
		r6.queue_free()
		await get_tree().process_frame

		var r7: Node = _load_saved_ctrl(packed, save_delay_2)
		_assert_true("ARCH19_delayed_chunk_absent_again", not r7.chunks.has(far_cp), str(far_cp))
		var pending7: Dictionary = r7.get_meta(ResourceSnapshot.META_PENDING, {})
		_assert_true("ARCH19_delayed_pending_survives_save", pending7.size() >= 1,
			"pending=%d" % pending7.size())
		r7._generate_chunk(far_cp, true)
		var far_node: Dictionary = _resource_node_at(r7, far_cell)
		_assert_eq("ARCH19_delayed_partial_type", str(far_node.get("type", "")), far_type)
		_assert_eq("ARCH19_delayed_partial_amount", int(far_node.get("amount", -1)), far_partial)
		_assert_true("ARCH19_delayed_tombstone_applied",
			_resource_node_at(r7, far_cell2).is_empty(), str(far_cell2))
		var pending7_after: Dictionary = r7.get_meta(ResourceSnapshot.META_PENDING, {})
		_assert_eq("ARCH19_delayed_pending_drained", pending7_after.size(), 0)
		r7.queue_free()
		await get_tree().process_frame


func _run_arch22_exploration_history_tests(packed: PackedScene) -> void:
	# 1. Headless ExplorationApi & HistoryApi unit checks
	var hist := HistoryApi.make_default_state()
	_assert_eq("ARCH22_hist_add_1", HistoryApi.record_discovery(hist, "landmark", "lm_1", 1, "发现遗迹"), true)
	_assert_eq("ARCH22_hist_dup_rejected", HistoryApi.record_discovery(hist, "landmark", "lm_1", 2, "重复发现"), false)
	_assert_eq("ARCH22_hist_count_1", HistoryApi.get_entries_snapshot(hist).size(), 1)

	# 2. Scene test: Save #1 before branch choice -> Save #2 after discovery & before claim -> Claim after full warehouse -> Donate & Reload
	var c1: Node = _make_empty_ctrl(packed)
	c1.time_scale = 0.0
	c1.resources["food"] = 100
	c1.resources["water"] = 100
	c1.resources["wood"] = 100
	var mine_cell := Vector2i(2, -4)
	var mine_lm_id: String = Landmarks.make_landmark_id(c1._cell_to_chunk(mine_cell), mine_cell)
	c1._register_landmark({"id": mine_lm_id, "type": "mine_shaft", "cell": mine_cell, "discovered": true})
	c1.resolve_landmark_action(mine_lm_id, "survey")

	# Launch expedition (uses stable resident_ids) and enter cave before branching
	var exp_def: Dictionary = GameData.EXPEDITIONS[0]
	c1._launch_expedition(exp_def)
	_assert_true("ARCH22_exp_has_resident_ids", not (c1.active_expedition.get("resident_ids", []) as Array).is_empty())
	var cave_start: Dictionary = c1.start_cave_run(mine_lm_id)
	_assert_eq("ARCH22_cave_start_ok", bool(cave_start.get("ok", false)), true)

	# Save #1 (before branch choice)
	var save_pre_branch: Dictionary = JSON.parse_string(JSON.stringify(c1._build_save_dict())) as Dictionary
	c1.queue_free()
	await get_tree().process_frame

	var c2: Node = _make_empty_ctrl(packed, save_pre_branch)
	c2.time_scale = 0.0
	_assert_true("ARCH22_reload1_exp_active", not c2.active_expedition.is_empty())
	_assert_eq("ARCH22_reload1_cave_at_entrance", str((c2.cave_state.get("active_run", {}) as Dictionary).get("current_node", "")), "entrance")

	# Step cave branches to crystal_chamber ("cluster": 1) -> retreat/safe return -> pending_claim; also try re-entering same site
	_assert_eq("ARCH22_step_shallow", bool(c2.step_cave_run("shallow_mine")["ok"]), true)
	_assert_eq("ARCH22_step_crystal", bool(c2.step_cave_run("crystal_chamber")["ok"]), true)
	_assert_eq("ARCH22_ret_shallow", bool(c2.step_cave_run("shallow_mine")["ok"]), true)
	_assert_eq("ARCH22_ret_entrance", bool(c2.step_cave_run("entrance")["ok"]), true)
	_assert_eq("ARCH22_repeat_cave_while_pending_blocked", bool(c2.start_cave_run(mine_lm_id)["ok"]), false)
	_assert_eq("ARCH22_repeat_landmark_blocked", bool(c2.resolve_landmark_action(mine_lm_id, "survey")["ok"]), false)

	# Complete ongoing expedition cleanly
	c2._tick_expedition(999.0)
	_assert_true("ARCH22_exp_completed_cleared", c2.active_expedition.is_empty())

	# Save #2 (discovered, pending_claim, before claiming)
	var save_pre_claim: Dictionary = JSON.parse_string(JSON.stringify(c2._build_save_dict())) as Dictionary
	c2.queue_free()
	await get_tree().process_frame

	# Reload #2: Full warehouse claim fails -> free space -> claim succeeds
	var c3: Node = _make_empty_ctrl(packed, save_pre_claim)
	c3.time_scale = 0.0
	c3.resources["ore"] = c3.resource_cap
	var claim_full: Dictionary = c3.claim_cave_pending()
	_assert_eq("ARCH22_claim_full_blocked", bool(claim_full.get("ok", true)), false)
	c3.resources["ore"] = 10
	var claim_ok: Dictionary = c3.claim_cave_pending()
	_assert_eq("ARCH22_claim_after_space_ok", bool(claim_ok.get("ok", false)), true)
	_assert_eq("ARCH22_claim_ore_13", int(c3.resources["ore"]), 13)

	# Donate discovered collectible ("cluster") & check history
	var don_res: Dictionary = c3.donate_collectible("cluster")
	_assert_eq("ARCH22_donate_cluster_ok", bool(don_res.get("ok", false)), true)
	var hist_cnt_pre: int = HistoryApi.get_entries_snapshot(c3.history_state).size()
	_assert_true("ARCH22_history_has_entries", hist_cnt_pre >= 3, "cnt=%d" % hist_cnt_pre)

	# Save #3 (post donation) & reload -> verify site, history, and rewards intact
	var save_post_don: Dictionary = JSON.parse_string(JSON.stringify(c3._build_save_dict())) as Dictionary
	c3.queue_free()
	await get_tree().process_frame

	var c4: Node = _make_empty_ctrl(packed, save_post_don)
	c4.time_scale = 0.0
	_assert_eq("ARCH22_reload3_landmark_surveyed", str(c4.get_landmark_info(mine_lm_id)["outcome"]), "surveyed")
	_assert_eq("ARCH22_reload3_ore_13", int(c4.resources["ore"]), 13)
	_assert_eq("ARCH22_reload3_cluster_exhibited", bool((c4.collection_state.get("donated", {}) as Dictionary).get("cluster", false)), true)
	_assert_eq("ARCH22_reload3_history_unchanged", HistoryApi.get_entries_snapshot(c4.history_state).size(), hist_cnt_pre)
	c4.queue_free()
	await get_tree().process_frame
