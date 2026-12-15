# Usage: animal.setup(controller, "cat", start_cell, home_cell)
# Runtime: Godot 4.8 GDScript (relies on SurfaceRules, HaulRoute, and controller grid/villager queries).
# Does: Simulates peaceful town cats (home wandering, bridge crossing, companion following) and river ducks (water-only swimming, idle/move sprites).
# Does not: Join combat arrays, affect population or taxes, or advance movement while game time_scale is 0.
class_name TownAnimal
extends Node2D

const CAT_SPEED: float = 52.0
const CAT_FOLLOW_SPEED: float = 84.0
const DUCK_SPEED: float = 28.0
const CAT_HEIGHT_PX: float = 26.0
const DUCK_HEIGHT_PX: float = 22.0
const COMPANION_STOP_RADIUS: float = 76.0 # ~1.58 tiles (within 1-2 tiles)
const COMPANION_MIN_RADIUS: float = 48.0 # exactly 1 tile at 48 px; never stop inside one tile
const HOME_RADIUS_TILES: float = 3.0 # 144 px at 48 px/tile; excludes diagonal (3,1) = sqrt(10)
const UNREACHABLE_CELL := Vector2i(999999, 999999)

var controller: Node = null
var species: String = "cat" # "cat" or "duck"
var home_cell: Vector2i = Vector2i.ZERO
var pet_name: String = ""
var adopted: bool = false
var companion_rid: int = 0

var wait_timer: float = 0.0
var path_cells: Array[Vector2i] = []
var path_index: int = 0
var is_moving: bool = false
var _facing_left: bool = false
var _anim_timer: float = 0.0
var _anim_frame: int = 0
var _blocked_surf_ver: int = -1
var _blocked_retry_timer: float = 0.0
var _rng := RandomNumberGenerator.new()

var _tex_idle: Texture2D = null
var _tex_move: Texture2D = null

@onready var sprite: Sprite2D = $Sprite2D
@onready var shadow: ColorRect = $Shadow
@onready var name_label: Label = $NameLabel


## Initializes the animal sprite, initial position, home cell, and random timer seed.
func setup(p_controller: Node, p_species: String, start_cell: Vector2i, p_home_cell: Vector2i) -> void:
	controller = p_controller
	species = p_species
	home_cell = p_home_cell
	position = controller._cell_to_world(start_cell)
	_rng.seed = hash(Vector3i(start_cell.x, start_cell.y, 7919 if species == "cat" else 3571))
	wait_timer = _rng.randf_range(0.5, 2.0)

	if species == "cat":
		_tex_idle = load("res://assets/sprites/pet_cat_idle.png")
		_tex_move = load("res://assets/sprites/pet_cat_walk.png")
		if shadow != null:
			shadow.color = Color(0, 0, 0, 0.30)
	else:
		_tex_idle = load("res://assets/sprites/pet_duck_idle.png")
		_tex_move = load("res://assets/sprites/pet_duck_move.png")
		if shadow != null:
			shadow.color = Color(0.06, 0.24, 0.36, 0.28)
			shadow.size = Vector2(14, 5)
			shadow.position = Vector2(-7, -2)

	_apply_frame_texture(_tex_idle)
	refresh_label()


## Updates the visible pure-text nameplate below the animal.
func refresh_label() -> void:
	if name_label == null:
		return
	if species == "cat" and not pet_name.is_empty():
		name_label.text = pet_name
		name_label.visible = true
	else:
		name_label.text = ""
		name_label.visible = false


## Returns true if world coordinate wpos hits the cat clickable bounds.
func contains_world_point(wpos: Vector2) -> bool:
	return wpos.distance_to(position + Vector2(0.0, -10.0)) <= 24.0


## Advances animal movement and sprite animation using simulation delta (paused when sim_dt <= 0).
func tick_animal(sim_dt: float) -> void:
	if controller == null or sim_dt <= 0.0:
		return
	if species == "duck":
		_tick_duck(sim_dt)
	else:
		_tick_cat(sim_dt)
	_update_sprite_animation(sim_dt)


func _apply_frame_texture(tex: Texture2D) -> void:
	if sprite == null or tex == null:
		return
	sprite.texture = tex
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var th: float = CAT_HEIGHT_PX if species == "cat" else DUCK_HEIGHT_PX
	var h: float = maxf(1.0, float(tex.get_height()))
	var s: float = th / h
	sprite.scale = Vector2(s, s)
	# Keep animal feet resting cleanly at node origin for accurate entities Y-sorting
	sprite.offset = Vector2(0.0, -h * 0.46)
	sprite.flip_h = _facing_left


func _update_sprite_animation(sim_dt: float) -> void:
	if is_moving:
		_anim_timer += sim_dt
		if _anim_timer >= 0.22:
			_anim_timer -= 0.22
			_anim_frame = 1 - _anim_frame
		_apply_frame_texture(_tex_move if _anim_frame == 1 else _tex_idle)
	else:
		_anim_timer = 0.0
		_anim_frame = 0
		_apply_frame_texture(_tex_idle)


func _tick_duck(sim_dt: float) -> void:
	if _blocked_retry_timer > 0.0:
		_blocked_retry_timer -= sim_dt
	if path_index < path_cells.size():
		var target_cell: Vector2i = path_cells[path_index]
		if not _is_valid_duck_cell(target_cell):
			path_cells.clear()
			path_index = 0
			is_moving = false
			return
		var target_pos: Vector2 = controller._cell_to_world(target_cell)
		var delta_v: Vector2 = target_pos - position
		var dist: float = delta_v.length()
		if dist <= 1.5:
			position = target_pos
			path_index += 1
			if path_index >= path_cells.size():
				is_moving = false
				wait_timer = _rng.randf_range(2.5, 4.8)
			return
		if absf(delta_v.x) > 1.0:
			_facing_left = delta_v.x < 0.0
		is_moving = true
		position += (delta_v / dist) * minf(dist, DUCK_SPEED * sim_dt)
		return

	is_moving = false
	wait_timer -= sim_dt
	if wait_timer > 0.0:
		return

	var cur_cell: Vector2i = controller._world_to_cell(position)
	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var cands: Array[Vector2i] = []
	for d in dirs:
		var nb: Vector2i = cur_cell + d
		if _is_valid_duck_cell(nb):
			cands.append(nb)
	if cands.is_empty():
		wait_timer = _rng.randf_range(2.0, 4.0)
		return
	var pick: Vector2i = cands[_rng.randi_range(0, cands.size() - 1)]
	path_cells = [pick]
	path_index = 0


func _is_valid_duck_cell(cell: Vector2i) -> bool:
	if not controller.is_cell_unlocked(cell):
		return false
	if int(controller.get_terrain_at(cell)) != SurfaceRules.TERRAIN_WATER:
		return false
	# Ducks never swim across/through bridges
	if not str(controller.surface_at(cell)).is_empty():
		return false
	return true


func _tick_cat(sim_dt: float) -> void:
	if _blocked_retry_timer > 0.0:
		_blocked_retry_timer -= sim_dt

	var companion: Node2D = _resolve_active_companion()
	if companion != null:
		_tick_cat_follow(sim_dt, companion)
		return

	# Companion missing, away on expedition/shelter, unreachable, or un-adopted -> roam home_cell
	if _follow_active_path(sim_dt, CAT_SPEED):
		return

	var my_cell: Vector2i = controller._world_to_cell(position)
	# If adopted cat is far from home (e.g. owner just went on expedition), route home first
	if adopted and companion_rid > 0 and my_cell != home_cell and Vector2(my_cell - home_cell).length() > HOME_RADIUS_TILES:
		if _try_route_to_cell(home_cell):
			return

	wait_timer -= sim_dt
	if wait_timer > 0.0:
		return
	wait_timer = _rng.randf_range(3.0, 6.0)
	_pick_home_wander_target(my_cell)


func _resolve_active_companion() -> Node2D:
	if not adopted or companion_rid <= 0:
		return null
	var v: Node2D = controller.get_villager_by_resident_id(companion_rid)
	if v == null or not is_instance_valid(v) or bool(v.is_dead):
		return null
	if int(v.state) == int(v.State.ON_EXPEDITION) or int(v.state) == int(v.State.HIDING) or not v.visible:
		return null
	if _blocked_surf_ver == int(controller.surface_version) and _blocked_retry_timer > 0.0:
		return null
	return v


func _tick_cat_follow(sim_dt: float, companion: Node2D) -> void:
	var dist_to_owner: float = position.distance_to(companion.position)
	if dist_to_owner <= COMPANION_STOP_RADIUS:
		if path_index < path_cells.size():
			_follow_active_path(sim_dt, CAT_FOLLOW_SPEED)
			return
		if dist_to_owner >= COMPANION_MIN_RADIUS:
			path_cells.clear()
			path_index = 0
			is_moving = false
			return
		# Too close (often the owner walked onto the cat): step back to a 1-2 tile cell.
		var back_cell: Vector2i = _find_adjacent_walkable_cell(
			controller._world_to_cell(companion.position),
			controller._world_to_cell(position)
		)
		if back_cell != UNREACHABLE_CELL and _try_route_to_cell(back_cell):
			return
		is_moving = false
		return

	if _follow_active_path(sim_dt, CAT_FOLLOW_SPEED):
		# Re-check periodically if owner moved far from current goal
		var goal_cell: Vector2i = path_cells[path_cells.size() - 1]
		var owner_cell: Vector2i = controller._world_to_cell(companion.position)
		if Vector2(goal_cell - owner_cell).length() <= 2.5:
			return

	var my_cell: Vector2i = controller._world_to_cell(position)
	var owner_cell_now: Vector2i = controller._world_to_cell(companion.position)
	var target_cell: Vector2i = _find_adjacent_walkable_cell(owner_cell_now)
	if target_cell == UNREACHABLE_CELL or not _try_route_to_cell(target_cell):
		_blocked_surf_ver = int(controller.surface_version)
		_blocked_retry_timer = 1.5
		if my_cell != home_cell:
			_try_route_to_cell(home_cell)
		else:
			is_moving = false


func _follow_active_path(sim_dt: float, base_speed: float) -> bool:
	if path_index >= path_cells.size():
		is_moving = false
		return false
	var target_cell: Vector2i = path_cells[path_index]
	var terrain: int = int(controller.get_terrain_at(target_cell))
	var surf: String = str(controller.surface_at(target_cell))
	if not SurfaceRules.is_passable(terrain, surf):
		path_cells.clear()
		path_index = 0
		is_moving = false
		return false

	var target_pos: Vector2 = controller._cell_to_world(target_cell)
	var delta_v: Vector2 = target_pos - position
	var dist: float = delta_v.length()
	var step_spd: float = base_speed * SurfaceRules.get_speed_mult(surf)
	if dist <= 1.5:
		position = target_pos
		path_index += 1
		if path_index >= path_cells.size():
			path_cells.clear()
			path_index = 0
			is_moving = false
			wait_timer = _rng.randf_range(3.0, 6.0)
			return false
		return true

	if absf(delta_v.x) > 1.0:
		_facing_left = delta_v.x < 0.0
	is_moving = true
	position += (delta_v / dist) * minf(dist, step_spd * sim_dt)
	return true


func _pick_home_wander_target(my_cell: Vector2i) -> void:
	if _blocked_surf_ver == int(controller.surface_version) and _blocked_retry_timer > 0.0:
		return
	var candidates: Array[Vector2i] = []
	for dy in range(-3, 4):
		for dx in range(-3, 4):
			if dx == 0 and dy == 0:
				continue
			var c: Vector2i = home_cell + Vector2i(dx, dy)
			if c == my_cell:
				continue
			if Vector2(float(dx), float(dy)).length() > HOME_RADIUS_TILES:
				continue
			if _is_cat_cell_walkable(c):
				candidates.append(c)
	if candidates.is_empty():
		_blocked_surf_ver = int(controller.surface_version)
		_blocked_retry_timer = 2.0
		return
	# Try up to 4 candidates so partial islands fall back cleanly without blocking
	for _attempt in range(mini(4, candidates.size())):
		var idx: int = _rng.randi_range(0, candidates.size() - 1)
		var cand: Vector2i = candidates[idx]
		candidates.remove_at(idx)
		if _try_route_to_cell(cand):
			return
	_blocked_surf_ver = int(controller.surface_version)
	_blocked_retry_timer = 2.0


func _find_adjacent_walkable_cell(center: Vector2i, exclude: Vector2i = UNREACHABLE_CELL) -> Vector2i:
	var offsets: Array[Vector2i] = [
		Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1),
		Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2), Vector2i(0, -2),
	]
	for off in offsets:
		var c: Vector2i = center + off
		if c == exclude:
			continue
		if _is_cat_cell_walkable(c):
			return c
	return UNREACHABLE_CELL


func _is_cat_cell_walkable(cell: Vector2i) -> bool:
	var cpos: Vector2i = controller._cell_to_chunk(cell)
	if not controller.chunks.has(cpos):
		return false
	var terrain: int = int(controller.get_terrain_at(cell))
	var surf: String = str(controller.surface_at(cell))
	if not SurfaceRules.is_passable(terrain, surf):
		return false
	if int(controller.occupancy.get(cell, 0)) > 0:
		return false
	if controller.landmark_cell_index.has(cell):
		return false
	return true


func _try_route_to_cell(target_cell: Vector2i) -> bool:
	var my_cell: Vector2i = controller._world_to_cell(position)
	if my_cell == target_cell:
		return false
	var route: Array[Vector2i] = HaulRoute.find_route(controller, my_cell, target_cell, 500)
	if route.size() <= 1:
		return false
	path_cells = route
	path_index = 1
	return true
