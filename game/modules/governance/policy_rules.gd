# Usage: const PolicyRules = preload("res://modules/governance/policy_rules.gd")
# Runtime: Godot 4.8 GDScript (pure static town policy rules, cooldown, project costs, and route multipliers).
# Does: Defines the 3 specialization routes (agriculture/commerce/scholarship) and their permanent town projects,
# validating noble rank unlock, 10-day / 40-gold switch rules, project costs, and active effect multipliers.
# Does not: Mutate player resources, game_data definitions, or active research progress. Has no class_name,
# so only this module's policy_api.gd should preload it.
extends RefCounted

const ResourceLabels = preload("res://content/icons.gd")
const REQUIRED_NOBLE_RANK: int = 1
const SWITCH_COOLDOWN_DAYS: int = 10
const SWITCH_GOLD_COST: int = 40
const BASE_MULT: float = 1.15
const PROJECT_MULT: float = 1.25
const PROJECT_COST: Dictionary = {"wood": 30, "stone": 20, "blueprint": 1}

const ROUTE_ORDER: Array[String] = ["agriculture", "commerce", "scholarship"]

const ROUTES: Dictionary = {
	"agriculture": {
		"id": "agriculture",
		"name": "农业立镇",
		"short": "农业",
		"desc": "专注田园牧歌与果蔬精作：所有麦田与果园生产加速（不绕过严冬非应季停产）。",
		"base_text": "农田与果园速度 ×1.15",
		"project_text": "农田与果园速度 ×1.25",
		"project_id": "seed_vault",
		"project_name": "种子库",
		"project_desc": "永久城镇工程（不占地格）：典藏四季良种，农业路线生效时产出速度升至 ×1.25。",
		"project_art": "res://assets/sprites/bld_windmill.png",
	},
	"commerce": {
		"id": "commerce",
		"name": "商业兴镇",
		"short": "商业",
		"desc": "打造边境贸易枢纽：流浪商队订单结算金币享路线加成（四舍五入），预览与实收一致。",
		"base_text": "商队订单金币 ×1.15",
		"project_text": "商队订单金币 ×1.25",
		"project_id": "chamber_hall",
		"project_name": "商会大厅",
		"project_desc": "永久城镇工程（不占地格）：统一行会票据与商道信用，商业路线生效时订单金币升至 ×1.25。",
		"project_art": "res://assets/sprites/bld_market_lv2.png",
	},
	"scholarship": {
		"id": "scholarship",
		"name": "学术兴邦",
		"short": "学术",
		"desc": "崇尚格致研究与工坊革新：研究院科研进度全面提速，切换路线不丢失已推进进度。",
		"base_text": "科研推进速度 ×1.15",
		"project_text": "科研推进速度 ×1.25",
		"project_id": "grand_library",
		"project_name": "藏书楼",
		"project_desc": "永久城镇工程（不占地格）：汇集先贤手稿典籍，学术路线生效时研发速度升至 ×1.25。",
		"project_art": "res://assets/sprites/bld_academy.png",
	},
}


## Returns true if route_id is valid ("agriculture", "commerce", or "scholarship").
static func is_valid_route(route_id: String) -> bool:
	return ROUTES.has(route_id)


## Creates a clean default policy extension dictionary for fresh settlements and legacy saves.
static func make_default_state() -> Dictionary:
	return {
		"route_id": "",
		"chosen_day": 0,
		"last_switch_day": 0,
		"projects": [],
	}


## Sanitizes loaded extensions.policy dictionary without dropping unknown valid project entries.
static func sanitize_state(raw: Dictionary) -> Dictionary:
	var rid: String = str(raw.get("route_id", ""))
	if not is_valid_route(rid):
		rid = ""
	var projs: Array[String] = []
	if raw.get("projects") is Array:
		for p in raw["projects"]:
			var pid: String = str(p)
			if _is_valid_project_id(pid) and not projs.has(pid):
				projs.append(pid)
	return {
		"route_id": rid,
		"chosen_day": maxi(0, int(raw.get("chosen_day", 0))),
		"last_switch_day": maxi(0, int(raw.get("last_switch_day", 0))),
		"projects": projs,
	}


## Returns true if the route's exclusive permanent project is already constructed.
static func has_project_for_route(state: Dictionary, route_id: String) -> bool:
	if not is_valid_route(route_id):
		return false
	var pid: String = str((ROUTES[route_id] as Dictionary)["project_id"])
	return (state.get("projects", []) as Array).has(pid)


## Returns the active multiplier (1.0, 1.15, or 1.25) specifically for route_id under current state.
static func get_route_multiplier(state: Dictionary, route_id: String) -> float:
	if str(state.get("route_id", "")) != route_id or not is_valid_route(route_id):
		return 1.0
	return PROJECT_MULT if has_project_for_route(state, route_id) else BASE_MULT


## Computes rounded caravan order gold with current commerce policy multiplier.
static func compute_caravan_gold(base_gold: int, state: Dictionary) -> int:
	var m: float = get_route_multiplier(state, "commerce")
	return int(round(float(base_gold) * m))


## Evaluates whether target_route can be selected or switched into right now.
static func can_choose_route(state: Dictionary, target_route: String, noble_rank_idx: int, cur_day: int, cur_gold: int) -> Dictionary:
	if not is_valid_route(target_route):
		return {"ok": false, "is_free": false, "gold_cost": 0, "remaining_days": 0, "reason": "未知路线"}
	if noble_rank_idx < REQUIRED_NOBLE_RANK:
		return {"ok": false, "is_free": false, "gold_cost": 0, "remaining_days": 0, "reason": "需先晋升【边境骑士】(爵位下标≥1)"}

	var cur_route: String = str(state.get("route_id", ""))
	if cur_route == target_route:
		return {"ok": false, "is_free": true, "gold_cost": 0, "remaining_days": 0, "reason": "当前已执行此路线（无需重复扣款）"}

	if cur_route.is_empty():
		return {"ok": true, "is_free": true, "gold_cost": 0, "remaining_days": 0, "reason": ""}

	var last_sw: int = int(state.get("last_switch_day", state.get("chosen_day", 0)))
	var elapsed: int = maxi(0, cur_day - last_sw)
	var rem: int = maxi(0, SWITCH_COOLDOWN_DAYS - elapsed)
	if rem > 0:
		return {"ok": false, "is_free": false, "gold_cost": SWITCH_GOLD_COST, "remaining_days": rem, "reason": "改选冷却中，还差 %d 天" % rem}
	if cur_gold < SWITCH_GOLD_COST:
		return {"ok": false, "is_free": false, "gold_cost": SWITCH_GOLD_COST, "remaining_days": 0, "reason": "金币不足（%d/%d 金币）" % [cur_gold, SWITCH_GOLD_COST]}
	return {"ok": true, "is_free": false, "gold_cost": SWITCH_GOLD_COST, "remaining_days": 0, "reason": ""}


## Evaluates whether the exclusive permanent project for route_id can be constructed right now.
static func can_build_project(state: Dictionary, route_id: String, resources: Dictionary) -> Dictionary:
	if not is_valid_route(route_id):
		return {"ok": false, "missing": {}, "reason": "未知路线"}
	if str(state.get("route_id", "")) != route_id:
		return {"ok": false, "missing": {}, "reason": "请先切换为本路线后再兴建"}
	if has_project_for_route(state, route_id):
		return {"ok": false, "missing": {}, "reason": "本工程已建成"}

	var missing: Dictionary = {}
	for rk in PROJECT_COST.keys():
		var need: int = int(PROJECT_COST[rk])
		var have: int = int(resources.get(str(rk), 0))
		if have < need:
			missing[str(rk)] = need - have
	if not missing.is_empty():
		var parts: Array[String] = []
		for mk in missing.keys():
			parts.append("缺 %d %s" % [int(missing[mk]), ResourceLabels.get_resource_name(str(mk))])
		return {"ok": false, "missing": missing, "reason": "、".join(parts)}
	return {"ok": true, "missing": {}, "reason": ""}


static func _is_valid_project_id(pid: String) -> bool:
	for r in ROUTES.values():
		if str((r as Dictionary).get("project_id", "")) == pid:
			return true
	return false
