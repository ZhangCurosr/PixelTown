## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: research. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- Research & Technology Tree ---

static func has_tech(scene: TownScene, tech_id: String) -> bool:
	return scene.researched_techs.has(tech_id)


static func are_tech_prereqs_met(scene: TownScene, tech_id: String) -> bool:
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tech_id, {})
	if tdef.is_empty():
		return false
	var prereqs: Array = tdef.get("prereqs", [])
	for pid in prereqs:
		if not has_tech(scene, str(pid)):
			return false
	return true


static func get_building_required_tech_id(btype: String) -> String:
	var bdef: Dictionary = GameData.BUILDINGS.get(btype, {})
	return str(bdef.get("requires_tech", ""))


static func is_building_unlocked(scene: TownScene, btype: String) -> bool:
	var req := get_building_required_tech_id(btype)
	if req.is_empty():
		return true
	return has_tech(scene, req)


static func get_academy_total_levels(scene: TownScene) -> int:
	var total := 0
	for bid in scene.get_buildings_of_type("academy"):
		if scene.buildings.has(bid) and not bool(scene.buildings[bid].get("on_fire", false)):
			total += int(scene.buildings[bid].get("level", 1))
	return total


static func get_research_speed_mult(scene: TownScene) -> float:
	var total_lv := get_academy_total_levels(scene)
	if total_lv <= 0:
		return 0.0
	return (1.0 + float(total_lv - 1) * 0.35) * scene.get_policy_scholarship_mult()


static func can_start_research(scene: TownScene, tech_id: String) -> Dictionary:
	if not GameData.TECHNOLOGIES.has(tech_id):
		return {"ok": false, "short_reason": "无效科技"}
	if has_tech(scene, tech_id):
		return {"ok": false, "short_reason": "已完成"}
	if get_academy_total_levels(scene) <= 0:
		return {"ok": false, "short_reason": "需建研究院"}
	if not scene.active_research.is_empty():
		return {"ok": false, "short_reason": "已有研发中"}
	if not are_tech_prereqs_met(scene, tech_id):
		return {"ok": false, "short_reason": "需前置科技"}
	var tdef: Dictionary = GameData.TECHNOLOGIES[tech_id]
	if not scene.has_enough_resources(tdef.get("cost", {})):
		return {"ok": false, "short_reason": "资源不足"}
	return {"ok": true, "short_reason": "开始研发"}


static func start_research(scene: TownScene, tech_id: String) -> bool:
	var chk := can_start_research(scene, tech_id)
	if not bool(chk["ok"]):
		scene.show_alert("无法开始研发：%s" % str(chk["short_reason"]), Color(1.0, 0.52, 0.35), 2.8)
		return false
	var tdef: Dictionary = GameData.TECHNOLOGIES[tech_id]
	var cost: Dictionary = tdef.get("cost", {})
	if not scene._consume_resources(cost):
		return false
	scene.active_research = {
		"id": tech_id,
		"elapsed": 0.0,
		"duration": float(tdef.get("duration", 20.0)),
	}
	SfxManager.play_sfx("build", 0.05, -2.0)
	scene.show_alert("研究院启动新课题：【%s】！" % str(tdef["name"]), Color(0.55, 0.94, 1.0), 4.0)
	scene._refresh_hud()
	scene._save_checkpoint()
	return true


static func cancel_research(scene: TownScene) -> void:
	if scene.active_research.is_empty():
		return
	var tid: String = str(scene.active_research["id"])
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tid, {})
	var cost: Dictionary = tdef.get("cost", {})
	for k in cost.keys():
		var refund := int(floor(float(cost[k]) * 0.5))
		if refund > 0:
			scene.add_resource(str(k), refund, scene.get_nearest_building_pos("academy", scene.get_town_center_pos()))
	scene.active_research.clear()
	SfxManager.play_sfx("demolish", 0.06, -4.0)
	scene.show_alert("已取消研发【%s】，退还 50%% 物资。" % str(tdef.get("name", "")), Color(1.0, 0.78, 0.42), 3.2)
	scene._refresh_hud()


static func _tick_research(scene: TownScene, dt: float) -> void:
	if scene.active_research.is_empty():
		if scene.research_status_bar != null:
			scene.research_status_bar.visible = false
		return

	var spd := get_research_speed_mult(scene)
	var tid: String = str(scene.active_research["id"])
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tid, {})
	if tdef.is_empty():
		scene.active_research.clear()
		return

	var dur := maxf(1.0, float(scene.active_research.get("duration", 20.0)))
	if spd > 0.0:
		scene.active_research["elapsed"] = float(scene.active_research.get("elapsed", 0.0)) + dt * spd

	var elapsed := clampf(float(scene.active_research.get("elapsed", 0.0)), 0.0, dur)
	if scene.research_status_bar != null:
		scene.research_status_bar.visible = true
		scene.research_progress.value = (elapsed / dur) * 100.0
		if spd <= 0.0:
			scene.research_status_label.text = "研发暂停：%s (需研究院)" % str(tdef["name"])
		else:
			var rem := maxf(0.0, (dur - elapsed) / spd)
			scene.research_status_label.text = "研发中：%s (剩余 %ds)" % [str(tdef["name"]), int(ceil(rem))]

	if elapsed >= dur:
		_complete_research(scene, tid)


static func _complete_research(scene: TownScene, tech_id: String) -> void:
	scene.researched_techs[tech_id] = true
	scene.active_research.clear()
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tech_id, {})
	var tname: String = str(tdef.get("name", tech_id))
	var apos := scene.get_nearest_building_pos("academy", scene.get_town_center_pos())

	# Retroactive upgrades on existing buildings / guards
	if tech_id == "tech_masonry":
		for b in scene.buildings.values():
			var bdef: Dictionary = GameData.BUILDINGS.get(b["type"], {})
			var lv := int(b.get("level", 1))
			var old_max := maxf(1.0, float(b["max_hp"]))
			var new_max := float(bdef.get("max_hp", 100)) * (1.0 + float(lv - 1) * 0.55) * 1.30
			var hp_gain := maxf(0.0, new_max - old_max)
			b["max_hp"] = new_max
			b["hp"] = minf(new_max, float(b["hp"]) + hp_gain)
			scene._update_building_hp_visual(b)
	elif tech_id == "tech_radiant_beacon":
		for g in scene.guards:
			if is_instance_valid(g) and not g.is_queued_for_deletion():
				g.max_hp *= 1.30
				g.hp = minf(g.max_hp, g.hp * 1.30)
				if g.has_method("_update_hp_bar"):
					g._update_hp_bar()

	scene._recalc_caps()
	scene._refresh_build_bar()
	scene._refresh_hud()
	scene._check_milestones()
	if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
		scene.tech_tree_modal.refresh()

	SfxManager.play_sfx("celebrate")
	scene._spawn_floating_text("科技突破：%s!" % tname, apos + Vector2(0, -36), Color(0.55, 1.0, 0.85))
	var unlock_b: String = str(tdef.get("unlocks_building", ""))
	if not unlock_b.is_empty() and GameData.BUILDINGS.has(unlock_b):
		var ub_name := str(GameData.BUILDINGS[unlock_b]["name"])
		scene.show_alert("★ 科技研发完成：【%s】！已解锁高级建筑【%s】！" % [tname, ub_name], Color(0.45, 1.0, 0.82), 7.0)
	else:
		scene.show_alert("★ 科技研发完成：【%s】— %s" % [tname, str(tdef.get("short_effect", ""))], Color(0.45, 1.0, 0.82), 6.5)
	scene._save_checkpoint()


static func _toggle_tech_tree_modal(scene: TownScene, focus_tech_id: String = "") -> void:
	if scene.tech_tree_modal == null:
		return
	SfxManager.play_sfx("click")
	if scene.tech_tree_modal.is_open() and focus_tech_id.is_empty():
		scene.tech_tree_modal.close()
	else:
		if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
			scene.event_inbox_modal.close()
		scene.tech_tree_modal.open(focus_tech_id)
