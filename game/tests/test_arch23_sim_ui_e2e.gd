# Usage: godot --path game res://tests/test_arch23_sim_ui_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies ARCH-23 (WorldScheduler execution, viewless vs main.tscn 1-season parity across
# inventory/production/residents/events, panel open/close zero side-effects, two-session subscription cleanup).
# Does not: Mutate player saves when launched from an isolated test copy.
extends Node

const WorldScheduler = preload("res://core/scheduler/world_scheduler.gd")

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


func _make_ctrl(packed: PackedScene, save_dict: Dictionary = {}) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		GameData.cached_save_data = JSON.parse_string(JSON.stringify(save_dict)) as Dictionary
		GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	return ctrl


func _villager_rids(ctrl: Node) -> Array[int]:
	var rids: Array[int] = []
	for v in ctrl.villagers:
		if is_instance_valid(v) and not bool(v.is_dead):
			rids.append(int(v.resident_id))
	rids.sort()
	return rids


func _pause_villager_nodes(ctrl: Node) -> void:
	# Keep villager idle ticks frozen identically across both runs so AI randomness is excluded
	for v in ctrl.villagers:
		if is_instance_valid(v):
			v.set_process(false)


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# Prepare deterministic baseline save with 1 farm on golden_wheat
	var c0: Node = _make_ctrl(packed)
	c0.time_scale = 0.0
	c0._init_noise(812345)
	c0.resources["food"] = 120
	c0.resources["water"] = 120
	c0.resources["wood"] = 60
	c0.morale = 75.0
	c0.caravan_timer = 999.0
	c0._spawn_building("farm", Vector2i(3, 2), true)
	var base_save: Dictionary = JSON.parse_string(JSON.stringify(c0._build_save_dict())) as Dictionary
	c0.queue_free()
	await get_tree().process_frame

	# 1. Viewless / headless run for 1 full season (5 days = 140s)
	seed(202612)
	var c_headless: Node = _make_ctrl(packed, base_save)
	c_headless.time_scale = 1.0
	c_headless.is_headless_sim = true
	c_headless.world_renderer.set_process(false)
	c_headless.fx_root.set_process(false)
	c_headless.hud_layer.visible = false
	_pause_villager_nodes(c_headless)
	c_headless.caravan_timer = 999.0

	var last_order: Array = []
	for _s in range(140):
		var sr: Dictionary = c_headless.step_world_simulation(1.0)
		last_order = sr.get("order", [])
	_assert_eq("ARCH23_scheduler_phase_order", last_order, WorldScheduler.PHASE_ORDER)
	_assert_eq("ARCH23_headless_crossed_1_season", int(c_headless.season_index), 1)
	_assert_eq("ARCH23_headless_day_6", int(c_headless.total_days_survived), 6)

	var h_res: Dictionary = c_headless.resources.duplicate(true)
	var h_crops: Dictionary = c_headless.specialty_crops.duplicate(true)
	var h_fbid: int = c_headless._find_building_by_cell_and_type(Vector2i(3, 2), "farm")
	var h_prod_timer: float = float(c_headless.buildings[h_fbid]["prod_timer"])
	var h_crop_id: String = str(c_headless.buildings[h_fbid]["crop_id"])
	var h_rids: Array[int] = _villager_rids(c_headless)
	var h_events_pending: int = (c_headless.event_state.get("pending", []) as Array).size()
	var h_events_hist: int = (c_headless.event_state.get("history", []) as Array).size()
	c_headless.queue_free()
	await get_tree().process_frame

	# 2. Main scene run for exact same 140s via _process(1.0) + opening/closing UI modals mid-run
	seed(202612)
	var c_main: Node = _make_ctrl(packed, base_save)
	c_main.time_scale = 1.0
	c_main.is_headless_sim = false
	_pause_villager_nodes(c_main)
	c_main.caravan_timer = 999.0

	# Panel open/close zero-settlement check before ticks
	var pre_days: int = int(c_main.total_days_survived)
	var pre_food: int = int(c_main.resources["food"])
	var m_fbid: int = c_main._find_building_by_cell_and_type(Vector2i(3, 2), "farm")
	var pre_pt: float = float(c_main.buildings[m_fbid]["prod_timer"])
	c_main.noble_rank_modal.open(1)
	c_main.noble_rank_modal.close()
	c_main._open_pastoral_modal(2)
	c_main.pastoral_modal.close()
	c_main._toggle_tech_tree_modal()
	c_main._toggle_tech_tree_modal()
	_assert_eq("ARCH23_modals_no_extra_day", int(c_main.total_days_survived), pre_days)
	_assert_eq("ARCH23_modals_no_extra_food", int(c_main.resources["food"]), pre_food)
	_assert_eq("ARCH23_modals_no_extra_prod", is_equal_approx(float(c_main.buildings[m_fbid]["prod_timer"]), pre_pt), true)

	for s_idx in range(140):
		if s_idx == 30:
			c_main.noble_rank_modal.open(1)
		elif s_idx == 35:
			c_main.noble_rank_modal.close()
		elif s_idx == 70:
			c_main._open_pastoral_modal(0)
		elif s_idx == 75:
			c_main.pastoral_modal.close()
		c_main._process(1.0)

	_assert_eq("ARCH23_parity_season_1", int(c_main.season_index), 1)
	_assert_eq("ARCH23_parity_day_6", int(c_main.total_days_survived), 6)
	_assert_eq("ARCH23_parity_inventory", c_main.resources, h_res)
	_assert_eq("ARCH23_parity_specialty_crops", c_main.specialty_crops, h_crops)
	_assert_eq("ARCH23_parity_farm_crop_id", str(c_main.buildings[m_fbid]["crop_id"]), h_crop_id)
	_assert_eq("ARCH23_parity_farm_timer", is_equal_approx(float(c_main.buildings[m_fbid]["prod_timer"]), h_prod_timer), true)
	_assert_eq("ARCH23_parity_residents", _villager_rids(c_main), h_rids)
	_assert_eq("ARCH23_parity_events_pending", (c_main.event_state.get("pending", []) as Array).size(), h_events_pending)
	_assert_eq("ARCH23_parity_events_history", (c_main.event_state.get("history", []) as Array).size(), h_events_hist)
	c_main.queue_free()
	await get_tree().process_frame

	# 3. Starting two games sequentially from title screen -> no duplicate subscriptions leaked
	var title_packed: PackedScene = load("res://scenes/title_screen.tscn")
	var t1: Node = title_packed.instantiate()
	add_child(t1)
	await get_tree().process_frame
	t1.queue_free()
	await get_tree().process_frame

	var s1: Node = _make_ctrl(packed)
	s1.time_scale = 0.0
	s1.noble_rank_index = 1
	var s1_calls := {"n": 0}
	s1.subscribe_policy_changed(func(_ev: Dictionary) -> void:
		s1_calls["n"] = int(s1_calls["n"]) + 1
	)
	s1.dispatch_choose_policy("test", "s1_r1", "agriculture", "commit")
	_assert_eq("ARCH23_session1_single_notify", int(s1_calls["n"]), 1)
	s1.queue_free()
	await get_tree().process_frame

	var t2: Node = title_packed.instantiate()
	add_child(t2)
	await get_tree().process_frame
	t2.queue_free()
	await get_tree().process_frame

	var s2: Node = _make_ctrl(packed)
	s2.time_scale = 0.0
	s2.noble_rank_index = 1
	var s2_calls := {"n": 0}
	s2.subscribe_policy_changed(func(_ev: Dictionary) -> void:
		s2_calls["n"] = int(s2_calls["n"]) + 1
	)
	s2.dispatch_choose_policy("test", "s2_r1", "commerce", "commit")
	_assert_eq("ARCH23_session2_clean_single_notify", int(s2_calls["n"]), 1)
	_assert_eq("ARCH23_session1_no_ghost_notify", int(s1_calls["n"]), 1)
	_assert_eq("ARCH23_session2_scheduler_fresh", int(s2.world_scheduler.total_steps), 0)
	s2.queue_free()
	await get_tree().process_frame

	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	if _failures.is_empty():
		print("ALL_ARCH23_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
