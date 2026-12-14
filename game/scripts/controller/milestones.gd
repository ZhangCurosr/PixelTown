## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: milestones. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- Milestones ---

static func _check_milestones(scene: TownScene) -> void:
	if scene.is_loading_save:
		return
	var newly_done := false
	for m in GameData.MILESTONES:
		var mid: String = str(m["id"])
		if scene.completed_milestones.has(mid):
			continue
		var ok := false
		match mid:
			"m_survival_base":
				ok = scene._count_buildings("house") >= 1 and scene._count_buildings("farm") >= 1 and scene._count_buildings("well") >= 1
			"m_food_chain":
				ok = scene._count_buildings("windmill") >= 1 and scene._count_buildings("bakery") >= 1
			"m_happy_town":
				var hap_cnt := int(scene._count_buildings("tailor") >= 1) + int(scene._count_buildings("tavern") >= 1) + int(scene._count_buildings("church") >= 1)
				ok = hap_cnt >= 2
			"m_academy":
				ok = scene._count_buildings("academy") >= 1 and scene.researched_techs.size() >= 1
			"m_defense_line":
				ok = scene._count_buildings("watchtower") >= 1 and (scene._count_buildings("frost_tower") >= 1 or scene._count_buildings("repair_pylon") >= 1) and scene._count_buildings("wall") >= 2
			"m_iron_age":
				ok = scene._count_buildings("smelter") >= 1 and scene._count_buildings("blacksmith") >= 1 and int(scene.resources.get("tools", 0)) >= 1
			"m_expand":
				ok = scene._count_buildings("beacon") >= 1 and scene._count_buildings("barracks") >= 1
			"m_frontier_city":
				ok = scene._count_buildings("ballista") >= 1 and scene._count_buildings("workshop") >= 1 and scene.raids_repelled >= 4
		if ok:
			scene.completed_milestones[mid] = true
			newly_done = true
			var rew: Dictionary = m["reward"]
			for k in rew.keys():
				if k == "new_villager":
					var vname := GameData.VILLAGER_NAMES[(scene.villagers.size() + scene.villagers_lost) % GameData.VILLAGER_NAMES.size()]
					scene._spawn_villager(vname, scene.get_town_center_pos())
				else:
					scene.add_resource(k, int(rew[k]), scene.get_town_center_pos())
			SfxManager.play_sfx("celebrate")
			scene.show_alert("★ 达成拓荒目标【%s】！获得奖励：%s" % [m["title"], m["reward_text"]], Color(1.0, 0.9, 0.35), 6.0)
	if newly_done:
		_update_milestone_ui(scene)
		scene._save_checkpoint()


static func _update_milestone_ui(scene: TownScene) -> void:
	if scene.milestone_title == null:
		return
	var arrow := " ▴" if scene._milestone_expanded else " ▾"
	for m in GameData.MILESTONES:
		if not scene.completed_milestones.has(m["id"]):
			var title_str := str(m["title"])
			scene.milestone_title.text = "目标：" + title_str
			scene.milestone_desc.text = str(m["desc"])
			scene.milestone_reward.text = "奖励：" + str(m["reward_text"])
			if scene.milestone_toggle_btn != null:
				scene.milestone_toggle_btn.text = "★ " + title_str + arrow
			return
	scene.milestone_title.text = "无尽边境霸主！"
	scene.milestone_desc.text = "全部里程碑已达成，继续向无尽荒野扩张你的钢铁之城吧！"
	scene.milestone_reward.text = "无尽生存沙盒"
	if scene.milestone_toggle_btn != null:
		scene.milestone_toggle_btn.text = "★ 无尽边境霸主" + arrow
