# Usage: TownEvents.preview("travelers", "lend", {"resources": {"food": 4}, "day": 2})
# Runtime: Godot 4.8 GDScript (no external dependencies; optionally queries GameData autoload for resource names).
# Does: Defines the town letter events (id, title, body, options, costs, rewards, follow-up) and provides
# read-only option previewing and random-pool queries.
# Does not: Hold runtime state, mutate input snapshots, deduct/grant resources, or read/write save files.
class_name TownEvents
extends RefCounted

const _FALLBACK_RESOURCE_NAMES: Dictionary = {
	"food": "小麦",
	"ration": "面包",
	"gold": "金币",
	"fruit": "鲜果",
	"blueprint": "蓝图",
}

const EVENTS: Dictionary = {
	"scholar_botany": {
		"id": "scholar_botany",
		"title": "学者的雨季植物采集委托",
		"body": "镇上学者正在整理雨季荧光植物标本，需要从可达地点采集三种植物，完成后愿以一份古图蓝图作为谢礼。",
		"in_random_pool": false,
		"options": [
			{
				"id": "accept",
				"label": "接下植物图谱委托",
				"cost": {},
				"reward": {"blueprint": 1},
				"morale_delta": 2.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "decline",
				"label": "暂不承接",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"travelers": {
		"id": "travelers",
		"title": "过路人借粮",
		"body": "一队风尘仆仆的旅人停在镇口，口粮已经见底。他们恳请借 4 份小麦应急，并许诺两天后捎来谢礼。",
		"in_random_pool": true,
		"options": [
			{
				"id": "lend",
				"label": "借出 4 小麦",
				"cost": {"food": 4},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "thanks",
				"followup_delay_days": 2,
			},
			{
				"id": "decline",
				"label": "婉拒",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"seed": {
		"id": "seed",
		"title": "旅人的种子",
		"body": "一位远行药草商带来了少见的果苗与饱满种袋，你可以用 6 金币换取 4 份鲜果，或免费转交给农夫试验。",
		"in_random_pool": true,
		"options": [
			{
				"id": "buy",
				"label": "付 6 金币换 4 鲜果",
				"cost": {"gold": 6},
				"reward": {"fruit": 4},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "share",
				"label": "转交农夫",
				"cost": {},
				"reward": {},
				"morale_delta": 1.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"thanks": {
		"id": "thanks",
		"title": "归途的回礼",
		"body": "先前受助的旅人平安抵达商站，特地托信使送回谢礼。你可以从中挑一份收下。",
		"in_random_pool": false,
		"options": [
			{
				"id": "take_gold",
				"label": "收 12 金币",
				"cost": {},
				"reward": {"gold": 12},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "take_blueprint",
				"label": "收 1 蓝图",
				"cost": {},
				"reward": {"blueprint": 1},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"family_partner": {
		"title": "良缘佳音",
		"body": "镇民日常相处日久情深，想要结为伴侣、共建新家。",
		"in_random_pool": false,
		"options": [
			{
				"id": "accept",
				"label": "祝福成家",
				"cost": {},
				"reward": {},
				"morale_delta": 4.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "decline",
				"label": "暂不促成",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"family_child": {
		"title": "新生命诞生",
		"body": "镇上的一对伴侣正盼着迎接新成员，需要备好口粮与清水。",
		"in_random_pool": false,
		"options": [
			{
				"id": "accept",
				"label": "迎接新生",
				"cost": {"ration": 4, "water": 4},
				"reward": {},
				"morale_delta": 5.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "decline",
				"label": "暂缓添丁",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"neighbor_aid": {
		"id": "neighbor_aid",
		"title": "邻村赠粮",
		"body": "邻村信使听闻镇里近来余粮吃紧或遭逢变故，特地送来四份烤面包以解燃眉之急。",
		"in_random_pool": false,
		"options": [
			{
				"id": "accept",
				"label": "接受 4 面包",
				"cost": {},
				"reward": {"ration": 4},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "decline",
				"label": "婉拒",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"antique_dealer": {
		"id": "antique_dealer",
		"title": "古董商来访",
		"body": "一位游历边境的古董商带着稀缺建筑蓝图拜访镇门，问你是否愿以 30 金币购下一张。",
		"in_random_pool": false,
		"options": [
			{
				"id": "buy_blueprint",
				"label": "花 30 金币买 1 蓝图",
				"cost": {"gold": 30},
				"reward": {"blueprint": 1},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "leave",
				"label": "离开",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"diplomacy_ridge": {
		"id": "diplomacy_ridge",
		"title": "山城来信：初次通好",
		"body": "苍岩山城的矿脉巡逻队听闻贵镇刚勘查完废弃矿洞，派信使致意，询问能否紧急筹拨 4 份面包以充矿队干粮。",
		"in_random_pool": false,
		"options": [
			{
				"id": "accept",
				"label": "援助 4 面包 (+20关系)",
				"cost": {"ration": 4},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "decline",
				"label": "暂且婉拒",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
	"diplomacy_grove": {
		"id": "diplomacy_grove",
		"title": "林谷来信：结邻之请",
		"body": "青苔林谷的林匠听闻贵镇调查了雾中旧村，特意致信结邻，盼能筹借 6 单位石料修筑林谷栈道。",
		"in_random_pool": false,
		"options": [
			{
				"id": "accept",
				"label": "援助 6 石料 (+20关系)",
				"cost": {"stone": 6},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
			{
				"id": "decline",
				"label": "暂且婉拒",
				"cost": {},
				"reward": {},
				"morale_delta": 0.0,
				"followup_event_id": "",
				"followup_delay_days": 0,
			},
		],
	},
}


## Returns all defined event IDs in declaration order.
static func get_event_ids() -> Array[String]:
	var ids: Array[String] = []
	for key in EVENTS.keys():
		ids.append(str(key))
	return ids


## Returns event IDs eligible for random periodic drawing (excludes follow-up-only letters such as "thanks").
static func get_random_pool_ids() -> Array[String]:
	var pool: Array[String] = []
	for key in EVENTS.keys():
		var ev: Dictionary = EVENTS[key]
		if bool(ev.get("in_random_pool", false)):
			pool.append(str(key))
	return pool


## Deterministically picks a random event ID from the periodic pool using an isolated RNG seeded by seed_val and day.
static func pick_random_event_id(seed_val: int, day: int) -> String:
	var pool: Array[String] = get_random_pool_ids()
	if pool.is_empty():
		return ""
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(seed_val, day))
	var idx: int = rng.randi_range(0, pool.size() - 1)
	return pool[idx]


## Returns a deep copy of an event definition, or an empty dictionary when event_id is unknown.
static func get_event(event_id: String) -> Dictionary:
	if not EVENTS.has(event_id):
		return {}
	return (EVENTS[event_id] as Dictionary).duplicate(true)


## Returns a deep copy of an option definition inside event_id, or an empty dictionary if either ID is unknown.
static func get_option(event_id: String, option_id: String) -> Dictionary:
	if not EVENTS.has(event_id):
		return {}
	var ev: Dictionary = EVENTS[event_id]
	var options: Array = ev.get("options", [])
	for opt in options:
		if str(opt.get("id", "")) == option_id:
			return (opt as Dictionary).duplicate(true)
	return {}


## Read-only preview of resolving option_id on event_id against snapshot {"resources": Dictionary, "day": int}.
## Never mutates snapshot. Returns {ok, reason, deltas, shortages, morale_delta, followup_event_id, followup_delay_days, due_day}.
static func preview(event_id: String, option_id: String, snapshot: Dictionary) -> Dictionary:
	if not EVENTS.has(event_id):
		return _make_error("未知事件编号: %s" % event_id)
	var opt: Dictionary = get_option(event_id, option_id)
	if opt.is_empty():
		return _make_error("未知选项编号: %s" % option_id)

	if snapshot.has("resources") and not (snapshot["resources"] is Dictionary):
		return _make_error("快照格式无效：resources 必须为字典")
	var res_dict: Dictionary = snapshot["resources"] if snapshot.has("resources") else snapshot

	var current_day: int = int(snapshot.get("day", snapshot.get("total_days_survived", 1)))
	if current_day < 1:
		current_day = 1

	var cost: Dictionary = opt.get("cost", {})
	var reward: Dictionary = opt.get("reward", {})
	var shortages: Dictionary = _compute_shortages(cost, res_dict)
	var deltas: Dictionary = _compute_deltas(cost, reward)
	var morale_delta: float = float(opt.get("morale_delta", 0.0))
	var followup_id: String = str(opt.get("followup_event_id", ""))
	var delay_days: int = int(opt.get("followup_delay_days", 0))
	var due_day: int = (current_day + delay_days) if not followup_id.is_empty() else 0

	var ok: bool = shortages.is_empty()
	var reason: String = "" if ok else _format_shortage_reason(shortages, cost, res_dict)
	return {
		"ok": ok,
		"reason": reason,
		"deltas": deltas,
		"shortages": shortages,
		"morale_delta": morale_delta,
		"followup_event_id": followup_id,
		"followup_delay_days": delay_days,
		"due_day": due_day,
	}


static func _make_error(reason: String) -> Dictionary:
	return {
		"ok": false,
		"reason": reason,
		"deltas": {},
		"shortages": {},
		"morale_delta": 0.0,
		"followup_event_id": "",
		"followup_delay_days": 0,
		"due_day": 0,
	}


static func _compute_shortages(cost: Dictionary, res_dict: Dictionary) -> Dictionary:
	var shortages: Dictionary = {}
	for res_id in cost.keys():
		var need: int = int(cost[res_id])
		var have: int = maxi(0, int(res_dict.get(res_id, 0)))
		if have < need:
			shortages[str(res_id)] = need - have
	return shortages


static func _compute_deltas(cost: Dictionary, reward: Dictionary) -> Dictionary:
	var deltas: Dictionary = {}
	for res_id in cost.keys():
		var key: String = str(res_id)
		deltas[key] = int(deltas.get(key, 0)) - int(cost[res_id])
	for res_id in reward.keys():
		var key: String = str(res_id)
		deltas[key] = int(deltas.get(key, 0)) + int(reward[res_id])
	for key in deltas.keys().duplicate():
		if int(deltas[key]) == 0:
			deltas.erase(key)
	return deltas


static func _format_shortage_reason(shortages: Dictionary, cost: Dictionary, res_dict: Dictionary) -> String:
	var parts: Array[String] = []
	for res_id in shortages.keys():
		var key: String = str(res_id)
		var label: String = _resource_label(key)
		var miss: int = int(shortages[res_id])
		var need: int = int(cost.get(res_id, 0))
		var have: int = maxi(0, int(res_dict.get(res_id, 0)))
		parts.append("%s不足，缺 %d（需要 %d，现有 %d）" % [label, miss, need, have])
	return "；".join(parts)


static func _resource_label(res_id: String) -> String:
	var ml: MainLoop = Engine.get_main_loop()
	if ml is SceneTree:
		var gd: Node = (ml as SceneTree).root.get_node_or_null("GameData")
		if gd != null and gd.has_method("get_resource_name"):
			return str(gd.call("get_resource_name", res_id))
	return str(_FALLBACK_RESOURCE_NAMES.get(res_id, res_id))
