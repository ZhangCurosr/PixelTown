## Godot 4.5+ · res://tests/test_policy_e2e.tscn
## Public policy entry: apply commands to the supplied state and answer pure rule queries.
## Only the caller can debit inventory. No scene, UI, clock or persistence dependencies.
## The rule data lives in this module's private policy_rules.gd; legacy scripts/town_policy.gd
## extends this file, so nothing outside the module preloads the rules directly.
extends RefCounted

const PolicyRules = preload("res://modules/governance/policy_rules.gd")

const ResourceLabels = PolicyRules.ResourceLabels
const REQUIRED_NOBLE_RANK: int = PolicyRules.REQUIRED_NOBLE_RANK
const SWITCH_COOLDOWN_DAYS: int = PolicyRules.SWITCH_COOLDOWN_DAYS
const SWITCH_GOLD_COST: int = PolicyRules.SWITCH_GOLD_COST
const BASE_MULT: float = PolicyRules.BASE_MULT
const PROJECT_MULT: float = PolicyRules.PROJECT_MULT
const PROJECT_COST: Dictionary = PolicyRules.PROJECT_COST
const ROUTE_ORDER: Array[String] = PolicyRules.ROUTE_ORDER
const ROUTES: Dictionary = PolicyRules.ROUTES


## Returns true if route_id is one of the three specialization routes.
static func is_valid_route(route_id: String) -> bool:
	return PolicyRules.is_valid_route(route_id)


## Returns a clean policy state for a fresh settlement (separate from save hydration).
static func make_default_state() -> Dictionary:
	return PolicyRules.make_default_state()


## Sanitizes loaded extensions.policy dictionary without dropping unknown valid project entries.
static func sanitize_state(raw: Dictionary) -> Dictionary:
	return PolicyRules.sanitize_state(raw)


## Returns true if the route's exclusive permanent project is already constructed.
static func has_project_for_route(state: Dictionary, route_id: String) -> bool:
	return PolicyRules.has_project_for_route(state, route_id)


## Returns the active multiplier (1.0, 1.15, or 1.25) specifically for route_id under current state.
static func get_route_multiplier(state: Dictionary, route_id: String) -> float:
	return PolicyRules.get_route_multiplier(state, route_id)


## Computes rounded caravan order gold with current commerce policy multiplier.
static func compute_caravan_gold(base_gold: int, state: Dictionary) -> int:
	return PolicyRules.compute_caravan_gold(base_gold, state)


## Evaluates whether target_route can be selected or switched into right now.
static func can_choose_route(state: Dictionary, target_route: String, noble_rank_idx: int, cur_day: int, cur_gold: int) -> Dictionary:
	return PolicyRules.can_choose_route(state, target_route, noble_rank_idx, cur_day, cur_gold)


## Evaluates whether the exclusive permanent project for route_id can be constructed right now.
static func can_build_project(state: Dictionary, route_id: String, resources: Dictionary) -> Dictionary:
	return PolicyRules.can_build_project(state, route_id, resources)


## Returns a clean policy state for a fresh settlement (separate from save hydration).
static func init_fresh_state() -> Dictionary:
	return make_default_state()


## Loads only the "policy" key from extensions without mutating sibling keys or charging fees.
static func load_from_extensions(extensions: Dictionary) -> Dictionary:
	if not (extensions.get("policy") is Dictionary):
		return make_default_state()
	return sanitize_state(extensions["policy"] as Dictionary)


## Writes only the "policy" key into a duplicate of extensions, preserving unknown sibling keys.
static func save_to_extensions(state: Dictionary, extensions: Dictionary) -> Dictionary:
	var out: Dictionary = extensions.duplicate(true)
	out["policy"] = sanitize_state(state)
	return out


## Validates route switch feasibility against rank, cooldown, and gold without mutating state.
static func can_choose(state: Dictionary, route_id: String, rank: int, day: int, gold: int) -> Dictionary:
	return can_choose_route(state, route_id, rank, day, gold).duplicate(true)


## Validate immediately before switching and charge once, after the first free choice.
static func choose(state: Dictionary, route_id: String, rank: int, day: int, gold: int, debit: Callable) -> Dictionary:
	var check := can_choose(state, route_id, rank, day, gold)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "当前不可切换路线"))}
	var cost := int(check.get("gold_cost", 0))
	if cost > 0 and (not debit.is_valid() or not bool(debit.call({"gold": cost}))):
		return {"ok": false, "reason": "金币不足"}
	if str(state.get("route_id", "")).is_empty():
		state["chosen_day"] = day
	state["route_id"] = route_id
	state["last_switch_day"] = day
	var title := str((ROUTES[route_id] as Dictionary)["name"])
	return {"ok": true, "route_id": route_id, "message": "已确立城镇方向：【%s】！" % title}


## Record the permanent project only after its whole cost has been accepted.
static func build(state: Dictionary, route_id: String, resources: Dictionary, debit: Callable) -> Dictionary:
	var check := can_build_project(state, route_id, resources)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "当前不可兴建"))}
	if not debit.is_valid() or not bool(debit.call(PROJECT_COST)):
		return {"ok": false, "reason": "资源扣除失败"}
	var route: Dictionary = ROUTES[route_id]
	var pid := str(route["project_id"])
	var projects: Array = state.get("projects", [])
	if not projects.has(pid):
		projects.append(pid)
	state["projects"] = projects
	return {"ok": true, "project_id": pid, "message": "永久工程【%s】已建成，路线倍率升至 ×1.25！" % str(route["project_name"])}
