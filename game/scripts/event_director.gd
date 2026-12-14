# Usage: var res := EventDirector.evaluate_daily(director_state, snapshot)
# Runtime: Godot 4.8 GDScript (pure static situation evaluation, sliding loss tracker, and deterministic weighted drawing).
# Does: Evaluates settlement food score, recent 2-day villager losses, cooldowns (3-day global, 6-day per-type),
# and draws ordinary town events with an isolated RNG without touching global rand or settlement stocks.
# Does not: Enqueue inbox entries directly, consume resources, or alter raid/caravan timers.
class_name EventDirector
extends RefCounted

const REGULAR_COOLDOWN_DAYS: int = 3
const SAME_TYPE_COOLDOWN_DAYS: int = 6
const REASON_HISTORY_CAP: int = 12

const AID_FOOD_THRESHOLD: float = 2.0
const TRAVELERS_FOOD_THRESHOLD: float = 6.0
const SEED_FOOD_THRESHOLD: float = 2.0
const DEALER_GOLD_THRESHOLD: int = 80
const DEALER_FOOD_THRESHOLD: float = 2.0

const ORDINARY_EVENT_IDS: Array[String] = ["antique_dealer", "neighbor_aid", "seed", "travelers"]


## Creates a fresh extensions.director dictionary using init_lost_total as baseline so old losses aren't counted.
static func make_default_state(init_lost_total: int = 0, init_day: int = 1) -> Dictionary:
	return {
		"last_regular_day": 0,
		"last_by_type": {},
		"last_evaluated_day": maxi(0, init_day),
		"prev_lost_total": maxi(0, init_lost_total),
		"last_loss_day": maxi(1, init_day),
		"daily_loss_deltas": {},
		"reasons": [],
	}


## Sanitizes loaded extensions.director state while defaulting legacy saves cleanly to current baseline losses.
static func sanitize_state(raw: Dictionary, cur_lost_total: int, cur_day: int) -> Dictionary:
	var out: Dictionary = make_default_state(cur_lost_total, cur_day)
	out["last_regular_day"] = maxi(0, int(raw.get("last_regular_day", 0)))
	out["last_evaluated_day"] = maxi(0, int(raw.get("last_evaluated_day", 0)))
	out["prev_lost_total"] = maxi(0, int(raw.get("prev_lost_total", cur_lost_total)))
	out["last_loss_day"] = maxi(1, int(raw.get("last_loss_day", cur_day)))
	if raw.get("last_by_type") is Dictionary:
		var lbt: Dictionary = {}
		for k in (raw["last_by_type"] as Dictionary).keys():
			lbt[str(k)] = int((raw["last_by_type"] as Dictionary)[k])
		out["last_by_type"] = lbt
	if raw.get("daily_loss_deltas") is Dictionary:
		var dld: Dictionary = {}
		for k in (raw["daily_loss_deltas"] as Dictionary).keys():
			dld[str(k)] = maxi(0, int((raw["daily_loss_deltas"] as Dictionary)[k]))
		out["daily_loss_deltas"] = dld
	if raw.get("reasons") is Array:
		var clean_r: Array = []
		for item in raw["reasons"]:
			if item is Dictionary:
				clean_r.append((item as Dictionary).duplicate(true))
		while clean_r.size() > REASON_HISTORY_CAP:
			clean_r.remove_at(0)
		out["reasons"] = clean_r
	return out


## Computes floating-point food score: (wheat + 2 * bread) / pop; returns 0.0 safely when pop <= 0.
static func compute_food_score(wheat: int, bread: int, pop: int) -> float:
	if pop <= 0:
		return 0.0
	return (float(maxi(0, wheat)) + 2.0 * float(maxi(0, bread))) / float(pop)


## Updates cumulative end-of-day loss diff window and returns losses from the recent 2 days (cur_day and cur_day-1).
static func update_daily_loss_window(state: Dictionary, cur_day: int, total_lost: int) -> int:
	var last_ld: int = int(state.get("last_loss_day", cur_day))
	var dld: Dictionary = state.get("daily_loss_deltas", {})
	if cur_day > last_ld:
		var prev_total: int = int(state.get("prev_lost_total", total_lost))
		var delta: int = maxi(0, total_lost - prev_total)
		state["prev_lost_total"] = total_lost
		state["last_loss_day"] = cur_day
		dld[str(cur_day)] = int(dld.get(str(cur_day), 0)) + delta
		for k in dld.keys().duplicate():
			if int(k) < cur_day - 1:
				dld.erase(k)
		state["daily_loss_deltas"] = dld

	var recent_sum: int = 0
	for d in [cur_day - 1, cur_day]:
		if d >= 1 and dld.has(str(d)):
			recent_sum += maxi(0, int(dld[str(d)]))
	return recent_sum


## Generates sorted candidate event descriptors from food_score, gold, and recent_2d_losses without mutating state.
static func build_candidates(food_score: float, gold: int, recent_2d_losses: int) -> Dictionary:
	if food_score < AID_FOOD_THRESHOLD or recent_2d_losses > 0:
		return {
			"exclusive": true,
			"candidates": [{"id": "neighbor_aid", "weight": 1}],
			"total_weight": 1,
		}

	var list: Array[Dictionary] = []
	if gold >= DEALER_GOLD_THRESHOLD and food_score >= DEALER_FOOD_THRESHOLD:
		list.append({"id": "antique_dealer", "weight": 3})
	if food_score >= SEED_FOOD_THRESHOLD:
		list.append({"id": "seed", "weight": 2})
	if food_score >= TRAVELERS_FOOD_THRESHOLD:
		list.append({"id": "travelers", "weight": 4})

	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["id"]) < str(b["id"])
	)
	var total_w: int = 0
	for c in list:
		total_w += int(c["weight"])
	return {
		"exclusive": false,
		"candidates": list,
		"total_weight": total_w,
	}


## Deterministically selects one candidate by integer weight using an isolated RNG (or optional roll_override).
static func pick_weighted_candidate(candidates: Array[Dictionary], seed_val: int, day: int, roll_override: int = -1) -> Dictionary:
	var total_w: int = 0
	for c in candidates:
		total_w += maxi(0, int(c.get("weight", 0)))
	if total_w <= 0:
		return {"id": "", "roll": -1, "total_weight": 0}

	var roll: int = roll_override
	if roll < 0 or roll >= total_w:
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(Vector2i(seed_val, day))
		roll = rng.randi_range(0, total_w - 1)

	var cursor: int = 0
	for c in candidates:
		var w: int = maxi(0, int(c.get("weight", 0)))
		if roll < cursor + w:
			return {"id": str(c["id"]), "roll": roll, "total_weight": total_w}
		cursor += w
	return {"id": "", "roll": roll, "total_weight": total_w}


## Evaluates daily snapshot without mutating settlement resources; updates loss tracker only, not enqueue cooldowns.
static func evaluate_daily(state: Dictionary, snap: Dictionary, roll_override: int = -1) -> Dictionary:
	var cur_day: int = int(snap.get("day", 1))
	var seed_val: int = int(snap.get("seed", 0))
	var pop: int = int(snap.get("pop", 0))
	var wheat: int = int(snap.get("wheat", 0))
	var bread: int = int(snap.get("bread", 0))
	var gold: int = int(snap.get("gold", 0))
	var total_lost: int = int(snap.get("villagers_lost", 0))
	var is_fest: bool = bool(snap.get("is_festival_day", false))
	var pending_reg: int = int(snap.get("pending_regular_count", 0))
	var has_followup: bool = bool(snap.get("has_followup_today", false))
	var inbox_full: bool = bool(snap.get("inbox_full", false))

	if pop <= 0:
		return {
			"day": cur_day,
			"selected_id": "",
			"reason": "零人口直接结束评估",
			"food_score": 0.0,
			"recent_2d_losses": 0,
			"candidates": [],
			"total_weight": 0,
			"roll": -1,
		}

	var food_score: float = compute_food_score(wheat, bread, pop)
	var recent_2d_losses: int = update_daily_loss_window(state, cur_day, total_lost)

	var skip_reason: String = ""
	if is_fest:
		skip_reason = "节日当天跳过"
	elif has_followup:
		skip_reason = "当天有回访跳过"
	elif pending_reg > 0:
		skip_reason = "已有普通信未决跳过"
	elif inbox_full:
		skip_reason = "信箱已满跳过"
	else:
		var last_reg: int = int(state.get("last_regular_day", 0))
		if last_reg > 0 and (cur_day - last_reg) < REGULAR_COOLDOWN_DAYS:
			skip_reason = "普通信 %d 天冷却中" % REGULAR_COOLDOWN_DAYS

	if not skip_reason.is_empty():
		return {
			"day": cur_day,
			"selected_id": "",
			"reason": skip_reason,
			"food_score": food_score,
			"recent_2d_losses": recent_2d_losses,
			"candidates": [],
			"total_weight": 0,
			"roll": -1,
		}

	var built: Dictionary = build_candidates(food_score, gold, recent_2d_losses)
	var raw_cands: Array = built.get("candidates", [])
	var lbt: Dictionary = state.get("last_by_type", {})
	var eligible: Array[Dictionary] = []
	for item in raw_cands:
		if item is Dictionary:
			var cid: String = str(item["id"])
			if lbt.has(cid) and (cur_day - int(lbt[cid])) < SAME_TYPE_COOLDOWN_DAYS:
				continue
			eligible.append(item)

	if eligible.is_empty():
		return {
			"day": cur_day,
			"selected_id": "",
			"reason": "候选为空或均在 %d 天同类冷却中" % SAME_TYPE_COOLDOWN_DAYS,
			"food_score": food_score,
			"recent_2d_losses": recent_2d_losses,
			"candidates": [],
			"total_weight": 0,
			"roll": -1,
		}

	var picked: Dictionary = pick_weighted_candidate(eligible, seed_val, cur_day, roll_override)
	return {
		"day": cur_day,
		"selected_id": str(picked["id"]),
		"reason": "选中 %s" % str(picked["id"]),
		"food_score": food_score,
		"recent_2d_losses": recent_2d_losses,
		"candidates": eligible,
		"total_weight": int(picked["total_weight"]),
		"roll": int(picked["roll"]),
	}


## Commits cooldown timestamps and decision log ONLY after an ordinary event was successfully enqueued.
static func record_enqueued(state: Dictionary, event_id: String, cur_day: int, eval_info: Dictionary = {}) -> void:
	state["last_regular_day"] = cur_day
	var lbt: Dictionary = state.get("last_by_type", {})
	lbt[event_id] = cur_day
	state["last_by_type"] = lbt
	state["last_evaluated_day"] = cur_day
	_append_reason(state, {
		"day": cur_day,
		"selected": event_id,
		"reason": str(eval_info.get("reason", "入队 %s" % event_id)),
		"roll": int(eval_info.get("roll", -1)),
		"total_weight": int(eval_info.get("total_weight", 0)),
	})


## Logs a skipped or empty evaluation into the capped 12-entry history without mutating enqueue cooldowns.
static func record_skipped(state: Dictionary, cur_day: int, eval_info: Dictionary) -> void:
	state["last_evaluated_day"] = cur_day
	_append_reason(state, {
		"day": cur_day,
		"selected": "",
		"reason": str(eval_info.get("reason", "跳过")),
		"roll": int(eval_info.get("roll", -1)),
		"total_weight": int(eval_info.get("total_weight", 0)),
	})


static func _append_reason(state: Dictionary, entry: Dictionary) -> void:
	var reasons: Array = state.get("reasons", [])
	reasons.append(entry)
	while reasons.size() > REASON_HISTORY_CAP:
		reasons.remove_at(0)
	state["reasons"] = reasons
