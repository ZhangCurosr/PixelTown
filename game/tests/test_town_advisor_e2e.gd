# Usage: godot --headless --path game res://tests/test_town_advisor_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Exercises the "镇务" advisor through its real UI buttons on a real main scene:
# LLM-13 live-data branch advice (no build/payment, no invented report), LLM-14 draft + confirm
# and replay rejection, LLM-15 actual-plant solvable quest publication + duplicate/wrong-season/
# reward-short refusal, LLM-16 preview/cancel/confirm, stale-cell and session invalidation, and
# repeat-confirm rejection without extra spend.
# Does not: Use the network, overwrite player saves, or mutate assets before an explicit confirm.
extends Node

const TownAdvisor = preload("res://scripts/town_advisor.gd")

var _failures: Array[String] = []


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
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	call_deferred("_run_all")


func _find_free_cells(scene: Node, count: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var center: Vector2i = scene._world_to_cell(scene.get_town_center_pos())
	for radius in range(1, 7):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if maxi(absi(dx), absi(dy)) != radius:
					continue
				var c := center + Vector2i(dx, dy)
				if not scene.is_cell_unlocked(c):
					continue
				if scene.get_terrain_at(c) == 1:
					continue
				if scene.occupancy.has(c) or scene.landmark_cell_index.has(c):
					continue
				if not scene.surface_at(c).is_empty():
					continue
				if HaulRoute.find_route(scene, center, c).is_empty():
					continue
				out.append(c)
				if out.size() >= count:
					return out
	return out


func _find_option_index(option: OptionButton, metadata: String) -> int:
	for i in range(option.item_count):
		if str(option.get_item_metadata(i)) == metadata:
			return i
	return -1


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	GameData.force_world_seed = 20261214
	var scene: Node = packed.instantiate()
	add_child(scene)
	await get_tree().process_frame
	GameData.force_world_seed = -1
	scene.time_scale = 0.0
	(scene.event_state["pending"] as Array).clear()

	var tab := VBoxContainer.new()
	tab.size = Vector2(920, 620)
	add_child(tab)
	TownAdvisor.build(scene, tab)
	await get_tree().process_frame

	var root: Control = tab.find_child("TownAdvisorRoot", true, false) as Control
	_assert_true("advisor_ui_built", root != null and is_instance_valid(root))
	var business_btn: Button = tab.find_child("AdvisorBusinessBtn", true, false) as Button
	var diplo_btn: Button = tab.find_child("AdvisorDiploDraftBtn", true, false) as Button
	var story_btn: Button = tab.find_child("AdvisorStoryBtn", true, false) as Button
	var build_input: LineEdit = tab.find_child("AdvisorBuildInput", true, false) as LineEdit
	var build_preview_btn: Button = tab.find_child("AdvisorBuildPreviewBtn", true, false) as Button
	var build_confirm_btn: Button = tab.find_child("AdvisorBuildConfirmBtn", true, false) as Button
	var build_cancel_btn: Button = tab.find_child("AdvisorBuildCancelBtn", true, false) as Button
	_assert_true("advisor_ui_action_buttons", business_btn != null and diplo_btn != null and story_btn != null and build_preview_btn != null and build_confirm_btn != null and build_cancel_btn != null and build_input != null)

	# ------------------------------------------------------------------
	# LLM-13: live branch advice; no construction/payment and no invented report.
	# ------------------------------------------------------------------
	var occ_before: int = scene.occupancy.size()
	var gold_before: int = int(scene.resources.get("gold", 0))
	var advice: Dictionary = TownAdvisor.prepare_business_advice(scene)
	_assert_eq("LLM13_advice_ok", bool(advice.get("ok", false)), true)
	_assert_eq("LLM13_never_builds", bool(advice.get("executed_construction", true)), false)
	_assert_eq("LLM13_occupancy_unchanged", scene.occupancy.size(), occ_before)
	_assert_eq("LLM13_gold_unchanged", int(scene.resources.get("gold", 0)), gold_before)
	_assert_true("LLM13_has_enterprise_facts", (advice.get("enterprise_fact_ids", []) as Array).size() >= 3)
	_assert_true("LLM13_has_investor_facts", (advice.get("investor_fact_ids", []) as Array).size() >= 2)
	_assert_eq("LLM13_investor_no_fake_revenue", (advice.get("investor_view", {}) as Dictionary).has("published_quarter_revenue"), false)
	_assert_true("LLM13_report_marked_missing", str(advice.get("financial_report_status", "")).contains("未公开"), str(advice.get("financial_report_status", "")))
	_assert_true("LLM13_facts_include_real_cash", (advice.get("enterprise_fact_ids", []) as Array).has("ent_cash:%d" % gold_before))

	business_btn.emit_signal("pressed")
	var business_result_lbl: Label = tab.find_child("AdvisorBusinessResult", true, false) as Label
	_assert_true("LLM13_ui_button_renders", business_result_lbl != null and business_result_lbl.text.contains("企业号"))

	var plot_cost: int = int(advice.get("plot_cost_gold", 0))
	_assert_true("LLM13_plot_cost_present", plot_cost > 0, "plot_cost=%d" % plot_cost)
	scene.resources["gold"] = maxi(0, plot_cost - 1)
	var poor: Dictionary = TownAdvisor.prepare_business_advice(scene)
	_assert_eq("LLM13_cash_short_rejected", bool(poor.get("ok", true)), false)
	_assert_eq("LLM13_cash_short_reason", str(poor.get("invalidation_reason", "")), "insufficient_cash")
	_assert_eq("LLM13_cash_short_no_payment", int(scene.resources.get("gold", 0)), maxi(0, plot_cost - 1))
	scene.resources["gold"] = gold_before

	# ------------------------------------------------------------------
	# LLM-16: preview/cancel/confirm with real placement rules.
	# ------------------------------------------------------------------
	scene.resources["wood"] = 600
	scene.resources["stone"] = 300
	var build_prompt := "建造民居，容纳 2 人"
	build_input.text = build_prompt
	var wood_before_build: int = int(scene.resources.get("wood", 0))
	var stone_before_build: int = int(scene.resources.get("stone", 0))
	var occ_before_build: int = scene.occupancy.size()
	build_preview_btn.emit_signal("pressed")
	var plan1: Dictionary = scene.active_ai_build_plan.duplicate(true)
	_assert_eq("LLM16_preview_ok", bool(plan1.get("ok", false)), true)
	_assert_eq("LLM16_preview_no_occupy", scene.occupancy.size(), occ_before_build)
	_assert_eq("LLM16_preview_no_wood_spend", int(scene.resources.get("wood", 0)), wood_before_build)
	_assert_eq("LLM16_preview_no_stone_spend", int(scene.resources.get("stone", 0)), stone_before_build)
	_assert_eq("LLM16_confirm_enabled_after_preview", build_confirm_btn.disabled, false)

	var planned_cell: Vector2i = plan1["planned_cells"][0]
	var wall_id: int = scene._spawn_building("wall", planned_cell, true)
	_assert_true("LLM16_test_wall_placed", wall_id != -1, str(planned_cell))
	var wood_before_fail: int = int(scene.resources.get("wood", 0))
	var occ_before_fail: int = scene.occupancy.size()
	build_confirm_btn.emit_signal("pressed")
	var build_result_lbl: Label = tab.find_child("AdvisorBuildResult", true, false) as Label
	_assert_true("LLM16_stale_cell_rejected", build_result_lbl != null and build_result_lbl.text.contains("未执行"))
	_assert_eq("LLM16_stale_cell_no_spend", int(scene.resources.get("wood", 0)), wood_before_fail)
	_assert_eq("LLM16_stale_cell_no_extra_build", scene.occupancy.size(), occ_before_fail)
	_assert_eq("LLM16_stale_preview_cleared", scene.active_ai_build_plan.is_empty(), true)
	if scene.buildings.has(wall_id):
		var wall_node: Node = scene.buildings[wall_id].get("node")
		if wall_node != null and is_instance_valid(wall_node):
			wall_node.queue_free()
		scene.buildings.erase(wall_id)
		scene.occupancy.erase(planned_cell)

	build_preview_btn.emit_signal("pressed")
	_assert_true("LLM16_second_preview_ok", bool(scene.active_ai_build_plan.get("ok", false)))
	var wood_before_cancel: int = int(scene.resources.get("wood", 0))
	var occ_before_cancel: int = scene.occupancy.size()
	build_cancel_btn.emit_signal("pressed")
	_assert_eq("LLM16_cancel_clears_plan", scene.active_ai_build_plan.is_empty(), true)
	_assert_eq("LLM16_cancel_clears_preview_cells", scene.ai_plan_preview_cells.size(), 0)
	_assert_eq("LLM16_cancel_no_spend", int(scene.resources.get("wood", 0)), wood_before_cancel)
	_assert_eq("LLM16_cancel_no_occupy", scene.occupancy.size(), occ_before_cancel)

	build_preview_btn.emit_signal("pressed")
	var plan_ok: Dictionary = scene.active_ai_build_plan.duplicate(true)
	var plan_ok_id: String = str(plan_ok.get("plan_id", ""))
	_assert_true("LLM16_confirm_plan_ready", bool(plan_ok.get("ok", false)) and not plan_ok_id.is_empty())
	var built_before: int = scene.buildings.size()
	build_confirm_btn.emit_signal("pressed")
	_assert_eq("LLM16_confirm_ok", int(scene.buildings.size()) >= built_before + 1, true)
	_assert_eq("LLM16_confirm_wood_spent", int(scene.resources.get("wood", 0)), wood_before_build - 16)
	_assert_eq("LLM16_confirm_stone_spent", int(scene.resources.get("stone", 0)), stone_before_build - 6)
	var wood_after_confirm: int = int(scene.resources.get("wood", 0))
	var repeat_res: Dictionary = TownAdvisor.confirm_build(scene, plan_ok_id)
	_assert_eq("LLM16_repeat_confirm_rejected", bool(repeat_res.get("ok", true)), false)
	_assert_eq("LLM16_repeat_confirm_no_spend", int(scene.resources.get("wood", 0)), wood_after_confirm)

	build_preview_btn.emit_signal("pressed")
	var plan_session: Dictionary = scene.active_ai_build_plan.duplicate(true)
	var wood_before_session: int = int(scene.resources.get("wood", 0))
	scene.ai_session_id += 1
	var stale_session: Dictionary = TownAdvisor.confirm_build(scene, str(plan_session.get("plan_id", "")))
	_assert_eq("LLM16_session_switch_rejected", bool(stale_session.get("ok", true)), false)
	_assert_eq("LLM16_session_switch_reason", str(stale_session.get("reason", "")), "session_changed")
	_assert_eq("LLM16_session_switch_no_spend", int(scene.resources.get("wood", 0)), wood_before_session)

	# ------------------------------------------------------------------
	# LLM-15: real reachable plant nodes -> one letter; bad conditions publish nothing.
	# ------------------------------------------------------------------
	(scene.event_state["pending"] as Array).clear()
	scene.season_index = 0
	scene.director_state["last_regular_day"] = 0
	scene.resources["blueprint"] = 1
	var plant_cells: Array[Vector2i] = _find_free_cells(scene, 3)
	_assert_eq("LLM15_three_free_plant_cells", plant_cells.size(), 3)
	var plant_ids: Array[int] = []
	if plant_cells.size() >= 3:
		plant_ids.append(scene._spawn_resource_node("berry", plant_cells[0], 20))
		plant_ids.append(scene._spawn_resource_node("wood", plant_cells[1], 20))
		plant_ids.append(scene._spawn_resource_node("berry", plant_cells[2], 20))
	_assert_true("LLM15_plants_spawned", plant_ids.size() == 3 and plant_ids[0] != -1 and plant_ids[1] != -1 and plant_ids[2] != -1)
	story_btn.emit_signal("pressed")
	_assert_eq("LLM15_story_published", (scene.event_state["pending"] as Array).size(), 1)
	var story_result: Dictionary = TownAdvisor.propose_story(scene)
	_assert_eq("LLM15_duplicate_story_rejected", bool(story_result.get("ok", true)), false)
	_assert_eq("LLM15_duplicate_story_one_letter", (scene.event_state["pending"] as Array).size(), 1)

	scene.season_index = 3
	var winter_story: Dictionary = TownAdvisor.propose_story(scene)
	_assert_eq("LLM15_wrong_season_rejected", bool(winter_story.get("ok", true)), false)
	_assert_eq("LLM15_wrong_season_no_letter", (scene.event_state["pending"] as Array).size(), 1)
	scene.season_index = 0

	scene.resources["blueprint"] = 0
	var poor_story: Dictionary = TownAdvisor.propose_story(scene)
	_assert_eq("LLM15_no_reward_rejected", bool(poor_story.get("ok", true)), false)
	_assert_eq("LLM15_no_reward_no_letter", (scene.event_state["pending"] as Array).size(), 1)
	scene.resources["blueprint"] = 1

	# ------------------------------------------------------------------
	# LLM-14: real faction draft on day 5, confirm, replay block, day 6-8 deliveries,
	# and a mid-treaty save/load after day 7 that must not deduct twice.
	# ------------------------------------------------------------------
	Diplomacy.mark_met(scene.diplomacy_state, "ridge", 1, false)
	Diplomacy.adjust_relation(scene.diplomacy_state, "ridge", 30)
	scene.resources["food"] = 40
	scene.resources["ore"] = 10
	scene.total_days_survived = 5
	TownAdvisor.refresh(scene)
	var faction_opt: OptionButton = tab.find_child("AdvisorDiploFaction", true, false) as OptionButton
	var ridge_idx: int = _find_option_index(faction_opt, "ridge")
	_assert_true("LLM14_ridge_option_available", ridge_idx >= 0)
	if ridge_idx >= 0:
		faction_opt.select(ridge_idx)
		faction_opt.item_selected.emit(ridge_idx)
	diplo_btn.emit_signal("pressed")
	var diplo_result_lbl: Label = tab.find_child("AdvisorDiploResult", true, false) as Label
	var confirm_diplo_btn: Button = tab.find_child("AdvisorDiploConfirmBtn", true, false) as Button
	_assert_true("LLM14_draft_ui_final_text", diplo_result_lbl != null and diplo_result_lbl.text.contains("待玩家确认生效"))
	_assert_eq("LLM14_confirm_available", confirm_diplo_btn.disabled, false)
	var food_before_sign: int = int(scene.resources.get("food", 0))
	confirm_diplo_btn.emit_signal("pressed")
	_assert_eq("LLM14_sign_ok", (scene.diplomacy_state.get("active_treaty", {}) as Dictionary).is_empty(), false)
	_assert_eq("LLM14_sign_day_no_food_deduction", int(scene.resources.get("food", 0)), food_before_sign)
	var active: Dictionary = scene.diplomacy_state.get("active_treaty", {})
	_assert_eq("LLM14_treaty_faction", str(active.get("faction_id", "")), "ridge")
	_assert_eq("LLM14_treaty_start_day", int(active.get("start_day", 0)), 6)
	confirm_diplo_btn.emit_signal("pressed")
	_assert_eq("LLM14_replay_confirm_rejected", int(scene.resources.get("food", 0)), food_before_sign)

	for delivery_day in [6, 7, 8]:
		scene.total_days_survived = delivery_day
		scene._settle_daily_diplomacy_treaty(delivery_day)
		if delivery_day != 7:
			continue
		var food_after_day7: int = int(scene.resources.get("food", 0))
		var ore_after_day7: int = int(scene.resources.get("ore", 0))
		var snapshot: Dictionary = scene._build_save_dict().duplicate(true)
		scene._hydrate_from_save(snapshot)
		scene.total_days_survived = 7
		var reloaded_active: Dictionary = scene.diplomacy_state.get("active_treaty", {}) if scene.diplomacy_state.get("active_treaty") is Dictionary else {}
		var delivered_days: Dictionary = reloaded_active.get("delivered_days", {}) if reloaded_active.get("delivered_days") is Dictionary else {}
		_assert_eq("LLM14_mid_treaty_reload_keeps_day7", delivered_days.has("7"), true)
		_assert_eq("LLM14_mid_treaty_reload_food", int(scene.resources.get("food", 0)), food_after_day7)
		_assert_eq("LLM14_mid_treaty_reload_ore", int(scene.resources.get("ore", 0)), ore_after_day7)
		var replay_day7: bool = scene._settle_daily_diplomacy_treaty(7)
		_assert_eq("LLM14_mid_treaty_replay_no_second_delivery", replay_day7, false)
		_assert_eq("LLM14_mid_treaty_replay_no_food_deduction", int(scene.resources.get("food", 0)), food_after_day7)
		var ridge_history: Array = ((scene.diplomacy_state["factions"] as Dictionary)["ridge"] as Dictionary)["history"]
		_assert_true("LLM14_mid_treaty_reload_history_readable", ridge_history.size() >= 3, "history=%d" % ridge_history.size())
	_assert_eq("LLM14_three_day_food", int(scene.resources.get("food", 0)), 28)
	_assert_eq("LLM14_three_day_ore", int(scene.resources.get("ore", 0)), 19)
	_assert_eq("LLM14_three_day_archived", (scene.diplomacy_state.get("active_treaty", {}) as Dictionary).is_empty(), true)

	# Cancel must clear an armed preview but never undo confirmed work or charge anything.
	build_preview_btn.emit_signal("pressed")
	var wood_before_close: int = int(scene.resources.get("wood", 0))
	TownAdvisor.cancel(scene)
	_assert_eq("advisor_close_cancels_preview", scene.active_ai_build_plan.is_empty(), true)
	_assert_eq("advisor_close_no_spend", int(scene.resources.get("wood", 0)), wood_before_close)

	# Scene exit must release per-instance advisor state; a second game starts empty.
	var first_id: int = scene.get_instance_id()
	_assert_eq("advisor_state_tracked", TownAdvisor._states.has(first_id), true)
	scene.queue_free()
	tab.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	_assert_eq("advisor_state_cleared_on_exit", TownAdvisor._states.has(first_id), false)

	var scene2: Node = packed.instantiate()
	add_child(scene2)
	await get_tree().process_frame
	scene2.time_scale = 0.0
	var tab2 := VBoxContainer.new()
	tab2.size = Vector2(920, 620)
	add_child(tab2)
	TownAdvisor.build(scene2, tab2)
	await get_tree().process_frame
	var second_id: int = scene2.get_instance_id()
	_assert_true("advisor_state_second_game_distinct", second_id != first_id and TownAdvisor._states.has(second_id))
	_assert_eq("advisor_state_second_game_clean", (TownAdvisor._state(scene2).get("business", {}) as Dictionary).is_empty(), true)
	scene2.queue_free()
	tab2.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	_assert_eq("advisor_state_second_game_cleared", TownAdvisor._states.has(second_id), false)

	if SfxManager != null:
		SfxManager.set_muted(true)
		SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame
	await get_tree().create_timer(0.2).timeout
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_TOWN_ADVISOR_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("SUMMARY | test_town_advisor_e2e FAILED count=%d" % _failures.size())
		get_tree().quit(1)
