extends Node2D

@export var move_speed: float = 96.0
@export var max_hp: float = 120.0
@export var attack_damage: float = 16.0

var hp: float = 120.0
var home_pos: Vector2 = Vector2.ZERO
var home_building_id: int = -1
var barracks_level_cached: int = 1
var damage_reduction: float = 0.10
var base_tint: Color = Color.WHITE
var patrol_pos: Vector2 = Vector2.ZERO
var patrol_wait: float = 0.0
var attack_timer: float = 0.0
var target_enemy: Node2D = null
var controller: Node = null
var is_dead: bool = false
var _sim_accum: float = 0.0

@onready var sprite: Sprite2D = $Sprite2D
@onready var hp_bar_bg: ColorRect = $HpBg
@onready var hp_bar_fill: ColorRect = $HpBg/HpFill


func setup(p_controller: Node, barracks_id: int, barracks_pos: Vector2, barracks_level: int = 1) -> void:
	controller = p_controller
	home_building_id = barracks_id
	barracks_level_cached = barracks_level
	home_pos = barracks_pos
	position = barracks_pos + Vector2(randf_range(-28, 28), randf_range(-24, 24))
	patrol_pos = position
	_sim_accum = randf_range(0.0, 0.05)

	var tex: Texture2D = load("res://assets/sprites/unit_guard.png")
	if sprite != null and tex != null:
		sprite.texture = tex
		var s := 48.0 / maxf(1.0, float(tex.get_height()))
		sprite.scale = Vector2(s, s)
		sprite.offset = Vector2(0, -tex.get_height() * 0.16)

	refresh_progression_stats(true)


func refresh_progression_stats(full_heal: bool = false) -> void:
	if controller == null:
		return
	var old_max := maxf(1.0, max_hp)
	var st: Dictionary = controller.get_guard_stats(barracks_level_cached)
	max_hp = float(st["max_hp"])
	attack_damage = float(st["attack_damage"])
	move_speed = float(st["move_speed"])
	damage_reduction = float(st["damage_reduction"])
	base_tint = st["tint"]

	if full_heal:
		hp = max_hp
	else:
		var ratio := clampf(hp / old_max, 0.0, 1.0)
		hp = clampf(ratio * max_hp + maxf(0.0, max_hp - old_max) * 0.5, 1.0, max_hp)

	if sprite != null:
		sprite.modulate = base_tint
	_update_hp_bar()
	queue_redraw()


func heal(amount: float) -> void:
	if is_dead:
		return
	hp = minf(max_hp, hp + amount)
	_update_hp_bar()


func take_damage(amount: float, _cause: String = "") -> void:
	if is_dead:
		return
	var tools_bonus := 0.12 if (controller != null and int(controller.resources.get("tools", 0)) > 0) else 0.0
	var total_dr := clampf(damage_reduction + tools_bonus, 0.0, 0.62)
	hp -= amount * (1.0 - total_dr)
	_update_hp_bar()
	if sprite != null:
		var tw := create_tween()
		sprite.modulate = Color(1.5, 0.5, 0.5, 1.0)
		tw.tween_property(sprite, "modulate", base_tint, 0.14)
	if hp <= 0.0:
		is_dead = true
		if controller != null:
			controller.on_guard_fallen(self)
		queue_free()


func _update_hp_bar() -> void:
	if hp_bar_bg == null or hp_bar_fill == null:
		return
	var ratio := clampf(hp / maxf(1.0, max_hp), 0.0, 1.0)
	hp_bar_bg.visible = ratio < 0.98
	hp_bar_fill.size.x = hp_bar_bg.size.x * ratio
	hp_bar_fill.color = Color(0.32, 0.78, 1.0) if ratio > 0.45 else Color(0.95, 0.42, 0.25)


func _draw() -> void:
	if is_dead or controller == null:
		return
	var gtier: int = int(controller.guard_gear_tier)
	if gtier > 0:
		var ring_col := Color(0.70, 0.88, 1.0, 0.48)
		if gtier == 2:
			ring_col = Color(0.45, 0.85, 1.0, 0.65)
		elif gtier >= 3:
			ring_col = Color(1.0, 0.88, 0.38, 0.78)
		draw_arc(Vector2(0.0, 9.0), 13.5, 0.0, TAU, 18, ring_col, 1.8)
	if float(controller.hero_warcry_timer) > 0.0:
		draw_arc(Vector2(0.0, 8.0), 18.0, 0.0, TAU, 18, Color(1.0, 0.86, 0.28, 0.72), 2.0)


func _process(delta: float) -> void:
	if controller == null or is_dead:
		return
	var dt: float = delta * controller.time_scale
	if dt <= 0.0:
		return
	_sim_accum += dt
	var interval := 0.1
	if not controller.is_near_camera(position):
		interval = 0.3
	if _sim_accum < interval:
		return
	dt = _sim_accum
	_sim_accum = 0.0

	# Keep home_pos synced if barracks still exists
	if home_building_id != -1:
		var hb: Dictionary = controller.get_building_by_id(home_building_id)
		if not hb.is_empty():
			home_pos = hb["world_pos"]
			var blv := int(hb.get("level", 1))
			if blv != barracks_level_cached:
				barracks_level_cached = blv
				refresh_progression_stats(false)

	if float(controller.hero_warcry_timer) > 0.0 and (Engine.get_process_frames() % 4 == 0):
		queue_redraw()

	# Validate current enemy target
	if target_enemy != null and (not is_instance_valid(target_enemy) or target_enemy.is_queued_for_deletion()):
		target_enemy = null

	# Acquire nearest enemy within 360px of guard or home barracks
	if target_enemy == null and not controller.enemies.is_empty():
		target_enemy = controller.find_priority_enemy(position, 360.0, 2)
		if target_enemy == null:
			target_enemy = controller.find_nearest_enemy(home_pos, 380.0)

	var warcry_mult: float = 1.35 if float(controller.hero_warcry_timer) > 0.0 else 1.0
	var road_mult: float = controller.get_road_speed_mult(position)

	if target_enemy != null:
		var dir := target_enemy.position - position
		var dist := dir.length()
		if dist > 30.0:
			var step := minf(dist - 30.0, move_speed * road_mult * (1.12 if warcry_mult > 1.0 else 1.0) * dt)
			position += (dir / dist) * step
			if sprite != null:
				sprite.flip_h = dir.x < 0.0
				sprite.position.y = -absf(sin(Time.get_ticks_msec() * 0.016)) * 3.5
		else:
			attack_timer += dt * warcry_mult
			if attack_timer >= 0.72:
				attack_timer -= 0.72
				var dmg := attack_damage * warcry_mult
				if int(controller.resources.get("tools", 0)) > 0:
					dmg *= 1.30
				if target_enemy.has_method("take_damage"):
					target_enemy.take_damage(dmg, "pierce")
				if sprite != null:
					var tw := create_tween()
					tw.tween_property(sprite, "position:x", (1.0 if not sprite.flip_h else -1.0) * 6.0, 0.07)
					tw.tween_property(sprite, "position:x", 0.0, 0.1)
	else:
		# Out of combat: regenerate HP near barracks and patrol perimeter
		if hp < max_hp:
			hp = minf(max_hp, hp + 7.5 * dt)
			_update_hp_bar()
		var pdir := patrol_pos - position
		var pdist := pdir.length()
		if pdist > 10.0:
			position += (pdir / pdist) * (move_speed * 0.65 * road_mult) * dt
			if sprite != null:
				sprite.flip_h = pdir.x < 0.0
				sprite.position.y = -absf(sin(Time.get_ticks_msec() * 0.011)) * 2.5
		else:
			if sprite != null:
				sprite.position.y = 0.0
			patrol_wait -= dt
			if patrol_wait <= 0.0:
				patrol_wait = randf_range(1.6, 3.2)
				var ang := randf() * TAU
				patrol_pos = home_pos + Vector2(cos(ang), sin(ang)) * randf_range(35.0, 115.0)
