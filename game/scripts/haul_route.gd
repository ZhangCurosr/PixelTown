# Usage: var path := HaulRoute.find_route(controller, start_cell, goal_cell)
# Runtime: Godot 4.8 GDScript (depends on SurfaceRules and controller terrain/chunk/surface queries).
# Does: Finds 4-directional weighted shortest paths across generated chunks for villager gathering and hauling.
# Does not: Mutate world state, trigger building logic, or cross unbridged water or ungenerated chunks.
class_name HaulRoute
extends RefCounted

const _DIRS: Array[Vector2i] = [
	Vector2i(1, 0),
	Vector2i(-1, 0),
	Vector2i(0, 1),
	Vector2i(0, -1),
]
const _MIN_STEP_COST: float = 1.0 / 1.35
const _DEFAULT_MAX_EXPANSIONS: int = 1800


## Finds a 4-directional weighted shortest path of grid cells from start_cell to goal_cell (inclusive).
## Returns an empty array when unreachable within generated chunks or max_expansions.
static func find_route(controller: Node, start_cell: Vector2i, goal_cell: Vector2i, max_expansions: int = _DEFAULT_MAX_EXPANSIONS) -> Array[Vector2i]:
	if controller == null:
		return []
	if start_cell == goal_cell:
		return [start_cell]
	if not _is_chunk_loaded(controller, start_cell) or not _is_chunk_loaded(controller, goal_cell):
		return []
	# A* can only enter the goal from an orthogonal neighbor, so an enclosed goal is unreachable.
	# Checking that up front avoids exploring the whole connected area (up to max_expansions cells).
	# A start adjacent to the goal is exempt: A* may step in from that start even if the start cell is occupied.
	var adjacent_start: bool = absi(start_cell.x - goal_cell.x) + absi(start_cell.y - goal_cell.y) == 1
	if not adjacent_start and not _goal_has_enterable_neighbor(controller, goal_cell):
		return []

	var g_score: Dictionary = {start_cell: 0.0}
	var came_from: Dictionary = {}
	var closed: Dictionary = {}
	var heap: Array = [] # Elements: [f_score: float, cell: Vector2i]
	_heap_push(heap, [_heuristic(start_cell, goal_cell), start_cell])

	var expansions: int = 0
	while not heap.is_empty() and expansions < max_expansions:
		var top: Array = _heap_pop(heap)
		var cur: Vector2i = top[1]
		if cur == goal_cell:
			return _reconstruct(came_from, cur)
		if closed.has(cur):
			continue
		closed[cur] = true
		expansions += 1

		var cur_g: float = float(g_score[cur])
		for d in _DIRS:
			var nb: Vector2i = cur + d
			if closed.has(nb):
				continue
			if not _is_chunk_loaded(controller, nb):
				continue
			var step_cost: float = _cell_enter_cost(controller, nb, goal_cell)
			if is_inf(step_cost):
				continue
			var tent_g: float = cur_g + step_cost
			if not g_score.has(nb) or tent_g < float(g_score[nb]) - 0.00001:
				g_score[nb] = tent_g
				came_from[nb] = cur
				_heap_push(heap, [tent_g + _heuristic(nb, goal_cell), nb])

	return []


static func _is_chunk_loaded(controller: Node, cell: Vector2i) -> bool:
	var cpos: Vector2i = controller._cell_to_chunk(cell)
	return controller.chunks.has(cpos)


## True when at least one orthogonal neighbor of goal can be walked into.
## The goal itself may be an occupied building cell; its neighbors must still be free.
static func _goal_has_enterable_neighbor(controller: Node, goal_cell: Vector2i) -> bool:
	for d in _DIRS:
		var nb: Vector2i = goal_cell + d
		if not _is_chunk_loaded(controller, nb):
			continue
		if not is_inf(_cell_enter_cost(controller, nb, goal_cell)):
			return true
	return false


static func _cell_enter_cost(controller: Node, cell: Vector2i, goal_cell: Vector2i) -> float:
	var terrain: int = int(controller.get_terrain_at(cell))
	var surf: String = str(controller.surface_at(cell))
	if not SurfaceRules.is_passable(terrain, surf):
		return INF
	if cell != goal_cell:
		var occ: int = int(controller.occupancy.get(cell, 0))
		if occ > 0:
			return INF
	return SurfaceRules.get_step_cost(terrain, surf)


static func _heuristic(a: Vector2i, b: Vector2i) -> float:
	var manhattan: int = absi(a.x - b.x) + absi(a.y - b.y)
	return float(manhattan) * _MIN_STEP_COST


static func _reconstruct(came_from: Dictionary, cur: Vector2i) -> Array[Vector2i]:
	var rev: Array[Vector2i] = [cur]
	var p: Vector2i = cur
	while came_from.has(p):
		p = came_from[p]
		rev.append(p)
	rev.reverse()
	return rev


static func _heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var idx: int = heap.size() - 1
	while idx > 0:
		var parent: int = (idx - 1) >> 1
		if float(heap[idx][0]) < float(heap[parent][0]):
			var tmp: Variant = heap[parent]
			heap[parent] = heap[idx]
			heap[idx] = tmp
			idx = parent
		else:
			break


static func _heap_pop(heap: Array) -> Array:
	var res: Array = heap[0]
	var last: Variant = heap.pop_back()
	if not heap.is_empty():
		heap[0] = last
		var n: int = heap.size()
		var idx: int = 0
		while true:
			var left: int = idx * 2 + 1
			var right: int = left + 1
			var smallest: int = idx
			if left < n and float(heap[left][0]) < float(heap[smallest][0]):
				smallest = left
			if right < n and float(heap[right][0]) < float(heap[smallest][0]):
				smallest = right
			if smallest == idx:
				break
			var tmp: Variant = heap[idx]
			heap[idx] = heap[smallest]
			heap[smallest] = tmp
			idx = smallest
	return res
