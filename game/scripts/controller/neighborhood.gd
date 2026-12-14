## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: neighborhood. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- Neighborhood Synergy & Dirty Cache (08-A..08-D) ---

static func _reset_neighborhood_cache(scene: TownScene) -> void:
	scene._neighborhood_cache.clear()
	scene._neighborhood_dirty_bids.clear()
	scene._bid_cell_cache.clear()
	scene._neighborhood_avg_score = 0.0
	scene._neighborhood_avg_dirty = true
	scene._neighborhood_recompute_count = 0


static func _invalidate_neighborhood_near(scene: TownScene, center_cell: Vector2i, radius: int = 3) -> void:
	for btype in ["house", "bakery"]:
		for bid in scene.get_buildings_of_type(btype):
			if scene.buildings.has(bid):
				var bc: Vector2i = scene.buildings[bid]["cell"]
				if Neighborhood.manhattan_dist(bc, center_cell) <= radius:
					scene._neighborhood_dirty_bids[bid] = true
	scene._neighborhood_avg_dirty = true


static func _invalidate_all_neighborhood(scene: TownScene) -> void:
	scene._neighborhood_cache.clear()
	scene._neighborhood_dirty_bids.clear()
	for btype in ["house", "bakery"]:
		for bid in scene.get_buildings_of_type(btype):
			scene._neighborhood_dirty_bids[bid] = true
	scene._neighborhood_avg_dirty = true


static func _collect_neighborhood_sources(scene: TownScene) -> Dictionary:
	var wh: Array[Vector2i] = []
	for bid in scene.get_buildings_of_type("warehouse"):
		if scene.buildings.has(bid):
			wh.append(scene.buildings[bid]["cell"])
	var sm: Array[Vector2i] = []
	for bid in scene.get_buildings_of_type("smelter"):
		if scene.buildings.has(bid):
			sm.append(scene.buildings[bid]["cell"])
	var fb: Array[Vector2i] = []
	for c_v in scene.surfaces.keys():
		if str((scene.surfaces[c_v] as Dictionary).get("type", "")) == "flowerbed":
			fb.append(c_v as Vector2i)
	return {"wh": wh, "sm": sm, "fb": fb}


static func _ensure_neighborhood_cache_ready(scene: TownScene) -> void:
	if not scene._neighborhood_dirty_bids.is_empty():
		var srcs: Dictionary = _collect_neighborhood_sources(scene)
		var wh: Array[Vector2i] = srcs["wh"]
		var sm: Array[Vector2i] = srcs["sm"]
		var fb: Array[Vector2i] = srcs["fb"]
		for bid_v in scene._neighborhood_dirty_bids.keys():
			var bid: int = int(bid_v)
			if not scene.buildings.has(bid):
				scene._neighborhood_cache.erase(bid)
				continue
			var b: Dictionary = scene.buildings[bid]
			scene._neighborhood_cache[bid] = Neighborhood.evaluate_building(str(b["type"]), b["cell"], wh, sm, fb)
			scene._neighborhood_recompute_count += 1
		scene._neighborhood_dirty_bids.clear()
		scene._neighborhood_avg_dirty = true

	if scene._neighborhood_avg_dirty:
		var h_list: Array = scene.get_buildings_of_type("house")
		if h_list.is_empty():
			scene._neighborhood_avg_score = 0.0
		else:
			var total_s: float = 0.0
			var cnt: int = 0
			for hbid in h_list:
				if scene.buildings.has(hbid):
					total_s += float((scene._neighborhood_cache.get(hbid, {}) as Dictionary).get("house_score", 0))
					cnt += 1
			scene._neighborhood_avg_score = total_s / float(cnt) if cnt > 0 else 0.0
		scene._neighborhood_avg_dirty = false


## Returns cached neighborhood evaluation for bid ("prod_mult", "house_score", "sources").
static func get_building_neighborhood_info(scene: TownScene, bid: int) -> Dictionary:
	_ensure_neighborhood_cache_ready(scene)
	if scene._neighborhood_cache.has(bid):
		return (scene._neighborhood_cache[bid] as Dictionary).duplicate(true)
	return {"prod_mult": 1.0, "house_score": 0, "sources": []}


## Returns the arithmetic mean of residential neighborhood scores across all houses (0.0 when no houses).
static func get_average_house_neighborhood_score(scene: TownScene) -> float:
	_ensure_neighborhood_cache_ready(scene)
	return scene._neighborhood_avg_score


## Returns read-only placement preview impact at cell without mutating buildings or caches.
static func get_neighborhood_preview_at(scene: TownScene, cand_type: String, cell: Vector2i) -> Dictionary:
	var srcs: Dictionary = _collect_neighborhood_sources(scene)
	var houses: Array[Dictionary] = []
	for hbid in scene.get_buildings_of_type("house"):
		if scene.buildings.has(hbid):
			houses.append({"id": hbid, "cell": scene.buildings[hbid]["cell"]})
	var bakeries: Array[Dictionary] = []
	for bbid in scene.get_buildings_of_type("bakery"):
		if scene.buildings.has(bbid):
			bakeries.append({"id": bbid, "cell": scene.buildings[bbid]["cell"]})
	return Neighborhood.preview_candidate(cand_type, cell, houses, bakeries, srcs["wh"], srcs["sm"], srcs["fb"])


## Independent full-scan neighborhood calculation oracle for E2E cache consistency tests.
static func compute_neighborhood_oracle_snapshot(scene: TownScene) -> Dictionary:
	var srcs: Dictionary = _collect_neighborhood_sources(scene)
	var per_bid: Dictionary = {}
	var sum_h: float = 0.0
	var cnt_h: int = 0
	for btype in ["house", "bakery"]:
		for bid in scene.get_buildings_of_type(btype):
			if scene.buildings.has(bid):
				var res: Dictionary = Neighborhood.evaluate_building(btype, scene.buildings[bid]["cell"], srcs["wh"], srcs["sm"], srcs["fb"])
				per_bid[int(bid)] = res
				if btype == "house":
					sum_h += float(res["house_score"])
					cnt_h += 1
	return {
		"per_bid": per_bid,
		"avg_house_score": sum_h / float(cnt_h) if cnt_h > 0 else 0.0,
	}
