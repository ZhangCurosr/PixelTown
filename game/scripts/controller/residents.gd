## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: residents. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")


static func _spawn_villager(scene: TownScene, vname: String, pos: Vector2, trait_id: String = "", init_affinity: int = 0, p_resident_id: int = 0, p_talent_id: String = "", p_job_xp: Dictionary = {}, p_birth_day: int = -1, p_roll_needs: bool = true) -> Node2D:
	var rid: int = IdAllocator.allocate_resident_id(scene.people_state, p_resident_id)
	var chosen_talent: String = p_talent_id if ProfessionRules.TALENTS.has(p_talent_id) else ProfessionRules.roll_talent(scene.world_seed, rid)
	var v: Node2D = scene.VILLAGER_SCENE.instantiate()
	v.appearance_variant = scene.villagers.size()
	v.set_meta("runtime_node_id", IdAllocator.allocate_runtime_node_id(scene.runtime_id_state))
	scene.entities_root.add_child(v)
	v.setup(scene, vname, pos, trait_id, init_affinity, rid, chosen_talent, p_job_xp, p_birth_day, p_roll_needs)
	if scene.is_headless_sim:
		v.set_process(false)
	scene.villagers.append(v)
	if scene.family_state.is_empty():
		scene.family_state = Households.make_default_state()
	var names_map: Dictionary = scene.family_state.get("names", {})
	names_map[str(rid)] = vname
	scene.family_state["names"] = names_map
	if p_birth_day >= 0:
		var bdays: Dictionary = scene.family_state.get("birth_days", {})
		bdays[str(rid)] = p_birth_day
		scene.family_state["birth_days"] = bdays
	scene._jobs_dirty = true
	return v
