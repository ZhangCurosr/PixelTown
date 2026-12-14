## Godot 4.5+ · res://tests/test_people_e2e.tscn
## Pure simulation rules for building recipes (e.g., windmill wheat -> flour), multipliers,
## seasonal dormancy, and halt diagnostics. Delegates all inventory mutations to InventoryApi.
## A batch only starts when the whole output fits, so a near-full warehouse cannot silently
## discard overflow that was already paid for in inputs.
## No scene, UI, persistence, or Node dependencies.
extends RefCounted

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")

const RECIPES: Dictionary = {
	"windmill": {
		"input_cost": {"food": 3},
		"produce_type": "flour",
		"produce_amount": 3,
		"produce_interval": 6.0,
		"winter_halt": false,
	},
}


## Returns a copy of a built-in pure recipe definition, or empty if managed outside RECIPES.
static func get_recipe(btype: String) -> Dictionary:
	if RECIPES.has(btype):
		return (RECIPES[btype] as Dictionary).duplicate(true)
	return {}


## Computes combined speed multiplier from worker, neighborhood, policy, morale, tech, and extra factors.
static func compute_effective_mult(multipliers: Dictionary) -> float:
	var worker_m: float = float(multipliers.get("worker_mult", 1.0))
	var nb_m: float = float(multipliers.get("neighborhood_mult", 1.0))
	var pol_m: float = float(multipliers.get("policy_mult", 1.0))
	var morale_m: float = float(multipliers.get("morale_mult", 1.0))
	var tech_m: float = float(multipliers.get("tech_mult", 1.0))
	var extra_m: float = float(multipliers.get("extra_speed", 1.0))
	return maxf(0.0, worker_m * nb_m * pol_m * morale_m * tech_m * extra_m)


## Advances one building recipe step; returns updated progress, produced/consumed/overflow dicts, and halt reason.
static func tick_building_recipe(
	b: Dictionary,
	dt: float,
	season_index: int,
	multipliers: Dictionary,
	resources: Dictionary,
	resource_cap: int,
	recipe_override: Dictionary = {}
) -> Dictionary:
	var btype: String = str(b.get("type", ""))
	var recipe: Dictionary = recipe_override if not recipe_override.is_empty() else get_recipe(btype)
	var interval: float = maxf(0.1, float(recipe.get("produce_interval", 6.0)))
	var cur_timer: float = float(b.get("prod_timer", 0.0))

	if bool(b.get("on_fire", false)):
		return {
			"ok": false,
			"timer": cur_timer,
			"progress_ratio": clampf(cur_timer / interval, 0.0, 1.0),
			"effective_mult": 0.0,
			"produced": {},
			"overflow": {},
			"consumed": {},
			"halted_reason": "on_fire",
			"status_note": "起火停工",
			"grant_worker_xp": 0,
		}

	if season_index == 3 and bool(recipe.get("winter_halt", false)):
		return {
			"ok": false,
			"timer": cur_timer,
			"progress_ratio": clampf(cur_timer / interval, 0.0, 1.0),
			"effective_mult": 0.0,
			"produced": {},
			"overflow": {},
			"consumed": {},
			"halted_reason": "dormant_winter",
			"status_note": "休眠冻停",
			"grant_worker_xp": 0,
		}

	var eff_mult: float = compute_effective_mult(multipliers)
	var next_timer: float = cur_timer + maxf(0.0, dt) * eff_mult
	b["prod_timer"] = next_timer

	if next_timer < interval:
		return {
			"ok": true,
			"timer": next_timer,
			"progress_ratio": clampf(next_timer / interval, 0.0, 1.0),
			"effective_mult": eff_mult,
			"produced": {},
			"overflow": {},
			"consumed": {},
			"halted_reason": "",
			"status_note": "加工准备中",
			"grant_worker_xp": 0,
		}

	b["prod_timer"] = 0.0
	var ptype: String = str(recipe.get("produce_type", ""))
	var lv: int = maxi(1, int(b.get("level", 1)))
	var lv_mult: float = 1.0 + float(lv - 1) * 0.55
	var yield_mult: float = float(multipliers.get("yield_mult", 1.0))
	var target_amt: int = maxi(1, int(round(float(recipe.get("produce_amount", 1)) * lv_mult * yield_mult)))

	if not ptype.is_empty() and not InventoryApi.is_uncapped(ptype):
		var space: int = maxi(0, resource_cap - int(resources.get(ptype, 0)))
		if space < target_amt:
			return {
				"ok": false,
				"timer": 0.0,
				"progress_ratio": 0.0,
				"effective_mult": eff_mult,
				"produced": {},
				"overflow": {ptype: target_amt},
				"consumed": {},
				"halted_reason": "warehouse_full",
				"status_note": "仓库已满，暂停产出",
				"grant_worker_xp": 0,
			}

	var icost: Dictionary = recipe.get("input_cost", {})
	var consumed: Dictionary = {}
	if not icost.is_empty():
		var deb: Dictionary = InventoryApi.debit(resources, icost)
		if not bool(deb.get("ok", false)):
			return {
				"ok": false,
				"timer": 0.0,
				"progress_ratio": 0.0,
				"effective_mult": eff_mult,
				"produced": {},
				"overflow": {},
				"consumed": {},
				"halted_reason": "missing_input",
				"status_note": "等待原料",
				"grant_worker_xp": 0,
			}
		consumed = deb.get("debited", {})

	var dep: Dictionary = InventoryApi.deposit(resources, ptype, target_amt, resource_cap)
	var received: int = int(dep.get("received", 0))
	var overflow: int = int(dep.get("remaining", 0))
	var prod_map: Dictionary = {}
	var over_map: Dictionary = {}
	if received > 0:
		prod_map[ptype] = received
	if overflow > 0:
		over_map[ptype] = overflow

	return {
		"ok": received > 0,
		"timer": 0.0,
		"progress_ratio": 0.0,
		"effective_mult": eff_mult,
		"produced": prod_map,
		"overflow": over_map,
		"consumed": consumed,
		"halted_reason": "warehouse_full" if received == 0 else "",
		"status_note": "高效运转中" if received > 0 else "仓库已满，暂停产出",
		"grant_worker_xp": 1 if received > 0 else 0,
	}
