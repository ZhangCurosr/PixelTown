## Godot 4.5+ · res://scripts/controller/sim_checkpoint.gd
## Fast-simulation checkpoint extension for state the regular save does not keep.
## Does: records/restores resident task state, timers, carries, resource-node links,
## building runtime counters, encounter timers, and the exact RNG stream state.
## Does not: write files, modify persistence.gd, or restore render-only visuals.
## Reads/writes: the scene's runtime fields plus a "sim_checkpoint" save key.
## Usage:
##   SimCheckpoint.augment(payload, ctrl)              # before writing a checkpoint
##   SimCheckpoint.prepare_before_load(ctrl, payload)  # before add_child(ctrl)
##   SimCheckpoint.restore(ctrl, payload)              # right after add_child(ctrl)
extends RefCounted

const ResidentSimulation = preload("res://scripts/controller/resident_simulation.gd")
const CHECKPOINT_KEY: String = "sim_checkpoint"
const VERSION: int = 1


## Adds the runtime checkpoint block to a save payload in place.
static func augment(payload: Dictionary, ctrl: Node) -> void:
	payload[CHECKPOINT_KEY] = _capture(ctrl)


## Restores entity-id allocation before persistence spawns saved buildings.
## Keeping the original first building id also keeps the daily resident digest stable.
static func prepare_before_load(ctrl: Node, payload: Dictionary) -> void:
	var cp: Dictionary = _checkpoint(payload)
	if cp.is_empty():
		return
	var first_building_id: int = int(cp.get("first_building_id", -1))
	if first_building_id > 0:
		ctrl.next_entity_id = first_building_id


## Restores every runtime field captured by augment(), then rebuilds leases and RNG.
static func restore(ctrl: Node, payload: Dictionary) -> void:
	var cp: Dictionary = _checkpoint(payload)
	if cp.is_empty():
		return
	_restore_timers(ctrl, cp.get("timers", {}) as Dictionary)
	_restore_buildings(ctrl, cp.get("buildings", []) as Array)
	_remap_buildings(ctrl, cp.get("buildings", []) as Array)
	_restore_enemies(ctrl, cp.get("enemies", []) as Array)
	_restore_residents(ctrl, cp.get("residents", []) as Array)
	_restore_reservations(ctrl, cp.get("reservations", {}) as Dictionary)
	_restore_rng(ctrl, payload)


## Applies resident records through ResidentSimulation so the logic stays in one place.
static func _restore_residents(ctrl: Node, rows: Array) -> void:
	var by_rid: Dictionary = {}
	for v in ctrl.villagers:
		if is_instance_valid(v) and not bool(v.is_dead):
			by_rid[int(v.resident_id)] = v
	for row_v in rows:
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v
		var v: Node2D = by_rid.get(int(row.get("resident_id", 0)), null)
		if v == null:
			continue
		ResidentSimulation.restore_runtime(v, ctrl, row)


static func _checkpoint(payload: Dictionary) -> Dictionary:
	var cp: Dictionary = payload.get(CHECKPOINT_KEY, {}) if payload.get(CHECKPOINT_KEY) is Dictionary else {}
	if int(cp.get("version", 0)) != VERSION:
		return {}
	return cp


static func _capture(ctrl: Node) -> Dictionary:
	var first_building_id: int = -1
	for bid_v in ctrl.buildings.keys():
		var bid: int = int(bid_v)
		if first_building_id < 0 or bid < first_building_id:
			first_building_id = bid
	var rows: Array = []
	for v in ctrl.villagers:
		if is_instance_valid(v) and not bool(v.is_dead):
			rows.append(ResidentSimulation.capture_runtime(v, ctrl))
	return {
		"version": VERSION,
		"next_entity_id": int(ctrl.next_entity_id),
		"first_building_id": first_building_id,
		"timers": _capture_timers(ctrl),
		"buildings": _capture_buildings(ctrl),
		"enemies": _capture_enemies(ctrl),
		"residents": rows,
		"reservations": _capture_reservations(ctrl),
	}


static func _capture_timers(ctrl: Node) -> Dictionary:
	var queue: Array = []
	for entry_v in ctrl.active_spawn_queue:
		if not (entry_v is Dictionary):
			continue
		var entry: Dictionary = (entry_v as Dictionary).duplicate(true)
		var pos: Vector2 = entry.get("pos", Vector2.ZERO)
		entry["pos"] = [pos.x, pos.y]
		queue.append(entry)
	return {
		"celebration_buff_timer": float(ctrl.celebration_buff_timer),
		"drought_timer": float(ctrl.drought_timer),
		"blizzard_timer": float(ctrl.blizzard_timer),
		"villager_growth_timer": float(ctrl.villager_growth_timer),
		"event_timer": float(ctrl.event_timer),		"next_wave_timer": float(ctrl.next_wave_timer),
		"raid_warning_timer": float(ctrl.raid_warning_timer),
		"pending_raid_dir": str(ctrl.pending_raid_dir),
		"pending_raid_pos": [ctrl.pending_raid_pos.x, ctrl.pending_raid_pos.y],
		"pending_raid_count": int(ctrl.pending_raid_count),
		"pending_flank_pos": [ctrl.pending_flank_pos.x, ctrl.pending_flank_pos.y],
		"pending_flank_dir": str(ctrl.pending_flank_dir),
		"pending_has_flank": bool(ctrl.pending_has_flank),
		"pending_night_raid": bool(ctrl.pending_night_raid),
		"current_wave_is_night": bool(ctrl.current_wave_is_night),
		"current_wave_is_seasonal": bool(ctrl.current_wave_is_seasonal),
		"current_wave_title": str(ctrl.current_wave_title),
		"night_raid_checked": bool(ctrl._night_raid_checked),
		"jobs_dirty": bool(ctrl._jobs_dirty),
		"caravan_timer": float(ctrl.caravan_timer),		"hero_whirlwind_cd": float(ctrl.hero_whirlwind_cd),
		"hero_warcry_cd": float(ctrl.hero_warcry_cd),
		"hero_warcry_timer": float(ctrl.hero_warcry_timer),
		"hero_respawn_timer": float(ctrl.hero_respawn_timer),
		"upcoming_wave_plan": ctrl.upcoming_wave_plan.duplicate(true),
		"active_spawn_queue": queue,
	}


static func _restore_timers(ctrl: Node, data: Dictionary) -> void:
	if data.is_empty():
		return
	ctrl.celebration_buff_timer = float(data.get("celebration_buff_timer", ctrl.celebration_buff_timer))
	ctrl.drought_timer = float(data.get("drought_timer", ctrl.drought_timer))
	ctrl.blizzard_timer = float(data.get("blizzard_timer", ctrl.blizzard_timer))
	ctrl.villager_growth_timer = float(data.get("villager_growth_timer", ctrl.villager_growth_timer))
	ctrl.event_timer = float(data.get("event_timer", ctrl.event_timer))
	ctrl.next_wave_timer = float(data.get("next_wave_timer", ctrl.next_wave_timer))
	ctrl.raid_warning_timer = float(data.get("raid_warning_timer", ctrl.raid_warning_timer))
	ctrl.pending_raid_dir = str(data.get("pending_raid_dir", ctrl.pending_raid_dir))
	ctrl.pending_raid_pos = _pair_to_vec2(data.get("pending_raid_pos", []), ctrl.pending_raid_pos)
	ctrl.pending_raid_count = int(data.get("pending_raid_count", ctrl.pending_raid_count))
	ctrl.pending_flank_pos = _pair_to_vec2(data.get("pending_flank_pos", []), ctrl.pending_flank_pos)
	ctrl.pending_flank_dir = str(data.get("pending_flank_dir", ctrl.pending_flank_dir))
	ctrl.pending_has_flank = bool(data.get("pending_has_flank", ctrl.pending_has_flank))
	ctrl.pending_night_raid = bool(data.get("pending_night_raid", ctrl.pending_night_raid))
	ctrl.current_wave_is_night = bool(data.get("current_wave_is_night", ctrl.current_wave_is_night))
	ctrl.current_wave_is_seasonal = bool(data.get("current_wave_is_seasonal", ctrl.current_wave_is_seasonal))
	ctrl.current_wave_title = str(data.get("current_wave_title", ctrl.current_wave_title))
	ctrl._night_raid_checked = bool(data.get("night_raid_checked", ctrl._night_raid_checked))
	ctrl._jobs_dirty = bool(data.get("jobs_dirty", ctrl._jobs_dirty))
	ctrl.caravan_timer = float(data.get("caravan_timer", ctrl.caravan_timer))
	ctrl.hero_whirlwind_cd = float(data.get("hero_whirlwind_cd", ctrl.hero_whirlwind_cd))
	ctrl.hero_warcry_cd = float(data.get("hero_warcry_cd", ctrl.hero_warcry_cd))
	ctrl.hero_warcry_timer = float(data.get("hero_warcry_timer", ctrl.hero_warcry_timer))
	ctrl.hero_respawn_timer = float(data.get("hero_respawn_timer", ctrl.hero_respawn_timer))
	if data.get("upcoming_wave_plan") is Dictionary:
		ctrl.upcoming_wave_plan = (data["upcoming_wave_plan"] as Dictionary).duplicate(true)
	ctrl.active_spawn_queue.clear()
	if data.get("active_spawn_queue") is Array:
		for entry_v in data["active_spawn_queue"]:
			if not (entry_v is Dictionary):
				continue
			var entry: Dictionary = (entry_v as Dictionary).duplicate(true)
			entry["pos"] = _pair_to_vec2(entry.get("pos", []), Vector2.ZERO)
			ctrl.active_spawn_queue.append(entry)


static func _capture_buildings(ctrl: Node) -> Array:
	var rows: Array = []
	for bid_v in ctrl.buildings.keys():
		var b: Dictionary = ctrl.buildings[bid_v]
		var cell: Vector2i = b["cell"]
		rows.append({
			"id": int(bid_v),
			"cx": cell.x,
			"cy": cell.y,
			"type": str(b.get("type", "")),
			"hp": float(b.get("hp", 0.0)),
			"on_fire": bool(b.get("on_fire", false)),
			"prod_timer": float(b.get("prod_timer", 0.0)),
			"fire_timer": float(b.get("fire_timer", 0.0)),
			"is_irrigated": bool(b.get("is_irrigated", false)),
			"crop_id": str(b.get("crop_id", "")),
			"auto_crop": bool(b.get("auto_crop", true)),
			"target_mode": int(b.get("target_mode", 0)),
		})
	return rows


static func _restore_buildings(ctrl: Node, rows: Array) -> void:
	for row_v in rows:
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v
		var cell := Vector2i(int(row.get("cx", 0)), int(row.get("cy", 0)))
		var bid: int = ctrl._find_building_by_cell_and_type(cell, str(row.get("type", "")))
		if bid == -1 or not ctrl.buildings.has(bid):
			continue
		var b: Dictionary = ctrl.buildings[bid]
		b["hp"] = float(row.get("hp", b.get("hp", 0.0)))
		b["on_fire"] = bool(row.get("on_fire", false))
		b["prod_timer"] = float(row.get("prod_timer", 0.0))
		b["fire_timer"] = float(row.get("fire_timer", 0.0))
		b["is_irrigated"] = bool(row.get("is_irrigated", false))
		if not str(row.get("crop_id", "")).is_empty():
			b["crop_id"] = str(row["crop_id"])
		b["auto_crop"] = bool(row.get("auto_crop", true))
		b["target_mode"] = int(row.get("target_mode", 0))
		var flame: Variant = b.get("flame")
		if flame is Node and is_instance_valid(flame):
			(flame as Node).visible = bool(b["on_fire"])
		if ctrl.has_method("_update_building_hp_visual"):
			ctrl._update_building_hp_visual(b)
	ctrl._irrigation_dirty = true


static func _capture_enemies(ctrl: Node) -> Array:
	var rows: Array = []
	for e in ctrl.enemies:
		if not is_instance_valid(e):
			continue
		rows.append({
			"species": str(e.species),
			"pos": [e.position.x, e.position.y],
			"hp": float(e.hp),
			"max_hp": float(e.max_hp),
			"attack_damage": float(e.attack_damage),
			"move_speed": float(e.move_speed),
			"armor": float(e.armor),
			"attack_timer": float(e.attack_timer),
			"attack_cooldown": float(e.attack_cooldown),
			"attack_range": float(e.attack_range),
			"prefers_villagers": bool(e.prefers_villagers),
			"is_ranged_siege": bool(e.is_ranged_siege),
			"is_elite": bool(e.is_elite),
			"ignite_chance": float(e.ignite_chance),
			"slow_timer": float(e.slow_timer),
			"slow_factor": float(e.slow_factor),
			"stun_timer": float(e.stun_timer),
		})
	return rows


## Rebuilds the building dictionary with the checkpoint's exact ids.
## Destroyed buildings leave gaps, so loaded ids can differ by more than a constant.
static func _remap_buildings(ctrl: Node, rows: Array) -> void:
	var id_map: Dictionary = {}
	for row_v in rows:
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v
		var cell := Vector2i(int(row.get("cx", 0)), int(row.get("cy", 0)))
		var bid: int = ctrl._find_building_by_cell_and_type(cell, str(row.get("type", "")))
		var saved_id: int = int(row.get("id", -1))
		if bid != -1 and saved_id > 0 and bid != saved_id:
			id_map[bid] = saved_id
	if id_map.is_empty():
		return
	var rebuilt: Dictionary = {}
	for bid_v in ctrl.buildings.keys():
		var bid: int = int(bid_v)
		var new_id: int = int(id_map.get(bid, bid))
		var b: Dictionary = ctrl.buildings[bid_v]
		b["id"] = new_id
		rebuilt[new_id] = b
	ctrl.buildings = rebuilt
	for cell_v in ctrl.occupancy.keys():
		var occ: int = int(ctrl.occupancy[cell_v])
		if occ > 0 and id_map.has(occ):
			ctrl.occupancy[cell_v] = int(id_map[occ])
	for btype_v in ctrl.buildings_by_type.keys():
		var bids: Array = ctrl.buildings_by_type[btype_v]
		for i in range(bids.size()):
			var mapped: int = int(id_map.get(int(bids[i]), int(bids[i])))
			bids[i] = mapped
	ctrl._bid_cell_cache.clear()
	for bid_v in ctrl.buildings.keys():
		ctrl._bid_cell_cache[int(bid_v)] = ctrl.buildings[bid_v]["cell"]
	var new_cache: Dictionary = {}
	for key_v in ctrl._neighborhood_cache.keys():
		new_cache[int(id_map.get(int(key_v), int(key_v)))] = ctrl._neighborhood_cache[key_v]
	ctrl._neighborhood_cache = new_cache
	var new_dirty: Dictionary = {}
	for key_v in ctrl._neighborhood_dirty_bids.keys():
		new_dirty[int(id_map.get(int(key_v), int(key_v)))] = true
	ctrl._neighborhood_dirty_bids = new_dirty
	for zone_v in ctrl.territory_zones:
		if not (zone_v is Dictionary):
			continue
		var zone: Dictionary = zone_v
		var zbid: int = int(zone.get("bid", -1))
		if id_map.has(zbid):
			zone["bid"] = int(id_map[zbid])
	var sel: int = int(ctrl.selected_building_id)
	if id_map.has(sel):
		ctrl.selected_building_id = int(id_map[sel])
	for v in ctrl.villagers:
		if not is_instance_valid(v):
			continue
		var vbid: int = int(v.job_building_id)
		if id_map.has(vbid):
			v.job_building_id = int(id_map[vbid])
	for g in ctrl.guards:
		if is_instance_valid(g):
			var gbid: int = int(g.home_building_id)
			if id_map.has(gbid):
				g.home_building_id = int(id_map[gbid])
	if ctrl.pet_state is Dictionary:
		var hbid: int = int(ctrl.pet_state.get("home_bid", -1))
		if id_map.has(hbid):
			ctrl.pet_state["home_bid"] = int(id_map[hbid])


static func _restore_enemies(ctrl: Node, rows: Array) -> void:	for row_v in rows:
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v
		var e: Node2D = ctrl.WILDLIFE_SCENE.instantiate()
		ctrl.entities_root.add_child(e)
		e.setup(ctrl, str(row.get("species", "boar")), _pair_to_vec2(row.get("pos", []), Vector2.ZERO), 1.0, 1.0, bool(row.get("is_elite", false)))
		e.max_hp = float(row.get("max_hp", e.max_hp))
		e.hp = clampf(float(row.get("hp", e.max_hp)), 0.01, e.max_hp)
		e.attack_damage = float(row.get("attack_damage", e.attack_damage))
		e.move_speed = float(row.get("move_speed", e.move_speed))
		e.armor = float(row.get("armor", e.armor))
		e.attack_timer = float(row.get("attack_timer", 0.0))
		e.attack_cooldown = float(row.get("attack_cooldown", e.attack_cooldown))
		e.attack_range = float(row.get("attack_range", e.attack_range))
		e.prefers_villagers = bool(row.get("prefers_villagers", e.prefers_villagers))
		e.is_ranged_siege = bool(row.get("is_ranged_siege", e.is_ranged_siege))
		e.ignite_chance = float(row.get("ignite_chance", e.ignite_chance))
		e.slow_timer = float(row.get("slow_timer", 0.0))
		e.slow_factor = float(row.get("slow_factor", 1.0))
		e.stun_timer = float(row.get("stun_timer", 0.0))
		e._update_hp_bar()
		ctrl.enemies.append(e)


static func _capture_reservations(ctrl: Node) -> Dictionary:
	var out: Dictionary = {}
	var reservations: Dictionary = ctrl.people_state.get("reservations", {}) if ctrl.people_state.get("reservations") is Dictionary else {}
	for key_v in reservations.keys():
		var key: String = str(key_v)
		var slots: Dictionary = (reservations[key_v] as Dictionary).duplicate(true) if reservations[key_v] is Dictionary else {}
		if not key.begins_with(ResidentSimulation.RESOURCE_LEASE_PREFIX):
			out[key] = slots
			continue
		var node_id: int = int(key.substr(ResidentSimulation.RESOURCE_LEASE_PREFIX.length()))
		out[key] = {"node": ResidentSimulation.node_ref(ctrl, node_id), "slots": slots}
	return out


static func _restore_reservations(ctrl: Node, data: Dictionary) -> void:
	var reservations: Dictionary = {}
	for key_v in data.keys():
		var key: String = str(key_v)
		var value: Dictionary = data[key_v] if data[key_v] is Dictionary else {}
		if not key.begins_with(ResidentSimulation.RESOURCE_LEASE_PREFIX):
			reservations[key] = value.duplicate(true)
			continue
		var ref: Dictionary = value.get("node", {}) if value.get("node") is Dictionary else {}
		var node_id: int = ResidentSimulation.find_node_id_by_ref(ctrl, ref)
		if node_id == -1:
			continue
		var slots: Dictionary = value.get("slots", {}) if value.get("slots") is Dictionary else {}
		reservations["%s%d" % [ResidentSimulation.RESOURCE_LEASE_PREFIX, node_id]] = slots.duplicate(true)
	ctrl.people_state["reservations"] = reservations


static func _restore_rng(ctrl: Node, payload: Dictionary) -> void:
	if ctrl.rng_streams == null or not ctrl.rng_streams.has_method("import_state"):
		return
	var exts: Dictionary = payload.get("extensions", {}) if payload.get("extensions") is Dictionary else {}
	var raw: Dictionary = exts.get("rng_streams", {}) if exts.get("rng_streams") is Dictionary else {}
	if not raw.is_empty():
		ctrl.rng_streams.import_state(raw, ctrl.world_seed)


static func _pair_to_vec2(raw: Variant, fallback: Vector2) -> Vector2:
	if raw is Array and (raw as Array).size() >= 2:
		return Vector2(float((raw as Array)[0]), float((raw as Array)[1]))
	return fallback
