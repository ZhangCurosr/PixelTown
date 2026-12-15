## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: expedition. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const ExplorationApi = preload("res://modules/exploration/exploration_api.gd")
const HistoryApi = preload("res://modules/history/history_api.gd")


# --- Expeditions ---

static func _launch_expedition(scene: TownScene, exp_def: Dictionary) -> void:
	if not scene.active_expedition.is_empty():
		scene.show_alert("当前已有探险小队正在野外探索中！", Color(0.95, 0.75, 0.35), 3.0)
		return
	var cf: int = int(exp_def["cost_food"])
	var cw: int = int(exp_def["cost_water"])
	if not scene._consume_resources({"food": cf, "water": cw}):
		scene.show_alert("补给不足！需要 %d 生粮与 %d 水源。" % [cf, cw], Color(1.0, 0.45, 0.35), 3.0)
		return

	var sent_indices: Array[int] = []
	var sent_rids: Array[int] = []
	for idx in range(scene.villagers.size()):
		if sent_indices.size() >= 2:
			break
		var v: Node2D = scene.villagers[idx]
		if is_instance_valid(v) and not v.is_child() and v.state != v.State.ON_EXPEDITION:
			v.send_on_expedition()
			sent_indices.append(idx)
			if int(v.resident_id) > 0:
				sent_rids.append(int(v.resident_id))

	var hero_b := scene.get_hero_expedition_bonuses()
	var eff_dur := maxf(8.0, float(exp_def["duration"]) / float(hero_b["speed_mult"]))
	var base_sr := 0.92
	var risk_str: String = str(exp_def.get("risk", "低风险"))
	if risk_str == "中风险":
		base_sr = 0.82
	elif risk_str == "高风险":
		base_sr = 0.70
	var eff_sr := clampf(base_sr + float(hero_b["success_bonus"]), 0.70, 1.0)

	scene.active_expedition = {
		"id": exp_def["id"],
		"name": exp_def["name"],
		"risk": risk_str,
		"time_left": eff_dur,
		"duration": eff_dur,
		"resident_ids": sent_rids,
		"villager_indices": sent_indices,
		"rewards": exp_def["rewards"],
		"villager_chance": clampf(float(exp_def["villager_chance"]) + float(hero_b["villager_bonus"]), 0.0, 0.98),
		"loot_mult": float(hero_b["loot_mult"]),
		"success_rate": eff_sr,
	}
	scene.expedition_modal.visible = false
	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	scene.show_alert("探险小队在队长「%s」(Lv.%d)指挥下前往【%s】！预计 %d 秒后凯旋（成功率 %d%%）。" % [GameData.HERO_NAME, scene.hero_level, exp_def["name"], int(ceil(eff_dur)), int(round(eff_sr * 100.0))], Color(0.45, 0.9, 1.0), 5.0)
	scene._refresh_hud()


static func _tick_expedition(scene: TownScene, dt: float) -> void:
	if scene.active_expedition.is_empty():
		if scene.expedition_status_bar != null:
			scene.expedition_status_bar.visible = false
		return

	scene.active_expedition["time_left"] = float(scene.active_expedition["time_left"]) - dt
	if scene.expedition_status_bar != null:
		scene.expedition_status_bar.visible = true
		var dur: float = maxf(1.0, float(scene.active_expedition["duration"]))
		var left: float = maxf(0.0, float(scene.active_expedition["time_left"]))
		scene.expedition_progress.value = (1.0 - left / dur) * 100.0
		scene.expedition_status_label.text = "探险中：%s (剩余 %ds)" % [scene.active_expedition["name"], int(ceil(left))]

	if float(scene.active_expedition["time_left"]) <= 0.0:
		_complete_expedition(scene)


static func _complete_expedition(scene: TownScene) -> void:
	var exp_name: String = str(scene.active_expedition["name"])
	var risk_str: String = str(scene.active_expedition.get("risk", "低风险"))
	var rewards: Dictionary = scene.active_expedition["rewards"]
	var loot_mult: float = float(scene.active_expedition.get("loot_mult", 1.0))
	var sr: float = float(scene.active_expedition.get("success_rate", 1.0))
	var full_success := randf() <= sr
	var final_mult := loot_mult if full_success else (loot_mult * 0.65)
	var spawn_pos := scene.get_nearest_building_pos("expedition_guild", scene.get_town_center_pos())

	var returned_rids: Dictionary = {}
	for rid in ExplorationApi.resolve_participant_rids(scene.active_expedition):
		var vnode: Node2D = scene.get_villager_by_resident_id(rid)
		if vnode != null and is_instance_valid(vnode):
			vnode.return_from_expedition(spawn_pos)
			returned_rids[rid] = true
	for idx in scene.active_expedition.get("villager_indices", []):
		if idx >= 0 and idx < scene.villagers.size() and is_instance_valid(scene.villagers[idx]):
			var lv: Node2D = scene.villagers[idx]
			if not returned_rids.has(int(lv.resident_id)):
				lv.return_from_expedition(spawn_pos)

	var reward_parts: Array[String] = []
	for k in rewards.keys():
		var amt := maxi(1, int(round(float(int(rewards[k])) * final_mult)))
		scene.add_resource(k, amt, spawn_pos + Vector2(randf_range(-24, 24), randf_range(-24, 24)))
		reward_parts.append("+%d%s" % [amt, GameData.get_resource_name(k)])

	if full_success and randf() < float(scene.active_expedition.get("villager_chance", 0.4)) and scene.villagers.size() < scene.get_pop_cap():
		var vname := GameData.VILLAGER_NAMES[(scene.villagers.size() + scene.villagers_lost) % GameData.VILLAGER_NAMES.size()]
		scene._spawn_villager(vname, spawn_pos)
		reward_parts.append("营救新村民【%s】" % vname)

	var exp_hero_xp := 45 if risk_str == "低风险" else (75 if risk_str == "中风险" else 115)
	var exp_guard_xp := 30 if risk_str == "低风险" else (50 if risk_str == "中风险" else 75)
	scene.award_combat_xp(exp_hero_xp, exp_guard_xp, spawn_pos)
	reward_parts.append("英雄+%d经验" % exp_hero_xp)

	var exp_id_done: String = str(scene.active_expedition.get("id", "expedition"))
	scene.expeditions_completed += 1
	HistoryApi.record_discovery(scene.history_state, "expedition", "%s#%d" % [exp_id_done, scene.expeditions_completed], scene.total_days_survived, "远征归来：%s" % exp_name)
	scene.active_expedition.clear()
	SfxManager.play_sfx("celebrate")
	if full_success:
		scene.show_alert("探险队从【%s】大获全胜而归：%s！" % [exp_name, "、".join(reward_parts)], Color(0.45, 1.0, 0.78), 6.5)
	else:
		scene.show_alert("探险队在【%s】遭遇强敌险胜撤回（升级队长装备可提至100%%成功率）：%s！" % [exp_name, "、".join(reward_parts)], Color(1.0, 0.82, 0.45), 6.5)
	scene._check_milestones()
	scene._save_checkpoint()
