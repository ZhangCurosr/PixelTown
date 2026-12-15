## Godot 4.5+ · res://scenes/main.tscn
## Gathering queries use per-scene spatial buckets, rebuilt with the unlocked resource list.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const ResourceSnapshot = preload("res://scripts/controller/resource_snapshot.gd")
const RES_CELL_SIZE := 128.0


static func _bucket(pos: Vector2) -> Vector2i:
	return Vector2i((pos / RES_CELL_SIZE).floor())


## Shared by the live world and the scaling benchmark.
static func index_resource(scene: TownScene, rid: int, rn: Dictionary) -> void:
	scene._unlocked_res_ids.append(rid)
	var key := _bucket(rn["world_pos"])
	if not scene._unlocked_res_chunks.has(key):
		scene._unlocked_res_chunks[key] = []
	scene._unlocked_res_chunks[key].append(rid)
	if rn["priority"]:
		scene._priority_res_ids.append(rid)


static func _rebuild_unlocked_res_ids(scene: TownScene) -> void:
	scene._unlocked_res_dirty = false
	scene._unlocked_res_ids.clear()
	scene._unlocked_res_chunks.clear()
	scene._priority_res_ids.clear()
	for rid in scene.resource_nodes.keys():
		var rn: Dictionary = scene.resource_nodes[rid]
		if scene.is_cell_unlocked(rn["cell"]):
			index_resource(scene, int(rid), rn)


static func _nearby_ids(scene: TownScene, origin: Vector2, pref_type: String, excluded: Dictionary) -> Array:
	if scene._unlocked_res_ids.size() <= 256:
		return scene._unlocked_res_ids
	var center := _bucket(origin)
	var ids := scene._priority_res_ids.duplicate()
	# Outside this square no non-priority node can beat a candidate closer than one bucket.
	var radius := 1 if pref_type.is_empty() else 5
	var has_close := false
	for y in range(center.y - radius, center.y + radius + 1):
		for x in range(center.x - radius, center.x + radius + 1):
			var key := Vector2i(x, y)
			if not scene._unlocked_res_chunks.has(key):
				continue
			for rid in scene._unlocked_res_chunks[key]:
				if excluded.has(rid) or not scene.resource_nodes.has(rid):
					continue
				ids.append(rid)
				if origin.distance_squared_to(scene.resource_nodes[rid]["world_pos"]) < RES_CELL_SIZE * RES_CELL_SIZE:
					has_close = true
	if not has_close:
		return scene._unlocked_res_ids
	ids.sort()
	return ids


static func find_best_resource_node_id(scene: TownScene, from_pos: Vector2, pref_type: String = "", exclude_ids: Dictionary = {}) -> int:
	var t0: int = Time.get_ticks_usec() if scene.perf_log_enabled else 0
	if scene._unlocked_res_dirty:
		_rebuild_unlocked_res_ids(scene)
	var best_id := -1
	var best_score := INF
	var has_stale := false
	for rid in _nearby_ids(scene, from_pos, pref_type, exclude_ids):
		if exclude_ids.has(rid):
			continue
		if not scene.resource_nodes.has(rid):
			has_stale = true
			continue
		var rn: Dictionary = scene.resource_nodes[rid]
		var d_sq := from_pos.distance_squared_to(rn["world_pos"])
		var score := d_sq - (1960000.0 if bool(rn["priority"]) else 0.0)
		if not pref_type.is_empty():
			var rtype := str(rn["type"])
			if rtype == pref_type or (pref_type == "ore" and (rtype == "gold_ore" or rtype == "crystal")):
				score -= 360000.0
		if score < best_score:
			best_score = score
			best_id = rid
	if has_stale:
		scene._unlocked_res_ids = scene._unlocked_res_ids.filter(func(x: int) -> bool: return scene.resource_nodes.has(x))
	if scene.perf_log_enabled:
		scene.perf_gathering_usec += Time.get_ticks_usec() - t0
		scene.perf_gathering_calls += 1
	return best_id


static func find_best_reachable_resource_node_id(scene: TownScene, score_origin: Vector2, pref_type: String = "", exclude_ids: Dictionary = {}, path_origin: Vector2 = Vector2.INF) -> int:
	var t0: int = Time.get_ticks_usec() if scene.perf_log_enabled else 0
	if scene._unlocked_res_dirty:
		_rebuild_unlocked_res_ids(scene)
	var start_pos: Vector2 = score_origin if path_origin == Vector2.INF else path_origin
	var start_cell: Vector2i = scene._world_to_cell(start_pos)
	var candidates: Array[Dictionary] = []
	var has_stale := false
	for rid in scene._unlocked_res_ids:
		if exclude_ids.has(rid):
			continue
		if not scene.resource_nodes.has(rid):
			has_stale = true
			continue
		var rn: Dictionary = scene.resource_nodes[rid]
		var d_sq := score_origin.distance_squared_to(rn["world_pos"])
		var score := d_sq - (1960000.0 if bool(rn["priority"]) else 0.0)
		if not pref_type.is_empty():
			var rtype := str(rn["type"])
			if rtype == pref_type or (pref_type == "ore" and (rtype == "gold_ore" or rtype == "crystal")):
				score -= 360000.0
		candidates.append({"id": rid, "score": score, "cell": rn["cell"]})
	if has_stale:
		scene._unlocked_res_ids = scene._unlocked_res_ids.filter(func(x: int) -> bool: return scene.resource_nodes.has(x))
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
	var checked: int = 0
	for c in candidates:
		if checked >= 2:
			break
		checked += 1
		var gcell: Vector2i = c["cell"]
		if not HaulRoute.find_route(scene, start_cell, gcell, 600).is_empty():
			if scene.perf_log_enabled:
				scene.perf_gathering_usec += Time.get_ticks_usec() - t0
				scene.perf_gathering_calls += 1
			return int(c["id"])
	if scene.perf_log_enabled:
		scene.perf_gathering_usec += Time.get_ticks_usec() - t0
		scene.perf_gathering_calls += 1
	return -1


static func get_nearest_dropoff_pos(scene: TownScene, from_pos: Vector2) -> Vector2:
	var best := scene.get_town_center_pos()
	var best_d_sq := from_pos.distance_squared_to(best)
	for bt in ["warehouse", "campfire"]:
		for bid in scene.get_buildings_of_type(bt):
			if not scene.buildings.has(bid):
				continue
			var bpos: Vector2 = scene.buildings[bid]["world_pos"]
			var d_sq := from_pos.distance_squared_to(bpos)
			if d_sq < best_d_sq:
				best_d_sq = d_sq
				best = bpos
	return best


static func get_home_rest_pos(scene: TownScene, from_pos: Vector2) -> Vector2:
	var best := scene.get_town_center_pos()
	var best_d_sq := INF
	for bt in ["house", "tavern", "campfire"]:
		for bid in scene.get_buildings_of_type(bt):
			if not scene.buildings.has(bid):
				continue
			var bpos: Vector2 = scene.buildings[bid]["world_pos"]
			var d_sq := from_pos.distance_squared_to(bpos)
			if d_sq < best_d_sq:
				best_d_sq = d_sq
				best = bpos
	return best


static func pick_random_production_building(scene: TownScene) -> Dictionary:
	var list: Array[Dictionary] = []
	for b in scene.buildings.values():
		var bdef: Dictionary = GameData.BUILDINGS[b["type"]]
		if bdef.has("produce_type"):
			list.append(b)
	if list.is_empty():
		return {}
	return list[randi() % list.size()]


static func _is_near_building_type(scene: TownScene, wpos: Vector2, btype: String, rad: float) -> bool:
	var rad_sq := rad * rad
	for bid in scene.get_buildings_of_type(btype):
		if scene.buildings.has(bid) and wpos.distance_squared_to(scene.buildings[bid]["world_pos"]) <= rad_sq:
			return true
	return false


static func _spawn_starter_clusters(scene: TownScene) -> void:
	# Place starter oak grove + berry fringe on the side opposite the main river,
	# and a compact stone/iron/gold outcrop along an adjacent dry flank.
	var away_dir := (-scene._river_perp if scene._river_offset >= 0.0 else scene._river_perp).normalized()
	var flank_dir := scene._river_dir.normalized()

	var grove_center := Vector2i(int(round(away_dir.x * 6.0)), int(round(away_dir.y * 6.0)))
	var grove_plan: Array = [
		["wood", Vector2i(0, 0), 32],
		["wood", Vector2i(1, 0), 30],
		["wood", Vector2i(-1, 1), 30],
		["wood", Vector2i(0, -1), 28],
		["wood", Vector2i(1, 1), 28],
		["berry", Vector2i(-1, -1), 24],
		["berry", Vector2i(2, 0), 24],
	]
	for item in grove_plan:
		var cell: Vector2i = grove_center + (item[1] as Vector2i)
		var bt := scene.get_terrain_at(cell)
		if bt != 1 and bt != 3 and not scene.occupancy.has(cell):
			var rid := scene._spawn_resource_node(str(item[0]), cell, int(item[2]))
			ResourceSnapshot.mark_starter(scene, rid)

	var ore_center := Vector2i(int(round((flank_dir.x * 5.8 + away_dir.x * 2.2))), int(round((flank_dir.y * 5.8 + away_dir.y * 2.2))))
	var ore_plan: Array = [
		["stone", Vector2i(0, 0), 30],
		["stone", Vector2i(1, 0), 28],
		["ore", Vector2i(0, 1), 32],
		["ore", Vector2i(-1, 1), 30],
		["gold_ore", Vector2i(1, -1), 26],
	]
	for item in ore_plan:
		var cell: Vector2i = ore_center + (item[1] as Vector2i)
		var bt := scene.get_terrain_at(cell)
		if bt != 1 and bt != 3 and not scene.occupancy.has(cell):
			var rid := scene._spawn_resource_node(str(item[0]), cell, int(item[2]))
			ResourceSnapshot.mark_starter(scene, rid)


static func _is_near_natural_water(scene: TownScene, wpos: Vector2, tile_rad: int = 3) -> bool:
	var cell := scene._world_to_cell(wpos)
	for dr in range(-tile_rad, tile_rad + 1):
		for dc in range(-tile_rad, tile_rad + 1):
			if scene.get_terrain_at(Vector2i(cell.x + dc, cell.y + dr)) == 1:
				return true
	return false


static func _is_near_water_or_well(scene: TownScene, wpos: Vector2) -> bool:
	for bid in scene.get_buildings_of_type("well"):
		if scene.buildings.has(bid) and wpos.distance_squared_to(scene.buildings[bid]["world_pos"]) <= 48400.0:
			return true
	return _is_near_natural_water(scene, wpos, 3)


static func _is_near_resource(scene: TownScene, wpos: Vector2, rtype: String, rad: float) -> bool:
	var rad_sq := rad * rad
	var center_c := scene._cell_to_chunk(scene._world_to_cell(wpos))
	var cr := int(ceil(rad / float(GameData.CHUNK_SIZE * GameData.TILE_SIZE)))
	for dy in range(-cr, cr + 1):
		for dx in range(-cr, cr + 1):
			var cpos := Vector2i(center_c.x + dx, center_c.y + dy)
			if not scene.chunk_resource_ids.has(cpos):
				continue
			for rid in scene.chunk_resource_ids[cpos]:
				if not scene.resource_nodes.has(rid):
					continue
				var rn: Dictionary = scene.resource_nodes[rid]
				if rn["type"] == rtype and wpos.distance_squared_to(rn["world_pos"]) <= rad_sq:
					return true
	return false


static func _count_buildings(scene: TownScene, btype: String) -> int:
	return scene.get_buildings_of_type(btype).size()


static func _map_randf(scene: TownScene) -> float:
	if scene.rng_streams != null:
		return scene.rng_streams.randf_stream("map")
	return randf()


static func _map_randi_range(scene: TownScene, from_val: int, to_val: int) -> int:
	if scene.rng_streams != null:
		return scene.rng_streams.randi_range_stream("map", from_val, to_val)
	return randi_range(from_val, to_val)


static func _map_randi_index(scene: TownScene, size: int) -> int:
	if size <= 0:
		return 0
	if scene.rng_streams != null:
		return scene.rng_streams.randi_range_stream("map", 0, size - 1)
	return randi() % size


static func _respawn_wild_resources(scene: TownScene, max_add: int = 6) -> void:
	if scene.chunks.is_empty():
		return
	var chunk_keys := scene.chunks.keys()
	# Sort so the same map RNG index picks the same chunk regardless of generation order.
	chunk_keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x == b.x:
			return a.y < b.y
		return a.x < b.x
	)
	var added := 0
	var cs := GameData.CHUNK_SIZE
	for _i in range(max_add * 10):
		if added >= max_add:
			break
		var cpos: Vector2i = chunk_keys[_map_randi_index(scene, chunk_keys.size())]
		var cell := Vector2i(
			cpos.x * cs + _map_randi_index(scene, cs),
			cpos.y * cs + _map_randi_index(scene, cs)
		)
		if scene.occupancy.has(cell):
			continue
		var btype := scene.get_terrain_at(cell)
		if btype == 1 or btype == 3:
			continue
		if Vector2(float(cell.x), float(cell.y)).length() < 5.0:
			continue
		var rtype := ""
		match btype:
			0:
				var fn := scene.noise_forest.get_noise_2d(float(cell.x), float(cell.y))
				if scene._is_adjacent_to_water_raw(cell):
					continue
				if fn > 0.16:
					rtype = "wood" if _map_randf(scene) < 0.80 else "berry"
				elif fn > 0.02:
					rtype = "berry"
			2:
				var on := scene.noise_ore.get_noise_2d(float(cell.x), float(cell.y))
				if on > 0.28:
					rtype = "ore"
				elif on < -0.35:
					rtype = "gold_ore"
				elif on > 0.06:
					rtype = "stone"
			4:
				var on4 := scene.noise_ore.get_noise_2d(float(cell.x), float(cell.y))
				if on4 > 0.18:
					rtype = "crystal"
				elif on4 < -0.28:
					rtype = "gold_ore"
			5:
				var on5 := scene.noise_ore.get_noise_2d(float(cell.x), float(cell.y))
				if on5 > 0.18:
					rtype = "ore" if _map_randf(scene) < 0.65 else "gold_ore"
		if rtype.is_empty():
			continue
		var rid := scene._spawn_resource_node(rtype, cell, _map_randi_range(scene, 22, 34))
		if rid != -1:
			ResourceSnapshot.mark_regrown(scene, rid)
			added += 1
