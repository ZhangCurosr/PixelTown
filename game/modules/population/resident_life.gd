## Godot 4.8+ · res://modules/population/population_api.gd
## Pure-data resident life rules: preferred job, daily goal, personal coins and job matching.
## Does not touch nodes, UI, storage, town treasury or resident XP; callers apply train_job and grants.
## Reads and writes only the dictionaries passed in; every function returns fresh data and keeps inputs unchanged.
## Usage: ResidentLife.settle_life(previous, person, day) through PopulationApi.
extends RefCounted

const Jobs = preload("res://content/profession_rules.gd")

# Matches the six existing resident trait ids and their descriptions.
const TRAIT_JOB_SCORES: Dictionary = {
	"industrious": {"farm": 24, "iron_mine": 0, "bakery": 10},
	"sweet_tooth": {"farm": 4, "iron_mine": 0, "bakery": 24},
	"gourmet": {"farm": 10, "iron_mine": 0, "bakery": 22},
	"artisan": {"farm": 2, "iron_mine": 14, "bakery": 22},
	"scholar": {"farm": 22, "iron_mine": 4, "bakery": 6},
	"guardian": {"farm": 4, "iron_mine": 22, "bakery": 10},
}

const TRAIT_ASPIRATIONS: Dictionary = {
	"industrious": "踏实耕耘",
	"sweet_tooth": "快活做活",
	"gourmet": "讲究手艺",
	"artisan": "打磨巧艺",
	"scholar": "琢磨门道",
	"guardian": "守护乡里",
}
const DEFAULT_ASPIRATION: String = "认真干活"
const TALENT_SCORE: int = 40
const PREFERRED_SCORE: int = 35
const CURRENT_JOB_SCORE: int = 15
const XP_SCORE_PER_POINT: int = 2
const TRAIN_COST: int = 3
const GRANT_COINS: int = 5
const MAX_EVENTS: int = 6


## Creates the default profile for a resident: zero coins, derived preference and current goal.
static func life_profile(person: Dictionary, day: int) -> Dictionary:
	var preferred: String = _effective_preferred({}, person)
	var state: Dictionary = _goal_and_reason(person, preferred, 0)
	return {
		"preferred": preferred,
		"goal": str(state["goal"]),
		"reason": str(state["reason"]),
		"coins": 0,
		"received": 0,
		"spent": 0,
		"last_day": mini(0, day - 1),
		"events": [],
		"train_job": "",
	}


## Refresh the displayed plan after a job change without settling, spending or logging anything.
static func view_life(previous: Dictionary, person: Dictionary, day: int) -> Dictionary:
	var view := _prepare_record(previous, person, day)
	view.merge(_goal_and_reason(person, view["preferred"], view["coins"]), true)
	view.erase("train_job")
	return view


## Adds 5 personal coins and records the grant; the caller owns the matching town treasury debit.
static func grant_life(previous: Dictionary, person: Dictionary, day: int) -> Dictionary:
	var out: Dictionary = _prepare_record(previous, person, day)
	var old_goal: String = _text(out.get("goal", ""))
	var coins: int = _as_int(out.get("coins", 0), 0) + GRANT_COINS
	out["coins"] = coins
	out["received"] = _as_int(out.get("received", 0), 0) + GRANT_COINS
	_apply_goal(out, person, coins, day, old_goal)
	var balance: int = int(out["coins"])
	_append_event(out, "第%d天 获赠 +%d金（余额%d）" % [day, GRANT_COINS, balance])
	out["train_job"] = ""
	return out


## Settles at most once per day: updates the goal and may spend 3 coins to train the preferred job.
static func settle_life(previous: Dictionary, person: Dictionary, day: int) -> Dictionary:
	# A new account has no funds. Its initial plan already reflects today's conditions.
	if previous.is_empty():
		var initial := life_profile(person, day)
		initial["last_day"] = day
		return initial
	if _as_int(previous.get("last_day", 0), 0) >= day:
		return _repeat_settle(previous, person)
	var out: Dictionary = _prepare_record(previous, person, day)
	var old_goal: String = _text(out.get("goal", ""))
	var coins: int = _as_int(out.get("coins", 0), 0)
	var preferred: String = str(out["preferred"])
	var will_train: bool = _can_train(person, preferred, coins)
	var goal_xp: int = _xp_value(_xp_dict(person), preferred) + 1 if will_train else -1
	var goal_coins: int = coins - TRAIN_COST if will_train else coins
	_apply_goal(out, person, goal_coins, day, old_goal, goal_xp, will_train)
	var train_job: String = ""
	if will_train:
		_apply_training(out, preferred, goal_xp, day)
		train_job = preferred
	out["train_job"] = train_job
	out["last_day"] = day
	return out


## Matches tracked job slots to residents by talent, trait, experience and preferred goal.
## Returns int rid -> int bid; non-tracked slots stay for the caller and no slot is invented.
static func match_life_jobs(people: Array, slots: Array) -> Dictionary:
	var slots_by_job: Dictionary = _collect_slots(slots)
	if slots_by_job.is_empty():
		return {}
	var people_by_rid: Dictionary = _collect_people(people)
	if people_by_rid.is_empty():
		return {}
	var rids: Array = people_by_rid.keys()
	rids.sort()
	var groups := _group_candidates(rids, people_by_rid, slots_by_job)
	var scores := groups.keys()
	scores.sort()
	scores.reverse()
	var assigned := {}
	var next_slot := {}
	for score in scores:
		_assign_candidates(groups[score], slots_by_job, assigned, next_slot)
	var ordered: Dictionary = {}
	for rid_v in rids:
		var rid: int = int(rid_v)
		if assigned.has(rid):
			ordered[rid] = int(assigned[rid])
	return ordered


## Groups tracked slots by job type, sorted by bid, so matching never walks person-slot pairs.
static func _collect_slots(slots: Array) -> Dictionary:
	var slots_by_job: Dictionary = {}
	var seen_bids: Dictionary = {}
	for slot_v in slots:
		if not (slot_v is Dictionary):
			continue
		var slot: Dictionary = slot_v
		var bid: int = _as_int(slot.get("bid", 0), 0)
		var stype: String = _text(slot.get("type", ""))
		if bid <= 0 or not Jobs.TRACKED_JOBS.has(stype) or seen_bids.has(bid):
			continue
		seen_bids[bid] = true
		if not slots_by_job.has(stype):
			slots_by_job[stype] = []
		(slots_by_job[stype] as Array).append(bid)
	for job in Jobs.TRACKED_JOBS:
		if slots_by_job.has(job):
			var bids: Array = slots_by_job[job]
			bids.sort()
			slots_by_job[job] = bids
	return slots_by_job


## Keeps eligible adult residents keyed by rid; children, unavailable residents and duplicate rids are skipped.
static func _collect_people(people: Array) -> Dictionary:
	var people_by_rid: Dictionary = {}
	for person_v in people:
		if not (person_v is Dictionary):
			continue
		var person: Dictionary = person_v
		var rid: int = _as_int(person.get("rid", 0), 0)
		if rid <= 0 or people_by_rid.has(rid):
			continue
		if _flag(person, "child", false) or not _flag(person, "available", true):
			continue
		people_by_rid[rid] = person
	return people_by_rid


## Sorted residents and catalog order break ties within each integer score bucket.
static func _group_candidates(rids: Array, people_by_rid: Dictionary, slots_by_job: Dictionary) -> Dictionary:
	var groups := {}
	for rid_v in rids:
		var rid: int = int(rid_v)
		var person: Dictionary = people_by_rid[rid]
		var xp: Dictionary = _xp_dict(person)
		var preferred: String = _preferred_for_match(person)
		for job in Jobs.TRACKED_JOBS:
			if not slots_by_job.has(job):
				continue
			var score := _match_score(person, job, xp, preferred)
			groups.get_or_add(score, []).append({"rid": rid, "job": job})
	return groups


## Greedily assigns highest scores first while taking the lowest free bid of each job type.
static func _assign_candidates(candidates: Array, slots_by_job: Dictionary, assigned: Dictionary, next_slot: Dictionary) -> void:
	for candidate_v in candidates:
		var candidate: Dictionary = candidate_v
		var rid: int = int(candidate["rid"])
		if assigned.has(rid):
			continue
		var job: String = str(candidate["job"])
		var bids: Array = slots_by_job[job]
		var index: int = int(next_slot.get(job, 0))
		if index >= bids.size():
			continue
		next_slot[job] = index + 1
		assigned[rid] = int(bids[index])


## Duplicates previous state and fills missing record fields without mutating the input.
static func _prepare_record(previous: Dictionary, person: Dictionary, day: int) -> Dictionary:
	if previous.is_empty():
		return life_profile(person, day)
	var out: Dictionary = previous.duplicate(true)
	out["preferred"] = _effective_preferred(previous, person)
	out["coins"] = _as_int(previous.get("coins", 0), 0)
	out["received"] = _as_int(previous.get("received", 0), 0)
	out["spent"] = _as_int(previous.get("spent", 0), 0)
	out["last_day"] = _as_int(previous.get("last_day", 0), 0)
	out["events"] = _normalize_events(previous.get("events", []))
	out["train_job"] = ""
	if not out.has("goal"):
		out["goal"] = ""
	if not out.has("reason"):
		out["reason"] = ""
	return out


## Returns unchanged settled state with an empty train_job when settle_life repeats on the same day.
static func _repeat_settle(previous: Dictionary, person: Dictionary) -> Dictionary:
	var out: Dictionary = previous.duplicate(true)
	out["train_job"] = ""
	if not out.has("preferred"):
		out["preferred"] = _effective_preferred(previous, person)
	if not out.has("coins"):
		out["coins"] = 0
	if not out.has("received"):
		out["received"] = 0
	if not out.has("spent"):
		out["spent"] = 0
	if not out.has("last_day"):
		out["last_day"] = _as_int(previous.get("last_day", 0), 0)
	out["events"] = _normalize_events(out.get("events", []))
	if not out.has("goal") or not out.has("reason"):
		var state: Dictionary = _goal_and_reason(person, _text(out.get("preferred", "")), _as_int(out.get("coins", 0), 0))
		if not out.has("goal"):
			out["goal"] = str(state["goal"])
		if not out.has("reason"):
			out["reason"] = str(state["reason"])
	return out


## Recomputes preferred (preserving a valid recorded adult choice) for one resident.
static func _effective_preferred(previous: Dictionary, person: Dictionary) -> String:
	if _flag(person, "child", false):
		return ""
	var prev_pref: String = _text(previous.get("preferred", ""))
	if Jobs.TRACKED_JOBS.has(prev_pref):
		return prev_pref
	var person_pref: String = _text(person.get("preferred", ""))
	if Jobs.TRACKED_JOBS.has(person_pref):
		return person_pref
	return _default_preferred(person)


## Chooses the default preferred job from talent, trait, experience, then current job on a zero-score tie.
static func _default_preferred(person: Dictionary) -> String:
	if _flag(person, "child", false):
		return ""
	var xp: Dictionary = _xp_dict(person)
	var best_job: String = ""
	var best_score: int = -1
	for job in Jobs.TRACKED_JOBS:
		var score: int = _base_score(person, job, xp)
		if score > best_score:
			best_score = score
			best_job = job
	if best_score <= 0:
		var current_job: String = _text(person.get("job", ""))
		if Jobs.TRACKED_JOBS.has(current_job):
			return current_job
	return best_job if not best_job.is_empty() else Jobs.TRACKED_JOBS[0]


## Returns the recorded preferred job for matching, deriving the default when it is empty or invalid.
static func _preferred_for_match(person: Dictionary) -> String:
	var preferred: String = _text(person.get("preferred", ""))
	if Jobs.TRACKED_JOBS.has(preferred):
		return preferred
	return _default_preferred(person)


## Scores one resident against one tracked job using existing talent, trait and mastery definitions.
static func _base_score(person: Dictionary, job: String, xp: Dictionary) -> int:
	var score: int = 0
	var talent: String = _text(person.get("talent", ""))
	if Jobs.TALENTS.has(talent):
		var talent_def: Dictionary = Jobs.TALENTS[talent]
		if _text(talent_def.get("job", "")) == job:
			score += TALENT_SCORE
	var trait_id: String = _text(person.get("trait", ""))
	if TRAIT_JOB_SCORES.has(trait_id):
		var row: Dictionary = TRAIT_JOB_SCORES[trait_id]
		score += _as_int(row.get(job, 0), 0)
	var xp_value: int = mini(_xp_value(xp, job), Jobs.MASTER_BATCHES)
	score += xp_value * XP_SCORE_PER_POINT
	return score


## Adds preferred-goal and current-job stability bonuses to the base job score.
static func _match_score(person: Dictionary, job: String, xp: Dictionary, preferred: String) -> int:
	var score: int = _base_score(person, job, xp)
	if preferred == job:
		score += PREFERRED_SCORE
	if _text(person.get("job", "")) == job:
		score += CURRENT_JOB_SCORE
	return score


## Writes the goal and reason for current state, logging a dated event when the goal changed.
static func _apply_goal(
	out: Dictionary,
	person: Dictionary,
	coins: int,
	day: int,
	old_goal: String,
	xp_override: int = -1,
	trained: bool = false
) -> void:
	var state: Dictionary = _goal_and_reason(person, str(out["preferred"]), coins, xp_override, trained)
	var new_goal: String = str(state["goal"])
	out["goal"] = new_goal
	out["reason"] = str(state["reason"])
	if not old_goal.is_empty() and old_goal != new_goal:
		_append_event(out, "第%d天 目标改为：%s" % [day, new_goal])


## Builds a Chinese goal and reason from physiology, trait, preference, current job and experience.
## xp_override/trained display the post-training experience (+1) and completed-study reason.
static func _goal_and_reason(
	person: Dictionary,
	preferred: String,
	coins: int,
	xp_override: int = -1,
	trained: bool = false
) -> Dictionary:
	if _flag(person, "child", false):
		return {"goal": "快乐长大", "reason": "还是孩子，暂不工作也不进修"}
	if not _flag(person, "available", true):
		return {"goal": "等回镇再学手艺", "reason": "暂时无法上岗，今天暂停进修"}
	if _flag(person, "needs_rest", false):
		return {"goal": "先休息恢复体力", "reason": "身体疲劳，需要休息，暂停进修"}
	var trait_id: String = _text(person.get("trait", ""))
	var aspiration: String = _text(TRAIT_ASPIRATIONS.get(trait_id, DEFAULT_ASPIRATION))
	if preferred.is_empty() or not Jobs.TRACKED_JOBS.has(preferred):
		return {"goal": "%s：先找一份活计" % aspiration, "reason": "还没有明确的偏好岗位"}
	var job_key: String = _text(person.get("job", ""))
	var job_name: String = _job_name(preferred)
	var xp_pref: int = _xp_value(_xp_dict(person), preferred)
	if xp_override >= 0:
		xp_pref = xp_override
	var mastery: String = _mastery_title(xp_pref)
	if job_key == preferred:
		var working: Dictionary = _working_goal(aspiration, job_name, mastery, xp_pref, coins)
		if trained:
			working["reason"] = "在%s工作，%s经验%d/%d，已花%d金进修（余额%d）" % [
				job_name, mastery, xp_pref, Jobs.MASTER_BATCHES, TRAIN_COST, coins,
			]
		return working
	if job_key.is_empty():
		return {
			"goal": "%s：去%s学手艺" % [aspiration, job_name],
			"reason": "偏好%s，当前待业，%s经验%d/%d" % [job_name, mastery, xp_pref, Jobs.MASTER_BATCHES],
		}
	var current_label := str(Jobs.JOB_NAMES.get(job_key, person.get("job_name", "其他岗位")))
	return {
		"goal": "%s：转去%s学手艺" % [aspiration, job_name],
		"reason": "偏好%s，当前在%s，%s经验%d/%d，不在偏好岗位不能进修" % [job_name, current_label, mastery, xp_pref, Jobs.MASTER_BATCHES],
	}


## Builds the goal for a resident already working at the preferred job.
static func _working_goal(aspiration: String, job_name: String, mastery: String, xp_pref: int, coins: int) -> Dictionary:
	if xp_pref >= Jobs.MASTER_BATCHES:
		return {
			"goal": "%s：守住%s大师手艺" % [aspiration, job_name],
			"reason": "在%s工作，经验%d/%d已满，不再进修" % [job_name, Jobs.MASTER_BATCHES, Jobs.MASTER_BATCHES],
		}
	var phase: String = "入门" if xp_pref < Jobs.JOURNEYMAN_BATCHES else "精进"
	if coins < TRAIN_COST:
		return {
			"goal": "%s：%s%s手艺" % [aspiration, phase, job_name],
			"reason": "在%s工作，%s经验%d/%d，金币%d不足%d，先攒钱再进修" % [job_name, mastery, xp_pref, Jobs.MASTER_BATCHES, coins, TRAIN_COST],
		}
	return {
		"goal": "%s：%s%s手艺" % [aspiration, phase, job_name],
		"reason": "在%s工作，%s经验%d/%d，可花%d金进修" % [job_name, mastery, xp_pref, Jobs.MASTER_BATCHES, TRAIN_COST],
	}


## Returns true when the resident may train the preferred job with 3 coins.
static func _can_train(person: Dictionary, preferred: String, coins: int) -> bool:
	if coins < TRAIN_COST:
		return false
	if preferred.is_empty() or not Jobs.TRACKED_JOBS.has(preferred):
		return false
	if _flag(person, "child", false) or not _flag(person, "available", true) or _flag(person, "needs_rest", false):
		return false
	if _text(person.get("job", "")) != preferred:
		return false
	var xp_pref: int = _xp_value(_xp_dict(person), preferred)
	return xp_pref < Jobs.MASTER_BATCHES


## Spends 3 coins, adds spent coins and records the dated training event with post-study experience.
static func _apply_training(out: Dictionary, preferred: String, xp_after: int, day: int) -> void:
	var coins: int = _as_int(out.get("coins", 0), 0)
	var left: int = coins - TRAIN_COST
	out["coins"] = left
	out["spent"] = _as_int(out.get("spent", 0), 0) + TRAIN_COST
	var job_name: String = _job_name(preferred)
	_append_event(out, "第%d天 花%d金进修%s，经验%d/%d（余额%d）" % [
		day, TRAIN_COST, job_name, xp_after, Jobs.MASTER_BATCHES, left,
	])


## Appends one dated event and keeps only the latest six entries.
static func _append_event(out: Dictionary, text: String) -> void:
	var events: Array[String] = _normalize_events(out.get("events", []))
	events.append(text)
	while events.size() > MAX_EVENTS:
		events.remove_at(0)
	out["events"] = events


## Copies event entries into a fresh string array trimmed to the latest six.
static func _normalize_events(raw: Variant) -> Array[String]:
	var events: Array[String] = []
	if raw is Array:
		for item in raw:
			events.append(_text(item))
	while events.size() > MAX_EVENTS:
		events.remove_at(0)
	return events


## Returns the Chinese job name for tracked jobs.
static func _job_name(job: String) -> String:
	return _text(Jobs.JOB_NAMES.get(job, job))


## Use the same mastery title as the production panel.
static func _mastery_title(xp_value: int) -> String:
	return Jobs.get_mastery_info(xp_value)["title"]


## Reads the xp dictionary without keeping or mutating a typed reference.
static func _xp_dict(person: Dictionary) -> Dictionary:
	var raw: Variant = person.get("xp", {})
	return raw if raw is Dictionary else {}


## Returns non-negative experience for one job.
static func _xp_value(xp: Dictionary, job: String) -> int:
	return maxi(0, _as_int(xp.get(job, 0), 0))


## Converts boundary values to String without producing "<null>" text.
static func _text(value: Variant) -> String:
	if value is String:
		return value
	if value == null:
		return ""
	return str(value)


## Converts boundary values to int, returning fallback for unsupported types.
static func _as_int(value: Variant, fallback: int) -> int:
	if value is int:
		return value
	if value is float:
		return int(value)
	if value is String and (value as String).is_valid_int():
		return int(value)
	return fallback


## Reads a boolean flag from person data with a default for missing keys.
static func _flag(person: Dictionary, key: String, fallback: bool) -> bool:
	var raw: Variant = person.get(key, fallback)
	if raw is bool:
		return raw
	if raw is int or raw is float:
		return raw != 0
	return fallback
