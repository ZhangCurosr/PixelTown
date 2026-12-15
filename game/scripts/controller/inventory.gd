## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: inventory. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const InventoryApi = preload("res://modules/inventory/inventory_api.gd")


static func has_enough_resources(scene: TownScene, cost: Dictionary) -> bool:
	return InventoryApi.has_enough(scene.resources, cost)


static func _consume_resources(scene: TownScene, cost: Dictionary) -> bool:
	return bool(InventoryApi.debit(scene.resources, cost)["ok"])


static func deposit_resource(scene: TownScene, rtype: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> Dictionary:
	var receipt := InventoryApi.deposit(scene.resources, rtype, amount, scene.resource_cap)
	var received: int = int(receipt["received"])
	if received <= 0:
		return receipt
	if world_pos != Vector2.ZERO:
		var col := Color(0.95, 0.85, 0.55)
		match rtype:
			"wood": col = Color(0.85, 0.68, 0.42)
			"stone": col = Color(0.78, 0.82, 0.88)
			"ore": col = Color(0.92, 0.64, 0.36)
			"iron": col = Color(0.76, 0.88, 1.0)
			"tools": col = Color(0.65, 0.92, 1.0)
			"food": col = Color(0.95, 0.72, 0.42)
			"flour": col = Color(0.98, 0.95, 0.86)
			"ration": col = Color(1.0, 0.84, 0.42)
			"water": col = Color(0.42, 0.85, 1.0)
			"gold": col = Color(1.0, 0.90, 0.25)
			"blueprint": col = Color(0.45, 1.0, 0.92)
			"wool": col = Color(0.96, 0.95, 0.90)
			"cloth": col = Color(0.68, 0.86, 1.0)
			"clothes": col = Color(1.0, 0.62, 0.58)
			"fruit": col = Color(0.86, 0.56, 1.0)
			"ale": col = Color(1.0, 0.80, 0.34)
		scene._spawn_floating_text("+%d %s" % [received, GameData.get_resource_name(rtype)], world_pos + Vector2(0, -18), col)
	SfxManager.play_sfx("resource", 0.1, -5.0)
	return receipt


static func add_resource(scene: TownScene, rtype: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void:
	deposit_resource(scene, rtype, amount, world_pos)


static func adjust_morale(scene: TownScene, delta_val: float) -> void:
	scene.morale = clampf(scene.morale + delta_val, 0.0, 100.0)
