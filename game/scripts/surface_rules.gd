# Usage: SurfaceRules.validate_place("stone_road", 0, true, false, "")
# Runtime: Godot 4.8 GDScript (no external dependencies).
# Does: Defines surface types (dirt_road, stone_road, flowerbed, bridge), unit costs, placement validation,
# passability/step-cost queries, and coordinate key round-tripping.
# Does not: Mutate world state, deduct resources, or hold runtime dictionaries.
class_name SurfaceRules
extends RefCounted

const TERRAIN_WATER: int = 1
const MAX_DRAG_CELLS: int = 20
const MIN_BRIDGE_WATER_CELLS: int = 1
const MAX_BRIDGE_WATER_CELLS: int = 5

const SURFACE_ORDER: Array[String] = ["dirt_road", "stone_road", "flowerbed", "bridge"]

const SURFACES: Dictionary = {
	"dirt_road": {
		"id": "dirt_road",
		"name": "泥路",
		"cost": {"wood": 1},
		"speed_mult": 1.1,
		"is_road": true,
		"requires_water": false,
		"icon": "res://assets/sprites/icon_dirt_road.png",
		"desc": "铺设泥土道路，镇民移速 +10%，阻挡建筑与野外资源生成。",
	},
	"stone_road": {
		"id": "stone_road",
		"name": "石板路",
		"cost": {"stone": 2},
		"speed_mult": 1.35,
		"is_road": true,
		"requires_water": false,
		"icon": "res://assets/sprites/icon_stone_road.png",
		"desc": "铺设坚固石板路，镇民移速 +35%，优先选路且阻挡杂物占用。",
	},
	"flowerbed": {
		"id": "flowerbed",
		"name": "花坛",
		"cost": {"wood": 1, "water": 1},
		"speed_mult": 1.0,
		"is_road": false,
		"requires_water": false,
		"icon": "res://assets/sprites/node_berry.png",
		"desc": "木框花叶装饰花坛，美化镇区且不可被道路或建筑覆盖。",
	},
	"bridge": {
		"id": "bridge",
		"name": "木桥",
		"cost": {"wood": 3},
		"speed_mult": 1.0,
		"is_road": true,
		"requires_water": true,
		"icon": "res://assets/sprites/icon_wood.png",
		"desc": "跨河木桥（仅限直连两岸 1–5 格水面），按水面格数每格 3 木收费。",
	},
}


## Returns true if surface_id is a known surface type.
static func is_valid_surface(surface_id: String) -> bool:
	return SURFACES.has(surface_id)


## Returns a copy of the surface definition dictionary, or empty if unknown.
static func get_surface_def(surface_id: String) -> Dictionary:
	if not SURFACES.has(surface_id):
		return {}
	return (SURFACES[surface_id] as Dictionary).duplicate(true)


## Returns the per-cell resource cost dictionary for surface_id.
static func get_unit_cost(surface_id: String) -> Dictionary:
	if not SURFACES.has(surface_id):
		return {}
	return (SURFACES[surface_id]["cost"] as Dictionary).duplicate()


## Quotes total resource cost for placing cell_count cells of surface_id.
static func quote_cells(surface_id: String, cell_count: int) -> Dictionary:
	if cell_count <= 0 or not SURFACES.has(surface_id):
		return {}
	var unit: Dictionary = SURFACES[surface_id]["cost"]
	var total: Dictionary = {}
	for k in unit.keys():
		total[str(k)] = int(unit[k]) * cell_count
	return total


## Pure single-cell placement check. Returns {ok, reason, cost}.
static func validate_place(surface_id: String, terrain_type: int, is_unlocked: bool, has_occupancy: bool, existing_surface: String) -> Dictionary:
	if not SURFACES.has(surface_id):
		return {"ok": false, "reason": "未知地表类型: %s" % surface_id, "cost": {}}
	if not is_unlocked:
		return {"ok": false, "reason": "该格尚在迷雾中未解锁", "cost": {}}
	if not existing_surface.is_empty():
		return {"ok": false, "reason": "此处已有地表，不能重复或覆盖铺设", "cost": {}}
	if has_occupancy:
		return {"ok": false, "reason": "此处已有建筑或野外资源", "cost": {}}
	var needs_water: bool = bool(SURFACES[surface_id].get("requires_water", false))
	if needs_water and terrain_type != TERRAIN_WATER:
		return {"ok": false, "reason": "木桥只能铺设在水面上", "cost": {}}
	if not needs_water and terrain_type == TERRAIN_WATER:
		return {"ok": false, "reason": "该地表只能铺设在陆地上", "cost": {}}
	return {"ok": true, "reason": "", "cost": get_unit_cost(surface_id)}


## Returns true if a tile is walkable for villager haul/gather routing.
static func is_passable(terrain_type: int, surface_id: String) -> bool:
	if surface_id == "bridge":
		return true
	return terrain_type != TERRAIN_WATER


## Returns true if surface_id participates in road/bridge neighbor visual connections.
static func is_road_like(surface_id: String) -> bool:
	return surface_id == "dirt_road" or surface_id == "stone_road" or surface_id == "bridge"


## Returns walking speed multiplier for surface_id (1.0 when none/flowerbed/bridge).
static func get_speed_mult(surface_id: String) -> float:
	if SURFACES.has(surface_id):
		return float(SURFACES[surface_id].get("speed_mult", 1.0))
	return 1.0


## Returns weighted pathfinding step cost for entering a cell. Returns INF when impassable.
static func get_step_cost(terrain_type: int, surface_id: String) -> float:
	if not is_passable(terrain_type, surface_id):
		return INF
	var spd: float = get_speed_mult(surface_id)
	return 1.0 / maxf(0.1, spd)


## Encodes a grid coordinate (including negative coordinates) into a stable string key.
static func cell_to_key(cell: Vector2i) -> String:
	return "%d,%d" % [cell.x, cell.y]


## Decodes a cell_to_key string back into a Vector2i.
static func key_to_cell(key: String) -> Vector2i:
	var parts: PackedStringArray = key.split(",")
	if parts.size() != 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))


## Computes an axis-aligned drag line from start_cell to end_cell (horizontal on tie), capped at max_cells.
static func compute_axis_line(start_cell: Vector2i, end_cell: Vector2i, max_cells: int = MAX_DRAG_CELLS) -> Array[Vector2i]:
	var dx: int = end_cell.x - start_cell.x
	var dy: int = end_cell.y - start_cell.y
	var cells: Array[Vector2i] = []
	var cap: int = maxi(1, max_cells)
	if absi(dx) >= absi(dy):
		var step: int = 1 if dx >= 0 else -1
		var count: int = mini(absi(dx) + 1, cap)
		for i in range(count):
			cells.append(Vector2i(start_cell.x + i * step, start_cell.y))
	else:
		var step: int = 1 if dy >= 0 else -1
		var count: int = mini(absi(dy) + 1, cap)
		for i in range(count):
			cells.append(Vector2i(start_cell.x, start_cell.y + i * step))
	return cells
