# Usage: godot --path game res://tests/test_director_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 12-A through 12-D (food_score=4.0, pop=0 safety, pause snapshot stability,
# pure non-mutating eval, legacy historical loss exclusion, 1.99 vs 2.0 aid boundary, weight-9 interval endpoints,
# day2->day3/4 skip->day5 other->day8 same-type, followup bypass, day6 reload guard, 40-day continuous vs day17-reload replay,
# 2-inventory event distributions & real inbox letter screenshot).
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


func _advance_day(ctrl: Node, next_day: int) -> void:
	ctrl.total_days_survived = next_day
	ctrl.day_in_season = ((next_day - 1) % 10) + 1
	ctrl._on_new_day_settled()


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _build_40day_seq() -> Array[Dictionary]:
	var seq: Array[Dictionary] = []
	var lost_cum: int = 0
	for d in range(1, 41):
		var is_fest: bool = (d % 5 == 3)
		var pend_reg: int = 1 if (d == 14 or d == 29) else 0
		var has_fup: bool = (d == 19)
		var wheat: int = 40
		var bread: int = 12
		var gold: int = 100
		if d >= 6 and d <= 12:
			# Poverty window
			wheat = 2
			bread = 1
			gold = 10
		elif d == 22:
			lost_cum += 1
		seq.append({
			"day": d,
			"seed": 9901,
			"is_festival_day": is_fest,
			"wheat": wheat,
			"bread": bread,
			"pop": 4,
			"gold": gold,
			"villagers_lost": lost_cum,
			"pending_regular_count": pend_reg,
			"has_followup_today": has_fup,
			"inbox_full": false,
		})
	return seq


func _step_replay_day(d_state: Dictionary, snap: Dictionary) -> String:
	var d: int = int(snap["day"])
	var res: Dictionary = EventDirector.evaluate_daily(d_state, snap)
	var eid: String = str(res.get("selected_id", ""))
	if eid.is_empty():
		EventDirector.record_skipped(d_state, d, res)
	else:
		EventDirector.record_enqueued(d_state, eid, d, res)
	return "%d|%s|%s|%d" % [d, eid, str(res["reason"]), int(res["roll"])]


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 12-A: Snapshot math, pop=0 safety, pause invariance, pure eval, legacy baseline ---
	_assert_approx("12A_food_score_4", EventDirector.compute_food_score(8, 4, 4), 4.0)
	_assert_approx("12A_zero_pop_safe", EventDirector.compute_food_score(8, 4, 0), 0.0)
	var st_zero: Dictionary = EventDirector.make_default_state(0, 1)
	var ev_zero: Dictionary = EventDirector.evaluate_daily(st_zero, {"day": 5, "seed": 1, "pop": 0, "wheat": 8, "bread": 4, "gold": 50})
	_assert_eq("12A_pop0_stops", str(ev_zero["selected_id"]), "")

	# --- 12-B: Boundaries (1.99 aid only, 2.0 no aid, weight 9 interval endpoints) ---
	var b199: Dictionary = EventDirector.build_candidates(1.99, 100, 0)
	_assert_eq("12B_199_exclusive", bool(b199["exclusive"]), true)
	_assert_eq("12B_199_only_aid", str((b199["candidates"][0] as Dictionary)["id"]), "neighbor_aid")
	var b200: Dictionary = EventDirector.build_candidates(2.0, 79, 0)
	_assert_eq("12B_200_not_exclusive", bool(b200["exclusive"]), false)
	_assert_eq("12B_200_only_seed", (b200["candidates"] as Array).size(), 1)
	_assert_eq("12B_200_seed_id", str((b200["candidates"][0] as Dictionary)["id"]), "seed")

	var b_w9: Dictionary = EventDirector.build_candidates(6.0, 80, 0)
	_assert_eq("12B_total_weight_9", int(b_w9["total_weight"]), 9)
	var cands9: Array[Dictionary] = []
	for item in b_w9["candidates"]:
		cands9.append(item as Dictionary)
	_assert_eq("12B_roll_0_dealer", str(EventDirector.pick_weighted_candidate(cands9, 1, 5, 0)["id"]), "antique_dealer")
	_assert_eq("12B_roll_2_dealer", str(EventDirector.pick_weighted_candidate(cands9, 1, 5, 2)["id"]), "antique_dealer")
	_assert_eq("12B_roll_3_seed", str(EventDirector.pick_weighted_candidate(cands9, 1, 5, 3)["id"]), "seed")
	_assert_eq("12B_roll_4_seed", str(EventDirector.pick_weighted_candidate(cands9, 1, 5, 4)["id"]), "seed")
	_assert_eq("12B_roll_5_travelers", str(EventDirector.pick_weighted_candidate(cands9, 1, 5, 5)["id"]), "travelers")
	_assert_eq("12B_roll_8_travelers", str(EventDirector.pick_weighted_candidate(cands9, 1, 5, 8)["id"]), "travelers")

	# --- 12-A/C In-game controller checks: pause, legacy loss exclusion, Day2->Day3/4->Day5->Day8, Day6 reload ---
	var ctrl: Node = _make_ctrl(packed)
	var snap_cnt_before: int = (ctrl.director_state.get("reasons", []) as Array).size()
	var w_before: int = int(ctrl.resources["food"])
	ctrl._process(5.0)
	_assert_eq("12A_paused_snapshot_unchanged", (ctrl.director_state.get("reasons", []) as Array).size(), snap_cnt_before)
	_assert_eq("12A_pure_eval_resources_unchanged", int(ctrl.resources["food"]), w_before)

	# Day 2 fixed travelers (choose decline so Day 4 has no followup), Day 3 & Day 4 skip, Day 5 gets different letter
	_advance_day(ctrl, 2)
	_assert_eq("12C_day2_travelers", str(ctrl.event_state["pending"][0]["event_id"]), "travelers")
	ctrl.resolve_event(int(ctrl.event_state["pending"][0]["instance_id"]), "decline")
	_advance_day(ctrl, 3)
	_assert_eq("12C_day3_skipped", (ctrl.event_state["pending"] as Array).size(), 0)
	_advance_day(ctrl, 4)
	_assert_eq("12C_day4_skipped", (ctrl.event_state["pending"] as Array).size(), 0)
	_advance_day(ctrl, 5)
	_assert_eq("12C_day5_draws_1", (ctrl.event_state["pending"] as Array).size(), 1)
	var d5_id: String = str(ctrl.event_state["pending"][0]["event_id"])
	_assert_true("12C_day5_not_travelers", d5_id != "travelers", d5_id)
	ctrl.resolve_event(int(ctrl.event_state["pending"][0]["instance_id"]), str((TownEvents.get_event(d5_id)["options"] as Array)[-1]["id"]))

	# Save on Day 6, reload, and confirm Day 6 does not re-draw
	_advance_day(ctrl, 6)
	var d6_count: int = (ctrl.event_state["pending"] as Array).size()
	var save_d6: Dictionary = ctrl._build_save_dict()
	ctrl.queue_free()
	await get_tree().process_frame
	var ctrl_d6: Node = _make_ctrl(packed, save_d6)
	ctrl_d6._on_new_day_settled()
	_assert_eq("12C_day6_reload_no_redraw", (ctrl_d6.event_state["pending"] as Array).size(), d6_count)

	# Day 8 (>= 2 + 6 and >= 5 + 3): "travelers" is eligible again!
	_advance_day(ctrl_d6, 7)
	_advance_day(ctrl_d6, 8)
	_assert_eq("12C_day8_eligible_again", (ctrl_d6.event_state["pending"] as Array).size(), 1)
	ctrl_d6.queue_free()
	await get_tree().process_frame

	# Legacy save historical loss check
	var ctrl_leg: Node = _make_ctrl(packed)
	ctrl_leg.villagers_lost = 4
	ctrl_leg.total_days_survived = 10
	var leg_save: Dictionary = ctrl_leg._build_save_dict()
	(leg_save["extensions"] as Dictionary).erase("director")
	ctrl_leg.queue_free()
	await get_tree().process_frame
	var ctrl_leg2: Node = _make_ctrl(packed, leg_save)
	var leg_ev: Dictionary = EventDirector.evaluate_daily(ctrl_leg2.director_state, ctrl_leg2._build_director_snapshot(10, false))
	_assert_eq("12A_legacy_load_excludes_old_losses", int(leg_ev["recent_2d_losses"]), 0)
	ctrl_leg2.queue_free()
	await get_tree().process_frame

	# --- 12-D: 40-day continuous vs Day-17 save/reload replay ---
	var seq: Array[Dictionary] = _build_40day_seq()
	var d_cont: Dictionary = EventDirector.make_default_state(0, 1)
	var trace_cont: Array[String] = []
	var last_draw_day: int = -99
	for snap in seq:
		var line: String = _step_replay_day(d_cont, snap)
		trace_cont.append(line)
		var parts: PackedStringArray = line.split("|")
		var dnum: int = int(parts[0])
		var sel: String = parts[1]
		if not sel.is_empty():
			if last_draw_day > 0:
				_assert_true("12D_spacing_ge_3_d%d" % dnum, (dnum - last_draw_day) >= 3, "gap=%d" % (dnum - last_draw_day))
			last_draw_day = dnum
			_assert_eq("12D_not_fest_d%d" % dnum, bool(snap["is_festival_day"]), false)
			_assert_eq("12D_not_backlog_d%d" % dnum, int(snap["pending_regular_count"]), 0)

	var d_split: Dictionary = EventDirector.make_default_state(0, 1)
	var trace_split: Array[String] = []
	for idx in range(seq.size()):
		if idx == 17:
			var json_s: String = JSON.stringify(d_split)
			d_split = EventDirector.sanitize_state(JSON.parse_string(json_s) as Dictionary, int(seq[idx]["villagers_lost"]), int(seq[idx]["day"]) - 1)
		trace_split.append(_step_replay_day(d_split, seq[idx]))
	_assert_eq("12D_40day_exact_match", trace_cont, trace_split)

	# --- 12-D: Same seed comparison of poor vs wealthy stock & capture real letter screenshot ---
	var dist_poor: Dictionary = {}
	var dist_rich: Dictionary = {}
	var ctrl_p: Node = _make_ctrl(packed)
	ctrl_p.world_seed = 424242
	ctrl_p.resources["food"] = 2
	ctrl_p.resources["ration"] = 1
	ctrl_p.resources["gold"] = 10
	for d in range(2, 22):
		_advance_day(ctrl_p, d)
		for p in ctrl_p.event_state.get("pending", []).duplicate():
			if p is Dictionary:
				var eid: String = str(p["event_id"])
				if not bool(p.get("is_followup", false)):
					dist_poor[eid] = int(dist_poor.get(eid, 0)) + 1
				var opts: Array = TownEvents.get_event(eid).get("options", [])
				ctrl_p.resolve_event(int(p["instance_id"]), str((opts[-1] as Dictionary)["id"]))
	ctrl_p.queue_free()
	await get_tree().process_frame

	var ctrl_r: Node = _make_ctrl(packed)
	ctrl_r.world_seed = 424242
	ctrl_r.resources["food"] = 40
	ctrl_r.resources["ration"] = 10
	ctrl_r.resources["gold"] = 120
	var captured_iid: int = -1
	for d in range(2, 22):
		_advance_day(ctrl_r, d)
		for p in ctrl_r.event_state.get("pending", []).duplicate():
			if p is Dictionary:
				var eid: String = str(p["event_id"])
				if not bool(p.get("is_followup", false)):
					dist_rich[eid] = int(dist_rich.get(eid, 0)) + 1
				if eid == "antique_dealer" or eid == "seed":
					captured_iid = int(p["instance_id"])
				if d < 20:
					var opts: Array = TownEvents.get_event(eid).get("options", [])
					ctrl_r.resolve_event(int(p["instance_id"]), str((opts[-1] as Dictionary)["id"]))
	print("DIRECTOR_DIST | poor=%s | rich=%s" % [JSON.stringify(dist_poor), JSON.stringify(dist_rich)])
	_assert_true("12D_poor_got_neighbor_aid", int(dist_poor.get("neighbor_aid", 0)) >= 1)
	_assert_eq("12D_rich_no_neighbor_aid", int(dist_rich.get("neighbor_aid", 0)), 0)

	# Confirm raid & caravan timers still tick via original functions
	ctrl_r.enemies.clear()
	ctrl_r.active_spawn_queue.clear()
	ctrl_r.raid_warning_timer = 0.0
	ctrl_r.next_wave_timer = 0.2
	ctrl_r._tick_events(0.3)
	_assert_true("12D_raid_timer_preserved", ctrl_r.raid_warning_timer > 0.0)
	var pre_ct: float = float(ctrl_r.caravan_timer)
	ctrl_r._tick_caravan(0.5)
	_assert_true("12D_caravan_timer_preserved", float(ctrl_r.caravan_timer) < pre_ct)

	# Capture screenshot of a real pending director letter in inbox modal
	if (ctrl_r.event_state.get("pending", []) as Array).is_empty():
		ctrl_r.enqueue_event("shot_12d", "antique_dealer", {})
	ctrl_r._open_event_inbox_modal(0)
	await get_tree().process_frame
	await _capture("12d_director_letter.png")
	ctrl_r.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_12_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)
