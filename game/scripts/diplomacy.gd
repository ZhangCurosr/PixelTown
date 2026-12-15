# Usage: var res := Diplomacy.sign_treaty(diplomacy_state, "ridge", cur_day)
# Runtime: Godot 4.8 GDScript (pure static neighbor settlement diplomacy, aid cooldowns, 3-day treaty rules & ledger).
# Does: Tracks met status, -100..100 relation, 5-day aid cooldowns, queued first-contact letters, active 3-day
# trade treaties with daily deduplication & bounded (8) interaction logs, and read-only met-faction queries for Card 15.
# Does not: Mutate settlement resource pools directly or open modal UI trees on its own.
class_name Diplomacy
extends RefCounted

const FACTION_ORDER: Array[String] = ["ridge", "grove"]
const REL_MIN: int = -100
const REL_MAX: int = 100
const AID_REL_GAIN: int = 20
const AID_COOLDOWN_DAYS: int = 5
const TREATY_MIN_REL: int = 20
const TREATY_DURATION_DAYS: int = 3
const TREATY_SUCCESS_REL: int = 2
const TREATY_SHORTAGE_REL: int = -5
const HISTORY_CAP: int = 8

const FACTIONS: Dictionary = {
	"ridge": {
		"id": "ridge",
		"name": "山城（苍岩）",
		"short_name": "山城",
		"landmark_type": "mine_shaft",
		"clue": "探索并勘查「废弃矿洞」地标后可结识山城。",
		"aid_cost": {"ration": 4},
		"aid_label": "4 面包",
		"treaty_give": {"food": 4},
		"treaty_take": {"ore": 3},
		"treaty_give_label": "4 小麦",
		"treaty_take_label": "3 铁矿",
		"treaty_total_label": "12 小麦（每天 4 小麦）",
		"event_id": "diplomacy_ridge",
	},
	"grove": {
		"id": "grove",
		"name": "林谷（青苔）",
		"short_name": "林谷",
		"landmark_type": "old_village",
		"clue": "探索并调查「雾中旧村」地标后可结识林谷。",
		"aid_cost": {"stone": 6},
		"aid_label": "6 石料",
		"treaty_give": {"stone": 3},
		"treaty_take": {"wood": 5},
		"treaty_give_label": "3 石料",
		"treaty_take_label": "5 木材",
		"treaty_total_label": "9 石料（每天 3 石料）",
		"event_id": "diplomacy_grove",
	},
}


static func _make_faction_default() -> Dictionary:
	return {
		"met": false,
		"met_day": 0,
		"relation": 0,
		"last_aid_day": 0,
		"history": [],
	}


## Creates a fresh empty extensions.diplomacy state.
static func make_default_state() -> Dictionary:
	var facs: Dictionary = {}
	for fid in FACTION_ORDER:
		facs[fid] = _make_faction_default()
	return {
		"next_treaty_id": 1,
		"active_treaty": {},
		"queued_letters": [],
		"delivered_letter_keys": {},
		"factions": facs,
	}


## Sanitizes loaded diplomacy state and guarantees integer typing after JSON roundtrips.
static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	out["next_treaty_id"] = maxi(1, int(raw.get("next_treaty_id", 1)))
	if raw.get("queued_letters") is Array:
		var ql: Array[String] = []
		for qv in raw["queued_letters"]:
			var qid: String = str(qv)
			if FACTIONS.has(qid) and not ql.has(qid):
				ql.append(qid)
		ql.sort()
		out["queued_letters"] = ql
	if raw.get("delivered_letter_keys") is Dictionary:
		var dlk: Dictionary = {}
		for k in (raw["delivered_letter_keys"] as Dictionary).keys():
			if bool((raw["delivered_letter_keys"] as Dictionary)[k]):
				dlk[str(k)] = true
		out["delivered_letter_keys"] = dlk

	if raw.get("factions") is Dictionary:
		var raw_f: Dictionary = raw["factions"]
		var facs: Dictionary = out["factions"]
		for fid in FACTION_ORDER:
			if not (raw_f.get(fid) is Dictionary):
				continue
			var rf: Dictionary = raw_f[fid]
			var clean_h: Array = []
			if rf.get("history") is Array:
				for item in rf["history"]:
					if item is Dictionary:
						clean_h.append({
							"day": int((item as Dictionary).get("day", 1)),
							"kind": str((item as Dictionary).get("kind", "")),
							"status": str((item as Dictionary).get("status", "")),
							"detail": str((item as Dictionary).get("detail", "")),
							"rel_delta": int((item as Dictionary).get("rel_delta", 0)),
							"rel_after": int((item as Dictionary).get("rel_after", 0)),
							"treaty_id": int((item as Dictionary).get("treaty_id", 0)),
						})
				while clean_h.size() > HISTORY_CAP:
					clean_h.remove_at(0)
			facs[fid] = {
				"met": bool(rf.get("met", false)),
				"met_day": maxi(0, int(rf.get("met_day", 0))),
				"relation": clampi(int(rf.get("relation", 0)), REL_MIN, REL_MAX),
				"last_aid_day": maxi(0, int(rf.get("last_aid_day", 0))),
				"history": clean_h,
			}
		out["factions"] = facs

	if raw.get("active_treaty") is Dictionary and not (raw["active_treaty"] as Dictionary).is_empty():
		var rt: Dictionary = raw["active_treaty"]
		var tfid: String = str(rt.get("faction_id", ""))
		if FACTIONS.has(tfid):
			var ddays: Dictionary = {}
			if rt.get("delivered_days") is Dictionary:
				for dk in (rt["delivered_days"] as Dictionary).keys():
					ddays[str(dk)] = str((rt["delivered_days"] as Dictionary)[dk])
			out["active_treaty"] = {
				"id": maxi(1, int(rt.get("id", 1))),
				"faction_id": tfid,
				"signed_day": maxi(1, int(rt.get("signed_day", 1))),
				"start_day": maxi(1, int(rt.get("start_day", 2))),
				"end_day": maxi(1, int(rt.get("end_day", 4))),
				"total_runs": clampi(int(rt.get("total_runs", 0)), 0, TREATY_DURATION_DAYS),
				"delivered_days": ddays,
				"last_result": str(rt.get("last_result", "")),
				"last_reason": str(rt.get("last_reason", "")),
			}
	return out


## Finds the faction ID mapped to landmark_type ("mine_shaft" -> "ridge", "old_village" -> "grove"), or "".
static func get_faction_for_landmark(landmark_type: String) -> String:
	for fid in FACTION_ORDER:
		if str((FACTIONS[fid] as Dictionary)["landmark_type"]) == landmark_type:
			return fid
	return ""


## Marks faction_id as met on cur_day if not already met; preserves relation if already met.
static func mark_met(state: Dictionary, faction_id: String, cur_day: int, queue_contact: bool = true) -> bool:
	if not FACTIONS.has(faction_id):
		return false
	var facs: Dictionary = state.get("factions", {})
	var fstate: Dictionary = facs.get(faction_id, _make_faction_default())
	if bool(fstate.get("met", false)):
		return false
	fstate["met"] = true
	fstate["met_day"] = maxi(1, cur_day)
	facs[faction_id] = fstate
	state["factions"] = facs
	append_history(state, faction_id, {
		"day": maxi(1, cur_day),
		"kind": "met",
		"status": "met",
		"detail": "初次结识 %s" % str((FACTIONS[faction_id] as Dictionary)["name"]),
		"rel_delta": 0,
		"rel_after": int(fstate["relation"]),
		"treaty_id": 0,
	})
	if queue_contact:
		var dlk: Dictionary = state.get("delivered_letter_keys", {})
		var skey: String = "diplomacy_contact:%s" % faction_id
		var ql: Array = state.get("queued_letters", [])
		if not bool(dlk.get(skey, false)) and not ql.has(faction_id):
			ql.append(faction_id)
			ql.sort()
			state["queued_letters"] = ql
	return true


## Adjusts relation score clamped strictly to [REL_MIN, REL_MAX] and returns the new score.
static func adjust_relation(state: Dictionary, faction_id: String, delta: int) -> int:
	if not FACTIONS.has(faction_id):
		return 0
	var facs: Dictionary = state.get("factions", {})
	var fstate: Dictionary = facs.get(faction_id, _make_faction_default())
	var next_rel: int = clampi(int(fstate.get("relation", 0)) + delta, REL_MIN, REL_MAX)
	fstate["relation"] = next_rel
	facs[faction_id] = fstate
	state["factions"] = facs
	return next_rel


## Validates whether faction_id can be aided on cur_day with current resources (5-day cooldown across both paths).
static func check_aid(state: Dictionary, faction_id: String, cur_day: int, resources: Dictionary) -> Dictionary:
	if not FACTIONS.has(faction_id):
		return {"ok": false, "reason": "未知聚落编号"}
	var fstate: Dictionary = (state.get("factions", {}) as Dictionary).get(faction_id, _make_faction_default())
	if not bool(fstate.get("met", false)):
		return {"ok": false, "reason": "尚未结识该聚落"}
	var last_aid: int = int(fstate.get("last_aid_day", 0))
	if last_aid > 0 and (cur_day - last_aid) < AID_COOLDOWN_DAYS:
		var wait_d: int = AID_COOLDOWN_DAYS - (cur_day - last_aid)
		return {"ok": false, "reason": "援助冷却中，还需等待 %d 天" % wait_d, "cooldown_left": wait_d}
	var cost: Dictionary = (FACTIONS[faction_id] as Dictionary)["aid_cost"]
	for ck in cost.keys():
		var need: int = int(cost[ck])
		var have: int = int(resources.get(str(ck), 0))
		if have < need:
			return {"ok": false, "reason": "物资不足（需要 %s，现有 %d）" % [str((FACTIONS[faction_id] as Dictionary)["aid_label"]), have], "cooldown_left": 0}
	return {"ok": true, "reason": "", "cooldown_left": 0, "cost": cost.duplicate()}


## Checks whether a 3-day treaty can be signed with faction_id (no active treaty globally, relation >= 20).
static func check_sign_treaty(state: Dictionary, faction_id: String) -> Dictionary:
	if not FACTIONS.has(faction_id):
		return {"ok": false, "reason": "未知聚落编号"}
	var fstate: Dictionary = (state.get("factions", {}) as Dictionary).get(faction_id, _make_faction_default())
	if not bool(fstate.get("met", false)):
		return {"ok": false, "reason": "尚未结识该聚落"}
	var active: Dictionary = state.get("active_treaty", {})
	if not active.is_empty():
		var afid: String = str(active.get("faction_id", ""))
		var aname: String = str((FACTIONS.get(afid, {}) as Dictionary).get("short_name", afid))
		return {"ok": false, "reason": "当前已有生效协议（%s，第 %d~%d 天），到期前不可另签" % [aname, int(active.get("start_day", 1)), int(active.get("end_day", 1))]}
	var rel: int = int(fstate.get("relation", 0))
	if rel < TREATY_MIN_REL:
		return {"ok": false, "reason": "关系需达到 %d 才可签约（当前 %d）" % [TREATY_MIN_REL, rel]}
	return {"ok": true, "reason": ""}


## Registers a new 3-day treaty starting on cur_day + 1 (no deduction on signing day).
static func sign_treaty(state: Dictionary, faction_id: String, cur_day: int) -> Dictionary:
	var chk: Dictionary = check_sign_treaty(state, faction_id)
	if not bool(chk.get("ok", false)):
		return chk
	var tid: int = int(state.get("next_treaty_id", 1))
	state["next_treaty_id"] = tid + 1
	var start_d: int = cur_day + 1
	var end_d: int = cur_day + TREATY_DURATION_DAYS
	var treaty: Dictionary = {
		"id": tid,
		"faction_id": faction_id,
		"signed_day": cur_day,
		"start_day": start_d,
		"end_day": end_d,
		"total_runs": 0,
		"delivered_days": {},
		"last_result": "待首次交割（第 %d 天）" % start_d,
		"last_reason": "",
	}
	state["active_treaty"] = treaty
	var rel: int = int(((state.get("factions", {}) as Dictionary).get(faction_id, {}) as Dictionary).get("relation", 0))
	append_history(state, faction_id, {
		"day": cur_day,
		"kind": "treaty_sign",
		"status": "signed",
		"detail": "签署三日协议 #%d（第 %d~%d 天生效）" % [tid, start_d, end_d],
		"rel_delta": 0,
		"rel_after": rel,
		"treaty_id": tid,
	})
	return {"ok": true, "reason": "", "treaty_id": tid, "start_day": start_d, "end_day": end_d}


## Computes live shortfall text for the next delivery of active_treaty against resources and cap (read-only).
static func get_next_delivery_shortfall_text(state: Dictionary, resources: Dictionary, resource_cap: int) -> String:
	var active: Dictionary = state.get("active_treaty", {})
	if active.is_empty():
		return "当前无生效协议"
	var fid: String = str(active.get("faction_id", ""))
	if not FACTIONS.has(fid):
		return ""
	var fdef: Dictionary = FACTIONS[fid]
	var give_d: Dictionary = fdef["treaty_give"]
	var take_d: Dictionary = fdef["treaty_take"]
	for gk in give_d.keys():
		var need: int = int(give_d[gk])
		var have: int = int(resources.get(str(gk), 0))
		if have < need:
			return "下一笔缺口：缺 %d（需 %s，现有 %d）" % [need - have, str(fdef["treaty_give_label"]), have]
	for tk in take_d.keys():
		var gain: int = int(take_d[tk])
		var cur: int = int(resources.get(str(tk), 0))
		if cur + gain > resource_cap:
			return "下一笔提示：仓库接近上限（现有 %d/%d，需空位 %d）" % [cur, resource_cap, gain]
	return "下一笔可正常交割（备妥 %s）" % str(fdef["treaty_give_label"])


## Appends a bounded (HISTORY_CAP = 8) ledger entry for faction_id without adding duplicates on same treaty/day.
static func append_history(state: Dictionary, faction_id: String, entry: Dictionary) -> void:
	if not FACTIONS.has(faction_id):
		return
	var facs: Dictionary = state.get("factions", {})
	var fstate: Dictionary = facs.get(faction_id, _make_faction_default())
	var hist: Array = fstate.get("history", [])
	var tid: int = int(entry.get("treaty_id", 0))
	var d: int = int(entry.get("day", 1))
	var kind: String = str(entry.get("kind", ""))
	for ex in hist:
		if ex is Dictionary and int(ex.get("day", -1)) == d and str(ex.get("kind", "")) == kind and int(ex.get("treaty_id", -1)) == tid and tid > 0:
			return
	hist.append(entry.duplicate(true))
	while hist.size() > HISTORY_CAP:
		hist.remove_at(0)
	fstate["history"] = hist
	facs[faction_id] = fstate
	state["factions"] = facs


## Read-only summary of met settlements (for Card 15 queries and UI summaries).
static func get_met_factions(state: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var facs: Dictionary = state.get("factions", {})
	for fid in FACTION_ORDER:
		var fs: Dictionary = facs.get(fid, {})
		if bool(fs.get("met", false)):
			var fdef: Dictionary = FACTIONS[fid]
			out.append({
				"id": fid,
				"name": str(fdef["name"]),
				"short_name": str(fdef["short_name"]),
				"met_day": int(fs.get("met_day", 0)),
				"relation": int(fs.get("relation", 0)),
			})
	return out
