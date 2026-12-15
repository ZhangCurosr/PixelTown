## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: chunks. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const GeographyApi = preload("res://modules/geography/geography_api.gd")
const ResourceSnapshot = preload("res://scripts/controller/resource_snapshot.gd")


static func _generate_chunk(scene: TownScene, cpos: Vector2i, spawn_resources: bool = true) -> void:
	if scene.chunks.has(cpos):
		return
	var cs := GameData.CHUNK_SIZE
	var arr: PackedInt32Array = GeographyApi.generate_chunk_tiles(scene.terrain_ctx, cpos, cs) if not scene.terrain_ctx.is_empty() else PackedInt32Array()
	if arr.is_empty():
		arr.resize(cs * cs)
		for ly in range(cs):
			for lx in range(cs):
				arr[ly * cs + lx] = scene._compute_terrain_type(Vector2i(cpos.x * cs + lx, cpos.y * cs + ly))

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(scene.world_seed, cpos.x, cpos.y))

	for ly in range(cs):
		for lx in range(cs):
			var cell := Vector2i(cpos.x * cs + lx, cpos.y * cs + ly)
			var btype := int(arr[ly * cs + lx])

			if not spawn_resources:
				continue
			if btype == 1 or btype == 3:
				continue
			if scene.occupancy.has(cell):
				continue
			var dist_center := Vector2(float(cell.x), float(cell.y)).length()
			if dist_center < 4.4:
				continue

			var picked := scene._pick_clustered_resource(cell, btype, dist_center, rng)
			if not picked.is_empty():
				scene._spawn_resource_node(str(picked["type"]), cell, int(picked["amount"]))

	scene.chunks[cpos] = arr
	if spawn_resources:
		scene._try_generate_chunk_landmark(cpos)
	ResourceSnapshot.apply_pending_chunk(scene, cpos)


static func _ensure_chunks_around(scene: TownScene, world_pos: Vector2, chunk_radius: int = 2, max_per_call: int = 3) -> void:
	var center_chunk := scene._cell_to_chunk(scene._world_to_cell(world_pos))
	var generated := 0
	for dy in range(-chunk_radius, chunk_radius + 1):
		for dx in range(-chunk_radius, chunk_radius + 1):
			var cpos := Vector2i(center_chunk.x + dx, center_chunk.y + dy)
			if not scene.chunks.has(cpos):
				if generated < max_per_call:
					_generate_chunk(scene, cpos, true)
					generated += 1
				elif not scene._pending_chunks.has(cpos):
					scene._pending_chunks.append(cpos)


static func _process_pending_chunks(scene: TownScene, max_per_frame: int = 2) -> void:
	var done := 0
	while done < max_per_frame and not scene._pending_chunks.is_empty():
		var cpos: Vector2i = scene._pending_chunks.pop_front()
		if not scene.chunks.has(cpos):
			_generate_chunk(scene, cpos, true)
			done += 1
	if done > 0:
		scene._sync_visible_resource_chunks(true)
