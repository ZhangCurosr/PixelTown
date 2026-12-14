# Usage: var res := CaveRun.step_to(cave_state, "shallow_mine")
# Runtime: Godot 4.8 GDScript (pure static underground route graph, oil movement, loot & retreat rules).
# Does: Defines the 6-node underground cave map, shortest return distance, entry checks (4 ration + 4 water, 6 oil),
# first-visit scavenging, safe return vs out-of-oil/manual retreat half-drop losses, and atomic pending claims.
# Does not: Launch villager expeditions, modify population, or mutate settlement resources directly.
class_name CaveRun
extends RefCounted

const ENTRY_COST: Dictionary = {"ration": 4, "water": 4}
const START_OIL: int = 6

const NODE_ORDER: Array[String] = [
	"entrance", "shallow_mine", "dark_river", "crystal_chamber", "fossil_beach", "ruin"
]

const NODES: Dictionary = {
	"entrance": {
		"id": "entrance",
		"name": "洞口",
		"pos": Vector2(0.14, 0.50),
		"dist_entrance": 0,
		"neighbors": ["shallow_mine", "dark_river"],
		"res_loot": {},
		"col_loot": {},
		"desc": "通向地表的矿洞入口，带货回到此处可全数带回地面。",
	},
	"shallow_mine": {
		"id": "shallow_mine",
		"name": "浅矿",
		"pos": Vector2(0.38, 0.24),
		"dist_entrance": 1,
		"neighbors": ["entrance", "crystal_chamber"],
		"res_loot": {"ore": 3},
		"col_loot": {},
		"desc": "浅层废弃支巷，岩壁残留可采的 3 铁矿。",
	},
	"dark_river": {
		"id": "dark_river",
		"name": "暗河",
		"pos": Vector2(0.38, 0.76),
		"dist_entrance": 1,
		"neighbors": ["entrance", "fossil_beach"],
		"res_loot": {"water": 4},
		"col_loot": {},
		"desc": "终年低温的地下暗河，可汲取 4 清水。",
	},
	"crystal_chamber": {
		"id": "crystal_chamber",
		"name": "晶室",
		"pos": Vector2(0.64, 0.24),
		"dist_entrance": 2,
		"neighbors": ["shallow_mine", "ruin"],
		"res_loot": {},
		"col_loot": {"cluster": 1},
		"desc": "幽蓝晶柱环绕的溶洞，首次抵达拾取 1 晶簇藏品。",
	},
	"fossil_beach": {
		"id": "fossil_beach",
		"name": "化石滩",
		"pos": Vector2(0.64, 0.76),
		"dist_entrance": 2,
		"neighbors": ["dark_river", "ruin"],
		"res_loot": {},
		"col_loot": {"fossil": 1},
		"desc": "暗河冲击出的古代泥岩滩，首次抵达可获化石藏品。",
	},
	"ruin": {
		"id": "ruin",
		"name": "遗迹",
		"pos": Vector2(0.86, 0.50),
		"dist_entrance": 3,
		"neighbors": ["crystal_chamber", "fossil_beach"],
		"res_loot": {"blueprint": 1},
		"col_loot": {},
		"desc": "深层古工坊遗迹，首次探索可得 1 张蓝图。",
	},
}


## Creates an empty extensions.cave state dictionary.
static func make_default_state() -> Dictionary:
	return {
		"last_run_id": 0,
		"active_run": {},
		"pending_claim": {},
		"entered_day_by_landmark": {},
	}


## Sanitizes loaded extensions.cave state after JSON roundtrips.
static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	out["last_run_id"] = maxi(0, int(raw.get("last_run_id", 0)))
	if raw.get("entered_day_by_landmark") is Dictionary:
		var ed: Dictionary = {}
		for k in (raw["entered_day_by_landmark"] as Dictionary).keys():
			ed[str(k)] = maxi(0, int((raw["entered_day_by_landmark"] as Dictionary)[k]))
		out["entered_day_by_landmark"] = ed

	if raw.get("active_run") is Dictionary and not (raw["active_run"] as Dictionary).is_empty():
		var ar: Dictionary = raw["active_run"]
		var cur_n: String = str(ar.get("current_node", "entrance"))
		if NODES.has(cur_n):
			out["active_run"] = {
				"run_id": maxi(1, int(ar.get("run_id", 1))),
				"landmark_id": str(ar.get("landmark_id", "")),
				"start_day": maxi(1, int(ar.get("start_day", 1))),
				"current_node": cur_n,
				"oil": clampi(int(ar.get("oil", START_OIL)), 0, START_OIL),
				"visited": _sanitize_bool_dict(ar.get("visited", {"entrance": true})),
				"bag_resources": _sanitize_int_dict(ar.get("bag_resources", {})),
				"bag_collectibles": _sanitize_int_dict(ar.get("bag_collectibles", {})),
				"path_log": _sanitize_str_array(ar.get("path_log", ["entrance"])),
			}

	if raw.get("pending_claim") is Dictionary and not (raw["pending_claim"] as Dictionary).is_empty():
		var pc: Dictionary = raw["pending_claim"]
		out["pending_claim"] = {
			"run_id": maxi(1, int(pc.get("run_id", 1))),
			"landmark_id": str(pc.get("landmark_id", "")),
			"exit_mode": str(pc.get("exit_mode", "safe_return")),
			"resources": _sanitize_int_dict(pc.get("resources", {})),
			"collectibles": _sanitize_int_dict(pc.get("collectibles", {})),
			"losses": _sanitize_int_dict(pc.get("losses", {})),
			"path_log": _sanitize_str_array(pc.get("path_log", [])),
		}
	return out


## Validates starting a new cave run from a surveyed mine_shaft landmark on cur_day.
static func can_start_run(state: Dictionary, landmark_id: String, lm_info: Dictionary, cur_day: int, resources: Dictionary) -> Dictionary:
	if not (state.get("active_run", {}) as Dictionary).is_empty():
		var rid: int = int((state["active_run"] as Dictionary).get("run_id", 1))
		return {"ok": false, "reason": "当前已有未结束的第 %d 趟探洞，请先完成或撤离" % rid}
	if not (state.get("pending_claim", {}) as Dictionary).is_empty():
		return {"ok": false, "reason": "尚有待领探洞战利品，请先结清再下洞"}
	if lm_info.is_empty() or str(lm_info.get("type", "")) != "mine_shaft":
		return {"ok": false, "reason": "仅矿洞地标支持下洞探索"}
	if str(lm_info.get("outcome", "")) != "surveyed":
		return {"ok": false, "reason": "该矿洞尚未完成勘查，请先勘查洞口"}
	var entered_map: Dictionary = state.get("entered_day_by_landmark", {})
	if int(entered_map.get(landmark_id, 0)) >= cur_day:
		return {"ok": false, "reason": "该洞口今日已下洞过一次，请明日再来"}
	for rk in ENTRY_COST.keys():
		var need: int = int(ENTRY_COST[rk])
		var have: int = int(resources.get(str(rk), 0))
		if have < need:
			return {"ok": false, "reason": "补给不足：下洞需 4 面包、4 清水（缺 %s）" % str(rk)}
	return {"ok": true, "reason": ""}


## Starts a cave run after caller verified & deducted ENTRY_COST.
static func begin_run(state: Dictionary, landmark_id: String, cur_day: int) -> Dictionary:
	var run_id: int = int(state.get("last_run_id", 0)) + 1
	state["last_run_id"] = run_id
	var entered_map: Dictionary = state.get("entered_day_by_landmark", {})
	entered_map[landmark_id] = cur_day
	state["entered_day_by_landmark"] = entered_map
	state["active_run"] = {
		"run_id": run_id,
		"landmark_id": landmark_id,
		"start_day": cur_day,
		"current_node": "entrance",
		"oil": START_OIL,
		"visited": {"entrance": true},
		"bag_resources": {},
		"bag_collectibles": {},
		"path_log": ["entrance"],
	}
	return {"ok": true, "run_id": run_id}


## Returns shortest number of steps from node_id back to entrance (0..3).
static func get_dist_to_entrance(node_id: String) -> int:
	if not NODES.has(node_id):
		return 0
	return int((NODES[node_id] as Dictionary).get("dist_entrance", 0))


## Checks if moving from current_node to target_node_id is legal and whether remaining oil suffices to walk back.
static func preview_step(state: Dictionary, target_node_id: String) -> Dictionary:
	var ar: Dictionary = state.get("active_run", {})
	if ar.is_empty():
		return {"ok": false, "reason": "当前无进行中的探洞"}
	var cur: String = str(ar.get("current_node", ""))
	if not NODES.has(cur) or not NODES.has(target_node_id):
		return {"ok": false, "reason": "无效的地下节点"}
	var nbrs: Array = (NODES[cur] as Dictionary).get("neighbors", [])
	if not nbrs.has(target_node_id):
		return {"ok": false, "reason": "无法从当前位置直接抵达该地点"}
	var oil: int = int(ar.get("oil", 0))
	if oil < 1:
		return {"ok": false, "reason": "灯油已耗尽"}
	var oil_after: int = oil - 1
	var dist_back: int = get_dist_to_entrance(target_node_id)
	return {
		"ok": true,
		"oil_after": oil_after,
		"dist_back": dist_back,
		"unsafe_return": oil_after < dist_back,
	}


## Moves one step along an adjacent cave edge, collects first-visit loot into run bag, and checks entrance/oil settlement.
static func step_to(state: Dictionary, target_node_id: String) -> Dictionary:
	var prev: Dictionary = preview_step(state, target_node_id)
	if not bool(prev.get("ok", false)):
		return prev
	var ar: Dictionary = state["active_run"]
	ar["oil"] = int(ar["oil"]) - 1
	ar["current_node"] = target_node_id
	var plog: Array = ar.get("path_log", [])
	plog.append(target_node_id)
	ar["path_log"] = plog

	var visited: Dictionary = ar.get("visited", {})
	var first_visit: bool = not bool(visited.get(target_node_id, false))
	var loot_gained: Dictionary = {}
	if first_visit:
		visited[target_node_id] = true
		ar["visited"] = visited
		var ndef: Dictionary = NODES[target_node_id]
		var bag_res: Dictionary = ar.get("bag_resources", {})
		for rk in (ndef.get("res_loot", {}) as Dictionary).keys():
			var amt: int = int((ndef["res_loot"] as Dictionary)[rk])
			if amt > 0:
				bag_res[str(rk)] = int(bag_res.get(str(rk), 0)) + amt
				loot_gained[str(rk)] = amt
		ar["bag_resources"] = bag_res
		var bag_col: Dictionary = ar.get("bag_collectibles", {})
		for ck in (ndef.get("col_loot", {}) as Dictionary).keys():
			var amt_c: int = int((ndef["col_loot"] as Dictionary)[ck])
			if amt_c > 0:
				bag_col[str(ck)] = int(bag_col.get(str(ck), 0)) + amt_c
				loot_gained[str(ck)] = amt_c
		ar["bag_collectibles"] = bag_col
	state["active_run"] = ar

	# Order per 14-D: check return to entrance FIRST, then check oil exhaustion!
	if target_node_id == "entrance":
		var pc: Dictionary = _finalize_to_pending(state, "safe_return")
		return {"ok": true, "finished": true, "exit_mode": "safe_return", "first_visit": first_visit, "loot": loot_gained, "pending_claim": pc}
	if int(ar["oil"]) <= 0:
		var pc_oil: Dictionary = _finalize_to_pending(state, "out_of_oil")
		return {"ok": true, "finished": true, "exit_mode": "out_of_oil", "first_visit": first_visit, "loot": loot_gained, "pending_claim": pc_oil}
	return {"ok": true, "finished": false, "first_visit": first_visit, "loot": loot_gained, "oil": int(ar["oil"])}


## Voluntarily evacuates mid-run (full loot if already at entrance; half ordinary resources elsewhere).
static func retreat_now(state: Dictionary) -> Dictionary:
	var ar: Dictionary = state.get("active_run", {})
	if ar.is_empty():
		return {"ok": false, "reason": "当前无进行中的探洞"}
	var cur: String = str(ar.get("current_node", "entrance"))
	var mode: String = "safe_return" if cur == "entrance" else "manual_retreat"
	var pc: Dictionary = _finalize_to_pending(state, mode)
	return {"ok": true, "finished": true, "exit_mode": mode, "pending_claim": pc}


static func _finalize_to_pending(state: Dictionary, exit_mode: String) -> Dictionary:
	var ar: Dictionary = state["active_run"]
	var raw_res: Dictionary = (ar.get("bag_resources", {}) as Dictionary).duplicate(true)
	var raw_col: Dictionary = (ar.get("bag_collectibles", {}) as Dictionary).duplicate(true)
	var kept_res: Dictionary = {}
	var losses: Dictionary = {}

	if exit_mode == "safe_return":
		kept_res = raw_res
	else:
		for rk in raw_res.keys():
			var key: String = str(rk)
			var amt: int = int(raw_res[rk])
			if key == "blueprint":
				kept_res[key] = amt
			else:
				@warning_ignore("integer_division")
				var keep_amt: int = amt / 2
				if keep_amt > 0:
					kept_res[key] = keep_amt
				var lost_amt: int = amt - keep_amt
				if lost_amt > 0:
					losses[key] = lost_amt

	var pc: Dictionary = {
		"run_id": int(ar.get("run_id", 1)),
		"landmark_id": str(ar.get("landmark_id", "")),
		"exit_mode": exit_mode,
		"resources": kept_res,
		"collectibles": raw_col,
		"losses": losses,
		"path_log": (ar.get("path_log", []) as Array).duplicate(),
	}
	state["pending_claim"] = pc
	state["active_run"] = {}
	return pc


## Checks whether pending_claim ordinary resources fit within resource_cap so the entire bundle settles atomically.
static func can_claim_pending(state: Dictionary, resources: Dictionary, resource_cap: int) -> Dictionary:
	var pc: Dictionary = state.get("pending_claim", {})
	if pc.is_empty():
		return {"ok": false, "reason": "暂无待领探洞战利品"}
	var pres: Dictionary = pc.get("resources", {})
	for rk in pres.keys():
		var key: String = str(rk)
		if key == "blueprint":
			continue
		var amt: int = int(pres[rk])
		var have: int = int(resources.get(key, 0))
		if have + amt > resource_cap:
			return {"ok": false, "reason": "仓库已满（需保留 %d 空位），暂保留整份战利品待领" % (have + amt - resource_cap)}
	return {"ok": true, "reason": ""}


static func _sanitize_bool_dict(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if raw is Dictionary:
		for k in (raw as Dictionary).keys():
			if bool((raw as Dictionary)[k]):
				out[str(k)] = true
	return out


static func _sanitize_int_dict(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if raw is Dictionary:
		for k in (raw as Dictionary).keys():
			var v: int = int((raw as Dictionary)[k])
			if v > 0:
				out[str(k)] = v
	return out


static func _sanitize_str_array(raw: Variant) -> Array[String]:
	var out: Array[String] = []
	if raw is Array:
		for v in (raw as Array):
			out.append(str(v))
	return out
