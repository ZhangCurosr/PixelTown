extends Node2D

@export var species: String = "boar"
@export var move_speed: float = 56.0
@export var max_hp: float = 52.0
@export var attack_damage: float = 10.0

var hp: float = 52.0
var armor: float = 0.0 # Physical arrow damage reduction (0..0.5)
var attack_timer: float = 0.0
var attack_cooldown: float = 1.15
var attack_range: float = 36.0
var controller: Node = null
var prefers_villagers: bool = false
var is_ranged_siege: bool = false
var is_elite: bool = false
var ignite_chance: float = 0.0
var slow_timer: float = 0.0
var slow_factor: float = 1.0 # 1.0 = normal speed, 0.48 = slowed
var stun_timer: float = 0.0

var _use_sheet: bool = false
var _walk_start: int = 0
var _walk_end: int = 0
var _walk_fps: float = 10.0
var _anim_timer: float = 0.0
var _anim_frame: int = 0
var _base_scale: Vector2 = Vector2.ONE
var _base_tint: Color = Color.WHITE
var _hit_flash_timer: float = 0.0
var _target_h: float = 38.0
var _sim_accum: float = 0.0

@onready var sprite: Sprite2D = $Sprite2D
@onready var shadow: ColorRect = $Shadow
@onready var hp_bar_bg: ColorRect = $HpBg
@onready var hp_bar_fill: ColorRect = $HpBg/HpFill


func setup(p_controller: Node, p_species: String, start_pos: Vector2, hp_scale: float = 1.0, dmg_scale: float = -1.0, p_elite: bool = false) -> void:
	controller = p_controller
	species = p_species
	position = start_pos
	is_elite = p_elite
	_sim_accum = randf_range(0.0, 0.05)

	var eff_dmg_scale := hp_scale if dmg_scale < 0.0 else dmg_scale
	var edef: Dictionary = GameData.ENEMY_DEFS.get(species, GameData.ENEMY_DEFS["boar"])

	max_hp = float(edef.get("hp", 52.0)) * hp_scale
	move_speed = float(edef.get("speed", 56.0))
	attack_damage = float(edef.get("damage", 10.0)) * eff_dmg_scale
	armor = float(edef.get("armor", 0.0))
	attack_range = float(edef.get("attack_range", 36.0))
	attack_cooldown = float(edef.get("attack_cooldown", 1.15))
	prefers_villagers = bool(edef.get("prefers_villagers", false))
	is_ranged_siege = bool(edef.get("is_ranged_siege", false))
	ignite_chance = float(edef.get("ignite_chance", 0.0))

	if is_elite:
		max_hp *= 1.38
		attack_damage *= 1.15
		move_speed *= 1.05
		armor = minf(0.48, armor + 0.08)

	_target_h = float(edef.get("target_h", 38.0)) * (1.16 if is_elite else 1.0)
	_base_tint = Color(1.08, 0.96, 0.82, 1.0) if is_elite else Color.WHITE

	_setup_sprite(edef)

	# Position HP bar cleanly above the creature's head
	if hp_bar_bg != null:
		var bar_w := 42.0 if is_elite else 34.0
		hp_bar_bg.size = Vector2(bar_w, 5.0 if is_elite else 4.0)
		hp_bar_bg.position = Vector2(-bar_w * 0.5, -_target_h - 10.0)
		if hp_bar_fill != null:
			hp_bar_fill.size = hp_bar_bg.size
			if is_elite:
				hp_bar_fill.color = Color(1.0, 0.78, 0.22, 1.0)
			elif armor > 0.2:
				hp_bar_fill.color = Color(0.76, 0.48, 1.0, 1.0)
			else:
				hp_bar_fill.color = Color(0.96, 0.28, 0.24, 1.0)

	if shadow != null:
		var sw := clampf(_target_h * 0.82, 24.0, 44.0)
		shadow.size = Vector2(sw, 7.0)
		shadow.position = Vector2(-sw * 0.5, -3.0)

	hp = max_hp
	_update_hp_bar()


func _setup_sprite(edef: Dictionary) -> void:
	if sprite == null:
		return
	var sheet_path: String = str(edef.get("walk_sheet", ""))
	var sheet_tex: Texture2D = load(sheet_path) if not sheet_path.is_empty() else null
	if sheet_tex != null:
		_use_sheet = true
		sprite.texture = sheet_tex
		sprite.hframes = int(edef.get("sheet_cols", 5))
		sprite.vframes = int(edef.get("sheet_rows", 5))
		_walk_start = int(edef.get("walk_start", 2))
		_walk_end = int(edef.get("walk_end", 18))
		_walk_fps = float(edef.get("walk_fps", 10.0))
		_anim_frame = _walk_start + (randi() % maxi(1, _walk_end - _walk_start))
		sprite.frame = _anim_frame
		var opaque_h: float = maxf(1.0, float(edef.get("opaque_h", 200.0)))
		var cell_h: float = float(edef.get("cell_h", 300.0))
		var s := _target_h / opaque_h
		_base_scale = Vector2(s, s)
		sprite.scale = _base_scale
		# Bottom-center anchor: feet sit right at y=0 (shadow)
		sprite.offset = Vector2(0.0, -cell_h * 0.5)
	else:
		_use_sheet = false
		var tex: Texture2D = load(str(edef.get("sprite", "res://assets/sprites/wildlife_boar.png")))
		if tex != null:
			sprite.texture = tex
			sprite.hframes = 1
			sprite.vframes = 1
			sprite.frame = 0
			var s := _target_h / maxf(1.0, float(tex.get_height()))
			_base_scale = Vector2(s, s)
			sprite.scale = _base_scale
			sprite.offset = Vector2(0.0, -float(tex.get_height()) * 0.5)
	sprite.modulate = _base_tint


func apply_slow(duration: float, factor: float = 0.48) -> void:
	slow_timer = maxf(slow_timer, duration)
	slow_factor = minf(slow_factor, factor)


func apply_stun(duration: float, knockback_vec: Vector2 = Vector2.ZERO) -> void:
	stun_timer = maxf(stun_timer, duration)
	if knockback_vec.length_squared() > 0.01:
		position += knockback_vec
	_hit_flash_timer = maxf(_hit_flash_timer, 0.18)


func take_damage(amount: float, dmg_type: String = "normal", armor_pen: float = 0.0) -> void:
	var final_dmg := amount
	if dmg_type == "arrow" and armor > 0.0:
		var eff_armor := armor
		if controller != null and controller.has_method("has_tech") and controller.has_tech("tech_piercing_arrows"):
			eff_armor *= 0.5
		final_dmg *= (1.0 - eff_armor)
	elif dmg_type == "hero" and armor > 0.0:
		var eff_armor := armor * (1.0 - clampf(armor_pen, 0.0, 1.0))
		final_dmg *= (1.0 - eff_armor)
	if slow_timer > 0.0 and controller != null and controller.has_method("has_tech") and controller.has_tech("tech_frost_spread"):
		final_dmg *= 1.20
	hp -= final_dmg
	_update_hp_bar()
	_hit_flash_timer = 0.14
	if sprite != null:
		sprite.modulate = Color(1.65, 0.52, 0.48, 1.0)
	if hp <= 0.0:
		if controller != null:
			controller.on_enemy_defeated(self)
		queue_free()


func _update_hp_bar() -> void:
	if hp_bar_fill == null or hp_bar_bg == null:
		return
	var ratio := clampf(hp / maxf(1.0, max_hp), 0.0, 1.0)
	hp_bar_fill.size.x = hp_bar_bg.size.x * ratio


var _retarget_timer: float = 0.0
var _cached_target_unit: Node2D = null
var _cached_target_bld_id: int = -1


func _process(delta: float) -> void:
	if controller == null:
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

	if slow_timer > 0.0:
		slow_timer -= dt
		if slow_timer <= 0.0:
			slow_factor = 1.0

	if stun_timer > 0.0:
		stun_timer = maxf(0.0, stun_timer - dt)

	if _hit_flash_timer > 0.0:
		_hit_flash_timer -= dt
	if sprite != null and _hit_flash_timer <= 0.0:
		if stun_timer > 0.0:
			sprite.modulate = Color(1.35, 1.22, 0.58, 1.0)
		elif slow_timer > 0.0:
			sprite.modulate = Color(0.55, 0.88, 1.35, 1.0)
		else:
			sprite.modulate = _base_tint

	if stun_timer > 0.0:
		return

	var eff_dt := dt * slow_factor

	# Validate cached target; retarget on staggered 0.25s cadence
	if _cached_target_unit != null and (not is_instance_valid(_cached_target_unit) or _cached_target_unit.is_queued_for_deletion() or not _cached_target_unit.visible or _cached_target_unit.get("is_hiding") == true):
		_cached_target_unit = null
	if _cached_target_bld_id != -1 and not controller.buildings.has(_cached_target_bld_id):
		_cached_target_bld_id = -1

	_retarget_timer -= dt
	if _retarget_timer <= 0.0 or (_cached_target_unit == null and _cached_target_bld_id == -1):
		_retarget_timer = randf_range(0.22, 0.34)
		_cached_target_unit = null
		if not is_ranged_siege:
			_cached_target_unit = controller.find_nearest_guard(position, 92.0)
			if _cached_target_unit == null:
				if prefers_villagers:
					_cached_target_unit = controller.find_nearest_villager(position, 210.0)
				else:
					_cached_target_unit = controller.find_nearest_villager(position, 62.0)
		else:
			_cached_target_unit = controller.find_nearest_guard(position, 44.0)
		if _cached_target_unit == null:
			var target_bld: Dictionary = controller.find_nearest_building(position, is_ranged_siege)
			_cached_target_bld_id = int(target_bld["id"]) if not target_bld.is_empty() else -1

	var target_unit: Node2D = _cached_target_unit
	var dest: Vector2 = controller.get_town_center_pos()
	var bld_id: int = -1

	if target_unit != null:
		dest = target_unit.position
	elif _cached_target_bld_id != -1 and controller.buildings.has(_cached_target_bld_id):
		dest = controller.buildings[_cached_target_bld_id]["world_pos"]
		bld_id = _cached_target_bld_id

	var dir := dest - position
	var dist := dir.length()
	var cur_range := 30.0 if target_unit != null else attack_range
	if dist > cur_range:
		var step := minf(dist - cur_range, move_speed * eff_dt)
		position += (dir / dist) * step
		if sprite != null:
			sprite.flip_h = dir.x < 0.0
			if _use_sheet:
				_anim_timer += eff_dt * _walk_fps
				if _anim_timer >= 1.0:
					var steps := int(_anim_timer)
					_anim_timer -= float(steps)
					var span := maxi(1, _walk_end - _walk_start + 1)
					_anim_frame = _walk_start + ((_anim_frame - _walk_start + steps) % span)
					sprite.frame = _anim_frame
			else:
				sprite.position.y = -absf(sin(Time.get_ticks_msec() * 0.014)) * 3.5
	else:
		if sprite != null:
			sprite.flip_h = dir.x < 0.0
			if _use_sheet:
				# Gentle idle breathing cycle on first few frames while winding up attack
				_anim_timer += eff_dt * 4.5
				if _anim_timer >= 1.0:
					_anim_timer -= 1.0
					_anim_frame = _walk_start + ((_anim_frame - _walk_start + 1) % 3)
					sprite.frame = _anim_frame
		attack_timer += eff_dt
		if attack_timer >= attack_cooldown:
			attack_timer -= attack_cooldown
			if target_unit != null and is_instance_valid(target_unit) and target_unit.has_method("take_damage"):
				target_unit.take_damage(attack_damage, "被荒野敌袭重伤")
			elif bld_id != -1:
				if is_ranged_siege:
					controller.fire_enemy_siege_bomb(position + Vector2(0, -_target_h * 0.72), bld_id, attack_damage, ignite_chance)
				else:
					controller.damage_building(bld_id, attack_damage)
					if ignite_chance > 0.0 and randf() < ignite_chance:
						controller.ignite_building(bld_id)
			if sprite != null:
				var lunge_dir := 1.0 if not sprite.flip_h else -1.0
				var tw := create_tween()
				tw.set_parallel(true)
				tw.tween_property(sprite, "position:x", lunge_dir * 7.0, 0.08)
				tw.tween_property(sprite, "scale", Vector2(_base_scale.x * 1.12, _base_scale.y * 0.90), 0.08)
				tw.chain().set_parallel(true)
				tw.tween_property(sprite, "position:x", 0.0, 0.12)
				tw.tween_property(sprite, "scale", _base_scale, 0.12)
