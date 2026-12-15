## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: diplomacy. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const DiplomacyTask = preload("res://intelligence/tasks/diplomacy.gd")


# ============================================================================
# Card 13: Neighbor Diplomacy, Aid Cooldowns & 3-Day Treaties
# ============================================================================

static func _hydrate_diplomacy_from_data(scene: TownScene, data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("diplomacy") is Dictionary:
			scene.diplomacy_state = Diplomacy.sanitize_state(exts["diplomacy"] as Dictionary)
		else:
			scene.diplomacy_state = Diplomacy.make_default_state()
	else:
		scene.diplomacy_state = Diplomacy.make_default_state()

	# Pre-13 save migration: mark met only for already-resolved landmarks without granting aid/treaty rewards
	for lm in scene.landmarks_by_id.values():
		if not (lm is Dictionary) or str(lm.get("outcome", "")).is_empty():
			continue
		var dfid: String = Diplomacy.get_faction_for_landmark(str(lm.get("type", "")))
		if not dfid.is_empty():
			Diplomacy.mark_met(scene.diplomacy_state, dfid, scene.total_days_survived, false)


static func _flush_queued_diplomacy_letters(scene: TownScene, cur_day: int) -> bool:
	if scene.diplomacy_state.is_empty():
		return false
	var ql: Array = scene.diplomacy_state.get("queued_letters", [])
	if ql.is_empty():
		return false
	ql.sort()
	var dlk: Dictionary = scene.diplomacy_state.get("delivered_letter_keys", {})
	var pending: Array = scene.event_state.get("pending", [])
	var remaining: Array[String] = []
	var sent_any: bool = false
	for qv in ql:
		var fid: String = str(qv)
		if not Diplomacy.FACTIONS.has(fid):
			continue
		var skey: String = "diplomacy_contact:%s" % fid
		if bool(dlk.get(skey, false)) or scene._has_event_source_key(skey):
			dlk[skey] = true
			continue
		if pending.size() >= scene.EVENT_PENDING_CAP:
			remaining.append(fid)
			continue
		var ev_id: String = str((Diplomacy.FACTIONS[fid] as Dictionary)["event_id"])
		if scene._append_pending_event(ev_id, cur_day, cur_day, skey, true, {"faction_id": fid}) != -1:
			dlk[skey] = true
			sent_any = true
		else:
			remaining.append(fid)
	scene.diplomacy_state["queued_letters"] = remaining
	scene.diplomacy_state["delivered_letter_keys"] = dlk
	return sent_any


static func _record_diplomacy_aid_success(scene: TownScene, faction_id: String, via_label: String) -> int:
	if scene.diplomacy_state.is_empty():
		scene.diplomacy_state = Diplomacy.make_default_state()
	var facs: Dictionary = scene.diplomacy_state.get("factions", {})
	var fstate: Dictionary = facs.get(faction_id, {})
	fstate["last_aid_day"] = scene.total_days_survived
	facs[faction_id] = fstate
	scene.diplomacy_state["factions"] = facs
	var new_rel: int = Diplomacy.adjust_relation(scene.diplomacy_state, faction_id, Diplomacy.AID_REL_GAIN)
	var fdef: Dictionary = Diplomacy.FACTIONS[faction_id]
	Diplomacy.append_history(scene.diplomacy_state, faction_id, {
		"day": scene.total_days_survived,
		"kind": "aid",
		"status": "aid_ok",
		"detail": "%s %s（消耗 %s）" % [via_label, str(fdef["short_name"]), str(fdef["aid_label"])],
		"rel_delta": Diplomacy.AID_REL_GAIN,
		"rel_after": new_rel,
		"treaty_id": 0,
	})
	if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open() and not scene.is_settling_new_day:
		scene.caravan_market_modal.refresh()
	return new_rel


## Manual aid action triggered from CaravanMarketModal's Neighbor Diplomacy tab.
static func aid_diplomacy_faction(scene: TownScene, faction_id: String) -> Dictionary:
	if scene.diplomacy_state.is_empty():
		scene.diplomacy_state = Diplomacy.make_default_state()
	var chk: Dictionary = Diplomacy.check_aid(scene.diplomacy_state, faction_id, scene.total_days_survived, scene.resources)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "无法援助"))}
	var cost: Dictionary = chk.get("cost", {})
	if not scene._consume_resources(cost):
		return {"ok": false, "reason": "库存不足，扣款失败"}
	var new_rel: int = _record_diplomacy_aid_success(scene, faction_id, "主动援助")
	scene._refresh_hud()
	scene._save_checkpoint()
	var fname: String = str((Diplomacy.FACTIONS[faction_id] as Dictionary)["name"])
	return {"ok": true, "relation": new_rel, "message": "已向【%s】援助 %s，关系升至 %d！" % [fname, str((Diplomacy.FACTIONS[faction_id] as Dictionary)["aid_label"]), new_rel]}


## Signs a 3-day treaty with faction_id (starts cur_day + 1, no resources deducted on signing day).
static func sign_diplomacy_treaty(scene: TownScene, faction_id: String) -> Dictionary:
	if scene.diplomacy_state.is_empty():
		scene.diplomacy_state = Diplomacy.make_default_state()
	var res: Dictionary = Diplomacy.sign_treaty(scene.diplomacy_state, faction_id, scene.total_days_survived)
	if not bool(res.get("ok", false)):
		return res
	scene._refresh_hud()
	scene._save_checkpoint()
	var fname: String = str((Diplomacy.FACTIONS[faction_id] as Dictionary)["name"])
	res["message"] = "已签署【%s】三日协议 #%d（第 %d~%d 天每日交割）！" % [fname, int(res["treaty_id"]), int(res["start_day"]), int(res["end_day"])]
	return res


static func _settle_daily_diplomacy_treaty(scene: TownScene, cur_day: int) -> bool:
	if scene.diplomacy_state.is_empty():
		return false
	var active: Dictionary = scene.diplomacy_state.get("active_treaty", {})
	if active.is_empty():
		return false
	var tid: int = int(active.get("id", 0))
	var fid: String = str(active.get("faction_id", ""))
	if not Diplomacy.FACTIONS.has(fid):
		return false
	var start_d: int = int(active.get("start_day", 999999))
	var runs: int = int(active.get("total_runs", 0))
	if cur_day < start_d or runs >= Diplomacy.TREATY_DURATION_DAYS:
		return false
	var ddays: Dictionary = active.get("delivered_days", {})
	if ddays.has(str(cur_day)):
		return false

	var fdef: Dictionary = Diplomacy.FACTIONS[fid]
	var give_d: Dictionary = fdef["treaty_give"]
	var take_d: Dictionary = fdef["treaty_take"]
	var gkey: String = str(give_d.keys()[0])
	var gneed: int = int(give_d[gkey])
	var tkey: String = str(take_d.keys()[0])
	var tgain: int = int(take_d[tkey])

	var prev_g: int = int(scene.resources.get(gkey, 0))
	var prev_t: int = int(scene.resources.get(tkey, 0))
	var after_g: int = prev_g
	var after_t: int = prev_t
	var status: String = ""
	var rel_delta: int = 0
	var summary_txt: String = ""

	if prev_g < gneed:
		status = "shortage"
		rel_delta = Diplomacy.TREATY_SHORTAGE_REL
		summary_txt = "协议#%d 缺货违约（%s %d/%d→不变）" % [tid, GameData.get_resource_name(gkey), prev_g, gneed]
	elif prev_t + tgain > scene.resource_cap:
		status = "warehouse_full"
		rel_delta = 0
		summary_txt = "协议#%d 仓库已满暂停（%s %d/%d，双方不动）" % [tid, GameData.get_resource_name(tkey), prev_t, scene.resource_cap]
	else:
		scene._consume_resources(give_d)
		scene.add_resource(tkey, tgain, scene.get_town_center_pos())
		after_g = int(scene.resources.get(gkey, 0))
		after_t = int(scene.resources.get(tkey, 0))
		status = "success"
		rel_delta = Diplomacy.TREATY_SUCCESS_REL
		summary_txt = "协议#%d 交割：%s %d→%d，%s %d→%d" % [
			tid,
			GameData.get_resource_name(gkey), prev_g, after_g,
			GameData.get_resource_name(tkey), prev_t, after_t,
		]

	ddays[str(cur_day)] = status
	active["delivered_days"] = ddays
	active["total_runs"] = runs + 1
	active["last_result"] = summary_txt
	active["last_reason"] = status
	scene.diplomacy_state["active_treaty"] = active

	var new_rel: int = Diplomacy.adjust_relation(scene.diplomacy_state, fid, rel_delta)
	Diplomacy.append_history(scene.diplomacy_state, fid, {
		"day": cur_day,
		"kind": "treaty_day",
		"status": status,
		"detail": summary_txt,
		"rel_delta": rel_delta,
		"rel_after": new_rel,
		"treaty_id": tid,
	})

	if int(active["total_runs"]) >= Diplomacy.TREATY_DURATION_DAYS:
		Diplomacy.append_history(scene.diplomacy_state, fid, {
			"day": cur_day,
			"kind": "treaty_archive",
			"status": "archived",
			"detail": "协议 #%d 已完成全部 %d 次交割并归档" % [tid, Diplomacy.TREATY_DURATION_DAYS],
			"rel_delta": 0,
			"rel_after": new_rel,
			"treaty_id": tid,
		})
		scene.diplomacy_state["active_treaty"] = {}
	return true


## Read-only query returning met neighbor settlements (used by Card 15 annual chronicle & modal summaries).
static func get_diplomacy_met_factions(scene: TownScene) -> Array[Dictionary]:
	if scene.diplomacy_state.is_empty():
		return []
	return Diplomacy.get_met_factions(scene.diplomacy_state)


## Commits an AI-negotiated draft treaty through existing Diplomacy signing rules with request_id dedup.
static func confirm_ai_negotiated_treaty(scene: TownScene, draft: Dictionary, request_id: String, settled_ids: Dictionary) -> Dictionary:
	var chk: Dictionary = DiplomacyTask.validate_confirm(draft, scene.diplomacy_state, scene.resources, settled_ids, request_id)
	if not bool(chk.get("ok", false)):
		return chk
	var res: Dictionary = sign_diplomacy_treaty(scene, str(chk["faction_id"]))
	if bool(res.get("ok", false)) and not request_id.is_empty():
		settled_ids[request_id] = true
	return res
