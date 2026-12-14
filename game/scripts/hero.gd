extends Node2D

@export var move_speed: float = 112.0
@export var max_hp: float = 220.0
@export var attack_damage: float = 24.0
@export var attack_interval: float = 0.64

var hp: float = 220.0
var damage_reduction: float = 0.12
var armor_pen: float = 0.0
var cleave_radius: float = 0.0
var regen_bonus: float = 0.0
var base_tint: Color = Color.WHITE

var home_pos: Vector2 = Vector2.ZERO
var patrol_pos: Vector2 = Vector2.ZERO
var patrol_wait: float = 0.0
var attack_timer: float = 0.0
var target_enemy: Node2D = null
var controller: Node = null
var is_downed: bool = false
var _hit_flash_timer: float = 0.0
var _whirlwind_fx_timer: float = 0.0
var _anim_time: float = 0.0

@onready var sprite: Sprite2D = $Sprite2D
@onready var hp_bar_bg: ColorRect = $HpBg
@onready var hp_bar_fill: ColorRect = $HpBg/HpFill
@onready var name_label: Label = $NameLabel


func setup(p_controller: Node, start_pos: Vector2) -> void:
	controller = p_controller
	home_pos = start_pos
	position = start_pos + Vector2(36.0, 22.0)
	patrol_pos = position

	var tex: Texture2D = load("res://assets/sprites/unit_hero.png")
	if sprite != null and tex != null:
		sprite.texture = tex
		var s := 54.0 / maxf(1.0, float(tex.get_height()))
		sprite.scale = Vector2(s, s)
		sprite.offset = Vector2(0.0, -tex.get_height() * 0.18)

	if name_label != null:
		name_label.add_theme_font_size_override("font_size", 11)
		name_label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.56))
		name_label.add_theme_color_override("font_outline_color", Color(0.08, 0.04, 0.02, 0.95))
		name_label.add_theme_constant_override("outline_size", 3)

	refresh_stats(true)


func refresh_stats(full_heal: bool = false) -> void:
	if controller == null:
		return
	var st: Dictionary = controller.get_hero_stats()
	var old_max := maxf(1.0, max_hp)
	max_hp = float(st["max_hp"])
	attack_damage = float(st["attack_damage"])
	move_speed = float(st["move_speed"])
	attack_interval = float(st["attack_interval"])
	damage_reduction = float(st["damage_reduction"])
	armor_pen = float(st["armor_pen"])
	cleave_radius = float(st["cleave_radius"])
	regen_bonus = float(st["regen_bonus"])
	base_tint = st["tint"]

	if full_heal:
		hp = max_hp
	else:
		var ratio := clampf(hp / old_max, 0.0, 1.0)
		hp = clampf(ratio * max_hp + maxf(0.0, max_hp - old_max) * 0.5, 1.0, max_hp)

	if name_label != null:
		name_label.text = "Lv.%d %s" % [int(controller.hero_level), GameData.HERO_NAME]
	if sprite != null and _hit_flash_timer <= 0.0:
		sprite.modulate = base_tint
	_update_hp_bar()
	queue_redraw()


func contains_world_point(wpos: Vector2) -> bool:
	if is_downed or not visible:
		return false
	return position.distance_to(wpos) <= 28.0


func heal(amount: float) -> void:
	if is_downed:
		return
	hp = minf(max_hp, hp + amount)
	_update_hp_bar()


func revive_at(pos: Vector2) -> void:
	is_downed = false
	visible = true
	position = pos
	patrol_pos = pos
	target_enemy = null
	refresh_stats(true)


func trigger_whirlwind_visual() -> void:
	_whirlwind_fx_timer = 0.45
	if sprite != null:
		var tw := create_tween()
		tw.tween_property(sprite, "rotation", TAU, 0.34)
		tw.tween_callback(func() -> void:
			if sprite != null:
				sprite.rotation = 0.0
		)


func take_damage(amount: float, _cause: String = "") -> void:
	if is_downed:
		return
	var eff := amount * (1.0 - clampf(damage_reduction, 0.0, 0.65))
	hp -= eff
	_update_hp_bar()
	_hit_flash_timer = 0.14
	if sprite != null:
		sprite.modulate = Color(1.6, 0.5, 0.45, 1.0)
	if hp <= 0.0:
		hp = 0.0
		is_downed = true
		visible = false
		target_enemy = null
		if controller != null:
			controller.on_hero_downed(self)


func _update_hp_bar() -> void:
	if hp_bar_bg == null or hp_bar_fill == null:
		return
	var ratio := clampf(hp / maxf(1.0, max_hp), 0.0, 1.0)
	hp_bar_bg.visible = not is_downed
	hp_bar_fill.size.x = hp_bar_bg.size.x * ratio
	if ratio > 0.5:
		hp_bar_fill.color = Color(0.98, 0.82, 0.24)
	elif ratio > 0.25:
		hp_bar_fill.color = Color(1.0, 0.58, 0.18)
	else:
		hp_bar_fill.color = Color(0.96, 0.28, 0.22)


func _draw() -> void:
	if is_downed or controller == null:
		return
	var w_tier: int = int(controller.hero_weapon_tier)
	var a_tier: int = int(controller.hero_armor_tier)
	var gear_tier := maxi(w_tier, a_tier)

	# Subtle hero command ring under feet
	var ring_col := Color(0.98, 0.84, 0.32, 0.55)
	if gear_tier >= 3:
		ring_col = Color(1.0, 0.92, 0.46, 0.82)
	elif gear_tier == 2:
		ring_col = Color(0.45, 0.88, 1.0, 0.72)
	elif gear_tier == 1:
		ring_col = Color(0.76, 0.90, 1.0, 0.62)

	var pulse := 1.0 + sin(_anim_time * 4.0) * 0.08
	draw_arc(Vector2(0.0, 10.0), 17.0 * pulse, 0.0, TAU, 24, ring_col, 2.0)

	# War Cry golden aura ring
	if float(controller.hero_warcry_timer) > 0.0:
		var wc_pulse := 1.0 + sin(_anim_time * 9.0) * 0.14
		draw_arc(Vector2(0.0, 8.0), 25.0 * wc_pulse, 0.0, TAU, 28, Color(1.0, 0.86, 0.28, 0.78), 2.8)
		draw_circle(Vector2(0.0, 8.0), 22.0 * wc_pulse, Color(1.0, 0.86, 0.28, 0.12))

	# Whirlwind slash arc
	if _whirlwind_fx_timer > 0.0:
		var alpha := clampf(_whirlwind_fx_timer / 0.45, 0.0, 1.0)
		var r := 46.0 + (1.0 - alpha) * 90.0
		draw_arc(Vector2(0.0, -4.0), r, _anim_time * 14.0, _anim_time * 14.0 + PI * 1.4, 24, Color(0.55, 0.96, 1.0, alpha * 0.9), 5.0)
		draw_arc(Vector2(0.0, -4.0), r * 0.78, _anim_time * 14.0 + PI, _anim_time * 14.0 + PI * 2.4, 20, Color(1.0, 0.94, 0.55, alpha * 0.85), 3.5)


func _process(delta: float) -> void:
	if controller == null or is_downed:
		return
	var dt: float = delta * controller.time_scale
	if dt <= 0.0:
		return
	_anim_time += dt

	if _hit_flash_timer > 0.0:
		_hit_flash_timer -= dt
		if _hit_flash_timer <= 0.0 and sprite != null:
			sprite.modulate = base_tint
	if _whirlwind_fx_timer > 0.0:
		_whirlwind_fx_timer = maxf(0.0, _whirlwind_fx_timer - dt)
		queue_redraw()
	elif fmod(_anim_time, 0.08) < dt:
		queue_redraw()

	# Keep home_pos anchored near Barracks if built, else Town Center (O(barracks_count))
	if controller.has_building_type("barracks"):
		home_pos = controller.get_nearest_building_pos("barracks", controller.get_town_center_pos())
	else:
		home_pos = controller.get_town_center_pos()

	# Validate enemy target
	if target_enemy != null and (not is_instance_valid(target_enemy) or target_enemy.is_queued_for_deletion()):
		target_enemy = null

	# Hero engages threats across a wide defensive radius
	if target_enemy == null and not controller.enemies.is_empty():
		target_enemy = controller.find_priority_enemy(position, 440.0, 2)
		if target_enemy == null:
			target_enemy = controller.find_nearest_enemy(home_pos, 480.0)

	var warcry_mult: float = 1.35 if float(controller.hero_warcry_timer) > 0.0 else 1.0
	var road_mult: float = controller.get_road_speed_mult(position)

	if target_enemy != null:
		var dir := target_enemy.position - position
		var dist := dir.length()
		if dist > 34.0:
			position += (dir / dist) * move_speed * road_mult * (1.15 if warcry_mult > 1.0 else 1.0) * dt
			if sprite != null:
				sprite.flip_h = dir.x < 0.0
				sprite.position.y = -absf(sin(Time.get_ticks_msec() * 0.017)) * 4.0
		else:
			if sprite != null:
				sprite.flip_h = dir.x < 0.0
				sprite.position.y = 0.0
			attack_timer += dt * warcry_mult
			if attack_timer >= attack_interval:
				attack_timer = 0.0
				var dmg := attack_damage * warcry_mult
				var dmg_type := "pierce" if armor_pen >= 0.99 else "hero"
				if target_enemy.has_method("take_damage"):
					target_enemy.take_damage(dmg, dmg_type, armor_pen)
				# Tier 2 / Tier 3 weapon cleave splash
				if cleave_radius > 0.0:
					for e in controller.enemies.duplicate():
						if is_instance_valid(e) and not e.is_queued_for_deletion() and e != target_enemy:
							if e.position.distance_to(target_enemy.position) <= cleave_radius:
								if e.has_method("take_damage"):
									e.take_damage(dmg * 0.55, dmg_type, armor_pen)
					controller._spawn_blast_fx(target_enemy.position, cleave_radius, Color(0.75, 0.95, 1.0, 0.72), 0.22)
				if sprite != null:
					var tw := create_tween()
					tw.tween_property(sprite, "position:x", (1.0 if not sprite.flip_h else -1.0) * 7.5, 0.07)
					tw.tween_property(sprite, "position:x", 0.0, 0.11)
	else:
		# Out of combat: regenerate HP & patrol town perimeter
		if hp < max_hp:
			hp = minf(max_hp, hp + (10.0 + regen_bonus) * dt)
			_update_hp_bar()
		var pdir := patrol_pos - position
		var pdist := pdir.length()
		if pdist > 12.0:
			position += (pdir / pdist) * (move_speed * 0.65 * road_mult) * dt
			if sprite != null:
				sprite.flip_h = pdir.x < 0.0
				sprite.position.y = -absf(sin(Time.get_ticks_msec() * 0.012)) * 2.5
		else:
			if sprite != null:
				sprite.position.y = 0.0
			patrol_wait -= dt
			if patrol_wait <= 0.0:
				patrol_wait = randf_range(2.0, 4.0)
				var ang := randf() * TAU
				patrol_pos = home_pos + Vector2(cos(ang), sin(ang)) * randf_range(40.0, 125.0)
