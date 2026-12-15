# Usage: godot --headless --path game res://tests/test_resident_life_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies pure resident-life rules (life_profile, grant_life, settle_life, match_life_jobs),
# controller query/grant/training/day settlement, HUD-off execution, death refunds and history
# kinds, save/load non-repeat, and old-save migration.
# Does not: Modify old tests/tools, delete files, or read/write player saves outside the isolated copy.
extends Node

const PopulationApi = preload("res://modules/population/population_api.gd")
const LifeOps = preload("res://scripts/controller/resident_life.gd")
const TRACKED_JOBS: Array[String] = ["farm", "iron_mine", "bakery"]
const V8_FIXTURE := "res://tests/fixtures/save_compat/save_v8_policy_families.json"
const V7_FIXTURE := "res://tests/fixtures/save_compat/save_v7_legacy.json"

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
	_stop_audio()
	call_deferred("_run_all")


## Mutes and releases the shared BGM/SFX streams so the headless test exits without audio leaks.
func _stop_audio() -> void:
	if SfxManager == null:
		return
	SfxManager.set_muted(true)
	SfxManager.stop_all()


func _all_strings(raw: Variant) -> bool:
	if not (raw is Array):
		return false
	for item in (raw as Array):
		if not (item is String):
			return false
	return true


func _assert_pure_profile_shape(label: String, profile: Dictionary) -> void:
	var required: Array[String] = ["preferred", "goal", "reason", "coins", "received", "spent", "last_day", "events", "train_job"]
	for key in required:
		_assert_true("%s_has_%s" % [label, key], profile.has(key), "keys=%s" % str(profile.keys()))
	_assert_true("%s_preferred_string" % label, (profile.get("preferred") is String))
	_assert_true("%s_goal_text" % label, (profile.get("goal") is String) and not str(profile.get("goal", "")).is_empty())
	_assert_true("%s_reason_text" % label, (profile.get("reason") is String) and not str(profile.get("reason", "")).is_empty())
	_assert_true("%s_coins_int" % label, (profile.get("coins") is int))
	_assert_true("%s_received_int" % label, (profile.get("received") is int))
	_assert_true("%s_spent_int" % label, (profile.get("spent") is int))
	_assert_true("%s_last_day_int" % label, (profile.get("last_day") is int))
	_assert_true("%s_events_strings" % label, _all_strings(profile.get("events")))
	_assert_true("%s_train_job_string" % label, (profile.get("train_job") is String))


func _assert_life_view(label: String, view: Dictionary) -> void:
	var required: Array[String] = ["preferred", "goal", "reason", "coins", "received", "spent", "last_day", "events", "can_grant", "grant_reason"]
	for key in required:
		_assert_true("%s_has_%s" % [label, key], view.has(key), "keys=%s" % str(view.keys()))
	_assert_true("%s_preferred_string" % label, (view.get("preferred") is String))
	_assert_true("%s_goal_text" % label, (view.get("goal") is String) and not str(view.get("goal", "")).is_empty())
	_assert_true("%s_reason_text" % label, (view.get("reason") is String) and not str(view.get("reason", "")).is_empty())
	_assert_true("%s_coins_int" % label, (view.get("coins") is int))
	_assert_true("%s_received_int" % label, (view.get("received") is int))
	_assert_true("%s_spent_int" % label, (view.get("spent") is int))
	_assert_true("%s_last_day_int" % label, (view.get("last_day") is int))
	_assert_true("%s_events_strings" % label, _all_strings(view.get("events")))
	_assert_true("%s_can_grant_bool" % label, (view.get("can_grant") is bool))
	_assert_true("%s_grant_reason_string" % label, (view.get("grant_reason") is String))
	if view.has("train_job"):
		_assert_true("%s_train_job_string" % label, (view.get("train_job") is String))


func _make_person(
	rid: int,
	trait_id: String = "",
	talent_id: String = "",
	xp: Dictionary = {},
	child: bool = false,
	available: bool = true,
	job: String = "",
	needs_rest: bool = false,
	preferred: String = ""
) -> Dictionary:
	return {
		"rid": rid,
		"trait": trait_id,
		"talent": talent_id,
		"xp": xp.duplicate(true),
		"child": child,
		"available": available,
		"job": job,
		"needs_rest": needs_rest,
		"preferred": preferred,
	}


func _make_ctrl(packed: PackedScene, save_dict: Dictionary = {}, headless_before_add: bool = false) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		GameData.cached_save_data = JSON.parse_string(JSON.stringify(save_dict)) as Dictionary
		GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	if headless_before_add:
		ctrl.is_headless_sim = true
	add_child(ctrl)
	ctrl.time_scale = 0.0
	return ctrl


func _roundtrip_save(ctrl: Node) -> Dictionary:
	var out_dict: Dictionary = ctrl._build_save_dict()
	var parsed: Variant = JSON.parse_string(JSON.stringify(out_dict))
	return parsed as Dictionary if parsed is Dictionary else {}


func _read_fixture_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var txt := f.get_as_text()
	f.close()
	return txt


func _prepare_resident(v: Node2D, trait_id: String, talent_id: String, xp: Dictionary = {}) -> void:
	v.trait_id = trait_id
	v.talent_id = talent_id
	for key in v.job_xp.keys():
		v.job_xp[key] = int(xp.get(str(key), 0))
	for key in xp.keys():
		if not v.job_xp.has(str(key)):
			v.job_xp[str(key)] = int(xp[key])
	v.energy = 100.0
	v.hunger = 100.0
	v.thirst = 100.0
	v.is_sick = false
	v.is_hiding = false
	v.hp = float(v.max_hp)
	v.state = v.State.IDLE


func _personal_gold_total(ctrl: Node) -> int:
	var total := 0
	for rec_v in ctrl.life_state.values():
		if rec_v is Dictionary:
			total += int((rec_v as Dictionary).get("coins", 0))
	return total


func _total_gold(ctrl: Node) -> int:
	return int(ctrl.resources.get("gold", 0)) + _personal_gold_total(ctrl)


func _history_count(ctrl: Node, kind: String) -> int:
	var count := 0
	var entries_v: Variant = ctrl.history_state.get("entries", [])
	if not (entries_v is Array):
		return 0
	for item in (entries_v as Array):
		if item is Dictionary and str((item as Dictionary).get("kind", "")) == kind:
			count += 1
	return count


func _run_all() -> void:
	if PillowfortStorage != null:
		await PillowfortStorage.clear()
	var packed: PackedScene = load("res://scenes/main.tscn")
	_run_pure_rule_tests()
	await _run_controller_grant_readonly_tests(packed)
	await _run_controller_training_tests(packed)
	await _run_controller_manual_assignment_tests(packed)
	await _run_controller_headless_tests(packed)
	await _run_close_account_refund_tests(packed)
	await _run_save_load_and_legacy_tests(packed)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	_stop_audio()
	if PillowfortStorage != null:
		await PillowfortStorage.clear()
	for _i in range(3):
		await get_tree().process_frame
	_stop_audio()
	if _failures.is_empty():
		print("ALL_RESIDENT_LIFE_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)


func _run_pure_rule_tests() -> void:
	# --- life_profile: shape, trait/talent preference, child, input immutability ---
	var p_farm: Dictionary = _make_person(1, "industrious", "green_thumb")
	var p_farm_snapshot: Dictionary = p_farm.duplicate(true)
	var base_profile: Dictionary = PopulationApi.life_profile(p_farm, 1)
	_assert_pure_profile_shape("PURE_profile_base", base_profile)
	_assert_eq("PURE_profile_trait_talent_preferred", str(base_profile["preferred"]), "farm")
	_assert_eq("PURE_profile_initial_coins", int(base_profile["coins"]), 0)
	_assert_eq("PURE_profile_initial_received", int(base_profile["received"]), 0)
	_assert_eq("PURE_profile_initial_spent", int(base_profile["spent"]), 0)
	_assert_eq("PURE_profile_initial_train_empty", str(base_profile["train_job"]), "")
	_assert_eq("PURE_profile_initial_events_empty", (base_profile["events"] as Array).size(), 0)
	_assert_eq("PURE_profile_input_person_unchanged", p_farm, p_farm_snapshot)

	var trait_expect: Dictionary = {
		"industrious": "farm",
		"sweet_tooth": "bakery",
		"gourmet": "bakery",
		"artisan": "bakery",
		"scholar": "farm",
		"guardian": "iron_mine",
	}
	for tid in trait_expect.keys():
		var tid_s: String = str(tid)
		var tp: Dictionary = PopulationApi.life_profile(_make_person(2, tid_s, ""), 1)
		_assert_eq("PURE_trait_%s" % tid_s, str(tp["preferred"]), str(trait_expect[tid]))
		_assert_true("PURE_trait_%s_allowed" % tid_s, TRACKED_JOBS.has(str(tp["preferred"])))

	var talent_expect: Dictionary = {
		"green_thumb": "farm",
		"ore_sense": "iron_mine",
		"artisan": "bakery",
	}
	for tid in talent_expect.keys():
		var tid_s: String = str(tid)
		var tp: Dictionary = PopulationApi.life_profile(_make_person(3, "unknown_trait", tid_s), 1)
		_assert_eq("PURE_talent_%s" % tid_s, str(tp["preferred"]), str(talent_expect[tid]))

	_assert_eq("PURE_conflict_sweet_green", str(PopulationApi.life_profile(_make_person(4, "sweet_tooth", "green_thumb"), 1)["preferred"]), "farm")
	_assert_eq("PURE_conflict_industrious_ore", str(PopulationApi.life_profile(_make_person(5, "industrious", "ore_sense"), 1)["preferred"]), "iron_mine")
	var override_profile: Dictionary = PopulationApi.life_profile(
		_make_person(6, "industrious", "green_thumb", {}, false, true, "", false, "bakery"), 1
	)
	_assert_eq("PURE_profile_recorded_preferred", str(override_profile["preferred"]), "bakery")
	var child_person: Dictionary = _make_person(7, "industrious", "green_thumb", {}, true, true, "farm", false, "farm")
	var child_profile: Dictionary = PopulationApi.life_profile(child_person, 1)
	_assert_pure_profile_shape("PURE_profile_child", child_profile)
	_assert_eq("PURE_profile_child_preferred_empty", str(child_profile["preferred"]), "")
	_assert_eq("PURE_profile_day7_same_pref", str(PopulationApi.life_profile(p_farm, 7)["preferred"]), "farm")

	# --- grant_life: 5 gold per grant, fresh record, no input mutation ---
	var prev0: Dictionary = base_profile.duplicate(true)
	var g1: Dictionary = PopulationApi.grant_life(base_profile, p_farm, 1)
	_assert_pure_profile_shape("PURE_grant_day1", g1)
	_assert_eq("PURE_grant_day1_coins", int(g1["coins"]), 5)
	_assert_eq("PURE_grant_day1_received", int(g1["received"]), 5)
	_assert_eq("PURE_grant_day1_spent0", int(g1["spent"]), 0)
	_assert_eq("PURE_grant_day1_train_empty", str(g1["train_job"]), "")
	_assert_eq("PURE_grant_day1_preferred", str(g1["preferred"]), "farm")
	_assert_eq("PURE_grant_day1_event_added", (g1["events"] as Array).size(), 1)
	_assert_eq("PURE_grant_input_previous_unchanged", base_profile, prev0)
	_assert_eq("PURE_grant_input_person_unchanged", p_farm, p_farm_snapshot)
	var g1_snapshot: Dictionary = g1.duplicate(true)
	var g2: Dictionary = PopulationApi.grant_life(g1, p_farm, 2)
	_assert_eq("PURE_grant_day2_coins10", int(g2["coins"]), 10)
	_assert_eq("PURE_grant_day2_received10", int(g2["received"]), 10)
	_assert_eq("PURE_grant_day2_spent0", int(g2["spent"]), 0)
	_assert_eq("PURE_grant_day2_train_empty", str(g2["train_job"]), "")
	_assert_eq("PURE_grant_day1_unchanged_after_second", g1, g1_snapshot)
	var g_empty: Dictionary = PopulationApi.grant_life({}, p_farm, 3)
	_assert_pure_profile_shape("PURE_grant_empty_previous", g_empty)
	_assert_eq("PURE_grant_empty_coins5", int(g_empty["coins"]), 5)
	_assert_eq("PURE_grant_empty_received5", int(g_empty["received"]), 5)

	# --- settle_life: 3 gold -> 1 XP via train_job on next day, idempotent and pure ---
	var p_worker: Dictionary = _make_person(11, "industrious", "green_thumb", {"farm": 0, "iron_mine": 0, "bakery": 0}, false, true, "farm", false)
	var worker_snapshot: Dictionary = p_worker.duplicate(true)
	var worker_profile: Dictionary = PopulationApi.life_profile(p_worker, 1)
	var funded: Dictionary = PopulationApi.grant_life(worker_profile, p_worker, 1)
	var funded_snapshot: Dictionary = funded.duplicate(true)
	var settled: Dictionary = PopulationApi.settle_life(funded, p_worker, 2)
	_assert_pure_profile_shape("PURE_settle_train", settled)
	_assert_eq("PURE_settle_train_job", str(settled["train_job"]), "farm")
	_assert_eq("PURE_settle_coins_after_spend", int(settled["coins"]), 2)
	_assert_eq("PURE_settle_spent3", int(settled["spent"]), 3)
	_assert_eq("PURE_settle_received5", int(settled["received"]), 5)
	_assert_eq("PURE_settle_last_day", int(settled["last_day"]), 2)
	_assert_eq("PURE_settle_event_added", (settled["events"] as Array).size(), (funded["events"] as Array).size() + 1)
	_assert_eq("PURE_settle_input_previous_unchanged", funded, funded_snapshot)
	_assert_eq("PURE_settle_input_person_unchanged", p_worker, worker_snapshot)
	var settled_snapshot: Dictionary = settled.duplicate(true)
	var settled_again: Dictionary = PopulationApi.settle_life(settled, p_worker, 2)
	_assert_eq("PURE_settle_same_day_train_empty", str(settled_again["train_job"]), "")
	_assert_eq("PURE_settle_same_day_coins", int(settled_again["coins"]), 2)
	_assert_eq("PURE_settle_same_day_spent", int(settled_again["spent"]), 3)
	_assert_eq("PURE_settle_same_day_last_day", int(settled_again["last_day"]), 2)
	_assert_eq("PURE_settle_same_day_events_same", settled_again["events"], settled["events"])
	_assert_eq("PURE_settle_repeat_previous_unchanged", settled, settled_snapshot)
	var earlier: Dictionary = PopulationApi.settle_life(settled, p_worker, 1)
	_assert_eq("PURE_settle_earlier_day_no_train", str(earlier["train_job"]), "")
	_assert_eq("PURE_settle_earlier_day_coins", int(earlier["coins"]), 2)
	var day3: Dictionary = PopulationApi.settle_life(settled, p_worker, 3)
	_assert_eq("PURE_settle_no_coins_no_train", str(day3["train_job"]), "")
	_assert_eq("PURE_settle_no_coins_coins2", int(day3["coins"]), 2)
	_assert_eq("PURE_settle_no_coins_spent3", int(day3["spent"]), 3)
	_assert_eq("PURE_settle_no_coins_last_day3", int(day3["last_day"]), 3)
	var day3_snapshot: Dictionary = day3.duplicate(true)
	var granted_after: Dictionary = PopulationApi.grant_life(day3, p_worker, 3)
	_assert_eq("PURE_grant_after_settle_coins7", int(granted_after["coins"]), 7)
	_assert_eq("PURE_grant_after_settle_received10", int(granted_after["received"]), 10)
	var day4: Dictionary = PopulationApi.settle_life(granted_after, p_worker, 4)
	_assert_eq("PURE_settle_second_train_job", str(day4["train_job"]), "farm")
	_assert_eq("PURE_settle_second_train_coins4", int(day4["coins"]), 4)
	_assert_eq("PURE_settle_second_train_spent6", int(day4["spent"]), 6)
	_assert_eq("PURE_settle_second_train_received10", int(day4["received"]), 10)
	_assert_eq("PURE_grant_settle_prev_unchanged", day3, day3_snapshot)
	var settled_empty: Dictionary = PopulationApi.settle_life({}, p_worker, 2)
	_assert_pure_profile_shape("PURE_settle_empty_previous", settled_empty)
	_assert_eq("PURE_settle_empty_no_train", str(settled_empty["train_job"]), "")
	_assert_eq("PURE_settle_empty_coins0", int(settled_empty["coins"]), 0)
	_assert_eq("PURE_settle_empty_last_day2", int(settled_empty["last_day"]), 2)

	# --- settle_life eligibility gates ---
	var gate_specs: Array = [
		["child", _make_person(20, "industrious", "green_thumb", {}, true, true, "farm", false)],
		["unavailable", _make_person(21, "industrious", "green_thumb", {}, false, false, "farm", false)],
		["needs_rest", _make_person(22, "industrious", "green_thumb", {}, false, true, "farm", true)],
		["wrong_job", _make_person(23, "industrious", "green_thumb", {}, false, true, "bakery", false)],
	]
	for spec_v in gate_specs:
		var spec: Array = spec_v
		var gate_label: String = str(spec[0])
		var gate_person: Dictionary = spec[1]
		var gate_profile: Dictionary = PopulationApi.life_profile(gate_person, 1)
		if gate_label == "child":
			_assert_eq("PURE_gate_child_preferred_empty", str(gate_profile["preferred"]), "")
		else:
			_assert_eq("PURE_gate_%s_preferred_farm" % gate_label, str(gate_profile["preferred"]), "farm")
		var gate_person_before: Dictionary = gate_person.duplicate(true)
		var gate_prev: Dictionary = PopulationApi.grant_life(gate_profile, gate_person, 1)
		var gate_prev_before: Dictionary = gate_prev.duplicate(true)
		var gate_res: Dictionary = PopulationApi.settle_life(gate_prev, gate_person, 2)
		_assert_pure_profile_shape("PURE_gate_%s" % gate_label, gate_res)
		_assert_eq("PURE_gate_%s_train_empty" % gate_label, str(gate_res["train_job"]), "")
		_assert_eq("PURE_gate_%s_coins5" % gate_label, int(gate_res["coins"]), 5)
		_assert_eq("PURE_gate_%s_spent0" % gate_label, int(gate_res["spent"]), 0)
		_assert_eq("PURE_gate_%s_input_person_unchanged" % gate_label, gate_person, gate_person_before)
		_assert_eq("PURE_gate_%s_input_prev_unchanged" % gate_label, gate_prev, gate_prev_before)

	var p14: Dictionary = _make_person(30, "industrious", "green_thumb", {"farm": 14, "iron_mine": 0, "bakery": 0}, false, true, "farm", false)
	var prev14: Dictionary = PopulationApi.grant_life(PopulationApi.life_profile(p14, 1), p14, 1)
	var res14: Dictionary = PopulationApi.settle_life(prev14, p14, 2)
	_assert_eq("PURE_xp14_trains", str(res14["train_job"]), "farm")
	_assert_eq("PURE_xp14_coins2", int(res14["coins"]), 2)
	var p15: Dictionary = _make_person(31, "industrious", "green_thumb", {"farm": 15, "iron_mine": 0, "bakery": 0}, false, true, "farm", false)
	var prev15: Dictionary = PopulationApi.grant_life(PopulationApi.life_profile(p15, 1), p15, 1)
	var res15: Dictionary = PopulationApi.settle_life(prev15, p15, 2)
	_assert_eq("PURE_xp15_no_train", str(res15["train_job"]), "")
	_assert_eq("PURE_xp15_coins5", int(res15["coins"]), 5)
	_assert_eq("PURE_xp15_spent0", int(res15["spent"]), 0)
	var p_other: Dictionary = _make_person(32, "industrious", "green_thumb", {"farm": 0, "iron_mine": 0, "bakery": 15}, false, true, "farm", false)
	var prev_other: Dictionary = PopulationApi.grant_life(PopulationApi.life_profile(p_other, 1), p_other, 1)
	var res_other: Dictionary = PopulationApi.settle_life(prev_other, p_other, 2)
	_assert_eq("PURE_other_job_xp15_trains_preferred", str(res_other["train_job"]), "farm")
	_assert_eq("PURE_other_job_xp_pref_coins2", int(res_other["coins"]), 2)

	# --- match_life_jobs: trait/talent, child, competition, manual/preferred, int map ---
	var slots: Array = [
		{"bid": 101, "type": "farm"},
		{"bid": 202, "type": "iron_mine"},
		{"bid": 303, "type": "bakery"},
		{"bid": 404, "type": "warehouse"},
		{"bid": 101, "type": "farm"},
	]
	var people: Array = [
		_make_person(1, "industrious", "", {}, false, true, "", false),
		_make_person(2, "guardian", "", {}, false, true, "", false),
		_make_person(3, "sweet_tooth", "", {}, false, true, "", false),
		_make_person(4, "industrious", "green_thumb", {}, true, true, "farm", false),
		_make_person(5, "industrious", "green_thumb", {}, false, false, "farm", false),
		_make_person(6, "scholar", "", {}, false, true, "", false),
	]
	var slots_snapshot: Array = slots.duplicate(true)
	var people_snapshot: Array = people.duplicate(true)
	var matched: Dictionary = PopulationApi.match_life_jobs(people, slots)
	_assert_eq("PURE_match_trait_talent_result", matched, {1: 101, 2: 202, 3: 303})
	_assert_eq("PURE_match_excludes_child", matched.has(4), false)
	_assert_eq("PURE_match_excludes_unavailable", matched.has(5), false)
	_assert_eq("PURE_match_ignores_untracked_slot", matched.values().has(404), false)
	for rid_key in matched.keys():
		_assert_true("PURE_match_key_int_%s" % str(rid_key), (rid_key is int))
		_assert_true("PURE_match_val_int_%s" % str(rid_key), (matched[rid_key] is int))
	_assert_eq("PURE_match_slots_input_unchanged", slots, slots_snapshot)
	_assert_eq("PURE_match_people_input_unchanged", people, people_snapshot)
	_assert_eq("PURE_match_empty_people", PopulationApi.match_life_jobs([], slots), {})
	_assert_eq("PURE_match_empty_slots", PopulationApi.match_life_jobs(people, []), {})
	_assert_eq("PURE_match_untracked_only", PopulationApi.match_life_jobs(people, [{"bid": 404, "type": "warehouse"}]), {})

	var strong: Dictionary = _make_person(11, "industrious", "green_thumb", {"farm": 4, "iron_mine": 0, "bakery": 0}, false, true, "farm", false)
	var weak: Dictionary = _make_person(10, "industrious", "", {"farm": 0, "iron_mine": 0, "bakery": 0}, false, true, "farm", false)
	var one_farm: Array = [{"bid": 50, "type": "farm"}]
	_assert_eq("PURE_match_competition_higher_score_wins", PopulationApi.match_life_jobs([weak, strong], one_farm), {11: 50})
	var two_farms: Array = [{"bid": 50, "type": "farm"}, {"bid": 60, "type": "farm"}]
	_assert_eq("PURE_match_competition_two_slots", PopulationApi.match_life_jobs([weak, strong], two_farms), {11: 50, 10: 60})
	var tie_a: Dictionary = _make_person(20, "industrious", "", {}, false, true, "", false)
	var tie_b: Dictionary = _make_person(21, "industrious", "", {}, false, true, "", false)
	_assert_eq("PURE_match_competition_tie_lower_rid_wins", PopulationApi.match_life_jobs([tie_b, tie_a], one_farm), {20: 50})

	var manual_person: Dictionary = _make_person(30, "", "", {"farm": 0, "iron_mine": 0, "bakery": 0}, false, true, "bakery", false, "")
	_assert_eq("PURE_manual_current_job_preferred", str(PopulationApi.life_profile(manual_person, 1)["preferred"]), "bakery")
	var manual_slots: Array = [{"bid": 101, "type": "farm"}, {"bid": 303, "type": "bakery"}]
	_assert_eq("PURE_manual_job_matched_bakery", PopulationApi.match_life_jobs([manual_person], manual_slots), {30: 303})
	var pref_person: Dictionary = _make_person(31, "", "", {"farm": 0, "iron_mine": 0, "bakery": 0}, false, true, "", false, "iron_mine")
	var pref_slots: Array = [{"bid": 101, "type": "farm"}, {"bid": 202, "type": "iron_mine"}]
	_assert_eq("PURE_preferred_override_match_iron", PopulationApi.match_life_jobs([pref_person], pref_slots), {31: 202})


func _run_controller_grant_readonly_tests(packed: PackedScene) -> void:
	var ctrl: Node = _make_ctrl(packed)
	var v: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_grant_setup_villager", v != null)
	if v == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v, "industrious", "green_thumb")
	ctrl.resources["gold"] = 20
	ctrl.total_days_survived = 1
	ctrl.day_in_season = 1
	ctrl.life_state = {}
	ctrl.hud_layer.visible = false

	var state_before: Dictionary = ctrl.life_state.duplicate(true)
	var gold_before: int = int(ctrl.resources["gold"])
	var q0: Dictionary = ctrl.get_resident_life(1)
	_assert_life_view("CTRL_query_fresh", q0)
	_assert_eq("CTRL_query_fresh_preferred", str(q0.get("preferred", "")), "farm")
	_assert_eq("CTRL_query_fresh_can_grant", bool(q0.get("can_grant", false)), true)
	_assert_eq("CTRL_query_fresh_grant_reason_empty", str(q0.get("grant_reason", "")), "")
	_assert_eq("CTRL_query_fresh_does_not_create_state", ctrl.life_state, state_before)
	_assert_eq("CTRL_query_fresh_does_not_touch_gold", int(ctrl.resources["gold"]), gold_before)
	_assert_eq("CTRL_query_fresh_does_not_touch_xp", int(v.job_xp["farm"]), 0)

	var grant1: Dictionary = ctrl.grant_resident_fund(1)
	_assert_true("CTRL_grant_result_keys", grant1.has("ok") and grant1.has("reason"))
	_assert_true("CTRL_grant_result_types", (grant1["ok"] is bool) and (grant1["reason"] is String))
	_assert_eq("CTRL_grant_day1_ok", bool(grant1.get("ok", false)), true)
	_assert_true("CTRL_grant_day1_reason_text", str(grant1.get("reason", "")).length() > 0)
	_assert_eq("CTRL_grant_day1_treasury_debit", int(ctrl.resources["gold"]), 15)
	_assert_eq("CTRL_grant_day1_total_conserved", _total_gold(ctrl), 20)
	var q1: Dictionary = ctrl.get_resident_life(1)
	_assert_life_view("CTRL_query_after_grant", q1)
	_assert_eq("CTRL_query_after_grant_coins5", int(q1.get("coins", 0)), 5)
	_assert_eq("CTRL_query_after_grant_received5", int(q1.get("received", 0)), 5)
	_assert_eq("CTRL_query_after_grant_spent0", int(q1.get("spent", 0)), 0)
	_assert_eq("CTRL_query_after_grant_can_grant_false", bool(q1.get("can_grant", true)), false)
	_assert_true("CTRL_query_after_grant_reason_text", str(q1.get("grant_reason", "")).length() > 0)
	_assert_eq("CTRL_grant_history_grant_count1", _history_count(ctrl, "study_grant"), 1)

	var stored_snapshot: Dictionary = ctrl.life_state.duplicate(true)
	q1["coins"] = 999
	q1["preferred"] = "bakery"
	(q1["events"] as Array).append("tampered")
	_assert_eq("CTRL_query_mutation_does_not_change_state", ctrl.life_state, stored_snapshot)
	var q1b: Dictionary = ctrl.get_resident_life(1)
	_assert_eq("CTRL_query_after_tamper_coins5", int(q1b.get("coins", -1)), 5)
	_assert_eq("CTRL_query_after_tamper_preferred", str(q1b.get("preferred", "")), "farm")
	_assert_eq("CTRL_query_after_tamper_events_size", (q1b.get("events", []) as Array).size(), 1)

	var dup: Dictionary = ctrl.grant_resident_fund(1)
	_assert_eq("CTRL_grant_same_day_rejected", bool(dup.get("ok", true)), false)
	_assert_true("CTRL_grant_same_day_reason", str(dup.get("reason", "")).length() > 0)
	_assert_eq("CTRL_grant_same_day_gold_unchanged", int(ctrl.resources["gold"]), 15)
	_assert_eq("CTRL_grant_same_day_coins_unchanged", int(ctrl.get_resident_life(1).get("coins", 0)), 5)
	_assert_eq("CTRL_grant_same_day_history_unchanged", _history_count(ctrl, "study_grant"), 1)
	_assert_eq("CTRL_grant_same_day_total_conserved", _total_gold(ctrl), 20)

	ctrl.total_days_survived = 2
	ctrl.day_in_season = 2
	_assert_eq("CTRL_grant_next_day_can_grant", bool(ctrl.get_resident_life(1).get("can_grant", false)), true)
	var grant2: Dictionary = ctrl.grant_resident_fund(1)
	_assert_eq("CTRL_grant_day2_ok", bool(grant2.get("ok", false)), true)
	_assert_eq("CTRL_grant_day2_gold10", int(ctrl.resources["gold"]), 10)
	_assert_eq("CTRL_grant_day2_coins10", int(ctrl.get_resident_life(1).get("coins", 0)), 10)
	_assert_eq("CTRL_grant_day2_received10", int(ctrl.get_resident_life(1).get("received", 0)), 10)
	_assert_eq("CTRL_grant_day2_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_grant_day2_history_count2", _history_count(ctrl, "study_grant"), 2)
	var dup2: Dictionary = ctrl.grant_resident_fund(1)
	_assert_eq("CTRL_grant_day2_second_rejected", bool(dup2.get("ok", true)), false)
	_assert_eq("CTRL_grant_day2_second_gold10", int(ctrl.resources["gold"]), 10)

	ctrl.total_days_survived = 3
	ctrl.day_in_season = 3
	ctrl.resources["gold"] = 4
	var insufficient_snapshot: Dictionary = ctrl.life_state.duplicate(true)
	var q_low: Dictionary = ctrl.get_resident_life(1)
	_assert_eq("CTRL_grant_insufficient_can_grant_false", bool(q_low.get("can_grant", true)), false)
	_assert_true("CTRL_grant_insufficient_query_reason", str(q_low.get("grant_reason", "")).length() > 0)
	var low: Dictionary = ctrl.grant_resident_fund(1)
	_assert_eq("CTRL_grant_insufficient_rejected", bool(low.get("ok", true)), false)
	_assert_true("CTRL_grant_insufficient_reason", str(low.get("reason", "")).length() > 0)
	_assert_eq("CTRL_grant_insufficient_gold_kept4", int(ctrl.resources["gold"]), 4)
	_assert_eq("CTRL_grant_insufficient_state_unchanged", ctrl.life_state, insufficient_snapshot)
	_assert_eq("CTRL_grant_insufficient_history_unchanged", _history_count(ctrl, "study_grant"), 2)

	ctrl.resources["gold"] = 5
	var exact_total: int = _total_gold(ctrl)
	var exact: Dictionary = ctrl.grant_resident_fund(1)
	_assert_eq("CTRL_grant_exact5_ok", bool(exact.get("ok", false)), true)
	_assert_eq("CTRL_grant_exact5_gold0", int(ctrl.resources["gold"]), 0)
	_assert_eq("CTRL_grant_exact5_total_conserved", _total_gold(ctrl), exact_total)
	_assert_eq("CTRL_grant_exact5_coins15", int(ctrl.get_resident_life(1).get("coins", 0)), 15)
	_assert_eq("CTRL_grant_exact5_history_count3", _history_count(ctrl, "study_grant"), 3)

	var child: Node2D = ctrl._spawn_villager("TestChild", ctrl.get_town_center_pos(), "industrious", 0, 0, "green_thumb", {}, int(ctrl.total_days_survived))
	_assert_eq("CTRL_child_is_child", child.is_child(), true)
	var child_rid: int = int(child.resident_id)
	var child_view: Dictionary = ctrl.get_resident_life(child_rid)
	_assert_life_view("CTRL_child_view", child_view)
	_assert_eq("CTRL_child_preferred_empty", str(child_view.get("preferred", "x")), "")
	_assert_eq("CTRL_child_can_grant_false", bool(child_view.get("can_grant", true)), false)
	_assert_true("CTRL_child_grant_reason_text", str(child_view.get("grant_reason", "")).length() > 0)
	var gold_before_child: int = int(ctrl.resources["gold"])
	var child_grant: Dictionary = ctrl.grant_resident_fund(child_rid)
	_assert_eq("CTRL_child_grant_rejected", bool(child_grant.get("ok", true)), false)
	_assert_eq("CTRL_child_grant_gold_unchanged", int(ctrl.resources["gold"]), gold_before_child)
	var missing_view: Dictionary = ctrl.get_resident_life(99999)
	_assert_eq("CTRL_missing_view_can_grant_false", bool(missing_view.get("can_grant", true)), false)
	_assert_true("CTRL_missing_view_reason_text", str(missing_view.get("grant_reason", "")).length() > 0)
	var missing_grant: Dictionary = ctrl.grant_resident_fund(99999)
	_assert_eq("CTRL_missing_grant_rejected", bool(missing_grant.get("ok", true)), false)
	_assert_true("CTRL_missing_grant_reason_text", str(missing_grant.get("reason", "")).length() > 0)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_controller_training_tests(packed: PackedScene) -> void:
	var ctrl: Node = _make_ctrl(packed)
	var v: Node2D = ctrl.get_villager_by_resident_id(1)
	_prepare_resident(v, "industrious", "green_thumb")
	var rid: int = int(v.resident_id)
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_train_farm_spawned", farm_bid != -1)
	var assign_res: Dictionary = ctrl.assign_villager_to_building(rid, farm_bid, true)
	_assert_eq("CTRL_train_manual_assign_ok", bool(assign_res.get("ok", false)), true)
	_assert_eq("CTRL_train_job_type", str(v.job_type), "farm")
	ctrl.resources["gold"] = 20
	ctrl.total_days_survived = 1
	ctrl.day_in_season = 1
	ctrl.life_state = {}
	ctrl.event_state["last_day"] = 1
	_assert_eq("CTRL_train_preferred_farm", str(ctrl.get_resident_life(rid).get("preferred", "")), "farm")
	_assert_eq("CTRL_train_initial_total", _total_gold(ctrl), 20)

	var grant1: Dictionary = ctrl.grant_resident_fund(rid)
	_assert_eq("CTRL_train_day1_grant_ok", bool(grant1.get("ok", false)), true)
	_assert_eq("CTRL_train_day1_gold15", int(ctrl.resources["gold"]), 15)
	_assert_eq("CTRL_train_day1_coins5", int(ctrl.get_resident_life(rid).get("coins", 0)), 5)
	_assert_eq("CTRL_train_day1_xp0", int(v.job_xp["farm"]), 0)
	_assert_eq("CTRL_train_day1_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_train_day1_grant_history1", _history_count(ctrl, "study_grant"), 1)

	ctrl.total_days_survived = 2
	ctrl.day_in_season = 2
	var settled_day2: bool = LifeOps.settle_day(ctrl, 2)
	_assert_eq("CTRL_train_day2_settle_changed", settled_day2, true)
	var view_day2: Dictionary = ctrl.get_resident_life(rid)
	_assert_life_view("CTRL_train_day2_view", view_day2)
	_assert_eq("CTRL_train_day2_coins2", int(view_day2.get("coins", 0)), 2)
	_assert_eq("CTRL_train_day2_spent3", int(view_day2.get("spent", 0)), 3)
	_assert_eq("CTRL_train_day2_received5", int(view_day2.get("received", 0)), 5)
	_assert_eq("CTRL_train_day2_last_day2", int(view_day2.get("last_day", 0)), 2)
	_assert_eq("CTRL_train_day2_preferred", str(view_day2.get("preferred", "")), "farm")
	_assert_eq("CTRL_train_day2_xp1", int(v.job_xp["farm"]), 1)
	_assert_eq("CTRL_train_day2_gold18", int(ctrl.resources["gold"]), 18)
	_assert_eq("CTRL_train_day2_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_train_day2_fee_history1", _history_count(ctrl, "study_fee"), 1)
	_assert_eq("CTRL_train_day2_grant_history_unchanged", _history_count(ctrl, "study_grant"), 1)
	var before_repeat: Dictionary = ctrl.life_state.duplicate(true)
	var gold_before_repeat: int = int(ctrl.resources["gold"])
	var repeat_day2: bool = LifeOps.settle_day(ctrl, 2)
	_assert_eq("CTRL_train_day2_repeat_false", repeat_day2, false)
	_assert_eq("CTRL_train_day2_repeat_state_unchanged", ctrl.life_state, before_repeat)
	_assert_eq("CTRL_train_day2_repeat_gold_unchanged", int(ctrl.resources["gold"]), gold_before_repeat)
	_assert_eq("CTRL_train_day2_repeat_xp1", int(v.job_xp["farm"]), 1)
	_assert_eq("CTRL_train_day2_repeat_fee_history1", _history_count(ctrl, "study_fee"), 1)

	ctrl.total_days_survived = 3
	ctrl.day_in_season = 3
	var settled_day3: bool = LifeOps.settle_day(ctrl, 3)
	_assert_eq("CTRL_train_day3_settle_changed", settled_day3, true)
	_assert_eq("CTRL_train_day3_xp_still1", int(v.job_xp["farm"]), 1)
	_assert_eq("CTRL_train_day3_coins2", int(ctrl.get_resident_life(rid).get("coins", 0)), 2)
	_assert_eq("CTRL_train_day3_spent3", int(ctrl.get_resident_life(rid).get("spent", 0)), 3)
	_assert_eq("CTRL_train_day3_gold18", int(ctrl.resources["gold"]), 18)
	_assert_eq("CTRL_train_day3_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_train_day3_fee_history1", _history_count(ctrl, "study_fee"), 1)
	_assert_eq("CTRL_train_day3_repeat_false", LifeOps.settle_day(ctrl, 3), false)

	var grant_day3: Dictionary = ctrl.grant_resident_fund(rid)
	_assert_eq("CTRL_train_day3_grant_ok", bool(grant_day3.get("ok", false)), true)
	_assert_eq("CTRL_train_day3_gold13", int(ctrl.resources["gold"]), 13)
	_assert_eq("CTRL_train_day3_coins7", int(ctrl.get_resident_life(rid).get("coins", 0)), 7)
	_assert_eq("CTRL_train_day3_received10", int(ctrl.get_resident_life(rid).get("received", 0)), 10)
	_assert_eq("CTRL_train_day3_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_train_day3_grant_history2", _history_count(ctrl, "study_grant"), 2)
	ctrl.total_days_survived = 4
	ctrl.day_in_season = 4
	var settled_day4: bool = LifeOps.settle_day(ctrl, 4)
	_assert_eq("CTRL_train_day4_settle_changed", settled_day4, true)
	_assert_eq("CTRL_train_day4_xp2", int(v.job_xp["farm"]), 2)
	_assert_eq("CTRL_train_day4_coins4", int(ctrl.get_resident_life(rid).get("coins", 0)), 4)
	_assert_eq("CTRL_train_day4_spent6", int(ctrl.get_resident_life(rid).get("spent", 0)), 6)
	_assert_eq("CTRL_train_day4_received10", int(ctrl.get_resident_life(rid).get("received", 0)), 10)
	_assert_eq("CTRL_train_day4_gold16", int(ctrl.resources["gold"]), 16)
	_assert_eq("CTRL_train_day4_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_train_day4_fee_history2", _history_count(ctrl, "study_fee"), 2)
	_assert_eq("CTRL_train_day4_repeat_false", LifeOps.settle_day(ctrl, 4), false)
	_assert_eq("CTRL_train_day4_repeat_xp2", int(v.job_xp["farm"]), 2)
	_assert_eq("CTRL_train_day4_repeat_gold16", int(ctrl.resources["gold"]), 16)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_controller_manual_assignment_tests(packed: PackedScene) -> void:
	var ctrl: Node = _make_ctrl(packed)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	var v2: Node2D = ctrl.get_villager_by_resident_id(2)
	var v3: Node2D = ctrl.get_villager_by_resident_id(3)
	_prepare_resident(v1, "industrious", "green_thumb")
	_prepare_resident(v2, "guardian", "ore_sense")
	_prepare_resident(v3, "sweet_tooth", "artisan")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	var mine_bid: int = ctrl._spawn_building("iron_mine", Vector2i(5, 2), true)
	var bakery_bid: int = ctrl._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_manual_buildings_spawned", farm_bid != -1 and mine_bid != -1 and bakery_bid != -1)
	ctrl.people_state["assignments"] = []
	v1.assign_job(-1, "")
	v2.assign_job(-1, "")
	v3.assign_job(-1, "")
	ctrl._sync_villager_jobs()
	_assert_eq("CTRL_auto_match_v1_farm", str(v1.job_type), "farm")
	_assert_eq("CTRL_auto_match_v2_iron_mine", str(v2.job_type), "iron_mine")
	_assert_eq("CTRL_auto_match_v3_bakery", str(v3.job_type), "bakery")
	_assert_eq("CTRL_auto_match_v1_preferred", str(ctrl.get_resident_life(1).get("preferred", "")), "farm")
	_assert_true("CTRL_persist_before_reassignment", ctrl.grant_resident_fund(1)["ok"])
	var before_reassignment: Dictionary = ctrl.life_state.duplicate(true)

	var manual_res: Dictionary = ctrl.assign_villager_to_building(1, bakery_bid, true)
	_assert_eq("CTRL_manual_assign_bakery_ok", bool(manual_res.get("ok", false)), true)
	_assert_eq("CTRL_manual_v1_job_bakery", str(v1.job_type), "bakery")
	_assert_eq("CTRL_manual_v1_job_building_bakery", int(v1.job_building_id), bakery_bid)
	_assert_eq("CTRL_manual_v1_assignment_holder", ctrl.get_building_assignment_resident_id(bakery_bid), 1)
	_assert_eq("CTRL_manual_v1_life_pref_still_farm", str(ctrl.get_resident_life(1).get("preferred", "")), "farm")
	var live_plan: Dictionary = ctrl.get_resident_life(1)
	_assert_true("CTRL_manual_current_job_in_reason", str(live_plan["reason"]).contains("面包房"))
	_assert_eq("CTRL_manual_read_no_extra_events", ctrl.life_state, before_reassignment)
	ctrl._sync_villager_jobs()
	_assert_eq("CTRL_manual_v1_stays_bakery_after_sync", str(v1.job_type), "bakery")
	_assert_eq("CTRL_manual_v1_stays_bakery_bid_after_sync", int(v1.job_building_id), bakery_bid)
	_assert_eq("CTRL_manual_bakery_holder_after_sync", ctrl.get_building_assignment_resident_id(bakery_bid), 1)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_controller_headless_tests(packed: PackedScene) -> void:
	var ctrl: Node = _make_ctrl(packed, {}, true)
	_assert_eq("CTRL_headless_flag", bool(ctrl.is_headless_sim), true)
	_assert_eq("CTRL_headless_hud_empty", ctrl.hud_layer.get_child_count(), 0)
	_assert_true("CTRL_headless_no_hud_controls", ctrl.res_labels.is_empty() and ctrl.pop_label == null)
	var v: Node2D = ctrl.get_villager_by_resident_id(1)
	_prepare_resident(v, "industrious", "green_thumb")
	var rid: int = int(v.resident_id)
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_headless_farm_spawned", farm_bid != -1)
	v.assign_job(farm_bid, "farm")
	ctrl.resources["gold"] = 20
	ctrl.total_days_survived = 1
	ctrl.day_in_season = 1
	ctrl.life_state = {}
	var q: Dictionary = ctrl.get_resident_life(rid)
	_assert_life_view("CTRL_headless_query", q)
	_assert_eq("CTRL_headless_can_grant", bool(q.get("can_grant", false)), true)
	_assert_eq("CTRL_headless_preferred", str(q.get("preferred", "")), "farm")
	var grant_res: Dictionary = ctrl.grant_resident_fund(rid)
	_assert_eq("CTRL_headless_grant_ok", bool(grant_res.get("ok", false)), true)
	_assert_eq("CTRL_headless_gold15", int(ctrl.resources["gold"]), 15)
	_assert_eq("CTRL_headless_coins5", int(ctrl.get_resident_life(rid).get("coins", 0)), 5)
	_assert_eq("CTRL_headless_total20", _total_gold(ctrl), 20)
	ctrl.total_days_survived = 2
	ctrl.day_in_season = 2
	var settled: bool = LifeOps.settle_day(ctrl, 2)
	_assert_eq("CTRL_headless_settle_changed", settled, true)
	_assert_eq("CTRL_headless_xp1", int(v.job_xp["farm"]), 1)
	_assert_eq("CTRL_headless_coins2", int(ctrl.get_resident_life(rid).get("coins", 0)), 2)
	_assert_eq("CTRL_headless_spent3", int(ctrl.get_resident_life(rid).get("spent", 0)), 3)
	_assert_eq("CTRL_headless_gold18", int(ctrl.resources["gold"]), 18)
	_assert_eq("CTRL_headless_total20_after_train", _total_gold(ctrl), 20)
	_assert_eq("CTRL_headless_repeat_settle_false", LifeOps.settle_day(ctrl, 2), false)
	_assert_eq("CTRL_headless_repeat_xp1", int(v.job_xp["farm"]), 1)
	_assert_eq("CTRL_headless_history_fee1", _history_count(ctrl, "study_fee"), 1)
	ctrl.hud_layer.visible = false
	_assert_eq("CTRL_headless_query_after_hide_can_grant", bool(ctrl.get_resident_life(rid).get("can_grant", false)), true)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_close_account_refund_tests(packed: PackedScene) -> void:
	var ctrl: Node = _make_ctrl(packed)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	var v2: Node2D = ctrl.get_villager_by_resident_id(2)
	var v3: Node2D = ctrl.get_villager_by_resident_id(3)
	_prepare_resident(v1, "industrious", "green_thumb")
	_prepare_resident(v2, "sweet_tooth", "artisan")
	_prepare_resident(v3, "scholar", "")
	var rid1: int = int(v1.resident_id)
	var rid2: int = int(v2.resident_id)
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_refund_farm_spawned", farm_bid != -1)
	var assign_res: Dictionary = ctrl.assign_villager_to_building(rid1, farm_bid, true)
	_assert_eq("CTRL_refund_assign_v1_farm", bool(assign_res.get("ok", false)), true)
	v2.assign_job(-1, "")
	ctrl.resources["gold"] = 20
	ctrl.total_days_survived = 1
	ctrl.day_in_season = 1
	ctrl.life_state = {}

	var grant1: Dictionary = ctrl.grant_resident_fund(rid1)
	var grant2: Dictionary = ctrl.grant_resident_fund(rid2)
	_assert_eq("CTRL_refund_grant1_ok", bool(grant1.get("ok", false)), true)
	_assert_eq("CTRL_refund_grant2_ok", bool(grant2.get("ok", false)), true)
	_assert_eq("CTRL_refund_gold_after_two_grants", int(ctrl.resources["gold"]), 10)
	_assert_eq("CTRL_refund_total_after_grants", _total_gold(ctrl), 20)
	_assert_eq("CTRL_refund_grant_history2", _history_count(ctrl, "study_grant"), 2)
	_assert_eq("CTRL_refund_fee_history0", _history_count(ctrl, "study_fee"), 0)
	_assert_eq("CTRL_refund_refund_history0", _history_count(ctrl, "study_refund"), 0)

	ctrl.total_days_survived = 2
	ctrl.day_in_season = 2
	var settled: bool = LifeOps.settle_day(ctrl, 2)
	_assert_eq("CTRL_refund_day2_settle_changed", settled, true)
	_assert_eq("CTRL_refund_v1_xp1", int(v1.job_xp["farm"]), 1)
	_assert_eq("CTRL_refund_v1_coins2", int(ctrl.get_resident_life(rid1).get("coins", 0)), 2)
	_assert_eq("CTRL_refund_v2_xp0", int(v2.job_xp["bakery"]), 0)
	_assert_eq("CTRL_refund_v2_coins5", int(ctrl.get_resident_life(rid2).get("coins", 0)), 5)
	_assert_eq("CTRL_refund_day2_gold13", int(ctrl.resources["gold"]), 13)
	_assert_eq("CTRL_refund_day2_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_refund_fee_history1", _history_count(ctrl, "study_fee"), 1)

	ctrl.on_villager_died(v1, "test")
	_assert_eq("CTRL_refund_v1_death_gold15", int(ctrl.resources["gold"]), 15)
	_assert_eq("CTRL_refund_v1_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_refund_history_refund1", _history_count(ctrl, "study_refund"), 1)
	_assert_eq("CTRL_refund_v1_account_zero", int((ctrl.life_state.get(str(rid1), {}) as Dictionary).get("coins", 0)), 0)
	var gold_after_v1: int = int(ctrl.resources["gold"])
	var refunds_after_v1: int = _history_count(ctrl, "study_refund")
	LifeOps.close_account(ctrl, v1)
	_assert_eq("CTRL_refund_repeat_v1_gold_unchanged", int(ctrl.resources["gold"]), gold_after_v1)
	_assert_eq("CTRL_refund_repeat_v1_history_unchanged", _history_count(ctrl, "study_refund"), refunds_after_v1)
	_assert_eq("CTRL_refund_repeat_v1_total_conserved", _total_gold(ctrl), 20)

	ctrl.on_villager_died(v2, "test")
	_assert_eq("CTRL_refund_v2_death_gold20", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_refund_v2_total_conserved", _total_gold(ctrl), 20)
	_assert_eq("CTRL_refund_history_refund2", _history_count(ctrl, "study_refund"), 2)
	_assert_eq("CTRL_refund_v2_account_zero", int((ctrl.life_state.get(str(rid2), {}) as Dictionary).get("coins", 0)), 0)
	LifeOps.close_account(ctrl, v2)
	_assert_eq("CTRL_refund_repeat_v2_gold_unchanged", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_refund_repeat_v2_history_unchanged", _history_count(ctrl, "study_refund"), 2)

	LifeOps.close_account(ctrl, v3)
	_assert_eq("CTRL_refund_no_account_gold_unchanged", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_refund_no_account_history_unchanged", _history_count(ctrl, "study_refund"), 2)
	_assert_eq("CTRL_refund_history_kind_grant_count", _history_count(ctrl, "study_grant"), 2)
	_assert_eq("CTRL_refund_history_kind_fee_count", _history_count(ctrl, "study_fee"), 1)
	_assert_eq("CTRL_refund_history_kind_refund_count", _history_count(ctrl, "study_refund"), 2)
	var kinds_seen: Dictionary = {}
	var entries_v: Variant = ctrl.history_state.get("entries", [])
	if entries_v is Array:
		for item in (entries_v as Array):
			if item is Dictionary:
				kinds_seen[str((item as Dictionary).get("kind", ""))] = true
	_assert_eq("CTRL_refund_history_has_grant_kind", kinds_seen.has("study_grant"), true)
	_assert_eq("CTRL_refund_history_has_fee_kind", kinds_seen.has("study_fee"), true)
	_assert_eq("CTRL_refund_history_has_refund_kind", kinds_seen.has("study_refund"), true)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_save_load_and_legacy_tests(packed: PackedScene) -> void:
	var ctrl: Node = _make_ctrl(packed)
	var v: Node2D = ctrl.get_villager_by_resident_id(1)
	_prepare_resident(v, "industrious", "green_thumb")
	var rid: int = int(v.resident_id)
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_save_farm_spawned", farm_bid != -1)
	var assign_res: Dictionary = ctrl.assign_villager_to_building(rid, farm_bid, true)
	_assert_eq("CTRL_save_assign_ok", bool(assign_res.get("ok", false)), true)
	ctrl.resources["gold"] = 20
	ctrl.total_days_survived = 1
	ctrl.day_in_season = 1
	ctrl.life_state = {}
	ctrl.event_state["last_day"] = 1
	var g1: Dictionary = ctrl.grant_resident_fund(rid)
	_assert_eq("CTRL_save_day1_grant_ok", bool(g1.get("ok", false)), true)
	_assert_eq("CTRL_save_day1_gold15", int(ctrl.resources["gold"]), 15)
	_assert_eq("CTRL_save_day1_total20", _total_gold(ctrl), 20)
	_assert_eq("CTRL_save_day1_grant_history1", _history_count(ctrl, "study_grant"), 1)
	var save1: Dictionary = _roundtrip_save(ctrl)
	ctrl.queue_free()
	await get_tree().process_frame

	var c1: Node = _make_ctrl(packed, save1)
	_assert_eq("CTRL_save_reload1_day1", int(c1.total_days_survived), 1)
	_assert_eq("CTRL_save_reload1_gold15", int(c1.resources["gold"]), 15)
	var v1: Node2D = c1.get_villager_by_resident_id(rid)
	_assert_true("CTRL_save_reload1_villager_found", v1 != null)
	_assert_eq("CTRL_save_reload1_job_farm", str(v1.job_type) if v1 != null else "", "farm")
	_assert_eq("CTRL_save_reload1_xp0", int(v1.job_xp["farm"]) if v1 != null else -1, 0)
	var view1: Dictionary = c1.get_resident_life(rid)
	_assert_life_view("CTRL_save_reload1_view", view1)
	_assert_eq("CTRL_save_reload1_coins5", int(view1.get("coins", 0)), 5)
	_assert_eq("CTRL_save_reload1_received5", int(view1.get("received", 0)), 5)
	_assert_eq("CTRL_save_reload1_spent0", int(view1.get("spent", 0)), 0)
	_assert_eq("CTRL_save_reload1_preferred", str(view1.get("preferred", "")), "farm")
	_assert_eq("CTRL_save_reload1_can_grant_false", bool(view1.get("can_grant", true)), false)
	_assert_true("CTRL_save_reload1_grant_reason_text", str(view1.get("grant_reason", "")).length() > 0)
	_assert_eq("CTRL_save_reload1_grant_history1", _history_count(c1, "study_grant"), 1)
	var regrant1: Dictionary = c1.grant_resident_fund(rid)
	_assert_eq("CTRL_save_reload1_regrant_rejected", bool(regrant1.get("ok", true)), false)
	_assert_eq("CTRL_save_reload1_regrant_gold15", int(c1.resources["gold"]), 15)
	_assert_eq("CTRL_save_reload1_regrant_coins5", int(c1.get_resident_life(rid).get("coins", 0)), 5)
	_assert_eq("CTRL_save_reload1_regrant_history1", _history_count(c1, "study_grant"), 1)
	_assert_eq("CTRL_save_reload1_no_auto_settle_on_load", c1._on_new_day_settled(), false)
	_assert_eq("CTRL_save_reload1_xp_still0", int(v1.job_xp["farm"]), 0)
	_assert_eq("CTRL_save_reload1_coins_still5", int(c1.get_resident_life(rid).get("coins", 0)), 5)
	_assert_eq("CTRL_save_reload1_gold_still15", int(c1.resources["gold"]), 15)

	c1.total_days_survived = 2
	c1.day_in_season = 2
	c1._on_new_day_settled()
	_assert_true("CTRL_save_day2_order_has_resident_life", c1.last_day_settlement_order.has("resident_life"), str(c1.last_day_settlement_order))
	var view2: Dictionary = c1.get_resident_life(rid)
	_assert_eq("CTRL_save_day2_coins2", int(view2.get("coins", 0)), 2)
	_assert_eq("CTRL_save_day2_spent3", int(view2.get("spent", 0)), 3)
	_assert_eq("CTRL_save_day2_received5", int(view2.get("received", 0)), 5)
	_assert_eq("CTRL_save_day2_last_day2", int(view2.get("last_day", 0)), 2)
	_assert_eq("CTRL_save_day2_xp1", int(v1.job_xp["farm"]), 1)
	_assert_eq("CTRL_save_day2_gold18", int(c1.resources["gold"]), 18)
	_assert_eq("CTRL_save_day2_total20", _total_gold(c1), 20)
	_assert_eq("CTRL_save_day2_fee_history1", _history_count(c1, "study_fee"), 1)
	_assert_eq("CTRL_save_day2_repeat_day_settle_false", c1._on_new_day_settled(), false)
	_assert_eq("CTRL_save_day2_repeat_direct_settle_false", LifeOps.settle_day(c1, 2), false)
	_assert_eq("CTRL_save_day2_repeat_xp1", int(v1.job_xp["farm"]), 1)
	_assert_eq("CTRL_save_day2_repeat_gold18", int(c1.resources["gold"]), 18)
	_assert_eq("CTRL_save_day2_repeat_fee_history1", _history_count(c1, "study_fee"), 1)
	var save2: Dictionary = _roundtrip_save(c1)
	c1.queue_free()
	await get_tree().process_frame

	var c2: Node = _make_ctrl(packed, save2)
	_assert_eq("CTRL_save_reload2_day2", int(c2.total_days_survived), 2)
	_assert_eq("CTRL_save_reload2_gold18", int(c2.resources["gold"]), 18)
	var v2: Node2D = c2.get_villager_by_resident_id(rid)
	_assert_true("CTRL_save_reload2_villager_found", v2 != null)
	_assert_eq("CTRL_save_reload2_xp1", int(v2.job_xp["farm"]) if v2 != null else -1, 1)
	var view2r: Dictionary = c2.get_resident_life(rid)
	_assert_eq("CTRL_save_reload2_coins2", int(view2r.get("coins", 0)), 2)
	_assert_eq("CTRL_save_reload2_spent3", int(view2r.get("spent", 0)), 3)
	_assert_eq("CTRL_save_reload2_received5", int(view2r.get("received", 0)), 5)
	_assert_eq("CTRL_save_reload2_last_day2", int(view2r.get("last_day", 0)), 2)
	_assert_eq("CTRL_save_reload2_preferred_farm", str(view2r.get("preferred", "")), "farm")
	_assert_eq("CTRL_save_reload2_total20", _total_gold(c2), 20)
	_assert_eq("CTRL_save_reload2_no_repeat_settle_on_load", c2._on_new_day_settled(), false)
	_assert_eq("CTRL_save_reload2_no_repeat_direct_settle", LifeOps.settle_day(c2, 2), false)
	_assert_eq("CTRL_save_reload2_xp_still1", int(v2.job_xp["farm"]), 1)
	_assert_eq("CTRL_save_reload2_coins_still2", int(c2.get_resident_life(rid).get("coins", 0)), 2)
	_assert_eq("CTRL_save_reload2_gold_still18", int(c2.resources["gold"]), 18)
	_assert_eq("CTRL_save_reload2_fee_history1", _history_count(c2, "study_fee"), 1)

	var g2: Dictionary = c2.grant_resident_fund(rid)
	_assert_eq("CTRL_save_day2_grant_ok", bool(g2.get("ok", false)), true)
	_assert_eq("CTRL_save_day2_grant_gold13", int(c2.resources["gold"]), 13)
	_assert_eq("CTRL_save_day2_grant_coins7", int(c2.get_resident_life(rid).get("coins", 0)), 7)
	_assert_eq("CTRL_save_day2_grant_received10", int(c2.get_resident_life(rid).get("received", 0)), 10)
	_assert_eq("CTRL_save_day2_grant_history2", _history_count(c2, "study_grant"), 2)
	_assert_eq("CTRL_save_day2_grant_total20", _total_gold(c2), 20)
	var g2_dup: Dictionary = c2.grant_resident_fund(rid)
	_assert_eq("CTRL_save_day2_grant_dup_rejected", bool(g2_dup.get("ok", true)), false)
	_assert_eq("CTRL_save_day2_grant_dup_gold13", int(c2.resources["gold"]), 13)
	var save3: Dictionary = _roundtrip_save(c2)
	c2.queue_free()
	await get_tree().process_frame

	var c3: Node = _make_ctrl(packed, save3)
	_assert_eq("CTRL_save_reload3_day2", int(c3.total_days_survived), 2)
	_assert_eq("CTRL_save_reload3_gold13", int(c3.resources["gold"]), 13)
	var view3: Dictionary = c3.get_resident_life(rid)
	_assert_eq("CTRL_save_reload3_coins7", int(view3.get("coins", 0)), 7)
	_assert_eq("CTRL_save_reload3_received10", int(view3.get("received", 0)), 10)
	_assert_eq("CTRL_save_reload3_spent3", int(view3.get("spent", 0)), 3)
	_assert_eq("CTRL_save_reload3_can_grant_false", bool(view3.get("can_grant", true)), false)
	_assert_true("CTRL_save_reload3_grant_reason_text", str(view3.get("grant_reason", "")).length() > 0)
	var g3_dup: Dictionary = c3.grant_resident_fund(rid)
	_assert_eq("CTRL_save_reload3_grant_rejected", bool(g3_dup.get("ok", true)), false)
	_assert_eq("CTRL_save_reload3_gold_unchanged13", int(c3.resources["gold"]), 13)
	_assert_eq("CTRL_save_reload3_grant_history2", _history_count(c3, "study_grant"), 2)
	_assert_eq("CTRL_save_reload3_total20", _total_gold(c3), 20)
	var v3: Node2D = c3.get_villager_by_resident_id(rid)
	_assert_eq("CTRL_save_reload3_xp_still1", int(v3.job_xp["farm"]) if v3 != null else -1, 1)
	c3.queue_free()
	await get_tree().process_frame

	await _run_legacy_load_tests(packed, V8_FIXTURE, 1, 145, 3, "CTRL_legacy_v8")
	await _run_legacy_load_tests(packed, V7_FIXTURE, 1, 88, 0, "CTRL_legacy_v7")


func _run_legacy_load_tests(packed: PackedScene, fixture_path: String, rid: int, expected_gold: int, child_rid: int, label: String) -> void:
	var text: String = _read_fixture_text(fixture_path)
	_assert_true("%s_fixture_read" % label, not text.is_empty(), fixture_path)
	if text.is_empty():
		return
	var data: Dictionary = JSON.parse_string(text) as Dictionary
	var ctrl: Node = _make_ctrl(packed, data)
	_assert_true("%s_life_state_is_dict" % label, ctrl.life_state is Dictionary)
	var state_before: Dictionary = ctrl.life_state.duplicate(true)
	var view: Dictionary = ctrl.get_resident_life(rid)
	_assert_life_view("%s_view" % label, view)
	_assert_true("%s_preferred_allowed" % label, TRACKED_JOBS.has(str(view.get("preferred", ""))))
	_assert_eq("%s_can_grant_true" % label, bool(view.get("can_grant", false)), true)
	_assert_eq("%s_query_readonly" % label, ctrl.life_state, state_before)
	_assert_eq("%s_gold_initial" % label, int(ctrl.resources["gold"]), expected_gold)
	var grant_res: Dictionary = ctrl.grant_resident_fund(rid)
	_assert_eq("%s_grant_ok" % label, bool(grant_res.get("ok", false)), true)
	_assert_eq("%s_grant_gold_debit5" % label, int(ctrl.resources["gold"]), expected_gold - 5)
	var after_view: Dictionary = ctrl.get_resident_life(rid)
	_assert_eq("%s_grant_coins5" % label, int(after_view.get("coins", 0)), 5)
	_assert_eq("%s_grant_received5" % label, int(after_view.get("received", 0)), 5)
	_assert_eq("%s_grant_can_grant_false" % label, bool(after_view.get("can_grant", true)), false)
	_assert_true("%s_grant_reason_text" % label, str(after_view.get("grant_reason", "")).length() > 0)
	_assert_eq("%s_grant_history1" % label, _history_count(ctrl, "study_grant"), 1)
	_assert_eq("%s_total_gold_conserved" % label, _total_gold(ctrl), expected_gold)
	var dup: Dictionary = ctrl.grant_resident_fund(rid)
	_assert_eq("%s_dup_grant_rejected" % label, bool(dup.get("ok", true)), false)
	_assert_eq("%s_dup_grant_gold_unchanged" % label, int(ctrl.resources["gold"]), expected_gold - 5)
	_assert_eq("%s_dup_grant_history_unchanged" % label, _history_count(ctrl, "study_grant"), 1)
	if child_rid > 0:
		var child_view: Dictionary = ctrl.get_resident_life(child_rid)
		_assert_life_view("%s_child_view" % label, child_view)
		_assert_eq("%s_child_preferred_empty" % label, str(child_view.get("preferred", "x")), "")
		_assert_eq("%s_child_can_grant_false" % label, bool(child_view.get("can_grant", true)), false)
		var child_grant: Dictionary = ctrl.grant_resident_fund(child_rid)
		_assert_eq("%s_child_grant_rejected" % label, bool(child_grant.get("ok", true)), false)
		_assert_eq("%s_child_grant_gold_unchanged" % label, int(ctrl.resources["gold"]), expected_gold - 5)
	ctrl.queue_free()
	await get_tree().process_frame
