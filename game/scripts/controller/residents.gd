## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: residents. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")
const ResidentSimulation = preload("res://scripts/controller/resident_simulation.gd")
const QueriesOps = preload("res://scripts/controller/queries.gd")


## Advances every living resident through the one shared scheduler tick.
## Returns the number of residents stepped, so callers can assert residents were not frozen.
static func tick_residents(scene: TownScene, sim_dt: float) -> int:
	if scene == null or sim_dt <= 0.0:
		return 0
	# Scan the building list once per tick so each resident decision can skip the
	# two full-list searches for fires and damage when neither can exist.
	# Damage is checked independently of fire: a burning damaged building can be
	# extinguished earlier in this tick, and later decisions must still repair it.
	var any_fire: bool = false
	var any_damage: bool = false
	for b_v in scene.buildings.values():
		var b: Dictionary = b_v
		if bool(b["on_fire"]):
			any_fire = true
		if QueriesOps.is_building_damaged(b):
			any_damage = true
		if any_fire and any_damage:
			break
	scene.set_meta("_resident_damage_scan", {"fire": any_fire, "damage": any_damage})
	var stepped: int = 0
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		v.sim_step(sim_dt)
		stepped += 1
	scene.set_meta("_resident_damage_scan", {})
	var day: int = int(scene.total_days_survived)
	if int(scene.get_meta("_last_resident_lease_prune_day", -1)) != day:
		scene.set_meta("_last_resident_lease_prune_day", day)
		ResidentSimulation.prune_stale_resource_leases(scene)
	return stepped


static func _spawn_villager(scene: TownScene, vname: String, pos: Vector2, trait_id: String = "", init_affinity: int = 0, p_resident_id: int = 0, p_talent_id: String = "", p_job_xp: Dictionary = {}, p_birth_day: int = -1, p_roll_needs: bool = true) -> Node2D:
	var rid: int = IdAllocator.allocate_resident_id(scene.people_state, p_resident_id)
	var chosen_talent: String = p_talent_id if ProfessionRules.TALENTS.has(p_talent_id) else ProfessionRules.roll_talent(scene.world_seed, rid)
	var v: Node2D = scene.VILLAGER_SCENE.instantiate()
	v.appearance_variant = scene.villagers.size()
	v.set_meta("runtime_node_id", IdAllocator.allocate_runtime_node_id(scene.runtime_id_state))
	scene.entities_root.add_child(v)
	v.setup(scene, vname, pos, trait_id, init_affinity, rid, chosen_talent, p_job_xp, p_birth_day, p_roll_needs)
	# Resident simulation is driven by WorldScheduler in every session, viewless or not.
	if scene.world_scheduler != null or scene.is_headless_sim:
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
