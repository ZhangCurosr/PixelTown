## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: policy. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const Policy = preload("res://modules/governance/policy_api.gd")


# --- Town Specialization Policy & Projects (09-A..09-D) ---

static func _hydrate_policy_from_data(scene: TownScene, data: Dictionary) -> void:
	if not (data.get("extensions") is Dictionary):
		scene.policy_state = TownPolicy.make_default_state()
		return
	var exts: Dictionary = data["extensions"]
	if not (exts.get("policy") is Dictionary):
		scene.policy_state = TownPolicy.make_default_state()
		return
	scene.policy_state = TownPolicy.sanitize_state(exts["policy"] as Dictionary)


## Returns the agriculture policy speed multiplier (1.15 or 1.25) for farms/orchards, else 1.0.
static func get_policy_prod_mult(scene: TownScene, btype: String) -> float:
	if btype != "farm" and btype != "orchard":
		return 1.0
	return TownPolicy.get_route_multiplier(scene.policy_state, "agriculture")


## Returns the active commerce route multiplier (1.0, 1.15, or 1.25).
static func get_policy_commerce_mult(scene: TownScene) -> float:
	return TownPolicy.get_route_multiplier(scene.policy_state, "commerce")


## Returns the active scholarship route multiplier (1.0, 1.15, or 1.25).
static func get_policy_scholarship_mult(scene: TownScene) -> float:
	return TownPolicy.get_route_multiplier(scene.policy_state, "scholarship")


## Computes final rounded caravan order gold with active commerce policy multiplier.
static func get_policy_caravan_gold(scene: TownScene, base_gold: int) -> int:
	return TownPolicy.compute_caravan_gold(base_gold, scene.policy_state)


## Selects or switches the settlement specialization route (first pick free; 10-day cooldown & 40 gold to switch).
static func choose_town_policy(scene: TownScene, route_id: String) -> Dictionary:
	if scene.policy_state.is_empty():
		scene.policy_state = TownPolicy.make_default_state()
	var result := Policy.choose(scene.policy_state, route_id, scene.noble_rank_index,
		scene.total_days_survived, int(scene.resources.get("gold", 0)), scene._consume_resources)
	if result["ok"]:
		_refresh_and_save(scene)
	return result


## Builds the exclusive permanent town project for route_id once (30 wood, 20 stone, 1 blueprint).
static func build_policy_project(scene: TownScene, route_id: String) -> Dictionary:
	if scene.policy_state.is_empty():
		scene.policy_state = TownPolicy.make_default_state()
	var result := Policy.build(scene.policy_state, route_id, scene.resources, scene._consume_resources)
	if result["ok"]:
		_refresh_and_save(scene)
	return result


static func _refresh_and_save(scene: TownScene) -> void:
	scene._refresh_hud()
	if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
		scene.caravan_market_modal.refresh()
	if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
		scene.noble_rank_modal.refresh()
	scene._save_checkpoint()
