## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: director. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const StoryDirectorTask = preload("res://intelligence/tasks/story_director.gd")


# ============================================================================
# Card 12: Situation-Aware Event Director & Snapshot History
# ============================================================================

static func _hydrate_director_from_data(scene: TownScene, data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("director") is Dictionary:
			scene.director_state = EventDirector.sanitize_state(exts["director"] as Dictionary, scene.villagers_lost, scene.total_days_survived)
			return
	scene.director_state = EventDirector.make_default_state(scene.villagers_lost, scene.total_days_survived)


static func _build_director_snapshot(scene: TownScene, cur_day: int, has_followup_today: bool) -> Dictionary:
	var in_town_pop: int = 0
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and v.state != v.State.ON_EXPEDITION:
			in_town_pop += 1

	var pending_reg: int = 0
	var pending: Array = scene.event_state.get("pending", [])
	for item in pending:
		if not (item is Dictionary):
			continue
		if bool(item.get("is_followup", false)):
			continue
		var peid: String = str(item.get("event_id", ""))
		if not peid.begins_with("family_"):
			pending_reg += 1

	return {
		"day": cur_day,
		"seed": scene.world_seed,
		"is_festival_day": scene.day_in_season == Festivals.CELEBRATION_DAY,
		"wheat": int(scene.resources.get("food", 0)),
		"bread": int(scene.resources.get("ration", 0)),
		"pop": in_town_pop,
		"gold": int(scene.resources.get("gold", 0)),
		"villagers_lost": scene.villagers_lost,
		"pending_regular_count": pending_reg,
		"has_followup_today": has_followup_today,
		"inbox_full": pending.size() >= scene.EVENT_PENDING_CAP,
	}


## Collects available residents, season, reachable plant spots, and reward pool for AI story quests.
static func build_ai_story_pools(scene: TownScene, plants_catalog: Array = [], reward_pool: Dictionary = {"blueprint": 1}) -> Dictionary:
	var rids: Array[int] = []
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and v.state != v.State.ON_EXPEDITION:
			rids.append(int(v.resident_id))

	var plants_by_id: Dictionary = {}
	var start_cell: Vector2i = scene._world_to_cell(scene.get_town_center_pos())
	for p_v in plants_catalog:
		if not (p_v is Dictionary):
			continue
		var p: Dictionary = p_v as Dictionary
		var pid: String = str(p.get("id", ""))
		if pid.is_empty():
			continue
		var pcell: Vector2i = p.get("cell", Vector2i.ZERO)
		var route: Array[Vector2i] = HaulRoute.find_route(scene, start_cell, pcell)
		var is_reach: bool = not route.is_empty() and bool(p.get("present", true))
		plants_by_id[pid] = {
			"id": pid,
			"cell": pcell,
			"reachable": is_reach,
		}

	return {
		"season_index": int(scene.season_index),
		"weather": str(scene.daily_weather_id),
		"resident_ids": rids,
		"plants_by_id": plants_by_id,
		"reward_pool": reward_pool.duplicate(true),
	}


## Routes AI-composed candidate back through EventDirector cooldown, pending cap, source dedup, and route check.
static func propose_and_enqueue_ai_story(
	scene: TownScene,
	pools: Dictionary,
	candidate_spec: Dictionary,
	source_key: String,
	ignore_cooldown: bool = false
) -> Dictionary:
	var composed: Dictionary = StoryDirectorTask.compose_story_candidate(pools, candidate_spec)
	if not bool(composed.get("ok", false)):
		return composed

	var pending: Array = scene.event_state.get("pending", [])
	if pending.size() >= scene.EVENT_PENDING_CAP:
		return {"ok": false, "reason": "pending_cap_reached", "fallback_to_director": true}

	if scene._has_event_source_key(source_key):
		return {"ok": false, "reason": "duplicate_source_key", "fallback_to_director": false}

	if not ignore_cooldown and not scene.director_state.is_empty():
		var last_reg: int = int(scene.director_state.get("last_regular_day", 0))
		if last_reg > 0 and (scene.total_days_survived - last_reg) < EventDirector.REGULAR_COOLDOWN_DAYS:
			return {"ok": false, "reason": "director_cooldown_active", "fallback_to_director": true}

	var q: Dictionary = composed["quest"]
	var ev_id: String = str(q["event_id"])
	var inst_id: int = scene.enqueue_event(source_key, ev_id, {"quest": q})
	if inst_id == -1:
		return {"ok": false, "reason": "enqueue_rejected", "fallback_to_director": true}
	return {"ok": true, "instance_id": inst_id, "event_id": ev_id, "fallback_to_director": false}
