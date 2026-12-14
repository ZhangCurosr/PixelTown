# Usage: godot --path game res://tests/test_households_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 10-A through 10-E (daily dinner +40 bond over 2 days without touching V.affinity,
# same-name competition & competing partner invites, full-pop non-deduction & child non-working until day 20,
# inherited talent parity, close-kin block after parents die, 8-memory cap & 2-day -5 grief clamped at 0,
# 2-person end-to-end growth + 3 save roundtrips + pastoral modal family jump & screenshot).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

class FakeDialogueAdapter:
	extends RefCounted

	func get_capabilities() -> Dictionary:
		return {"has_credentials": true, "model_id": "fake-local"}

	func invoke(_ctx: Dictionary) -> Dictionary:
		return {"ok": true, "text": "受控回答", "provider_id": "fake", "model_id": "fake-local"}

	func invoke_async(_ctx: Dictionary, _on_done: Callable) -> Dictionary:
		return {"ok": true, "text": "受控回答", "provider_id": "fake", "model_id": "fake-local"}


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


func _pending_has_source_key(ctrl: Node, key: String) -> bool:
	for item in ctrl.event_state.get("pending", []):
		if item is Dictionary and str((item as Dictionary).get("source_key", "")) == key:
			return true
	return false


func _history_cancelled_source(ctrl: Node, key: String) -> bool:
	for item in ctrl.event_state.get("history", []):
		if item is Dictionary and str((item as Dictionary).get("source_key", "")) == key and str((item as Dictionary).get("option_id", "")) == "cancelled":
			return true
	return false


func _reflection_event_ids(ctrl: Node, rid: int) -> Array[String]:
	var out: Array[String] = []
	for item in (ctrl.ai_memory_state.get("recent_by_rid", {}) as Dictionary).get(str(rid), []):
		if item is Dictionary:
			out.append(str((item as Dictionary).get("event_id", "")))
	return out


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


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 10-A: 2 adults gain +40 bond in 2 settled days, symmetric, no self/away/repeat-day, V.affinity untouched ---
	var ctrl: Node = _make_ctrl(packed)
	while ctrl.villagers.size() > 2:
		var extra: Node2D = ctrl.villagers.pop_back()
		extra.queue_free()
	var v1: Node2D = ctrl.villagers[0]
	var v2: Node2D = ctrl.villagers[1]
	var r1: int = int(v1.resident_id)
	var r2: int = int(v2.resident_id)
	v1.affinity = 0
	v2.affinity = 0
	_assert_eq("10A_self_bond_0", Households.get_bond_score(ctrl.family_state, r1, r1), 0)

	# Spawn a child (#3) and an away expedition villager (#4) to verify exclusion from dinner
	var v_child: Node2D = ctrl._spawn_villager("小童", ctrl.get_town_center_pos(), "", 0, 0, "grain", {}, 1)
	var r_child: int = int(v_child.resident_id)
	var v_away: Node2D = ctrl._spawn_villager("远行者", ctrl.get_town_center_pos(), "", 0, 0, "iron", {}, -1)
	var r_away: int = int(v_away.resident_id)
	v_away.send_on_expedition()

	_advance_day(ctrl, 2)
	_advance_day(ctrl, 3)
	_advance_day(ctrl, 3) # Repeat settlement on same day must be ignored
	_assert_eq("10A_bond_after_2_days", Households.get_bond_score(ctrl.family_state, r1, r2), 40)
	_assert_eq("10A_bond_symmetric", Households.get_bond_score(ctrl.family_state, r2, r1), 40)
	_assert_eq("10A_child_excluded", Households.get_bond_score(ctrl.family_state, r1, r_child), 0)
	_assert_eq("10A_away_excluded", Households.get_bond_score(ctrl.family_state, r1, r_away), 0)
	_assert_eq("10A_v1_affinity_untouched", int(v1.affinity), 0)
	_assert_eq("10A_v2_affinity_untouched", int(v2.affinity), 0)
	var mem1: Array = (ctrl.family_state.get("memories", {}) as Dictionary).get(str(r1), [])
	_assert_true("10A_friend_memory_added", mem1.size() >= 1 and str((mem1[0] as Dictionary).get("type", "")) == "friend")
	var refl_id := "family:%d:3:friend:%d" % [r1, r2]
	_assert_true("10A_friend_reflection_mirrored", _reflection_event_ids(ctrl, r1).has(refl_id), refl_id)
	ctrl.queue_free()
	await get_tree().process_frame

	# --- 10-B: 3 same-name competition, competing invites (only 1 succeeds), death & reload symmetry ---
	var ctrl_b: Node = _make_ctrl(packed)
	while ctrl_b.villagers.size() > 3:
		var exb: Node2D = ctrl_b.villagers.pop_back()
		exb.queue_free()
	for vb_i in ctrl_b.villagers:
		vb_i.villager_name = "阿明"
		vb_i._refresh_name_label()
	var br1: int = int(ctrl_b.villagers[0].resident_id)
	var br2: int = int(ctrl_b.villagers[1].resident_id)
	var br3: int = int(ctrl_b.villagers[2].resident_id)
	ctrl_b._spawn_building("house", Vector2i(3, 2), true)
	ctrl_b.family_state["bonds"][Households.pair_key(br1, br2)] = {"score": 80, "last_day": 1}
	ctrl_b.family_state["bonds"][Households.pair_key(br1, br3)] = {"score": 80, "last_day": 1}
	var iid_12: int = ctrl_b.enqueue_event("comp_12", "family_partner", {"rid_a": br1, "rid_b": br2})
	var iid_13: int = ctrl_b.enqueue_event("comp_13", "family_partner", {"rid_a": br1, "rid_b": br3})
	var res_12: Dictionary = ctrl_b.resolve_event(iid_12, "accept")
	var res_13: Dictionary = ctrl_b.resolve_event(iid_13, "accept")
	_assert_eq("10B_first_partner_ok", bool(res_12.get("ok", false)) and not bool(res_12.get("cancelled", false)), true)
	_assert_eq("10B_competing_cancelled", bool(res_13.get("cancelled", false)), true)
	_assert_eq("10B_partner_1_is_2", Households.get_partner_rid(ctrl_b.family_state, br1), br2)
	_assert_eq("10B_partner_2_is_1", Households.get_partner_rid(ctrl_b.family_state, br2), br1)
	_assert_eq("10B_partner_3_is_0", Households.get_partner_rid(ctrl_b.family_state, br3), 0)

	# Reload check for symmetry
	var save_b: Dictionary = ctrl_b._build_save_dict()
	ctrl_b.queue_free()
	await get_tree().process_frame
	var ctrl_b2: Node = _make_ctrl(packed, save_b)
	_assert_eq("10B_reload_partner_1_2", Households.get_partner_rid(ctrl_b2.family_state, br1), br2)
	_assert_eq("10B_reload_partner_2_1", Households.get_partner_rid(ctrl_b2.family_state, br2), br1)
	# Kill br2 -> partnership clears for both, dead villager cannot pair
	var v_dead: Node2D = ctrl_b2.get_villager_by_resident_id(br2)
	ctrl_b2.on_villager_died(v_dead, "测试阵亡")
	v_dead.is_dead = true
	v_dead.queue_free()
	await get_tree().process_frame
	_assert_eq("10B_death_clears_1", Households.get_partner_rid(ctrl_b2.family_state, br1), 0)
	_assert_eq("10B_death_clears_2", Households.get_partner_rid(ctrl_b2.family_state, br2), 0)
	var dead_chk: Dictionary = Households.can_pair_up(ctrl_b2.family_state, br1, br2, ctrl_b2._build_family_residents_map(), ctrl_b2.total_days_survived, true)
	_assert_eq("10B_dead_cannot_pair", bool(dead_chk["ok"]), false)

	# Invalid pending invitation is archived on the daily sweep, and the pair is not asked again.
	var v_b3: Node2D = ctrl_b2.get_villager_by_resident_id(br3)
	ctrl_b2.family_state["bonds"][Households.pair_key(br1, br3)] = {"score": 80, "last_day": 1}
	ctrl_b2.family_state["asked_partner_pairs"][Households.pair_key(br1, br3)] = true
	ctrl_b2.enqueue_event("partner_away", "family_partner", {"rid_a": br1, "rid_b": br3})
	v_b3.state = v_b3.State.ON_EXPEDITION
	_advance_day(ctrl_b2, ctrl_b2.total_days_survived + 1)
	_assert_eq("10B_invalid_invite_archived_pending", _pending_has_source_key(ctrl_b2, "partner_away"), false)
	_assert_true("10B_invalid_invite_archived_history", _history_cancelled_source(ctrl_b2, "partner_away"))
	v_b3.state = v_b3.State.IDLE
	_advance_day(ctrl_b2, ctrl_b2.total_days_survived + 1)
	var partner_pending: int = 0
	for item in ctrl_b2.event_state.get("pending", []):
		if item is Dictionary and str((item as Dictionary).get("event_id", "")) == "family_partner":
			partner_pending += 1
	_assert_eq("10B_cancelled_pair_not_reasked", partner_pending, 0)
	ctrl_b2.queue_free()
	await get_tree().process_frame

	# --- 10-C: Full-pop non-deduction, child non-gathering, Day 19 vs Day 20 adulthood, talent parity, orphan kin ban ---
	var ctrl_c: Node = _make_ctrl(packed)
	while ctrl_c.villagers.size() > 2:
		var exc: Node2D = ctrl_c.villagers.pop_back()
		exc.queue_free()
	# Place 1 house (pop_cap = 4 + 2 = 6), fill pop to 6 so pop is full
	ctrl_c._spawn_building("house", Vector2i(3, 2), true)
	ctrl_c._spawn_building("farm", Vector2i(3, -2), true)
	while ctrl_c.villagers.size() < ctrl_c.get_pop_cap():
		ctrl_c._spawn_villager("帮手%d" % ctrl_c.villagers.size(), ctrl_c.get_town_center_pos())
	var pa: Node2D = ctrl_c.villagers[0]
	var pb: Node2D = ctrl_c.villagers[1]
	pa.talent_id = "green_thumb"
	pb.talent_id = "ore_sense"
	var par_a: int = int(pa.resident_id)
	var par_b: int = int(pb.resident_id)
	ctrl_c.family_state["partners"][str(par_a)] = par_b
	ctrl_c.family_state["partners"][str(par_b)] = par_a
	ctrl_c.resources["ration"] = 20
	ctrl_c.resources["water"] = 20
	var full_iid: int = ctrl_c.enqueue_event("child_full", "family_child", {"rid_a": par_a, "rid_b": par_b})
	var full_res: Dictionary = ctrl_c.resolve_event(full_iid, "accept")
	_assert_eq("10C_full_pop_cancelled", bool(full_res.get("cancelled", false)), true)
	_assert_eq("10C_full_pop_ration_untouched", int(ctrl_c.resources["ration"]), 20)
	_assert_eq("10C_full_pop_water_untouched", int(ctrl_c.resources["water"]), 20)

	# Add a second house so pop cap rises (+2), now accept child
	ctrl_c._spawn_building("house", Vector2i(5, 2), true)

	# Acceptance rechecks that both parents are in town; the cancelled letter is archived without cost.
	var v_pa: Node2D = ctrl_c.get_villager_by_resident_id(par_a)
	v_pa.state = v_pa.State.ON_EXPEDITION
	var away_iid: int = ctrl_c.enqueue_event("child_away", "family_child", {"rid_a": par_a, "rid_b": par_b})
	var away_chk: Dictionary = ctrl_c._validate_family_child_accept({"rid_a": par_a, "rid_b": par_b})
	_assert_eq("10C_expedition_parent_rejected", bool(away_chk["ok"]), false)
	var away_res: Dictionary = ctrl_c.resolve_event(away_iid, "accept")
	_assert_eq("10C_expedition_accept_cancelled", bool(away_res.get("cancelled", false)), true)
	_assert_eq("10C_expedition_accept_no_cost", int(ctrl_c.resources["ration"]), 20)
	ctrl_c.family_state["asked_child_pairs"][Households.pair_key(par_a, par_b)] = true
	ctrl_c.enqueue_event("child_away2", "family_child", {"rid_a": par_a, "rid_b": par_b})
	_advance_day(ctrl_c, ctrl_c.total_days_survived + 1)
	_assert_eq("10C_daily_sweep_archives_invalid", _pending_has_source_key(ctrl_c, "child_away2"), false)
	_assert_true("10C_daily_sweep_history", _history_cancelled_source(ctrl_c, "child_away2"))
	_assert_eq("10C_sweep_reopens_child_invite", bool((ctrl_c.family_state.get("asked_child_pairs", {}) as Dictionary).get(Households.pair_key(par_a, par_b), false)), false)
	v_pa.state = v_pa.State.IDLE

	var ok_iid: int = ctrl_c.enqueue_event("child_ok", "family_child", {"rid_a": par_a, "rid_b": par_b})
	var ok_res: Dictionary = ctrl_c.resolve_event(ok_iid, "accept")
	_assert_eq("10C_child_born_ok", bool(ok_res.get("ok", false)) and not bool(ok_res.get("cancelled", false)), true)
	_assert_eq("10C_child_cost_ration", int(ctrl_c.resources["ration"]), 16)
	_assert_eq("10C_child_cost_water", int(ctrl_c.resources["water"]), 16)

	var child_v: Node2D = ctrl_c.villagers.back()
	var crid: int = int(child_v.resident_id)
	var birth_evt := "family:%d:%d:birth:%d" % [par_a, ctrl_c.total_days_survived, crid]
	_assert_true("10C_birth_reflection_recorded", _reflection_event_ids(ctrl_c, par_a).has(birth_evt), birth_evt)
	_assert_true("10C_child_is_child_d1", child_v.is_child())
	_assert_eq("10C_child_no_job_d1", str(child_v.job_type), "")
	# Verify child _pick_next_task skips repair/extinguish/gathering
	child_v.energy = 80.0
	child_v._pick_next_task()
	_assert_true("10C_child_never_works_or_gathers", child_v.state != child_v.State.GATHERING and child_v.state != child_v.State.REPAIRING and child_v.state != child_v.State.EXTINGUISHING)
	# Verify parity talent inheritance
	var expected_t: String = "green_thumb" if (crid % 2 == 1) else "ore_sense"
	_assert_eq("10C_inherited_talent_parity", str(child_v.talent_id), expected_t)

	# Day 19 (age 18) -> still child, assign blocked
	_advance_day(ctrl_c, int(child_v.birth_day) + 19)
	_assert_true("10C_still_child_age19", child_v.is_child())
	var farm_bid: int = int(ctrl_c.get_buildings_of_type("farm")[0])
	var assign19: Dictionary = ctrl_c.assign_villager_to_building(crid, farm_bid, true)
	_assert_eq("10C_child_assign_blocked_age19", bool(assign19["ok"]), false)

	# Day 20 (age 20) -> adult, assign succeeds, adult memory recorded
	_advance_day(ctrl_c, int(child_v.birth_day) + 20)
	_assert_eq("10C_adult_at_age20", child_v.is_child(), false)
	var assign20: Dictionary = ctrl_c.assign_villager_to_building(crid, farm_bid, true)
	_assert_eq("10C_adult_assign_ok_age20", bool(assign20["ok"]), true)

	# Spawn a sibling of same parents and kill both parents -> sibling-sibling kin check still blocks marriage
	var sib_rid: int = int(ctrl_c.people_state.get("next_id", 10))
	var v_sib: Node2D = ctrl_c._spawn_villager("妹妹", ctrl_c.get_town_center_pos(), "", 0, sib_rid, "grain", {}, -1)
	ctrl_c.family_state["parents"][str(sib_rid)] = [par_a, par_b]
	var parr_a: Array = ctrl_c.family_state["children"][str(par_a)]
	parr_a.append(sib_rid)
	ctrl_c.on_villager_died(pa, "试验")
	pa.is_dead = true
	pa.queue_free()
	ctrl_c.on_villager_died(pb, "试验")
	pb.is_dead = true
	pb.queue_free()
	await get_tree().process_frame
	var sib_chk: Dictionary = Households.can_pair_up(ctrl_c.family_state, crid, sib_rid, ctrl_c._build_family_residents_map(), ctrl_c.total_days_survived, true)
	_assert_eq("10C_orphan_siblings_still_blocked", bool(sib_chk["ok"]), false)
	_assert_true("10C_are_close_kin_true", Households.are_close_kin(ctrl_c.family_state, crid, sib_rid))
	ctrl_c.queue_free()
	await get_tree().process_frame

	# --- 10-D: 8-memory cap FIFO & 2-day -5 grief penalty clamped at 0 ---
	var ctrl_d: Node = _make_ctrl(packed)
	while ctrl_d.villagers.size() > 2:
		var exd: Node2D = ctrl_d.villagers.pop_back()
		exd.queue_free()
	var dv1: Node2D = ctrl_d.villagers[0]
	var dv2: Node2D = ctrl_d.villagers[1]
	dv2.villager_name = "阿岚"
	var dr1: int = int(dv1.resident_id)
	var dr2: int = int(dv2.resident_id)
	for m_i in range(1, 11):
		Households.append_memory(ctrl_d.family_state, dr1, m_i, "friend", 100 + m_i, "友%d" % m_i)
	var mem_d: Array = ctrl_d.family_state["memories"][str(dr1)]
	_assert_eq("10D_memory_cap_8", mem_d.size(), 8)
	_assert_eq("10D_memory_oldest_kept_day3", int((mem_d[0] as Dictionary).get("day", 0)), 3)

	# Partner death grief penalty test (-5 x 2 days, clamped at 0)
	ctrl_d.family_state["partners"][str(dr1)] = dr2
	ctrl_d.family_state["partners"][str(dr2)] = dr1
	dv1.entertainment_need = 7.0
	ctrl_d.total_days_survived = 1
	var loss_day: int = int(ctrl_d.total_days_survived)
	ctrl_d.on_villager_died(dv2, "试验阵亡")
	dv2.is_dead = true
	dv2.queue_free()
	await get_tree().process_frame
	_advance_day(ctrl_d, 2)
	_assert_approx("10D_grief_day1_ent_2", float(dv1.entertainment_need), 2.0)
	_advance_day(ctrl_d, 3)
	_assert_approx("10D_grief_day2_ent_clamped_0", float(dv1.entertainment_need), 0.0)
	dv1.entertainment_need = 40.0
	_advance_day(ctrl_d, 4)
	_assert_approx("10D_grief_ended_day3", float(dv1.entertainment_need), 40.0)
	var loss_line: String = Households.format_memory_line(ctrl_d.family_state, (ctrl_d.family_state["memories"][str(dr1)] as Array).back())
	_assert_true("10D_loss_memory_keeps_dead_name", loss_line.contains("阿岚"), loss_line)
	var loss_evt := "family:%d:%d:loss:%d" % [dr1, loss_day, dr2]
	_assert_true("10D_loss_reflection_recorded", _reflection_event_ids(ctrl_d, dr1).has(loss_evt), loss_evt)
	ctrl_d.queue_free()
	await get_tree().process_frame

	# --- 10-E: 2-person natural game -> child grows into adult + kin ban + 3 save roundtrips + UI jump + capture ---
	var ctrl_e: Node = _make_ctrl(packed)
	while ctrl_e.villagers.size() > 2:
		var exe: Node2D = ctrl_e.villagers.pop_back()
		exe.queue_free()
	ctrl_e._spawn_building("house", Vector2i(3, 2), true)
	ctrl_e.resources["ration"] = 50
	ctrl_e.resources["water"] = 50
	var ea: int = int(ctrl_e.villagers[0].resident_id)
	var eb: int = int(ctrl_e.villagers[1].resident_id)

	var partner_done: bool = false
	var child_done: bool = false
	var child_rid_e: int = 0
	var d_cur: int = 2
	while d_cur <= 36:
		_advance_day(ctrl_e, d_cur)
		for pend in ctrl_e.event_state.get("pending", []).duplicate():
			if pend is Dictionary:
				var peid: String = str(pend.get("event_id", ""))
				if peid == "family_partner" and not partner_done:
					var pres: Dictionary = ctrl_e.resolve_event(int(pend["instance_id"]), "accept")
					partner_done = bool(pres.get("ok", false))
				elif peid == "family_child" and not child_done:
					var cres: Dictionary = ctrl_e.resolve_event(int(pend["instance_id"]), "accept")
					child_done = bool(cres.get("ok", false))
					if child_done:
						child_rid_e = int(ctrl_e.villagers.back().resident_id)
				else:
					var pev: Dictionary = TownEvents.get_event(peid)
					var opts: Array = pev.get("options", [])
					if opts.size() > 0:
						ctrl_e.resolve_event(int(pend["instance_id"]), str((opts[-1] as Dictionary).get("id", "")))
		if child_done and child_rid_e > 0:
			var cv_e: Node2D = ctrl_e.get_villager_by_resident_id(child_rid_e)
			if cv_e != null and not cv_e.is_child():
				break
		d_cur += 1

	_assert_true("10E_2person_partner_formed", partner_done)
	_assert_true("10E_2person_child_born", child_done and child_rid_e > 0)
	var cv_final: Node2D = ctrl_e.get_villager_by_resident_id(child_rid_e)
	_assert_true("10E_child_grew_adult", cv_final != null and not cv_final.is_child(), "day=%d" % ctrl_e.total_days_survived)
	var kin_ban: Dictionary = Households.can_pair_up(ctrl_e.family_state, ea, child_rid_e, ctrl_e._build_family_residents_map(), ctrl_e.total_days_survived, true)
	_assert_eq("10E_parent_child_kin_ban", bool(kin_ban["ok"]), false)

	# 3 save/load roundtrips
	for rt_i in range(3):
		var rt_save: Dictionary = ctrl_e._build_save_dict()
		ctrl_e.queue_free()
		await get_tree().process_frame
		ctrl_e = _make_ctrl(packed, rt_save)
	_assert_eq("10E_roundtrip3_partner", Households.get_partner_rid(ctrl_e.family_state, ea), eb)
	var rt_parents: Variant = (ctrl_e.family_state.get("parents", {}) as Dictionary).get(str(child_rid_e), [])
	_assert_true("10E_roundtrip3_parents", (rt_parents is Array) and (rt_parents as Array).has(ea))

	# Test UI modal family jump, relation score/day, outpost portrait refresh + capture
	ctrl_e.family_state["bonds"][Households.pair_key(ea, child_rid_e)] = {
		"score": 40, "last_day": int(ctrl_e.total_days_survived),
	}
	var ea_node: Node2D = ctrl_e.get_villager_by_resident_id(ea)
	Households.append_memory(ctrl_e.family_state, child_rid_e, int(ctrl_e.total_days_survived), "friend", ea, str(ea_node.villager_name))
	var child_v_ui: Node2D = ctrl_e.get_villager_by_resident_id(child_rid_e)
	ctrl_e.pastoral_modal.open(0, child_v_ui)
	await get_tree().process_frame
	_assert_eq("10E_modal_selected_child", int(ctrl_e.pastoral_modal.selected_resident_id), child_rid_e)
	var jump_btns: Array = ctrl_e.pastoral_modal.detail_family_links_flow.get_children()
	_assert_true("10E_modal_has_family_buttons", jump_btns.size() >= 2, "count=%d" % jump_btns.size())
	if jump_btns.size() > 0 and jump_btns[0] is Button:
		var link_text: String = (jump_btns[0] as Button).text
		_assert_true("10E_modal_link_shows_bond_score", link_text.contains("关系分 40/100"), link_text)
		_assert_true("10E_modal_link_shows_recent_day", link_text.contains("最近第 %d 天" % int(ctrl_e.total_days_survived)), link_text)
		(jump_btns[0] as Button).pressed.emit()
		await get_tree().process_frame
		_assert_eq("10E_modal_jump_to_parent", int(ctrl_e.pastoral_modal.selected_resident_id), ea)

	# Switching to an outpost resident must replace the portrait instead of keeping the previous one.
	var stale_tex: Texture2D = ctrl_e.pastoral_modal.detail_portrait_rect.texture
	var ores_demo: Dictionary = {
		"resident_id": 9001,
		"name": "分镇客",
		"trait_id": "industrious",
		"talent_id": "green_thumb",
		"affinity": 120,
		"gifts_today": 0,
		"appearance_variant": 3,
	}
	ctrl_e.outpost_state = {"exists": true, "name": "测试分镇", "residents": [ores_demo]}
	ctrl_e.pastoral_modal._refresh_roster_tab()
	ctrl_e.pastoral_modal._roster_btn_map[9001].pressed.emit()
	_assert_eq("10E_outpost_selection_preserved", ctrl_e.pastoral_modal.selected_resident_id, 9001)
	var expected_tex: Texture2D = VillagerAppearance.get_custom_sprite_texture("", 3)
	_assert_eq("10E_outpost_portrait_updates", ctrl_e.pastoral_modal.detail_portrait_rect.texture, expected_tex)
	_assert_true("10E_outpost_portrait_not_stale", ctrl_e.pastoral_modal.detail_portrait_rect.texture != stale_tex)
	_assert_true("10E_outpost_memories_not_stale", ctrl_e.pastoral_modal.detail_memories_lbl.text.contains("暂无重要记录"))
	ctrl_e.outpost_state = {}

	# A controlled test adapter must survive dialogue runtime configuration.
	var fake_adapter := FakeDialogueAdapter.new()
	ctrl_e.pastoral_modal.dialogue_task.remote_adapter = fake_adapter
	ctrl_e.pastoral_modal.dialogue_task.remote_enabled = true
	ctrl_e.pastoral_modal._configure_dialogue_runtime()
	_assert_eq("10E_injected_dialogue_adapter_preserved", ctrl_e.pastoral_modal.dialogue_task.remote_adapter, fake_adapter)
	ctrl_e.pastoral_modal.dialogue_task.remote_enabled = false
	ctrl_e.pastoral_modal.dialogue_task.remote_adapter = null
	await _capture("10e_family_roster.png")

	# Empty town edge case must not crash pastoral modal
	for vx in ctrl_e.villagers.duplicate():
		vx.is_dead = true
		vx.queue_free()
	ctrl_e.villagers.clear()
	await get_tree().process_frame
	ctrl_e.pastoral_modal.refresh()
	_assert_eq("10E_modal_empty_safe", ctrl_e.pastoral_modal.detail_name_lbl.text, "暂无在籍镇民")
	ctrl_e.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_10_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)
