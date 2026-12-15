# Usage: var fdef := Festivals.get_festival(season_index); var key := Festivals.make_instance_key(year, season_index)
# Runtime: Godot 4.8 GDScript (pure static seasonal festival calendar, phase, cost & reward table).
# Does: Defines the four seasonal festivals, computes year-season instance keys, checks prep windows (days 1-2), and evaluates stock shortfalls.
# Does not: Mutate player inventory, morale, or save files directly.
class_name Festivals
extends RefCounted

const PREP_LAST_DAY: int = 2
const CELEBRATION_DAY: int = 3
const ENDED_START_DAY: int = 4

const CATALOG: Array[Dictionary] = [
	{
		"season_index": 0,
		"id": "sowing_fest",
		"name": "播种节",
		"season_name": "春",
		"deco_name": "春日花瓣",
		"cost": {"food": 4},
		"reward": {"morale": 3},
		"reward_text": "士气 +3",
		"desc": "备下 4 份小麦种子敬献土地，第 3 天广场撒满花瓣，鼓舞全镇干劲。",
	},
	{
		"season_index": 1,
		"id": "spring_water_fest",
		"name": "清泉节",
		"season_name": "夏",
		"deco_name": "清凉水花",
		"cost": {"water": 6},
		"reward": {"gold": 8},
		"reward_text": "金币 +8",
		"desc": "备下 6 份清冽泉水共度盛夏，第 3 天水花飞舞，旅商慕名贺礼 8 金币。",
	},
	{
		"season_index": 2,
		"id": "harvest_fest",
		"name": "丰收节",
		"season_name": "秋",
		"deco_name": "丰收麦束",
		"cost": {"ration": 3},
		"reward": {"blueprint": 1},
		"reward_text": "蓝图 +1",
		"desc": "备下 3 份香甜面包谢秋获，第 3 天立起金黄麦束，匠师敬献 1 张建筑蓝图。",
	},
	{
		"season_index": 3,
		"id": "hearth_night",
		"name": "围炉夜",
		"season_name": "冬",
		"deco_name": "暖冬灯串",
		"cost": {"clothes": 2},
		"reward": {"morale": 5},
		"reward_text": "士气 +5",
		"desc": "备下 2 件厚实冬衣暖心过冬，第 3 天挂起暖黄灯串，大幅提振 5 点士气。",
	},
]


## Returns the catalog dictionary for season_idx (0..3).
static func get_festival(season_idx: int) -> Dictionary:
	var idx: int = clampi(season_idx, 0, CATALOG.size() - 1)
	return CATALOG[idx]


## Builds a unique season-instance key formatted as "Y<year>:S<season_index>".
static func make_instance_key(p_year: int, season_idx: int) -> String:
	return "Y%d:S%d" % [maxi(1, p_year), clampi(season_idx, 0, 3)]


## Returns "prep" (days 1-2), "celebration" (day 3), or "ended" (day 4+).
static func get_phase(day_in_season: int) -> String:
	if day_in_season <= PREP_LAST_DAY:
		return "prep"
	if day_in_season == CELEBRATION_DAY:
		return "celebration"
	return "ended"


## Creates a clean per-season state dictionary, marking missed if initialized after day 3.
static func make_season_state(p_year: int, season_idx: int, day_in_season: int, prev_settled_key: String = "") -> Dictionary:
	var key: String = make_instance_key(p_year, season_idx)
	var is_missed: bool = day_in_season >= ENDED_START_DAY
	return {
		"season_key": key,
		"prepared": false,
		"result": "missed" if is_missed else "",
		"last_settled_key": key if is_missed else prev_settled_key,
		"reward_summary": {},
	}


## Evaluates whether the current festival can still be prepared given resources and state.
static func get_prep_check(season_idx: int, day_in_season: int, state: Dictionary, resources: Dictionary) -> Dictionary:
	var fdef: Dictionary = get_festival(season_idx)
	var cost: Dictionary = fdef.get("cost", {})
	var prepared: bool = bool(state.get("prepared", false))
	var phase: String = get_phase(day_in_season)
	var missing: Dictionary = {}
	for rk in cost.keys():
		var need: int = int(cost[rk])
		var have: int = int(resources.get(str(rk), 0))
		if have < need:
			missing[str(rk)] = need - have

	if prepared:
		return {"ok": false, "reason": "本季已筹备妥当，等待第 3 天庆典", "missing": {}}
	if phase != "prep":
		return {"ok": false, "reason": "筹备期已过（仅第 1-2 天可交付）", "missing": missing}
	if not missing.is_empty():
		var parts: Array[String] = []
		for mk in missing.keys():
			parts.append("缺 %d %s" % [int(missing[mk]), GameData.get_resource_name(str(mk))])
		return {"ok": false, "reason": "、".join(parts), "missing": missing}
	return {"ok": true, "reason": "", "missing": {}}
