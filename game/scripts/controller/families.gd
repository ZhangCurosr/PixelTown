## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: families. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")
const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")


# ============================================================================
# Card 10: Households, Daily Dinner, Aging Children, Kinship & Memories
# ============================================================================

static func _hydrate_families_from_data(scene: TownScene, data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("families") is Dictionary:
			scene.family_state = Households.sanitize_state(exts["families"] as Dictionary)
		else:
			scene.family_state = Households.make_default_state()
	else:
		scene.family_state = Households.make_default_state()

	var bdays: Dictionary = scene.family_state.get("birth_days", {})
	var names_map: Dictionary = scene.family_state.get("names", {})
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rk: String = str(int(v.resident_id))
		names_map[rk] = str(v.villager_name)
		if v.birth_day >= 0:
			bdays[rk] = int(v.birth_day)
		elif bdays.has(rk):
			v.birth_day = int(bdays[rk])
		v.refresh_age_visual()
	scene.family_state["birth_days"] = bdays
	scene.family_state["names"] = names_map


static func _build_family_residents_info(scene: TownScene) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		if rid <= 0:
			continue
		out.append({
			"rid": rid,
			"name": str(v.villager_name),
			"alive": true,
			"in_town": v.state != v.State.ON_EXPEDITION,
			"talent_id": str(v.talent_id),
			"birth_day": int(v.birth_day),
		})
	return out


static func _build_family_residents_map(scene: TownScene) -> Dictionary:
	var by_rid: Dictionary = {}
	for r in _build_family_residents_info(scene):
		by_rid[int(r["rid"])] = r
	return by_rid


## Appends one household memory and mirrors it into the resident reflection log.
static func _append_family_memory(scene: TownScene, rid: int, day_num: int, kind: String, other_rid: int, other_name: String, resident_name: String = "") -> void:
	Households.append_memory(scene.family_state, rid, day_num, kind, other_rid, other_name)
	var rname: String = resident_name
	if rname.is_empty():
		var v: Node2D = scene.get_villager_by_resident_id(rid)
		if v != null:
			rname = str(v.villager_name)
		else:
			rname = str((scene.family_state.get("names", {}) as Dictionary).get(str(rid), "#%d" % rid))
	var event_id: String = ReflectionTask.family_event_id(rid, day_num, kind, other_rid)
	var summary: String = Households.format_memory_line(scene.family_state, {
		"day": day_num,
		"type": kind,
		"other_rid": other_rid,
		"other_name": other_name,
	})
	# Never reset an existing reflection log: only initialize a truly empty one.
	if scene.ai_memory_state.is_empty():
		scene.ai_memory_state = ReflectionTask.make_default_state()
	ReflectionTask.record_experience(scene.ai_memory_state, rid, rname, {
		"event_id": event_id,
		"day": day_num,
		"witnessed": true,
		"source_type": "firsthand",
		"source_id": event_id,
		"important": kind != "friend",
		"summary": summary,
	})


static func _run_daily_family_step(scene: TownScene, cur_day: int) -> bool:
	if scene.family_state.is_empty():
		scene.family_state = Households.make_default_state()
	var changed: bool = false
	var names_map: Dictionary = scene.family_state.get("names", {})
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			names_map[str(int(v.resident_id))] = str(v.villager_name)
	scene.family_state["names"] = names_map

	# 1. Partner-loss grief penalty: -5 entertainment/day (min 0) for 2 settled days
	var grief_until: Dictionary = scene.family_state.get("grief_until", {})
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rk: String = str(int(v.resident_id))
		if not grief_until.has(rk):
			continue
		var until_d: int = int(grief_until[rk])
		if cur_day <= until_d:
			v.entertainment_need = maxf(0.0, float(v.entertainment_need) - Households.GRIEF_ENTERTAINMENT_PENALTY)
			changed = true
		else:
			grief_until.erase(rk)
			changed = true
	scene.family_state["grief_until"] = grief_until

	# 2. Child coming-of-age check at age >= CHILD_ADULT_DAYS (20 days)
	var adult_logged: Dictionary = scene.family_state.get("adult_logged", {})
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		var rk: String = str(rid)
		if v.birth_day >= 0 and (cur_day - int(v.birth_day)) >= Households.CHILD_ADULT_DAYS and not bool(adult_logged.get(rk, false)):
			adult_logged[rk] = true
			_append_family_memory(scene, rid, cur_day, "adult", 0, "")
			v.refresh_age_visual()
			scene._jobs_dirty = true
			changed = true
			scene.show_alert("喜讯！【%s】今日正式成年，可以参加劳作与探险！" % str(v.villager_name), Color(0.55, 0.96, 0.72), 5.0)
	scene.family_state["adult_logged"] = adult_logged

	var res_info: Array[Dictionary] = _build_family_residents_info(scene)
	var res_map: Dictionary = {}
	for r in res_info:
		res_map[int(r["rid"])] = r

	# Archive family invitations whose preconditions vanished before the player acts.
	if _expire_invalid_family_events(scene):
		changed = true

	# 3. Daily adult partner duration counter + 1 deterministic daily dinner (+20 bond)
	if int(scene.family_state.get("last_dinner_day", 0)) < cur_day:
		scene.family_state["last_dinner_day"] = cur_day
		var partners: Dictionary = scene.family_state.get("partners", {})
		var pdays: Dictionary = scene.family_state.get("partner_days", {})
		var counted_pks: Dictionary = {}
		for rk_str in partners.keys():
			var ra: int = int(rk_str)
			var rb: int = int(partners[rk_str])
			var pk_p: String = Households.pair_key(ra, rb)
			if pk_p.is_empty() or counted_pks.has(pk_p):
				continue
			counted_pks[pk_p] = true
			if res_map.has(ra) and res_map.has(rb):
				pdays[pk_p] = int(pdays.get(pk_p, 0)) + 1
				changed = true
		scene.family_state["partner_days"] = pdays

		var pair: Array[int] = Households.pick_daily_dinner_pair(scene.family_state, res_info, cur_day)
		if pair.size() == 2:
			var a: int = pair[0]
			var b: int = pair[1]
			var pk: String = Households.pair_key(a, b)
			var bonds: Dictionary = scene.family_state.get("bonds", {})
			var rec: Dictionary = (bonds[pk] as Dictionary).duplicate() if (bonds.has(pk) and bonds[pk] is Dictionary) else {"score": 0, "last_day": 0}
			var old_score: int = int(rec.get("score", 0))
			var new_score: int = mini(Households.MAX_BOND_SCORE, old_score + Households.DINNER_BOND_GAIN)
			rec["score"] = new_score
			rec["last_day"] = cur_day
			bonds[pk] = rec
			scene.family_state["bonds"] = bonds
			changed = true
			if old_score < Households.FRIEND_THRESHOLD and new_score >= Households.FRIEND_THRESHOLD:
				var na: String = str(res_map[a]["name"])
				var nb: String = str(res_map[b]["name"])
				_append_family_memory(scene, a, cur_day, "friend", b, nb)
				_append_family_memory(scene, b, cur_day, "friend", a, na)

	# 4. Trigger partner & child inbox invitations when preconditions hold (only bonded pairs can reach PARTNER_THRESHOLD)
	var pending: Array = scene.event_state.get("pending", [])
	var has_house: bool = scene._count_buildings("house") >= 1
	var asked_partners: Dictionary = scene.family_state.get("asked_partner_pairs", {})
	var bonds_dict: Dictionary = scene.family_state.get("bonds", {})
	var candidate_pairs: Array[Array] = []
	for pk_raw in bonds_dict.keys():
		var pk_str := str(pk_raw)
		if bool(asked_partners.get(pk_str, false)):
			continue
		var rec: Variant = bonds_dict[pk_raw]
		if not (rec is Dictionary) or int((rec as Dictionary).get("score", 0)) < Households.PARTNER_THRESHOLD:
			continue
		var parts := pk_str.split(":")
		if parts.size() != 2:
			continue
		var ra := int(parts[0])
		var rb := int(parts[1])
		if res_map.has(ra) and res_map.has(rb):
			candidate_pairs.append([mini(ra, rb), maxi(ra, rb), pk_str])
	candidate_pairs.sort_custom(func(x: Array, y: Array) -> bool:
		return int(x[0]) < int(y[0]) or (int(x[0]) == int(y[0]) and int(x[1]) < int(y[1]))
	)

	var enqueued_partner := false
	var last_ra := -1
	for cp in candidate_pairs:
		if pending.size() >= scene.EVENT_PENDING_CAP:
			break
		var ra: int = int(cp[0])
		if enqueued_partner and ra == last_ra:
			continue
		var rb: int = int(cp[1])
		var pk: String = str(cp[2])
		var pchk: Dictionary = Households.can_pair_up(scene.family_state, ra, rb, res_map, cur_day, has_house)
		if not bool(pchk.get("ok", false)):
			continue
		var skey: String = "family_partner:%s" % pk
		if scene._has_event_source_key(skey):
			continue
		asked_partners[pk] = true
		var na: String = str(res_map[ra]["name"])
		var nb: String = str(res_map[rb]["name"])
		scene.enqueue_event(skey, "family_partner", {
			"rid_a": ra,
			"rid_b": rb,
			"title_text": "良缘佳音：%s 与 %s" % [na, nb],
			"body_text": "「%s」与「%s」每日同食、情意相投，希望能正式结为伴侣、共建新家。" % [na, nb],
		})
		changed = true
		enqueued_partner = true
		last_ra = ra
	scene.family_state["asked_partner_pairs"] = asked_partners

	var asked_children: Dictionary = scene.family_state.get("asked_child_pairs", {})
	var had_children: Dictionary = scene.family_state.get("had_child_pairs", {})
	var pdays2: Dictionary = scene.family_state.get("partner_days", {})
	var partners2: Dictionary = scene.family_state.get("partners", {})
	var seen_child_pks: Dictionary = {}
	for rk_str in partners2.keys():
		if pending.size() >= scene.EVENT_PENDING_CAP:
			break
		var ra: int = int(rk_str)
		var rb: int = int(partners2[rk_str])
		var pk: String = Households.pair_key(ra, rb)
		if pk.is_empty() or seen_child_pks.has(pk):
			continue
		seen_child_pks[pk] = true
		if bool(had_children.get(pk, false)) or bool(asked_children.get(pk, false)):
			continue
		if int(pdays2.get(pk, 0)) < Households.CHILD_PARTNER_WAIT_DAYS:
			continue
		if not has_house or scene.villagers.size() >= scene.get_pop_cap():
			continue
		if not res_map.has(ra) or not res_map.has(rb):
			continue
		if not bool(res_map[ra]["in_town"]) or not bool(res_map[rb]["in_town"]):
			continue
		var ckey: String = "family_child:%s:%d" % [pk, scene.total_days_survived]
		if scene._has_event_source_key(ckey):
			continue
		asked_children[pk] = true
		var na: String = str(res_map[ra]["name"])
		var nb: String = str(res_map[rb]["name"])
		scene.enqueue_event(ckey, "family_child", {
			"rid_a": ra,
			"rid_b": rb,
			"title_text": "新生命诞生：%s 与 %s" % [na, nb],
			"body_text": "伴侣「%s」与「%s」已相守 %d 天，期盼迎来一位新成员（需备 4 干粮与 4 清水）。" % [na, nb, int(pdays2.get(pk, 0))],
		})
		changed = true
	scene.family_state["asked_child_pairs"] = asked_children
	return changed


static func _validate_family_partner_accept(scene: TownScene, payload: Dictionary) -> Dictionary:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	return Households.can_pair_up(scene.family_state, ra, rb, _build_family_residents_map(scene), scene.total_days_survived, scene._count_buildings("house") >= 1)


static func _validate_family_child_accept(scene: TownScene, payload: Dictionary) -> Dictionary:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	var pk: String = Households.pair_key(ra, rb)
	if pk.is_empty():
		return {"ok": false, "reason": "家庭信息无效"}
	var res_map: Dictionary = _build_family_residents_map(scene)
	if not res_map.has(ra) or not res_map.has(rb):
		return {"ok": false, "reason": "父母双方已不在镇上"}
	if not bool(res_map[ra].get("in_town", false)) or not bool(res_map[rb].get("in_town", false)):
		return {"ok": false, "reason": "父母双方须在镇内才可迎接新生"}
	if Households.get_partner_rid(scene.family_state, ra) != rb:
		return {"ok": false, "reason": "伴侣关系已变更"}
	if bool((scene.family_state.get("had_child_pairs", {}) as Dictionary).get(pk, false)):
		return {"ok": false, "reason": "该伴侣已育有子女"}
	if scene._count_buildings("house") < 1:
		return {"ok": false, "reason": "需保留民居才可迎接新生"}
	if scene.villagers.size() >= scene.get_pop_cap():
		return {"ok": false, "reason": "镇上人口已满"}
	return {"ok": true, "reason": ""}


static func _archive_cancelled_family_event(scene: TownScene, pending_idx: int, entry: Dictionary, ev_def: Dictionary, reason: String, notify: bool = true) -> Dictionary:
	var pending: Array = scene.event_state.get("pending", [])
	pending.remove_at(pending_idx)
	scene.event_state["pending"] = pending
	var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
	var history: Array = scene.event_state.get("history", [])
	history.append({
		"instance_id": int(entry.get("instance_id", 0)),
		"event_id": str(entry.get("event_id", "")),
		"title": str(payload.get("title_text", ev_def.get("title", ""))),
		"option_id": "cancelled",
		"option_label": "计划有变（%s）" % reason,
		"day": scene.total_days_survived,
		"source_key": str(entry.get("source_key", "")),
		"deltas": {},
		"morale_delta": 0.0,
		"pending_rewards": {},
	})
	while history.size() > scene.EVENT_HISTORY_CAP:
		history.remove_at(0)
	scene.event_state["history"] = history
	if notify:
		scene._refresh_hud()
		scene._save_checkpoint()
		if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
			scene.event_inbox_modal.refresh()
	return {
		"ok": true,
		"cancelled": true,
		"reason": "计划有变：%s" % reason,
		"deltas": {},
		"morale_delta": 0.0,
		"pending_rewards": {},
		"followup_event_id": "",
		"due_day": 0,
	}


## Moves pending family invitations to history once their preconditions no longer hold.
static func _expire_invalid_family_events(scene: TownScene) -> bool:
	var pending: Array = scene.event_state.get("pending", [])
	if pending.is_empty():
		return false
	var changed: bool = false
	for i in range(pending.size() - 1, -1, -1):
		var entry_v: Variant = pending[i]
		if not (entry_v is Dictionary):
			continue
		var entry: Dictionary = entry_v
		var event_id: String = str(entry.get("event_id", ""))
		if event_id != "family_partner" and event_id != "family_child":
			continue
		var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
		var chk: Dictionary
		if event_id == "family_partner":
			chk = _validate_family_partner_accept(scene, payload)
		else:
			chk = _validate_family_child_accept(scene, payload)
		if bool(chk.get("ok", false)):
			continue
		var ev_def: Dictionary = TownEvents.get_event(event_id)
		_archive_cancelled_family_event(scene, i, entry, ev_def, str(chk.get("reason", "计划有变")), false)
		if event_id == "family_child":
			var pk: String = Households.pair_key(int(payload.get("rid_a", 0)), int(payload.get("rid_b", 0)))
			var asked_children: Dictionary = scene.family_state.get("asked_child_pairs", {})
			if not pk.is_empty() and asked_children.has(pk):
				asked_children.erase(pk)
				scene.family_state["asked_child_pairs"] = asked_children
		changed = true
	return changed


static func _apply_family_partner_accept(scene: TownScene, payload: Dictionary) -> void:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	var pk: String = Households.pair_key(ra, rb)
	if pk.is_empty():
		return
	var partners: Dictionary = scene.family_state.get("partners", {})
	partners[str(ra)] = rb
	partners[str(rb)] = ra
	scene.family_state["partners"] = partners
	var pdays: Dictionary = scene.family_state.get("partner_days", {})
	pdays[pk] = 0
	scene.family_state["partner_days"] = pdays
	var names_map: Dictionary = scene.family_state.get("names", {})
	var na: String = str(names_map.get(str(ra), "#%d" % ra))
	var nb: String = str(names_map.get(str(rb), "#%d" % rb))
	_append_family_memory(scene, ra, scene.total_days_survived, "partner", rb, nb)
	_append_family_memory(scene, rb, scene.total_days_survived, "partner", ra, na)
	scene.show_alert("喜结连理！【%s】与【%s】正式结为伴侣！" % [na, nb], Color(1.0, 0.80, 0.86), 5.0)
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.refresh()


static func _pick_child_name(scene: TownScene, child_rid: int) -> String:
	var used: Dictionary = {}
	for v in scene.villagers:
		if is_instance_valid(v):
			used[str(v.villager_name)] = true
	for n_v in GameData.VILLAGER_NAMES:
		var cand: String = str(n_v)
		if not used.has(cand):
			return cand
	return "新芽#%d" % child_rid


static func _apply_family_child_accept(scene: TownScene, payload: Dictionary) -> void:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	var pk: String = Households.pair_key(ra, rb)
	var child_rid: int = IdAllocator.allocate_resident_id(scene.people_state)
	var va: Node2D = scene.get_villager_by_resident_id(ra)
	var vb: Node2D = scene.get_villager_by_resident_id(rb)
	var ta: String = str(va.talent_id) if va != null else ""
	var tb: String = str(vb.talent_id) if vb != null else ""
	var inherited_talent: String = Households.pick_inherited_talent(child_rid, ra, ta, rb, tb, scene.world_seed)
	var cname: String = _pick_child_name(scene, child_rid)
	var dx: float = scene.rng_streams.randf_range_stream("residents", -42.0, 42.0) if scene.rng_streams != null else randf_range(-42.0, 42.0)
	var dy: float = scene.rng_streams.randf_range_stream("residents", 24.0, 56.0) if scene.rng_streams != null else randf_range(24.0, 56.0)
	var spawn_pos: Vector2 = scene.get_town_center_pos() + Vector2(dx, dy)
	var cnode: Node2D = scene._spawn_villager(cname, spawn_pos, "", 20, child_rid, inherited_talent, {}, scene.total_days_survived)

	var parents_map: Dictionary = scene.family_state.get("parents", {})
	parents_map[str(child_rid)] = [ra, rb]
	scene.family_state["parents"] = parents_map

	var children_map: Dictionary = scene.family_state.get("children", {})
	for prid in [ra, rb]:
		var prk: String = str(prid)
		var arr: Array = children_map.get(prk, [])
		if not arr.has(child_rid):
			arr.append(child_rid)
		children_map[prk] = arr
	scene.family_state["children"] = children_map

	var had_map: Dictionary = scene.family_state.get("had_child_pairs", {})
	had_map[pk] = true
	scene.family_state["had_child_pairs"] = had_map

	_append_family_memory(scene, child_rid, scene.total_days_survived, "birth", 0, "", cname)
	_append_family_memory(scene, ra, scene.total_days_survived, "birth", child_rid, cname)
	_append_family_memory(scene, rb, scene.total_days_survived, "birth", child_rid, cname)
	scene._jobs_dirty = true
	if is_instance_valid(cnode):
		cnode.refresh_age_visual()
	scene.show_alert("喜迎新生！【%s】出生了，正在小镇广场成长！" % cname, Color(0.75, 0.96, 1.0), 5.5)
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.refresh()


static func _on_villager_died_family_cleanup(scene: TownScene, v: Node2D) -> void:
	if scene.family_state.is_empty() or not is_instance_valid(v):
		return
	var rid: int = int(v.resident_id)
	var vname: String = str(v.villager_name)
	var names_map: Dictionary = scene.family_state.get("names", {})
	names_map[str(rid)] = vname
	scene.family_state["names"] = names_map

	var partner_rid: int = Households.get_partner_rid(scene.family_state, rid)
	if partner_rid > 0:
		var partners: Dictionary = scene.family_state.get("partners", {})
		partners.erase(str(rid))
		partners.erase(str(partner_rid))
		scene.family_state["partners"] = partners
		var grief_until: Dictionary = scene.family_state.get("grief_until", {})
		grief_until[str(partner_rid)] = scene.total_days_survived + Households.GRIEF_DAYS
		scene.family_state["grief_until"] = grief_until
		_append_family_memory(scene, partner_rid, scene.total_days_survived, "loss", rid, vname)

	for child_v in (scene.family_state.get("children", {}) as Dictionary).get(str(rid), []):
		var crid: int = int(child_v)
		if crid > 0:
			_append_family_memory(scene, crid, scene.total_days_survived, "loss", rid, vname)
