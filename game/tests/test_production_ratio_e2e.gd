# Usage: godot --path game res://tests/test_production_ratio_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies ARCH-17 production rules (windmill wheat -> flour, morale/tech/job multipliers,
# inspector total speed vs real timer, winter halt priority, missing input, demolition/rebuild,
# and full-warehouse material loss guard) without changing profession assignment rules.
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []

const ProductionApi = preload("res://modules/production/production_api.gd")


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


func _assert_approx(label: String, actual: float, expected: float, eps: float = 0.0005) -> void:
	if absf(actual - expected) <= eps:
		print("PASS | %s | actual=%.4f" % [label, actual])
	else:
		var msg := "FAIL | %s | actual=%.4f | expected=%.4f" % [label, actual, expected]
		print(msg)
		_failures.append(msg)


func _ready() -> void:
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	if SfxManager != null:
		SfxManager.set_muted(true)
		SfxManager.stop_all()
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


func _run_pure_recipe_tests() -> void:
	var b_wm := {"type": "windmill", "level": 1, "prod_timer": 5.0, "on_fire": false}
	var inv := {"food": 3, "flour": 0}
	var r_done: Dictionary = ProductionApi.tick_building_recipe(b_wm, 1.0, 0, {}, inv, 100)
	_assert_eq("ARCH17_rule_windmill_produced_3", int((r_done["produced"] as Dictionary).get("flour", 0)), 3)
	_assert_eq("ARCH17_rule_windmill_food_0", int(inv["food"]), 0)
	_assert_eq("ARCH17_rule_windmill_flour_3", int(inv["flour"]), 3)
	_assert_approx("ARCH17_rule_windmill_timer_reset", float(b_wm["prod_timer"]), 0.0)

	var b_short := {"type": "windmill", "level": 1, "prod_timer": 5.5, "on_fire": false}
	var inv_short := {"food": 2, "flour": 0}
	var r_short: Dictionary = ProductionApi.tick_building_recipe(b_short, 1.0, 0, {}, inv_short, 100)
	_assert_eq("ARCH17_rule_shortage_halted", str(r_short["halted_reason"]), "missing_input")
	_assert_eq("ARCH17_rule_shortage_food_2", int(inv_short["food"]), 2)
	_assert_eq("ARCH17_rule_shortage_flour_0", int(inv_short["flour"]), 0)
	_assert_approx("ARCH17_rule_shortage_timer_reset", float(b_short["prod_timer"]), 0.0)

	var b_full := {"type": "windmill", "level": 1, "prod_timer": 5.5, "on_fire": false}
	var inv_full := {"food": 10, "flour": 50}
	var r_full: Dictionary = ProductionApi.tick_building_recipe(b_full, 1.0, 0, {}, inv_full, 50)
	_assert_eq("ARCH17_rule_full_halted", str(r_full["halted_reason"]), "warehouse_full")
	_assert_eq("ARCH17_rule_full_food_kept", int(inv_full["food"]), 10)
	_assert_eq("ARCH17_rule_full_flour_kept", int(inv_full["flour"]), 50)
	_assert_eq("ARCH17_rule_full_xp_0", int(r_full["grant_worker_xp"]), 0)

	# Near-full warehouse: a 3-flour batch must not consume 3 food for 1 stored flour.
	var b_near := {"type": "windmill", "level": 1, "prod_timer": 5.5, "on_fire": false}
	var inv_near := {"food": 10, "flour": 49}
	var r_near: Dictionary = ProductionApi.tick_building_recipe(b_near, 1.0, 0, {}, inv_near, 50)
	_assert_eq("ARCH17_rule_near_full_halted", str(r_near["halted_reason"]), "warehouse_full")
	_assert_eq("ARCH17_rule_near_full_food_kept", int(inv_near["food"]), 10)
	_assert_eq("ARCH17_rule_near_full_flour_kept", int(inv_near["flour"]), 49)
	_assert_eq("ARCH17_rule_near_full_xp_0", int(r_near["grant_worker_xp"]), 0)

	# Total multiplier includes morale while the job multiplier stays separate.
	var total: float = ProductionApi.compute_effective_mult({"morale_mult": 1.1125})
	_assert_approx("ARCH17_rule_total_includes_morale", total, 1.1125)


func _run_scene_tests(packed: PackedScene) -> void:
	var c: Node = _make_ctrl(packed)
	c.morale = 75.0 # Welfare: 0.55 + 75 * 0.0075 == 1.1125
	c.noble_rank_index = 0
	c.resources["food"] = 10
	c.resources["flour"] = 0
	var wm_cell := Vector2i(3, 3)
	var wm_bid: int = c._spawn_building("windmill", wm_cell, true)
	_assert_true("ARCH17_scene_windmill_spawned", wm_bid > 0, "bid=%d" % wm_bid)

	var info: Dictionary = c.get_building_production_speed_info(wm_bid)
	_assert_approx("ARCH17_scene_job_mult_1", float(info["mult"]), 1.0)
	_assert_approx("ARCH17_scene_total_mult_morale", float(info["total_mult"]), 1.1125)
	c.buildings[wm_bid]["prod_timer"] = 0.0
	c._tick_buildings(1.0)
	_assert_approx("ARCH17_scene_timer_matches_total", float(c.buildings[wm_bid]["prod_timer"]), 1.1125)
	_assert_true("ARCH17_scene_windmill_status_shows_total", str(c.buildings[wm_bid]["status_note"]).contains("总产速×1.11"), str(c.buildings[wm_bid]["status_note"]))

	c.buildings[wm_bid]["prod_timer"] = 5.5
	c.resources["food"] = 10
	c.resources["flour"] = 0
	c._tick_buildings(1.0)
	_assert_eq("ARCH17_scene_batch_flour_3", int(c.resources["flour"]), 3)
	_assert_eq("ARCH17_scene_batch_food_7", int(c.resources["food"]), 7)

	c.resources["flour"] = int(c.resource_cap) - 1
	c.resources["food"] = 10
	c.buildings[wm_bid]["prod_timer"] = 5.5
	c._tick_buildings(1.0)
	_assert_eq("ARCH17_scene_near_full_flour_kept", int(c.resources["flour"]), int(c.resource_cap) - 1)
	_assert_eq("ARCH17_scene_near_full_food_kept", int(c.resources["food"]), 10)
	_assert_true("ARCH17_scene_near_full_note", str(c.buildings[wm_bid]["status_note"]).contains("仓库已满"), str(c.buildings[wm_bid]["status_note"]))

	c.resources["flour"] = 0
	c.resources["food"] = 2
	c.buildings[wm_bid]["prod_timer"] = 5.5
	c._tick_buildings(1.0)
	_assert_eq("ARCH17_scene_short_food_2", int(c.resources["food"]), 2)
	_assert_true("ARCH17_scene_short_note", str(c.buildings[wm_bid]["status_note"]).contains("等待原料"), str(c.buildings[wm_bid]["status_note"]))

	# Windmill is not a tracked profession job; it must keep running in winter.
	c.season_index = 3
	c.resources["flour"] = 0
	c.buildings[wm_bid]["prod_timer"] = 0.0
	c._tick_buildings(1.0)
	_assert_approx("ARCH17_scene_windmill_winter_runs", float(c.buildings[wm_bid]["prod_timer"]), 1.1125)

	# Farm display and real timer share the same total multiplier (morale + rank + policy).
	c.season_index = 0
	c.noble_rank_index = 1
	var agri: Dictionary = c.dispatch_choose_policy("test", "arch17_agri", "agriculture", "commit")
	_assert_eq("ARCH17_scene_agri_policy_ok", bool(agri["ok"]), true)
	var farm_bid: int = c._spawn_building("farm", Vector2i(-3, 3), true)
	c.set_farm_crop(farm_bid, "golden_wheat", true)
	c._sync_villager_jobs()
	c.buildings[farm_bid]["prod_timer"] = 0.0
	var farm_info: Dictionary = c.get_building_production_speed_info(farm_bid)
	c._refresh_inspector_worker_section(farm_bid, "farm")
	_assert_true("ARCH17_scene_farm_panel_total", str(c.insp_worker_line2.text).contains("总产速×%.2f" % float(farm_info["total_mult"])), str(c.insp_worker_line2.text))
	c._tick_buildings(1.0)
	_assert_approx("ARCH17_scene_farm_timer_matches_panel", float(c.buildings[farm_bid]["prod_timer"]), float(farm_info["total_mult"]))

	# Off-season crop speed drops to exactly 0.35x, and real progress matches the panel total.
	c.season_index = 2
	c.buildings[farm_bid]["prod_timer"] = 0.0
	var farm_off_info: Dictionary = c.get_building_production_speed_info(farm_bid)
	_assert_approx("ARCH17_scene_farm_offseason_total_035", float(farm_off_info["total_mult"]), float(farm_info["total_mult"]) * 0.35)
	c._tick_buildings(1.0)
	_assert_approx("ARCH17_scene_farm_offseason_timer_matches_panel", float(c.buildings[farm_bid]["prod_timer"]), float(farm_off_info["total_mult"]))

	# Winter still stops an unsuited crop even with an agriculture policy.
	c.season_index = 3
	c.buildings[farm_bid]["crop_id"] = "golden_wheat"
	c.buildings[farm_bid]["prod_timer"] = 2.0
	var farm_winter_info: Dictionary = c.get_building_production_speed_info(farm_bid)
	_assert_approx("ARCH17_scene_winter_farm_total_zero", float(farm_winter_info["total_mult"]), 0.0)
	c._tick_buildings(1.0)
	_assert_approx("ARCH17_scene_winter_farm_paused", float(c.buildings[farm_bid]["prod_timer"]), 2.0)
	_assert_true("ARCH17_scene_winter_farm_note", str(c.buildings[farm_bid]["status_note"]).contains("休眠冻停"), str(c.buildings[farm_bid]["status_note"]))

	# Demolish & rebuild on the same cell starts with a fresh timer.
	c._demolish_building(farm_bid)
	var farm_bid2: int = c._spawn_building("farm", Vector2i(-3, 3), true)
	_assert_true("ARCH17_scene_rebuild_new_bid", farm_bid2 > farm_bid, "old=%d new=%d" % [farm_bid, farm_bid2])
	_assert_approx("ARCH17_scene_rebuild_timer_zero", float(c.buildings[farm_bid2]["prod_timer"]), 0.0)

	# Save/reload keeps the windmill and does not grant a free batch on the first frame.
	c.resources["food"] = 12
	c.resources["flour"] = 4
	var snap: Dictionary = JSON.parse_string(JSON.stringify(c._build_save_dict())) as Dictionary
	c.queue_free()
	await get_tree().process_frame

	var c_rel: Node = _make_ctrl(packed, snap)
	var rel_wm: int = c_rel._find_building_by_cell_and_type(wm_cell, "windmill")
	_assert_true("ARCH17_reload_windmill_found", rel_wm != -1, "bid=%d" % rel_wm)
	c_rel._tick_buildings(0.05)
	_assert_eq("ARCH17_reload_first_frame_flour_4", int(c_rel.resources["flour"]), 4)
	_assert_eq("ARCH17_reload_first_frame_food_12", int(c_rel.resources["food"]), 12)
	c_rel.queue_free()
	await get_tree().process_frame


func _run_all() -> void:
	_run_pure_recipe_tests()
	var packed: PackedScene = load("res://scenes/main.tscn")
	await _run_scene_tests(packed)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	if SfxManager != null:
		SfxManager.stop_all()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_PRODUCTION_RATIO_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
