## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: persistence. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const SavePipeline = preload("res://infrastructure/persistence/save_pipeline.gd")


# --- Save / Load via PillowfortStorage ---

static func _build_save_dict(scene: TownScene) -> Dictionary:
	var b_list: Array = []
	for b in scene.buildings.values():
		var bentry: Dictionary = {
			"type": b["type"],
			"level": int(b.get("level", 1)),
			"cx": (b["cell"] as Vector2i).x,
			"cy": (b["cell"] as Vector2i).y,
			"hp": snappedf(float(b["hp"]), 0.1),
			"target_mode": int(b.get("target_mode", 0)),
		}
		if str(b["type"]) == "farm":
			bentry["crop_id"] = str(b.get("crop_id", "golden_wheat"))
			bentry["auto_crop"] = bool(b.get("auto_crop", true))
		b_list.append(bentry)

	var v_list: Array = []
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			var xp_copy: Dictionary = {}
			for jk in v.job_xp.keys():
				xp_copy[str(jk)] = int(v.job_xp[jk])
			v_list.append({
				"resident_id": int(v.resident_id),
				"name": str(v.villager_name),
				"trait_id": str(v.trait_id),
				"talent_id": str(v.talent_id),
				"affinity": int(v.affinity),
				"gifts_today": int(v.gifts_today),
				"job_xp": xp_copy,
				"birth_day": int(v.birth_day),
			})

	var c_list: Array = []
	for c in scene.active_commissions:
		c_list.append(c.duplicate())

	var co_list: Array = []
	for co in scene.caravan_orders:
		co_list.append(co.duplicate(true))

	return {
		"schemaVersion": maxi(8, scene.loaded_schema_version),
		"world_seed": scene.world_seed,
		"difficulty": GameData.selected_difficulty,
		"resources": scene.resources.duplicate(),
		"specialty_crops": scene.specialty_crops.duplicate(),
		"morale": snappedf(scene.morale, 0.1),
		"tax_rate_index": scene.tax_rate_index,
		"wave_number": scene.wave_number,
		"year": scene.year,
		"season_index": scene.season_index,
		"day_in_season": scene.day_in_season,
		"total_days_survived": scene.total_days_survived,
		"villager_count": v_list.size(),
		"villagers_data": v_list,
		"active_commissions": c_list,
		"next_commission_id": scene.next_commission_id,
		"noble_rank_index": scene.noble_rank_index,
		"earned_prestige": scene.earned_prestige,
		"caravan_active": scene.caravan_active,
		"caravan_timer": snappedf(scene.caravan_timer, 0.1),
		"caravan_visit_count": scene.caravan_visit_count,
		"next_caravan_order_id": scene.next_caravan_order_id,
		"caravan_orders": co_list,
		"market_price_mults": scene.market_price_mults.duplicate(),
		"market_price_trends": scene.market_price_trends.duplicate(),
		"market_supply_shift": scene.market_supply_shift.duplicate(),
		"raids_repelled": scene.raids_repelled,
		"villagers_lost": scene.villagers_lost,
		"expeditions_completed": scene.expeditions_completed,
		"completed_milestones": scene.completed_milestones.duplicate(),
		"researched_techs": scene.researched_techs.duplicate(),
		"active_research": scene.active_research.duplicate(),
		"hero_level": scene.hero_level,
		"hero_xp": scene.hero_xp,
		"hero_weapon_tier": scene.hero_weapon_tier,
		"hero_armor_tier": scene.hero_armor_tier,
		"garrison_level": scene.garrison_level,
		"garrison_xp": scene.garrison_xp,
		"guard_gear_tier": scene.guard_gear_tier,
		"buildings": b_list,
		"extensions": _build_extensions_save_dict(scene),
	}


static func _setup_auto_save(scene: TownScene) -> void:
	scene._unsub_auto_save = PillowfortStorage.on_auto_save(func(_reason: String) -> Dictionary:
		if scene.is_game_over or scene.save_overwrite_blocked or scene.loaded_schema_version > SavePipeline.CURRENT_SCHEMA_VERSION:
			return {}
		return {GameData.SAVE_KEY: _build_save_dict(scene)}
	, {"intervalMs": 15000})


static func _save_checkpoint(scene: TownScene) -> Dictionary:
	if scene.is_game_over:
		var err_over := {"ok": false, "data": null, "error": "游戏已结束"}
		scene.last_save_result = err_over
		return err_over
	if scene.save_overwrite_blocked or scene.loaded_schema_version > SavePipeline.CURRENT_SCHEMA_VERSION:
		var err_ver := {"ok": false, "data": null, "error": "原存档校验/版本保护，禁止覆盖"}
		scene.last_save_result = err_ver
		return err_ver
	var payload: Dictionary = _build_save_dict(scene)
	var budget: Dictionary = SavePipeline.check_web_payload_budget(GameData.SAVE_KEY, payload)
	scene.last_save_bytes = int(budget.get("bytes", 0))
	var res: Dictionary = await PillowfortStorage.set_value(GameData.SAVE_KEY, payload)
	scene.last_save_result = res.duplicate(true)
	if not bool(res.get("ok", false)):
		scene.show_alert("存档写入失败：%s" % str(res.get("error", "未知错误")), Color(1.0, 0.45, 0.35), 4.0)
	return res


static func _hydrate_from_save(scene: TownScene, raw_data: Dictionary) -> void:
	var mig: Dictionary = SavePipeline.inspect_and_migrate(raw_data)
	if not bool(mig.get("ok", false)):
		var fver: int = int(mig.get("schema_version", SavePipeline.CURRENT_SCHEMA_VERSION + 1))
		scene._start_fresh_settlement()
		scene.save_overwrite_blocked = true
		if str(mig.get("reason", "")) == "unsupported_future_version":
			scene.loaded_schema_version = fver
		scene.show_alert(str(mig.get("error", "存档校验失败，已保留原档")), Color(1.0, 0.45, 0.35), 5.0)
		return
	scene.save_overwrite_blocked = false
	var data: Dictionary = mig["data"]
	scene.loaded_schema_version = maxi(SavePipeline.MIN_SUPPORTED_SCHEMA_VERSION, int(mig["source_schema_version"]))
	scene._init_noise(int(data.get("world_seed", 202612)))
	scene._reset_landmarks_state()
	scene._reset_pet_state()
	scene._reset_neighborhood_cache()
	scene._suppress_landmark_alerts = true
	scene._settlement_ready = false
	GameData.selected_difficulty = clampi(int(data.get("difficulty", 1)), 0, 2)
	scene.territory_zones = [{"pos": scene.get_town_center_pos(), "radius": 385.0, "bid": -1}]
	scene._mark_territory_dirty()

	if data.get("resources") is Dictionary:
		var rdict: Dictionary = data["resources"]
		for k in scene.resources.keys():
			scene.resources[k] = int(rdict.get(k, scene.resources[k]))
	if data.get("specialty_crops") is Dictionary:
		var scdict: Dictionary = data["specialty_crops"]
		for sk in scene.specialty_crops.keys():
			scene.specialty_crops[sk] = int(scdict.get(sk, 0))
	scene.morale = clampf(float(data.get("morale", 80.0)), 10.0, 100.0)
	scene.tax_rate_index = clampi(int(data.get("tax_rate_index", 1)), 0, 2)
	scene.wave_number = maxi(0, int(data.get("wave_number", 0)))
	scene.year = maxi(1, int(data.get("year", 1)))
	scene.season_index = clampi(int(data.get("season_index", 0)), 0, 3)
	scene.day_in_season = clampi(int(data.get("day_in_season", 1)), 1, scene.DAYS_PER_SEASON)
	scene.total_days_survived = maxi(1, int(data.get("total_days_survived", 1)))
	scene.raids_repelled = maxi(0, int(data.get("raids_repelled", 0)))
	scene.villagers_lost = maxi(0, int(data.get("villagers_lost", 0)))
	scene.expeditions_completed = maxi(0, int(data.get("expeditions_completed", 0)))
	scene.hero_level = clampi(int(data.get("hero_level", 1)), 1, GameData.HERO_MAX_LEVEL)
	scene.hero_xp = maxi(0, int(data.get("hero_xp", 0)))
	scene.hero_weapon_tier = clampi(int(data.get("hero_weapon_tier", 0)), 0, GameData.HERO_WEAPONS.size() - 1)
	scene.hero_armor_tier = clampi(int(data.get("hero_armor_tier", 0)), 0, GameData.HERO_ARMORS.size() - 1)
	scene.garrison_level = clampi(int(data.get("garrison_level", 1)), 1, GameData.GARRISON_MAX_LEVEL)
	scene.garrison_xp = maxi(0, int(data.get("garrison_xp", 0)))
	scene.guard_gear_tier = clampi(int(data.get("guard_gear_tier", 0)), 0, GameData.GUARD_GEAR_TIERS.size() - 1)
	if data.get("completed_milestones") is Dictionary:
		scene.completed_milestones = (data["completed_milestones"] as Dictionary).duplicate()
	scene.researched_techs.clear()
	if data.get("researched_techs") is Dictionary:
		for tk in (data["researched_techs"] as Dictionary).keys():
			if GameData.TECHNOLOGIES.has(str(tk)):
				scene.researched_techs[str(tk)] = true
	scene.active_research.clear()
	if data.get("active_research") is Dictionary:
		var ar: Dictionary = data["active_research"]
		var arid := str(ar.get("id", ""))
		if not arid.is_empty() and GameData.TECHNOLOGIES.has(arid) and not scene.researched_techs.has(arid):
			scene.active_research = {
				"id": arid,
				"elapsed": maxf(0.0, float(ar.get("elapsed", 0.0))),
				"duration": maxf(1.0, float(ar.get("duration", GameData.TECHNOLOGIES[arid]["duration"]))),
			}

	if data.get("buildings") is Array:
		for item in data["buildings"]:
			if item is Dictionary:
				var btype := str(item.get("type", ""))
				var cell := Vector2i(int(item.get("cx", 0)), int(item.get("cy", 0)))
				var lv := int(item.get("level", 1))
				var bid := scene._spawn_building(btype, cell, true, lv)
				if bid != -1 and scene.buildings.has(bid):
					scene.buildings[bid]["hp"] = float(item.get("hp", scene.buildings[bid]["max_hp"]))
					scene.buildings[bid]["target_mode"] = clampi(int(item.get("target_mode", 0)), 0, 2)
					if btype == "farm":
						var scrop := str(item.get("crop_id", GameData.get_default_crop_for_season(scene.season_index)))
						if GameData.SEASONAL_CROPS.has(scrop):
							scene.buildings[bid]["crop_id"] = scrop
						scene.buildings[bid]["auto_crop"] = bool(item.get("auto_crop", true))
						scene._update_farm_crop_badge(scene.buildings[bid])
					scene._update_building_hp_visual(scene.buildings[bid])
	scene._refresh_all_wall_connections()
	scene._hydrate_surfaces_from_data(data)
	scene._invalidate_all_neighborhood()
	scene._ensure_neighborhood_cache_ready()
	var had_lm_save: bool = scene._hydrate_landmarks_from_data(data)

	scene._ensure_chunks_around(scene.get_town_center_pos(), 2, 30)
	_hydrate_people_state_from_data(scene, data)

	if data.get("villagers_data") is Array and not (data["villagers_data"] as Array).is_empty():
		var vdata: Array = data["villagers_data"]
		var vlen := vdata.size()
		var max_existing_rid: int = 0
		for vd_scan in vdata:
			if vd_scan is Dictionary:
				max_existing_rid = maxi(max_existing_rid, int(vd_scan.get("resident_id", 0)))
		var next_alloc: int = maxi(int(scene.people_state.get("next_id", 1)), max_existing_rid + 1)
		var seen_rids: Dictionary = {}
		for i in range(vlen):
			var vd: Variant = vdata[i]
			if vd is Dictionary:
				var angle := float(i) * TAU / float(maxi(1, vlen))
				var vpos := scene.get_town_center_pos() + Vector2(cos(angle), sin(angle)) * 68.0
				var vn := str(vd.get("name", GameData.VILLAGER_NAMES[i % GameData.VILLAGER_NAMES.size()]))
				var vt := str(vd.get("trait_id", ""))
				var va := int(vd.get("affinity", 0))
				var raw_rid: int = int(vd.get("resident_id", 0))
				var rid: int = raw_rid
				if rid <= 0 or seen_rids.has(rid):
					rid = next_alloc
					next_alloc += 1
				seen_rids[rid] = true
				var vtalent := str(vd.get("talent_id", ""))
				var vxp: Dictionary = vd.get("job_xp", {}) if vd.get("job_xp") is Dictionary else {}
				var vbirth: int = int(vd.get("birth_day", -1))
				var vnode := scene._spawn_villager(vn, vpos, vt, va, rid, vtalent, vxp, vbirth)
				vnode.gifts_today = clampi(int(vd.get("gifts_today", 0)), 0, 2)
		scene.people_state["next_id"] = maxi(int(scene.people_state.get("next_id", 1)), next_alloc)
	else:
		var vcount := clampi(int(data.get("villager_count", 4)), 1, 30)
		for i in range(vcount):
			var angle := float(i) * TAU / float(vcount)
			var vpos := scene.get_town_center_pos() + Vector2(cos(angle), sin(angle)) * 68.0
			scene._spawn_villager(GameData.VILLAGER_NAMES[i % GameData.VILLAGER_NAMES.size()], vpos)

	scene.active_commissions.clear()
	scene.next_commission_id = maxi(1, int(data.get("next_commission_id", 1)))
	if data.get("active_commissions") is Array:
		for c in data["active_commissions"]:
			if c is Dictionary and c.has("req_item"):
				scene.active_commissions.append(c.duplicate())
	scene._ensure_commissions()

	# Hydrate Noble Rank & Prestige
	scene.noble_rank_index = clampi(int(data.get("noble_rank_index", 0)), 0, GameData.NOBLE_RANKS.size() - 1)
	scene.earned_prestige = maxi(0, int(data.get("earned_prestige", 0)))
	scene._sync_rank_territory_radius()
	scene._recalc_caps()

	# Hydrate Dynamic Market & Wandering Caravan
	scene.market_price_mults.clear()
	scene.market_price_trends.clear()
	scene.market_supply_shift.clear()
	if data.get("market_price_mults") is Dictionary:
		for mk in (data["market_price_mults"] as Dictionary).keys():
			var mv: float = float((data["market_price_mults"] as Dictionary)[mk])
			if not is_nan(mv) and not is_inf(mv):
				scene.market_price_mults[str(mk)] = clampf(mv, 0.65, 1.55)
	if data.get("market_price_trends") is Dictionary:
		for tk in (data["market_price_trends"] as Dictionary).keys():
			scene.market_price_trends[str(tk)] = clampi(int((data["market_price_trends"] as Dictionary)[tk]), -1, 1)
	if data.get("market_supply_shift") is Dictionary:
		for sk in (data["market_supply_shift"] as Dictionary).keys():
			var sv: float = float((data["market_supply_shift"] as Dictionary)[sk])
			if not is_nan(sv) and not is_inf(sv):
				scene.market_supply_shift[str(sk)] = clampf(sv, -0.25, 0.25)
	if scene.market_price_mults.is_empty():
		scene._refresh_market_prices(false)

	scene.caravan_active = bool(data.get("caravan_active", false))
	var saved_ct: float = float(data.get("caravan_timer", 18.0))
	if is_nan(saved_ct) or is_inf(saved_ct):
		saved_ct = 18.0
	scene.caravan_timer = clampf(saved_ct, 1.0, scene.CARAVAN_STAY_DURATION)
	scene.caravan_visit_count = maxi(0, int(data.get("caravan_visit_count", 0)))
	scene.next_caravan_order_id = maxi(1, int(data.get("next_caravan_order_id", 1)))
	scene.caravan_orders.clear()
	if data.get("caravan_orders") is Array:
		for ord_v in data["caravan_orders"]:
			if ord_v is Dictionary and ord_v.has("req"):
				scene.caravan_orders.append((ord_v as Dictionary).duplicate(true))
	if scene.caravan_active and scene.caravan_orders.is_empty():
		scene.caravan_orders = scene._generate_caravan_orders()
	scene._sync_caravan_visual()
	_hydrate_extensions(scene, data)
	scene._sync_villager_jobs()
	scene._hydrate_pet_from_data(data)
	if not had_lm_save:
		scene._ensure_first_village_if_needed()
	scene._check_landmark_discoveries(false)
	scene._suppress_landmark_alerts = false
	scene._settlement_ready = true
	scene._sync_visible_resource_chunks(true)
	scene._sync_town_animals()
	scene._sync_town_animals()

	var hero_pos := scene.get_nearest_building_pos("barracks", scene.get_town_center_pos()) if scene.has_building_type("barracks") else scene.get_town_center_pos()
	scene._spawn_hero(hero_pos)

	scene.show_alert("欢迎回到无尽边境！已载入你的第 %d 天拓荒存档。" % scene.total_days_survived, Color(0.45, 0.9, 1.0), 4.5)


static func _build_extensions_save_dict(scene: TownScene) -> Dictionary:
	var out: Dictionary = scene.save_extensions.duplicate(true)
	if scene.event_state.is_empty():
		scene.event_state = scene._make_default_event_state(scene.total_days_survived, false)
	out["events"] = scene.event_state.duplicate(true)
	out["people"] = scene.people_state.duplicate(true)
	out["surfaces"] = scene._build_surfaces_save_dict()
	out["landmarks"] = scene._build_landmarks_save_dict()
	out["festivals"] = scene._build_festivals_save_dict()
	out["pet"] = scene._build_pet_save_dict()
	out["policy"] = scene._build_policy_save_dict()
	out["families"] = scene.family_state.duplicate(true)
	out["collection"] = scene.collection_state.duplicate(true)
	out["director"] = scene.director_state.duplicate(true)
	out["diplomacy"] = scene.diplomacy_state.duplicate(true)
	out["cave"] = scene.cave_state.duplicate(true)
	out["outpost"] = scene.outpost_state.duplicate(true)
	return out


static func _hydrate_people_state_from_data(scene: TownScene, data: Dictionary) -> void:
	scene.people_state = {"next_id": 1, "assignments": []}
	scene.festival_state = Festivals.make_season_state(scene.year, scene.season_index, scene.day_in_season)
	scene.family_state = Households.make_default_state()
	scene.collection_state = CollectionCatalog.make_default_state()
	scene.director_state = EventDirector.make_default_state(scene.villagers_lost, scene.total_days_survived)
	scene.diplomacy_state = Diplomacy.make_default_state()
	scene.cave_state = CaveRun.make_default_state()
	scene.outpost_state = Outpost.make_default_state()
	if not (data.get("extensions") is Dictionary):
		return
	var exts: Dictionary = data["extensions"]
	if not (exts.get("people") is Dictionary):
		return
	var raw_p: Dictionary = exts["people"]
	var clean_assigns: Array = []
	if raw_p.get("assignments") is Array:
		for item in raw_p["assignments"]:
			if item is Dictionary:
				var rid: int = int(item.get("resident_id", 0))
				var btype: String = str(item.get("type", ""))
				if rid > 0 and not btype.is_empty():
					clean_assigns.append({
						"cx": int(item.get("cx", 0)),
						"cy": int(item.get("cy", 0)),
						"type": btype,
						"resident_id": rid,
					})
	scene.people_state = {
		"next_id": maxi(1, int(raw_p.get("next_id", 1))),
		"assignments": clean_assigns,
	}


static func _hydrate_extensions(scene: TownScene, data: Dictionary) -> void:
	scene.save_extensions.clear()
	if data.get("extensions") is Dictionary:
		scene.save_extensions = (data["extensions"] as Dictionary).duplicate(true)

	if scene.save_extensions.get("events") is Dictionary:
		scene.event_state = scene._sanitize_event_state(scene.save_extensions["events"] as Dictionary)
	else:
		scene.event_state = scene._make_default_event_state(scene.total_days_survived, true)

	scene._hydrate_festivals_from_data(data)
	scene._hydrate_policy_from_data(data)
	scene._hydrate_families_from_data(data)
	scene._hydrate_collection_from_data(data)
	scene._hydrate_director_from_data(data)
	scene._hydrate_diplomacy_from_data(data)
	scene._hydrate_cave_from_data(data)
	scene._hydrate_outpost_from_data(data)
