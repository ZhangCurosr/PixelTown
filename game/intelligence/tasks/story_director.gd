## Godot 4.5+ · res://tests/test_ai_story_e2e.tscn
## Director dynamic quest composer strictly constrained to verified reachable locations, seasons,
## items, residents, and reward budgets; rejects unsolvable quests cleanly so director fallback stands.
extends RefCounted


## Validates and assembles a candidate story quest strictly from allowed world pools.
static func compose_story_candidate(pools: Dictionary, candidate_spec: Dictionary) -> Dictionary:
	var qid: String = str(candidate_spec.get("event_id", "scholar_botany"))
	var req_cid: int = int(candidate_spec.get("resident_id", 0))
	var valid_rids: Array = pools.get("resident_ids", []) if pools.get("resident_ids") is Array else []
	if req_cid <= 0 or not valid_rids.has(req_cid):
		return {"ok": false, "reason": "invalid_or_unavailable_resident", "fallback_to_director": true}

	var cur_season: int = int(pools.get("season_index", 0))
	var allowed_seasons: Array = candidate_spec.get("allowed_seasons", [0, 1]) if candidate_spec.get("allowed_seasons") is Array else [0, 1]
	if not allowed_seasons.has(cur_season):
		return {"ok": false, "reason": "wrong_season", "fallback_to_director": true}

	var required_plants: Array = candidate_spec.get("required_plants", []) if candidate_spec.get("required_plants") is Array else []
	var avail_plants: Dictionary = pools.get("plants_by_id", {}) if pools.get("plants_by_id") is Dictionary else {}
	var plant_cells: Array[Vector2i] = []
	if required_plants.is_empty():
		return {"ok": false, "reason": "missing_plant_requirements", "fallback_to_director": true}
	for pid_v in required_plants:
		var pid: String = str(pid_v)
		if not avail_plants.has(pid):
			return {"ok": false, "reason": "missing_plant:%s" % pid, "fallback_to_director": true}
		var pinfo: Dictionary = avail_plants[pid] as Dictionary
		if not bool(pinfo.get("reachable", false)):
			return {"ok": false, "reason": "unreachable_plant:%s" % pid, "fallback_to_director": true}
		var cell_v: Variant = pinfo.get("cell", Vector2i.ZERO)
		if cell_v is Vector2i:
			plant_cells.append(cell_v as Vector2i)

	var reward_id: String = str(candidate_spec.get("reward_id", "blueprint"))
	var reward_amt: int = maxi(1, int(candidate_spec.get("reward_amt", 1)))
	var rew_pool: Dictionary = pools.get("reward_pool", {}) if pools.get("reward_pool") is Dictionary else {}
	if int(rew_pool.get(reward_id, 0)) < reward_amt:
		return {"ok": false, "reason": "insufficient_reward_pool:%s" % reward_id, "fallback_to_director": true}

	return {
		"ok": true,
		"reason": "",
		"fallback_to_director": false,
		"quest": {
			"event_id": qid,
			"resident_id": req_cid,
			"season_index": cur_season,
			"required_plants": required_plants.duplicate(),
			"plant_cells": plant_cells,
			"reward": {reward_id: reward_amt},
		},
	}
