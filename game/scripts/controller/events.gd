## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: events. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const InventoryOps = preload("res://scripts/controller/inventory.gd")
const DayScheduler = preload("res://core/scheduler/day_scheduler.gd")
const LifeOps = preload("res://scripts/controller/resident_life.gd")
const EconomyOps = preload("res://scripts/controller/town_economy.gd")


# --- Town Events & Save Extensions (01-B+) ---

static func _make_default_event_state(current_day: int, is_legacy_save: bool) -> Dictionary:
	var next_p_day: int = 5
	if is_legacy_save and current_day >= 2:
		next_p_day = ((current_day - 2) / 3 + 1) * 3 + 2
	return {
		"last_day": current_day,
		"next_seq": 1,
		"next_periodic_day": next_p_day,
		"pending": [],
		"scheduled": [],
		"history": [],
		"pending_rewards": {},
	}


static func _sanitize_event_state(scene: TownScene, raw: Dictionary) -> Dictionary:
	var clean_pending: Array = []
	if raw.get("pending") is Array:
		for item in raw["pending"]:
			if item is Dictionary and TownEvents.EVENTS.has(str(item.get("event_id", ""))):
				clean_pending.append({
					"instance_id": int(item.get("instance_id", 0)),
					"event_id": str(item.get("event_id", "")),
					"created_day": int(item.get("created_day", 1)),
					"due_day": int(item.get("due_day", 0)),
					"source_key": str(item.get("source_key", "")),
					"reservation_id": str(item.get("reservation_id", "")),
					"is_followup": bool(item.get("is_followup", false)),
					"unread": bool(item.get("unread", true)),
					"payload": (item["payload"] as Dictionary).duplicate(true) if item.get("payload") is Dictionary else {},
				})

	var clean_scheduled: Array = []
	if raw.get("scheduled") is Array:
		for item in raw["scheduled"]:
			if item is Dictionary and TownEvents.EVENTS.has(str(item.get("event_id", ""))):
				clean_scheduled.append({
					"reservation_id": str(item.get("reservation_id", "")),
					"event_id": str(item.get("event_id", "")),
					"due_day": int(item.get("due_day", 1)),
					"source_instance_id": int(item.get("source_instance_id", 0)),
					"source_key": str(item.get("source_key", "")),
					"payload": (item["payload"] as Dictionary).duplicate(true) if item.get("payload") is Dictionary else {},
				})

	var clean_history: Array = []
	if raw.get("history") is Array:
		for item in raw["history"]:
			if item is Dictionary:
				var h_deltas: Dictionary = {}
				if item.get("deltas") is Dictionary:
					for dk in (item["deltas"] as Dictionary).keys():
						h_deltas[str(dk)] = int((item["deltas"] as Dictionary)[dk])
				var h_pending_rewards: Dictionary = {}
				if item.get("pending_rewards") is Dictionary:
					for pk in (item["pending_rewards"] as Dictionary).keys():
						h_pending_rewards[str(pk)] = int((item["pending_rewards"] as Dictionary)[pk])
				clean_history.append({
					"instance_id": int(item.get("instance_id", 0)),
					"event_id": str(item.get("event_id", "")),
					"title": str(item.get("title", "")),
					"option_id": str(item.get("option_id", "")),
					"option_label": str(item.get("option_label", "")),
					"day": int(item.get("day", 1)),
					"source_key": str(item.get("source_key", "")),
					"deltas": h_deltas,
					"morale_delta": float(item.get("morale_delta", 0.0)),
					"pending_rewards": h_pending_rewards,
				})
	while clean_history.size() > scene.EVENT_HISTORY_CAP:
		clean_history.remove_at(0)

	var clean_rewards: Dictionary = {}
	if raw.get("pending_rewards") is Dictionary:
		for rk in (raw["pending_rewards"] as Dictionary).keys():
			var amt: int = int((raw["pending_rewards"] as Dictionary)[rk])
			if amt > 0:
				clean_rewards[str(rk)] = amt

	return {
		"last_day": maxi(1, int(raw.get("last_day", scene.total_days_survived))),
		"next_seq": maxi(1, int(raw.get("next_seq", 1))),
		"next_periodic_day": maxi(5, int(raw.get("next_periodic_day", 5))),
		"pending": clean_pending,
		"scheduled": clean_scheduled,
		"history": clean_history,
		"pending_rewards": clean_rewards,
	}


static func build_day_scheduler(scene: TownScene) -> DayScheduler:
	var sched := DayScheduler.new()
	# Order per workorder spec: rewards -> arrivals -> treaties -> outpost -> families -> festivals -> followups -> diplo -> periodic
	sched.register_phase("pending_rewards", func(_d: int, _res: Dictionary) -> bool:
		return _flush_pending_event_rewards(scene)
	)
	sched.register_phase("outpost_arrivals", func(d: int, _res: Dictionary) -> bool:
		return scene._settle_outpost_arrivals(d)
	)
	sched.register_phase("diplomacy_treaty", func(d: int, _res: Dictionary) -> bool:
		return scene._settle_daily_diplomacy_treaty(d)
	)
	sched.register_phase("outpost_daily", func(d: int, _res: Dictionary) -> bool:
		return scene._settle_outpost_daily(d)
	)
	sched.register_phase("families", func(d: int, _res: Dictionary) -> bool:
		return scene._run_daily_family_step(d)
	)
	sched.register_phase("festivals", func(_d: int, _res: Dictionary) -> bool:
		return scene._settle_daily_festival()
	)
	sched.register_phase("followup_events", func(d: int, _res: Dictionary) -> bool:
		return _deliver_due_followup_events(scene, d)
	)
	sched.register_phase("diplomacy_letters", func(d: int, _res: Dictionary) -> bool:
		return scene._flush_queued_diplomacy_letters(d)
	)
	sched.register_phase("periodic_events", func(d: int, res: Dictionary) -> bool:
		var blocked := bool(res.get("followup_events", false)) or bool(res.get("diplomacy_letters", false))
		return _deliver_periodic_town_event(scene, d, blocked)
	)
	# Evaluate after arrivals and family changes, inside the same save barrier.
	sched.register_phase("resident_life", func(d: int, _res: Dictionary) -> bool:
		return LifeOps.settle_day(scene, d)
	)
	# Wages, sales and meals settle after resident life, inside the same save barrier.
	sched.register_phase("town_economy", func(d: int, _res: Dictionary) -> bool:
		return EconomyOps.settle_day(scene, d)
	)
	return sched


static func _on_new_day_settled(scene: TownScene) -> bool:
	if scene.event_state.is_empty():
		scene.event_state = _make_default_event_state(scene.total_days_survived, false)
	var cur_day: int = scene.total_days_survived
	if scene.day_scheduler == null:
		scene.day_scheduler = build_day_scheduler(scene)
	var sched := scene.day_scheduler as DayScheduler
	var last_day: int = int(scene.event_state.get("last_day", 0))
	if cur_day <= last_day:
		return false
	scene.event_state["last_day"] = cur_day
	var outer_settling: bool = scene.is_settling_new_day
	scene.is_settling_new_day = true
	var run_res: Dictionary = sched.run_day(last_day, cur_day)
	scene.is_settling_new_day = outer_settling
	var results: Dictionary = run_res.get("results", {})
	var raw_order: Array = run_res.get("order", [])
	scene.last_day_settlement_order.clear()
	for pid in raw_order:
		scene.last_day_settlement_order.append(str(pid))

	var rewards_dirty: bool = bool(results.get("pending_rewards", false))
	var ship_dirty: bool = bool(results.get("outpost_arrivals", false))
	var diplo_dirty: bool = bool(results.get("diplomacy_treaty", false))
	var outpost_dirty: bool = bool(results.get("outpost_daily", false))
	var family_dirty: bool = bool(results.get("families", false))
	var fest_dirty: bool = bool(results.get("festivals", false))
	var added_followup: bool = bool(results.get("followup_events", false))
	var added_diplo_letter: bool = bool(results.get("diplomacy_letters", false))
	var added_periodic: bool = bool(results.get("periodic_events", false))

	var life_dirty: bool = bool(results.get("resident_life", false))
	var economy_dirty: bool = bool(results.get("town_economy", false))
	var inbox_dirty := added_followup or added_diplo_letter or added_periodic or family_dirty
	var changed := rewards_dirty or inbox_dirty or life_dirty or economy_dirty or fest_dirty or diplo_dirty or ship_dirty or outpost_dirty
	if inbox_dirty:
		scene._inbox_flash_timer = 5.0
	if changed:
		scene._refresh_hud()
	if inbox_dirty:
		if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
			scene.event_inbox_modal.refresh()
	if fest_dirty or family_dirty or life_dirty or economy_dirty:
		if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
			scene.pastoral_modal.refresh()
	if diplo_dirty or added_diplo_letter:
		if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
			scene.caravan_market_modal.refresh()
	if ship_dirty or outpost_dirty:
		if scene.outpost_modal != null and scene.outpost_modal.is_open():
			scene.outpost_modal.refresh()
		if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
			scene.noble_rank_modal.refresh()
	return changed


static func _flush_pending_event_rewards(scene: TownScene) -> bool:
	if scene.event_state.is_empty():
		return false
	var changed: bool = false
	var pending_r: Dictionary = scene.event_state.get("pending_rewards", {})
	for rtype in pending_r.keys().duplicate():
		var amt: int = int(pending_r[rtype])
		if amt <= 0:
			pending_r.erase(rtype)
			changed = true
			continue
		var receipt := InventoryOps.deposit_resource(scene, str(rtype), amt, scene.get_town_center_pos())
		var rem: int = int(receipt.get("remaining", 0))
		if int(receipt.get("received", 0)) > 0 or rem != amt:
			changed = true
		if rem > 0:
			pending_r[rtype] = rem
		else:
			pending_r.erase(rtype)

	for lmid in scene.landmarks_by_id.keys():
		var claimed: Dictionary = scene.claim_landmark_rewards(str(lmid))
		if not claimed.is_empty():
			changed = true
	return changed


static func _deliver_due_followup_events(scene: TownScene, cur_day: int) -> bool:
	var scheduled: Array = scene.event_state.get("scheduled", [])
	if scheduled.is_empty():
		return false
	var changed: bool = false
	var remaining: Array = []
	var delivered_any: bool = false
	for item in scheduled:
		if not (item is Dictionary):
			continue
		var due_day: int = int(item.get("due_day", 0))
		if due_day > cur_day:
			remaining.append(item)
			continue
		var res_id: String = str(item.get("reservation_id", ""))
		if not res_id.is_empty() and _has_pending_reservation(scene, res_id):
			changed = true
			continue
		var pending: Array = scene.event_state.get("pending", [])
		if pending.size() >= scene.EVENT_PENDING_CAP:
			item["due_day"] = cur_day + 1
			remaining.append(item)
			changed = true
			continue
		var ev_id: String = str(item.get("event_id", ""))
		var src_key: String = str(item.get("source_key", ""))
		var payload: Dictionary = (item["payload"] as Dictionary).duplicate(true) if item.get("payload") is Dictionary else {}
		_append_pending_event(scene, ev_id, cur_day, due_day, src_key, true, payload, res_id)
		delivered_any = true
		changed = true
	if changed:
		scene.event_state["scheduled"] = remaining
	return delivered_any


static func _deliver_periodic_town_event(scene: TownScene, cur_day: int, has_followup_today: bool = false) -> bool:
	var pending: Array = scene.event_state.get("pending", [])
	if cur_day == 2:
		var day2_key: String = "daily:2:travelers"
		if _has_event_source_key(scene, day2_key) or pending.size() >= scene.EVENT_PENDING_CAP:
			return false
		if _append_pending_event(scene, "travelers", cur_day, cur_day, day2_key, false, {}) != -1:
			if scene.director_state.is_empty():
				scene.director_state = EventDirector.make_default_state(scene.villagers_lost, cur_day)
			EventDirector.update_daily_loss_window(scene.director_state, cur_day, scene.villagers_lost)
			EventDirector.record_enqueued(scene.director_state, "travelers", cur_day, {"reason": "第 2 天固定来信"})
			return true
		return false

	if scene.periodic_event_picker.is_valid():
		var next_p_day: int = int(scene.event_state.get("next_periodic_day", 5))
		if cur_day < next_p_day:
			return false
		scene.event_state["next_periodic_day"] = cur_day + 3
		if pending.size() >= scene.EVENT_PENDING_CAP:
			return false
		var override_id: String = str(scene.periodic_event_picker.call(cur_day))
		if override_id.is_empty():
			return false
		var okey: String = "daily:%d:%s" % [cur_day, override_id]
		if _has_event_source_key(scene, okey):
			return false
		return _append_pending_event(scene, override_id, cur_day, cur_day, okey, false, {}) != -1

	if scene.director_state.is_empty():
		scene.director_state = EventDirector.make_default_state(scene.villagers_lost, cur_day)
	if int(scene.director_state.get("last_evaluated_day", 0)) >= cur_day:
		return false

	var snap: Dictionary = scene._build_director_snapshot(cur_day, has_followup_today)
	var eval_res: Dictionary = EventDirector.evaluate_daily(scene.director_state, snap)
	var ev_id: String = str(eval_res.get("selected_id", ""))
	if ev_id.is_empty():
		EventDirector.record_skipped(scene.director_state, cur_day, eval_res)
		return false
	var skey: String = "daily:%d:%s" % [cur_day, ev_id]
	if _has_event_source_key(scene, skey):
		EventDirector.record_skipped(scene.director_state, cur_day, eval_res)
		return false
	if _append_pending_event(scene, ev_id, cur_day, cur_day, skey, false, {}) != -1:
		EventDirector.record_enqueued(scene.director_state, ev_id, cur_day, eval_res)
		return true
	EventDirector.record_skipped(scene.director_state, cur_day, eval_res)
	return false


static func _pick_periodic_event_id(scene: TownScene, day: int) -> String:
	if scene.periodic_event_picker.is_valid():
		return str(scene.periodic_event_picker.call(day))
	return TownEvents.pick_random_event_id(scene.world_seed, day)


static func _append_pending_event(scene: TownScene, event_id: String, created_day: int, due_day: int, source_key: String, is_followup: bool, payload: Dictionary, reservation_id: String = "") -> int:
	if not TownEvents.EVENTS.has(event_id):
		return -1
	var seq: int = int(scene.event_state.get("next_seq", 1))
	scene.event_state["next_seq"] = seq + 1
	var entry: Dictionary = {
		"instance_id": seq,
		"event_id": event_id,
		"created_day": created_day,
		"due_day": due_day,
		"source_key": source_key,
		"reservation_id": reservation_id,
		"is_followup": is_followup,
		"unread": true,
		"payload": payload.duplicate(true),
	}
	var pending: Array = scene.event_state.get("pending", [])
	pending.append(entry)
	scene.event_state["pending"] = pending
	return seq


static func _has_pending_reservation(scene: TownScene, reservation_id: String) -> bool:
	if reservation_id.is_empty():
		return false
	for item in scene.event_state.get("pending", []):
		if item is Dictionary and str(item.get("reservation_id", "")) == reservation_id:
			return true
	return false


static func _has_event_source_key(scene: TownScene, source_key: String) -> bool:
	if source_key.is_empty():
		return false
	for item in scene.event_state.get("pending", []):
		if item is Dictionary and str(item.get("source_key", "")) == source_key:
			return true
	for item in scene.event_state.get("scheduled", []):
		if item is Dictionary and str(item.get("source_key", "")) == source_key:
			return true
	for item in scene.event_state.get("history", []):
		if item is Dictionary and str(item.get("source_key", "")) == source_key:
			return true
	return false


static func enqueue_event(scene: TownScene, source_key: String, event_id: String, payload: Dictionary = {}) -> int:
	if scene.event_state.is_empty():
		scene.event_state = _make_default_event_state(scene.total_days_survived, false)
	if not TownEvents.EVENTS.has(event_id):
		return -1
	if not source_key.is_empty() and _has_event_source_key(scene, source_key):
		return -1
	var due_day: int = int(payload.get("due_day", scene.total_days_survived))
	var is_followup: bool = bool(payload.get("is_followup", false))
	var seq: int = _append_pending_event(scene, event_id, scene.total_days_survived, due_day, source_key, is_followup, payload)
	if seq != -1:
		scene._inbox_flash_timer = 5.0
		scene._refresh_hud()
		if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
			scene.event_inbox_modal.refresh()
	return seq


static func resolve_event(scene: TownScene, instance_id: int, option_id: String) -> Dictionary:
	if scene.event_state.is_empty():
		return {"ok": false, "reason": "事件状态尚未初始化"}
	var pending: Array = scene.event_state.get("pending", [])
	var pending_idx: int = -1
	for i in range(pending.size()):
		var item: Variant = pending[i]
		if item is Dictionary and int(item.get("instance_id", -1)) == instance_id:
			pending_idx = i
			break
	if pending_idx == -1:
		return {"ok": false, "reason": "信件不存在或已处理"}

	var entry: Dictionary = pending[pending_idx]
	var event_id: String = str(entry.get("event_id", ""))
	var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
	var ev_def: Dictionary = TownEvents.get_event(event_id)
	if event_id == "family_partner" and option_id == "accept":
		var fchk: Dictionary = scene._validate_family_partner_accept(payload)
		if not bool(fchk.get("ok", false)):
			return scene._archive_cancelled_family_event(pending_idx, entry, ev_def, str(fchk.get("reason", "计划有变")))
	elif event_id == "family_child" and option_id == "accept":
		var cchk: Dictionary = scene._validate_family_child_accept(payload)
		if not bool(cchk.get("ok", false)):
			return scene._archive_cancelled_family_event(pending_idx, entry, ev_def, str(cchk.get("reason", "计划有变")))
	elif (event_id == "diplomacy_ridge" or event_id == "diplomacy_grove") and option_id == "accept":
		var dfid_pre: String = "ridge" if event_id == "diplomacy_ridge" else "grove"
		var achk: Dictionary = Diplomacy.check_aid(scene.diplomacy_state, dfid_pre, scene.total_days_survived, scene.resources)
		if not bool(achk.get("ok", false)):
			return {"ok": false, "reason": str(achk.get("reason", "当前不可援助"))}

	var snap: Dictionary = {"resources": scene.resources.duplicate(), "day": scene.total_days_survived}
	var prev: Dictionary = TownEvents.preview(event_id, option_id, snap)
	if not bool(prev.get("ok", false)):
		return {"ok": false, "reason": str(prev.get("reason", "无法执行该选择"))}

	var opt_def: Dictionary = TownEvents.get_option(event_id, option_id)
	var cost: Dictionary = opt_def.get("cost", {})
	var reward: Dictionary = opt_def.get("reward", {})
	if not cost.is_empty() and not scene._consume_resources(cost):
		return {"ok": false, "reason": "库存不足，无法扣除所需物资"}

	var actual_deltas: Dictionary = {}
	for ck in cost.keys():
		var ckey: String = str(ck)
		actual_deltas[ckey] = int(actual_deltas.get(ckey, 0)) - int(cost[ck])

	var overflow_map: Dictionary = {}
	for rk in reward.keys():
		var rkey: String = str(rk)
		var amt: int = int(reward[rk])
		if amt <= 0:
			continue
		if rkey == "gold" or rkey == "blueprint":
			scene.add_resource(rkey, amt, scene.get_town_center_pos())
			actual_deltas[rkey] = int(actual_deltas.get(rkey, 0)) + amt
		else:
			var cur: int = int(scene.resources.get(rkey, 0))
			var space: int = maxi(0, scene.resource_cap - cur)
			var give: int = mini(amt, space)
			var overflow: int = amt - give
			if give > 0:
				scene.add_resource(rkey, give, scene.get_town_center_pos())
				actual_deltas[rkey] = int(actual_deltas.get(rkey, 0)) + give
			if overflow > 0:
				var pr: Dictionary = scene.event_state.get("pending_rewards", {})
				pr[rkey] = int(pr.get(rkey, 0)) + overflow
				scene.event_state["pending_rewards"] = pr
				overflow_map[rkey] = overflow

	var morale_delta: float = float(opt_def.get("morale_delta", 0.0))
	if not is_zero_approx(morale_delta):
		scene.adjust_morale(morale_delta)

	if option_id == "accept":
		if event_id == "family_partner":
			scene._apply_family_partner_accept(payload)
		elif event_id == "family_child":
			scene._apply_family_child_accept(payload)
		elif event_id == "diplomacy_ridge" or event_id == "diplomacy_grove":
			var dfid_done: String = "ridge" if event_id == "diplomacy_ridge" else "grove"
			scene._record_diplomacy_aid_success(dfid_done, "来信援助")

	var followup_id: String = str(prev.get("followup_event_id", ""))
	var due_day: int = int(prev.get("due_day", 0))
	if not followup_id.is_empty():
		var res_id: String = "followup_%d" % instance_id
		if not _has_scheduled_reservation(scene, res_id):
			var scheduled: Array = scene.event_state.get("scheduled", [])
			scheduled.append({
				"reservation_id": res_id,
				"event_id": followup_id,
				"due_day": due_day,
				"source_instance_id": instance_id,
				"source_key": "followup:%d:%s" % [instance_id, followup_id],
				"payload": {},
			})
			scene.event_state["scheduled"] = scheduled

	pending.remove_at(pending_idx)
	scene.event_state["pending"] = pending

	var history: Array = scene.event_state.get("history", [])
	history.append({
		"instance_id": instance_id,
		"event_id": event_id,
		"title": str(payload.get("title_text", ev_def.get("title", event_id))),
		"option_id": option_id,
		"option_label": str(opt_def.get("label", option_id)),
		"day": scene.total_days_survived,
		"source_key": str(entry.get("source_key", "")),
		"deltas": actual_deltas,
		"morale_delta": morale_delta,
		"pending_rewards": overflow_map,
	})
	while history.size() > scene.EVENT_HISTORY_CAP:
		history.remove_at(0)
	scene.event_state["history"] = history

	scene._refresh_hud()
	scene._save_checkpoint()
	if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
		scene.event_inbox_modal.refresh()
	return {
		"ok": true,
		"reason": "",
		"deltas": actual_deltas,
		"morale_delta": morale_delta,
		"pending_rewards": overflow_map,
		"followup_event_id": followup_id,
		"due_day": due_day,
	}


static func _has_scheduled_reservation(scene: TownScene, reservation_id: String) -> bool:
	if reservation_id.is_empty():
		return false
	for item in scene.event_state.get("scheduled", []):
		if item is Dictionary and str(item.get("reservation_id", "")) == reservation_id:
			return true
	return false


static func get_inbox_counts(scene: TownScene) -> Dictionary:
	var pending: Array = scene.event_state.get("pending", [])
	var unread_cnt: int = 0
	for item in pending:
		if item is Dictionary and bool(item.get("unread", false)):
			unread_cnt += 1
	return {
		"pending": pending.size(),
		"unread": unread_cnt,
	}


static func mark_all_events_read(scene: TownScene) -> void:
	for item in scene.event_state.get("pending", []):
		if item is Dictionary:
			item["unread"] = false
	scene._inbox_flash_timer = 0.0
	scene._refresh_hud()


static func _open_event_inbox_modal(scene: TownScene, tab_idx: int = 0) -> void:
	if scene.event_inbox_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if scene.event_inbox_modal.is_open():
		scene.event_inbox_modal.close()
		return
	if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
		scene.tech_tree_modal.close()
	if scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open():
		scene.hero_garrison_modal.close()
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.close()
	if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
		scene.noble_rank_modal.close()
	if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
		scene.caravan_market_modal.close()
	if scene.expedition_modal != null:
		scene.expedition_modal.visible = false
	scene._inbox_flash_timer = 0.0
	scene.event_inbox_modal.open(tab_idx)
	scene._refresh_hud()


static func _on_modal_closed(scene: TownScene) -> void:
	scene._modal_closed_frame = Engine.get_process_frames()
	scene._refresh_hud()


static func _is_any_blocking_modal_open(scene: TownScene) -> bool:
	return (
		(scene.event_inbox_modal != null and scene.event_inbox_modal.is_open())
		or (scene.landmark_modal != null and scene.landmark_modal.is_open())
		or (scene.pet_modal != null and scene.pet_modal.is_open())
		or (scene.museum_modal != null and scene.museum_modal.is_open())
		or (scene.cave_modal != null and scene.cave_modal.is_open())
		or (scene.outpost_modal != null and scene.outpost_modal.is_open())
		or (scene.pastoral_modal != null and scene.pastoral_modal.is_open())
		or (scene.noble_rank_modal != null and scene.noble_rank_modal.is_open())
		or (scene.caravan_market_modal != null and scene.caravan_market_modal.is_open())
		or (scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open())
		or (scene.tech_tree_modal != null and scene.tech_tree_modal.is_open())
		or (scene.expedition_modal != null and scene.expedition_modal.visible)
		or (scene.pause_modal != null and scene.pause_modal.visible)
		or (scene.help_modal != null and scene.help_modal.visible)
	)
