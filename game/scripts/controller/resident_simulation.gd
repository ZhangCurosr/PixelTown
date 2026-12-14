## Godot 4.5+ · res://scenes/entities/villager.tscn
## Resident simulation: needs, work decisions, task leases and carry delivery.
## Bridges resident nodes to the population and decision APIs. Both render modes supply world seconds.
extends RefCounted

const PopulationApi = preload("res://modules/population/population_api.gd")
const AgentAiApi = preload("res://modules/intelligence/agent_ai_api.gd")

const RESOURCE_LEASE_PREFIX: String = "node:"
const RESOURCE_LEASE_CAPACITY: int = 2


## Returns a deterministic resident-stream random float in [0,1), falling back to global RNG.
static func _randf(ctrl: Node) -> float:
	var streams: Variant = ctrl.get("rng_streams") if ctrl != null else null
	if streams != null and streams.has_method("randf_stream"):
		return float(streams.randf_stream("residents"))
	return randf()


## Returns a deterministic resident-stream random float in [from,to].
static func _randf_range(ctrl: Node, from_v: float, to_v: float) -> float:
	var streams: Variant = ctrl.get("rng_streams") if ctrl != null else null
	if streams != null and streams.has_method("randf_range_stream"):
		return float(streams.randf_range_stream("residents", from_v, to_v))
	return randf_range(from_v, to_v)


## Public wrappers for scene scripts that need deterministic resident-stream random values.
static func randf_unit(ctrl: Node) -> float:
	return _randf(ctrl)


static func randf_range_resident(ctrl: Node, from_v: float, to_v: float) -> float:
	return _randf_range(ctrl, from_v, to_v)


## Converts incoming simulation time + buffered offscreen time into one effective dt.
## Emergency interrupts always settle immediately and flush any buffered time exactly once.
static func resolve_settle_dt(tier: String, has_emergency: bool, accum_dt: float, sim_dt: float) -> Dictionary:
	var interval: float = PopulationApi.settle_interval_sec(tier)
	if has_emergency or interval <= 0.0:
		var flush_dt: float = sim_dt + maxf(0.0, accum_dt)
		return {"dt": flush_dt, "accum": 0.0, "flushed": accum_dt > 0.0}
	var next_accum: float = maxf(0.0, accum_dt) + sim_dt
	if next_accum < interval:
		return {"dt": 0.0, "accum": next_accum, "flushed": false}
	return {"dt": next_accum, "accum": 0.0, "flushed": false}


## Advances one resident: LOD settling, needs, decision/AI, delivery and view animation.
static func step(v: Node2D, ctrl: Node, sim_dt: float) -> void:
	if v == null or ctrl == null or sim_dt <= 0.0:
		return
	if v.state == v.State.ON_EXPEDITION or v.is_dead:
		return
	if v.has_method("advance_view_timers"):
		v.advance_view_timers(sim_dt)
	var tier: String = v._compute_lod_tier()
	if v.has_method("set_lod_tier"):
		v.set_lod_tier(tier)
	var settle: Dictionary = resolve_settle_dt(tier, v._has_emergency_interrupt(), v._lod_accum_dt, sim_dt)
	v._lod_accum_dt = float(settle["accum"])
	var eff_dt: float = float(settle["dt"])
	if eff_dt <= 0.0:
		return
	tick_needs(v, ctrl, eff_dt)
	if v.is_dead:
		return
	tick_ai(v, ctrl, eff_dt)


## Converts a large fast-forward span into equal nonzero substeps no larger than max_step.
static func substep_dts(total_sec: float, max_step: float) -> Array[float]:
	var out: Array[float] = []
	if total_sec <= 0.0:
		return out
	var step: float = clampf(max_step, 0.01, total_sec)
	var count: int = maxi(1, int(ceil(total_sec / step)))
	var dt: float = total_sec / float(count)
	for _i in range(count):
		out.append(dt)
	return out


## Returns a stable flat snapshot of one resident for daily summaries and parity checks.
static func snapshot_resident(v: Node2D) -> Dictionary:
	if v == null or not is_instance_valid(v):
		return {}
	return {
		"resident_id": int(v.resident_id),
		"name": str(v.villager_name),
		"state": str(v.State.keys()[int(v.state)]),
		"hunger": snappedf(float(v.hunger), 0.001),
		"thirst": snappedf(float(v.thirst), 0.001),
		"clothing_need": snappedf(float(v.clothing_need), 0.001),
		"entertainment_need": snappedf(float(v.entertainment_need), 0.001),
		"faith_need": snappedf(float(v.faith_need), 0.001),
		"energy": snappedf(float(v.energy), 0.001),
		"hp": snappedf(float(v.hp), 0.001),
		"pos_x": snappedf(float(v.position.x), 0.01),
		"pos_y": snappedf(float(v.position.y), 0.01),
		"carry_type": str(v.carry_type),
		"carry_amount": int(v.carry_amount),
		"job_building_id": int(v.job_building_id),
		"job_type": str(v.job_type),
		"ai_current_task_id": str(v.ai_current_task_id),
		"lod_tier": str(v._lod_tier),
	}


## Returns all residents sorted by stable resident_id.
static func snapshot_residents(ctrl: Node) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if ctrl == null:
		return rows
	for v in ctrl.villagers:
		if v is Node2D and is_instance_valid(v) and not bool(v.is_dead):
			rows.append(snapshot_resident(v))
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["resident_id"]) < int(b["resident_id"]))
	return rows


## Builds the lease key used to serialize access to one resource node.
static func resource_lease_key(node_id: int) -> String:
	return "%s%d" % [RESOURCE_LEASE_PREFIX, node_id]


## Extracts the numeric resource-node id from a lease key, or -1 for non-node keys.
static func node_id_from_lease(lease_key: String) -> int:
	if not lease_key.begins_with(RESOURCE_LEASE_PREFIX):
		return -1
	var raw: String = lease_key.substr(RESOURCE_LEASE_PREFIX.length())
	return int(raw) if raw.is_valid_int() else -1


## Extracts the resource-node id from an agent wait-state key such as "node_267".
static func _node_id_from_wait_key(wait_key: String) -> int:
	if not wait_key.begins_with("node_"):
		return -1
	var raw: String = wait_key.substr(5)
	return int(raw) if raw.is_valid_int() else -1


## Returns a JSON-safe identity for a resource node so save/load can relink by cell.
static func node_ref(ctrl: Node, node_id: int) -> Dictionary:
	if ctrl == null or node_id < 0 or not ctrl.resource_nodes.has(node_id):
		return {}
	var rn: Dictionary = ctrl.resource_nodes[node_id]
	var cell: Vector2i = rn["cell"]
	return {"cx": cell.x, "cy": cell.y, "type": str(rn.get("type", ""))}


## Resolves a node identity back to the current runtime id; -1 when the node is gone.
static func find_node_id_by_ref(ctrl: Node, ref: Dictionary) -> int:
	if ctrl == null or ref.is_empty():
		return -1
	var cell := Vector2i(int(ref.get("cx", 0)), int(ref.get("cy", 0)))
	var rtype: String = str(ref.get("type", ""))
	var occ: int = int(ctrl.occupancy.get(cell, 0))
	if occ < 0 and ctrl.resource_nodes.has(-occ):
		var direct: Dictionary = ctrl.resource_nodes[-occ]
		if rtype.is_empty() or str(direct.get("type", "")) == rtype:
			return -occ
	for rid_v in ctrl.resource_nodes.keys():
		var rn: Dictionary = ctrl.resource_nodes[rid_v]
		if (rn["cell"] as Vector2i) == cell and (rtype.is_empty() or str(rn.get("type", "")) == rtype):
			return int(rid_v)
	return -1


## Returns a JSON-safe identity for a building, re-linked by cell and type after load.
static func building_ref(ctrl: Node, building_id: int) -> Dictionary:
	if ctrl == null or building_id == -1 or not ctrl.buildings.has(building_id):
		return {}
	var b: Dictionary = ctrl.buildings[building_id]
	var cell: Vector2i = b["cell"]
	return {"cx": cell.x, "cy": cell.y, "type": str(b.get("type", ""))}


## Resolves a building identity to its current runtime id; -1 when it no longer exists.
static func find_building_id_by_ref(ctrl: Node, ref: Dictionary) -> int:
	if ctrl == null or ref.is_empty():
		return -1
	var cell := Vector2i(int(ref.get("cx", 0)), int(ref.get("cy", 0)))
	return int(ctrl._find_building_by_cell_and_type(cell, str(ref.get("type", ""))))


## Captures every resident field that affects future simulation ticks.
static func capture_runtime(v: Node2D, ctrl: Node) -> Dictionary:
	var waits: Array = []
	for key_v in v.ai_wait_state.keys():
		var info: Variant = v.ai_wait_state[key_v]
		var row: Dictionary = {"key": str(key_v)}
		if info is Dictionary:
			row["condition_ver"] = int((info as Dictionary).get("condition_ver", 0))
			row["since_sec"] = float((info as Dictionary).get("since_sec", 0.0))
		var wait_node: int = _node_id_from_wait_key(str(key_v))
		if wait_node != -1:
			row["node"] = node_ref(ctrl, wait_node)
		waits.append(row)
	var unreachable: Array = []
	for node_id_v in v._unreachable_nodes.keys():
		unreachable.append({
			"node": node_ref(ctrl, int(node_id_v)),
			"surface_version": int(v._unreachable_nodes[node_id_v]),
		})
	var route_cells: Array = []
	for cell in v._route_cells:
		route_cells.append([int(cell.x), int(cell.y)])
	return {
		"resident_id": int(v.resident_id),
		"pos": [float(v.position.x), float(v.position.y)],
		"target_pos": [float(v.target_pos.x), float(v.target_pos.y)],
		"state_id": int(v.state),
		"target_node": node_ref(ctrl, int(v.target_node_id)),
		"target_building": building_ref(ctrl, int(v.target_building_id)),
		"shelter_building": building_ref(ctrl, int(v.shelter_building_id)),
		"shelter_name": str(v.shelter_name),
		"job_building": building_ref(ctrl, int(v.job_building_id)),
		"reserved_node": node_ref(ctrl, node_id_from_lease(str(v.ai_reserved_slot))),
		"carry_type": str(v.carry_type),
		"carry_amount": int(v.carry_amount),
		"hunger": float(v.hunger),
		"thirst": float(v.thirst),
		"clothing_need": float(v.clothing_need),
		"entertainment_need": float(v.entertainment_need),
		"faith_need": float(v.faith_need),
		"energy": float(v.energy),
		"hp": float(v.hp),
		"is_sick": bool(v.is_sick),
		"is_hiding": bool(v.is_hiding),
		"work_timer": float(v.work_timer),
		"idle_timer": float(v.idle_timer),
		"strike_timer": float(v.strike_timer),
		"celebration_timer": float(v.celebration_timer),
		"warn_cooldown": float(v._warn_cooldown),
		"warmth_check_timer": float(v._warmth_check_timer),
		"has_warmth_cached": bool(v._has_warmth_cached),
		"lod_tier": str(v._lod_tier),
		"lod_accum_dt": float(v._lod_accum_dt),
		"ai_sim_clock_sec": float(v.ai_sim_clock_sec),
		"ai_next_reeval_time": float(v.ai_next_reeval_time),
		"ai_long_wait_sec": float(v.ai_long_wait_sec),
		"ai_current_task_id": str(v.ai_current_task_id),
		"ai_wait_state": waits,
		"unreachable_nodes": unreachable,
		"route_cells": route_cells,
		"route_idx": int(v._route_idx),
		"route_goal_cell": [int(v._route_goal_cell.x), int(v._route_goal_cell.y)],
		"route_surface_ver": int(v._route_surface_ver),
		"route_is_unreachable": bool(v._route_is_unreachable),
		"route_search_count": int(v.route_search_count),
	}


## Applies capture_runtime() so the next tick continues instead of restarting tasks.
static func restore_runtime(v: Node2D, ctrl: Node, data: Dictionary) -> void:
	if v == null or ctrl == null or data.is_empty():
		return
	v.position = _vec2_from_pair(data.get("pos", []), v.position)
	v.target_pos = _vec2_from_pair(data.get("target_pos", []), v.target_pos)
	v.target_node_id = find_node_id_by_ref(ctrl, data.get("target_node", {}) as Dictionary)
	v.target_building_id = find_building_id_by_ref(ctrl, data.get("target_building", {}) as Dictionary)
	v.shelter_building_id = find_building_id_by_ref(ctrl, data.get("shelter_building", {}) as Dictionary)
	v.shelter_name = str(data.get("shelter_name", v.shelter_name))

	var job_ref: Dictionary = data.get("job_building", {}) if data.get("job_building") is Dictionary else {}
	var job_bid: int = find_building_id_by_ref(ctrl, job_ref)
	if job_bid != -1:
		v.assign_job(job_bid, str(job_ref.get("type", v.job_type)))
	else:
		v.assign_job(-1, "")

	v.carry_type = str(data.get("carry_type", v.carry_type))
	v.carry_amount = maxi(0, int(data.get("carry_amount", v.carry_amount)))
	v.hunger = float(data.get("hunger", v.hunger))
	v.thirst = float(data.get("thirst", v.thirst))
	v.clothing_need = float(data.get("clothing_need", v.clothing_need))
	v.entertainment_need = float(data.get("entertainment_need", v.entertainment_need))
	v.faith_need = float(data.get("faith_need", v.faith_need))
	v.energy = float(data.get("energy", v.energy))
	v.hp = float(data.get("hp", v.hp))
	v.is_sick = bool(data.get("is_sick", v.is_sick))
	v.is_hiding = bool(data.get("is_hiding", v.is_hiding))
	v.work_timer = float(data.get("work_timer", v.work_timer))
	v.idle_timer = float(data.get("idle_timer", v.idle_timer))
	v.strike_timer = float(data.get("strike_timer", v.strike_timer))
	v.celebration_timer = float(data.get("celebration_timer", v.celebration_timer))
	v._warn_cooldown = float(data.get("warn_cooldown", v._warn_cooldown))
	v._warmth_check_timer = float(data.get("warmth_check_timer", v._warmth_check_timer))
	v._has_warmth_cached = bool(data.get("has_warmth_cached", v._has_warmth_cached))
	v._lod_tier = str(data.get("lod_tier", v._lod_tier))
	v._lod_accum_dt = float(data.get("lod_accum_dt", v._lod_accum_dt))
	v.ai_sim_clock_sec = float(data.get("ai_sim_clock_sec", v.ai_sim_clock_sec))
	v.ai_next_reeval_time = float(data.get("ai_next_reeval_time", v.ai_next_reeval_time))
	v.ai_long_wait_sec = float(data.get("ai_long_wait_sec", v.ai_long_wait_sec))
	v.ai_current_task_id = str(data.get("ai_current_task_id", v.ai_current_task_id))

	var wait_state: Dictionary = {}
	if data.get("ai_wait_state") is Array:
		for row_v in data["ai_wait_state"]:
			if not (row_v is Dictionary):
				continue
			var row: Dictionary = row_v
			var key: String = str(row.get("key", ""))
			if row.get("node") is Dictionary and not (row["node"] as Dictionary).is_empty():
				var node_id: int = find_node_id_by_ref(ctrl, row["node"] as Dictionary)
				if node_id == -1:
					continue
				key = "node_%d" % node_id
			if key.is_empty():
				continue
			wait_state[key] = {
				"condition_ver": int(row.get("condition_ver", 0)),
				"since_sec": float(row.get("since_sec", 0.0)),
			}
	v.ai_wait_state = wait_state

	v._unreachable_nodes.clear()
	if data.get("unreachable_nodes") is Array:
		for row_v in data["unreachable_nodes"]:
			if not (row_v is Dictionary):
				continue
			var row: Dictionary = row_v
			var node_id: int = find_node_id_by_ref(ctrl, row.get("node", {}) as Dictionary)
			if node_id != -1:
				v._unreachable_nodes[node_id] = int(row.get("surface_version", 0))

	v._route_cells.clear()
	if data.get("route_cells") is Array:
		for pair_v in data["route_cells"]:
			if pair_v is Array and (pair_v as Array).size() >= 2:
				v._route_cells.append(Vector2i(int((pair_v as Array)[0]), int((pair_v as Array)[1])))
	v._route_idx = int(data.get("route_idx", 0))
	v._route_goal_cell = _vec2i_from_pair(data.get("route_goal_cell", []), v._route_goal_cell)
	v._route_surface_ver = int(data.get("route_surface_ver", -1))
	v._route_is_unreachable = bool(data.get("route_is_unreachable", false))
	v.route_search_count = int(data.get("route_search_count", v.route_search_count))

	var reserved_ref: Dictionary = data.get("reserved_node", {}) if data.get("reserved_node") is Dictionary else {}
	var reserved_id: int = find_node_id_by_ref(ctrl, reserved_ref)
	v.ai_reserved_slot = resource_lease_key(reserved_id) if reserved_id != -1 else ""

	if bool(v.is_hiding) and v.has_method("_enter_hiding"):
		v._enter_hiding()
	elif not bool(v.is_hiding) and v.has_method("_reveal_from_hiding"):
		v._reveal_from_hiding()
	v.state = clampi(int(data.get("state_id", int(v.state))), 0, v.State.size() - 1)
	v._update_carry_visual()
	v._update_hp_visual()
	v._refresh_name_label()


static func _vec2_from_pair(raw: Variant, fallback: Vector2) -> Vector2:
	if raw is Array and (raw as Array).size() >= 2:
		return Vector2(float((raw as Array)[0]), float((raw as Array)[1]))
	return fallback


static func _vec2i_from_pair(raw: Variant, fallback: Vector2i) -> Vector2i:
	if raw is Array and (raw as Array).size() >= 2:
		return Vector2i(int((raw as Array)[0]), int((raw as Array)[1]))
	return fallback


## Reserves one task slot on a resource node. Returns false when all slots are taken by others.
static func claim_resource_lease(v: Node2D, ctrl: Node, node_id: int, capacity: int = RESOURCE_LEASE_CAPACITY) -> bool:
	if v == null or ctrl == null or node_id < 0:
		return false
	var reservations: Dictionary = ctrl.people_state.get("reservations", {}) if ctrl.people_state.get("reservations") is Dictionary else {}
	var key: String = resource_lease_key(node_id)
	var result: Dictionary = AgentAiApi.claim_slot(reservations, key, int(v.resident_id), 1, maxi(1, capacity))
	if bool(result.get("ok", false)):
		ctrl.people_state["reservations"] = reservations
		v.ai_reserved_slot = key
	return bool(result.get("ok", false))


## Releases this resident's resource-node lease and returns the freed quantity.
static func release_resource_lease(v: Node2D, ctrl: Node) -> int:
	if v == null or ctrl == null:
		return 0
	var reservations: Dictionary = ctrl.people_state.get("reservations", {}) if ctrl.people_state.get("reservations") is Dictionary else {}
	var freed: int = AgentAiApi.release_slot(reservations, str(v.ai_reserved_slot), int(v.resident_id))
	if freed > 0:
		ctrl.people_state["reservations"] = reservations
	v.ai_reserved_slot = ""
	return freed


## Releases every resource-node lease owned by residents that no longer exist.
static func prune_stale_resource_leases(ctrl: Node) -> int:
	if ctrl == null:
		return 0
	var alive: Dictionary = {}
	for v in ctrl.villagers:
		if is_instance_valid(v) and not bool(v.is_dead):
			alive[str(v.resident_id)] = true
	for r_v in ctrl.outpost_state.get("residents", []):
		if r_v is Dictionary:
			alive[str((r_v as Dictionary).get("resident_id", 0))] = true
	var reservations: Dictionary = ctrl.people_state.get("reservations", {}) if ctrl.people_state.get("reservations") is Dictionary else {}
	var freed_total: int = 0
	for key in reservations.keys():
		if not str(key).begins_with(RESOURCE_LEASE_PREFIX):
			continue
		var entry: Dictionary = reservations[key] if reservations[key] is Dictionary else {}
		for rid_key in entry.keys():
			if not alive.has(str(rid_key)):
				freed_total += maxi(0, int(entry[rid_key]))
				entry.erase(rid_key)
		if entry.is_empty():
			reservations.erase(key)
		else:
			reservations[key] = entry
	ctrl.people_state["reservations"] = reservations
	return freed_total


static func tick_needs(v: Node2D, ctrl: Node, dt: float) -> void:
	var season: Dictionary = GameData.SEASONS[ctrl.season_index]
	var diff_drain: float = float(GameData.get_difficulty_cfg()["drain_mult"])
	var has_warm_clothes: bool = v.clothing_need >= 35.0
	var food_rate: float = 1.25 * float(season["food_drain"]) * diff_drain
	if ctrl.season_index == 3 and has_warm_clothes:
		food_rate *= 0.75 # Warm clothes conserve v.energy & firewood in winter
	var thirst_rate: float = 1.45 * float(season["thirst_drain"]) * diff_drain
	if ctrl.drought_timer > 0.0:
		thirst_rate *= 1.45

	v.hunger = maxf(0.0, v.hunger - food_rate * dt)
	v.thirst = maxf(0.0, v.thirst - thirst_rate * dt)

	# Living needs: Clothing, Entertainment, Faith/Prayer
	var cloth_rate: float = (0.95 if ctrl.season_index == 3 else 0.45) * diff_drain
	var ent_rate: float = 0.46 * diff_drain
	var faith_rate: float = 0.42 * diff_drain
	v.clothing_need = maxf(0.0, v.clothing_need - cloth_rate * dt)
	v.entertainment_need = maxf(0.0, v.entertainment_need - ent_rate * dt)
	v.faith_need = maxf(0.0, v.faith_need - faith_rate * dt)

	if v._warn_cooldown > 0.0:
		v._warn_cooldown -= dt

	# Automatic eating when hungry
	if v.hunger < 38.0:
		if ctrl._consume_resources({"ration": 1}):
			v.hunger = minf(100.0, v.hunger + 72.0)
			v.energy = minf(v.max_energy, v.energy + 14.0)
			ctrl.adjust_morale(1.2)
		elif ctrl._consume_resources({"food": 2}):
			v.hunger = minf(100.0, v.hunger + 46.0)

	# Automatic drinking when thirsty
	if v.thirst < 38.0:
		if ctrl._consume_resources({"water": 2}):
			v.thirst = minf(100.0, v.thirst + 64.0)

	# Automatic dressing when clothing wears out
	if v.clothing_need < 42.0:
		if ctrl._consume_resources({"clothes": 1}):
			v.clothing_need = minf(100.0, v.clothing_need + 68.0)
			ctrl.adjust_morale(1.0)

	# Starvation / Dehydration damage
	if v.hunger <= 0.1:
		v._set_status("饥饿!", Color(1.0, 0.35, 0.3))
		ctrl.adjust_morale(-1.2 * dt)
		v.take_damage(3.4 * dt, "因食物短缺饿死", false)
		if v.is_dead:
			return
	elif v.thirst <= 0.1:
		v._set_status("脱水!", Color(1.0, 0.45, 0.25))
		ctrl.adjust_morale(-1.4 * dt)
		v.take_damage(4.2 * dt, "因水源枯竭脱水而亡", false)
		if v.is_dead:
			return

	# Winter freeze hazard if town lacks campfire/tavern warmth (throttled check)
	if not v.is_hiding and ctrl.season_index == 3:
		v._warmth_check_timer -= dt
		if v._warmth_check_timer <= 0.0:
			v._warmth_check_timer = 0.4
			v._has_warmth_cached = ctrl.has_warmth_coverage(v.position)
		if not v._has_warmth_cached:
			var freeze_dmg: float = (0.45 if has_warm_clothes else 1.8) * dt
			v.take_damage(freeze_dmg, "在严冬暴雪中冻僵", false)
			if v.is_dead:
				return
			var sick_chance: float = (0.006 if has_warm_clothes else 0.03) * dt
			if not v.is_sick and _randf(ctrl) < sick_chance:
				v.is_sick = true
				v._set_status("冻伤生病!", Color(0.6, 0.85, 1.0))

	if v.is_sick:
		v.energy = maxf(0.0, v.energy - 2.5 * dt)
		v.take_damage(1.1 * dt, "因伤病未及时医治离世", false)
		if v.is_dead:
			return


static func tick_ai(v: Node2D, ctrl: Node, dt: float) -> void:
	v.ai_sim_clock_sec += dt
	var speed_mult: float = ctrl.get_villager_speed_mult() * v.get_bond_speed_mult()
	if v.is_sick or v.hunger < 15.0 or v.thirst < 15.0:
		speed_mult *= 0.65
	var is_moving := false

	# Priority threat check: regular villagers NEVER fight enemies — they immediately flee to shelter!
	var near_enemy: Node2D = ctrl.find_nearest_enemy(v.position, 360.0)
	var threat_active: bool = (near_enemy != null) or ctrl.is_threat_active()
	if threat_active and v.state != v.State.FLEEING and v.state != v.State.HIDING:
		v._start_fleeing(near_enemy)

	match v.state:
		v.State.FLEEING:
			if not threat_active:
				v._exit_hiding_to_work()
			else:
				# Re-pick shelter if current target building was destroyed or caught fire
				if v.shelter_building_id != -1:
					var sb: Dictionary = ctrl.get_building_by_id(v.shelter_building_id)
					if sb.is_empty() or bool(sb.get("on_fire", false)):
						v._start_fleeing(near_enemy)
				var to_shelter: Vector2 = v.target_pos - v.position
				var dist_s: float = to_shelter.length()
				if dist_s <= 24.0:
					v._enter_hiding()
				else:
					var move_dir: Vector2 = to_shelter / dist_s
					# If an enemy is dangerously close along the path, veer away from the enemy while heading to shelter
					if near_enemy != null and is_instance_valid(near_enemy):
						var from_enemy: Vector2 = v.position - near_enemy.position
						var edist: float = from_enemy.length()
						if edist > 0.1 and edist < 140.0:
							var away: Vector2 = from_enemy / edist
							if (-away).dot(move_dir) > 0.2:
								var perp := Vector2(-away.y, away.x)
								if perp.dot(move_dir) < 0.0:
									perp = -perp
								move_dir = (away * 0.65 + perp * 0.55 + move_dir * 0.35).normalized()
					v.position += move_dir * v.move_speed * dt * speed_mult * 1.45
					if v.sprite != null and absf(move_dir.x) > 0.05:
						v.sprite.flip_h = move_dir.x < 0.0
					is_moving = true

		v.State.HIDING:
			if v.shelter_building_id != -1:
				var sb: Dictionary = ctrl.get_building_by_id(v.shelter_building_id)
				if sb.is_empty() or bool(sb.get("on_fire", false)):
					v._reveal_from_hiding()
					if threat_active:
						v._start_fleeing(near_enemy)
					else:
						v._exit_hiding_to_work()
					v._animate(dt, false)
					return
			if not threat_active:
				v._exit_hiding_to_work()
			else:
				v.energy = minf(v.max_energy, v.energy + dt * 6.0)
				v._set_status("躲避中", Color(0.55, 0.92, 1.0))

		v.State.CELEBRATING:
			v.celebration_timer -= dt
			var dist: float = v.position.distance_to(v.target_pos)
			if dist > 6.0:
				v._move_towards(v.target_pos, dt * speed_mult * 1.15)
				is_moving = true
			else:
				if v.sprite != null:
					v.sprite.position.y = -absf(sin(Time.get_ticks_msec() * 0.012 + float(v.get_instance_id() % 10))) * 7.0
			if v.celebration_timer <= 0.0:
				if v.sprite != null:
					v.sprite.position.y = 0.0
				v.state = v.State.IDLE
				v._set_status("")

		v.State.HEALING:
			var dist_h: float = v.position.distance_to(v.target_pos)
			if dist_h > 18.0:
				v._move_towards(v.target_pos, dt * speed_mult * 0.9)
				is_moving = true
			else:
				v.hp = minf(v.max_hp, v.hp + dt * 18.0)
				v.energy = minf(v.max_energy, v.energy + dt * 18.0)
				v.is_sick = false
				v._update_hp_visual()
				v._set_status("医馆疗伤", Color(0.55, 1.0, 0.72))
				if v.hp >= v.max_hp * 0.95:
					v.state = v.State.IDLE
					v._set_status("")

		v.State.RESTING:
			var dist_r: float = v.position.distance_to(v.target_pos)
			if dist_r > 14.0:
				v._move_towards(v.target_pos, dt * speed_mult * 0.9)
				is_moving = true
			else:
				var house_bonus: float = 1.45 if ctrl.has_house_nearby(v.position) else 1.0
				v.energy = minf(v.max_energy, v.energy + dt * 22.0 * house_bonus)
				if v.hunger > 25.0 and v.thirst > 25.0:
					v.hp = minf(v.max_hp, v.hp + dt * 4.5 * house_bonus)
				v._update_hp_visual()
				v._set_status("休息中", Color(0.85, 0.92, 1.0))
				if v.energy >= v.max_energy * 0.92 and v.hp >= v.max_hp * 0.8:
					v.state = v.State.IDLE
					v._set_status("")

		v.State.EXTINGUISHING:
			var bld: Dictionary = ctrl.get_building_by_id(v.target_building_id)
			if bld.is_empty() or not bool(bld.get("on_fire", false)):
				v.state = v.State.IDLE
				v._set_status("")
			else:
				var bpos: Vector2 = bld["world_pos"]
				if v.position.distance_to(bpos) > 36.0:
					v._move_towards(bpos, dt * speed_mult * 1.35)
					is_moving = true
				else:
					v.work_timer += dt
					if v.work_timer >= 0.9:
						v.work_timer = 0.0
						ctrl.extinguish_building(v.target_building_id, true)
						v.state = v.State.IDLE
						v._set_status("")

		v.State.REPAIRING:
			var bld: Dictionary = ctrl.get_building_by_id(v.target_building_id)
			if bld.is_empty() or float(bld.get("hp", 0)) >= float(bld.get("max_hp", 100)) * 0.98:
				v.state = v.State.IDLE
				v._set_status("")
			else:
				var bpos: Vector2 = bld["world_pos"]
				if v.position.distance_to(bpos) > 36.0:
					v._move_towards(bpos, dt * speed_mult * 1.1)
					is_moving = true
				else:
					v.work_timer += dt
					if v.sprite != null:
						v.sprite.rotation = sin(v.work_timer * 18.0) * 0.14
					if v.work_timer >= 1.1 / ctrl.get_gather_speed_mult():
						v.work_timer = 0.0
						if v.sprite != null:
							v.sprite.rotation = 0.0
						if not ctrl.villager_repair_building(v.target_building_id):
							v.state = v.State.IDLE
							v._set_status("")
						v.energy = maxf(0.0, v.energy - 6.0)

		v.State.STRIKING:
			v.strike_timer -= dt
			v._set_status("士气低落·罢工!", Color(1.0, 0.42, 0.35))
			if v.strike_timer <= 0.0 or ctrl.morale >= 38.0:
				v.state = v.State.IDLE
				v._set_status("")

		v.State.HAULING:
			if v.position.distance_to(v.target_pos) > 28.0:
				if v._follow_route_towards(v.target_pos, dt * speed_mult):
					is_moving = true
					v.ai_long_wait_sec = 0.0
					v.ai_wait_state.erase("hauling_dropoff")
				else:
					v.ai_long_wait_sec += dt
					AgentAiApi.mark_waiting_condition(v.ai_wait_state, "hauling_dropoff", int(ctrl.surface_version), v.ai_sim_clock_sec)
					v._set_status("等待路通", Color(1.0, 0.78, 0.36))
			else:
				v.ai_long_wait_sec = 0.0
				v.ai_wait_state.erase("hauling_dropoff")
				var carry_box := {"type": v.carry_type, "amount": v.carry_amount}
				v.carry_type = ""
				v.carry_amount = 0
				PopulationApi.deliver_carry(carry_box, ctrl.resources, ctrl.resource_cap, func(rtype: String, amt: int) -> void:
					ctrl.add_resource(rtype, amt, v.position)
				)
				v._clear_route_cache()
				v._update_carry_visual()
				v.state = v.State.IDLE
				v._set_status("")

		v.State.GATHERING:
			var rnode: Dictionary = ctrl.get_resource_node_by_id(v.target_node_id)
			if rnode.is_empty() or int(rnode.get("amount", 0)) <= 0:
				release_resource_lease(v, ctrl)
				v.target_node_id = -1
				v._clear_route_cache()
				v.state = v.State.IDLE
				v._set_status("")
			else:
				var rpos: Vector2 = rnode["world_pos"]
				if v.position.distance_to(rpos) > 32.0:
					if v._follow_route_towards(rpos, dt * speed_mult):
						is_moving = true
					else:
						var s_ver_fail: int = int(ctrl.surface_version)
						v._unreachable_nodes[v.target_node_id] = s_ver_fail
						AgentAiApi.mark_waiting_condition(v.ai_wait_state, "node_%d" % v.target_node_id, s_ver_fail, v.ai_sim_clock_sec)
						var alt_id: int = ctrl.find_best_reachable_resource_node_id(v.position, v._get_job_pref_res(), v._get_active_unreachable_nodes(), v.position)
						if alt_id != -1 and alt_id != v.target_node_id:
							release_resource_lease(v, ctrl)
							var alt_node: Dictionary = ctrl.get_resource_node_by_id(alt_id)
							var alt_cap: int = clampi(int(alt_node.get("amount", 1)) / 8, 1, RESOURCE_LEASE_CAPACITY)
							claim_resource_lease(v, ctrl, alt_id, alt_cap)
							v.target_node_id = alt_id
							v._clear_route_cache()
						else:
							release_resource_lease(v, ctrl)
							v.target_node_id = -1
							v._clear_route_cache()
							v.state = v.State.IDLE
							v._set_status("")
				else:
					v.work_timer += dt
					if v.sprite != null:
						v.sprite.rotation = sin(v.work_timer * 18.0) * 0.14
					if v.work_timer >= 1.55 / (ctrl.get_gather_speed_mult() * v.get_bond_speed_mult()):
						v.work_timer = 0.0
						if v.sprite != null:
							v.sprite.rotation = 0.0
						var harvested: Dictionary = ctrl.harvest_resource_node(v.target_node_id, 4)
						if not harvested.is_empty():
							v.carry_type = str(harvested["type"])
							v.carry_amount = int(harvested["amount"])
							var crit_ch: float = v.get_bond_crit_chance()
							if crit_ch > 0.0 and _randf(ctrl) < crit_ch:
								var bonus_amt := 2
								v.carry_amount += bonus_amt
								ctrl._spawn_floating_text("挚友丰收 +%d!" % bonus_amt, v.position + Vector2(0, -32), Color(1.0, 0.72, 0.86))
							v._update_carry_visual()
							v.energy = maxf(0.0, v.energy - 9.0)
							release_resource_lease(v, ctrl)
							v.target_pos = ctrl.get_nearest_dropoff_pos(v.position)
							v.state = v.State.HAULING
							v._set_status("搬运" + GameData.get_resource_name(v.carry_type))
						else:
							v.state = v.State.IDLE
							v._set_status("")

		v.State.IDLE, v.State.MOVING:
			if v.sprite != null:
				v.sprite.rotation = 0.0
			v.idle_timer -= dt
			if v.idle_timer <= 0.0:
				v.idle_timer = 0.35
				pick_next_task(v, ctrl)
			elif v.state == v.State.MOVING:
				if v.position.distance_to(v.target_pos) > 8.0:
					v._move_towards(v.target_pos, dt * speed_mult * 0.72)
					is_moving = true
				else:
					v.state = v.State.IDLE

	v._animate(dt, is_moving)


static func pick_next_task(v: Node2D, ctrl: Node) -> void:
	release_resource_lease(v, ctrl)
	# The residents tick publishes whether any building is on fire or damaged.
	# Outside that tick the keys are absent, so both searches run as before.
	var scan_flags: Dictionary = {}
	if ctrl.has_meta("_resident_damage_scan"):
		var flags_v: Variant = ctrl.get_meta("_resident_damage_scan")
		if flags_v is Dictionary:
			scan_flags = flags_v
	var any_fire: bool = bool(scan_flags.get("fire", true))
	var any_damage: bool = bool(scan_flags.get("damage", true))
	# 0. Safety first: if any threat is active, flee to shelter immediately (never fight!)
	var near_enemy: Node2D = ctrl.find_nearest_enemy(v.position, 360.0)
	if near_enemy != null or ctrl.is_threat_active():
		v._start_fleeing(near_enemy)
		return

	# 0b. Morale strike check when morale drops critically low
	if ctrl.morale < 30.0 and _randf(ctrl) < 0.45:
		v.state = v.State.STRIKING
		v.strike_timer = _randf_range(ctrl, 5.0, 9.0)
		v._set_status("士气低落·罢工!", Color(1.0, 0.42, 0.35))
		return

	# 1. Heal at clinic if sick or badly injured
	if (v.is_sick or v.hp < v.max_hp * 0.55) and ctrl.has_building_type("clinic"):
		v.target_pos = ctrl.get_nearest_building_pos("clinic", v.position)
		v.state = v.State.HEALING
		v._set_status("前往医馆", Color(0.55, 1.0, 0.72))
		return

	# Children stay near the town center to rest or play; they never work, repair, extinguish, or gather
	if v.is_child():
		if v.energy < 24.0:
			v.target_pos = ctrl.get_home_rest_pos(v.position)
			v.state = v.State.RESTING
			v._set_status("回家休息", Color(0.85, 0.92, 1.0))
			return
		var child_anchor: Vector2 = ctrl.get_town_center_pos()
		v.target_pos = child_anchor + Vector2(_randf_range(ctrl, -100.0, 100.0), _randf_range(ctrl, -80.0, 80.0))
		v.state = v.State.MOVING
		v._set_status("玩耍", Color(0.95, 0.92, 0.72))
		return

	# 2. Fire emergency
	var burning_id: int = ctrl.find_burning_building_id(v.position) if any_fire else -1
	if burning_id != -1 and int(ctrl.resources.get("water", 0)) >= 2:
		v.target_building_id = burning_id
		v.work_timer = 0.0
		v.state = v.State.EXTINGUISHING
		v._set_status("紧急灭火!", Color(0.45, 0.9, 1.0))
		return

	# 3. Repair damaged buildings when safe
	if ctrl.enemies.is_empty() and any_damage:
		var dmg_bid: int = ctrl.find_damaged_building_id(v.position)
		if dmg_bid != -1 and int(ctrl.resources.get("wood", 0)) >= 2:
			v.target_building_id = dmg_bid
			v.work_timer = 0.0
			v.state = v.State.REPAIRING
			v._set_status("修缮建筑", Color(0.95, 0.85, 0.45))
			return

	# 4. Rest if tired
	if v.energy < 24.0:
		v.target_pos = ctrl.get_home_rest_pos(v.position)
		v.state = v.State.RESTING
		v._set_status("回家休息", Color(0.85, 0.92, 1.0))
		return

	# 5-7. Normal work scored through AgentAiApi (need_gain + preference + commitment - travel_cost with hysteresis)
	var pref_res: String = v._get_job_pref_res()
	var normal_cands: Array[Dictionary] = []

	var tend_jb: Dictionary = {}
	var tend_pos: Vector2 = Vector2.ZERO
	if v.job_building_id != -1 and pref_res.is_empty():
		tend_jb = ctrl.get_building_by_id(v.job_building_id)
		if not tend_jb.is_empty() and not bool(tend_jb.get("on_fire", false)):
			tend_pos = tend_jb["world_pos"]
			normal_cands.append({
				"id": "work_tend",
				"label": v.get_job_title() + "值守",
				"need_gain": 16.0,
				"preference": 10.0,
				"travel_cost": clampf(v.position.distance_to(tend_pos) / 48.0, 0.0, 12.0),
				"feasible": true,
			})

	var search_origin: Vector2 = v.position
	if v.job_building_id != -1 and not pref_res.is_empty():
		var jb2: Dictionary = ctrl.get_building_by_id(v.job_building_id)
		if not jb2.is_empty():
			search_origin = jb2["world_pos"]
	var node_id: int = ctrl.find_best_resource_node_id(search_origin, pref_res, v._get_active_unreachable_nodes())
	var gather_node: Dictionary = {}
	if node_id != -1:
		gather_node = ctrl.get_resource_node_by_id(node_id)
		var gpos: Vector2 = gather_node.get("world_pos", v.position)
		var g_key := "node_%d" % node_id
		var g_feasible: bool = AgentAiApi.can_retry_wait(v.ai_wait_state, g_key, int(ctrl.surface_version))
		var lease_capacity: int = clampi(int(gather_node.get("amount", 1)) / 8, 1, RESOURCE_LEASE_CAPACITY)
		if g_feasible and not claim_resource_lease(v, ctrl, node_id, lease_capacity):
			g_feasible = false
		normal_cands.append({
			"id": "gather_res",
			"label": "采集资源",
			"need_gain": 24.0 if not pref_res.is_empty() else 20.0,
			"preference": 8.0 if not pref_res.is_empty() else 4.0,
			"travel_cost": clampf(v.position.distance_to(gpos) / 48.0, 0.0, 18.0),
			"feasible": g_feasible,
			"blocked_reason": "" if g_feasible else "waiting_condition_change" if not AgentAiApi.can_retry_wait(v.ai_wait_state, g_key, int(ctrl.surface_version)) else "task_reserved",
		})

	normal_cands.append({
		"id": "stroll",
		"label": "巡逻",
		"need_gain": 4.0,
		"preference": 2.0,
		"travel_cost": 1.0,
		"feasible": true,
	})

	var dec: Dictionary = AgentAiApi.decide_normal_work({
		"current_task_id": v.ai_current_task_id,
		"known_messages": v.ai_known_messages,
		"commitments": v.ai_commitments,
		"wait_state": v.ai_wait_state,
		"condition_version": int(ctrl.surface_version),
	}, normal_cands, v.ai_sim_clock_sec)
	v.decision_count += 1
	v.last_ai_decision = dec
	v.ai_next_reeval_time = float(dec.get("next_reeval_time", v.ai_sim_clock_sec + AgentAiApi.NORMAL_REEVAL_SEC))
	var chosen_id: String = str(dec.get("chosen_id", ""))
	if not chosen_id.is_empty():
		v.ai_current_task_id = chosen_id

	if chosen_id == "work_tend" and not tend_jb.is_empty():
		release_resource_lease(v, ctrl)
		v.target_pos = tend_pos + Vector2(_randf_range(ctrl, -34.0, 34.0), _randf_range(ctrl, -20.0, 26.0))
		v.state = v.State.MOVING
		v._set_status(v.get_job_title() + "值守")
		return

	if chosen_id == "gather_res" and node_id != -1:
		v.target_node_id = node_id
		v.work_timer = 0.0
		v.state = v.State.GATHERING
		var rtype := str(gather_node.get("type", "wood"))
		match rtype:
			"wood": v._set_status("伐木")
			"stone": v._set_status("采石")
			"ore": v._set_status("采铁矿")
			"gold_ore": v._set_status("采金矿")
			"crystal": v._set_status("采晶石")
			"berry": v._set_status("采浆果")
			_: v._set_status("采集")
		return

	# Fallback stroll near workplace or campfire/town center
	release_resource_lease(v, ctrl)
	var anchor: Vector2 = ctrl.get_town_center_pos()
	if v.job_building_id != -1:
		var jb3: Dictionary = ctrl.get_building_by_id(v.job_building_id)
		if not jb3.is_empty():
			anchor = jb3["world_pos"]
	v.target_pos = anchor + Vector2(_randf_range(ctrl, -110, 110), _randf_range(ctrl, -90, 90))
	v.state = v.State.MOVING
	v._set_status("巡逻")
