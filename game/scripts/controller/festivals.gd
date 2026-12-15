## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: festivals. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- Seasonal Festivals (06-A..06-D) ---

## Returns the world anchor for plaza decorations: first alive campfire, or town center if none.
static func get_festival_plaza_center(scene: TownScene) -> Vector2:
	for bid in scene.get_buildings_of_type("campfire"):
		if scene.buildings.has(bid):
			return scene.buildings[bid]["world_pos"]
	return scene.get_town_center_pos()


## Ensures festival_state matches the active year & season without altering existing prep/settlement data.
static func _sync_festival_season_state(scene: TownScene) -> bool:
	var cur_key: String = Festivals.make_instance_key(scene.year, scene.season_index)
	if scene.festival_state.is_empty() or str(scene.festival_state.get("season_key", "")) != cur_key:
		var prev_settled: String = str(scene.festival_state.get("last_settled_key", ""))
		scene.festival_state = Festivals.make_season_state(scene.year, scene.season_index, scene.day_in_season, prev_settled)
		return true
	return false


## Returns read-only festival calendar snapshot for PastoralModal tab 3.
static func get_festival_calendar_snapshot(scene: TownScene) -> Dictionary:
	_sync_festival_season_state(scene)
	return {
		"year": scene.year,
		"season_index": scene.season_index,
		"day_in_season": scene.day_in_season,
		"state": scene.festival_state.duplicate(true),
	}


## Consumes the current season's full preparation batch (days 1-2 only, non-refundable).
static func prepare_current_festival(scene: TownScene) -> Dictionary:
	_sync_festival_season_state(scene)
	var chk: Dictionary = Festivals.get_prep_check(scene.season_index, scene.day_in_season, scene.festival_state, scene.resources)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "当前不可筹备"))}

	var fdef: Dictionary = Festivals.get_festival(scene.season_index)
	var cost: Dictionary = fdef.get("cost", {})
	if not scene._consume_resources(cost):
		return {"ok": false, "reason": "库存扣除失败"}

	scene.festival_state["prepared"] = true
	SfxManager.play_sfx("build", 0.05, -2.0)
	scene._refresh_hud()
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.refresh()
	scene._save_checkpoint()
	return {"ok": true, "reason": "", "season_key": str(scene.festival_state["season_key"])}


static func _settle_daily_festival(scene: TownScene) -> bool:
	var dirty: bool = _sync_festival_season_state(scene)
	var cur_key: String = Festivals.make_instance_key(scene.year, scene.season_index)
	var fdef: Dictionary = Festivals.get_festival(scene.season_index)

	if scene.day_in_season == Festivals.CELEBRATION_DAY:
		if str(scene.festival_state.get("last_settled_key", "")) == cur_key:
			return dirty
		scene.festival_state["last_settled_key"] = cur_key
		var is_prep: bool = bool(scene.festival_state.get("prepared", false))
		var reward: Dictionary = (fdef.get("reward", {}) as Dictionary).duplicate() if is_prep else {}
		var deltas: Dictionary = {}
		var morale_delta: float = 0.0

		if is_prep:
			var center_pos: Vector2 = get_festival_plaza_center(scene)
			for rk in reward.keys():
				var rkey: String = str(rk)
				var amt: int = int(reward[rk])
				if amt <= 0:
					continue
				if rkey == "morale":
					scene.adjust_morale(float(amt))
					morale_delta += float(amt)
				else:
					scene.add_resource(rkey, amt, center_pos)
					deltas[rkey] = amt
			scene.festival_state["result"] = "rewarded"
			scene.show_alert("【%s】开幕！筹备充分，全镇同庆（%s）！" % [str(fdef["name"]), str(fdef["reward_text"])], Color(1.0, 0.88, 0.42), 4.5)
		else:
			scene.festival_state["result"] = "skipped"
			scene.show_alert("【%s】今日举行，未提前筹备，全镇照常过节。" % str(fdef["name"]), Color(0.86, 0.88, 0.94), 3.5)

		_record_festival_history(scene, cur_key, fdef, is_prep, deltas, morale_delta)
		if scene.fx_root != null:
			scene.fx_root.queue_redraw()
		return true

	if scene.day_in_season >= Festivals.ENDED_START_DAY and str(scene.festival_state.get("result", "")).is_empty():
		scene.festival_state["result"] = "missed"
		scene.festival_state["last_settled_key"] = cur_key
		dirty = true

	if scene.fx_root != null:
		scene.fx_root.queue_redraw()
	return dirty


static func _record_festival_history(scene: TownScene, cur_key: String, fdef: Dictionary, is_prep: bool, deltas: Dictionary, morale_delta: float) -> void:
	if scene.event_state.is_empty():
		scene.event_state = scene._make_default_event_state(scene.total_days_survived, false)
	var src_key: String = "festival:%s" % cur_key
	var history: Array = scene.event_state.get("history", [])
	for item in history:
		if item is Dictionary and str(item.get("source_key", "")) == src_key:
			return
	var seq: int = int(scene.event_state.get("next_seq", 1))
	scene.event_state["next_seq"] = seq + 1
	history.append({
		"instance_id": seq,
		"event_id": "festival_%s" % str(fdef["id"]),
		"title": "节日：%s" % str(fdef["name"]),
		"option_id": "celebrated" if is_prep else "skipped",
		"option_label": "如期筹备过节" if is_prep else "未筹备平淡过节",
		"day": scene.total_days_survived,
		"source_key": src_key,
		"deltas": deltas,
		"morale_delta": morale_delta,
		"pending_rewards": {},
	})
	while history.size() > scene.EVENT_HISTORY_CAP:
		history.remove_at(0)
	scene.event_state["history"] = history


static func _build_festivals_save_dict(scene: TownScene) -> Dictionary:
	_sync_festival_season_state(scene)
	return {
		"season_key": str(scene.festival_state.get("season_key", Festivals.make_instance_key(scene.year, scene.season_index))),
		"prepared": bool(scene.festival_state.get("prepared", false)),
		"result": str(scene.festival_state.get("result", "")),
		"last_settled_key": str(scene.festival_state.get("last_settled_key", "")),
	}


static func _hydrate_festivals_from_data(scene: TownScene, data: Dictionary) -> void:
	var cur_key: String = Festivals.make_instance_key(scene.year, scene.season_index)
	if not (data.get("extensions") is Dictionary):
		scene.festival_state = Festivals.make_season_state(scene.year, scene.season_index, scene.day_in_season)
		return
	var exts: Dictionary = data["extensions"]
	if not (exts.get("festivals") is Dictionary):
		scene.festival_state = Festivals.make_season_state(scene.year, scene.season_index, scene.day_in_season)
		return
	var raw: Dictionary = exts["festivals"]
	var saved_key: String = str(raw.get("season_key", ""))
	var last_settled: String = str(raw.get("last_settled_key", ""))
	if saved_key != cur_key:
		scene.festival_state = Festivals.make_season_state(scene.year, scene.season_index, scene.day_in_season, last_settled)
		return
	scene.festival_state = {
		"season_key": cur_key,
		"prepared": bool(raw.get("prepared", false)),
		"result": str(raw.get("result", "")),
		"last_settled_key": last_settled,
		"reward_summary": {},
	}
