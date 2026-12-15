# Usage: godot --path game res://tests/test_policy_project_flow_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies ARCH-09 / 09-C policy project flow (30 wood + 20 stone + 1 blueprint paid once,
# real modal switch + build confirmation, cancel/reject leaves materials untouched, one save per
# success and zero on failure, 1.15 -> 1.25 -> 1.15 -> 1.25 route activation, farm speed restores
# immediately, and project state survives a full save/read-back with unknown extensions kept).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []

const PolicyApi = preload("res://modules/governance/policy_api.gd")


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


func _collect_buttons(node: Node, out: Array[Button]) -> void:
	if node is Button:
		out.append(node as Button)
	for child in node.get_children():
		_collect_buttons(child, out)


func _find_button_by_text(root: Node, text: String) -> Button:
	var buttons: Array[Button] = []
	_collect_buttons(root, buttons)
	for b in buttons:
		if str(b.text) == text:
			return b
	return null


func _find_button_by_prefix(root: Node, prefix: String) -> Button:
	var buttons: Array[Button] = []
	_collect_buttons(root, buttons)
	for b in buttons:
		if str(b.text).begins_with(prefix):
			return b
	return null


func _find_label_containing(root: Node, text: String) -> Label:
	if root is Label and str((root as Label).text).contains(text):
		return root as Label
	for child in root.get_children():
		var found: Label = _find_label_containing(child, text)
		if found != null:
			return found
	return null


func _run_pure_build_tests() -> void:
	var state: Dictionary = TownPolicy.make_default_state()
	var inv: Dictionary = {"wood": 30, "stone": 20, "blueprint": 1}
	var calls := {"count": 0}
	var debit := func(cost: Dictionary) -> bool:
		calls["count"] = int(calls["count"]) + 1
		for k in cost.keys():
			if int(inv.get(k, 0)) < int(cost[k]):
				return false
		for k in cost.keys():
			inv[k] = int(inv.get(k, 0)) - int(cost[k])
		return true

	var r_no_route: Dictionary = PolicyApi.build(state, "agriculture", inv, debit)
	_assert_eq("09C_rule_no_route_blocked", bool(r_no_route["ok"]), false)
	_assert_eq("09C_rule_no_route_debit_0", int(calls["count"]), 0)
	_assert_eq("09C_rule_no_route_wood_30", int(inv["wood"]), 30)

	var r_pick: Dictionary = PolicyApi.choose(state, "agriculture", 1, 2, 0, debit)
	_assert_eq("09C_rule_free_pick_ok", bool(r_pick["ok"]), true)
	_assert_eq("09C_rule_free_pick_debit_0", int(calls["count"]), 0)
	_assert_eq("09C_rule_free_pick_day", int(state["chosen_day"]), 2)

	inv["wood"] = 29
	var r_short: Dictionary = PolicyApi.build(state, "agriculture", inv, debit)
	_assert_eq("09C_rule_short_blocked", bool(r_short["ok"]), false)
	_assert_true("09C_rule_short_reason", str(r_short["reason"]).contains("1 木材"), str(r_short["reason"]))
	_assert_eq("09C_rule_short_debit_0", int(calls["count"]), 0)
	_assert_eq("09C_rule_short_wood_29", int(inv["wood"]), 29)
	_assert_eq("09C_rule_short_stone_20", int(inv["stone"]), 20)
	_assert_eq("09C_rule_short_blueprint_1", int(inv["blueprint"]), 1)

	inv["wood"] = 30
	var r_build: Dictionary = PolicyApi.build(state, "agriculture", inv, debit)
	_assert_eq("09C_rule_build_ok", bool(r_build["ok"]), true)
	_assert_eq("09C_rule_build_debit_1", int(calls["count"]), 1)
	_assert_eq("09C_rule_build_wood_0", int(inv["wood"]), 0)
	_assert_eq("09C_rule_build_stone_0", int(inv["stone"]), 0)
	_assert_eq("09C_rule_build_blueprint_0", int(inv["blueprint"]), 0)
	_assert_eq("09C_rule_project_once", (state["projects"] as Array).size(), 1)
	_assert_approx("09C_rule_project_mult_125", TownPolicy.get_route_multiplier(state, "agriculture"), 1.25)

	var r_repeat: Dictionary = PolicyApi.build(state, "agriculture", inv, debit)
	_assert_eq("09C_rule_repeat_blocked", bool(r_repeat["ok"]), false)
	_assert_eq("09C_rule_repeat_debit_still_1", int(calls["count"]), 1)
	_assert_eq("09C_rule_repeat_wood_still_0", int(inv["wood"]), 0)

	var exts: Dictionary = PolicyApi.save_to_extensions(state, {"unknown": {"value": 123}})
	var rt: Dictionary = JSON.parse_string(JSON.stringify(exts)) as Dictionary
	var loaded: Dictionary = PolicyApi.load_from_extensions(rt)
	_assert_eq("09C_rule_roundtrip_route", str(loaded["route_id"]), "agriculture")
	_assert_eq("09C_rule_roundtrip_project", loaded["projects"], ["seed_vault"])
	_assert_approx("09C_rule_roundtrip_mult_125", TownPolicy.get_route_multiplier(loaded, "agriculture"), 1.25)
	_assert_eq("09C_rule_roundtrip_unknown_kept", int((rt["unknown"] as Dictionary)["value"]), 123)


func _run_scene_ui_tests(packed: PackedScene) -> void:
	var c: Node = _make_ctrl(packed)
	c.noble_rank_index = 1
	c.total_days_survived = 2
	c.morale = 60.0 # Welfare: 0.55 + 60 * 0.0075 == 1.0
	c.resources["gold"] = 40
	c.resources["wood"] = 30
	c.resources["stone"] = 20
	c.resources["blueprint"] = 1

	# Real panel switch: open the policy tab, stage the confirm, press the real button.
	c.noble_rank_modal.open(1)
	c.noble_rank_modal._pending_switch_route = "agriculture"
	c.noble_rank_modal.refresh()
	var switch_ok: Button = _find_button_by_text(c.noble_rank_modal.policy_confirm_panel, "确认切线")
	_assert_true("09C_ui_switch_confirm_found", switch_ok != null, "确认切线")
	c.last_save_result = {}
	if switch_ok != null:
		switch_ok.pressed.emit()
	await get_tree().process_frame
	_assert_eq("09C_ui_route_agriculture", str(c.policy_state["route_id"]), "agriculture")
	_assert_eq("09C_ui_switch_free_wood_30", int(c.resources["wood"]), 30)
	_assert_eq("09C_ui_switch_save_once", bool(c.last_save_result.get("ok", false)), true)
	_assert_true("09C_ui_summary_shows_route", str(c.noble_rank_modal.policy_summary_lbl.text).contains("当前路线"), str(c.noble_rank_modal.policy_summary_lbl.text))

	# Build button now only asks for confirmation; materials stay put until "确认兴建".
	var build_btn: Button = _find_button_by_prefix(c.noble_rank_modal.policy_columns_hb, "兴建工程")
	_assert_true("09C_ui_build_button_found", build_btn != null, "兴建工程")
	if build_btn != null:
		build_btn.pressed.emit()
	_assert_eq("09C_ui_build_stage_pending", str(c.noble_rank_modal._pending_build_route), "agriculture")
	_assert_true("09C_ui_build_confirm_visible", c.noble_rank_modal.policy_build_confirm_panel.visible)
	_assert_eq("09C_ui_build_stage_wood_30", int(c.resources["wood"]), 30)
	_assert_eq("09C_ui_build_stage_project_none", (c.policy_state["projects"] as Array).size(), 0)

	var cancel_btn: Button = _find_button_by_text(c.noble_rank_modal.policy_build_confirm_panel, "取消")
	if cancel_btn != null:
		cancel_btn.pressed.emit()
	_assert_eq("09C_ui_cancel_pending_cleared", str(c.noble_rank_modal._pending_build_route), "")
	_assert_eq("09C_ui_cancel_wood_30", int(c.resources["wood"]), 30)
	_assert_eq("09C_ui_cancel_project_none", (c.policy_state["projects"] as Array).size(), 0)
	_assert_eq("09C_ui_cancel_route_kept", str(c.policy_state["route_id"]), "agriculture")

	# Press build -> confirm twice rapidly: one project, one full material charge, one save/refresh.
	build_btn = _find_button_by_prefix(c.noble_rank_modal.policy_columns_hb, "兴建工程")
	if build_btn != null:
		build_btn.pressed.emit()
	var confirm_build: Button = _find_button_by_text(c.noble_rank_modal.policy_build_confirm_panel, "确认兴建")
	_assert_true("09C_ui_build_confirm_found", confirm_build != null, "确认兴建")
	c.last_save_result = {}
	var refresh_before: int = int(c.noble_rank_modal.refresh_count)
	if confirm_build != null:
		confirm_build.pressed.emit()
		confirm_build.pressed.emit()
	await get_tree().process_frame
	_assert_eq("09C_ui_project_one", (c.policy_state["projects"] as Array).size(), 1)
	_assert_true("09C_ui_project_seed_vault", (c.policy_state["projects"] as Array).has("seed_vault"))
	_assert_eq("09C_ui_build_wood_0", int(c.resources["wood"]), 0)
	_assert_eq("09C_ui_build_stone_0", int(c.resources["stone"]), 0)
	_assert_eq("09C_ui_build_blueprint_0", int(c.resources["blueprint"]), 0)
	_assert_eq("09C_ui_build_save_once", bool(c.last_save_result.get("ok", false)), true)
	_assert_eq("09C_ui_build_refresh_once", int(c.noble_rank_modal.refresh_count) - refresh_before, 1)
	_assert_approx("09C_ui_project_mult_125", c.get_policy_prod_mult("farm"), 1.25)
	_assert_true("09C_ui_project_state_text", _find_label_containing(c.noble_rank_modal.policy_columns_hb, "已建成（生效）") != null, "已建成（生效）")

	# Rejected calls: same route and repeat build must not notify or save.
	var event_before: Dictionary = c.noble_rank_modal.last_policy_event.duplicate(true)
	c.last_save_result = {}
	c.resources["wood"] = 30
	c.resources["stone"] = 20
	c.resources["blueprint"] = 1
	var r_same: Dictionary = c.choose_town_policy("agriculture")
	await get_tree().process_frame
	_assert_eq("09C_fail_same_route_blocked", bool(r_same["ok"]), false)
	_assert_true("09C_fail_same_route_no_save", c.last_save_result.is_empty(), str(c.last_save_result))
	_assert_eq("09C_fail_same_route_no_event", c.noble_rank_modal.last_policy_event, event_before)
	_assert_eq("09C_fail_same_route_wood_30", int(c.resources["wood"]), 30)

	c.last_save_result = {}
	var r_rebuild: Dictionary = c.build_policy_project("agriculture")
	await get_tree().process_frame
	_assert_eq("09C_fail_rebuild_blocked", bool(r_rebuild["ok"]), false)
	_assert_true("09C_fail_rebuild_no_save", c.last_save_result.is_empty(), str(c.last_save_result))
	_assert_eq("09C_fail_rebuild_wood_30", int(c.resources["wood"]), 30)
	_assert_eq("09C_fail_rebuild_project_one", (c.policy_state["projects"] as Array).size(), 1)

	# Farm speed at 1.25x, then switching to commerce immediately drops it back to 1.0x.
	var farm_bid: int = c._spawn_building("farm", Vector2i(-3, 3), true)
	c.season_index = 0
	c.set_farm_crop(farm_bid, "golden_wheat", true)
	c._sync_villager_jobs()
	c.buildings[farm_bid]["prod_timer"] = 0.0
	var farm_info: Dictionary = c.get_building_production_speed_info(farm_bid)
	_assert_approx("09C_farm_mult_125", float(farm_info["policy_mult"]), 1.25)
	c._tick_buildings(1.0)
	_assert_approx("09C_farm_timer_125", float(c.buildings[farm_bid]["prod_timer"]), float(farm_info["total_mult"]))

	c.total_days_survived = 12
	c.resources["gold"] = 40
	c.last_save_result = {}
	var r_switch: Dictionary = c.dispatch_choose_policy("ui", "09c_switch_commerce", "commerce", "commit")
	await get_tree().process_frame
	_assert_eq("09C_switch_commerce_ok", bool(r_switch["ok"]), true)
	_assert_eq("09C_switch_commerce_gold_0", int(c.resources["gold"]), 0)
	_assert_approx("09C_commerce_mult_115", c.get_policy_commerce_mult(), 1.15)
	_assert_approx("09C_agri_paused_1", c.get_policy_prod_mult("farm"), 1.0)
	c.buildings[farm_bid]["prod_timer"] = 0.0
	var farm_paused: Dictionary = c.get_building_production_speed_info(farm_bid)
	c._tick_buildings(1.0)
	_assert_approx("09C_farm_timer_immediate_1", float(c.buildings[farm_bid]["prod_timer"]), float(farm_paused["total_mult"]))
	c.noble_rank_modal.refresh()
	_assert_true("09C_panel_shows_suspended_project", _find_label_containing(c.noble_rank_modal.policy_columns_hb, "暂歇 · 已建工程") != null, "暂歇 · 已建工程")

	# Switch back after cooldown: project resumes without a second material charge.
	c.total_days_survived = 22
	c.resources["gold"] = 40
	var r_back: Dictionary = c.choose_town_policy("agriculture")
	_assert_eq("09C_switch_back_ok", bool(r_back["ok"]), true)
	_assert_eq("09C_switch_back_gold_0", int(c.resources["gold"]), 0)
	_assert_eq("09C_switch_back_no_material_charge", int(c.resources["wood"]), 30)
	_assert_approx("09C_project_resumed_125", c.get_policy_prod_mult("farm"), 1.25)

	# Full save/read-back: project, route, multiplier, unknown extension and panel text survive.
	c.save_extensions["unknown_mod"] = {"value": 456}
	var snap: Dictionary = JSON.parse_string(JSON.stringify(c._build_save_dict())) as Dictionary
	c.queue_free()
	await get_tree().process_frame

	var c_rel: Node = _make_ctrl(packed, snap)
	_assert_eq("09C_reload_route", str(c_rel.policy_state["route_id"]), "agriculture")
	_assert_true("09C_reload_project_kept", (c_rel.policy_state["projects"] as Array).has("seed_vault"))
	_assert_approx("09C_reload_mult_125", c_rel.get_policy_prod_mult("farm"), 1.25)
	_assert_eq("09C_reload_unknown_kept", int((c_rel.save_extensions["unknown_mod"] as Dictionary)["value"]), 456)
	c_rel.noble_rank_modal.open(1)
	await get_tree().process_frame
	_assert_true("09C_reload_summary_route", str(c_rel.noble_rank_modal.policy_summary_lbl.text).contains("当前路线"), str(c_rel.noble_rank_modal.policy_summary_lbl.text))
	_assert_true("09C_reload_label_mult_125", _find_label_containing(c_rel.noble_rank_modal.policy_columns_hb, "当前倍率：×1.25") != null, "当前倍率：×1.25")
	var built_btn: Button = _find_button_by_prefix(c_rel.noble_rank_modal.policy_columns_hb, "永久工程已建成")
	_assert_true("09C_reload_build_button_built", built_btn != null, "永久工程已建成")
	c_rel.queue_free()
	await get_tree().process_frame


func _run_all() -> void:
	_run_pure_build_tests()
	var packed: PackedScene = load("res://scenes/main.tscn")
	await _run_scene_ui_tests(packed)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	if SfxManager != null:
		SfxManager.stop_all()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_POLICY_PROJECT_FLOW_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
