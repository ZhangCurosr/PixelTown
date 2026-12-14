## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: pets. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")

const PET_QUIRKS: Array[String] = ["sunbathe", "chase_butterfly", "nap_hearth", "purr_patrol"]


## Rolls an isolated cosmetic pet behavior quirk using only the "pets" RNG stream.
static func roll_pet_quirk(scene: TownScene) -> String:
	if scene.rng_streams == null:
		return PET_QUIRKS[0]
	var idx: int = scene.rng_streams.randi_range_stream("pets", 0, PET_QUIRKS.size() - 1)
	return PET_QUIRKS[idx]


# --- Peaceful Town Animals & Cat Adoption (07-A..07-D) ---

static func _make_default_pet_state() -> Dictionary:
	return {
		"exists": false,
		"pet_id": 0,
		"name": "",
		"feed_count": 0,
		"last_fed_day": 0,
		"adopted": false,
		"companion_rid": 0,
		"home_cx": 0,
		"home_cy": 0,
		"home_house_cx": 0,
		"home_house_cy": 0,
		"home_is_campfire": false,
		"home_bid": -1,
	}


static func _reset_pet_state(scene: TownScene) -> void:
	for cnode in scene.town_cats:
		if is_instance_valid(cnode):
			cnode.queue_free()
	scene.town_cats.clear()
	for dnode in scene.town_ducks:
		if is_instance_valid(dnode):
			dnode.queue_free()
	scene.town_ducks.clear()
	scene.pet_state = _make_default_pet_state()


static func _ensure_cat_near_house(scene: TownScene, house_bid: int, house_cell: Vector2i) -> void:
	if scene.town_cats.size() >= 1:
		return
	if bool(scene.pet_state.get("exists", false)):
		return
	var spawn_cell := _find_cat_spawn_cell(scene, house_cell)
	if spawn_cell == Vector2i(999999, 999999):
		return
	scene.pet_state = {
		"exists": true,
		"pet_id": 0,
		"name": "",
		"feed_count": 0,
		"last_fed_day": 0,
		"adopted": false,
		"companion_rid": 0,
		"home_cx": spawn_cell.x,
		"home_cy": spawn_cell.y,
		"home_house_cx": house_cell.x,
		"home_house_cy": house_cell.y,
		"home_is_campfire": false,
		"home_bid": house_bid,
	}
	IdAllocator.allocate_pet_id(scene.pet_state, scene.id_state)
	_spawn_pet_cat_node(scene, spawn_cell)


static func _find_cat_spawn_cell(scene: TownScene, center: Vector2i) -> Vector2i:
	for r in range(1, 4):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := center + Vector2i(dx, dy)
				if int(scene.get_terrain_at(c)) == SurfaceRules.TERRAIN_WATER:
					continue
				if scene.occupancy.has(c) or scene.landmark_cell_index.has(c):
					continue
				return c
	if int(scene.get_terrain_at(center)) != SurfaceRules.TERRAIN_WATER:
		return center
	return Vector2i(999999, 999999)


static func _spawn_pet_cat_node(scene: TownScene, start_cell: Vector2i) -> void:
	if scene.town_cats.size() >= 1 or scene.entities_root == null:
		return
	var node: Node2D = scene.TOWN_ANIMAL_SCENE.instantiate()
	node.set_meta("runtime_node_id", IdAllocator.allocate_runtime_node_id(scene.runtime_id_state))
	scene.entities_root.add_child(node)
	var home_c := Vector2i(int(scene.pet_state.get("home_cx", start_cell.x)), int(scene.pet_state.get("home_cy", start_cell.y)))
	node.setup(scene, "cat", start_cell, home_c)
	scene.town_cats.append(node)
	_sync_cat_node_from_state(scene)


static func _sync_cat_node_from_state(scene: TownScene) -> void:
	if scene.town_cats.is_empty():
		return
	var cnode: Node2D = scene.town_cats[0]
	if not is_instance_valid(cnode):
		return
	cnode.pet_name = str(scene.pet_state.get("name", ""))
	cnode.adopted = bool(scene.pet_state.get("adopted", false))
	cnode.companion_rid = int(scene.pet_state.get("companion_rid", 0))
	cnode.home_cell = Vector2i(int(scene.pet_state.get("home_cx", 0)), int(scene.pet_state.get("home_cy", 0)))
	cnode.refresh_label()


static func _redirect_pet_home_to_campfire(scene: TownScene) -> void:
	if not bool(scene.pet_state.get("exists", false)):
		return
	var cf_ids: Array = scene.get_buildings_of_type("campfire")
	var cf_bid: int = int(cf_ids[0]) if not cf_ids.is_empty() else -1
	var target_cell: Vector2i = Vector2i.ZERO
	if cf_bid != -1 and scene.buildings.has(cf_bid):
		target_cell = scene.buildings[cf_bid]["cell"]
	var home_land: Vector2i = _find_cat_spawn_cell(scene, target_cell)
	if home_land == Vector2i(999999, 999999):
		home_land = target_cell
	scene.pet_state["home_bid"] = cf_bid
	scene.pet_state["home_house_cx"] = target_cell.x
	scene.pet_state["home_house_cy"] = target_cell.y
	scene.pet_state["home_is_campfire"] = true
	scene.pet_state["home_cx"] = home_land.x
	scene.pet_state["home_cy"] = home_land.y
	_sync_cat_node_from_state(scene)


static func _tick_town_animals(scene: TownScene, sim_dt: float) -> void:
	for cnode in scene.town_cats:
		if is_instance_valid(cnode):
			cnode.tick_animal(sim_dt)
	for dnode in scene.town_ducks:
		if is_instance_valid(dnode):
			dnode.tick_animal(sim_dt)


static func _sync_town_animals(scene: TownScene) -> void:
	if scene.entities_root == null or scene.camera == null:
		return
	# Clean invalid cat refs & ensure at most 1 cat when at least 1 house exists
	for i in range(scene.town_cats.size() - 1, -1, -1):
		if not is_instance_valid(scene.town_cats[i]):
			scene.town_cats.remove_at(i)
	while scene.town_cats.size() > 1:
		var extra: Node2D = scene.town_cats.pop_back()
		if is_instance_valid(extra):
			extra.queue_free()

	if scene.town_cats.is_empty():
		if bool(scene.pet_state.get("exists", false)):
			var hcell := Vector2i(int(scene.pet_state.get("home_cx", 0)), int(scene.pet_state.get("home_cy", 0)))
			_spawn_pet_cat_node(scene, hcell)
		elif scene.has_building_type("house"):
			var hids: Array = scene.get_buildings_of_type("house")
			if not hids.is_empty() and scene.buildings.has(int(hids[0])):
				var hb: Dictionary = scene.buildings[int(hids[0])]
				_ensure_cat_near_house(scene, int(hids[0]), hb["cell"])

	# Prune off-screen or bridge-overlapped ducks (transient, <= 3 on visible unlocked pure water)
	var ts := float(GameData.TILE_SIZE)
	var vp := scene.get_viewport_rect().size
	var half_w := (vp.x * 0.5) / maxf(0.25, scene.camera.zoom.x) + ts * 4.0
	var half_h := (vp.y * 0.5) / maxf(0.25, scene.camera.zoom.y) + ts * 4.0
	var cam_p := scene.camera.position

	for i in range(scene.town_ducks.size() - 1, -1, -1):
		var dnode: Node2D = scene.town_ducks[i]
		if not is_instance_valid(dnode):
			scene.town_ducks.remove_at(i)
			continue
		var dcell: Vector2i = scene._world_to_cell(dnode.position)
		var offscreen: bool = absf(dnode.position.x - cam_p.x) > half_w or absf(dnode.position.y - cam_p.y) > half_h
		var bad_water: bool = (int(scene.get_terrain_at(dcell)) != SurfaceRules.TERRAIN_WATER) or (not scene.surface_at(dcell).is_empty()) or (not scene.is_cell_unlocked(dcell))
		if offscreen or bad_water:
			dnode.queue_free()
			scene.town_ducks.remove_at(i)

	if scene.town_ducks.size() >= 3:
		return

	var min_c := int(floor((cam_p.x - half_w + ts * 2.0) / ts))
	var max_c := int(ceil((cam_p.x + half_w - ts * 2.0) / ts))
	var min_r := int(floor((cam_p.y - half_h + ts * 2.0) / ts))
	var max_r := int(ceil((cam_p.y + half_h - ts * 2.0) / ts))
	var water_cands: Array[Vector2i] = []
	for r in range(min_r, max_r + 1):
		for c in range(min_c, max_c + 1):
			var cell := Vector2i(c, r)
			if int(scene.get_terrain_at(cell)) == SurfaceRules.TERRAIN_WATER and scene.surface_at(cell).is_empty() and scene.is_cell_unlocked(cell):
				water_cands.append(cell)

	if water_cands.is_empty():
		return

	var stride: int = maxi(1, int(water_cands.size() / 4))
	var idx: int = 0
	while scene.town_ducks.size() < 3 and idx < water_cands.size():
		var chosen: Vector2i = water_cands[idx]
		var too_close: bool = false
		for d in scene.town_ducks:
			if d.position.distance_to(scene._cell_to_world(chosen)) < ts * 2.0:
				too_close = true
				break
		if not too_close:
			var dnode: Node2D = scene.TOWN_ANIMAL_SCENE.instantiate()
			scene.entities_root.add_child(dnode)
			dnode.setup(scene, "duck", chosen, chosen)
			scene.town_ducks.append(dnode)
		idx += stride


## Opens the cat feeding/adoption modal if a town cat exists.
static func open_pet_modal(scene: TownScene) -> void:
	if scene.pet_modal == null or not bool(scene.pet_state.get("exists", false)):
		return
	if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
		scene.tech_tree_modal.close()
	if scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open():
		scene.hero_garrison_modal.close()
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.close()
	if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
		scene.noble_rank_modal.close()
	if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
		scene.caravan_market_modal.close()
	if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
		scene.event_inbox_modal.close()
	if scene.landmark_modal != null and scene.landmark_modal.is_open():
		scene.landmark_modal.close()
	SfxManager.play_sfx("click", 0.04, -3.0)
	scene.pet_modal.open()


## Feeds the town cat 1 bread (max once per settled day); 3 feeds unlock adoption.
static func feed_pet_bread(scene: TownScene) -> Dictionary:
	if not bool(scene.pet_state.get("exists", false)):
		return {"ok": false, "reason": "镇里还没有猫咪"}
	if int(scene.pet_state.get("last_fed_day", 0)) >= scene.total_days_survived:
		return {"ok": false, "reason": "今天已经喂过面包了，明天再来吧！"}
	if not scene._consume_resources({"ration": 1}):
		return {"ok": false, "reason": "面包不足（需要 1 个面包）"}
	scene.pet_state["last_fed_day"] = scene.total_days_survived
	var new_cnt: int = int(scene.pet_state.get("feed_count", 0)) + 1
	scene.pet_state["feed_count"] = new_cnt
	if new_cnt >= 3:
		scene.pet_state["adopted"] = true
	scene._refresh_hud()
	scene._save_checkpoint()
	var msg: String = "喂食成功！第 %d 次投喂，已解锁领养与取名！" % new_cnt if new_cnt >= 3 else "喂食成功！累计 %d / 3 次。" % new_cnt
	return {"ok": true, "feed_count": new_cnt, "adopted": bool(scene.pet_state["adopted"]), "message": msg}


## Confirms cat name (trimmed 1..8 chars, pure text) and in-town companion resident_id.
static func confirm_pet_adoption(scene: TownScene, raw_name: String, comp_rid: int) -> Dictionary:
	if not bool(scene.pet_state.get("exists", false)) or not bool(scene.pet_state.get("adopted", false)):
		return {"ok": false, "reason": "需要先累计喂食 3 天面包才能领养"}
	var trimmed: String = raw_name.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "reason": "宠物名字不能为空，请输入 1~8 个字符"}
	if trimmed.length() > 8:
		return {"ok": false, "reason": "宠物名字过长，最多 8 个字符"}

	if comp_rid > 0:
		var comp_v: Node2D = scene.get_villager_by_resident_id(comp_rid)
		if comp_v == null or not is_instance_valid(comp_v) or bool(comp_v.is_dead):
			return {"ok": false, "reason": "选中的镇民已不在镇上，请重新选择"}
		if int(comp_v.state) == int(comp_v.State.ON_EXPEDITION):
			return {"ok": false, "reason": "镇民【%s】正在离镇远征中，不能指定为当前陪伴对象！" % str(comp_v.villager_name)}

	scene.pet_state["name"] = trimmed
	scene.pet_state["companion_rid"] = maxi(0, comp_rid)
	_sync_cat_node_from_state(scene)
	scene._save_checkpoint()
	return {"ok": true, "name": trimmed, "companion_rid": int(scene.pet_state["companion_rid"]), "message": "已命名【%s】并更新陪伴对象！" % trimmed}


static func _build_pet_save_dict(scene: TownScene) -> Dictionary:
	if not bool(scene.pet_state.get("exists", false)):
		return {}
	return {
		"exists": true,
		"pet_id": int(scene.pet_state.get("pet_id", 0)),
		"name": str(scene.pet_state.get("name", "")),
		"feed_count": int(scene.pet_state.get("feed_count", 0)),
		"last_fed_day": int(scene.pet_state.get("last_fed_day", 0)),
		"adopted": bool(scene.pet_state.get("adopted", false)),
		"companion_rid": int(scene.pet_state.get("companion_rid", 0)),
		"home_cx": int(scene.pet_state.get("home_cx", 0)),
		"home_cy": int(scene.pet_state.get("home_cy", 0)),
		"home_house_cx": int(scene.pet_state.get("home_house_cx", 0)),
		"home_house_cy": int(scene.pet_state.get("home_house_cy", 0)),
		"home_is_campfire": bool(scene.pet_state.get("home_is_campfire", false)),
	}


static func _hydrate_pet_from_data(scene: TownScene, data: Dictionary) -> void:
	scene.pet_state = _make_default_pet_state()
	var loaded_pet: bool = false
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("pet") is Dictionary and bool((exts["pet"] as Dictionary).get("exists", false)):
			var raw: Dictionary = exts["pet"]
			var hcell := Vector2i(int(raw.get("home_cx", 0)), int(raw.get("home_cy", 0)))
			var hhcell := Vector2i(int(raw.get("home_house_cx", hcell.x)), int(raw.get("home_house_cy", hcell.y)))
			var is_cf: bool = bool(raw.get("home_is_campfire", false))
			var crid: int = maxi(0, int(raw.get("companion_rid", 0)))
			if crid > 0:
				var cv: Node2D = scene.get_villager_by_resident_id(crid)
				if cv == null or not is_instance_valid(cv) or bool(cv.is_dead):
					crid = 0
			var resolved_bid: int = -1
			if is_cf:
				var cf_ids: Array = scene.get_buildings_of_type("campfire")
				resolved_bid = int(cf_ids[0]) if not cf_ids.is_empty() else -1
			else:
				resolved_bid = scene._find_building_by_cell_and_type(hhcell, "house")
			scene.pet_state = {
				"exists": true,
				"pet_id": int(raw.get("pet_id", 0)),
				"name": str(raw.get("name", "")).strip_edges().left(8),
				"feed_count": maxi(0, int(raw.get("feed_count", 0))),
				"last_fed_day": maxi(0, int(raw.get("last_fed_day", 0))),
				"adopted": bool(raw.get("adopted", false)),
				"companion_rid": crid,
				"home_cx": hcell.x,
				"home_cy": hcell.y,
				"home_house_cx": hhcell.x,
				"home_house_cy": hhcell.y,
				"home_is_campfire": is_cf,
				"home_bid": resolved_bid,
			}
			IdAllocator.allocate_pet_id(scene.pet_state, scene.id_state)
			loaded_pet = true
			if not is_cf and resolved_bid == -1:
				_redirect_pet_home_to_campfire(scene)
			_spawn_pet_cat_node(scene, Vector2i(int(scene.pet_state["home_cx"]), int(scene.pet_state["home_cy"])))

	if not loaded_pet and scene.has_building_type("house"):
		var hids: Array = scene.get_buildings_of_type("house")
		if not hids.is_empty() and scene.buildings.has(int(hids[0])):
			var hb: Dictionary = scene.buildings[int(hids[0])]
			_ensure_cat_near_house(scene, int(hids[0]), hb["cell"])
