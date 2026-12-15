## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: persistence. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const SavePipeline = preload("res://infrastructure/persistence/save_pipeline.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")
const RngStreams = preload("res://core/random/rng_streams.gd")
const PopulationApi = preload("res://modules/population/population_api.gd")
const ExplorationApi = preload("res://modules/exploration/exploration_api.gd")
const HistoryApi = preload("res://modules/history/history_api.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")
const PackLoader = preload("res://content/pack_loader.gd")
const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")
const NewspaperTask = preload("res://intelligence/tasks/newspaper.gd")
const AiConfigStore = preload("res://app/ai_config_store.gd")
const ResourceSnapshot = preload("res://scripts/controller/resource_snapshot.gd")
const VILLAGER_APPEARANCE_VARIANTS: int = 4
const ECONOMY_FIRM_BUILDING_TYPES: Dictionary = {
	"farm": true,
	"iron_mine": true,
	"bakery": true,
}
const ECONOMY_BLOCK_META_KEY: String = "save_blocked_economy_message"


# --- Save / Load via PillowfortStorage ---

static func load_ai_config(path: String = AiConfigStore.DEFAULT_CONFIG_PATH) -> Dictionary:
	return AiConfigStore.load_config(path)


static func save_ai_config(cfg: Dictionary, path: String = AiConfigStore.DEFAULT_CONFIG_PATH) -> Dictionary:
	return AiConfigStore.save_config(cfg, path)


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
				"appearance_variant": int(v.appearance_variant),
				"name": str(v.villager_name),
				"trait_id": str(v.trait_id),
				"talent_id": str(v.talent_id),
				"affinity": int(v.affinity),
				"gifts_today": int(v.gifts_today),
				"job_xp": xp_copy,
				"birth_day": int(v.birth_day),
				"carry_type": str(v.carry_type),
				"carry_amount": maxi(0, int(v.carry_amount)),
				"state_id": int(v.state),
				"pos_x": snappedf(float(v.position.x), 0.1),
				"pos_y": snappedf(float(v.position.y), 0.1),
				"target_x": snappedf(float(v.target_pos.x), 0.1),
				"target_y": snappedf(float(v.target_pos.y), 0.1),
				"hunger": float(v.hunger),
				"thirst": float(v.thirst),
				"clothing_need": float(v.clothing_need),
				"entertainment_need": float(v.entertainment_need),
				"faith_need": float(v.faith_need),
				"energy": float(v.energy),
				"hp": float(v.hp),
				"ai_current_task_id": str(v.ai_current_task_id),
				"ai_long_wait_sec": snappedf(float(v.ai_long_wait_sec), 0.01),
				"ai_known_messages": v.ai_known_messages.duplicate(true),
				"ai_commitments": v.ai_commitments.duplicate(true),
				"ai_wait_state": v.ai_wait_state.duplicate(true),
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
		"resource_deltas": _capture_resource_deltas(scene),
	}


## Resource-node deltas are captured from the same module chunks.gd uses on load, so a
## missing or renamed snapshot module fails loudly instead of silently saving no deltas.
static func _capture_resource_deltas(scene: TownScene) -> Dictionary:
	return ResourceSnapshot.capture(scene)


static func _restore_resource_deltas(scene: TownScene, data: Dictionary) -> void:
	ResourceSnapshot.restore(scene, data.get("resource_deltas", {}))


static func _setup_auto_save(scene: TownScene) -> void:
	scene._unsub_auto_save = PillowfortStorage.on_auto_save(
		func(_reason: String) -> Dictionary:
			return _auto_save_payload(scene),
		{"intervalMs": 15000},
		func(result: Dictionary) -> void:
			_on_auto_save_result(scene, result)
	)


## Auto-save shares the checkpoint guards; a blocked or unreadable state skips the write
## instead of rebuilding the save from a partial town.
static func _auto_save_payload(scene: TownScene) -> Dictionary:
	if not is_instance_valid(scene):
		return {}
	var block: Dictionary = _checkpoint_block(scene)
	if not block.is_empty():
		if not bool(block.get("deferred", false)):
			_note_save_blocked(scene, str(block.get("error", "自动保存被拒绝")), true)
		return {}
	var payload: Dictionary = _build_save_dict(scene)
	if OS.has_feature("web"):
		var budget: Dictionary = SavePipeline.check_web_payload_budget_from_json(JSON.stringify(payload))
		scene.last_save_bytes = int(budget.get("bytes", 0))
		if not bool(budget.get("ok", true)):
			_note_save_blocked(scene, "自动保存体积超出网页存储上限（%s）" % str(budget.get("reason", "")), true)
			return {}
	return {GameData.SAVE_KEY: payload}


static func _on_auto_save_result(scene: TownScene, result: Dictionary) -> void:
	if not is_instance_valid(scene):
		return
	if result.has("bytes"):
		scene.last_save_bytes = int(result["bytes"])
	if bool(result.get("ok", false)):
		scene.last_save_result = {"ok": true, "data": null, "auto": true, "error": "", "reason": str(result.get("reason", ""))}
		return
	_note_save_blocked(scene, "自动保存失败：%s" % str(result.get("error", "未知错误")), true)


static func _note_save_blocked(scene: TownScene, message: String, is_auto: bool) -> void:
	var previous := str(scene.last_save_result.get("error", ""))
	scene.last_save_result = {"ok": false, "data": null, "auto": is_auto, "error": message}
	if previous != message:
		scene.show_alert(message, Color(1.0, 0.45, 0.35), 5.0)


## Returns an empty Dictionary when a checkpoint may be written, else a reason.
## `deferred` means the caller must not alert: the day calendar writes once settlement ends.
static func _checkpoint_block(scene: TownScene) -> Dictionary:
	if scene.is_game_over:
		return {"deferred": false, "error": "游戏已结束"}
	if scene.is_loading_save:
		return {"deferred": true, "error": "存档还原中，暂不写入"}
	if scene.save_overwrite_blocked or scene.loaded_schema_version > SavePipeline.CURRENT_SCHEMA_VERSION:
		return {"deferred": false, "error": "原存档校验/版本保护，禁止覆盖"}
	if scene.is_settling_new_day:
		return {"deferred": true, "error": "日结结算中，写入延后到整日结束"}
	var unrestorable: Array = _collect_unrestorable_buildings(scene)
	if not unrestorable.is_empty():
		return {
			"deferred": false,
			"unrestorable": unrestorable,
			"error": "建筑无法完整还原，已保留原档：%s" % SavePipeline.format_unrestorable(unrestorable),
		}
	return {}


static func _collect_unrestorable_buildings(scene: TownScene) -> Array:
	var unrestorable: Array = []
	for b in scene.buildings.values():
		if not (b is Dictionary):
			unrestorable.append({"type": "", "cx": null, "cy": null, "reason": "record_not_dict"})
			continue
		var record: Dictionary = b
		var btype := str(record.get("type", ""))
		if GameData.BUILDINGS.has(btype):
			continue
		var cx: Variant = null
		var cy: Variant = null
		if record.get("cell") is Vector2i:
			var cell: Vector2i = record["cell"]
			cx = cell.x
			cy = cell.y
		unrestorable.append({"type": btype, "cx": cx, "cy": cy, "reason": "unknown_type"})
	return unrestorable


static func _save_checkpoint(scene: TownScene) -> Dictionary:
	var block: Dictionary = _checkpoint_block(scene)
	if not block.is_empty():
		var err := {"ok": false, "data": null, "error": str(block.get("error", "")), "deferred": bool(block.get("deferred", false))}
		if bool(block.get("deferred", false)):
			return err
		_note_save_blocked(scene, "存档被拒绝：%s" % str(err["error"]), false)
		return err
	var payload: Dictionary = _build_save_dict(scene)
	# One serialization serves the byte count, the Web budget check and the write itself;
	# the storage layer parses this same JSON for its normalized cache.
	var encoded_payload: String = JSON.stringify(payload)
	var payload_bytes: int = encoded_payload.to_utf8_buffer().size()
	scene.last_save_bytes = payload_bytes
	if OS.has_feature("web"):
		var budget: Dictionary = SavePipeline.check_web_payload_budget_from_json(encoded_payload)
		scene.last_save_bytes = int(budget.get("bytes", payload_bytes))
		if not bool(budget.get("ok", true)):
			var budget_err := {"ok": false, "data": null, "error": "存档体积超出网页存储上限（%s）" % str(budget.get("reason", ""))}
			_note_save_blocked(scene, "存档被拒绝：%s" % str(budget_err["error"]), false)
			return budget_err
	var res: Dictionary = await PillowfortStorage.set_serialized_value(GameData.SAVE_KEY, encoded_payload, payload)
	# Keep only the status: storing `res["data"]` would duplicate the whole payload per save.
	scene.last_save_result = {
		"ok": bool(res.get("ok", false)),
		"data": null,
		"error": str(res.get("error", "")),
	}
	if not bool(res.get("ok", false)):
		scene.show_alert("存档写入失败：%s" % str(res.get("error", "未知错误")), Color(1.0, 0.45, 0.35), 4.0)
	return res


## Single success judgment shared by "save" and "save then leave" UI paths.
## Returns the checkpoint result; the caller may only change scenes when `ok` is true.
static func _save_and_report_failure(scene: TownScene) -> Dictionary:
	var res: Dictionary = await _save_checkpoint(scene)
	if not bool(res.get("ok", false)):
		scene.show_alert(
			"保存失败，进度仍在本次游戏中，可稍后重试：%s" % str(res.get("error", "未知错误")),
			Color(1.0, 0.45, 0.35),
			4.5,
		)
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
	var pack_chk: Dictionary = PackLoader.check_save_pack_requirements(mig["data"] as Dictionary, GameData.active_content_packs)
	if not bool(pack_chk.get("ok", false)):
		scene._start_fresh_settlement()
		scene.save_overwrite_blocked = true
		scene.last_pack_recovery_info = pack_chk.duplicate(true)
		scene.show_alert(str(pack_chk.get("error", "内容包缺失，已保留原档")), Color(1.0, 0.45, 0.35), 5.0)
		return
	scene.last_pack_recovery_info.clear()
	scene.save_overwrite_blocked = false
	if scene.has_meta(ECONOMY_BLOCK_META_KEY):
		scene.remove_meta(ECONOMY_BLOCK_META_KEY)
	var data: Dictionary = mig["data"]
	scene.loaded_schema_version = maxi(SavePipeline.MIN_SUPPORTED_SCHEMA_VERSION, int(mig["source_schema_version"]))
	scene.is_loading_save = true
	scene._init_noise(int(data.get("world_seed", 202612)))
	scene._reset_landmarks_state()
	scene._reset_pet_state()
	scene._reset_neighborhood_cache()
	scene.ai_session_id += 1
	scene.active_ai_build_plan.clear()
	scene.ai_plan_preview_cells.clear()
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
		for sk_extra in scdict.keys():
			var sk_str: String = str(sk_extra)
			if GameData.SEASONAL_CROPS.has(sk_str) and not scene.specialty_crops.has(sk_str):
				scene.specialty_crops[sk_str] = int(scdict[sk_extra])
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

	var unrestorable_buildings: Array = []
	if data.get("buildings") is Array:
		var building_records: Array = data["buildings"]
		var building_check: Dictionary = SavePipeline.inspect_save_buildings(building_records, GameData.BUILDINGS)
		unrestorable_buildings = (building_check.get("unrestorable", []) as Array).duplicate(true)
		var flagged_index: Dictionary = {}
		for issue in unrestorable_buildings:
			if issue is Dictionary:
				flagged_index[int((issue as Dictionary).get("index", -1))] = true
		for i in range(building_records.size()):
			if flagged_index.has(i):
				continue
			var item: Variant = building_records[i]
			var rec: Dictionary = item
			var btype := str(rec.get("type", ""))
			var cell := Vector2i(int(rec.get("cx", 0)), int(rec.get("cy", 0)))
			var lv := int(rec.get("level", 1))
			var bid := scene._spawn_building(btype, cell, true, lv)
			if bid == -1 or not scene.buildings.has(bid):
				unrestorable_buildings.append({"index": i, "type": btype, "cx": cell.x, "cy": cell.y, "reason": "spawn_failed"})
				continue
			scene.buildings[bid]["hp"] = float(rec.get("hp", scene.buildings[bid]["max_hp"]))
			scene.buildings[bid]["target_mode"] = clampi(int(rec.get("target_mode", 0)), 0, 2)
			if btype == "farm":
				var scrop := str(rec.get("crop_id", GameData.get_default_crop_for_season(scene.season_index)))
				if GameData.SEASONAL_CROPS.has(scrop):
					scene.buildings[bid]["crop_id"] = scrop
				scene.buildings[bid]["auto_crop"] = bool(rec.get("auto_crop", true))
				scene._update_farm_crop_badge(scene.buildings[bid])
			scene._update_building_hp_visual(scene.buildings[bid])
		if not unrestorable_buildings.is_empty():
			# Keep the original file untouched until every record can be rebuilt.
			scene.save_overwrite_blocked = true
			scene.set_meta("save_blocked_buildings", unrestorable_buildings.duplicate(true))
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
		var rids_to_scan: Array = []
		for vd_scan in vdata:
			if vd_scan is Dictionary:
				rids_to_scan.append(int(vd_scan.get("resident_id", 0)))
		if data.get("extensions") is Dictionary:
			var ex_pre: Dictionary = data["extensions"]
			if ex_pre.get("outpost") is Dictionary:
				for or_v in (ex_pre["outpost"] as Dictionary).get("residents", []):
					if or_v is Dictionary:
						rids_to_scan.append(int((or_v as Dictionary).get("resident_id", 0)))
		var next_alloc: int = IdAllocator.raise_resident_floor(scene.people_state, rids_to_scan)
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
					rid = IdAllocator.allocate_resident_id(scene.people_state)
					next_alloc = maxi(next_alloc, rid + 1)
				seen_rids[rid] = true
				var vtalent := str(vd.get("talent_id", ""))
				var vxp: Dictionary = vd.get("job_xp", {}) if vd.get("job_xp") is Dictionary else {}
				var vbirth: int = int(vd.get("birth_day", -1))
				var roll_needs: bool = not vd.has("hunger")
				var vnode := scene._spawn_villager(vn, vpos, vt, va, rid, vtalent, vxp, vbirth, roll_needs)
				vnode.gifts_today = clampi(int(vd.get("gifts_today", 0)), 0, 2)
				var saved_appearance := int(vd.get("appearance_variant", -1))
				if saved_appearance < 0:
					# Old saves have no appearance id; derive a stable one from the resident id.
					saved_appearance = absi(rid - 1) % VILLAGER_APPEARANCE_VARIANTS
				vnode.appearance_variant = saved_appearance
				vnode._refresh_appearance()
				if vd.has("hunger"):
					vnode.hunger = clampf(float(vd["hunger"]), 0.0, 100.0)
				if vd.has("thirst"):
					vnode.thirst = clampf(float(vd["thirst"]), 0.0, 100.0)
				if vd.has("clothing_need"):
					vnode.clothing_need = clampf(float(vd["clothing_need"]), 0.0, 100.0)
				if vd.has("entertainment_need"):
					vnode.entertainment_need = clampf(float(vd["entertainment_need"]), 0.0, 100.0)
				if vd.has("faith_need"):
					vnode.faith_need = clampf(float(vd["faith_need"]), 0.0, 100.0)
				if vd.has("energy"):
					vnode.energy = clampf(float(vd["energy"]), 0.0, 100.0)
				if vd.has("hp"):
					vnode.hp = clampf(float(vd["hp"]), 0.0, vnode.max_hp)
				vnode.ai_current_task_id = str(vd.get("ai_current_task_id", ""))
				vnode.ai_long_wait_sec = maxf(0.0, float(vd.get("ai_long_wait_sec", 0.0)))
				vnode.ai_known_messages.clear()
				if vd.get("ai_known_messages") is Array:
					for km in vd["ai_known_messages"]:
						if km is Dictionary:
							vnode.ai_known_messages.append((km as Dictionary).duplicate(true))
				vnode.ai_commitments = (vd["ai_commitments"] as Dictionary).duplicate(true) if vd.get("ai_commitments") is Dictionary else {}
				vnode.ai_wait_state = (vd["ai_wait_state"] as Dictionary).duplicate(true) if vd.get("ai_wait_state") is Dictionary else {}
				if vd.has("pos_x") and vd.has("pos_y"):
					vnode.position = Vector2(float(vd["pos_x"]), float(vd["pos_y"]))
				var saved_ctype: String = str(vd.get("carry_type", ""))
				var saved_camt: int = maxi(0, int(vd.get("carry_amount", 0)))
				if not saved_ctype.is_empty() and saved_camt > 0:
					vnode.carry_type = saved_ctype
					vnode.carry_amount = saved_camt
					vnode.target_pos = Vector2(float(vd.get("target_x", vpos.x)), float(vd.get("target_y", vpos.y)))
					vnode.state = vnode.State.HAULING
					vnode._update_carry_visual()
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
	_restore_resource_deltas(scene, data)
	scene._settlement_ready = true
	scene._sync_visible_resource_chunks(true)
	scene._sync_town_animals()
	scene._sync_town_animals()

	var hero_pos := scene.get_nearest_building_pos("barracks", scene.get_town_center_pos()) if scene.has_building_type("barracks") else scene.get_town_center_pos()
	scene._spawn_hero(hero_pos)
	scene.is_loading_save = false

	var economy_alert: String = str(scene.get_meta(ECONOMY_BLOCK_META_KEY, ""))
	if not unrestorable_buildings.is_empty():
		var building_alert: String = "存档中有 %d 条建筑无法还原，已保留原档不覆盖：%s。补回对应内容后再保存。" % [
			unrestorable_buildings.size(),
			SavePipeline.format_unrestorable(unrestorable_buildings),
		]
		if not economy_alert.is_empty():
			building_alert += "\n" + economy_alert
		scene.show_alert(building_alert, Color(1.0, 0.45, 0.35), 9.0)
	elif not economy_alert.is_empty():
		scene.show_alert(economy_alert, Color(1.0, 0.45, 0.35), 9.0)
	else:
		scene.show_alert("欢迎回到无尽边境！已载入你的第 %d 天拓荒存档。" % scene.total_days_survived, Color(0.45, 0.9, 1.0), 4.5)


static func _build_extensions_save_dict(scene: TownScene) -> Dictionary:
	var out: Dictionary = scene.save_extensions.duplicate(true)
	if scene.event_state.is_empty():
		scene.event_state = scene._make_default_event_state(scene.total_days_survived, false)
	out["events"] = scene.event_state.duplicate(true)
	out["people"] = scene.people_state.duplicate(true)
	out["resident_life"] = scene.life_state.duplicate(true)
	out["town_economy"] = scene.economy_state.duplicate(true)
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
	out["ids"] = scene.id_state.duplicate(true)
	if scene.rng_streams != null:
		out["rng_streams"] = scene.rng_streams.export_state()
	out["weather"] = {"daily_weather_id": scene.daily_weather_id}
	out["economy"] = {"trade_records": scene.trade_records.duplicate(true), "quote_version": scene.market_quote_version}
	out["finance_ledger"] = scene.finance_ledger.duplicate(true)
	out["history"] = scene.history_state.duplicate(true)
	if not scene.ai_memory_state.is_empty():
		out["ai_memory"] = scene.ai_memory_state.duplicate(true)
	if not scene.ai_press_state.is_empty():
		out["ai_press"] = scene.ai_press_state.duplicate(true)
	out["content_packs"] = PackLoader.export_active_pack_refs(GameData.active_content_packs)
	out["sim_clock"] = {
		"day_progress": float(scene.day_progress),
		"tax_timer": float(scene.tax_timer),
		"villager_growth_timer": float(scene.villager_growth_timer),
		"morale_exact": float(scene.morale),
	}
	if not scene.active_expedition.is_empty():
		out["exploration"] = ExplorationApi.make_expedition_save(scene.active_expedition)
	else:
		out.erase("exploration")
	return out


## Guards extensions.resident_life against malformed records without paying out or settling days.
## Keeps every valid resident ID, including outpost residents absent from scene.villagers.
static func _sanitize_life_state(raw: Variant, cur_day: int) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var raw_map: Dictionary = raw
	var chosen_keys: Dictionary = {}
	for raw_key in raw_map.keys():
		var rid: int = _parse_life_rid(raw_key)
		if rid <= 0:
			continue
		if not chosen_keys.has(rid):
			chosen_keys[rid] = raw_key
		elif not _is_canonical_life_key(chosen_keys[rid], rid) and _is_canonical_life_key(raw_key, rid):
			chosen_keys[rid] = raw_key
	var rids: Array = chosen_keys.keys()
	rids.sort()
	var out: Dictionary = {}
	for rid_v in rids:
		var rid: int = int(rid_v)
		var clean: Dictionary = _sanitize_life_record(raw_map[chosen_keys[rid]], cur_day)
		if not clean.is_empty():
			out[str(rid)] = clean
	return out


static func _parse_life_rid(raw_key: Variant) -> int:
	if raw_key is int:
		return int(raw_key)
	if not (raw_key is String):
		return 0
	var key_text: String = str(raw_key)
	if key_text.is_empty() or not key_text.is_valid_int():
		return 0
	return int(key_text)


static func _is_canonical_life_key(raw_key: Variant, rid: int) -> bool:
	if raw_key is String:
		return str(raw_key) == str(rid)
	return raw_key is int and int(raw_key) == rid


static func _is_life_integer(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) != TYPE_FLOAT:
		return false
	var number: float = float(value)
	return is_finite(number) and number == floor(number) and absf(number) <= 9.0e15


static func _sanitize_life_record(raw: Variant, cur_day: int) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var rec: Dictionary = raw
	for text_key in ["preferred", "goal", "reason"]:
		if not rec.has(text_key) or not (rec[text_key] is String):
			return {}
	if not rec.has("events") or not (rec["events"] is Array):
		return {}
	var events: Array[String] = []
	for event_v in (rec["events"] as Array).slice(-6):
		if not (event_v is String):
			return {}
		events.append(str(event_v))
	for int_key in ["coins", "received", "spent", "last_day", "last_grant_day"]:
		if not rec.has(int_key) or not _is_life_integer(rec[int_key]):
			return {}
	var coins: int = int(rec["coins"])
	var received: int = int(rec["received"])
	var spent: int = int(rec["spent"])
	var last_day: int = int(rec["last_day"])
	var last_grant_day: int = int(rec["last_grant_day"])
	if coins < 0 or received < 0 or spent < 0 or coins != received - spent:
		return {}
	if received % PopulationApi.STUDY_GRANT != 0 or spent % PopulationApi.STUDY_FEE != 0:
		return {}
	if received > cur_day * PopulationApi.STUDY_GRANT or spent > cur_day * PopulationApi.STUDY_FEE:
		return {}
	if last_day < 0 or last_day > cur_day:
		return {}
	if last_grant_day < -1 or last_grant_day > cur_day:
		return {}
	return {
		"preferred": str(rec["preferred"]),
		"goal": str(rec["goal"]),
		"reason": str(rec["reason"]),
		"coins": coins,
		"received": received,
		"spent": spent,
		"last_day": last_day,
		"last_grant_day": last_grant_day,
		"events": events,
	}


## Blocks overwriting the original save and records the load-time economy warning.
static func _block_economy_overwrite(scene: TownScene, message: String) -> void:
	scene.save_overwrite_blocked = true
	if not scene.has_meta(ECONOMY_BLOCK_META_KEY):
		scene.set_meta(ECONOMY_BLOCK_META_KEY, message)
	scene.show_alert(str(scene.get_meta(ECONOMY_BLOCK_META_KEY, message)), Color(1.0, 0.45, 0.35), 9.0)


## Drops firm records whose farm, iron mine or bakery building no longer exists.
## Returns true when any firm record was removed.
static func _filter_economy_firms(scene: TownScene) -> bool:
	if not (scene.economy_state.get("firms") is Dictionary):
		return false
	var valid_keys: Dictionary = {}
	for b_v in scene.buildings.values():
		if not (b_v is Dictionary):
			continue
		var b: Dictionary = b_v
		var btype: String = str(b.get("type", ""))
		if not ECONOMY_FIRM_BUILDING_TYPES.has(btype):
			continue
		var cell_v: Variant = b.get("cell")
		if not (cell_v is Vector2i):
			continue
		var cell: Vector2i = cell_v
		valid_keys["%s@%d,%d" % [btype, cell.x, cell.y]] = true
	var firms: Dictionary = scene.economy_state["firms"]
	var kept: Dictionary = {}
	for key_v in firms.keys():
		if valid_keys.has(str(key_v)):
			kept[key_v] = firms[key_v]
	scene.economy_state["firms"] = kept
	return kept.size() < firms.size()


## Keeps wallets of restored residents and already allocated IDs awaiting settlement.
## Returns true when any wallet record was removed.
static func _filter_economy_wallets(scene: TownScene) -> bool:
	if not (scene.economy_state.get("wallets") is Dictionary):
		return false
	var active_rids: Dictionary = {}
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		if rid > 0:
			active_rids[rid] = true
	for resident_v in scene.outpost_state.get("residents", []):
		if not (resident_v is Dictionary):
			continue
		var rid: int = int((resident_v as Dictionary).get("resident_id", 0))
		if rid > 0:
			active_rids[rid] = true
	var next_id: int = maxi(1, int(scene.people_state.get("next_id", 1)))
	var wallets: Dictionary = scene.economy_state["wallets"]
	var kept: Dictionary = {}
	for key_v in wallets.keys():
		var rid: int = _parse_life_rid(key_v)
		if rid <= 0:
			continue
		if active_rids.has(rid) or rid < next_id:
			kept[key_v] = wallets[key_v]
	scene.economy_state["wallets"] = kept
	return kept.size() < wallets.size()


static func _hydrate_people_state_from_data(scene: TownScene, data: Dictionary) -> void:
	scene.people_state = {"next_id": 1, "assignments": []}
	scene.life_state = {}
	scene.economy_state = LedgerApi.economy_default()
	scene.id_state = {"next_pet_id": 1}
	scene.runtime_id_state = {"next_runtime_node_id": 1}
	scene.daily_weather_id = "clear"
	scene.weather_history.clear()
	scene.trade_records.clear()
	scene.finance_ledger = LedgerApi.make_default_state()
	scene.market_quote_version = 1
	scene.history_state = HistoryApi.make_default_state()
	scene.ai_memory_state = ReflectionTask.make_default_state()
	scene.ai_press_state = NewspaperTask.make_default_state()
	scene.active_expedition.clear()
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
	var clean_assigns: Array = PopulationApi.deduplicate_assignments(raw_p.get("assignments", []) if raw_p.get("assignments") is Array else [])
	var clean_resv: Dictionary = (raw_p["reservations"] as Dictionary).duplicate(true) if raw_p.get("reservations") is Dictionary else {}
	scene.people_state = {
		"next_id": maxi(1, int(raw_p.get("next_id", 1))),
		"assignments": clean_assigns,
		"reservations": clean_resv,
	}


static func _hydrate_extensions(scene: TownScene, data: Dictionary) -> void:
	scene.save_extensions.clear()
	if data.get("extensions") is Dictionary:
		scene.save_extensions = (data["extensions"] as Dictionary).duplicate(true)

	if scene.save_extensions.get("events") is Dictionary:
		scene.event_state = scene._sanitize_event_state(scene.save_extensions["events"] as Dictionary)
	else:
		scene.event_state = scene._make_default_event_state(scene.total_days_survived, true)

	if scene.save_extensions.get("ids") is Dictionary:
		var raw_ids: Dictionary = scene.save_extensions["ids"]
		scene.id_state = {"next_pet_id": maxi(1, int(raw_ids.get("next_pet_id", 1)))}
	if scene.save_extensions.get("weather") is Dictionary:
		scene.daily_weather_id = str((scene.save_extensions["weather"] as Dictionary).get("daily_weather_id", "clear"))
	if scene.save_extensions.get("economy") is Dictionary:
		var econ: Dictionary = scene.save_extensions["economy"]
		scene.market_quote_version = maxi(1, int(econ.get("quote_version", 1)))
		if econ.get("trade_records") is Array:
			for tr in econ["trade_records"]:
				if tr is Dictionary:
					scene.trade_records.append((tr as Dictionary).duplicate(true))
	if scene.rng_streams == null:
		scene.rng_streams = RngStreams.new()
	var raw_rng: Dictionary = scene.save_extensions["rng_streams"] if scene.save_extensions.get("rng_streams") is Dictionary else {}
	scene.rng_streams.import_state(raw_rng, scene.world_seed)

	if scene.save_extensions.get("finance_ledger") is Dictionary:
		scene.finance_ledger = LedgerApi.sanitize_state(scene.save_extensions["finance_ledger"] as Dictionary)
	if scene.save_extensions.has("town_economy"):
		var checked: Dictionary = LedgerApi.economy_restore_checked(
			scene.save_extensions["town_economy"],
			scene.total_days_survived
		)
		var state_v: Variant = checked.get("state", null)
		var state_valid: bool = state_v is Dictionary
		scene.economy_state = (state_v as Dictionary) if state_valid else LedgerApi.economy_default()
		if not bool(checked.get("ok", false)) or not state_valid:
			var reason: String = str(checked.get("reason", ""))
			var message: String = "经济账本异常已保留原档"
			if not reason.is_empty():
				message += "（%s）" % reason
			_block_economy_overwrite(scene, message)
	else:
		scene.economy_state = LedgerApi.economy_default()
	if scene.save_extensions.get("history") is Dictionary:
		scene.history_state = HistoryApi.sanitize_state(scene.save_extensions["history"] as Dictionary)
	if scene.save_extensions.get("ai_memory") is Dictionary:
		scene.ai_memory_state = ReflectionTask.sanitize_state(scene.save_extensions["ai_memory"] as Dictionary)
	if scene.save_extensions.get("ai_press") is Dictionary:
		scene.ai_press_state = NewspaperTask.sanitize_state(scene.save_extensions["ai_press"] as Dictionary)
	if scene.save_extensions.get("sim_clock") is Dictionary:
		var sc: Dictionary = scene.save_extensions["sim_clock"]
		scene.day_progress = clampf(float(sc.get("day_progress", scene.day_progress)), 0.0, 0.9999)
		scene.tax_timer = clampf(float(sc.get("tax_timer", scene.tax_timer)), 0.0, 12.0)
		scene.villager_growth_timer = clampf(float(sc.get("villager_growth_timer", scene.villager_growth_timer)), 0.0, 28.0)
		if sc.has("morale_exact"):
			scene.morale = clampf(float(sc["morale_exact"]), 0.0, 100.0)
	var restored_exp: Dictionary = ExplorationApi.restore_expedition_save(scene.save_extensions.get("exploration", {}))
	if not restored_exp.is_empty():
		scene.active_expedition = restored_exp
		for rid in ExplorationApi.resolve_participant_rids(restored_exp):
			var ev_node: Node2D = scene.get_villager_by_resident_id(rid)
			if ev_node != null and is_instance_valid(ev_node):
				ev_node.send_on_expedition()

	scene._hydrate_festivals_from_data(data)
	scene._hydrate_policy_from_data(data)
	scene._hydrate_families_from_data(data)
	scene._hydrate_collection_from_data(data)
	scene._hydrate_director_from_data(data)
	scene._hydrate_diplomacy_from_data(data)
	scene._hydrate_cave_from_data(data)
	scene._hydrate_outpost_from_data(data)
	# Never let an orphaned wallet attach to a future recruit with the same ID.
	var accounts := _sanitize_life_state(scene.save_extensions.get("resident_life", {}), scene.total_days_survived)
	scene.life_state = {}
	for resident in scene.villagers:
		var key := str(resident.resident_id)
		if accounts.has(key):
			scene.life_state[key] = accounts[key]
	for resident in scene.outpost_state.get("residents", []):
		var key := str(int(resident["resident_id"]))
		if accounts.has(key):
			scene.life_state[key] = accounts[key]
	var firms_lost: bool = _filter_economy_firms(scene)
	var wallets_lost: bool = _filter_economy_wallets(scene)
	if firms_lost or wallets_lost:
		_block_economy_overwrite(scene, "经济账本异常已保留原档：企业或钱包记录与存档不一致")
