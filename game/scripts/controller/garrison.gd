## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: garrison. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func _spawn_hero(scene: TownScene, pos: Vector2) -> Node2D:
	if scene.hero != null and is_instance_valid(scene.hero):
		scene.hero.revive_at(pos)
		return scene.hero
	var h: Node2D = scene.HERO_SCENE.instantiate()
	scene.entities_root.add_child(h)
	h.setup(scene, pos)
	scene.hero = h
	return h


static func on_hero_downed(scene: TownScene, _h: Node2D) -> void:
	scene.hero_respawn_timer = 20.0
	scene._spawn_floating_text("队长重伤休整!", _h.position + Vector2(0, -28), Color(1.0, 0.52, 0.32))
	scene.show_alert("边境队长「%s」重伤撤回营地休整，20 秒后重返战场！" % GameData.HERO_NAME, Color(1.0, 0.58, 0.35), 4.5)


static func get_hero_stats(scene: TownScene) -> Dictionary:
	var lv := clampi(scene.hero_level, 1, GameData.HERO_MAX_LEVEL)
	var wdef: Dictionary = GameData.get_hero_weapon_def(scene.hero_weapon_tier)
	var adef: Dictionary = GameData.get_hero_armor_def(scene.hero_armor_tier)
	var max_hp_val := 220.0 + float(lv - 1) * 32.0 + float(adef["hp_bonus"])
	var atk_val := 24.0 + float(lv - 1) * 5.0 + float(wdef["atk_bonus"])
	var spd_val := 112.0 + float(lv - 1) * 3.5
	var base_int := maxf(0.38, 0.64 - float(lv - 1) * 0.024)
	var atk_int := base_int / (1.0 + float(wdef["atk_speed_bonus"]))
	if scene.has_tech("tech_radiant_beacon"):
		max_hp_val *= 1.20
		atk_val *= 1.20
	return {
		"max_hp": max_hp_val,
		"attack_damage": atk_val,
		"move_speed": spd_val,
		"attack_interval": atk_int,
		"damage_reduction": float(adef["damage_reduction"]),
		"armor_pen": float(wdef["armor_pen"]),
		"cleave_radius": float(wdef["cleave_radius"]),
		"regen_bonus": float(adef["regen_bonus"]),
		"tint": wdef["tint"],
	}


static func get_guard_stats(scene: TownScene, barracks_level: int = 1) -> Dictionary:
	var glv := clampi(scene.garrison_level, 1, GameData.GARRISON_MAX_LEVEL)
	var gdef: Dictionary = GameData.get_guard_gear_def(scene.guard_gear_tier)
	var hp_val := (115.0 + float(barracks_level - 1) * 45.0 + float(glv - 1) * 18.0) * float(gdef["hp_mult"])
	var atk_val := (16.0 + float(barracks_level - 1) * 7.0 + float(glv - 1) * 3.5) * float(gdef["atk_mult"])
	var spd_val := 96.0 + float(glv - 1) * 2.5
	if scene.has_tech("tech_radiant_beacon"):
		hp_val *= 1.30
		atk_val *= 1.30
	return {
		"max_hp": hp_val,
		"attack_damage": atk_val,
		"move_speed": spd_val,
		"damage_reduction": float(gdef["damage_reduction"]),
		"tint": gdef["tint"],
	}


static func get_hero_expedition_bonuses(scene: TownScene) -> Dictionary:
	var lv := clampi(scene.hero_level, 1, GameData.HERO_MAX_LEVEL)
	var gear_sum := scene.hero_weapon_tier + scene.hero_armor_tier
	return {
		"speed_mult": 1.0 + float(lv - 1) * 0.04 + float(gear_sum) * 0.05,
		"loot_mult": 1.0 + float(lv - 1) * 0.05 + float(scene.hero_weapon_tier) * 0.10 + float(scene.hero_armor_tier) * 0.05,
		"success_bonus": float(lv - 1) * 0.025 + float(gear_sum) * 0.04,
		"villager_bonus": float(lv - 1) * 0.02 + float(scene.hero_armor_tier) * 0.04,
	}


static func award_combat_xp(scene: TownScene, hero_gain: int, garrison_gain: int, fx_pos: Vector2 = Vector2.ZERO) -> void:
	var pos := fx_pos if fx_pos != Vector2.ZERO else scene.get_town_center_pos()
	if hero_gain > 0 and scene.hero_level < GameData.HERO_MAX_LEVEL:
		scene.hero_xp += hero_gain
		var leveled := false
		while scene.hero_level < GameData.HERO_MAX_LEVEL:
			var need := GameData.get_hero_xp_needed(scene.hero_level)
			if need <= 0 or scene.hero_xp < need:
				break
			scene.hero_xp -= need
			scene.hero_level += 1
			leveled = true
		if scene.hero_level >= GameData.HERO_MAX_LEVEL:
			scene.hero_xp = 0
		if leveled:
			if scene.hero != null and is_instance_valid(scene.hero):
				scene.hero.refresh_stats(false)
				scene.hero.heal(scene.hero.max_hp * 0.45)
				scene._spawn_blast_fx(scene.hero.position, 72.0, Color(1.0, 0.90, 0.35, 0.85), 0.42)
				scene._spawn_floating_text("队长升级 Lv.%d!" % scene.hero_level, scene.hero.position + Vector2(0, -34), Color(1.0, 0.92, 0.38))
			SfxManager.play_sfx("celebrate", 0.05, -2.0)
			scene.show_alert("边境队长「%s」晋升至 Lv.%d！生命、攻击与移速全面提升！" % [GameData.HERO_NAME, scene.hero_level], Color(1.0, 0.92, 0.42), 5.0)
	if garrison_gain > 0 and scene.garrison_level < GameData.GARRISON_MAX_LEVEL:
		scene.garrison_xp += garrison_gain
		var g_leveled := false
		while scene.garrison_level < GameData.GARRISON_MAX_LEVEL:
			var gneed := GameData.get_garrison_xp_needed(scene.garrison_level)
			if gneed <= 0 or scene.garrison_xp < gneed:
				break
			scene.garrison_xp -= gneed
			scene.garrison_level += 1
			g_leveled = true
		if scene.garrison_level >= GameData.GARRISON_MAX_LEVEL:
			scene.garrison_xp = 0
		if g_leveled:
			for g in scene.guards:
				if is_instance_valid(g) and not g.is_queued_for_deletion():
					g.refresh_progression_stats(false)
			scene._spawn_floating_text("驻军晋升 Lv.%d!" % scene.garrison_level, pos + Vector2(0, -38), Color(0.55, 0.92, 1.0))
			scene.show_alert("全体边境驻军卫兵晋升至 Lv.%d！生命、攻击与移速提升！" % scene.garrison_level, Color(0.58, 0.92, 1.0), 4.5)


static func can_forge_upgrade(scene: TownScene, track: String) -> Dictionary:
	if not scene.has_building_type("blacksmith"):
		return {"ok": false, "reason": "需建铁匠铺"}
	var next_def: Dictionary = {}
	if track == "hero_weapon":
		if scene.hero_weapon_tier >= GameData.HERO_WEAPONS.size() - 1:
			return {"ok": false, "reason": "已满级"}
		next_def = GameData.get_hero_weapon_def(scene.hero_weapon_tier + 1)
	elif track == "hero_armor":
		if scene.hero_armor_tier >= GameData.HERO_ARMORS.size() - 1:
			return {"ok": false, "reason": "已满级"}
		next_def = GameData.get_hero_armor_def(scene.hero_armor_tier + 1)
	elif track == "guard_gear":
		if scene.guard_gear_tier >= GameData.GUARD_GEAR_TIERS.size() - 1:
			return {"ok": false, "reason": "已满级"}
		next_def = GameData.get_guard_gear_def(scene.guard_gear_tier + 1)
	else:
		return {"ok": false, "reason": "无效项目"}
	var cost: Dictionary = next_def.get("cost", {})
	if not scene.has_enough_resources(cost):
		return {"ok": false, "reason": "资源不足"}
	return {"ok": true, "reason": ""}


static func forge_upgrade(scene: TownScene, track: String) -> bool:
	var chk := can_forge_upgrade(scene, track)
	if not bool(chk["ok"]):
		scene.show_alert("无法锻造：%s" % str(chk["reason"]), Color(1.0, 0.55, 0.35), 2.5)
		return false
	var next_def: Dictionary = {}
	if track == "hero_weapon":
		next_def = GameData.get_hero_weapon_def(scene.hero_weapon_tier + 1)
		if not scene._consume_resources(next_def["cost"]):
			return false
		scene.hero_weapon_tier += 1
		if scene.hero != null and is_instance_valid(scene.hero):
			scene.hero.refresh_stats(false)
			scene._spawn_blast_fx(scene.hero.position, 64.0, Color(0.60, 0.94, 1.0, 0.85), 0.38)
		scene.show_alert("铁匠铺锻造完成！队长「%s」装备【%s】！" % [GameData.HERO_NAME, str(next_def["name"])], Color(0.65, 0.96, 1.0), 5.0)
	elif track == "hero_armor":
		next_def = GameData.get_hero_armor_def(scene.hero_armor_tier + 1)
		if not scene._consume_resources(next_def["cost"]):
			return false
		scene.hero_armor_tier += 1
		if scene.hero != null and is_instance_valid(scene.hero):
			scene.hero.refresh_stats(false)
			scene._spawn_blast_fx(scene.hero.position, 64.0, Color(0.58, 0.98, 0.68, 0.85), 0.38)
		scene.show_alert("铁匠铺锻造完成！队长「%s」换装【%s】！" % [GameData.HERO_NAME, str(next_def["name"])], Color(0.58, 0.98, 0.68), 5.0)
	elif track == "guard_gear":
		next_def = GameData.get_guard_gear_def(scene.guard_gear_tier + 1)
		if not scene._consume_resources(next_def["cost"]):
			return false
		scene.guard_gear_tier += 1
		for g in scene.guards:
			if is_instance_valid(g) and not g.is_queued_for_deletion():
				g.refresh_progression_stats(false)
				scene._spawn_blast_fx(g.position, 44.0, Color(1.0, 0.90, 0.45, 0.80), 0.32)
		scene.show_alert("铁匠铺军备升级！全体兵营卫兵换装【%s】！" % str(next_def["name"]), Color(1.0, 0.92, 0.48), 5.0)
	SfxManager.play_sfx("celebrate", 0.04, -2.0)
	scene._refresh_hud()
	scene._save_checkpoint()
	return true


static func cast_hero_whirlwind(scene: TownScene) -> bool:
	if scene.hero == null or not is_instance_valid(scene.hero) or scene.hero.is_downed:
		scene.show_alert("队长「%s」正在营地休整，暂无法释放战技！" % GameData.HERO_NAME, Color(1.0, 0.55, 0.35), 2.5)
		return false
	if scene.hero_whirlwind_cd > 0.05:
		scene.show_alert("【旋风斩】冷却中（剩余 %.1f 秒）" % scene.hero_whirlwind_cd, Color(0.95, 0.78, 0.42), 2.0)
		return false
	var ab: Dictionary = GameData.HERO_ABILITIES["whirlwind"]
	scene.hero_whirlwind_cd = float(ab["cooldown"])
	var rad: float = float(ab["radius"])
	var stun_dur: float = float(ab["stun_duration"])
	var st := get_hero_stats(scene)
	var dmg := float(st["attack_damage"]) * 2.8 + float(scene.hero_level) * 12.0
	if scene.hero_warcry_timer > 0.0:
		dmg *= 1.35

	scene.hero.trigger_whirlwind_visual()
	scene._spawn_blast_fx(scene.hero.position, rad, Color(0.55, 0.96, 1.0, 0.90), 0.42)
	var hit_cnt := 0
	for e in scene.enemies.duplicate():
		if is_instance_valid(e) and not e.is_queued_for_deletion():
			var diff: Vector2 = e.position - scene.hero.position
			var dist := diff.length()
			if dist <= rad:
				hit_cnt += 1
				var kb := (diff.normalized() if dist > 1.0 else Vector2.RIGHT) * 48.0
				if e.has_method("apply_stun"):
					e.apply_stun(stun_dur, kb)
				if e.has_method("take_damage"):
					e.take_damage(dmg, "pierce", 1.0)
	SfxManager.play_sfx("build", 0.14, 1.0)
	scene._spawn_floating_text("旋风斩! (%d敌)" % hit_cnt if hit_cnt > 0 else "旋风斩!", scene.hero.position + Vector2(0, -36), Color(0.58, 0.96, 1.0))
	scene._refresh_hud()
	return true


static func cast_hero_warcry(scene: TownScene) -> bool:
	if scene.hero == null or not is_instance_valid(scene.hero) or scene.hero.is_downed:
		scene.show_alert("队长「%s」正在营地休整，暂无法释放战技！" % GameData.HERO_NAME, Color(1.0, 0.55, 0.35), 2.5)
		return false
	if scene.hero_warcry_cd > 0.05:
		scene.show_alert("【战吼鼓舞】冷却中（剩余 %.1f 秒）" % scene.hero_warcry_cd, Color(0.95, 0.78, 0.42), 2.0)
		return false
	var ab: Dictionary = GameData.HERO_ABILITIES["warcry"]
	scene.hero_warcry_cd = float(ab["cooldown"])
	scene.hero_warcry_timer = float(ab["duration"])
	var heal_amt: float = float(scene.hero.max_hp) * float(ab["heal_ratio"])
	scene.hero.heal(heal_amt)
	for g in scene.guards:
		if is_instance_valid(g) and not g.is_queued_for_deletion():
			g.heal(float(g.max_hp) * 0.25)
			scene._spawn_blast_fx(g.position, 36.0, Color(1.0, 0.88, 0.32, 0.78), 0.35)
	scene._spawn_blast_fx(scene.hero.position, 190.0, Color(1.0, 0.86, 0.28, 0.88), 0.48)
	SfxManager.play_sfx("celebrate", 0.06, -1.0)
	scene._spawn_floating_text("战吼鼓舞! +35%战力", scene.hero.position + Vector2(0, -36), Color(1.0, 0.92, 0.36))
	scene.show_alert("队长「%s」吹响战吼号角！10 秒内英雄、全体卫兵与防御塔攻速及伤害 +35%%！" % GameData.HERO_NAME, Color(1.0, 0.92, 0.42), 4.0)
	scene._refresh_hud()
	return true


static func focus_camera_on_hero(scene: TownScene) -> void:
	if scene.hero != null and is_instance_valid(scene.hero) and not scene.hero.is_downed:
		scene.camera.position = scene.hero.position
	else:
		scene.camera.position = scene.get_town_center_pos()


static func _toggle_hero_garrison_modal(scene: TownScene) -> void:
	if scene.hero_garrison_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if scene.hero_garrison_modal.is_open():
		scene.hero_garrison_modal.close()
	else:
		if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
			scene.tech_tree_modal.close()
		if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
			scene.caravan_market_modal.close()
		if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
			scene.noble_rank_modal.close()
		if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
			scene.event_inbox_modal.close()
		scene.expedition_modal.visible = false
		scene.hero_garrison_modal.open()


static func _tick_hero_and_abilities(scene: TownScene, dt: float) -> void:
	if scene.hero_whirlwind_cd > 0.0:
		scene.hero_whirlwind_cd = maxf(0.0, scene.hero_whirlwind_cd - dt)
	if scene.hero_warcry_cd > 0.0:
		scene.hero_warcry_cd = maxf(0.0, scene.hero_warcry_cd - dt)
	if scene.hero_warcry_timer > 0.0:
		scene.hero_warcry_timer = maxf(0.0, scene.hero_warcry_timer - dt)
	if scene.hero_respawn_timer > 0.0:
		scene.hero_respawn_timer = maxf(0.0, scene.hero_respawn_timer - dt)
		if scene.hero_respawn_timer <= 0.0:
			var rpos := scene.get_nearest_building_pos("barracks", scene.get_town_center_pos()) if scene.has_building_type("barracks") else scene.get_town_center_pos()
			_spawn_hero(scene, rpos)
			scene._spawn_blast_fx(rpos, 64.0, Color(1.0, 0.92, 0.42, 0.85), 0.42)
			scene.show_alert("边境队长「%s」已康复重返防线！" % GameData.HERO_NAME, Color(0.62, 0.98, 0.72), 4.0)


static func _spawn_guard(scene: TownScene, barracks_id: int, barracks_pos: Vector2, barracks_level: int) -> Node2D:
	var g: Node2D = scene.GUARD_SCENE.instantiate()
	scene.entities_root.add_child(g)
	g.setup(scene, barracks_id, barracks_pos, barracks_level)
	scene.guards.append(g)
	return g


static func _count_guards_for_barracks(scene: TownScene, barracks_id: int) -> int:
	var cnt := 0
	for g in scene.guards:
		if is_instance_valid(g) and not g.is_queued_for_deletion() and int(g.home_building_id) == barracks_id:
			cnt += 1
	return cnt


static func on_guard_fallen(scene: TownScene, g: Node2D) -> void:
	scene.guards.erase(g)
	scene._spawn_floating_text("卫兵阵亡!", g.position + Vector2(0, -24), Color(1.0, 0.45, 0.35))
