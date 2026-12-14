## Godot 4.5+ · res://scripts/controller/resource_snapshot.gd
## Sparse save/restore for world resource nodes.
## Does: captures only amounts that differ from deterministic chunk generation, plus
## full-harvest tombstones and nodes that generation cannot recreate (starter grove,
## natural regrowth).
## Does not: store every node, change scene_state, or write the save file itself.
## Reads/writes: scene.resource_nodes, scene.occupancy, scene.chunks and two scene meta entries.
## Usage: persistence calls capture(scene) while saving, stores the result under the top-level
## "resource_deltas" key, then calls restore(scene, raw) after chunks regenerate. chunks.gd calls
## apply_pending_chunk(scene, cpos) so deltas survive until their chunk exists.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")

const DELTA_VERSION: int = 1
const META_PENDING: String = "_resource_snapshot_pending"
const META_TOMBSTONES: String = "_resource_snapshot_tombstones"
const MAX_AMOUNT: int = 999999
const MAX_CELL_COORD: int = 1000000
const RESOURCE_TYPES: Dictionary = {
	"wood": true,
	"stone": true,
	"ore": true,
	"gold_ore": true,
	"crystal": true,
	"berry": true,
}


## Returns a JSON-safe dictionary with sparse per-cell differences from generated chunks.
## Nodes still at full generated amount are omitted; depleted cells become amount-0 tombstones.
static func capture(scene: TownScene) -> Dictionary:
	var deltas: Dictionary = {}
	var pending: Dictionary = scene.get_meta(META_PENDING, {})
	if pending is Dictionary:
		for key_v in (pending as Dictionary).keys():
			var pending_entry: Variant = (pending as Dictionary)[key_v]
			if pending_entry is Dictionary:
				var clean_pending := _sanitize_entry(pending_entry as Dictionary)
				if not clean_pending.is_empty():
					deltas[str(key_v)] = clean_pending

	for rid_v in scene.resource_nodes.keys():
		var rn: Dictionary = scene.resource_nodes[rid_v]
		var amount: int = int(rn.get("amount", 0))
		var max_amount: int = int(rn.get("max_amount", amount))
		var is_regrown: bool = bool(rn.get("regrown", false))
		var is_starter: bool = bool(rn.get("snapshot_starter", false))
		if amount >= max_amount and not is_regrown and not is_starter:
			continue
		deltas[_cell_key(rn["cell"] as Vector2i)] = _make_entry(
			str(rn.get("type", "")), amount, is_regrown, is_starter
		)

	var tombstones: Dictionary = scene.get_meta(META_TOMBSTONES, {})
	if tombstones is Dictionary:
		for key_v in (tombstones as Dictionary).keys():
			var key := str(key_v)
			if deltas.has(key):
				continue
			if _is_cell_claimed(scene, _parse_cell(key)):
				continue
			var clean_tombstone := _sanitize_entry({"t": str((tombstones as Dictionary)[key_v]), "a": 0})
			if not clean_tombstone.is_empty():
				deltas[key] = clean_tombstone

	return {
		"version": DELTA_VERSION,
		"world_seed": int(scene.world_seed),
		"deltas": deltas,
	}


## Replaces any previous snapshot state with raw save data, applying deltas for generated
## chunks immediately and queueing the rest for apply_pending_chunk().
static func restore(scene: TownScene, raw: Variant) -> void:
	var pending: Dictionary = {}
	var tombstones: Dictionary = {}
	scene.set_meta(META_PENDING, pending)
	scene.set_meta(META_TOMBSTONES, tombstones)

	if not (raw is Dictionary):
		return
	var data: Dictionary = raw
	if data.has("version") and int(data.get("version", 0)) > DELTA_VERSION:
		return
	if data.has("world_seed") and int(data.get("world_seed", 0)) != int(scene.world_seed):
		# A save from another world must not carve holes into this one.
		return
	if not (data.get("deltas") is Dictionary):
		return

	for key_v in (data["deltas"] as Dictionary).keys():
		var key := str(key_v)
		var cell := _parse_cell(key)
		if not _is_valid_cell(cell):
			continue
		var raw_entry: Variant = (data["deltas"] as Dictionary)[key_v]
		if not (raw_entry is Dictionary):
			continue
		var clean := _sanitize_entry(raw_entry as Dictionary)
		if clean.is_empty():
			continue
		pending[key] = clean

	_apply_ready_pending(scene)


## Applies queued deltas that belong to cpos. Call after a chunk finished generating.
static func apply_pending_chunk(scene: TownScene, cpos: Vector2i) -> void:
	var pending: Dictionary = scene.get_meta(META_PENDING, {})
	if not (pending is Dictionary) or (pending as Dictionary).is_empty():
		return
	var applied: Array[String] = []
	for key_v in (pending as Dictionary).keys():
		var key := str(key_v)
		var cell := _parse_cell(key)
		if not _is_valid_cell(cell):
			applied.append(key)
			continue
		if scene._cell_to_chunk(cell) != cpos:
			continue
		_apply_entry(scene, cell, (pending as Dictionary)[key_v] as Dictionary)
		applied.append(key)
	for key in applied:
		(pending as Dictionary).erase(key)
	scene.set_meta(META_PENDING, pending)


## Records that a resource node was completely harvested, so generation will not refill it.
static func note_depleted(scene: TownScene, rn: Dictionary) -> void:
	var tombstones: Dictionary = scene.get_meta(META_TOMBSTONES, {})
	tombstones[_cell_key(rn["cell"] as Vector2i)] = str(rn.get("type", ""))
	scene.set_meta(META_TOMBSTONES, tombstones)


## Marks a node spawned by natural regrowth: it is not reproducible by chunk generation.
static func mark_regrown(scene: TownScene, rid: int) -> void:
	if not scene.resource_nodes.has(rid):
		return
	var rn: Dictionary = scene.resource_nodes[rid]
	rn["regrown"] = true
	_clear_tombstone(scene, rn["cell"] as Vector2i)


## Marks a starter-grove node: it is spawned outside chunk generation and must be saved in full.
static func mark_starter(scene: TownScene, rid: int) -> void:
	if not scene.resource_nodes.has(rid):
		return
	var rn: Dictionary = scene.resource_nodes[rid]
	rn["snapshot_starter"] = true
	_clear_tombstone(scene, rn["cell"] as Vector2i)


static func _apply_ready_pending(scene: TownScene) -> void:
	var pending: Dictionary = scene.get_meta(META_PENDING, {})
	if not (pending is Dictionary) or (pending as Dictionary).is_empty():
		return
	var applied: Array[String] = []
	for key_v in (pending as Dictionary).keys():
		var key := str(key_v)
		var cell := _parse_cell(key)
		if not _is_valid_cell(cell):
			applied.append(key)
			continue
		if not scene.chunks.has(scene._cell_to_chunk(cell)):
			continue
		_apply_entry(scene, cell, (pending as Dictionary)[key_v] as Dictionary)
		applied.append(key)
	for key in applied:
		(pending as Dictionary).erase(key)
	scene.set_meta(META_PENDING, pending)


static func _apply_entry(scene: TownScene, cell: Vector2i, entry: Dictionary) -> void:
	var rtype := str(entry.get("t", ""))
	var amount := int(entry.get("a", 0))
	var is_regrown := bool(entry.get("r", false))
	var is_starter := bool(entry.get("x", false))
	var rid := _find_node_id_at(scene, cell)

	if amount <= 0:
		if rid != -1 and str(scene.resource_nodes[rid].get("type", "")) == rtype:
			_remove_node(scene, rid)
		if not _is_cell_claimed(scene, cell):
			var tombstones: Dictionary = scene.get_meta(META_TOMBSTONES, {})
			tombstones[_cell_key(cell)] = rtype
			scene.set_meta(META_TOMBSTONES, tombstones)
		return

	if rid != -1:
		var rn: Dictionary = scene.resource_nodes[rid]
		if str(rn.get("type", "")) != rtype:
			# Different generator version or stale cell; leave the live node untouched.
			return
		var max_amount: int = maxi(int(rn.get("max_amount", amount)), amount)
		rn["amount"] = clampi(amount, 1, max_amount)
		if is_regrown:
			rn["regrown"] = true
		if is_starter:
			rn["snapshot_starter"] = true
		_clear_tombstone(scene, cell)
		return

	if not is_regrown and not is_starter:
		# A generated node should already exist; without a marker this record is stale.
		return
	var new_id: int = scene._spawn_resource_node(rtype, cell, amount)
	if new_id == -1:
		# Water, building, landmark or surface now owns this cell.
		return
	if is_regrown:
		scene.resource_nodes[new_id]["regrown"] = true
	if is_starter:
		scene.resource_nodes[new_id]["snapshot_starter"] = true
	_clear_tombstone(scene, cell)


static func _find_node_id_at(scene: TownScene, cell: Vector2i) -> int:
	var occ := int(scene.occupancy.get(cell, 0))
	if occ < 0 and scene.resource_nodes.has(-occ):
		return -occ
	var cpos: Vector2i = scene._cell_to_chunk(cell)
	if scene.chunk_resource_ids.has(cpos):
		for rid_v in (scene.chunk_resource_ids[cpos] as Array):
			var rid := int(rid_v)
			if scene.resource_nodes.has(rid) and (scene.resource_nodes[rid]["cell"] as Vector2i) == cell:
				return rid
	return -1


static func _remove_node(scene: TownScene, rid: int) -> void:
	var rn: Dictionary = scene.resource_nodes[rid]
	var cell: Vector2i = rn["cell"]
	var cpos: Vector2i = rn.get("chunk", scene._cell_to_chunk(cell))
	if int(scene.occupancy.get(cell, 0)) == -rid:
		scene.occupancy.erase(cell)
	if scene.chunk_resource_ids.has(cpos):
		(scene.chunk_resource_ids[cpos] as Array).erase(rid)
	scene._unlocked_res_ids.erase(rid)
	var node_v: Variant = rn.get("node")
	if node_v != null and is_instance_valid(node_v):
		(node_v as Node).queue_free()
	scene.resource_nodes.erase(rid)


static func _clear_tombstone(scene: TownScene, cell: Vector2i) -> void:
	var tombstones: Dictionary = scene.get_meta(META_TOMBSTONES, {})
	var key := _cell_key(cell)
	if not tombstones.has(key):
		return
	tombstones.erase(key)
	scene.set_meta(META_TOMBSTONES, tombstones)


static func _make_entry(
	rtype: String, amount: int, is_regrown: bool, is_starter: bool
) -> Dictionary:
	var entry: Dictionary = {"t": rtype, "a": amount}
	if is_regrown:
		entry["r"] = true
	if is_starter:
		entry["x"] = true
	return entry


static func _is_cell_claimed(scene: TownScene, cell: Vector2i) -> bool:
	if not _is_valid_cell(cell):
		return true
	if int(scene.occupancy.get(cell, 0)) > 0:
		return true
	if scene.landmark_cell_index.has(cell):
		return true
	return not scene.surface_at(cell).is_empty()


static func _sanitize_entry(raw: Dictionary) -> Dictionary:
	var rtype := str(raw.get("t", ""))
	if not RESOURCE_TYPES.has(rtype):
		return {}
	var raw_amount: Variant = raw.get("a", 0)
	if not (raw_amount is int or raw_amount is float):
		return {}
	var amount := int(raw_amount)
	if amount < 0 or amount > MAX_AMOUNT:
		return {}
	var entry: Dictionary = {"t": rtype, "a": amount}
	if amount > 0 and bool(raw.get("r", false)):
		entry["r"] = true
	if amount > 0 and bool(raw.get("x", false)):
		entry["x"] = true
	return entry


static func _cell_key(cell: Vector2i) -> String:
	return "%d,%d" % [cell.x, cell.y]


static func _parse_cell(key: String) -> Vector2i:
	var parts: PackedStringArray = key.split(",")
	if parts.size() != 2:
		return Vector2i(MAX_CELL_COORD + 1, MAX_CELL_COORD + 1)
	if not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return Vector2i(MAX_CELL_COORD + 1, MAX_CELL_COORD + 1)
	return Vector2i(int(parts[0]), int(parts[1]))


static func _is_valid_cell(cell: Vector2i) -> bool:
	return absi(cell.x) <= MAX_CELL_COORD and absi(cell.y) <= MAX_CELL_COORD
