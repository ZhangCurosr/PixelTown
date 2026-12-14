# Usage: godot --path game res://tests/test_policy_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 09-A through 09-D (rank 1 unlock, 10-day/40-gold cooldown, legacy 1.0x mult,
# 02*08*09=1.265x farm mult, winter stop priority, rounded 115/125 caravan payout == preview, non-regressing research,
# project single-build & shortage/pause/reactivate without re-pay, 3-city identical-save comparison & screenshot).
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


func _assert_approx(label: String, actual: float, expected: float, eps: float = 0.001) -> void:
	if absf(actual - expected) <= eps:
		print("PASS | %s | actual=%.4f" % [label, actual])
	else:
		var msg := "FAIL | %s | actual=%.4f | expected=%.4f" % [label, actual, expected]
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

	# --- 09-A: Rank requirement, legacy default 1.0, Day 6 pick -> Day 15 blocked -> Day 16 cost 40 ---
	var ctrl: Node = _make_ctrl(packed)
	ctrl.noble_rank_index = 0
	_assert_eq("09A_rank0_blocked", bool(ctrl.choose_town_policy("agriculture")["ok"]), false)
	_assert_approx("09A_default_agri_1", ctrl.get_policy_prod_mult("farm"), 1.0)
	_assert_approx("09A_default_comm_1", ctrl.get_policy_commerce_mult(), 1.0)
	_assert_approx("09A_default_schol_1", ctrl.get_policy_scholarship_mult(), 1.0)

	ctrl.noble_rank_index = 1
	ctrl.total_days_survived = 6
	ctrl.resources["gold"] = 100
	var c6: Dictionary = ctrl.choose_town_policy("agriculture")
	_assert_eq("09A_day6_first_free_ok", bool(c6["ok"]), true)
	_assert_eq("09A_day6_first_free_gold100", int(ctrl.resources["gold"]), 100)

	# Day 15 (9 days elapsed) -> still 1 day short!
	ctrl.total_days_survived = 15
	var c15: Dictionary = ctrl.choose_town_policy("commerce")
	_assert_eq("09A_day15_blocked", bool(c15["ok"]), false)
	_assert_true("09A_day15_says_1_day_left", str(c15["reason"]).contains("1 天"), str(c15["reason"]))

	# Day 16 (10 days elapsed): gold=39 rejected, gold=40 succeeds; picking active route rejects without charging
	ctrl.total_days_survived = 16
	ctrl.resources["gold"] = 39
	_assert_eq("09A_day16_39gold_blocked", bool(ctrl.choose_town_policy("commerce")["ok"]), false)
	_assert_eq("09A_reselect_same_no_charge", bool(ctrl.choose_town_policy("agriculture")["ok"]), false)
	_assert_eq("09A_39gold_intact", int(ctrl.resources["gold"]), 39)
	ctrl.resources["gold"] = 40
	_assert_eq("09A_day16_40gold_switch_ok", bool(ctrl.choose_town_policy("commerce")["ok"]), true)
	_assert_eq("09A_40gold_deducted", int(ctrl.resources["gold"]), 0)

	# --- 09-C: UI confirm guard, shortage, double-build once, project suspend/restore without repay ---
	# Test UI modal confirm box close without switching
	ctrl.noble_rank_modal.open(1)
	ctrl.noble_rank_modal._pending_switch_route = "scholarship"
	ctrl.noble_rank_modal.close()
	_assert_eq("09C_close_confirm_keeps_commerce", str(ctrl.policy_state["route_id"]), "commerce")

	# Shortage check for project build
	ctrl.resources["wood"] = 29
	ctrl.resources["stone"] = 20
	ctrl.resources["blueprint"] = 1
	var short_p: Dictionary = TownPolicy.can_build_project(ctrl.policy_state, "commerce", ctrl.resources)
	_assert_eq("09C_wood29_project_disabled", bool(short_p["ok"]), false)
	_assert_true("09C_wood29_shows_shortage", str(short_p["reason"]).contains("1 木材"))

	# Build project twice rapidly -> builds once, upgrades commerce to 1.25x
	ctrl.resources["wood"] = 80
	ctrl.resources["stone"] = 60
	ctrl.resources["blueprint"] = 3
	var bp1: Dictionary = ctrl.build_policy_project("commerce")
	var bp2: Dictionary = ctrl.build_policy_project("commerce")
	_assert_eq("09C_build_project_first_ok", bool(bp1["ok"]), true)
	_assert_eq("09C_build_project_second_blocked", bool(bp2["ok"]), false)
	_assert_eq("09C_project_deducted_once_wood50", int(ctrl.resources["wood"]), 50)
	_assert_approx("09B_commerce_project_125", ctrl.get_policy_commerce_mult(), 1.25)

	# Capture policy UI modal screenshot showing Commerce active + built project + others
	ctrl.noble_rank_modal.open(1)
	await _capture("09d_policy_modal.png")
	ctrl.noble_rank_modal.close()

	# Switch away to agriculture on Day 26 -> commerce drops to 1.0x immediately, then switch back Day 36 -> 1.25x without repaying
	ctrl.total_days_survived = 26
	ctrl.resources["gold"] = 100
	_assert_eq("09C_switch_agri_ok", bool(ctrl.choose_town_policy("agriculture")["ok"]), true)
	_assert_approx("09C_commerce_paused_to_1", ctrl.get_policy_commerce_mult(), 1.0)
	ctrl.total_days_survived = 36
	_assert_eq("09C_switch_back_commerce_ok", bool(ctrl.choose_town_policy("commerce")["ok"]), true)
	_assert_approx("09C_commerce_project_restored_125", ctrl.get_policy_commerce_mult(), 1.25)
	_assert_eq("09D_no_second_project_fee_wood50", int(ctrl.resources["wood"]), 50)
	ctrl.queue_free()
	await get_tree().process_frame

	# --- 09-B Exact formula checks: 1.1 * 1.0 * 1.15 = 1.265, winter freeze priority, research preservation ---
	var c_mul: Node = _make_ctrl(packed)
	c_mul.noble_rank_index = 1
	c_mul.morale = 60.0 # morale work mult = 1.00
	var f_bid: int = c_mul._spawn_building("farm", Vector2i(-3, 2), true)
	var v_fd: Node2D = c_mul.villagers[0]
	v_fd.talent_id = ""
	v_fd.job_xp["farm"] = 5 # mastery 熟手 (+10% -> 1.10)
	_assert_eq("09B_assign_farm_v0", bool(c_mul.assign_villager_to_building(int(v_fd.resident_id), f_bid, true)["ok"]), true)
	c_mul.choose_town_policy("agriculture") # 1.15
	var f_info: Dictionary = c_mul.get_building_production_speed_info(f_bid)
	_assert_approx("09B_combined_11_1_115_eq_1265", float(f_info["mult"]), 1.265, 0.0005)

	# Winter dormant crop stays stopped even under agriculture policy
	c_mul.season_index = 3
	c_mul.buildings[f_bid]["crop_id"] = "golden_wheat"
	c_mul.buildings[f_bid]["prod_timer"] = 0.0
	c_mul._tick_buildings(2.0)
	_assert_approx("09B_winter_dormant_still_priority", float(c_mul.buildings[f_bid]["prod_timer"]), 0.0)
	c_mul.queue_free()
	await get_tree().process_frame

	# --- 09-D: Cloned isolated save 3-city comparison (same crop, same 100g order, same active research) ---
	var c_base: Node = _make_ctrl(packed)
	c_base.noble_rank_index = 1
	c_base.morale = 60.0
	c_base.season_index = 0
	c_base.resources["gold"] = 200
	c_base.resources["wood"] = 200
	c_base.resources["stone"] = 200
	c_base.resources["blueprint"] = 5
	c_base._spawn_building("farm", Vector2i(-3, 2), true)
	c_base._spawn_building("academy", Vector2i(3, -2), true)
	c_base.caravan_active = true
	c_base.caravan_orders.clear()
	c_base.caravan_orders.append({
		"id": 901,
		"title": "对照百金商单",
		"desc": "对照测试",
		"req": {"wood": 5},
		"reward_gold": 100,
		"reward_prestige": 10,
		"completed": false,
	})
	c_base.active_research = {"id": "tech_masonry", "elapsed": 5.0, "duration": 40.0}
	var base_save: Dictionary = JSON.parse_string(JSON.stringify(c_base._build_save_dict())) as Dictionary
	c_base.queue_free()
	await get_tree().process_frame

	# Verify legacy save with empty policy gives 1.0x across all 3
	var leg_save: Dictionary = JSON.parse_string(JSON.stringify(base_save)) as Dictionary
	(leg_save["extensions"] as Dictionary).erase("policy")
	var c_leg: Node = _make_ctrl(packed, leg_save)
	_assert_approx("09A_legacy_agri_1", c_leg.get_policy_prod_mult("farm"), 1.0)
	_assert_approx("09A_legacy_comm_1", c_leg.get_policy_commerce_mult(), 1.0)
	_assert_approx("09A_legacy_schol_1", c_leg.get_policy_scholarship_mult(), 1.0)
	c_leg.queue_free()
	await get_tree().process_frame

	var results: Dictionary = {}
	for route_k in ["baseline", "agriculture", "commerce", "scholarship"]:
		var ci: Node = _make_ctrl(packed, base_save)
		if route_k != "baseline":
			_assert_eq("09D_pick_%s" % route_k, bool(ci.choose_town_policy(route_k)["ok"]), true)
		var farm_bid: int = int(ci.get_buildings_of_type("farm")[0])
		ci.buildings[farm_bid]["prod_timer"] = 0.0
		ci.buildings[farm_bid]["crop_id"] = "golden_wheat"
		ci.buildings[farm_bid]["is_irrigated"] = false
		# Clear workers on farm so worker_mult == 1.0 for pure route comparison
		for v in ci.villagers:
			v.job_building_id = -1
		ci._tick_buildings(1.0)
		var real_farm_dt: float = float(ci.buildings[farm_bid]["prod_timer"])

		var gold_pre: int = int(ci.resources["gold"])
		_assert_eq("09D_caravan_%s" % route_k, ci.complete_caravan_order(901), true)
		var real_order_gold: int = int(ci.resources["gold"]) - gold_pre

		var res_pre: float = float(ci.active_research["elapsed"])
		ci._tick_research(1.0)
		var real_res_dt: float = float(ci.active_research["elapsed"]) - res_pre

		results[route_k] = {"farm_dt": real_farm_dt, "order_gold": real_order_gold, "res_dt": real_res_dt}
		print("POLICY_COMPARE | route=%-11s | real_farm_1s=%.4f | real_order_gold=%d | real_research_1s=%.4f" % [
			route_k, real_farm_dt, real_order_gold, real_res_dt
		])
		if route_k == "scholarship":
			# Switch away after research progress to verify no regression, plus reload with project built
			_assert_eq("09D_build_library", bool(ci.build_policy_project("scholarship")["ok"]), true)
			ci.total_days_survived += 10
			var pre_sw_elapsed: float = float(ci.active_research["elapsed"])
			_assert_eq("09B_switch_from_schol_ok", bool(ci.choose_town_policy("commerce")["ok"]), true)
			_assert_approx("09B_research_progress_preserved", float(ci.active_research["elapsed"]), pre_sw_elapsed)
			var rel_save: Dictionary = JSON.parse_string(JSON.stringify(ci._build_save_dict())) as Dictionary
			ci.queue_free()
			await get_tree().process_frame
			var ci_rel: Node = _make_ctrl(packed, rel_save)
			_assert_eq("09D_reload_library_built", TownPolicy.has_project_for_route(ci_rel.policy_state, "scholarship"), true)
			_assert_approx("09D_reload_comm_115", ci_rel.get_policy_commerce_mult(), 1.15)
			ci_rel.queue_free()
			await get_tree().process_frame
		else:
			ci.queue_free()
			await get_tree().process_frame

	# Cross-verify only the designated metric changes in each route
	var b_m: Dictionary = results["baseline"]
	var a_m: Dictionary = results["agriculture"]
	var c_m: Dictionary = results["commerce"]
	var s_m: Dictionary = results["scholarship"]
	_assert_approx("09D_agri_farm_115x", float(a_m["farm_dt"]) / float(b_m["farm_dt"]), 1.15, 0.002)
	_assert_eq("09D_agri_order_unchanged_100", int(a_m["order_gold"]), 100)
	_assert_approx("09D_agri_research_unchanged", float(a_m["res_dt"]), float(b_m["res_dt"]))

	_assert_approx("09D_comm_farm_unchanged", float(c_m["farm_dt"]), float(b_m["farm_dt"]))
	_assert_eq("09D_comm_order_115", int(c_m["order_gold"]), 115)
	_assert_approx("09D_comm_research_unchanged", float(c_m["res_dt"]), float(b_m["res_dt"]))

	_assert_approx("09D_schol_farm_unchanged", float(s_m["farm_dt"]), float(b_m["farm_dt"]))
	_assert_eq("09D_schol_order_unchanged_100", int(s_m["order_gold"]), 100)
	_assert_approx("09D_schol_research_115x", float(s_m["res_dt"]) / float(b_m["res_dt"]), 1.15, 0.002)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	if _failures.is_empty():
		print("ALL_09_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
