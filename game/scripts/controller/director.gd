## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: director. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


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
