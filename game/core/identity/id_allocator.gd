## Godot 4.5+ · Persistent domain IDs separated from ephemeral runtime node IDs
extends RefCounted


## Allocates or preserves a monotonic persistent resident_id in people_state.
## Never reuses IDs after a resident leaves, dies, moves to an outpost, or returns.
static func allocate_resident_id(people_state: Dictionary, explicit_rid: int = 0) -> int:
	var cur_next: int = maxi(1, int(people_state.get("next_id", 1)))
	if explicit_rid > 0:
		people_state["next_id"] = maxi(cur_next, explicit_rid + 1)
		return explicit_rid
	people_state["next_id"] = cur_next + 1
	return cur_next


## Raises people_state["next_id"] above all existing resident IDs (town + outpost + legacy saves).
static func raise_resident_floor(people_state: Dictionary, existing_rids: Array) -> int:
	var floor_id: int = maxi(1, int(people_state.get("next_id", 1)))
	for raw_v in existing_rids:
		var rid: int = int(raw_v)
		if rid >= floor_id:
			floor_id = rid + 1
	people_state["next_id"] = floor_id
	return floor_id


## Allocates or preserves a monotonic persistent pet_id in pet_state and id_state.
static func allocate_pet_id(pet_state: Dictionary, id_state: Dictionary) -> int:
	var existing: int = int(pet_state.get("pet_id", 0))
	var cur_next: int = maxi(1, int(id_state.get("next_pet_id", 1)))
	if existing > 0:
		id_state["next_pet_id"] = maxi(cur_next, existing + 1)
		return existing
	pet_state["pet_id"] = cur_next
	id_state["next_pet_id"] = cur_next + 1
	return cur_next


## Allocates an ephemeral per-session runtime node ID (never persisted to save files).
static func allocate_runtime_node_id(runtime_state: Dictionary) -> int:
	var cur: int = maxi(1, int(runtime_state.get("next_runtime_node_id", 1)))
	runtime_state["next_runtime_node_id"] = cur + 1
	return cur
