# Usage: var check := TownPolicy.can_choose_route(policy_state, "commerce", rank_idx, cur_day, gold)
# Runtime: Godot 4.8 GDScript (legacy TownPolicy facade over the governance policy API).
# Does: Keeps the global TownPolicy class name and every old constant/static function for existing
# callers (UI, controller, tests). It inherits the public policy_api.gd surface and adds no rules itself.
# Does not: Mutate player resources, game_data definitions, or active research progress.
# Policy rules live in modules/governance/policy_rules.gd and are loaded only through policy_api.gd.
class_name TownPolicy
extends "res://modules/governance/policy_api.gd"
