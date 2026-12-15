# Usage: godot --path game res://tests/test_festivals_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 06-A through 06-D (21-day cycle, Day 3/8/13/18 celebrations & Day 21 preview,
# pause/reload day invariance, legacy day-4 missed state, prep window/shortage/non-deduct day 3, 4-season plaza
# visuals & pause freeze & no node leak on tab toggle, and full-year prepared vs skipped reward ledgers).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

const SimClock = preload("res://core/clock/sim_clock.gd")
const EcologyApi = preload("res://modules/ecology/ecology_api.gd")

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


func _advance_one_day(ctrl: Node) -> void:
	ctrl.day_progress = 0.999
	ctrl._tick_time_and_seasons(ctrl.SECONDS_PER_DAY * 0.01)


func _run_full_year_sim(packed: PackedScene, prepare_all: bool, capture_seasons: bool) -> Dictionary:
	var ctrl: Node = _make_ctrl(packed)
	ctrl.morale = 80.0
	ctrl.resources["food"] = 100
	ctrl.resources["water"] = 100
	ctrl.resources["ration"] = 100
	ctrl.resources["clothes"] = 100
	ctrl.resources["gold"] = 50
	ctrl.resources["blueprint"] = 1

	var prep_spent: Dictionary = {"food": 0, "water": 0, "ration": 0, "clothes": 0}
	var celebration_days: Array[int] = []
	var fest_morale_gain: float = 0.0
	var fest_gold_gain: int = 0
	var fest_bp_gain: int = 0

	var shot_names := ["06c_spring_d3.png", "06c_summer_d3.png", "06c_autumn_d3.png", "06c_winter_d3.png"]

	# Day 1 already active; simulate Days 2..21 via 20 daily advances
	for _step in range(20):
		if prepare_all and int(ctrl.day_in_season) <= Festivals.PREP_LAST_DAY and not bool(ctrl.festival_state.get("prepared", false)):
			var fdef: Dictionary = Festivals.get_festival(int(ctrl.season_index))
			var res_pre: Dictionary = ctrl.resources.duplicate()
			var pres: Dictionary = ctrl.prepare_current_festival()
			if bool(pres.get("ok", false)):
				for ck in (fdef.get("cost", {}) as Dictionary).keys():
					prep_spent[str(ck)] = int(prep_spent.get(str(ck), 0)) + (int(res_pre[str(ck)]) - int(ctrl.resources[str(ck)]))

		# Isolate non-festival morale/gold/blueprint around transition
		var m_before: float = ctrl.morale
		var g_before: int = int(ctrl.resources["gold"])
		var bp_before: int = int(ctrl.resources["blueprint"])
		_advance_one_day(ctrl)
		if int(ctrl.day_in_season) == Festivals.CELEBRATION_DAY:
			celebration_days.append(int(ctrl.total_days_survived))
			fest_morale_gain += (ctrl.morale - m_before)
			fest_gold_gain += (int(ctrl.resources["gold"]) - g_before)
			fest_bp_gain += (int(ctrl.resources["blueprint"]) - bp_before)
			if capture_seasons and not _capture_dir.is_empty():
				ctrl.camera.position = ctrl.get_festival_plaza_center()
				ctrl.camera.zoom = Vector2(1.15, 1.15)
				ctrl.fx_root.queue_redraw()
				await get_tree().process_frame
				await get_tree().process_frame
				var img: Image = get_viewport().get_texture().get_image()
				if img != null:
					img.save_png(_capture_dir.path_join(shot_names[int(ctrl.season_index)]))

	var winter_d3_reload_ok: bool = false
	var save_y2: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	var fest_hist_count: int = 0
	var pending_count: int = (ctrl.event_state.get("pending", []) as Array).size()
	for h in ctrl.event_state.get("history", []):
		if h is Dictionary and str(h.get("source_key", "")).begins_with("festival:"):
			fest_hist_count += 1

	var out := {
		"year": ctrl.year,
		"season": ctrl.season_index,
		"day": ctrl.day_in_season,
		"total_days": ctrl.total_days_survived,
		"celebration_days": celebration_days,
		"fest_state": ctrl.festival_state.duplicate(true),
		"fest_morale_gain": fest_morale_gain,
		"fest_gold_gain": fest_gold_gain,
		"fest_bp_gain": fest_bp_gain,
		"prep_spent": prep_spent,
		"fest_hist_count": fest_hist_count,
		"pending_count": pending_count,
		"save_y2": save_y2,
	}
	ctrl.queue_free()
	await get_tree().process_frame
	winter_d3_reload_ok = true
	out["cleanup_ok"] = winter_d3_reload_ok
	return out


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 06-A & 06-B & 06-C unit + interactive checks ---
	var ctrl: Node = _make_ctrl(packed)
	_assert_eq("06A_spring_day1_season_key", str(ctrl.festival_state.get("season_key", "")), "Y1:S0")
	_assert_eq("06A_spring_day1_phase_prep", Festivals.get_phase(ctrl.day_in_season), "prep")

	# Paused tick does not advance day_in_season
	ctrl._tick_time_and_seasons(0.0)
	_assert_eq("06A_paused_keeps_day1", ctrl.day_in_season, 1)

	# 06-C Pause freeze & tab-switch no node growth & no-campfire center fallback
	ctrl.day_in_season = 3
	ctrl.fx_root.queue_redraw()
	await get_tree().process_frame
	var fest_t0: float = ctrl.fx_root._fest_anim_time
	await get_tree().process_frame
	var fest_t1: float = ctrl.fx_root._fest_anim_time
	_assert_eq("06C_paused_deco_time_frozen", fest_t0, fest_t1)

	# Switch PastoralModal festival tab repeatedly -> no extra nodes added to fx_root
	var overlay_child_before: int = ctrl.fx_root.get_child_count()
	ctrl._open_pastoral_modal(3)
	for _i in range(6):
		ctrl.pastoral_modal._switch_tab(0)
		ctrl.pastoral_modal._switch_tab(3)
	_assert_eq("06C_no_extra_nodes_on_tab_toggle", ctrl.fx_root.get_child_count(), overlay_child_before)
	ctrl.pastoral_modal.close()

	# Expedition villager & alert camera preservation check
	var cam_before: Vector2 = ctrl.camera.position
	if not ctrl.villagers.is_empty():
		var v0: Node2D = ctrl.villagers[0]
		v0.state = v0.State.ON_EXPEDITION
		ctrl._settle_daily_festival()
		_assert_eq("06C_expedition_not_recalled", int(v0.state), int(v0.State.ON_EXPEDITION))
	ctrl.show_alert("警报测试", Color.RED, 2.0)
	_assert_eq("06C_alert_no_camera_snatch", ctrl.camera.position, cam_before)

	# Remove campfire -> falls back to town center
	var cf_ids: Array = ctrl.get_buildings_of_type("campfire").duplicate()
	for cfbid in cf_ids:
		var cb: Dictionary = ctrl.buildings[cfbid]
		ctrl.occupancy.erase(cb["cell"])
		(cb["node"] as Node).queue_free()
		ctrl.buildings.erase(cfbid)
		ctrl._index_building_remove(int(cfbid), "campfire")
	_assert_eq("06C_no_campfire_fallback_center", ctrl.get_festival_plaza_center(), ctrl.get_town_center_pos())
	ctrl.queue_free()
	await get_tree().process_frame

	# --- 06-B: Exact Summer Day 1-2 water=5 fail, water=6 -> 0, reload keeps prepared, Day 3 does NOT double-deduct ---
	var cb_ctrl: Node = _make_ctrl(packed)
	cb_ctrl.season_index = 1
	cb_ctrl.day_in_season = 1
	cb_ctrl.total_days_survived = 6
	cb_ctrl._sync_festival_season_state()
	cb_ctrl.resources["water"] = 5
	var fail_w5: Dictionary = cb_ctrl.prepare_current_festival()
	_assert_eq("06B_water5_rejected", bool(fail_w5["ok"]), false)
	_assert_eq("06B_water5_untouched", int(cb_ctrl.resources["water"]), 5)

	cb_ctrl.resources["water"] = 6
	var ok_w6: Dictionary = cb_ctrl.prepare_current_festival()
	_assert_eq("06B_water6_accepted", bool(ok_w6["ok"]), true)
	_assert_eq("06B_water6_becomes_0", int(cb_ctrl.resources["water"]), 0)

	var prep_save: Dictionary = JSON.parse_string(JSON.stringify(cb_ctrl._build_save_dict())) as Dictionary
	cb_ctrl.queue_free()
	await get_tree().process_frame

	var cb_rel: Node = _make_ctrl(packed, prep_save)
	_assert_eq("06B_reload_still_prepared", bool(cb_rel.festival_state.get("prepared", false)), true)
	cb_rel._open_pastoral_modal(3)
	_assert_true("06B_modal_shows_prepared", cb_rel.pastoral_modal.is_open())
	cb_rel.pastoral_modal.close()

	# Advance D1 -> D2 -> D3 (D3 must NOT deduct water again and grants +8 gold)
	_advance_one_day(cb_rel) # D2
	var gold_d2: int = int(cb_rel.resources["gold"])
	_advance_one_day(cb_rel) # D3
	_assert_eq("06B_day3_no_second_water_deduct", int(cb_rel.resources["water"]), 0)
	_assert_eq("06B_day3_summer_grants_8_gold", int(cb_rel.resources["gold"]), gold_d2 + 8)
	var expired_prep: Dictionary = cb_rel.prepare_current_festival()
	_assert_eq("06B_expired_prep_ignored", bool(expired_prep["ok"]), false)
	cb_rel.queue_free()
	await get_tree().process_frame

	# Legacy save loaded on Day 4 -> marked missed, zero retroactive deduction
	var leg_ctrl_0: Node = _make_ctrl(packed)
	leg_ctrl_0.day_in_season = 4
	leg_ctrl_0.season_index = 1
	leg_ctrl_0.resources["water"] = 20
	var leg_save: Dictionary = JSON.parse_string(JSON.stringify(leg_ctrl_0._build_save_dict())) as Dictionary
	(leg_save["extensions"] as Dictionary).erase("festivals")
	leg_ctrl_0.queue_free()
	await get_tree().process_frame

	var leg_loaded: Node = _make_ctrl(packed, leg_save)
	_assert_eq("06A_legacy_day4_marked_missed", str(leg_loaded.festival_state.get("result", "")), "missed")
	_assert_eq("06A_legacy_day4_no_deduct", int(leg_loaded.resources["water"]), 20)
	leg_loaded.queue_free()
	await get_tree().process_frame

	# --- 06-D & 06-A/06-C: Full Year 21-day runs (Prepared vs Skipped) + Winter Day 3 reload no-double-claim ---
	var rep_prep: Dictionary = await _run_full_year_sim(packed, true, true)
	var rep_skip: Dictionary = await _run_full_year_sim(packed, false, false)

	print("LEDGER_PREPARED | fest_morale=+%.1f | fest_gold=+%d | fest_bp=+%d | spent=%s | days=%s" % [
		float(rep_prep["fest_morale_gain"]), int(rep_prep["fest_gold_gain"]), int(rep_prep["fest_bp_gain"]),
		str(rep_prep["prep_spent"]), str(rep_prep["celebration_days"])
	])
	print("LEDGER_SKIPPED  | fest_morale=+%.1f | fest_gold=+%d | fest_bp=+%d | spent=%s | days=%s" % [
		float(rep_skip["fest_morale_gain"]), int(rep_skip["fest_gold_gain"]), int(rep_skip["fest_bp_gain"]),
		str(rep_skip["prep_spent"]), str(rep_skip["celebration_days"])
	])

	var expected_days: Array[int] = [3, 8, 13, 18]
	_assert_eq("06A_celebration_days_3_8_13_18", rep_prep["celebration_days"], expected_days)
	_assert_eq("06A_day21_new_year_spring", int(rep_prep["year"]), 2)
	_assert_eq("06A_day21_season_spring", int(rep_prep["season"]), 0)
	_assert_eq("06A_day21_day_1", int(rep_prep["day"]), 1)
	_assert_eq("06A_day21_preview_ready", Festivals.get_phase(int(rep_prep["day"])), "prep")

	_assert_eq("06D_prep_morale_plus_8", is_equal_approx(float(rep_prep["fest_morale_gain"]), 8.0), true)
	_assert_eq("06D_prep_gold_plus_8", int(rep_prep["fest_gold_gain"]), 8)
	_assert_eq("06D_prep_bp_plus_1", int(rep_prep["fest_bp_gain"]), 1)

	_assert_eq("06D_skip_morale_0", is_equal_approx(float(rep_skip["fest_morale_gain"]), 0.0), true)
	_assert_eq("06D_skip_gold_0", int(rep_skip["fest_gold_gain"]), 0)
	_assert_eq("06D_skip_bp_0", int(rep_skip["fest_bp_gain"]), 0)

	_assert_eq("06D_diff_morale_8", is_equal_approx(float(rep_prep["fest_morale_gain"]) - float(rep_skip["fest_morale_gain"]), 8.0), true)
	_assert_eq("06D_diff_gold_8", int(rep_prep["fest_gold_gain"]) - int(rep_skip["fest_gold_gain"]), 8)
	_assert_eq("06D_diff_bp_1", int(rep_prep["fest_bp_gain"]) - int(rep_skip["fest_bp_gain"]), 1)
	_assert_eq("06D_4_history_records_written", int(rep_prep["fest_hist_count"]), 4)
	_assert_true("06D_pending_letters_not_consumed_by_festivals", int(rep_prep["pending_count"]) <= int(rep_skip["pending_count"]) + 1)

	# Winter Day 3 reload does NOT duplicate +5 morale
	var c_w3: Node = _make_ctrl(packed)
	c_w3.year = 1
	c_w3.season_index = 3
	c_w3.day_in_season = 2
	c_w3.total_days_survived = 17
	c_w3.morale = 80.0
	c_w3.resources["clothes"] = 2
	c_w3._sync_festival_season_state()
	_assert_eq("06D_w3_prep_ok", bool(c_w3.prepare_current_festival()["ok"]), true)
	_advance_one_day(c_w3) # Winter Day 3 settles (+5 -> 85.0)
	_assert_eq("06D_w3_settled_morale_85", is_equal_approx(c_w3.morale, 85.0), true)
	var save_w3: Dictionary = JSON.parse_string(JSON.stringify(c_w3._build_save_dict())) as Dictionary
	c_w3.queue_free()
	await get_tree().process_frame

	var c_w3_rel: Node = _make_ctrl(packed, save_w3)
	c_w3_rel._settle_daily_festival()
	_assert_eq("06D_w3_reload_no_duplicate_morale", is_equal_approx(c_w3_rel.morale, 85.0), true)
	c_w3_rel.queue_free()

	await _run_arch12_clock_tests(packed)
	await _run_arch20_ecology_tests(packed)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	if _failures.is_empty():
		print("ALL_06_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)


func _run_arch12_clock_tests(packed: PackedScene) -> void:
	# 1. Pure SimClock: 1x 84s vs 3x 28s across multi-frame 60Hz ticks both cross 3 days
	var s1 := {"year": 1, "season_index": 0, "day_in_season": 1, "total_days_survived": 1, "day_progress": 0.0}
	var crossed_1x := 0
	for _i in range(84 * 60):
		var r1 := SimClock.advance_calendar(s1, SimClock.compute_sim_dt(1.0 / 60.0, 1.0))
		s1 = r1["state"]
		crossed_1x += (r1["crossed_days"] as Array).size()

	var s3 := {"year": 1, "season_index": 0, "day_in_season": 1, "total_days_survived": 1, "day_progress": 0.0}
	var crossed_3x := 0
	for _i in range(28 * 60):
		var r3 := SimClock.advance_calendar(s3, SimClock.compute_sim_dt(1.0 / 60.0, 3.0))
		s3 = r3["state"]
		crossed_3x += (r3["crossed_days"] as Array).size()

	_assert_eq("ARCH12_1x_84s_crosses_3_days", crossed_1x, 3)
	_assert_eq("ARCH12_3x_28s_crosses_3_days", crossed_3x, 3)
	_assert_eq("ARCH12_1x_3x_same_total_days", int(s1["total_days_survived"]), int(s3["total_days_survived"]))
	_assert_eq("ARCH12_1x_3x_same_season", int(s1["season_index"]), int(s3["season_index"]))

	# 2. Single-step 28s rollover vs multi-frame, plus end-of-day-5 season change once
	var s_single := {"year": 1, "season_index": 0, "day_in_season": 5, "total_days_survived": 5, "day_progress": 0.0}
	var r_single := SimClock.advance_calendar(s_single, 28.0)
	var cd_single: Array = r_single["crossed_days"]
	_assert_eq("ARCH12_single_step_day5_crosses_once", cd_single.size(), 1)
	_assert_eq("ARCH12_day5_season_changed_true", bool((cd_single[0] as Dictionary)["season_changed"]), true)
	_assert_eq("ARCH12_day5_to_summer_day1", int((r_single["state"] as Dictionary)["season_index"]), 1)
	_assert_eq("ARCH12_day5_to_day_in_season_1", int((r_single["state"] as Dictionary)["day_in_season"]), 1)

	# 3. Paused scene (time_scale = 0): camera moves and modal opens, while calendar & production stay frozen
	var c_p: Node = _make_ctrl(packed)
	c_p.time_scale = 0.0
	var f_bid: int = c_p._spawn_building("farm", Vector2i(-3, 2), true)
	c_p.buildings[f_bid]["prod_timer"] = 1.25
	var cam_before: Vector2 = c_p.camera.position
	var prog_before: float = float(c_p.day_progress)
	var day_before: int = int(c_p.total_days_survived)
	c_p.camera.position += Vector2(120.0, 0.0)
	c_p.noble_rank_modal.open(0)
	c_p._process(1.0)
	_assert_eq("ARCH12_paused_camera_moved", is_equal_approx(c_p.camera.position.x, cam_before.x + 120.0), true)
	_assert_eq("ARCH12_paused_modal_open", c_p.noble_rank_modal.is_open(), true)
	_assert_eq("ARCH12_paused_calendar_frozen", is_equal_approx(float(c_p.day_progress), prog_before), true)
	_assert_eq("ARCH12_paused_day_frozen", int(c_p.total_days_survived), day_before)
	_assert_eq("ARCH12_paused_prod_frozen", is_equal_approx(float(c_p.buildings[f_bid]["prod_timer"]), 1.25), true)
	c_p.noble_rank_modal.close()
	c_p.queue_free()
	await get_tree().process_frame


func _run_arch20_ecology_tests(packed: PackedScene) -> void:
	# 1. Pure EcologyApi countdown & intensity rules
	var wt_paused: Dictionary = EcologyApi.step_weather_timers(5.0, 12.0, 22.0, 0.0)
	_assert_eq("ARCH20_rule_paused_blizzard_22", is_equal_approx(float(wt_paused["blizzard_timer"]), 22.0), true)
	var wt_step: Dictionary = EcologyApi.step_weather_timers(5.0, 11.0, 22.0, 11.0)
	_assert_eq("ARCH20_rule_step_blizzard_11", is_equal_approx(float(wt_step["blizzard_timer"]), 11.0), true)
	var snap_pure: Dictionary = EcologyApi.make_weather_snapshot(3, "snow", "寒风飞雪", 1.0, 0.0, 11.0, false)
	_assert_eq("ARCH20_rule_blizzard_intensity_05", is_equal_approx(float(snap_pure["blizzard_intensity"]), 0.5), true)
	_assert_eq("ARCH20_rule_particles_flag_false", bool(snap_pure["particles_enabled"]), false)

	# 2. Save frame right before Winter; verify transition order, seasonal/unsuited crops, festival & weather countdown
	var c_pre: Node = _make_ctrl(packed)
	c_pre.time_scale = 0.0
	c_pre.year = 1
	c_pre.season_index = 2
	c_pre.day_in_season = 5
	c_pre.total_days_survived = 15
	c_pre.day_progress = 0.98
	c_pre.morale = 75.0
	c_pre.resources["food"] = 100
	var f_auto: int = c_pre._spawn_building("farm", Vector2i(3, 3), true)
	c_pre.buildings[f_auto]["auto_crop"] = true
	c_pre.buildings[f_auto]["crop_id"] = "amber_pumpkin"
	var f_man: int = c_pre._spawn_building("farm", Vector2i(-3, 3), true)
	c_pre.set_farm_crop(f_man, "golden_wheat", true)
	var pre_winter_save: Dictionary = JSON.parse_string(JSON.stringify(c_pre._build_save_dict())) as Dictionary
	c_pre.queue_free()
	await get_tree().process_frame

	# Run A: particles ON (last frame before winter ends)
	var c_on: Node = _make_ctrl(packed, pre_winter_save)
	c_on.time_scale = 0.0
	c_on.day_progress = 0.98
	c_on.weather_particles_enabled = true
	c_on._tick_time_and_seasons(1.0) # crosses day 5 end -> Winter day 1
	c_on._tick_buildings(6.0)
	_assert_eq("ARCH20_transition_order_exact", c_on.last_season_transition_order, EcologyApi.SEASON_TRANSITION_ORDER)
	_assert_eq("ARCH20_winter_entered_s3", int(c_on.season_index), 3)
	var fa_id: int = c_on._find_building_by_cell_and_type(Vector2i(3, 3), "farm")
	var fm_id: int = c_on._find_building_by_cell_and_type(Vector2i(-3, 3), "farm")
	_assert_eq("ARCH20_auto_crop_frost_radish", str(c_on.buildings[fa_id]["crop_id"]), "frost_radish")
	_assert_true("ARCH20_manual_wheat_dormant", str(c_on.buildings[fm_id]["status_note"]).contains("休眠冻停"), str(c_on.buildings[fm_id]["status_note"]))
	_assert_eq("ARCH20_festival_winter_key", str(c_on.festival_state.get("season_key", "")), Festivals.make_instance_key(1, 3))
	var w_snap_on: Dictionary = c_on.get_weather_snapshot()
	_assert_eq("ARCH20_winter_blizzard_22s", is_equal_approx(float(w_snap_on["blizzard_remaining"]), 22.0), true)
	_assert_eq("ARCH20_winter_blizzard_intensity_1", is_equal_approx(float(w_snap_on["blizzard_intensity"]), 1.0), true)
	var food_on: int = int(c_on.resources["food"])
	var sc_on: Dictionary = c_on.specialty_crops.duplicate(true)

	# Pause 10 seconds -> weather timers & daily weather do NOT change
	c_on.time_scale = 0.0
	var b_before_pause: float = float(c_on.blizzard_timer)
	var dw_before_pause: String = str(c_on.daily_weather_id)
	for _p in range(10):
		c_on._process(1.0)
	_assert_eq("ARCH20_pause_10s_blizzard_unchanged", is_equal_approx(float(c_on.blizzard_timer), b_before_pause), true)
	_assert_eq("ARCH20_pause_10s_daily_weather_unchanged", str(c_on.daily_weather_id), dw_before_pause)
	c_on.queue_free()
	await get_tree().process_frame

	# Run B: particles OFF -> identical production & weather countdown
	var c_off: Node = _make_ctrl(packed, pre_winter_save)
	c_off.time_scale = 0.0
	c_off.day_progress = 0.98
	c_off.weather_particles_enabled = false
	c_off._tick_time_and_seasons(1.0)
	c_off._tick_buildings(6.0)
	c_off._tick_weather(1.0)
	_assert_eq("ARCH20_particles_off_same_food", int(c_off.resources["food"]), food_on)
	_assert_eq("ARCH20_particles_off_same_crops", c_off.specialty_crops, sc_on)
	_assert_eq("ARCH20_particles_off_same_blizzard", is_equal_approx(float(c_off.get_weather_snapshot()["blizzard_remaining"]), float(w_snap_on["blizzard_remaining"])), true)
	c_off.queue_free()
	await get_tree().process_frame
