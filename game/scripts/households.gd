# Usage: var pk := Households.pair_key(rid_a, rid_b); var ok := Households.can_pair_up(family_state, rid_a, rid_b, info_map, has_house)
# Runtime: Godot 4.8 GDScript (pure static household, kinship, memory, and daily meal rules).
# Does: Manages undirected relationships (friend >= 40, partner >= 80), kinship cycle-safe checks,
# child birth/coming-of-age tracking, partner grief days, and capped (8) per-resident memories.
# Does not: Mutate villager scenes, deduct food/water directly, or send inbox UI prompts on its own.
class_name Households
extends RefCounted

const DINNER_BOND_GAIN: int = 20
const MAX_BOND_SCORE: int = 100
const FRIEND_THRESHOLD: int = 40
const PARTNER_THRESHOLD: int = 80
const CHILD_PARTNER_WAIT_DAYS: int = 5
const CHILD_ADULT_DAYS: int = 20
const GRIEF_DAYS: int = 2
const GRIEF_ENTERTAINMENT_PENALTY: float = 5.0
const MEMORY_CAP: int = 8
const BIRTH_COST: Dictionary = {"ration": 4, "water": 4}


## Returns canonical undirected key "min:max" for two distinct positive resident IDs, or "" if invalid.
static func pair_key(rid_a: int, rid_b: int) -> String:
	if rid_a <= 0 or rid_b <= 0 or rid_a == rid_b:
		return ""
	return "%d:%d" % [mini(rid_a, rid_b), maxi(rid_a, rid_b)]


## Creates a fresh empty extensions.families dictionary.
static func make_default_state() -> Dictionary:
	return {
		"last_dinner_day": 0,
		"bonds": {},
		"partners": {},
		"partner_days": {},
		"had_child_pairs": {},
		"asked_partner_pairs": {},
		"asked_child_pairs": {},
		"parents": {},
		"children": {},
		"birth_days": {},
		"adult_logged": {},
		"grief_until": {},
		"names": {},
		"memories": {},
	}


## Sanitizes loaded extensions.families dictionary while ensuring structural defaults and int-typed IDs after JSON roundtrips.
static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	out["last_dinner_day"] = maxi(0, int(raw.get("last_dinner_day", 0)))
	for k in ["asked_partner_pairs", "asked_child_pairs", "had_child_pairs", "adult_logged"]:
		if raw.get(k) is Dictionary:
			var d_b: Dictionary = {}
			for dk in (raw[k] as Dictionary).keys():
				d_b[str(dk)] = bool((raw[k] as Dictionary)[dk])
			out[k] = d_b
	for k in ["partners", "partner_days", "birth_days", "grief_until"]:
		if raw.get(k) is Dictionary:
			var d_i: Dictionary = {}
			for dk in (raw[k] as Dictionary).keys():
				d_i[str(dk)] = int((raw[k] as Dictionary)[dk])
			out[k] = d_i
	if raw.get("names") is Dictionary:
		var d_s: Dictionary = {}
		for dk in (raw["names"] as Dictionary).keys():
			d_s[str(dk)] = str((raw["names"] as Dictionary)[dk])
		out["names"] = d_s
	for k in ["parents", "children"]:
		if raw.get(k) is Dictionary:
			var d_a: Dictionary = {}
			for dk in (raw[k] as Dictionary).keys():
				var arr: Variant = (raw[k] as Dictionary)[dk]
				if arr is Array:
					var clean_arr: Array[int] = []
					for elem in arr:
						var eid: int = int(elem)
						if eid > 0 and not clean_arr.has(eid):
							clean_arr.append(eid)
					d_a[str(dk)] = clean_arr
			out[k] = d_a
	if raw.get("bonds") is Dictionary:
		var d_bd: Dictionary = {}
		for pk in (raw["bonds"] as Dictionary).keys():
			var rec: Variant = (raw["bonds"] as Dictionary)[pk]
			if rec is Dictionary:
				d_bd[str(pk)] = {
					"score": clampi(int((rec as Dictionary).get("score", 0)), 0, MAX_BOND_SCORE),
					"last_day": maxi(0, int((rec as Dictionary).get("last_day", 0))),
				}
		out["bonds"] = d_bd
	if raw.get("memories") is Dictionary:
		var d_mem: Dictionary = {}
		for rk in (raw["memories"] as Dictionary).keys():
			var mlist: Variant = (raw["memories"] as Dictionary)[rk]
			if mlist is Array:
				var clean_m: Array = []
				for item in mlist:
					if item is Dictionary:
						clean_m.append({
							"day": maxi(1, int((item as Dictionary).get("day", 1))),
							"type": str((item as Dictionary).get("type", "")),
							"other_rid": int((item as Dictionary).get("other_rid", 0)),
							"other_name": str((item as Dictionary).get("other_name", "")),
						})
				while clean_m.size() > MEMORY_CAP:
					clean_m.remove_at(0)
				d_mem[str(rk)] = clean_m
		out["memories"] = d_mem
	return out


## Returns true if resident rid is adult on cur_day given family_state birth_days (legacy without record -> adult).
static func is_adult(state: Dictionary, rid: int, cur_day: int) -> bool:
	var bdays: Dictionary = state.get("birth_days", {})
	var rk: String = str(rid)
	if not bdays.has(rk):
		return true
	var bday: int = int(bdays[rk])
	if bday < 0:
		return true
	return (cur_day - bday) >= CHILD_ADULT_DAYS


## Returns the symmetric bond score between rid_a and rid_b (0..100).
static func get_bond_score(state: Dictionary, rid_a: int, rid_b: int) -> int:
	var pk: String = pair_key(rid_a, rid_b)
	if pk.is_empty():
		return 0
	var bonds: Dictionary = state.get("bonds", {})
	if not bonds.has(pk):
		return 0
	return int((bonds[pk] as Dictionary).get("score", 0))


## Returns the partner resident_id of rid (0 if single).
static func get_partner_rid(state: Dictionary, rid: int) -> int:
	return int((state.get("partners", {}) as Dictionary).get(str(rid), 0))


## Selects one deterministic daily dinner pair of alive, adult, in-town residents sorted by earliest last_day then IDs.
static func pick_daily_dinner_pair(state: Dictionary, residents_info: Array[Dictionary], cur_day: int) -> Array[int]:
	var eligible: Array[int] = []
	for r in residents_info:
		if not bool(r.get("alive", false)) or not bool(r.get("in_town", false)):
			continue
		var rid: int = int(r.get("rid", 0))
		if rid <= 0 or not is_adult(state, rid, cur_day):
			continue
		eligible.append(rid)
	if eligible.size() < 2:
		return []
	eligible.sort()

	var bonds: Dictionary = state.get("bonds", {})
	var best_a: int = -1
	var best_b: int = -1
	var best_last: int = 999999999

	for i in range(eligible.size()):
		for j in range(i + 1, eligible.size()):
			var a: int = eligible[i]
			var b: int = eligible[j]
			var pk: String = pair_key(a, b)
			var last_d: int = 0
			if bonds.has(pk):
				last_d = int((bonds[pk] as Dictionary).get("last_day", 0))
			if last_d >= cur_day:
				continue
			if last_d == 0:
				return [a, b]
			if last_d < best_last:
				best_last = last_d
				best_a = a
				best_b = b

	if best_a == -1:
		return []
	return [best_a, best_b]


## Returns true if rid_a and rid_b can form a partnership (unrelated, both adult, single, alive, in town, has house).
static func can_pair_up(state: Dictionary, rid_a: int, rid_b: int, residents_by_rid: Dictionary, cur_day: int, has_house: bool) -> Dictionary:
	if not has_house:
		return {"ok": false, "reason": "需有民居才可成家"}
	if rid_a <= 0 or rid_b <= 0 or rid_a == rid_b:
		return {"ok": false, "reason": "不能与自己结伴"}
	if not residents_by_rid.has(rid_a) or not residents_by_rid.has(rid_b):
		return {"ok": false, "reason": "有一方已不在镇上"}
	var ra: Dictionary = residents_by_rid[rid_a]
	var rb: Dictionary = residents_by_rid[rid_b]
	if not bool(ra.get("alive", false)) or not bool(rb.get("alive", false)):
		return {"ok": false, "reason": "成员已离世"}
	if not bool(ra.get("in_town", false)) or not bool(rb.get("in_town", false)):
		return {"ok": false, "reason": "双方必须在镇内才可结伴"}
	if not is_adult(state, rid_a, cur_day) or not is_adult(state, rid_b, cur_day):
		return {"ok": false, "reason": "未成年人不可结伴"}
	if get_partner_rid(state, rid_a) > 0 or get_partner_rid(state, rid_b) > 0:
		return {"ok": false, "reason": "其中一方已有伴侣"}
	if are_close_kin(state, rid_a, rid_b):
		return {"ok": false, "reason": "直系或同父母近亲不可结伴"}
	return {"ok": true, "reason": ""}


## Returns true if rid_a and rid_b are direct ancestors/descendants or share a parent (cycle-safe BFS).
static func are_close_kin(state: Dictionary, rid_a: int, rid_b: int) -> bool:
	if rid_a <= 0 or rid_b <= 0:
		return false
	if rid_a == rid_b:
		return true
	if _is_ancestor(state, rid_a, rid_b) or _is_ancestor(state, rid_b, rid_a):
		return true
	var parents: Dictionary = state.get("parents", {})
	var pa: Array = parents.get(str(rid_a), [])
	var pb: Array = parents.get(str(rid_b), [])
	for p_v in pa:
		if int(p_v) > 0 and pb.has(p_v):
			return true
	return false


static func _is_ancestor(state: Dictionary, maybe_ancestor: int, start_rid: int) -> bool:
	var parents: Dictionary = state.get("parents", {})
	var queue: Array[int] = [start_rid]
	var visited: Dictionary = {start_rid: true}
	while not queue.is_empty():
		var cur: int = queue.pop_front()
		for p_v in parents.get(str(cur), []):
			var pid: int = int(p_v)
			if pid <= 0:
				continue
			if pid == maybe_ancestor:
				return true
			if not visited.has(pid):
				visited[pid] = true
				queue.append(pid)
	return false


## Picks child's inherited talent ID strictly by parity of child_rid (odd -> lower parent ID, even -> higher).
static func pick_inherited_talent(child_rid: int, parent_a_rid: int, parent_a_talent: String, parent_b_rid: int, parent_b_talent: String, world_seed: int) -> String:
	var use_lower: bool = (child_rid % 2) == 1
	var pick_a: bool = (parent_a_rid <= parent_b_rid) if use_lower else (parent_a_rid > parent_b_rid)
	var chosen: String = parent_a_talent if pick_a else parent_b_talent
	if ProfessionRules.TALENTS.has(chosen):
		return chosen
	return ProfessionRules.roll_talent(world_seed, child_rid)


## Appends a deduplicated memory event for rid, capping stored history to the latest MEMORY_CAP entries.
static func append_memory(state: Dictionary, rid: int, day_num: int, ev_type: String, other_rid: int, other_name: String) -> void:
	if rid <= 0:
		return
	var mems: Dictionary = state.get("memories", {})
	var rk: String = str(rid)
	var arr: Array = mems.get(rk, [])
	for item in arr:
		if item is Dictionary:
			if int(item.get("day", -1)) == day_num and str(item.get("type", "")) == ev_type and int(item.get("other_rid", 0)) == other_rid:
				return
	arr.append({
		"day": day_num,
		"type": ev_type,
		"other_rid": other_rid,
		"other_name": other_name,
	})
	while arr.size() > MEMORY_CAP:
		arr.remove_at(0)
	mems[rk] = arr
	state["memories"] = mems


## Formats a readable Chinese description of one memory entry, falling back to stored names if deceased.
static func format_memory_line(state: Dictionary, mem: Dictionary) -> String:
	var d: int = int(mem.get("day", 1))
	var t: String = str(mem.get("type", ""))
	var oid: int = int(mem.get("other_rid", 0))
	var oname: String = str(mem.get("other_name", ""))
	if oname.is_empty() and oid > 0:
		oname = str((state.get("names", {}) as Dictionary).get(str(oid), "#%d" % oid))
	match t:
		"friend":
			return "第 %d 天 · 与 %s 成为好友" % [d, oname]
		"partner":
			return "第 %d 天 · 与 %s 结为伴侣" % [d, oname]
		"birth":
			if oid == 0:
				return "第 %d 天 · 在小镇出生" % d
			return "第 %d 天 · 迎来新成员 %s" % [d, oname]
		"adult":
			return "第 %d 天 · 在镇中成年，正式开启历练" % d
		"loss":
			return "第 %d 天 · 痛失亲人 %s" % [d, oname]
		_:
			return "第 %d 天 · 往事（%s %s）" % [d, t, oname]
