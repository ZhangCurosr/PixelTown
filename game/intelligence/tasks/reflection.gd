## Godot 4.5+ · res://tests/test_ai_memory_e2e.tscn
## Resident reflection, capped recent memories (8), traceable important summaries, and adopted life goals.
## Family events use one "family:<rid>:<day>:<kind>:<other_rid>" ID for live hooks and legacy
## backfill, so replaying the same event ID never records a second copy. Never mutates or replaces
## Households.memories or original town event logs; prevents rumor->firsthand promotion.
extends RefCounted

const RECENT_CAP: int = 8
const IMPORTANT_CAP: int = 16
const GOAL_CAP: int = 8
const SUMMARY_MAX_LEN: int = 140


## Stable family-event ID shared with household memory writers so backfill and live hooks deduplicate.
static func family_event_id(resident_id: int, day_num: int, kind: String, other_rid: int) -> String:
	return "family:%d:%d:%s:%d" % [resident_id, day_num, kind, other_rid]


static func make_default_state() -> Dictionary:
	return {
		"recent_by_rid": {},
		"important_by_rid": {},
		"adopted_goals_by_rid": {},
		"seen_keys": {},
	}


static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	for section in ["recent_by_rid", "important_by_rid", "adopted_goals_by_rid"]:
		if raw.get(section) is Dictionary:
			var sec_out: Dictionary = {}
			var raw_sec: Dictionary = raw[section] as Dictionary
			for rk in raw_sec.keys():
				var arr_v: Variant = raw_sec[rk]
				if arr_v is Array:
					var cap: int = RECENT_CAP if section == "recent_by_rid" else (IMPORTANT_CAP if section == "important_by_rid" else GOAL_CAP)
					var clean_arr: Array = []
					for item in arr_v as Array:
						if item is Dictionary:
							clean_arr.append((item as Dictionary).duplicate(true))
					while clean_arr.size() > cap:
						clean_arr.pop_front()
					sec_out[str(rk)] = clean_arr
			out[section] = sec_out
	if raw.get("seen_keys") is Dictionary:
		out["seen_keys"] = (raw["seen_keys"] as Dictionary).duplicate(true)
	return out


## Records a deduplicated resident reflection entry while enforcing strict firsthand vs rumor provenance.
static func record_experience(
	mem_state: Dictionary,
	resident_id: int,
	resident_name: String,
	event_record: Dictionary,
	reflection_fn: Callable = Callable()
) -> Dictionary:
	if resident_id <= 0:
		return {"ok": false, "reason": "invalid_resident_id"}
	var evt_id: String = str(event_record.get("event_id", "")).strip_edges()
	if evt_id.is_empty():
		return {"ok": false, "reason": "missing_event_id"}

	if not (mem_state.get("seen_keys") is Dictionary):
		mem_state["seen_keys"] = {}
	var seen: Dictionary = mem_state["seen_keys"]
	# Dedup strictly by event ID for this resident; other residents keep their own provenance.
	var dedup_key: String = "%d:%s" % [resident_id, evt_id]
	if seen.has(dedup_key):
		return {"ok": true, "duplicate": true, "reason": "already_recorded"}

	var is_relay: bool = bool(event_record.get("is_relay", false))
	var witnessed: bool = bool(event_record.get("witnessed", false)) and not is_relay
	var raw_stype: String = str(event_record.get("source_type", "firsthand" if witnessed else "rumor"))
	var stype: String = "firsthand" if (witnessed and raw_stype == "firsthand") else ("rumor" if is_relay or raw_stype == "firsthand" else raw_stype)
	var src_id: String = str(event_record.get("source_id", evt_id))
	var day_num: int = int(event_record.get("day", 1))
	var raw_summary: String = str(event_record.get("summary", "")).strip_edges().substr(0, SUMMARY_MAX_LEN)
	var is_important: bool = bool(event_record.get("important", false))

	var entry: Dictionary = {
		"event_id": evt_id,
		"day": day_num,
		"summary": raw_summary,
		"source_type": stype,
		"source_id": src_id,
		"important": is_important,
	}
	entry["narrative"] = format_perspective(resident_name, entry)

	if is_important:
		if reflection_fn.is_valid():
			var r_txt: Variant = reflection_fn.call(entry)
			entry["reflection"] = str(r_txt).strip_edges().substr(0, SUMMARY_MAX_LEN)
		else:
			entry["reflection"] = "%s记录此要事（来源:%s/%s）" % [resident_name, stype, src_id]

	seen[dedup_key] = true
	if not (mem_state.get("recent_by_rid") is Dictionary):
		mem_state["recent_by_rid"] = {}
	var rec_map: Dictionary = mem_state["recent_by_rid"]
	var rk: String = str(resident_id)
	var rec_arr: Array = rec_map.get(rk, []) if rec_map.get(rk) is Array else []
	rec_arr.append(entry.duplicate(true))
	while rec_arr.size() > RECENT_CAP:
		rec_arr.pop_front()
	rec_map[rk] = rec_arr

	if is_important:
		if not (mem_state.get("important_by_rid") is Dictionary):
			mem_state["important_by_rid"] = {}
		var imp_map: Dictionary = mem_state["important_by_rid"]
		var imp_arr: Array = imp_map.get(rk, []) if imp_map.get(rk) is Array else []
		imp_arr.append(entry.duplicate(true))
		while imp_arr.size() > IMPORTANT_CAP:
			imp_arr.pop_front()
		imp_map[rk] = imp_arr

	return {"ok": true, "duplicate": false, "entry": entry}


static func format_perspective(resident_name: String, entry: Dictionary) -> String:
	var stype: String = str(entry.get("source_type", "rumor"))
	var summary: String = str(entry.get("summary", ""))
	if stype == "firsthand":
		return "%s亲眼见过：%s" % [resident_name, summary]
	return "%s听闻转述（来源:%s）：%s" % [resident_name, str(entry.get("source_id", "")), summary]


## Persists an adopted life goal linked to its motivating source_event_id without duplicating goal_id.
static func adopt_life_goal(mem_state: Dictionary, resident_id: int, goal_spec: Dictionary) -> Dictionary:
	var gid: String = str(goal_spec.get("goal_id", "")).strip_edges()
	if resident_id <= 0 or gid.is_empty():
		return {"ok": false, "reason": "invalid_goal_spec"}
	if not (mem_state.get("adopted_goals_by_rid") is Dictionary):
		mem_state["adopted_goals_by_rid"] = {}
	var gmap: Dictionary = mem_state["adopted_goals_by_rid"]
	var rk: String = str(resident_id)
	var garr: Array = gmap.get(rk, []) if gmap.get(rk) is Array else []
	for g_v in garr:
		if g_v is Dictionary and str((g_v as Dictionary).get("goal_id", "")) == gid:
			return {"ok": false, "reason": "already_adopted"}
	var g_entry: Dictionary = {
		"goal_id": gid,
		"title": str(goal_spec.get("title", gid)),
		"reason": str(goal_spec.get("reason", "")),
		"source_event_id": str(goal_spec.get("source_event_id", "")),
		"day": int(goal_spec.get("day", 1)),
		"status": "adopted",
	}
	garr.append(g_entry)
	while garr.size() > GOAL_CAP:
		garr.pop_front()
	gmap[rk] = garr
	return {"ok": true, "goal": g_entry}


## Reads legacy Households.memories read-only alongside AI reflection state without modifying Households.
static func query_combined_profile(mem_state: Dictionary, family_state: Dictionary, resident_id: int) -> Dictionary:
	var rk: String = str(resident_id)
	var hh_mems: Array = ((family_state.get("memories", {}) as Dictionary).get(rk, []) as Array).duplicate(true)
	var rec_mems: Array = ((mem_state.get("recent_by_rid", {}) as Dictionary).get(rk, []) as Array).duplicate(true)
	var imp_mems: Array = ((mem_state.get("important_by_rid", {}) as Dictionary).get(rk, []) as Array).duplicate(true)
	var goals: Array = ((mem_state.get("adopted_goals_by_rid", {}) as Dictionary).get(rk, []) as Array).duplicate(true)
	return {
		"resident_id": resident_id,
		"household_memories": hh_mems,
		"recent_reflections": rec_mems,
		"important_memories": imp_mems,
		"adopted_goals": goals,
	}
