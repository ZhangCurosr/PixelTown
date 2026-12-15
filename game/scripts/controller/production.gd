## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: production. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const Assignments = preload("res://scripts/controller/assignments.gd")
const ProductionApi = preload("res://modules/production/production_api.gd")


static func _tick_buildings(scene: TownScene, dt: float) -> void:
	var season_crop: float = float(GameData.SEASONS[scene.season_index]["crop_mult"])
	if scene.drought_timer > 0.0:
		season_crop *= 0.65
	var speed_ctx: Dictionary = Assignments.get_production_speed_context(scene)
	var morale_mult: float = float(speed_ctx["morale_mult"])
	var prod_speed_tech: float = float(speed_ctx["tech_mult"])
	var rank_def: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	var tower_dmg_mult := scene.get_tower_damage_mult()
	var turret_range_mult := 1.18 if scene.has_tech("tech_siege_artillery") else 1.0
	var has_masonry := scene.has_tech("tech_masonry")
	var has_frost_spread := scene.has_tech("tech_frost_spread")
	var has_irrigation := scene.has_tech("tech_irrigation")
	var has_metallurgy := scene.has_tech("tech_metallurgy")
	var market_gold_mult := 1.0 + float(rank_def.get("tax_mult", 0.0)) + (0.20 if scene.has_tech("tech_automation") else 0.0) + (0.20 if scene.has_tech("tech_frontier_prosperity") else 0.0)

	if scene._irrigation_dirty:
		scene._recompute_irrigation()
	if scene._jobs_dirty:
		scene._sync_villager_jobs()

	var workers := Assignments.index_workers(scene.villagers)
	var buildings := scene.buildings
	for bid in buildings.keys():
		if not buildings.has(bid):
			continue
		var b: Dictionary = buildings[bid]
		var btype: String = str(b["type"])
		var bdef: Dictionary = GameData.BUILDINGS[btype]
		var lv: int = int(b.get("level", 1))
		var lv_mult := 1.0 + float(lv - 1) * 0.55
		if btype == "market" or btype == "tavern":
			lv_mult *= scene.get_roadside_tax_mult(b["cell"])

		# Fire damage tick (can spread to adjacent buildings if ignored!)
		if bool(b["on_fire"]):
			var fl: Sprite2D = b["flame"]
			fl.visible = true
			fl.scale.y = (44.0 / maxf(1.0, float(fl.texture.get_height()))) * (0.92 + sin(Time.get_ticks_msec() * 0.025 + float(bid)) * 0.14)
			b["fire_timer"] = float(b["fire_timer"]) + dt
			if float(b["fire_timer"]) >= 1.1:
				b["fire_timer"] = 0.0
				scene.damage_building(bid, 6.5)
				if randf() < 0.12:
					scene._try_spread_fire(b["world_pos"])
			continue

		# Passive masonry auto-repair on non-burning damaged buildings
		if has_masonry and float(b["hp"]) < float(b["max_hp"]):
			b["hp"] = minf(float(b["max_hp"]), float(b["hp"]) + 2.5 * dt)
			scene._update_building_hp_visual(b)

		# Blizzard mild structural wear on outer walls/buildings
		if scene.blizzard_timer > 0.0 and randf() < 0.04 * dt:
			scene.damage_building(bid, 2.5)
			if not scene.buildings.has(bid):
				continue

		# Research Academy status note
		if btype == "academy":
			var spd := scene.get_research_speed_mult()
			if not scene.active_research.is_empty():
				var ardef: Dictionary = GameData.TECHNOLOGIES.get(str(scene.active_research["id"]), {})
				var pct := clampf(float(scene.active_research["elapsed"]) / maxf(1.0, float(scene.active_research["duration"])) * 100.0, 0.0, 100.0)
				b["status_note"] = "研发中：%s (%.0f%% · %.2fx)" % [str(ardef.get("name", "")), pct, spd]
			else:
				b["status_note"] = "待机中 · 研发速度 %.2fx" % spd
			continue

		# Tactical RTS Turrets: Watchtower, Mortar (ballista), Frost Tower, Radiant Tower
		if btype == "watchtower" or btype == "ballista" or btype == "frost_tower" or btype == "radiant_tower":
			var warcry_spd := 1.35 if scene.hero_warcry_timer > 0.0 else 1.0
			b["prod_timer"] = float(b["prod_timer"]) + dt * (1.0 + float(lv - 1) * 0.22) * warcry_spd
			var interval := float(bdef.get("fire_interval", 1.1))
			if float(b["prod_timer"]) >= interval:
				var rng_rad := (float(bdef.get("radius", 270.0)) + float(lv - 1) * 35.0) * turret_range_mult
				var tmode := int(b.get("target_mode", 0))
				var enemy := scene.find_priority_enemy(b["world_pos"], rng_rad, tmode)
				if enemy != null:
					b["prod_timer"] = 0.0
					var dmg := float(bdef.get("damage", 18.0)) * (1.0 + float(lv - 1) * 0.45) * tower_dmg_mult
					if btype == "ballista":
						scene._fire_projectile(b["world_pos"] + Vector2(0, -28), enemy, dmg, "boulder", float(bdef.get("splash_radius", 86.0)))
					elif btype == "frost_tower":
						var frost_splash := float(bdef.get("splash_radius", 78.0)) * (1.35 if has_frost_spread else 1.0)
						scene._fire_projectile(b["world_pos"] + Vector2(0, -30), enemy, dmg, "frost", frost_splash)
					elif btype == "radiant_tower":
						scene._fire_radiant_beams(b["world_pos"] + Vector2(0, -34), rng_rad, tmode, dmg, 2)
					else:
						scene._fire_projectile(b["world_pos"] + Vector2(0, -24), enemy, dmg, "arrow", 0.0)
						if scene.has_tech("tech_siege_artillery"):
							var second := scene._find_secondary_enemy(b["world_pos"], rng_rad, enemy)
							var volley_tgt := second if second != null else enemy
							scene._fire_projectile(b["world_pos"] + Vector2(6, -26), volley_tgt, dmg * 0.85, "arrow", 0.0)

		# Repair Pylon: auto-repairs up to (1 + lv) nearby damaged buildings with green beams!
		elif btype == "repair_pylon":
			b["prod_timer"] = float(b["prod_timer"]) + dt
			if float(b["prod_timer"]) >= 0.75:
				b["prod_timer"] = 0.0
				var rad := float(bdef.get("radius", 240.0)) + float(lv - 1) * 35.0
				var max_targets := 1 + lv
				var repaired := 0
				var heal_amt := 14.0 * lv_mult * (1.35 if has_masonry else 1.0)
				for obid in scene.buildings.keys():
					if repaired >= max_targets:
						break
					var ob: Dictionary = scene.buildings[obid]
					if float(ob["hp"]) < float(ob["max_hp"]) * 0.995:
						if (b["world_pos"] as Vector2).distance_to(ob["world_pos"]) <= rad:
							ob["hp"] = minf(float(ob["max_hp"]), float(ob["hp"]) + heal_amt)
							scene._update_building_hp_visual(ob)
							scene.active_repair_beams.append({
								"from": (b["world_pos"] as Vector2) + Vector2(0, -26),
								"to": (ob["world_pos"] as Vector2) + Vector2(0, -10),
								"ttl": 0.45,
							})
							repaired += 1
				b["status_note"] = ("正在修复 %d 座建筑" % repaired) if repaired > 0 else "待机巡检中"

		# Barracks: replenish fallen guards up to level cap
		elif btype == "barracks":
			var cur_g := scene._count_guards_for_barracks(int(bid))
			if cur_g < lv:
				b["prod_timer"] = float(b["prod_timer"]) + dt
				b["status_note"] = "训练新卫兵 (%d/%d)" % [cur_g, lv]
				if float(b["prod_timer"]) >= 16.0:
					b["prod_timer"] = 0.0
					scene._spawn_guard(int(bid), b["world_pos"], lv)
					scene._spawn_floating_text("卫兵出列!", (b["world_pos"] as Vector2) + Vector2(0, -28), Color(0.45, 0.88, 1.0))
			else:
				b["prod_timer"] = 0.0
				b["status_note"] = "卫兵满编 (%d/%d)" % [cur_g, lv]

		# Tavern: consumes Ale preferentially for huge entertainment + happiness + gold; falls back to wheat+water
		elif btype == "tavern":
			b["prod_timer"] = float(b["prod_timer"]) + dt
			if float(b["prod_timer"]) >= 8.5:
				b["prod_timer"] = 0.0
				var max_guests := 6 * lv
				var served := 0
				if scene._consume_resources({"ale": 2}):
					for v in scene.villagers:
						if served >= max_guests:
							break
						if is_instance_valid(v) and not v.is_queued_for_deletion():
							v.entertainment_need = minf(100.0, float(v.entertainment_need) + 28.0 * lv_mult)
							served += 1
					scene.adjust_morale(4.5 * lv_mult)
					var gold_gain := int(round((12.0 + float(scene.villagers.size()) * 1.5) * lv_mult * market_gold_mult))
					scene.add_resource("gold", gold_gain, b["world_pos"])
					b["status_note"] = "麦酒飘香 (娱乐大幅提升, +%d金)" % gold_gain
				elif scene._consume_resources({"food": 2, "water": 1}):
					for v in scene.villagers:
						if served >= max_guests:
							break
						if is_instance_valid(v) and not v.is_queued_for_deletion():
							v.entertainment_need = minf(100.0, float(v.entertainment_need) + 14.0 * lv_mult)
							served += 1
					scene.adjust_morale(2.2 * lv_mult)
					var gold_gain := int(round((6.0 + float(scene.villagers.size()) * 0.9) * lv_mult * market_gold_mult))
					scene.add_resource("gold", gold_gain, b["world_pos"])
					b["status_note"] = "缺麦酒·粗酿待客 (建果园→酿酒坊收益翻倍)"
				else:
					b["status_note"] = "缺酒水原料 (需2麦酒 或 2麦1水)"

		# Church: satisfies Prayer/Faith need for up to 6*lv villagers & stabilizes happiness
		elif btype == "church":
			b["prod_timer"] = float(b["prod_timer"]) + dt
			if float(b["prod_timer"]) >= 8.0:
				b["prod_timer"] = 0.0
				var max_blessed := 6 * lv
				var blessed := 0
				for v in scene.villagers:
					if blessed >= max_blessed:
						break
					if is_instance_valid(v) and not v.is_queued_for_deletion():
						v.faith_need = minf(100.0, float(v.faith_need) + 24.0 * lv_mult)
						blessed += 1
				scene.adjust_morale(2.0 * lv_mult)
				b["status_note"] = "钟声庇佑 %d/%d 名镇民 (信仰+%.0f)" % [blessed, max_blessed, 24.0 * lv_mult]

		# Market: passive caravan gold income
		elif btype == "market":
			b["prod_timer"] = float(b["prod_timer"]) + dt * morale_mult
			if float(b["prod_timer"]) >= 10.5:
				b["prod_timer"] = 0.0
				var mgold := int(round((11.0 + float(scene.villagers.size()) * 1.4) * lv_mult * market_gold_mult))
				scene.add_resource("gold", mgold, b["world_pos"])
				b["status_note"] = "商队往来 (+%d金币/轮)" % mgold

		# Irrigation Sprinkler: reads cached covered farms & orchards count
		elif btype == "sprinkler":
			var covered: int = int(b.get("covered_count", 0))
			b["status_note"] = "自动灌溉中 · 覆盖 %d 处农田/果园 (+35%%生长与产量)" % covered

		# Town Notice Board: displays active & ready villager commissions
		elif btype == "notice_board":
			var rcnt := scene.count_ready_commissions()
			b["status_note"] = "当前 %d 项委托 (%d 项可交付)" % [scene.active_commissions.size(), rcnt]

		# Windmill wheat -> flour recipe via ProductionApi (scene renders badges & floating text)
		elif btype == "windmill":
			var spd_wm := Assignments.production_factors(scene, bid, workers.get(bid), speed_ctx)
			var wm_res: Dictionary = ProductionApi.tick_building_recipe(
				b,
				dt,
				scene.season_index,
				{
					"morale_mult": morale_mult,
					"tech_mult": prod_speed_tech,
					"worker_mult": float(spd_wm.get("worker_mult", 1.0)),
					"neighborhood_mult": float(spd_wm.get("neighborhood_mult", 1.0)),
					"policy_mult": float(spd_wm.get("policy_mult", 1.0)),
				},
				scene.resources,
				scene.resource_cap
			)
			var wm_total: float = float(spd_wm.get("total_mult", 1.0))
			if str(wm_res.get("halted_reason", "")) == "missing_input":
				b["status_note"] = "等待原料：%s · 总产速×%.2f" % [scene._format_cost_short(bdef["input_cost"]), wm_total]
			else:
				b["status_note"] = "%s · 总产速×%.2f" % [str(wm_res.get("status_note", "高效运转中")), wm_total]
			var prod_flour: int = int((wm_res.get("produced", {}) as Dictionary).get("flour", 0))
			if prod_flour > 0:
				scene._spawn_floating_text("+%d %s" % [prod_flour, GameData.get_resource_name("flour")], b["world_pos"] + Vector2(0, -18), Color(0.98, 0.92, 0.68))
				scene._check_milestones()

		# Production & Multi-Step Processing buildings
		elif bdef.has("produce_type"):
			var irrigated := false
			if btype == "farm" or btype == "orchard":
				irrigated = bool(b.get("is_irrigated", false))

			# Seasonal specialty crop check on farms; speed modifiers live in production_factors.
			if btype == "farm":
				var cid: String = str(b.get("crop_id", GameData.get_default_crop_for_season(scene.season_index)))
				var cdef: Dictionary = GameData.SEASONAL_CROPS.get(cid, GameData.SEASONAL_CROPS["golden_wheat"])
				var suited: bool = GameData.is_crop_suited_for_season(cid, scene.season_index)
				var irr_tag := " · 已灌溉+35%%" if irrigated else ""
				if not suited:
					if scene.season_index == 3:
						b["status_note"] = "休眠冻停：【%s】不耐严冬（请切换寒霜萝卜或开启自动应季）" % str(cdef["name"])
						continue
					b["status_note"] = "非应季减缓：【%s】%s" % [str(cdef["name"]), irr_tag]
				else:
					b["status_note"] = "种植【%s】%s" % [str(cdef["name"]), irr_tag]

			var spd_snap := Assignments.production_factors(scene, bid, workers.get(bid), speed_ctx)
			b["prod_timer"] = float(b["prod_timer"]) + dt * float(spd_snap.get("total_mult", 1.0))
			var p_int := float(bdef.get("produce_interval", 6.0))
			if float(b["prod_timer"]) >= p_int:
				b["prod_timer"] = 0.0
				var ptype: String = str(bdef["produce_type"])
				var amt: float = float(bdef.get("produce_amount", 4)) * lv_mult

				# Special fallback for Bakery: prefers Flour (high yield), falls back to raw Wheat (low yield)
				if btype == "bakery":
					if scene._consume_resources({"flour": 2, "water": 2}):
						b["status_note"] = "精制烘焙中 (面粉高效)"
					elif scene._consume_resources({"food": 4, "water": 2}):
						amt *= 0.5
						b["status_note"] = "缺面粉 (小麦低效烘焙，建磨坊产率翻倍)"
					else:
						b["status_note"] = "等待原料：粉2 水2 (或麦4 水2)"
						continue
				elif btype == "brewery":
					if scene._consume_resources({"fruit": 3, "water": 2}):
						b["status_note"] = "果酒陈酿中 (鲜果高效)"
					elif scene._consume_resources({"food": 4, "water": 2}):
						amt *= 0.6
						b["status_note"] = "缺鲜果 (小麦低效酿造，建果园产率大增)"
					else:
						b["status_note"] = "等待原料：果3 水2 (或麦4 水2)"
						continue
				elif bdef.has("input_cost"):
					var icost: Dictionary = bdef["input_cost"]
					if not scene._consume_resources(icost):
						b["status_note"] = "等待原料：" + scene._format_cost_short(icost)
						continue
					b["status_note"] = "高效运转中"
				elif btype != "farm":
					b["status_note"] = "高效运转中"

				if btype == "farm":
					var cid: String = str(b.get("crop_id", GameData.get_default_crop_for_season(scene.season_index)))
					var cdef: Dictionary = GameData.SEASONAL_CROPS.get(cid, GameData.SEASONAL_CROPS["golden_wheat"])
					var suited: bool = GameData.is_crop_suited_for_season(cid, scene.season_index)
					var eff_season_mult := season_crop
					if cid == "frost_radish" and scene.season_index == 3:
						eff_season_mult = 1.0 # Frost radish thrives in Winter!
					elif irrigated and scene.drought_timer > 0.0:
						eff_season_mult = float(GameData.SEASONS[scene.season_index]["crop_mult"]) # Sprinkler prevents drought loss
					amt *= eff_season_mult * float(cdef.get("food_mult", 1.0))
					if not suited:
						amt *= 0.5
					if irrigated:
						amt *= 1.35
					if scene._is_near_water_or_well(b["world_pos"]):
						amt *= 1.35
					if scene._is_near_building_type(b["world_pos"], "windmill", 220.0):
						amt *= 1.25
					if has_irrigation:
						amt *= 1.25

					# Also harvest seasonal specialty crop into granary!
					var cyield := float(cdef.get("crop_yield", 3)) * lv_mult * (1.35 if irrigated else 1.0) * (1.0 if suited else 0.45)
					scene.add_specialty_crop(cid, maxi(1, int(round(cyield))), (b["world_pos"] as Vector2) + Vector2(-10, -16))
					var bres := str(cdef.get("bonus_res", ""))
					var bamt := int(cdef.get("bonus_amt", 0))
					if suited and not bres.is_empty() and bamt > 0:
						scene.add_resource(bres, maxi(1, int(round(float(bamt) * lv_mult))), (b["world_pos"] as Vector2) + Vector2(14, -14))
				elif btype == "sheep_farm":
					if scene.get_terrain_at(b["cell"]) == 0:
						amt *= 1.30
					if scene._is_near_water_or_well(b["world_pos"]):
						amt *= 1.20
				elif btype == "orchard":
					var orch_mult := float(GameData.SEASONS[scene.season_index]["crop_mult"]) if (irrigated and scene.drought_timer > 0.0) else season_crop
					amt *= maxf(0.35, orch_mult)
					if irrigated:
						amt *= 1.35
						b["status_note"] = "自动灌溉中 (+35%生长与产量)"
					if scene._is_near_water_or_well(b["world_pos"]):
						amt *= 1.30
					if has_irrigation:
						amt *= 1.20
				elif btype == "well":
					var near_river := scene._is_near_natural_water(b["world_pos"], 3)
					if scene.drought_timer > 0.0 and lv == 1 and not has_irrigation:
						amt *= 0.75 if near_river else 0.5
						b["status_note"] = "临河抗旱 (-25%)" if near_river else "干旱减产 (-50%，临河、升级或节水灌溉可抗旱)"
					elif near_river:
						amt *= 1.25
						b["status_note"] = "临近河湖活水 (+25%产水)"
					if has_irrigation:
						amt *= 1.25
				elif btype == "lumber_camp":
					if scene._is_near_resource(b["world_pos"], "wood", 170.0):
						amt *= 1.5
				elif btype == "smelter" or btype == "blacksmith":
					if has_metallurgy:
						amt *= 1.35
				elif btype == "quarry":
					var bterr := scene.get_terrain_at(b["cell"])
					if bterr == 2 or bterr == 4 or bterr == 5:
						amt *= 1.5
					scene.add_resource("ore", maxi(1, lv), (b["world_pos"] as Vector2) + Vector2(12, -14))
					if bterr == 4 and randf() < 0.14:
						scene.add_resource("blueprint", 1, (b["world_pos"] as Vector2) + Vector2(0, -24))
						scene.show_alert("晶石遗迹矿场挖出一份古代蓝图！", Color(0.45, 0.95, 1.0), 3.5)
				elif btype == "iron_mine":
					var mterr := scene.get_terrain_at(b["cell"])
					if mterr == 2 or mterr == 4 or mterr == 5:
						amt *= 1.5
						scene.add_resource("gold", 3 * lv, (b["world_pos"] as Vector2) + Vector2(14, -14))
				var before_main: int = int(scene.resources.get(ptype, 0))
				scene.add_resource(ptype, maxi(1, int(round(amt))), b["world_pos"])
				var after_main: int = int(scene.resources.get(ptype, 0))
				if after_main - before_main > 0 and ProfessionRules.is_tracked_job(btype):
					var wnode: Variant = spd_snap.get("worker", null)
					if wnode is Node2D and is_instance_valid(wnode) and bool(spd_snap.get("on_duty", false)):
						var cur_xp: int = int((wnode as Node2D).job_xp.get(btype, 0))
						(wnode as Node2D).job_xp[btype] = cur_xp + 1
				if ptype == "iron" or ptype == "tools" or ptype == "flour" or ptype == "clothes" or ptype == "ale":
					scene._check_milestones()
