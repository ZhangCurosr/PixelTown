# Usage: var res := Neighborhood.evaluate_building("house", cell, warehouse_cells, smelter_cells, flowerbed_cells)
# Runtime: Godot 4.8 GDScript (pure static neighborhood evaluator; no scene or save dependencies).
# Does: Evaluates the 3 Manhattan-distance neighborhood rules (warehouse->bakery 1.10x, flowerbed->house +2, smelter->house -3)
# and computes read-only placement impact previews for existing neighboring buildings.
# Does not: Apply windmill or sprinkler bonuses, mutate building dictionaries, or touch save extensions.
class_name Neighborhood
extends RefCounted

const BAKERY_WAREHOUSE_RANGE: int = 3
const BAKERY_WAREHOUSE_MULT: float = 1.10
const HOUSE_FLOWERBED_RANGE: int = 2
const HOUSE_FLOWERBED_SCORE: int = 2
const HOUSE_SMELTER_RANGE: int = 3
const HOUSE_SMELTER_SCORE: int = -3


## Returns Manhattan grid distance between cells a and b.
static func manhattan_dist(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


## Evaluates one building's neighborhood effect from source coordinate snapshots.
static func evaluate_building(
	btype: String,
	cell: Vector2i,
	warehouse_cells: Array[Vector2i],
	smelter_cells: Array[Vector2i],
	flowerbed_cells: Array[Vector2i]
) -> Dictionary:
	var sources: Array[Dictionary] = []
	var house_score: int = 0
	var prod_mult: float = 1.0

	if btype == "bakery":
		var wh_hit: Dictionary = _find_closest_in_range(cell, warehouse_cells, BAKERY_WAREHOUSE_RANGE)
		if not wh_hit.is_empty():
			prod_mult = BAKERY_WAREHOUSE_MULT
			sources.append({
				"source_type": "warehouse",
				"label": "仓库",
				"cell": wh_hit["cell"],
				"dist": int(wh_hit["dist"]),
				"effect": "产速×%.2f" % BAKERY_WAREHOUSE_MULT,
			})
	elif btype == "house":
		var fb_hit: Dictionary = _find_closest_in_range(cell, flowerbed_cells, HOUSE_FLOWERBED_RANGE)
		if not fb_hit.is_empty():
			house_score += HOUSE_FLOWERBED_SCORE
			sources.append({
				"source_type": "flowerbed",
				"label": "花坛",
				"cell": fb_hit["cell"],
				"dist": int(fb_hit["dist"]),
				"effect": "住宅分+%d" % HOUSE_FLOWERBED_SCORE,
			})
		var sm_hit: Dictionary = _find_closest_in_range(cell, smelter_cells, HOUSE_SMELTER_RANGE)
		if not sm_hit.is_empty():
			house_score += HOUSE_SMELTER_SCORE
			sources.append({
				"source_type": "smelter",
				"label": "炼铁炉",
				"cell": sm_hit["cell"],
				"dist": int(sm_hit["dist"]),
				"effect": "住宅分%d" % HOUSE_SMELTER_SCORE,
			})

	return {
		"prod_mult": prod_mult,
		"house_score": house_score,
		"sources": sources,
	}


## Computes a read-only preview for placing candidate_type ("house", "bakery", "warehouse", "smelter", or "flowerbed") at cell.
static func preview_candidate(
	candidate_type: String,
	cell: Vector2i,
	houses: Array[Dictionary],
	bakeries: Array[Dictionary],
	warehouse_cells: Array[Vector2i],
	smelter_cells: Array[Vector2i],
	flowerbed_cells: Array[Vector2i]
) -> Dictionary:
	var self_eval: Dictionary = {}
	var affected: Array[Dictionary] = []
	var impact_lines: Array[String] = []

	if candidate_type == "house" or candidate_type == "bakery":
		self_eval = evaluate_building(candidate_type, cell, warehouse_cells, smelter_cells, flowerbed_cells)
		for src in self_eval.get("sources", []):
			var sc: Vector2i = src["cell"]
			affected.append({
				"cell": sc,
				"delta": HOUSE_FLOWERBED_SCORE if str(src["source_type"]) == "flowerbed" else (-3 if str(src["source_type"]) == "smelter" else 1),
				"is_positive": str(src["source_type"]) != "smelter",
			})
			impact_lines.append("%s (%d,%d 距%d格): %s" % [str(src["label"]), sc.x, sc.y, int(src["dist"]), str(src["effect"])])
	elif candidate_type == "smelter":
		var new_sm := smelter_cells.duplicate()
		if not new_sm.has(cell):
			new_sm.append(cell)
		var delta_total: int = 0
		for h in houses:
			var hc: Vector2i = h["cell"]
			if manhattan_dist(hc, cell) > HOUSE_SMELTER_RANGE:
				continue
			var before: int = int(evaluate_building("house", hc, warehouse_cells, smelter_cells, flowerbed_cells)["house_score"])
			var after: int = int(evaluate_building("house", hc, warehouse_cells, new_sm, flowerbed_cells)["house_score"])
			var diff: int = after - before
			if diff != 0:
				delta_total += diff
				affected.append({"cell": hc, "delta": diff, "is_positive": diff > 0})
		if not affected.is_empty():
			impact_lines.append("建炉将影响 %d 户（合计 %+d 分）" % [affected.size(), delta_total])
	elif candidate_type == "flowerbed":
		var new_fb := flowerbed_cells.duplicate()
		if not new_fb.has(cell):
			new_fb.append(cell)
		var delta_total: int = 0
		for h in houses:
			var hc: Vector2i = h["cell"]
			if manhattan_dist(hc, cell) > HOUSE_FLOWERBED_RANGE:
				continue
			var before: int = int(evaluate_building("house", hc, warehouse_cells, smelter_cells, flowerbed_cells)["house_score"])
			var after: int = int(evaluate_building("house", hc, warehouse_cells, smelter_cells, new_fb)["house_score"])
			var diff: int = after - before
			if diff != 0:
				delta_total += diff
				affected.append({"cell": hc, "delta": diff, "is_positive": diff > 0})
		if not affected.is_empty():
			impact_lines.append("摆花坛将提升 %d 户（合计 %+d 分）" % [affected.size(), delta_total])
	elif candidate_type == "warehouse":
		var new_wh := warehouse_cells.duplicate()
		if not new_wh.has(cell):
			new_wh.append(cell)
		for bk in bakeries:
			var bc: Vector2i = bk["cell"]
			if manhattan_dist(bc, cell) > BAKERY_WAREHOUSE_RANGE:
				continue
			var before_m: float = float(evaluate_building("bakery", bc, warehouse_cells, smelter_cells, flowerbed_cells)["prod_mult"])
			var after_m: float = float(evaluate_building("bakery", bc, new_wh, smelter_cells, flowerbed_cells)["prod_mult"])
			if after_m > before_m + 0.001:
				affected.append({"cell": bc, "delta": 1, "is_positive": true})
		if not affected.is_empty():
			impact_lines.append("建仓将加速 %d 座面包房（产速×%.2f）" % [affected.size(), BAKERY_WAREHOUSE_MULT])

	return {
		"self": self_eval,
		"affected": affected,
		"lines": impact_lines,
		"summary": "；".join(impact_lines),
	}


static func _find_closest_in_range(origin: Vector2i, pool: Array[Vector2i], max_dist: int) -> Dictionary:
	var best_cell := Vector2i.ZERO
	var best_dist: int = 999999
	var found: bool = false
	for c in pool:
		var d: int = manhattan_dist(origin, c)
		if d > max_dist:
			continue
		if not found or _is_better_tie(c, d, best_cell, best_dist):
			best_cell = c
			best_dist = d
			found = true
	if not found:
		return {}
	return {"cell": best_cell, "dist": best_dist}


static func _is_better_tie(c: Vector2i, d: int, best_c: Vector2i, best_d: int) -> bool:
	if d < best_d:
		return true
	if d > best_d:
		return false
	if c.x != best_c.x:
		return c.x < best_c.x
	return c.y < best_c.y
