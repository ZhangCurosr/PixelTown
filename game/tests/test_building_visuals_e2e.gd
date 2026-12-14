# Usage: godot --path game res://tests/test_building_visuals_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 04-A through 04-D (12-slot path resolution and fallback, live upgrade swap,
# insufficient-resource non-swap, independent per-instance sprites, 4x3 grid before/after reload,
# foot-anchor alignment <= 1px, damage/repair, and near/mid/far zoom screenshots).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []
var _capture_dir: String = ""

const ContentRegistry = preload("res://content/content_registry.gd")
const PackLoader = preload("res://content/pack_loader.gd")
const IconsCatalog = preload("res://content/icons.gd")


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


func _foot_y_in_root(spr: Sprite2D) -> float:
	if spr == null or spr.texture == null:
		return 0.0
	var h: float = float(spr.texture.get_height())
	return (h * 0.5 + spr.offset.y) * spr.scale.y


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	# --- 04-A: Resolution, cache, non-upgraded fallback ---
	BuildingVisuals.clear_cache()
	var rows: Array[String] = ["house", "warehouse", "bakery", "market"]
	for bt in rows:
		for lv in [1, 2, 3]:
			var resolved: String = BuildingVisuals.resolve_sprite_path(bt, lv)
			var expected_suffix: String = ".png" if lv == 1 else ("_lv%d.png" % lv)
			_assert_true("04A_resolve_%s_lv%d" % [bt, lv], resolved.ends_with(expected_suffix) and ResourceLoader.exists(resolved), resolved)
			print("SLOT | %s | Lv.%d | %s" % [bt, lv, resolved])

	_assert_eq("04A_other_btype_returns_lv1", BuildingVisuals.resolve_sprite_path("farm", 3), "res://assets/sprites/bld_farm.png")
	_assert_eq("04A_non_target_campfire_lv3", BuildingVisuals.resolve_sprite_path("campfire", 3), "res://assets/sprites/bld_campfire.png")
	_assert_eq("04A_build_level_path_fmt", BuildingVisuals.build_level_path("res://assets/sprites/bld_house.png", 2), "res://assets/sprites/bld_house_lv2.png")

	# Fallback chain verification (lv3 missing -> lv2, both missing -> lv1, lv1 missing -> "")
	var only_lv1_lv2 := func(p: String) -> bool:
		return p == "res://assets/sprites/bld_house.png" or p == "res://assets/sprites/bld_house_lv2.png"
	_assert_eq("04A_fallback_lv3_to_lv2", BuildingVisuals.resolve_sprite_path("house", 3, only_lv1_lv2), "res://assets/sprites/bld_house_lv2.png")
	var only_lv1 := func(p: String) -> bool:
		return p == "res://assets/sprites/bld_house.png"
	_assert_eq("04A_fallback_lv3_to_lv1", BuildingVisuals.resolve_sprite_path("house", 3, only_lv1), "res://assets/sprites/bld_house.png")
	var none_exists := func(_p: String) -> bool:
		return false
	_assert_eq("04A_missing_lv1_returns_empty", BuildingVisuals.resolve_sprite_path("house", 2, none_exists), "")
	# Cache repeat hit check
	_assert_eq("04A_cached_hit_house_lv3", BuildingVisuals.resolve_sprite_path("house", 3), "res://assets/sprites/bld_house_lv3.png")

	# --- 04-C & 04-D: Live upgrade, insufficient funds, 4x3 lineup, foot offset, damage/repair, reload ---
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	for r_id in ctrl.resource_nodes.keys().duplicate():
		var rn: Dictionary = ctrl.resource_nodes[r_id]
		ctrl.occupancy.erase(rn["cell"])
		if is_instance_valid(rn["node"]):
			(rn["node"] as Node).queue_free()
	ctrl.resource_nodes.clear()
	for b_id in ctrl.buildings.keys().duplicate():
		var b: Dictionary = ctrl.buildings[b_id]
		ctrl.occupancy.erase(b["cell"])
		if is_instance_valid(b["node"]):
			(b["node"] as Node).queue_free()
		ctrl.buildings.erase(b_id)
		ctrl._index_building_remove(int(b_id), str(b["type"]))

	# Insufficient funds upgrade does not swap texture
	var h1_bid: int = ctrl._spawn_building("house", Vector2i(-4, -3), true, 1)
	var h1_tex_before: Texture2D = (ctrl.buildings[h1_bid]["sprite"] as Sprite2D).texture
	ctrl.resources["wood"] = 0
	ctrl.resources["stone"] = 0
	ctrl.resources["gold"] = 0
	ctrl.selected_building_id = h1_bid
	ctrl._upgrade_selected_building()
	_assert_eq("04C_no_funds_keeps_lv1", int(ctrl.buildings[h1_bid]["level"]), 1)
	_assert_eq("04C_no_funds_keeps_tex", (ctrl.buildings[h1_bid]["sprite"] as Sprite2D).texture, h1_tex_before)

	# Upgrade Lv1 -> Lv2 live without restart, keeping node/id/hp_bar
	ctrl.resources["wood"] = 200
	ctrl.resources["stone"] = 200
	ctrl.resources["gold"] = 200
	ctrl.resources["water"] = 200
	ctrl.resources["iron"] = 50
	ctrl._upgrade_selected_building()
	_assert_eq("04C_live_upgrade_lv2", int(ctrl.buildings[h1_bid]["level"]), 2)
	_assert_true("04C_live_upgrade_tex_changed", (ctrl.buildings[h1_bid]["sprite"] as Sprite2D).texture != h1_tex_before)

	# Remove test house and spawn clean 4x3 showcase grid (4 rows x 3 cols)
	ctrl.occupancy.erase(ctrl.buildings[h1_bid]["cell"])
	(ctrl.buildings[h1_bid]["node"] as Node).queue_free()
	ctrl.buildings.erase(h1_bid)
	ctrl._index_building_remove(h1_bid, "house")

	var grid_bids: Dictionary = {}
	for r_idx in range(rows.size()):
		var bt: String = rows[r_idx]
		var foot_lv1: float = 0.0
		for lv in [1, 2, 3]:
			var cell := Vector2i((lv - 2) * 2, (r_idx - 1) * 2)
			var bid: int = ctrl._spawn_building(bt, cell, true, lv)
			grid_bids["%s:%d" % [bt, lv]] = bid
			var b: Dictionary = ctrl.buildings[bid]
			var spr: Sprite2D = b["sprite"]
			var fy: float = _foot_y_in_root(spr)
			if lv == 1:
				foot_lv1 = fy
			else:
				_assert_true("04D_foot_offset_%s_lv%d" % [bt, lv], absf(fy - foot_lv1) <= 1.0, "diff=%.3fpx" % absf(fy - foot_lv1))

	# Verify independent Lv1 vs Lv3 textures on two houses
	var h_lv1_tex: Texture2D = (ctrl.buildings[grid_bids["house:1"]]["sprite"] as Sprite2D).texture
	var h_lv3_tex: Texture2D = (ctrl.buildings[grid_bids["house:3"]]["sprite"] as Sprite2D).texture
	_assert_true("04C_two_houses_independent_tex", h_lv1_tex != h_lv3_tex)

	# Damage & repair a Lv3 building
	var dmg_bid: int = grid_bids["bakery:3"]
	ctrl.damage_building(dmg_bid, 40.0)
	_assert_true("04D_damaged_hp_reduced", float(ctrl.buildings[dmg_bid]["hp"]) < float(ctrl.buildings[dmg_bid]["max_hp"]))
	ctrl.selected_building_id = dmg_bid
	ctrl._repair_selected_building()
	_assert_eq("04D_repaired_full_hp", float(ctrl.buildings[dmg_bid]["hp"]), float(ctrl.buildings[dmg_bid]["max_hp"]))
	ctrl._close_inspector()

	# Capture 4x3 screenshots at mid (1.0), near (1.45), far (0.65)
	if not _capture_dir.is_empty():
		ctrl.camera.position = ctrl._cell_to_world(Vector2i(0, 1))
		for zspec in [["mid", 1.0], ["near", 1.45], ["far", 0.65]]:
			ctrl.camera.zoom = Vector2(float(zspec[1]), float(zspec[1]))
			await get_tree().process_frame
			await get_tree().process_frame
			var img: Image = get_viewport().get_texture().get_image()
			if img != null:
				img.save_png(_capture_dir.path_join("04d_grid_%s.png" % str(zspec[0])))

	# Save & reload -> Lv3 stays Lv3 directly on load, capture after-reload 1.0x screenshot
	var save_04: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	ctrl.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = save_04
	GameData.pending_load_save = true
	var ctrl2: Node = packed.instantiate()
	add_child(ctrl2)
	ctrl2.time_scale = 0.0
	var reloaded_h3: int = ctrl2._find_building_by_cell_and_type(Vector2i(2, -2), "house")
	_assert_true("04C_reload_found_house_lv3", reloaded_h3 != -1)
	_assert_eq("04C_reload_house_lv3_level", int(ctrl2.buildings[reloaded_h3]["level"]), 3)
	_assert_eq("04C_reload_house_lv3_tex", (ctrl2.buildings[reloaded_h3]["sprite"] as Sprite2D).texture.resource_path, "res://assets/sprites/bld_house_lv3.png")

	if not _capture_dir.is_empty():
		ctrl2.camera.position = ctrl2._cell_to_world(Vector2i(0, 1))
		ctrl2.camera.zoom = Vector2(1.0, 1.0)
		await get_tree().process_frame
		await get_tree().process_frame
		var img_rel: Image = get_viewport().get_texture().get_image()
		if img_rel != null:
			img_rel.save_png(_capture_dir.path_join("04d_grid_reloaded.png"))

	ctrl2.queue_free()
	await get_tree().process_frame
	await _run_arch24_registry_tests(packed)
	await _run_arch29_pack_validation_tests()
	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	if _failures.is_empty():
		print("ALL_04_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)


func _run_arch24_registry_tests(packed: PackedScene) -> void:
	# 1. Built-in static catalog validates with 0 errors and keeps legacy building IDs intact
	var base: Dictionary = ContentRegistry.build_base_bundle()
	var base_val: Dictionary = ContentRegistry.validate_bundle(base)
	_assert_eq("ARCH24_builtin_catalog_ok", bool(base_val["ok"]), true)
	for legacy_id in ["campfire", "warehouse", "house", "farm", "windmill", "bakery"]:
		_assert_eq("ARCH24_legacy_id_kept_%s" % legacy_id, GameData.BUILDINGS.has(legacy_id), true)

	# 2. Fault injections: duplicate_id, missing_sprite, missing_recipe_ref, negative_duration (with file & field)
	var b_dup: Dictionary = base.duplicate(true)
	(b_dup["buildings"] as Array).append({"id": "house", "name": "重复小屋", "sprite": "res://assets/sprites/bld_house.png", "_source_file": "test_pack_dup.json"})
	var r_dup: Dictionary = ContentRegistry.validate_bundle(b_dup)
	_assert_eq("ARCH24_dup_rejected", bool(r_dup["ok"]), false)
	var dup_err: Dictionary = (r_dup["errors"] as Array)[0]
	_assert_eq("ARCH24_dup_code", str(dup_err["code"]), "duplicate_id")
	_assert_eq("ARCH24_dup_file", str(dup_err["file"]), "test_pack_dup.json")
	_assert_eq("ARCH24_dup_field", str(dup_err["field"]), "id")

	var b_spr: Dictionary = base.duplicate(true)
	(b_spr["buildings"] as Array).append({"id": "bad_bld", "name": "缺图建筑", "sprite": "res://assets/sprites/not_exist_999.png", "_source_file": "test_pack_spr.json"})
	var r_spr: Dictionary = ContentRegistry.validate_bundle(b_spr)
	_assert_eq("ARCH24_missing_sprite_rejected", bool(r_spr["ok"]), false)
	var spr_err: Dictionary = (r_spr["errors"] as Array)[0]
	_assert_eq("ARCH24_spr_code", str(spr_err["code"]), "missing_sprite")
	_assert_eq("ARCH24_spr_file", str(spr_err["file"]), "test_pack_spr.json")
	_assert_eq("ARCH24_spr_field", str(spr_err["field"]), "sprite")

	var b_rec: Dictionary = base.duplicate(true)
	(b_rec["recipes"] as Array).append({"id": "bad_rec", "building_id": "windmill", "inputs": {"ghost_grain": 2}, "output": "flour", "duration": 5.0, "_source_file": "test_pack_rec.json"})
	var r_rec: Dictionary = ContentRegistry.validate_bundle(b_rec)
	_assert_eq("ARCH24_broken_recipe_rejected", bool(r_rec["ok"]), false)
	var rec_err: Dictionary = (r_rec["errors"] as Array)[0]
	_assert_eq("ARCH24_rec_code", str(rec_err["code"]), "missing_recipe_ref")
	_assert_eq("ARCH24_rec_file", str(rec_err["file"]), "test_pack_rec.json")
	_assert_eq("ARCH24_rec_field", str(rec_err["field"]), "inputs.ghost_grain")

	var b_dur: Dictionary = base.duplicate(true)
	(b_dur["recipes"] as Array).append({"id": "bad_dur", "building_id": "windmill", "inputs": {"food": 2}, "output": "flour", "duration": -3.0, "_source_file": "test_pack_dur.json"})
	var r_dur: Dictionary = ContentRegistry.validate_bundle(b_dur)
	_assert_eq("ARCH24_neg_duration_rejected", bool(r_dur["ok"]), false)
	var dur_err: Dictionary = (r_dur["errors"] as Array)[0]
	_assert_eq("ARCH24_dur_code", str(dur_err["code"]), "negative_duration")
	_assert_eq("ARCH24_dur_file", str(dur_err["file"]), "test_pack_dur.json")
	_assert_eq("ARCH24_dur_field", str(dur_err["field"]), "duration")

	# 3. Register valid test-pack crop following existing rules -> display, plant, harvest, save/reload
	GameData.reset_custom_crops()
	var reg_res: Dictionary = GameData.register_crop_def({
		"id": "test_paddy_rice",
		"name": "测试水稻",
		"seasons": [0, 1],
		"season_label": "春·夏",
		"icon": "res://assets/sprites/icon_crop_wheat.png",
		"color": Color(0.92, 0.90, 0.35, 1.0),
		"food_mult": 1.10,
		"crop_yield": 3,
		"sell_gold": 6,
		"bonus_res": "",
		"bonus_amt": 0,
		"desc": "沿用既有作物规则的登记水稻。",
	}, "test_pack_rice.json")
	_assert_eq("ARCH24_register_crop_ok", bool(reg_res["ok"]), true)
	_assert_eq("ARCH24_crop_display_name", GameData.get_item_name("test_paddy_rice"), "测试水稻")
	_assert_true("ARCH24_crop_display_icon", GameData.get_item_icon("test_paddy_rice") != null)
	_assert_eq("ARCH24_shared_resource_name", GameData.get_resource_name("wood"), "木材")
	_assert_eq("ARCH24_static_name_table", IconsCatalog.get_resource_name("ale"), "麦酒")

	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c1: Node = packed.instantiate()
	add_child(c1)
	c1.time_scale = 0.0
	c1.season_index = 0
	var f_bid: int = c1._spawn_building("farm", Vector2i(3, 2), true)
	c1.set_farm_crop(f_bid, "test_paddy_rice", true)
	_assert_eq("ARCH24_crop_planted", str(c1.buildings[f_bid]["crop_id"]), "test_paddy_rice")
	c1.buildings[f_bid]["prod_timer"] = 5.95
	c1._tick_buildings(1.0)
	_assert_true("ARCH24_crop_harvested", int(c1.specialty_crops.get("test_paddy_rice", 0)) > 0, "yield=%d" % int(c1.specialty_crops.get("test_paddy_rice", 0)))
	var h_qty: int = int(c1.specialty_crops.get("test_paddy_rice", 0))

	var s24: Dictionary = JSON.parse_string(JSON.stringify(c1._build_save_dict())) as Dictionary
	c1.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = s24
	GameData.pending_load_save = true
	var c2: Node = packed.instantiate()
	add_child(c2)
	c2.time_scale = 0.0
	var rel_fbid: int = c2._find_building_by_cell_and_type(Vector2i(3, 2), "farm")
	_assert_eq("ARCH24_reload_farm_crop", str(c2.buildings[rel_fbid]["crop_id"]), "test_paddy_rice")
	_assert_eq("ARCH24_reload_crop_count", int(c2.specialty_crops.get("test_paddy_rice", 0)), h_qty)
	_assert_true("ARCH24_reload_legacy_campfire", not c2.get_buildings_of_type("campfire").is_empty())
	c2.queue_free()
	await get_tree().process_frame
	GameData.reset_custom_crops()


func _run_arch29_pack_validation_tests() -> void:
	var base_p: Dictionary = PackLoader.make_base_manifest()
	var valid_addon: Dictionary = {
		"id": "pack_tea",
		"version": 1,
		"compat_range": [7, 8],
		"dependencies": ["base"],
		"data": {
			"crops": [{
				"id": "test_cloud_tea",
				"name": "云雾茶",
				"seasons": [0],
				"food_mult": 1.1,
				"gold_price": 12,
				"icon": "res://assets/sprites/icon_crop_wheat.png",
				"desc": "数据包测试茶树",
			}],
		},
	}
	var ok_res: Dictionary = PackLoader.validate_pack_set([valid_addon, base_p])
	_assert_eq("ARCH29_valid_pack_set_ok", bool(ok_res["ok"]), true)
	_assert_eq("ARCH29_topo_order_base_first", str((ok_res["load_order"] as Array)[0]), "base")

	# Reject duplicate pack ID
	var dup_res: Dictionary = PackLoader.validate_pack_set([base_p, base_p.duplicate(true)])
	_assert_eq("ARCH29_dup_pack_rejected", bool(dup_res["ok"]), false)
	_assert_eq("ARCH29_dup_pack_code", str((dup_res["errors"] as Array)[0]["code"]), "duplicate_pack_id")

	# Reject missing dependency
	var miss_addon: Dictionary = valid_addon.duplicate(true)
	miss_addon["dependencies"] = ["nonexistent_dep"]
	var miss_res: Dictionary = PackLoader.validate_pack_set([base_p, miss_addon])
	_assert_eq("ARCH29_missing_dep_rejected", bool(miss_res["ok"]), false)
	_assert_eq("ARCH29_missing_dep_code", str((miss_res["errors"] as Array)[0]["code"]), "missing_dependency")

	# Reject cyclic dependency
	var cyc_a: Dictionary = {"id": "cyc_a", "version": 1, "compat_range": [7, 8], "dependencies": ["cyc_b"]}
	var cyc_b: Dictionary = {"id": "cyc_b", "version": 1, "compat_range": [7, 8], "dependencies": ["cyc_a"]}
	var cyc_res: Dictionary = PackLoader.validate_pack_set([base_p, cyc_a, cyc_b])
	_assert_eq("ARCH29_cycle_rejected", bool(cyc_res["ok"]), false)
	var cycle_msg := ""
	for e in cyc_res["errors"]:
		if str((e as Dictionary).get("code", "")) == "cyclic_dependency":
			cycle_msg = str((e as Dictionary).get("message", ""))
	_assert_eq("ARCH29_cycle_code", not cycle_msg.is_empty(), true)
	_assert_true("ARCH29_cycle_reports_full_ring", cycle_msg.contains("cyc_a -> cyc_b -> cyc_a"), cycle_msg)

	var cyc_self: Dictionary = {"id": "cyc_self", "version": 1, "compat_range": [7, 8], "dependencies": ["cyc_self"]}
	var self_res: Dictionary = PackLoader.validate_pack_set([base_p, cyc_self])
	var self_msg := ""
	for e in self_res["errors"]:
		if str((e as Dictionary).get("code", "")) == "cyclic_dependency":
			self_msg = str((e as Dictionary).get("message", ""))
	_assert_true("ARCH29_self_cycle_reports_ring", self_msg.contains("cyc_self -> cyc_self"), self_msg)

	# Duplicate content ID across two different packs must be rejected with file and field.
	var cross_a: Dictionary = valid_addon.duplicate(true)
	cross_a["id"] = "cross_a"
	cross_a["dependencies"] = ["base"]
	var cross_b: Dictionary = valid_addon.duplicate(true)
	cross_b["id"] = "cross_b"
	cross_b["dependencies"] = ["base"]
	var cross_res: Dictionary = PackLoader.validate_pack_set([base_p, cross_a, cross_b])
	_assert_eq("ARCH29_cross_pack_dup_rejected", bool(cross_res["ok"]), false)
	var cross_err: Dictionary = {}
	for e in cross_res["errors"]:
		if str((e as Dictionary).get("code", "")) == "duplicate_id":
			cross_err = e as Dictionary
	_assert_eq("ARCH29_cross_pack_dup_file", str(cross_err.get("file", "")), "cross_b")
	_assert_eq("ARCH29_cross_pack_dup_field", str(cross_err.get("field", "")), "id")

	# Reject missing asset path & reject executable script payload
	var bad_res_pack: Dictionary = valid_addon.duplicate(true)
	(bad_res_pack["data"]["crops"] as Array)[0]["icon"] = "res://assets/sprites/missing_pack_icon.png"
	var bad_res_chk: Dictionary = PackLoader.validate_pack_set([base_p, bad_res_pack])
	_assert_eq("ARCH29_bad_asset_rejected", bool(bad_res_chk["ok"]), false)

	var script_pack: Dictionary = valid_addon.duplicate(true)
	script_pack["scripts"] = ["res://evil.gd"]
	var scr_chk: Dictionary = PackLoader.validate_pack_set([base_p, script_pack])
	_assert_eq("ARCH29_script_pack_rejected", bool(scr_chk["ok"]), false)
	_assert_eq("ARCH29_script_pack_code", str((scr_chk["errors"] as Array)[0]["code"]), "script_execution_disabled")
