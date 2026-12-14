## Godot 4.5+ · res://tests/test_policy_e2e.tscn
## Apply policy commands to the supplied state. Only the caller can debit inventory.
## No scene, UI, clock or persistence dependencies.
extends RefCounted

const SWITCH_COOLDOWN_DAYS = TownPolicy.SWITCH_COOLDOWN_DAYS
const SWITCH_GOLD_COST = TownPolicy.SWITCH_GOLD_COST


## Returns a clean policy state for a fresh settlement (separate from save hydration).
static func init_fresh_state() -> Dictionary:
	return TownPolicy.make_default_state()


## Loads only the "policy" key from extensions without mutating sibling keys or charging fees.
static func load_from_extensions(extensions: Dictionary) -> Dictionary:
	if not (extensions.get("policy") is Dictionary):
		return TownPolicy.make_default_state()
	return TownPolicy.sanitize_state(extensions["policy"] as Dictionary)


## Writes only the "policy" key into a duplicate of extensions, preserving unknown sibling keys.
static func save_to_extensions(state: Dictionary, extensions: Dictionary) -> Dictionary:
	var out: Dictionary = extensions.duplicate(true)
	out["policy"] = TownPolicy.sanitize_state(state)
	return out


## Validates route switch feasibility against rank, cooldown, and gold without mutating state.
static func can_choose(state: Dictionary, route_id: String, rank: int, day: int, gold: int) -> Dictionary:
	return TownPolicy.can_choose_route(state, route_id, rank, day, gold).duplicate(true)


## Validate immediately before switching and charge once, after the first free choice.
static func choose(state: Dictionary, route_id: String, rank: int, day: int, gold: int, debit: Callable) -> Dictionary:
	var check := TownPolicy.can_choose_route(state, route_id, rank, day, gold)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "当前不可切换路线"))}
	var cost := int(check.get("gold_cost", 0))
	if cost > 0 and (not debit.is_valid() or not bool(debit.call({"gold": cost}))):
		return {"ok": false, "reason": "金币不足"}
	if str(state.get("route_id", "")).is_empty():
		state["chosen_day"] = day
	state["route_id"] = route_id
	state["last_switch_day"] = day
	var title := str((TownPolicy.ROUTES[route_id] as Dictionary)["name"])
	return {"ok": true, "route_id": route_id, "message": "已确立城镇方向：【%s】！" % title}


## Record the permanent project only after its whole cost has been accepted.
static func build(state: Dictionary, route_id: String, resources: Dictionary, debit: Callable) -> Dictionary:
	var check := TownPolicy.can_build_project(state, route_id, resources)
	if not bool(check.get("ok", false)):
		return {"ok": false, "reason": str(check.get("reason", "当前不可兴建"))}
	if not debit.is_valid() or not bool(debit.call(TownPolicy.PROJECT_COST)):
		return {"ok": false, "reason": "资源扣除失败"}
	var route: Dictionary = TownPolicy.ROUTES[route_id]
	var pid := str(route["project_id"])
	var projects: Array = state.get("projects", [])
	if not projects.has(pid):
		projects.append(pid)
	state["projects"] = projects
	return {"ok": true, "project_id": pid, "message": "永久工程【%s】已建成，路线倍率升至 ×1.25！" % str(route["project_name"])}
