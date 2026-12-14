## Godot 4.5+ · Application layer read-only queries (returns deep copies only)
extends RefCounted

const PolicyApi = preload("res://modules/governance/policy_api.gd")
const TownPolicy = preload("res://scripts/town_policy.gd")


## Returns a deep-copied read-only snapshot of the current settlement policy & resources.
static func get_policy_snapshot(
	policy_state: Dictionary,
	noble_rank_index: int,
	total_days_survived: int,
	resources: Dictionary
) -> Dictionary:
	var pcopy: Dictionary = policy_state.duplicate(true)
	var rcopy: Dictionary = resources.duplicate(true)
	var cur_route: String = str(pcopy.get("route_id", ""))
	var switched_day: int = int(pcopy.get("last_switch_day", pcopy.get("chosen_day", 0)))
	var cooldown_rem: int = 0
	if not cur_route.is_empty():
		cooldown_rem = maxi(0, TownPolicy.SWITCH_COOLDOWN_DAYS - maxi(0, total_days_survived - switched_day))
	var projs: Array = (pcopy.get("projects", []) as Array).duplicate()
	return {
		"policy_state": pcopy,
		"route_id": cur_route,
		"switched_day": switched_day,
		"projects": projs,
		"noble_rank_index": noble_rank_index,
		"total_days_survived": total_days_survived,
		"gold": int(rcopy.get("gold", 0)),
		"resources": rcopy,
		"cooldown_remaining": cooldown_rem,
		"switch_cost": 0 if cur_route.is_empty() else TownPolicy.SWITCH_GOLD_COST,
	}


## Previews a ChoosePolicy command without mutating state or deducting gold.
static func preview_choose_policy(
	policy_state: Dictionary,
	route_id: String,
	noble_rank_index: int,
	total_days_survived: int,
	current_gold: int
) -> Dictionary:
	var pcopy: Dictionary = policy_state.duplicate(true)
	var chk: Dictionary = PolicyApi.can_choose(
		pcopy,
		route_id,
		noble_rank_index,
		total_days_survived,
		current_gold
	).duplicate(true)
	chk["step"] = "preview"
	chk["route_id"] = route_id
	chk["snapshot_gold"] = current_gold
	return chk
