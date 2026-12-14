## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: queries. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const ResourceSnapshot = preload("res://scripts/controller/resource_snapshot.gd")


# --- Helper Queries for AI ---

static func get_villager_speed_mult(scene: TownScene) -> float:
	var m := clampf(0.65 + scene.morale * 0.005, 0.62, 1.15)
	if scene.has_tech("tech_efficiency"):
		m += 0.12
	if scene.celebration_buff_timer > 0.0:
		m += 0.20
	if scene.season_index == 3:
		m *= 0.86
	return m


static func get_gather_speed_mult(scene: TownScene) -> float:
	var m := clampf(0.65 + scene.morale * 0.005, 0.62, 1.15)
	var ind_bonus := 0.0
	for b in scene.buildings.values():
		if b["type"] == "smelter":
			ind_bonus += 0.15 * float(int(b.get("level", 1)))
		elif b["type"] == "blacksmith":
			ind_bonus += 0.20 * float(int(b.get("level", 1)))
	m += minf(1.4, ind_bonus)
	var metal_mult := 2.0 if scene.has_tech("tech_metallurgy") else 1.0
	if int(scene.resources.get("iron", 0)) > 0:
		m += 0.12 * metal_mult
	if int(scene.resources.get("tools", 0)) > 0:
		m += 0.22 * metal_mult
	if scene._count_buildings("workshop") > 0:
		m += 0.25
	if scene.has_tech("tech_efficiency"):
		m += 0.25
	if scene.celebration_buff_timer > 0.0:
		m += 0.25
	return m


static func get_tower_damage_mult(scene: TownScene) -> float:
	var m := 1.0
	var bs_bonus := 0.0
	for b in scene.buildings.values():
		if b["type"] == "blacksmith":
			bs_bonus += 0.15 * float(int(b.get("level", 1)))
	m += minf(0.90, bs_bonus)
	if int(scene.resources.get("tools", 0)) > 0:
		m += 0.15
	if scene.has_tech("tech_piercing_arrows"):
		m += 0.25
	if scene.hero_warcry_timer > 0.0:
		m *= 1.35
	return m


static func has_warmth_coverage(scene: TownScene, wpos: Vector2) -> bool:
	for bt in ["campfire", "tavern", "house"]:
		var rad := 300.0 if bt != "house" else 140.0
		var rad_sq := rad * rad
		for bid in scene.get_buildings_of_type(bt):
			if scene.buildings.has(bid) and wpos.distance_squared_to(scene.buildings[bid]["world_pos"]) <= rad_sq:
				return true
	return false


static func has_house_nearby(scene: TownScene, wpos: Vector2) -> bool:
	for bid in scene.get_buildings_of_type("house"):
		if scene.buildings.has(bid) and wpos.distance_squared_to(scene.buildings[bid]["world_pos"]) <= 8100.0:
			return true
	return false


static func has_building_type(scene: TownScene, btype: String) -> bool:
	return not scene.get_buildings_of_type(btype).is_empty()


static func get_nearest_building_pos(scene: TownScene, btype: String, from_pos: Vector2) -> Vector2:
	var best := scene.get_town_center_pos()
	var best_d_sq := INF
	for bid in scene.get_buildings_of_type(btype):
		if not scene.buildings.has(bid):
			continue
		var bpos: Vector2 = scene.buildings[bid]["world_pos"]
		var d_sq := from_pos.distance_squared_to(bpos)
		if d_sq < best_d_sq:
			best_d_sq = d_sq
			best = bpos
	return best


static func get_building_by_id(scene: TownScene, bid: int) -> Dictionary:
	return scene.buildings.get(bid, {})


static func _economy_randf(scene: TownScene) -> float:
	if scene.rng_streams != null:
		return scene.rng_streams.randf_stream("economy")
	return randf()


static func get_resource_node_by_id(scene: TownScene, rid: int) -> Dictionary:
	return scene.resource_nodes.get(rid, {})


static func harvest_resource_node(scene: TownScene, rid: int, amount: int) -> Dictionary:
	if not scene.resource_nodes.has(rid):
		return {}
	var rn: Dictionary = scene.resource_nodes[rid]
	var raw_taken: int = mini(amount, int(rn["amount"]))
	rn["amount"] = int(rn["amount"]) - raw_taken
	var node_type: String = str(rn["type"])
	var yield_type := node_type
	var taken: int = raw_taken
	if node_type == "berry":
		yield_type = "food"
	elif node_type == "gold_ore":
		yield_type = "gold"
		taken = maxi(2, int(round(float(raw_taken) * 1.4))) if raw_taken > 0 else 0
	elif node_type == "crystal":
		yield_type = "ore" if _economy_randf(scene) < 0.6 else "stone"
		if raw_taken > 0 and _economy_randf(scene) < 0.18:
			scene.add_resource("blueprint", 1, (rn["world_pos"] as Vector2) + Vector2(0, -24))
			scene.show_alert("从晶石矿脉中采集到 1 份古代蓝图！", Color(0.45, 1.0, 0.92), 3.5)

	if raw_taken > 0:
		scene._record_collectible_harvest(node_type, raw_taken, rn["world_pos"] as Vector2)

	if is_instance_valid(rn["sprite"]):
		var spr: Sprite2D = rn["sprite"]
		var tw := scene.create_tween()
		tw.tween_property(spr, "rotation", 0.14, 0.06)
		tw.tween_property(spr, "rotation", 0.0, 0.08)
	if int(rn["amount"]) <= 0:
		ResourceSnapshot.note_depleted(scene, rn)
		var cell: Vector2i = rn["cell"]
		var cpos: Vector2i = rn.get("chunk", scene._cell_to_chunk(cell))
		scene.occupancy.erase(cell)
		if scene.chunk_resource_ids.has(cpos):
			(scene.chunk_resource_ids[cpos] as Array).erase(rid)
		if is_instance_valid(rn["node"]):
			(rn["node"] as Node).queue_free()
		scene.resource_nodes.erase(rid)
	return {"type": yield_type, "amount": taken}


static func find_burning_building_id(scene: TownScene, from_pos: Vector2) -> int:
	var best_id := -1
	var best_dist := INF
	var buildings := scene.buildings
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["on_fire"]):
			var d := from_pos.distance_to(b["world_pos"])
			if d < best_dist:
				best_dist = d
				best_id = int(bid)
	return best_id


## Returns true when a building's hp is below the repair threshold (90% of max).
## Shared by the repair scan and the residents tick flag so both use one rule.
static func is_building_damaged(b: Dictionary) -> bool:
	return float(b["hp"]) < float(b["max_hp"]) * 0.9


static func find_damaged_building_id(scene: TownScene, from_pos: Vector2) -> int:
	var best_id := -1
	var best_dist := INF
	var buildings := scene.buildings
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if not bool(b["on_fire"]) and is_building_damaged(b):
			var d := from_pos.distance_to(b["world_pos"])
			if d < best_dist:
				best_dist = d
				best_id = int(bid)
	return best_id


static func find_nearest_enemy(scene: TownScene, from_pos: Vector2, max_range: float) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	for e in scene.enemies:
		if is_instance_valid(e) and not e.is_queued_for_deletion():
			var d := from_pos.distance_to(e.position)
			if d < best_d:
				best_d = d
				best = e
	return best


static func find_priority_enemy(scene: TownScene, from_pos: Vector2, max_range: float, target_mode: int = 0) -> Node2D:
	# target_mode: 0=最近, 1=重甲/最高血量, 2=攻城兵/最快
	var best: Node2D = null
	var best_score := -INF
	for e in scene.enemies:
		if not is_instance_valid(e) or e.is_queued_for_deletion():
			continue
		var d := from_pos.distance_to(e.position)
		if d > max_range:
			continue
		var score := -d
		if target_mode == 1:
			score = float(e.hp) * 2.5 - d * 0.25
		elif target_mode == 2:
			var siege_bonus := 500.0 if e.species == "siege_bomber" else 0.0
			score = siege_bonus + float(e.move_speed) * 2.0 - d * 0.3
		if score > best_score:
			best_score = score
			best = e
	return best


static func find_nearest_guard(scene: TownScene, from_pos: Vector2, max_range: float) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	if scene.hero != null and is_instance_valid(scene.hero) and not scene.hero.is_queued_for_deletion() and not scene.hero.is_downed:
		var hd := from_pos.distance_to(scene.hero.position)
		if hd < best_d:
			best_d = hd
			best = scene.hero
	for g in scene.guards:
		if is_instance_valid(g) and not g.is_queued_for_deletion():
			var d := from_pos.distance_to(g.position)
			if d < best_d:
				best_d = d
				best = g
	return best


static func is_threat_active(scene: TownScene) -> bool:
	return (not scene.enemies.is_empty()) or (not scene.active_spawn_queue.is_empty()) or (scene.raid_warning_timer > 0.0)


static func find_nearest_shelter(scene: TownScene, from_pos: Vector2, threat_pos: Vector2 = Vector2.ZERO) -> Dictionary:
	# Prefer intact, non-burning civilian buildings (houses, campfire plaza, warehouse, church, tavern, clinic, etc.)
	# Exclude front-line walls, turrets, and barracks so villagers hide safely behind defenses.
	var best: Dictionary = {}
	var best_score := INF
	for bid in scene.buildings.keys():
		var b: Dictionary = scene.buildings[bid]
		var bt: String = str(b["type"])
		if scene._DEFENSE_BUILDING_SET.has(bt):
			continue
		if bool(b.get("on_fire", false)):
			continue
		var bpos: Vector2 = b["world_pos"]
		var d := from_pos.distance_to(bpos)
		var score := d
		if scene._PRIORITY_SHELTER_SET.has(bt):
			score -= 90.0
		# Prefer shelters farther away from the active threat so villagers don't run toward enemies
		if threat_pos != Vector2.ZERO:
			var threat_dist := bpos.distance_to(threat_pos)
			score -= clampf(threat_dist * 0.45, 0.0, 220.0)
			if threat_dist < 90.0:
				score += 240.0
		if score < best_score:
			best_score = score
			best = {
				"id": int(bid),
				"pos": bpos,
				"name": str(GameData.BUILDINGS.get(bt, {}).get("name", "建筑")),
			}
	if best.is_empty():
		var safe_pos := scene.get_town_center_pos()
		if threat_pos != Vector2.ZERO:
			var away := (from_pos - threat_pos)
			if away.length() > 1.0:
				safe_pos = from_pos + away.normalized() * 140.0
		return {"id": -1, "pos": safe_pos, "name": "安全区"}
	return best


static func find_nearest_villager(scene: TownScene, from_pos: Vector2, max_range: float) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and v.visible and not bool(v.get("is_hiding")):
			var d := from_pos.distance_to(v.position)
			if d < best_d:
				best_d = d
				best = v
	return best


static func find_nearest_building(scene: TownScene, from_pos: Vector2, prefer_defense: bool = false) -> Dictionary:
	var best: Dictionary = {}
	var best_score := INF
	for b in scene.buildings.values():
		var d := from_pos.distance_to(b["world_pos"])
		var score := d
		if prefer_defense and scene._DEFENSE_BUILDING_SET.has(str(b["type"])):
			score -= 160.0
		if score < best_score:
			best_score = score
			best = b
	return best
