## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: encounters. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const LifeOps = preload("res://scripts/controller/resident_life.gd")


static func _tick_events(scene: TownScene, dt: float) -> void:
	# 1. Process staggered sub-wave spawn queue
	if not scene.active_spawn_queue.is_empty():
		var qi := scene.active_spawn_queue.size() - 1
		while qi >= 0:
			var entry: Dictionary = scene.active_spawn_queue[qi]
			entry["delay"] = float(entry["delay"]) - dt
			if float(entry["delay"]) <= 0.0:
				_spawn_queued_enemy(scene, entry)
				scene.active_spawn_queue.remove_at(qi)
			qi -= 1

	# 2. Tactical RTS Wave Countdown
	if scene.raid_warning_timer > 0.0:
		scene.raid_warning_timer -= dt
		if scene.raid_warning_timer <= 0.0:
			_launch_pending_wave(scene)
	elif scene.enemies.is_empty() and scene.active_spawn_queue.is_empty():
		scene.next_wave_timer -= dt
		if scene.next_wave_timer <= 0.0:
			var is_night := scene.pending_night_raid or (scene.wave_number >= 1 and scene.day_progress > 0.70)
			scene.pending_night_raid = false
			_trigger_raid_warning(scene, is_night)

	# 3. Environmental disasters (fires, summer drought)
	scene.event_timer -= dt
	if scene.event_timer > 0.0:
		return

	var diff_d: float = float(GameData.get_difficulty_cfg()["disaster_mult"])
	scene.event_timer = randf_range(32.0, 46.0) / maxf(0.5, diff_d)

	if scene.total_days_survived <= 1:
		return

	var fire_risk: float = float(GameData.SEASONS[scene.season_index]["fire_risk"])
	var roll := randf()

	if scene.season_index == 1 and scene.drought_timer <= 0.0 and roll < 0.36:
		scene.drought_timer = 26.0
		SfxManager.play_sfx("alarm")
		scene.show_alert("炎夏旱灾来袭！Lv.1水井产水减半、村民口渴加剧、火灾风险激增！", Color(1.0, 0.58, 0.22), 7.0)
		return

	if roll < 0.34 * fire_risk + 0.12 and scene.buildings.size() >= 3:
		_trigger_fire_disaster(scene)


static func call_next_wave_early(scene: TownScene) -> void:
	if scene.raid_warning_timer > 0.0 or not scene.enemies.is_empty() or not scene.active_spawn_queue.is_empty():
		scene.show_alert("当前已有敌袭逼近或正在交战！", Color(1.0, 0.75, 0.35), 2.5)
		return
	var bonus_gold := maxi(8, int(round(scene.next_wave_timer * 0.45)))
	scene.add_resource("gold", bonus_gold, scene.get_town_center_pos() + Vector2(0, -24))
	scene.next_wave_timer = 0.0
	var is_night := scene.pending_night_raid or (scene.wave_number >= 1 and scene.day_progress > 0.70)
	scene.pending_night_raid = false
	_trigger_raid_warning(scene, is_night)
	scene.show_alert("提前吹响迎敌号角！获得战术赏金 +%d 金币！" % bonus_gold, Color(1.0, 0.88, 0.32), 4.0)


static func ignite_building(scene: TownScene, bid: int) -> void:
	if not scene.buildings.has(bid):
		return
	var b: Dictionary = scene.buildings[bid]
	if bool(b["on_fire"]) or b["type"] == "well" or b["type"] == "campfire":
		return
	b["on_fire"] = true
	b["fire_timer"] = 0.0
	(b["flame"] as Sprite2D).visible = true
	if str(b["type"]) == "sprinkler":
		scene._irrigation_dirty = true
	SfxManager.play_sfx("alarm")
	var bname := str(GameData.BUILDINGS[b["type"]]["name"])
	scene.show_alert("火警！【%s】起火了！点击着火建筑泼水灭火，或等待村民扑救（不扑灭会蔓延）！" % bname, Color(1.0, 0.35, 0.22), 6.5)


static func extinguish_building_with_water(scene: TownScene, bid: int) -> bool:
	if not scene.buildings.has(bid):
		return false
	var b: Dictionary = scene.buildings[bid]
	if not bool(b["on_fire"]):
		return false
	if not scene._consume_resources({"water": 5}):
		return false
	extinguish_building(scene, bid, false)
	return true


static func _trigger_fire_disaster(scene: TownScene) -> void:
	var candidates: Array[int] = []
	for bid in scene.buildings.keys():
		var b: Dictionary = scene.buildings[bid]
		if not bool(b["on_fire"]) and b["type"] != "well" and b["type"] != "campfire":
			candidates.append(int(bid))
	if candidates.is_empty():
		return
	var target_id: int = candidates[randi() % candidates.size()]
	ignite_building(scene, target_id)


static func extinguish_building(scene: TownScene, bid: int, by_villager: bool) -> void:
	if not scene.buildings.has(bid):
		return
	var b: Dictionary = scene.buildings[bid]
	if not bool(b["on_fire"]):
		return
	b["on_fire"] = false
	(b["flame"] as Sprite2D).visible = false
	if str(b["type"]) == "sprinkler":
		scene._irrigation_dirty = true
	b["hp"] = minf(float(b["max_hp"]), float(b["hp"]) + 15.0)
	_update_building_hp_visual(b)
	SfxManager.play_sfx("splash")
	scene._spawn_floating_text("火势扑灭!", b["world_pos"] + Vector2(0, -28), Color(0.45, 0.9, 1.0))

	if by_villager:
		scene._consume_resources({"water": 2})

	if scene.find_burning_building_id(Vector2.ZERO) == -1:
		_trigger_campfire_celebration(scene, "齐心协力扑灭了火灾！全镇士气恢复！")


static func _angle_to_dir_name(angle: float) -> String:
	if absf(cos(angle)) > absf(sin(angle)):
		return "东侧荒野" if cos(angle) > 0.0 else "西侧林地"
	return "南侧荒原" if sin(angle) > 0.0 else "北侧山岭"


static func _format_wave_composition(units: Array[Dictionary]) -> String:
	var counts: Dictionary = {}
	var order: Array[String] = ["beetle", "siege_bomber", "ember_hound", "frostwolf", "boar"]
	for u in units:
		var sp: String = str(u.get("species", "boar"))
		counts[sp] = int(counts.get(sp, 0)) + 1
	var parts: Array[String] = []
	for sp in order:
		var c: int = int(counts.get(sp, 0))
		if c > 0:
			var edef: Dictionary = GameData.ENEMY_DEFS.get(sp, {})
			var sname: String = str(edef.get("short", sp))
			parts.append("%s×%d" % [sname, c])
	return " ".join(parts)


static func _build_wave_plan(scene: TownScene, next_wave_num: int, is_night: bool, is_seasonal: bool) -> Dictionary:
	var diff_r: float = float(GameData.get_difficulty_cfg()["raid_mult"])
	var is_hard := GameData.selected_difficulty >= 2
	var is_casual := GameData.selected_difficulty == 0

	# Smooth, fair HP vs Damage scaling curves (early waves are forgiving; late waves scale HP faster than DMG)
	var raw_scale := 1.0
	if next_wave_num == 1:
		raw_scale = 0.85
	elif next_wave_num == 2:
		raw_scale = 0.94
	elif next_wave_num == 3:
		raw_scale = 1.02
	elif next_wave_num == 4:
		raw_scale = 1.10
	else:
		raw_scale = 1.10 + float(next_wave_num - 4) * 0.11 + float(scene.year - 1) * 0.22

	var hp_scale := raw_scale * diff_r
	var dmg_scale := (1.0 + (raw_scale - 1.0) * 0.72) * (0.82 + diff_r * 0.18)

	# Sub-wave definitions: each unit entry = {species, delay, flank, elite}
	var units: Array[Dictionary] = []
	var title := "荒野来袭"
	var has_flank := false

	if next_wave_num == 1:
		# Wave 1: Small scouting pack (boars only on casual/normal, +1 fast wolf on hard)
		title = "前哨斥候"
		units.append({"species": "boar", "delay": 0.0, "flank": false, "elite": false})
		units.append({"species": "boar", "delay": 1.6, "flank": false, "elite": false})
		if is_hard:
			units.append({"species": "frostwolf", "delay": 3.2, "flank": false, "elite": false})
	elif next_wave_num == 2:
		# Wave 2: Fast skirmishers (boars + frostwolves, staggered in 2 sub-waves)
		title = "林间突袭"
		units.append({"species": "boar", "delay": 0.0, "flank": false, "elite": false})
		units.append({"species": "boar", "delay": 1.2, "flank": false, "elite": false})
		var raider := "ember_hound" if scene.season_index == 1 else "frostwolf"
		units.append({"species": raider, "delay": 3.0, "flank": false, "elite": false})
		if not is_casual:
			units.append({"species": "frostwolf", "delay": 4.2, "flank": false, "elite": false})
	elif next_wave_num == 3:
		# Wave 3: First Armored Vanguard (1 beetle + melee & fast escort)
		title = "重甲先锋"
		units.append({"species": "beetle", "delay": 0.0, "flank": false, "elite": is_seasonal})
		units.append({"species": "boar", "delay": 1.1, "flank": false, "elite": false})
		var flank_sp := "ember_hound" if scene.season_index == 1 else "frostwolf"
		units.append({"species": flank_sp, "delay": 3.2, "flank": false, "elite": false})
		units.append({"species": "frostwolf" if scene.season_index == 3 else "boar", "delay": 4.4, "flank": false, "elite": false})
		if is_hard:
			units.append({"species": flank_sp, "delay": 5.4, "flank": false, "elite": false})
	elif next_wave_num == 4:
		# Wave 4: First Mixed Siege Squad (armored front + ranged siege sapper)
		title = "攻城试探"
		units.append({"species": "beetle", "delay": 0.0, "flank": false, "elite": is_seasonal})
		units.append({"species": "boar", "delay": 1.1, "flank": false, "elite": false})
		units.append({"species": "siege_bomber", "delay": 3.4, "flank": false, "elite": false})
		var w4_fast := "ember_hound" if scene.season_index == 1 else "frostwolf"
		units.append({"species": w4_fast, "delay": 4.4, "flank": false, "elite": false})
		if not is_casual:
			units.append({"species": w4_fast, "delay": 5.5, "flank": false, "elite": false})
	else:
		# Wave 5+: Layered Vanguard -> Main Pack -> Siege/Flank
		var base_total := clampi(int(round((3.6 + float(next_wave_num) * 0.82 + float(scene.villagers.size()) * 0.15) * diff_r)), 5, 14)
		has_flank = (is_night or is_seasonal or next_wave_num >= 6) and base_total >= 6
		var elite_lead := is_seasonal or (next_wave_num % 3 == 0)

		# Vanguard (tanks + bruisers)
		var tank_cnt := clampi(1 + int(next_wave_num / 4), 1, 3)
		if scene.season_index == 2:
			tank_cnt = mini(tank_cnt + 1, 3)
		for ti in range(tank_cnt):
			units.append({"species": "beetle", "delay": float(ti) * 1.1, "flank": false, "elite": elite_lead and ti == 0})

		# Ranged siege support
		var siege_cnt := clampi(1 + int((next_wave_num - 4) / 3), 1, 3)
		if scene.season_index == 2:
			siege_cnt = mini(siege_cnt + 1, 3)
		for si in range(siege_cnt):
			units.append({"species": "siege_bomber", "delay": 3.4 + float(si) * 1.4, "flank": false, "elite": false})

		# Remaining fast/seasonal raiders (split into main + optional flank squad)
		var rem := maxi(2, base_total - tank_cnt - siege_cnt)
		var flank_cnt := clampi(int(rem / 2), 1, 3) if has_flank else 0
		for ri in range(rem):
			var sp := "boar"
			if scene.season_index == 1:
				sp = "ember_hound" if (ri % 2 == 0) else "boar"
			elif scene.season_index == 3:
				sp = "frostwolf" if (ri % 3 != 2) else "boar"
			elif scene.season_index == 2:
				sp = "frostwolf" if (ri % 2 == 0) else "boar"
			else:
				sp = "frostwolf" if (ri % 3 == 1) else ("ember_hound" if (next_wave_num >= 7 and ri % 4 == 3) else "boar")
			var is_flank_unit := has_flank and ri >= (rem - flank_cnt)
			var u_delay := (3.8 + float(ri - (rem - flank_cnt)) * 1.0) if is_flank_unit else (1.5 + float(ri) * 0.9)
			units.append({"species": sp, "delay": u_delay, "flank": is_flank_unit, "elite": false})

		title = "合围兽潮" if has_flank else "边境兽潮"

	# Seasonal raid identity override (Wave 2+)
	if is_seasonal and next_wave_num >= 2:
		match scene.season_index:
			1:
				title = "炎夏炽焰袭"
				units.append({"species": "ember_hound", "delay": 2.6, "flank": has_flank, "elite": next_wave_num >= 4})
			2:
				title = "金秋攻城潮"
				if next_wave_num >= 3:
					units.append({"species": "siege_bomber", "delay": 4.2, "flank": false, "elite": false})
				else:
					units.append({"species": "beetle", "delay": 2.2, "flank": false, "elite": false})
			3:
				title = "严冬霜狼潮"
				units.append({"species": "frostwolf", "delay": 2.4, "flank": has_flank, "elite": next_wave_num >= 4})
			_:
				title = "春野游袭"

	# Night raid modifier (Wave 2+): +1 fast raider, tighter stagger, night title prefix
	if is_night and next_wave_num >= 2:
		var night_sp := "ember_hound" if scene.season_index == 1 else "frostwolf"
		units.append({"species": night_sp, "delay": 2.8, "flank": has_flank, "elite": false})
		for u in units:
			u["delay"] = float(u["delay"]) * 0.85
		if not title.begins_with("夜袭"):
			title = "夜袭·" + title

	return {
		"wave": next_wave_num,
		"title": title,
		"is_night": is_night,
		"is_seasonal": is_seasonal and next_wave_num >= 2,
		"hp_scale": hp_scale,
		"dmg_scale": dmg_scale,
		"units": units,
		"has_flank": has_flank,
		"summary": _format_wave_composition(units),
		"total_count": units.size(),
	}


static func _prepare_upcoming_wave_preview(scene: TownScene) -> void:
	var next_w := scene.wave_number + 1
	var is_seasonal := (next_w >= 2 and scene.season_index != 0 and scene.day_in_season >= 4) or (next_w >= 2 and scene.season_index == 3 and scene.blizzard_timer > 0.0)
	scene.upcoming_wave_plan = _build_wave_plan(scene, next_w, scene.pending_night_raid, is_seasonal)


static func _trigger_raid_warning(scene: TownScene, is_night: bool) -> void:
	scene.wave_number += 1
	var is_seasonal := (scene.wave_number >= 2 and scene.season_index != 0 and scene.day_in_season >= 4) or (scene.wave_number >= 2 and scene.season_index == 3 and scene.blizzard_timer > 0.0)
	var plan: Dictionary = _build_wave_plan(scene, scene.wave_number, is_night, is_seasonal)
	scene.upcoming_wave_plan = plan

	var angle := randf() * TAU
	var spawn_dist := 450.0
	for z in scene.territory_zones:
		var zpos: Vector2 = z["pos"]
		var d := zpos.length() + float(z["radius"]) + 90.0
		if d > spawn_dist:
			spawn_dist = d
	scene.pending_raid_pos = scene.get_town_center_pos() + Vector2(cos(angle), sin(angle)) * spawn_dist
	scene._ensure_chunks_around(scene.pending_raid_pos, 1, 6)
	scene.pending_raid_dir = _angle_to_dir_name(angle)

	scene.pending_has_flank = bool(plan.get("has_flank", false))
	if scene.pending_has_flank:
		var flank_angle := angle + (1.35 if randf() < 0.5 else -1.35)
		scene.pending_flank_pos = scene.get_town_center_pos() + Vector2(cos(flank_angle), sin(flank_angle)) * spawn_dist
		scene._ensure_chunks_around(scene.pending_flank_pos, 1, 6)
		scene.pending_flank_dir = _angle_to_dir_name(flank_angle)
	else:
		scene.pending_flank_pos = Vector2.ZERO
		scene.pending_flank_dir = ""

	scene.pending_raid_count = int(plan.get("total_count", 2))
	scene.current_wave_is_night = bool(plan.get("is_night", false))
	scene.current_wave_is_seasonal = bool(plan.get("is_seasonal", false))
	scene.current_wave_title = str(plan.get("title", "荒野来袭"))
	scene.raid_warning_timer = 7.5
	SfxManager.play_sfx("alarm")

	var dir_desc := "%s与%s夹击" % [scene.pending_raid_dir, scene.pending_flank_dir] if scene.pending_has_flank else "%s逼近" % scene.pending_raid_dir
	var summary_txt: String = str(plan.get("summary", ""))
	var alert_col := Color(0.76, 0.72, 1.0) if scene.current_wave_is_night else (Color(1.0, 0.62, 0.22) if scene.current_wave_is_seasonal else Color(1.0, 0.45, 0.22))
	scene.show_alert("第 %d 波【%s】警报！%s（%s），村民将自动进屋躲避，请依托箭塔、卫兵与城墙迎敌！" % [scene.wave_number, scene.current_wave_title, dir_desc, summary_txt], alert_col, 7.2)


static func _launch_pending_wave(scene: TownScene) -> void:
	var plan: Dictionary = scene.upcoming_wave_plan
	if plan.is_empty():
		plan = _build_wave_plan(scene, maxi(1, scene.wave_number), scene.current_wave_is_night, scene.current_wave_is_seasonal)
	var units: Array = plan.get("units", [])
	var hp_scale: float = float(plan.get("hp_scale", 1.0))
	var dmg_scale: float = float(plan.get("dmg_scale", 1.0))

	scene.active_spawn_queue.clear()
	for u_raw in units:
		var u: Dictionary = u_raw
		var use_flank := bool(u.get("flank", false)) and scene.pending_has_flank
		var base_origin := scene.pending_flank_pos if use_flank else scene.pending_raid_pos
		var offset := Vector2(randf_range(-44.0, 44.0), randf_range(-44.0, 44.0))
		var entry := {
			"species": str(u.get("species", "boar")),
			"delay": float(u.get("delay", 0.0)),
			"pos": base_origin + offset,
			"hp_scale": hp_scale,
			"dmg_scale": dmg_scale,
			"elite": bool(u.get("elite", false)),
		}
		if float(entry["delay"]) <= 0.0:
			_spawn_queued_enemy(scene, entry)
		else:
			scene.active_spawn_queue.append(entry)


static func _spawn_queued_enemy(scene: TownScene, entry: Dictionary) -> void:
	var w: Node2D = scene.WILDLIFE_SCENE.instantiate()
	scene.entities_root.add_child(w)
	var spos: Vector2 = entry["pos"]
	w.setup(
		scene,
		str(entry["species"]),
		spos,
		float(entry["hp_scale"]),
		float(entry["dmg_scale"]),
		bool(entry.get("elite", false))
	)
	scene.enemies.append(w)
	scene.blast_effects.append({
		"pos": spos,
		"radius": 28.0 if bool(entry.get("elite", false)) else 20.0,
		"ttl": 0.35,
		"max_ttl": 0.35,
		"col": Color(1.0, 0.72, 0.25, 0.85) if bool(entry.get("elite", false)) else Color(1.0, 0.35, 0.25, 0.72),
	})


static func on_enemy_defeated(scene: TownScene, enemy: Node2D) -> void:
	scene.enemies.erase(enemy)
	var edef: Dictionary = GameData.ENEMY_DEFS.get(enemy.species, GameData.ENEMY_DEFS["boar"])
	var gold_reward: int = int(edef.get("gold", 6))
	var bonus_res: String = str(edef.get("bonus_res", "food"))
	var bonus_amt: int = int(edef.get("bonus_amt", 8))
	if enemy.is_elite:
		gold_reward = int(round(float(gold_reward) * 1.6))
		bonus_amt = int(round(float(bonus_amt) * 1.5))

	scene.add_resource("gold", gold_reward, enemy.position)
	scene.add_resource(bonus_res, bonus_amt, enemy.position + Vector2(0, -16))
	if enemy.species == "beetle" and randf() < (0.75 if enemy.is_elite else 0.40):
		scene.add_resource("blueprint", 1, enemy.position + Vector2(0, -26))
	elif enemy.is_elite and randf() < 0.35:
		scene.add_resource("blueprint", 1, enemy.position + Vector2(0, -26))

	# Award Hero & Garrison XP
	var base_xp := 16
	if enemy.species == "beetle" or enemy.species == "siege_bomber":
		base_xp = 28
	elif enemy.species == "ember_hound":
		base_xp = 22
	if enemy.is_elite:
		base_xp = int(round(float(base_xp) * 1.65))
	scene.award_combat_xp(base_xp, int(round(float(base_xp) * 0.75)), enemy.position)

	if scene.enemies.is_empty() and scene.active_spawn_queue.is_empty():
		scene.raids_repelled += 1
		scene.award_combat_xp(25 + scene.wave_number * 4, 18 + scene.wave_number * 3, scene.get_town_center_pos())
		var bonus_msg := ""
		if scene.current_wave_is_night or scene.current_wave_is_seasonal:
			var extra_gold := 12 + scene.wave_number * 3
			scene.add_resource("gold", extra_gold, scene.get_town_center_pos() + Vector2(0, -32))
			bonus_msg = " 额外赏金 +%d 金币！" % extra_gold
		var diff_r: float = float(GameData.get_difficulty_cfg()["raid_mult"])
		scene.next_wave_timer = clampf(58.0 / maxf(0.78, diff_r) - float(scene.wave_number) * 1.1, 34.0, 66.0)
		scene.pending_has_flank = false
		_prepare_upcoming_wave_preview(scene)
		scene._check_milestones()
		_trigger_campfire_celebration(scene, "成功击退第 %d 波【%s】！全镇士气高涨！%s" % [scene.raids_repelled, scene.current_wave_title, bonus_msg])


static func on_villager_died(scene: TownScene, v: Node2D, cause: String) -> void:
	LifeOps.close_account(scene, v)
	scene._on_villager_died_family_cleanup(v)
	scene._clear_assignment_for_resident(int(v.resident_id))
	if bool(scene.pet_state.get("exists", false)) and int(scene.pet_state.get("companion_rid", 0)) == int(v.resident_id):
		scene.pet_state["companion_rid"] = 0
		scene._sync_cat_node_from_state()
	scene.villagers.erase(v)
	scene.villagers_lost += 1
	scene._jobs_dirty = true
	scene.adjust_morale(-18.0)
	SfxManager.play_sfx("alarm")
	scene.show_alert("噩耗！村民【%s】%s！剩余人口 %d" % [v.villager_name, cause, scene.villagers.size()], Color(1.0, 0.26, 0.26), 7.0)
	scene._refresh_hud()
	if scene.villagers.is_empty():
		_trigger_game_over(scene)


static func _trigger_game_over(scene: TownScene) -> void:
	scene.is_game_over = true
	scene.time_scale = 0.0
	if scene.cave_modal != null and scene.cave_modal.is_open():
		scene.cave_modal.close()
	if scene.outpost_modal != null and scene.outpost_modal.is_open():
		scene.outpost_modal.close()
	if scene.game_over_stats_label != null:
		var sname: String = str(GameData.SEASONS[scene.season_index]["name"])
		scene.game_over_stats_label.text = "存活时间：第 %d 年 %s（共 %d 天）\n击退兽潮：%d 波   ·   建成建筑：%d 座\n阵亡村民：%d 人   ·   完成探险：%d 次" % [
			scene.year, sname, scene.total_days_survived, scene.raids_repelled, scene.buildings.size(), scene.villagers_lost, scene.expeditions_completed
		]
	if scene.game_over_modal != null:
		scene.game_over_modal.visible = true


static func damage_building(scene: TownScene, bid: int, dmg: float) -> void:
	if not scene.buildings.has(bid):
		return
	var b: Dictionary = scene.buildings[bid]
	b["hp"] = float(b["hp"]) - dmg
	_update_building_hp_visual(b)
	if float(b["hp"]) <= 0.0:
		var was_wall := str(b["type"]) == "wall"
		var bname := str(GameData.BUILDINGS[b["type"]]["name"])
		var cell: Vector2i = b["cell"]
		scene.occupancy.erase(cell)
		if b["type"] == "beacon":
			for i in range(scene.territory_zones.size() - 1, -1, -1):
				if int(scene.territory_zones[i].get("bid", -999)) == bid:
					scene.territory_zones.remove_at(i)
			scene._mark_territory_dirty()
		if is_instance_valid(b["node"]):
			(b["node"] as Node).queue_free()
		var btype_dead := str(b["type"])
		scene.buildings.erase(bid)
		scene._index_building_remove(bid, btype_dead)
		scene._clear_assignment_for_building(cell, btype_dead)
		if bool(scene.pet_state.get("exists", false)) and int(scene.pet_state.get("home_bid", -1)) == bid:
			scene._redirect_pet_home_to_campfire()
		if was_wall:
			scene._refresh_wall_connections_around(cell)
		if scene.selected_building_id == bid:
			scene._close_inspector()
		SfxManager.play_sfx("demolish")
		scene.adjust_morale(-6.0)
		scene.show_alert("【%s】已彻底损毁！请加强城防并及时修缮！" % bname, Color(1.0, 0.35, 0.3), 4.5)
		scene._recalc_caps()


static func _update_building_hp_visual(b: Dictionary) -> void:
	var bg: ColorRect = b["hp_bg"]
	var fill: ColorRect = b["hp_fill"]
	var ratio := clampf(float(b["hp"]) / maxf(1.0, float(b["max_hp"])), 0.0, 1.0)
	bg.visible = ratio < 0.99
	fill.size.x = bg.size.x * ratio
	fill.color = Color(0.32, 0.9, 0.38) if ratio > 0.5 else Color(0.95, 0.35, 0.25)


static func _trigger_campfire_celebration(scene: TownScene, msg: String) -> void:
	scene.celebration_buff_timer = 12.0
	scene.adjust_morale(14.0)
	var cpos := scene.get_town_center_pos()
	for b in scene.buildings.values():
		if b["type"] == "campfire":
			cpos = b["world_pos"]
			break
	for v in scene.villagers:
		if is_instance_valid(v):
			v.start_celebration(cpos, 6.5)
	SfxManager.play_sfx("celebrate")
	scene.show_alert("★ 篝火庆典！" + msg + "（生产效率 +25%）", Color(1.0, 0.85, 0.32), 6.0)
