## Godot 4.5+ · res://tests/test_ai_plan_e2e.tscn
## Natural-language construction & road planner: AI extracts constraints only; code computes feasible cells,
## costs, capacity, missing-metric duration labels, conflict reasons, and strict pre-commit invalidation.
extends RefCounted

const DEFAULT_UNKNOWN_DURATION := "未知（当前建造为即时落成，无工期字段）"


## Extracts structured constraints from natural language without letting the model choose coordinates or edit state.
static func extract_constraints(natural_prompt: String, model_extract_fn: Callable = Callable()) -> Dictionary:
	var prompt: String = natural_prompt.strip_edges()
	var c := _deterministic_extract(prompt)
	var model_used: bool = false
	var stripped_forbidden: Array[String] = []

	if model_extract_fn.is_valid():
		var raw: Variant = model_extract_fn.call(prompt)
		var parsed: Dictionary = {}
		if raw is Dictionary:
			parsed = (raw as Dictionary).duplicate(true)
		elif raw is String:
			var jp := JSON.new()
			if jp.parse(str(raw)) == OK and jp.data is Dictionary:
				parsed = (jp.data as Dictionary).duplicate(true)
		if not parsed.is_empty():
			model_used = true
			for bad_k in ["cells", "planned_cells", "coords", "coordinates", "mutate_scene", "auto_chop", "chop_forest", "execute_now"]:
				if parsed.has(bad_k):
					stripped_forbidden.append(bad_k)
					parsed.erase(bad_k)
			if parsed.has("building_type") and str(parsed["building_type"]) in ["house", "stone_road", "dirt_road"]:
				c["building_type"] = str(parsed["building_type"])
			if parsed.has("region") and str(parsed["region"]) in ["north", "south", "east", "west", "any"]:
				c["region"] = str(parsed["region"])
			if parsed.has("near_river"):
				c["near_river"] = bool(parsed["near_river"])
			if parsed.has("preserve_forest"):
				# Forest preservation stays true if requested by prompt OR model; never force-chops trees.
				c["preserve_forest"] = bool(c["preserve_forest"]) or bool(parsed["preserve_forest"])
			if parsed.has("target_pop_capacity") and int(parsed["target_pop_capacity"]) > 0:
				c["target_pop_capacity"] = int(parsed["target_pop_capacity"])
			if parsed.has("target_length") and int(parsed["target_length"]) > 0:
				c["target_length"] = int(parsed["target_length"])

	c["model_used"] = model_used
	c["model_picked_coords"] = false
	c["stripped_forbidden_fields"] = stripped_forbidden
	c["raw_prompt"] = prompt
	return c


static func _deterministic_extract(prompt: String) -> Dictionary:
	var low: String = prompt.to_lower()
	var btype: String = "house"
	if prompt.contains("泥路") or low.contains("dirt_road"):
		btype = "dirt_road"
	elif prompt.contains("道路") or prompt.contains("铺路") or prompt.contains("铺设") or prompt.contains("石板路") or low.contains("road"):
		if not prompt.contains("房") and not prompt.contains("容纳") and not low.contains("house"):
			btype = "stone_road"

	var region: String = "any"
	if prompt.contains("北") or low.contains("north"):
		region = "north"
	elif prompt.contains("南") or low.contains("south"):
		region = "south"
	elif prompt.contains("东") or low.contains("east"):
		region = "east"
	elif prompt.contains("西") or low.contains("west"):
		region = "west"

	var near_river: bool = prompt.contains("临河") or prompt.contains("靠河") or prompt.contains("河边") or low.contains("river")
	var preserve_forest: bool = prompt.contains("保留森林") or prompt.contains("不砍树") or prompt.contains("护林") or low.contains("forest") or true

	var num_val: int = _extract_first_positive_int(prompt)
	var target_pop: int = 0
	var target_len: int = 0
	if btype == "house":
		target_pop = num_val if num_val > 0 else 2
	else:
		target_len = num_val if num_val > 0 else 6

	return {
		"building_type": btype,
		"region": region,
		"near_river": near_river,
		"preserve_forest": preserve_forest,
		"target_pop_capacity": target_pop,
		"target_length": target_len,
	}


static func _extract_first_positive_int(text: String) -> int:
	var buf: String = ""
	for i in range(text.length()):
		var ch: String = text.substr(i, 1)
		if ch >= "0" and ch <= "9":
			buf += ch
		elif not buf.is_empty():
			break
	if buf.is_empty():
		return 0
	return maxi(0, int(buf))


## Computes a dry-run construction/road preview from an immutable world snapshot.
## Never mutates world state and never schedules forest clearing.
static func plan_from_snapshot(constraints: Dictionary, snapshot: Dictionary, plan_seq: int = 1) -> Dictionary:
	var btype: String = str(constraints.get("building_type", "house"))
	var region: String = str(constraints.get("region", "any"))
	var near_river: bool = bool(constraints.get("near_river", false))
	var preserve_forest: bool = bool(constraints.get("preserve_forest", true))
	var target_pop: int = int(constraints.get("target_pop_capacity", 0))
	var target_len: int = int(constraints.get("target_length", 0))

	var bdef: Dictionary = snapshot.get("building_def", {}) if snapshot.get("building_def") is Dictionary else {}
	var cost_def: Dictionary = bdef.get("cost", {}) if bdef.get("cost") is Dictionary else {}
	var def_wood: int = 16 if btype == "house" else (1 if btype == "dirt_road" else 0)
	var def_stone: int = 6 if btype == "house" else (2 if btype == "stone_road" else 0)
	var unit_wood: int = int(cost_def.get("wood", def_wood))
	var unit_stone: int = int(cost_def.get("stone", def_stone))
	var unit_pop: int = int(bdef.get("pop_cap", 2 if btype == "house" else 0))

	var required_buildings: int = 0
	var capacity_gain: int = 0
	if btype == "house":
		var per_house: int = maxi(1, unit_pop)
		required_buildings = ceili(float(maxi(1, target_pop)) / float(per_house))
		capacity_gain = required_buildings * per_house
	else:
		required_buildings = maxi(1, target_len)
		capacity_gain = 0

	var cost_wood: int = required_buildings * unit_wood
	var cost_stone: int = required_buildings * unit_stone

	var duration_label: String = DEFAULT_UNKNOWN_DURATION
	if bdef.has("build_duration_days") and float(bdef["build_duration_days"]) > 0.0:
		duration_label = "%.1f 天" % float(bdef["build_duration_days"])
	elif bdef.has("build_time") and float(bdef["build_time"]) > 0.0:
		duration_label = "%.1f 秒" % float(bdef["build_time"])

	var unlocked_cells: Array = snapshot.get("unlocked_cells", []) if snapshot.get("unlocked_cells") is Array else []
	var river_cells: Dictionary = snapshot.get("river_cells", {}) if snapshot.get("river_cells") is Dictionary else {}
	var adj_water: Dictionary = snapshot.get("adjacent_water_cells", {}) if snapshot.get("adjacent_water_cells") is Dictionary else {}
	var forest_cells: Dictionary = snapshot.get("forest_cells", {}) if snapshot.get("forest_cells") is Dictionary else {}
	var occupied_cells: Dictionary = snapshot.get("occupied_cells", {}) if snapshot.get("occupied_cells") is Dictionary else {}
	var landmark_cells: Dictionary = snapshot.get("landmark_cells", {}) if snapshot.get("landmark_cells") is Dictionary else {}
	var surface_cells: Dictionary = snapshot.get("surface_cells", {}) if snapshot.get("surface_cells") is Dictionary else {}

	var candidates: Array[Vector2i] = []
	var conflicts: Array[Dictionary] = []
	var forest_skipped: int = 0
	var region_river_matches: int = 0

	var sorted_cells: Array[Vector2i] = []
	for raw_c in unlocked_cells:
		if raw_c is Vector2i:
			sorted_cells.append(raw_c)
	sorted_cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da: int = a.x * a.x + a.y * a.y
		var db: int = b.x * b.x + b.y * b.y
		if da != db:
			return da < db
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)

	for cell in sorted_cells:
		if not _matches_region(cell, region):
			continue
		if near_river and not adj_water.has(cell):
			continue
		region_river_matches += 1
		if river_cells.has(cell):
			_append_conflict(conflicts, cell, "river")
			continue
		if forest_cells.has(cell):
			forest_skipped += 1
			_append_conflict(conflicts, cell, "forest_preserved")
			continue
		if occupied_cells.has(cell):
			_append_conflict(conflicts, cell, "occupied")
			continue
		if landmark_cells.has(cell):
			_append_conflict(conflicts, cell, "landmark")
			continue
		if surface_cells.has(cell):
			_append_conflict(conflicts, cell, "surface")
			continue
		candidates.append(cell)

	# For houses, preserve riverside & non-forest order; cap to required_buildings.
	var planned_cells: Array[Vector2i] = []
	for i in range(mini(required_buildings, candidates.size())):
		planned_cells.append(candidates[i])

	var res: Dictionary = snapshot.get("resources", {}) if snapshot.get("resources") is Dictionary else {}
	var avail_wood: int = int(res.get("wood", 0))
	var avail_stone: int = int(res.get("stone", 0))
	var short_wood: int = maxi(0, cost_wood - avail_wood)
	var short_stone: int = maxi(0, cost_stone - avail_stone)

	var blocked_constraints: Array[String] = []
	if candidates.size() < required_buildings:
		if region != "any":
			blocked_constraints.append("region:%s" % region)
		if near_river:
			blocked_constraints.append("near_river")
		if preserve_forest and forest_skipped > 0:
			blocked_constraints.append("preserve_forest")
		blocked_constraints.append("available_cells(%d/%d)" % [candidates.size(), required_buildings])
	if short_wood > 0:
		blocked_constraints.append("wood_shortage(%d)" % short_wood)
	if short_stone > 0:
		blocked_constraints.append("stone_shortage(%d)" % short_stone)

	var solvable: bool = blocked_constraints.is_empty()
	var explanation: String = "方案可行：可在严格保留森林的前提下规划 %d 处落位。" % required_buildings
	if not solvable:
		var reasons: Array[String] = []
		if candidates.size() < required_buildings:
			reasons.append("符合约束的空地仅 %d 格，需要 %d 格（已避让并保留森林 %d 格，不自动砍树）" % [
				candidates.size(), required_buildings, forest_skipped
			])
		if short_wood > 0:
			reasons.append("木材缺 %d（已有 %d / 需 %d）" % [short_wood, avail_wood, cost_wood])
		if short_stone > 0:
			reasons.append("石料缺 %d（已有 %d / 需 %d）" % [short_stone, avail_stone, cost_stone])
		explanation = "当前约束无解：" + "；".join(reasons)

	var sid: int = int(snapshot.get("session_id", 1))
	var sver: int = int(snapshot.get("surface_version", 1))
	return {
		"ok": solvable,
		"solvable": solvable,
		"status": "preview" if solvable else "unsolvable",
		"plan_id": "plan_%d_%d" % [sid, plan_seq],
		"request_id": "plan_req_%d_%d" % [sid, plan_seq],
		"constraints": constraints.duplicate(true),
		"building_type": btype,
		"required_buildings": required_buildings,
		"capacity_gain": capacity_gain,
		"cost_wood": cost_wood,
		"cost_stone": cost_stone,
		"estimated_duration": duration_label,
		"planned_cells": planned_cells,
		"available_candidate_count": candidates.size(),
		"forest_preserved_count": forest_skipped,
		"region_river_scanned": region_river_matches,
		"conflicts": conflicts,
		"blocked_constraints": blocked_constraints,
		"explanation": explanation,
		"snapshot_session_id": sid,
		"snapshot_surface_version": sver,
		"confirmed": false,
		"invalidated": false,
		"invalidation_reason": "",
	}


static func _matches_region(cell: Vector2i, region: String) -> bool:
	match region:
		"north":
			return cell.y < 0
		"south":
			return cell.y > 0
		"east":
			return cell.x > 0
		"west":
			return cell.x < 0
		_:
			return true


static func _append_conflict(conflicts: Array[Dictionary], cell: Vector2i, reason: String) -> void:
	if conflicts.size() >= 32:
		return
	conflicts.append({"cell": cell, "reason": reason})


## Validates whether a previously previewed plan can still be confirmed without touching any state.
static func validate_commit(
	plan: Dictionary,
	live_snapshot: Dictionary,
	settled_plan_ids: Dictionary
) -> Dictionary:
	if plan.is_empty():
		return {"ok": false, "reason": "no_active_plan", "invalidated": true}
	var req_id: String = str(plan.get("request_id", ""))
	if bool(plan.get("confirmed", false)) or settled_plan_ids.has(req_id):
		return {"ok": false, "reason": "already_confirmed", "invalidated": true}
	if not bool(plan.get("solvable", false)) or not bool(plan.get("ok", false)):
		return {"ok": false, "reason": "plan_unsolvable", "invalidated": true}

	var cur_sid: int = int(live_snapshot.get("session_id", 1))
	if cur_sid != int(plan.get("snapshot_session_id", -1)):
		return {"ok": false, "reason": "session_changed", "invalidated": true}

	var occupied: Dictionary = live_snapshot.get("occupied_cells", {}) if live_snapshot.get("occupied_cells") is Dictionary else {}
	var forest: Dictionary = live_snapshot.get("forest_cells", {}) if live_snapshot.get("forest_cells") is Dictionary else {}
	var river: Dictionary = live_snapshot.get("river_cells", {}) if live_snapshot.get("river_cells") is Dictionary else {}
	var surface_c: Dictionary = live_snapshot.get("surface_cells", {}) if live_snapshot.get("surface_cells") is Dictionary else {}
	var landmark_c: Dictionary = live_snapshot.get("landmark_cells", {}) if live_snapshot.get("landmark_cells") is Dictionary else {}

	var pcells: Array = plan.get("planned_cells", [])
	if pcells.size() < int(plan.get("required_buildings", 0)) or pcells.is_empty():
		return {"ok": false, "reason": "incomplete_planned_cells", "invalidated": true}

	for raw_c in pcells:
		var cell: Vector2i = raw_c
		if occupied.has(cell) or forest.has(cell) or river.has(cell) or surface_c.has(cell) or landmark_c.has(cell):
			return {
				"ok": false,
				"reason": "cell_occupied_after_preview",
				"conflict_cell": cell,
				"invalidated": true,
			}

	var res: Dictionary = live_snapshot.get("resources", {}) if live_snapshot.get("resources") is Dictionary else {}
	if int(res.get("wood", 0)) < int(plan.get("cost_wood", 0)) or int(res.get("stone", 0)) < int(plan.get("cost_stone", 0)):
		return {"ok": false, "reason": "insufficient_resources_after_preview", "invalidated": true}

	return {"ok": true, "reason": ""}
