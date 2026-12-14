extends Node2D

@export var move_speed: float = 98.0

var controller: Node = null
var home_pos: Vector2 = Vector2.ZERO
var target_pos: Vector2 = Vector2.ZERO
var going_out: bool = true
var cargo_type: String = "wood"
var cargo_amount: int = 4
var wait_timer: float = 0.0

@onready var sprite: Sprite2D = $Sprite2D


func setup(p_controller: Node, workshop_pos: Vector2) -> void:
	controller = p_controller
	home_pos = workshop_pos
	position = workshop_pos + Vector2(randf_range(-20, 20), randf_range(-16, 16))
	var tex: Texture2D = load("res://assets/sprites/pushcart.png")
	if sprite != null and tex != null:
		sprite.texture = tex
		var s := 34.0 / maxf(1.0, float(tex.get_height()))
		sprite.scale = Vector2(s, s)
	_pick_destination()


func _pick_destination() -> void:
	if controller == null:
		return
	var prod: Dictionary = controller.pick_random_production_building()
	if not prod.is_empty():
		target_pos = prod["world_pos"]
		var bdef: Dictionary = GameData.BUILDINGS.get(prod["type"], {})
		cargo_type = str(bdef.get("produce_type", "wood"))
		var lv := int(prod.get("level", 1))
		cargo_amount = 3 + lv
	else:
		target_pos = home_pos + Vector2(randf_range(-130, 130), randf_range(-100, 100))
		cargo_type = "wood"
		cargo_amount = 3
	going_out = true


func _process(delta: float) -> void:
	if controller == null:
		return
	var dt: float = delta * controller.time_scale
	if dt <= 0.0:
		return

	if wait_timer > 0.0:
		wait_timer -= dt
		return

	var dest: Vector2 = target_pos if going_out else home_pos
	var dir := dest - position
	var dist := dir.length()
	if dist > 10.0:
		var road_mult: float = controller.get_road_speed_mult(position)
		position += (dir / dist) * move_speed * road_mult * dt
		if sprite != null:
			sprite.flip_h = dir.x < 0.0
			sprite.position.y = sin(Time.get_ticks_msec() * 0.025) * 1.5
	else:
		wait_timer = 0.65
		if going_out:
			going_out = false
		else:
			controller.add_resource(cargo_type, cargo_amount, position)
			_pick_destination()
