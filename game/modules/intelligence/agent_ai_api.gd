## Godot 4.5+ · res://tests/test_people_e2e.tscn
## Pure utility AI scoring, hysteresis, explanation, wait-condition, and slot-reservation logic.
## No scene, UI, clock or persistence dependencies.
extends RefCounted

const DEFAULT_HYSTERESIS: float = 8.0
const NORMAL_REEVAL_SEC: float = 1.5
const URGENT_REEVAL_SEC: float = 0.35
const PATH_BLOCKED_REEVAL_SEC: float = 3.0


## Computes a single feasible candidate score: need_gain (+ deduped known_messages boost) + preference + commitment - travel_cost.
static func score_candidate(cand: Dictionary, known_messages: Array, commitments: Dictionary) -> Dictionary:
	var cid: String = str(cand.get("id", ""))
	var label: String = str(cand.get("label", cid))
	var feasible: bool = bool(cand.get("feasible", true))
	var blocked_reason: String = str(cand.get("blocked_reason", ""))
	var base_need: float = float(cand.get("need_gain", 0.0))
	var pref: float = float(cand.get("preference", 0.0))
	var commit_pts: float = float(cand.get("commitment", commitments.get(cid, 0.0)))
	var travel_cost: float = maxf(0.0, float(cand.get("travel_cost", 0.0)))
	var msg_topic: String = str(cand.get("message_topic", ""))

	var msg_boost: float = 0.0
	var matched_msgs: Array[String] = []
	var seen_evts: Dictionary = {}
	if not msg_topic.is_empty():
		for m_v in known_messages:
			if not (m_v is Dictionary):
				continue
			var m: Dictionary = m_v as Dictionary
			if str(m.get("topic", "")) != msg_topic:
				continue
			var eid: String = str(m.get("event_id", ""))
			if not eid.is_empty() and seen_evts.has(eid):
				continue
			if not eid.is_empty():
				seen_evts[eid] = true
			var bval: float = float(m.get("boost", 0.0))
			msg_boost += bval
			matched_msgs.append(eid if not eid.is_empty() else msg_topic)

	var total_need: float = base_need + msg_boost
	var total_score: float = total_need + pref + commit_pts - travel_cost
	return {
		"id": cid,
		"label": label,
		"feasible": feasible,
		"blocked_reason": blocked_reason,
		"need_gain": total_need,
		"base_need_gain": base_need,
		"message_boost": msg_boost,
		"preference": pref,
		"commitment": commit_pts,
		"travel_cost": travel_cost,
		"score": total_score,
		"matched_messages": matched_msgs,
	}


## Evaluates normal work candidates with hysteresis and emits chosen id, reason, and next re-eval timestamp.
static func decide_normal_work(agent_state: Dictionary, candidates: Array, now_sec: float, hysteresis: float = DEFAULT_HYSTERESIS) -> Dictionary:
	var cur_id: String = str(agent_state.get("current_task_id", ""))
	var known_msgs: Array = agent_state.get("known_messages", []) if agent_state.get("known_messages") is Array else []
	var commits: Dictionary = agent_state.get("commitments", {}) if agent_state.get("commitments") is Dictionary else {}
	var wait_state: Dictionary = agent_state.get("wait_state", {}) if agent_state.get("wait_state") is Dictionary else {}
	var cond_ver: int = int(agent_state.get("condition_version", 0))

	var scored: Array[Dictionary] = []
	var best: Dictionary = {}
	var cur_entry: Dictionary = {}

	for c_v in candidates:
		if not (c_v is Dictionary):
			continue
		var c: Dictionary = (c_v as Dictionary).duplicate(true)
		var cid: String = str(c.get("id", ""))
		if wait_state.has(cid) and not can_retry_wait(wait_state, cid, cond_ver):
			c["feasible"] = false
			c["blocked_reason"] = "waiting_condition_change"
		var row: Dictionary = score_candidate(c, known_msgs, commits)
		scored.append(row)
		if not bool(row["feasible"]):
			continue
		if cid == cur_id:
			cur_entry = row
		if best.is_empty() or float(row["score"]) > float(best["score"]) or (is_equal_approx(float(row["score"]), float(best["score"])) and cid < str(best["id"])):
			best = row

	if best.is_empty():
		var blocked_msgs: Array[String] = []
		for s in scored:
			if not str(s.get("blocked_reason", "")).is_empty():
				blocked_msgs.append("%s:%s" % [str(s["label"]), str(s["blocked_reason"])])
		return {
			"chosen_id": "",
			"chosen_score": 0.0,
			"switched": false,
			"candidates": scored,
			"reason": "无可执行的普通工作，等待条件变化（%s）" % (", ".join(blocked_msgs) if not blocked_msgs.is_empty() else "无候选"),
			"next_reeval_time": now_sec + PATH_BLOCKED_REEVAL_SEC,
			"waiting_for": "condition_change",
		}

	var chosen: Dictionary = best
	var switched: bool = true
	var reason: String = ""
	if not cur_entry.is_empty():
		var best_id: String = str(best["id"])
		var cur_score: float = float(cur_entry["score"])
		var best_score: float = float(best["score"])
		if best_id == cur_id:
			chosen = cur_entry
			switched = false
			reason = _format_reason_pick(chosen, "继续当前任务")
		elif (best_score - cur_score) < hysteresis:
			chosen = cur_entry
			switched = false
			reason = "保持【%s】(%.1f分)：【%s】(%.1f分)仅高%.1f分<切换阈值%.1f分" % [
				str(chosen["label"]),
				cur_score,
				str(best["label"]),
				best_score,
				best_score - cur_score,
				hysteresis,
			]
		else:
			reason = "%s（比原任务【%s】%.1f分高%.1f分≥阈值%.1f分）" % [
				_format_reason_pick(best, "切换至"),
				str(cur_entry["label"]),
				cur_score,
				best_score - cur_score,
				hysteresis,
			]
	else:
		reason = _format_reason_pick(best, "选定")

	return {
		"chosen_id": str(chosen["id"]),
		"chosen_score": float(chosen["score"]),
		"switched": switched,
		"candidates": scored,
		"reason": reason,
		"next_reeval_time": now_sec + NORMAL_REEVAL_SEC,
		"waiting_for": "",
	}


static func _format_reason_pick(row: Dictionary, verb: String) -> String:
	var msg_list: Array = row.get("matched_messages", [])
	var msg_note: String = "，消息=%s" % ",".join(msg_list) if not msg_list.is_empty() else ""
	return "%s【%s】(%.1f分 = 需求%.1f+偏好%.1f+承诺%.1f-路程%.1f%s)" % [
		verb,
		str(row["label"]),
		float(row["score"]),
		float(row["need_gain"]),
		float(row["preference"]),
		float(row["commitment"]),
		float(row["travel_cost"]),
		msg_note,
	]


## Atomically claims qty of slot_key up to available_qty without overlapping other claimants.
static func claim_slot(reservations: Dictionary, slot_key: String, claimant_rid: int, qty: int = 1, available_qty: int = 1) -> Dictionary:
	if slot_key.is_empty() or claimant_rid <= 0 or qty <= 0:
		return {"ok": false, "reason": "invalid_reservation_arg"}
	var entry: Dictionary = reservations.get(slot_key, {}) if reservations.get(slot_key) is Dictionary else {}
	var rkey: String = str(claimant_rid)
	var others_total: int = 0
	for k in entry.keys():
		if str(k) != rkey:
			others_total += maxi(0, int(entry[k]))
	if others_total + qty > available_qty:
		return {"ok": false, "reason": "slot_or_stock_reserved", "reserved_by_others": others_total}
	var updated: Dictionary = entry.duplicate()
	updated[rkey] = qty
	reservations[slot_key] = updated
	return {"ok": true, "reason": "", "claimed": qty}


## Releases claimant_rid's reservation on slot_key and returns freed quantity.
static func release_slot(reservations: Dictionary, slot_key: String, claimant_rid: int) -> int:
	if not reservations.has(slot_key) or not (reservations[slot_key] is Dictionary):
		return 0
	var entry: Dictionary = reservations[slot_key] as Dictionary
	var rkey: String = str(claimant_rid)
	if not entry.has(rkey):
		return 0
	var freed: int = maxi(0, int(entry[rkey]))
	entry.erase(rkey)
	if entry.is_empty():
		reservations.erase(slot_key)
	else:
		reservations[slot_key] = entry
	return freed


static func total_reserved_qty(reservations: Dictionary, slot_key: String) -> int:
	if not reservations.has(slot_key) or not (reservations[slot_key] is Dictionary):
		return 0
	var total: int = 0
	var entry: Dictionary = reservations[slot_key] as Dictionary
	for k in entry.keys():
		total += maxi(0, int(entry[k]))
	return total


## Records a blocked path/task tied to a world condition version (e.g., surface_version) until it changes.
static func mark_waiting_condition(wait_state: Dictionary, target_key: String, condition_ver: int, now_sec: float) -> Dictionary:
	wait_state[target_key] = {"condition_ver": condition_ver, "since_sec": now_sec}
	return wait_state


## Returns true only when condition_ver changed since the wait entry was recorded.
static func can_retry_wait(wait_state: Dictionary, target_key: String, current_ver: int) -> bool:
	if not wait_state.has(target_key):
		return true
	var info: Variant = wait_state[target_key]
	if info is Dictionary:
		return int((info as Dictionary).get("condition_ver", -1)) != current_ver
	return int(info) != current_ver
