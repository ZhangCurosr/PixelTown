## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: building index. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const LifeOps = preload("res://scripts/controller/resident_life.gd")
const PopulationApi = preload("res://modules/population/population_api.gd")
const TownEconomy = preload("res://scripts/controller/town_economy.gd")


static func _mark_territory_dirty(scene: TownScene) -> void:
	scene.territory_version += 1
	scene._unlocked_res_dirty = true
	if scene._settlement_ready:
		scene._check_landmark_discoveries(not scene._suppress_landmark_alerts)
		scene._sync_visible_resource_chunks(true)
		scene._sync_town_animals()
		if scene.world_renderer != null:
			scene.world_renderer.queue_redraw()


static func get_buildings_of_type(scene: TownScene, btype: String) -> Array:
	return scene.buildings_by_type.get(btype, [])


static func _index_building_add(scene: TownScene, bid: int, btype: String) -> void:
	if not scene.buildings_by_type.has(btype):
		scene.buildings_by_type[btype] = []
	(scene.buildings_by_type[btype] as Array).append(bid)
	if btype == "sprinkler" or btype == "farm" or btype == "orchard":
		scene._irrigation_dirty = true
	scene._jobs_dirty = true
	if scene.buildings.has(bid):
		var bcell: Vector2i = scene.buildings[bid]["cell"]
		scene._bid_cell_cache[bid] = bcell
		if btype in ["house", "bakery", "warehouse", "smelter"]:
			scene._neighborhood_dirty_bids[bid] = true
			scene._invalidate_neighborhood_near(bcell, 3)


static func _index_building_remove(scene: TownScene, bid: int, btype: String) -> void:
	if scene.buildings_by_type.has(btype):
		(scene.buildings_by_type[btype] as Array).erase(bid)
	if btype == "sprinkler" or btype == "farm" or btype == "orchard":
		scene._irrigation_dirty = true
	scene._jobs_dirty = true
	scene._neighborhood_cache.erase(bid)
	scene._neighborhood_dirty_bids.erase(bid)
	var has_c: bool = scene._bid_cell_cache.has(bid)
	var old_cell: Vector2i = scene._bid_cell_cache.get(bid, Vector2i.ZERO)
	if has_c:
		TownEconomy.close_for_building(scene, btype, old_cell)
	scene._bid_cell_cache.erase(bid)
	if has_c and btype in ["house", "bakery", "warehouse", "smelter"]:
		scene._invalidate_neighborhood_near(old_cell, 3)
	else:
		scene._neighborhood_avg_dirty = true


static func _sync_villager_jobs(scene: TownScene) -> void:
	scene._jobs_dirty = false
	var alive: Array[Node2D] = []
	var by_rid: Dictionary = {}
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			alive.append(v)
			if int(v.resident_id) > 0:
				by_rid[int(v.resident_id)] = v
	if alive.is_empty():
		return

	var claimed_bids: Dictionary = {}
	var claimed_rids: Dictionary = {}
	var valid_assignments: Array = []
	var raw_assigns: Array = scene.people_state.get("assignments", [])
	for entry in raw_assigns:
		if not (entry is Dictionary):
			continue
		var rid: int = int(entry.get("resident_id", 0))
		var btype: String = str(entry.get("type", ""))
		var cell := Vector2i(int(entry.get("cx", 0)), int(entry.get("cy", 0)))
		var bid: int = scene._find_building_by_cell_and_type(cell, btype)
		if bid == -1 or not by_rid.has(rid):
			continue
		if claimed_bids.has(bid) or claimed_rids.has(rid):
			continue
		var av: Node2D = by_rid[rid]
		# Child villagers never take workplace jobs (Manual or Auto)
		if av.is_child():
			av.assign_job(-1, "")
			continue
		claimed_bids[bid] = true
		claimed_rids[rid] = true
		av.assign_job(bid, btype)
		valid_assignments.append({"cx": cell.x, "cy": cell.y, "type": btype, "resident_id": rid})
	scene.people_state["assignments"] = valid_assignments

	# Build ordered workplace slots: pass 1 covers 1 slot per unique building type for max visual diversity,
	# pass 2 adds extra duplicate buildings of the same type if we have spare villagers.
	var slots: Array[Dictionary] = []
	var used_first_bids: Dictionary = {}
	for btype in VillagerAppearance.JOB_ASSIGN_PRIORITY:
		var bids: Array = get_buildings_of_type(scene, btype)
		for bid_v in bids:
			var bid := int(bid_v)
			if scene.buildings.has(bid):
				slots.append({"bid": bid, "type": btype})
				used_first_bids[bid] = true
				break
	for btype in VillagerAppearance.JOB_ASSIGN_PRIORITY:
		var bids2: Array = get_buildings_of_type(scene, btype)
		for bid_v in bids2:
			var bid := int(bid_v)
			if scene.buildings.has(bid) and not used_first_bids.has(bid):
				slots.append({"bid": bid, "type": btype})

	var unassigned_v: Array[Node2D] = []
	for v in alive:
		if v.is_child():
			v.assign_job(-1, "")
			continue
		if not claimed_rids.has(int(v.resident_id)):
			unassigned_v.append(v)

	var auto_slots_needed: int = unassigned_v.size()
	var auto_slots: Array[Dictionary] = []
	var auto_bid_set: Dictionary = {}
	for s in slots:
		var sbid := int(s["bid"])
		if claimed_bids.has(sbid):
			continue
		auto_slots.append(s)
		auto_bid_set[sbid] = str(s["type"])
		if auto_slots.size() >= auto_slots_needed:
			break

	var people: Array = []
	for v in unassigned_v:
		people.append(LifeOps.person(scene, v))
	var matched_bids: Dictionary = PopulationApi.match_life_jobs(people, auto_slots)

	for v in unassigned_v:
		var rid: int = int(v.resident_id)
		if rid <= 0 or not matched_bids.has(rid):
			continue
		var matched_bid: int = int(matched_bids[rid])
		if claimed_bids.has(matched_bid) or not auto_bid_set.has(matched_bid):
			continue
		var matched_type: String = str(auto_bid_set[matched_bid])
		if not ProfessionRules.is_tracked_job(matched_type):
			continue
		claimed_bids[matched_bid] = true
		claimed_rids[rid] = true
		v.assign_job(matched_bid, matched_type)

	var need_assign_v: Array[Node2D] = []
	for v in unassigned_v:
		if claimed_rids.has(int(v.resident_id)):
			continue
		var cur_bid: int = int(v.job_building_id)
		if cur_bid != -1 and auto_bid_set.has(cur_bid) and not claimed_bids.has(cur_bid):
			claimed_bids[cur_bid] = true
			v.assign_job(cur_bid, str(auto_bid_set[cur_bid]))
		else:
			need_assign_v.append(v)

	var free_slots: Array[Dictionary] = []
	for s in auto_slots:
		var sbid := int(s["bid"])
		if not claimed_bids.has(sbid):
			free_slots.append(s)

	for i in range(need_assign_v.size()):
		var v: Node2D = need_assign_v[i]
		if i < free_slots.size():
			v.assign_job(int(free_slots[i]["bid"]), str(free_slots[i]["type"]))
		else:
			v.assign_job(-1, "")


static func _get_cached_tex(cache: Dictionary, path: String) -> Texture2D:
	if cache.has(path):
		return cache[path]
	var tex: Texture2D = load(path)
	cache[path] = tex
	return tex
