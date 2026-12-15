## Godot 4.5+ · res://scenes/main.tscn
## Own scene lifecycle and forward existing calls to the controller sections.
extends "res://scripts/controller/scene_state.gd"

const TerrainOps = preload("res://scripts/controller/terrain.gd")
const ChunksOps = preload("res://scripts/controller/chunks.gd")
const BuildingIndexOps = preload("res://scripts/controller/building_index.gd")
const ResidentsOps = preload("res://scripts/controller/residents.gd")
const LifeOps = preload("res://scripts/controller/resident_life.gd")
const EconomyOps = preload("res://scripts/controller/town_economy.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")
const GarrisonOps = preload("res://scripts/controller/garrison.gd")
const ResourceViewsOps = preload("res://scripts/controller/resource_views.gd")
const ConstructionOps = preload("res://scripts/controller/construction.gd")
const InventoryOps = preload("res://scripts/controller/inventory.gd")
const PlacementOps = preload("res://scripts/controller/placement.gd")
const EffectsOps = preload("res://scripts/controller/effects.gd")
const InputOps = preload("res://scripts/controller/input.gd")
const InspectorOps = preload("res://scripts/controller/inspector.gd")
const WelfareOps = preload("res://scripts/controller/welfare.gd")
const CalendarOps = preload("res://scripts/controller/calendar.gd")
const ProductionOps = preload("res://scripts/controller/production.gd")
const FarmingOps = preload("res://scripts/controller/farming.gd")
const CommissionsOps = preload("res://scripts/controller/commissions.gd")
const HazardsOps = preload("res://scripts/controller/hazards.gd")
const EncountersOps = preload("res://scripts/controller/encounters.gd")
const QueriesOps = preload("res://scripts/controller/queries.gd")
const GatheringOps = preload("res://scripts/controller/gathering.gd")
const ResearchOps = preload("res://scripts/controller/research.gd")
const RankOps = preload("res://scripts/controller/rank.gd")
const MarketOps = preload("res://scripts/controller/market.gd")
const ExpeditionOps = preload("res://scripts/controller/expedition.gd")
const MilestonesOps = preload("res://scripts/controller/milestones.gd")
const WeatherOps = preload("res://scripts/controller/weather.gd")
const PersistenceOps = preload("res://scripts/controller/persistence.gd")
const HudBuildOps = preload("res://scripts/controller/hud_build.gd")
const DialogsOps = preload("res://scripts/controller/dialogs.gd")
const HudRefreshOps = preload("res://scripts/controller/hud_refresh.gd")
const EventsOps = preload("res://scripts/controller/events.gd")
const AssignmentsOps = preload("res://scripts/controller/assignments.gd")
const SurfacesOps = preload("res://scripts/controller/surfaces.gd")
const LandmarksOps = preload("res://scripts/controller/landmarks.gd")
const FestivalsOps = preload("res://scripts/controller/festivals.gd")
const PetsOps = preload("res://scripts/controller/pets.gd")
const NeighborhoodOps = preload("res://scripts/controller/neighborhood.gd")
const PolicyOps = preload("res://scripts/controller/policy.gd")
const FamiliesOps = preload("res://scripts/controller/families.gd")
const MuseumOps = preload("res://scripts/controller/museum.gd")
const DirectorOps = preload("res://scripts/controller/director.gd")
const DiplomacyOps = preload("res://scripts/controller/diplomacy.gd")
const CaveOps = preload("res://scripts/controller/cave.gd")
const OutpostOps = preload("res://scripts/controller/outpost.gd")
const SimClock = preload("res://core/clock/sim_clock.gd")
const WorldScheduler = preload("res://core/scheduler/world_scheduler.gd")
const AiRuntime = preload("res://app/ai_runtime.gd")


func _ready() -> void:
	if PillowfortGamepad != null:
		PillowfortGamepad.clear_controls()
	world_renderer.controller = self
	fx_root.controller = self
	_init_world_scheduler()

	# Fast-forward callers set is_headless_sim before add_child(): keep only an empty
	# HUD layer so existing hide calls work, and skip building the full control tree.
	if is_headless_sim:
		_init_headless_hud_layer()
	else:
		_build_hud()

	if GameData.pending_load_save and not GameData.cached_save_data.is_empty():
		_hydrate_from_save(GameData.cached_save_data)
		GameData.pending_load_save = false
	else:
		_start_fresh_settlement()

	_prepare_upcoming_wave_preview()
	_init_weather_particles()
	_setup_auto_save()
	if not is_headless_sim:
		_refresh_hud()
		_refresh_build_bar()
		_update_milestone_ui()

	camera.position = get_town_center_pos()
	camera.zoom = Vector2(1.0, 1.0)
	_ensure_chunks_around(camera.position, 2, 99)
	_recompute_irrigation()
	_sync_visible_resource_chunks(true)


## Headless fast-forward keeps no HUD controls. The empty layer preserves the node
## contract used by perf/fast_sim.gd and tests that hide the HUD.
func _init_headless_hud_layer() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.name = "HeadlessHudLayer"
	hud_layer.layer = 10
	hud_layer.visible = false
	add_child(hud_layer)


func _exit_tree() -> void:
	if pastoral_modal != null:
		AiRuntime.release_dialogue(pastoral_modal.dialogue_task)
	if _unsub_auto_save.is_valid():
		_unsub_auto_save.call()
	PolicyOps.clear_policy_listeners(self)
	if world_scheduler != null:
		(world_scheduler as WorldScheduler).reset()


func _init_world_scheduler() -> void:
	if world_scheduler == null or not (world_scheduler is WorldScheduler):
		world_scheduler = WorldScheduler.new()
	var ws := world_scheduler as WorldScheduler
	ws.reset()
	ws.register_phase("calendar", func(s_dt: float) -> void: _tick_time_and_seasons(s_dt))
	ws.register_phase("welfare", func(s_dt: float) -> void: _tick_happiness(s_dt))
	ws.register_phase("taxes", func(s_dt: float) -> void: _tick_taxes(s_dt))
	ws.register_phase("buildings", func(s_dt: float) -> void: _tick_buildings(s_dt))
	ws.register_phase("residents", func(s_dt: float) -> void: _tick_residents(s_dt))
	ws.register_phase("research", func(s_dt: float) -> void: _tick_research(s_dt))
	ws.register_phase("hero", func(s_dt: float) -> void: _tick_hero_and_abilities(s_dt))
	ws.register_phase("projectiles", func(s_dt: float) -> void: _tick_projectiles(s_dt))
	ws.register_phase("vfx", func(s_dt: float) -> void: _tick_vfx(s_dt))
	ws.register_phase("expedition", func(s_dt: float) -> void: _tick_expedition(s_dt))
	ws.register_phase("caravan", func(s_dt: float) -> void: _tick_caravan(s_dt))
	ws.register_phase("events", func(s_dt: float) -> void: _tick_events(s_dt))
	ws.register_phase("weather", func(s_dt: float) -> void: _tick_weather(s_dt))
	ws.register_phase("animals", func(s_dt: float) -> void: _tick_town_animals(s_dt))


func step_world_simulation(sim_dt: float, measure_perf: bool = false) -> Dictionary:
	if world_scheduler == null or not (world_scheduler is WorldScheduler):
		_init_world_scheduler()
	return (world_scheduler as WorldScheduler).run_step(sim_dt, measure_perf)


func _tick_residents(sim_dt: float) -> void:
	ResidentsOps.tick_residents(self, sim_dt)


func get_town_center_pos() -> Vector2:
	return TerrainOps.get_town_center_pos()


func _cell_to_world(cell: Vector2i) -> Vector2:
	return TerrainOps._cell_to_world(cell)


func _world_to_cell(wpos: Vector2) -> Vector2i:
	return TerrainOps._world_to_cell(wpos)


func _cell_to_chunk(cell: Vector2i) -> Vector2i:
	return TerrainOps._cell_to_chunk(cell)


func _init_noise(seed_val: int) -> void:
	TerrainOps._init_noise(self, seed_val)


func _river_meander_raw(u: float, band_idx: int) -> float:
	return TerrainOps._river_meander_raw(self, u, band_idx)


func _is_river_cell(cell: Vector2i) -> bool:
	return TerrainOps._is_river_cell(self, cell)


func _is_pond_cell(cell: Vector2i) -> bool:
	return TerrainOps._is_pond_cell(self, cell)


func _compute_terrain_type(cell: Vector2i) -> int:
	return TerrainOps._compute_terrain_type(self, cell)


func _is_adjacent_to_water_raw(cell: Vector2i) -> bool:
	return TerrainOps._is_adjacent_to_water_raw(self, cell)


func _pick_clustered_resource(cell: Vector2i, btype: int, dist_center: float, rng: RandomNumberGenerator) -> Dictionary:
	return TerrainOps._pick_clustered_resource(self, cell, btype, dist_center, rng)


func get_terrain_at(cell: Vector2i) -> int:
	return TerrainOps.get_terrain_at(self, cell)


func _generate_chunk(cpos: Vector2i, spawn_resources: bool = true) -> void:
	ChunksOps._generate_chunk(self, cpos, spawn_resources)


func _ensure_chunks_around(world_pos: Vector2, chunk_radius: int = 2, max_per_call: int = 3) -> void:
	ChunksOps._ensure_chunks_around(self, world_pos, chunk_radius, max_per_call)


func _process_pending_chunks(max_per_frame: int = 2) -> void:
	ChunksOps._process_pending_chunks(self, max_per_frame)


func _mark_territory_dirty() -> void:
	BuildingIndexOps._mark_territory_dirty(self)


func get_buildings_of_type(btype: String) -> Array:
	return BuildingIndexOps.get_buildings_of_type(self, btype)


func _index_building_add(bid: int, btype: String) -> void:
	BuildingIndexOps._index_building_add(self, bid, btype)


func _index_building_remove(bid: int, btype: String) -> void:
	BuildingIndexOps._index_building_remove(self, bid, btype)


func _sync_villager_jobs() -> void:
	BuildingIndexOps._sync_villager_jobs(self)


## Read the selected resident's plan without creating a save record.
func get_resident_life(rid: int) -> Dictionary:
	return LifeOps.query(self, rid)


## Transfer one daily study grant from the treasury to a resident.
func grant_resident_fund(rid: int) -> Dictionary:
	var result := LifeOps.grant(self, rid)
	if result["ok"]:
		_refresh_hud()
		_save_checkpoint()
	return result


## Read one resident's business view without creating a save record.
func get_resident_economy(rid: int) -> Dictionary:
	return EconomyOps.query(self, rid)


## Open a resident business; successful commands refresh HUD and checkpoint.
func open_resident_business(rid: int) -> Dictionary:
	return _finish_resident_business_command(EconomyOps.open_business(self, rid))


## Refill an opened business only when its balance is below one daily wage.
func refill_resident_business(rid: int) -> Dictionary:
	return _finish_resident_business_command(EconomyOps.refill_business(self, rid))


## Set one main-town adult's household reserve; refresh and checkpoint only when state changes.
func set_resident_reserve(rid: int, amount: int) -> Dictionary:
	var before: Dictionary = economy_state.duplicate(true)
	var result := EconomyOps.set_reserve(self, rid, amount)
	return _finish_resident_business_command(result, economy_state != before)


func _finish_resident_business_command(result: Dictionary, changed: bool = true) -> Dictionary:
	if bool(result.get("ok", false)) and changed:
		_refresh_hud()
		_save_checkpoint()
	return result


func _get_cached_tex(cache: Dictionary, path: String) -> Texture2D:
	return BuildingIndexOps._get_cached_tex(cache, path)


func _start_fresh_settlement() -> void:
	if GameData.force_world_seed > 0:
		seed(GameData.force_world_seed)
		_init_noise(GameData.force_world_seed)
	else:
		randomize()
		_init_noise(randi_range(10000, 999999))
	_reset_landmarks_state()
	_reset_pet_state()
	_reset_neighborhood_cache()
	_suppress_landmark_alerts = true
	_settlement_ready = false

	var diff_cfg: Dictionary = GameData.get_difficulty_cfg()
	var bonus: float = float(diff_cfg["start_bonus"])
	resources = {
		"wood": int(round(52.0 * bonus)),
		"stone": int(round(36.0 * bonus)),
		"ore": int(round(12.0 * bonus)),
		"iron": 0,
		"tools": 0,
		"food": int(round(34.0 * bonus)),
		"flour": 0,
		"ration": int(round(4.0 * bonus)),
		"water": int(round(30.0 * bonus)),
		"gold": int(round(42.0 * bonus)),
		"blueprint": 1,
		"wool": 0,
		"cloth": 0,
		"clothes": int(round(4.0 * bonus)),
		"fruit": 0,
		"ale": int(round(2.0 * bonus)),
	}

	territory_zones = [{"pos": get_town_center_pos(), "radius": 385.0, "bid": -1}]
	_mark_territory_dirty()

	# Pre-generate central 5x5 chunks immediately
	_ensure_chunks_around(get_town_center_pos(), 2, 30)

	# Guarantee a balanced starter grove (oak + berries) and ore outcrop on dry sectors away from the river
	_spawn_starter_clusters()
	_ensure_first_village_if_needed()

	specialty_crops = {
		"golden_wheat": 4,
		"dewberry": 2,
		"sun_melon": 0,
		"amber_pumpkin": 0,
		"frostleaf_yam": 0,
		"frost_radish": 0,
	}

	# Place initial Campfire Plaza at center (0,0), starting Warehouse, and Town Notice Board
	_spawn_building("campfire", Vector2i(0, 0), true)
	_spawn_building("warehouse", Vector2i(-2, -1), true)
	_spawn_building("notice_board", Vector2i(2, 0), true)

	people_state = {"next_id": 1, "assignments": []}
	life_state = {}
	economy_state = LedgerApi.economy_default()
	id_state = {"next_pet_id": 1}
	runtime_id_state = {"next_runtime_node_id": 1}
	daily_weather_id = "clear"
	weather_history.clear()
	festival_state = Festivals.make_season_state(year, season_index, day_in_season)
	PolicyOps.init_fresh_policy(self)
	ai_session_id += 1
	active_ai_build_plan.clear()
	ai_plan_preview_cells.clear()
	settled_ai_plan_ids.clear()
	family_state = Households.make_default_state()
	collection_state = CollectionCatalog.make_default_state()
	director_state = EventDirector.make_default_state(villagers_lost, total_days_survived)
	diplomacy_state = Diplomacy.make_default_state()
	cave_state = CaveRun.make_default_state()
	outpost_state = Outpost.make_default_state()
	history_state.clear()
	ai_memory_state = {"recent_by_rid": {}, "important_by_rid": {}, "adopted_goals_by_rid": {}, "seen_keys": {}}
	ai_press_state = {"issues": {}, "issue_order": [], "biographies": {}, "chronicles": []}
	surfaces.clear()
	bridges.clear()
	next_bridge_id = 1
	surface_version += 1
	selected_surface_id = ""
	is_dragging_surface = false
	surface_preview_cells.clear()
	pending_demolish_surface_cell = Vector2i(999999, 999999)
	if surface_confirm_panel != null:
		surface_confirm_panel.visible = false

	# Spawn 4 starting villagers with distinct personalities
	for i in range(4):
		var angle := float(i) * TAU / 4.0
		var vpos := get_town_center_pos() + Vector2(cos(angle), sin(angle)) * 68.0
		var tid := str(GameData.VILLAGER_TRAITS[i % GameData.VILLAGER_TRAITS.size()]["id"])
		_spawn_villager(GameData.VILLAGER_NAMES[i], vpos, tid, 0)

	_check_landmark_discoveries(false)
	_suppress_landmark_alerts = false
	_settlement_ready = true
	_sync_visible_resource_chunks(true)
	_sync_town_animals()

	# Generate initial 3 rotating villager commissions
	active_commissions.clear()
	_ensure_commissions()

	# Initialize Noble Rank, Dynamic Market & Wandering Caravan
	noble_rank_index = 0
	earned_prestige = 0
	_sync_rank_territory_radius()
	_recalc_caps()
	market_supply_shift.clear()
	trade_records.clear()
	finance_ledger = {"next_tx_num": 1, "committed": [], "dedup_ids": []}
	market_quote_version = 1
	_refresh_market_prices(false)
	caravan_active = false
	caravan_timer = 14.0
	caravan_visit_count = 0
	caravan_orders.clear()
	_sync_caravan_visual()
	loaded_schema_version = 8
	save_overwrite_blocked = false
	save_extensions.clear()
	event_state = _make_default_event_state(total_days_survived, false)

	# Spawn Frontier Captain Hero
	_spawn_hero(get_town_center_pos())
	_sync_villager_jobs()

	show_alert("欢迎来到无尽边境！【%s】模式：种植四季作物、完成流浪商队订单积累声望晋升爵位 [R]，与队长「%s」共建繁荣小镇！" % [str(diff_cfg["name"]), GameData.HERO_NAME], Color(0.42, 0.92, 0.62), 8.0)


func _spawn_villager(vname: String, pos: Vector2, trait_id: String = "", init_affinity: int = 0, p_resident_id: int = 0, p_talent_id: String = "", p_job_xp: Dictionary = {}, p_birth_day: int = -1, p_roll_needs: bool = true) -> Node2D:
	return ResidentsOps._spawn_villager(self, vname, pos, trait_id, init_affinity, p_resident_id, p_talent_id, p_job_xp, p_birth_day, p_roll_needs)


func _spawn_hero(pos: Vector2) -> Node2D:
	return GarrisonOps._spawn_hero(self, pos)


func on_hero_downed(_h: Node2D) -> void:
	GarrisonOps.on_hero_downed(self, _h)


func get_hero_stats() -> Dictionary:
	return GarrisonOps.get_hero_stats(self)


func get_guard_stats(barracks_level: int = 1) -> Dictionary:
	return GarrisonOps.get_guard_stats(self, barracks_level)


func get_hero_expedition_bonuses() -> Dictionary:
	return GarrisonOps.get_hero_expedition_bonuses(self)


func award_combat_xp(hero_gain: int, garrison_gain: int, fx_pos: Vector2 = Vector2.ZERO) -> void:
	GarrisonOps.award_combat_xp(self, hero_gain, garrison_gain, fx_pos)


func can_forge_upgrade(track: String) -> Dictionary:
	return GarrisonOps.can_forge_upgrade(self, track)


func forge_upgrade(track: String) -> bool:
	return GarrisonOps.forge_upgrade(self, track)


func cast_hero_whirlwind() -> bool:
	return GarrisonOps.cast_hero_whirlwind(self)


func cast_hero_warcry() -> bool:
	return GarrisonOps.cast_hero_warcry(self)


func focus_camera_on_hero() -> void:
	GarrisonOps.focus_camera_on_hero(self)


func _toggle_hero_garrison_modal() -> void:
	GarrisonOps._toggle_hero_garrison_modal(self)


func _tick_hero_and_abilities(dt: float) -> void:
	GarrisonOps._tick_hero_and_abilities(self, dt)


func _spawn_guard(barracks_id: int, barracks_pos: Vector2, barracks_level: int) -> Node2D:
	return GarrisonOps._spawn_guard(self, barracks_id, barracks_pos, barracks_level)


func _count_guards_for_barracks(barracks_id: int) -> int:
	return GarrisonOps._count_guards_for_barracks(self, barracks_id)


func on_guard_fallen(g: Node2D) -> void:
	GarrisonOps.on_guard_fallen(self, g)


func _get_res_visual_meta(rtype: String) -> Array:
	return ResourceViewsOps._get_res_visual_meta(rtype)


func _build_resource_atlas() -> void:
	ResourceViewsOps._build_resource_atlas(self)


func _mount_resource_node_visual(rn: Dictionary) -> void:
	ResourceViewsOps._mount_resource_node_visual(self, rn)


func _unmount_resource_node_visual(rn: Dictionary) -> void:
	ResourceViewsOps._unmount_resource_node_visual(rn)


func _set_resource_priority_visual(rn: Dictionary, is_prio: bool) -> void:
	ResourceViewsOps._set_resource_priority_visual(rn, is_prio)


func _sync_visible_resource_chunks(force: bool = false) -> void:
	ResourceViewsOps._sync_visible_resource_chunks(self, force)


func _spawn_resource_node(rtype: String, cell: Vector2i, amount: int) -> int:
	return ConstructionOps._spawn_resource_node(self, rtype, cell, amount)


func _spawn_building(btype: String, cell: Vector2i, free_placement: bool = false, init_level: int = 1, batch_mode: bool = false) -> int:
	return ConstructionOps._spawn_building(self, btype, cell, free_placement, init_level, batch_mode)


func _spawn_pushcart(workshop_pos: Vector2) -> void:
	ConstructionOps._spawn_pushcart(self, workshop_pos)


func _recalc_caps() -> void:
	ConstructionOps._recalc_caps(self)


func get_pop_cap() -> int:
	return ConstructionOps.get_pop_cap(self)


func is_cell_unlocked(cell: Vector2i) -> bool:
	return ConstructionOps.is_cell_unlocked(self, cell)


func has_enough_resources(cost: Dictionary) -> bool:
	return InventoryOps.has_enough_resources(self, cost)


func _consume_resources(cost: Dictionary) -> bool:
	return InventoryOps._consume_resources(self, cost)


func can_place_building_terrain_only(btype: String, cell: Vector2i) -> bool:
	return PlacementOps.can_place_building_terrain_only(self, btype, cell)


func can_place_building(btype: String, cell: Vector2i) -> bool:
	return PlacementOps.can_place_building(self, btype, cell)


func is_wall_at(cell: Vector2i) -> bool:
	return PlacementOps.is_wall_at(self, cell)


func _get_wall_mask(cell: Vector2i) -> int:
	return PlacementOps._get_wall_mask(self, cell)


func _refresh_wall_visual_at(cell: Vector2i) -> void:
	PlacementOps._refresh_wall_visual_at(self, cell)


func _refresh_wall_connections_around(cell: Vector2i) -> void:
	PlacementOps._refresh_wall_connections_around(self, cell)


func _refresh_all_wall_connections() -> void:
	PlacementOps._refresh_all_wall_connections(self)


func _compute_wall_drag_cells(start_cell: Vector2i, end_cell: Vector2i, horiz_first: bool) -> Array[Vector2i]:
	return PlacementOps._compute_wall_drag_cells(start_cell, end_cell, horiz_first)


func get_wall_batch_preview_info(cells: Array[Vector2i]) -> Dictionary:
	return PlacementOps.get_wall_batch_preview_info(self, cells)


func _cancel_wall_drag() -> void:
	PlacementOps._cancel_wall_drag(self)


func _update_wall_drag_tooltip() -> void:
	PlacementOps._update_wall_drag_tooltip(self)


func preview_ai_build_plan(natural_prompt: String, model_extract_fn: Callable = Callable()) -> Dictionary:
	return PlacementOps.preview_ai_build_plan(self, natural_prompt, model_extract_fn)


func cancel_ai_build_plan() -> Dictionary:
	return PlacementOps.cancel_ai_build_plan(self)


func confirm_ai_build_plan(plan_id: String = "") -> Dictionary:
	return PlacementOps.confirm_ai_build_plan(self, plan_id)


func _commit_wall_batch(cells: Array[Vector2i]) -> void:
	PlacementOps._commit_wall_batch(self, cells)


func add_resource(rtype: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void:
	InventoryOps.add_resource(self, rtype, amount, world_pos)


func adjust_morale(delta_val: float) -> void:
	InventoryOps.adjust_morale(self, delta_val)


func _spawn_floating_text(txt: String, wpos: Vector2, col: Color) -> void:
	EffectsOps._spawn_floating_text(self, txt, wpos, col)


## Guards and wildlife share a padded viewport for their simulation cadence.
func is_near_camera(wpos: Vector2) -> bool:
	return is_headless_sim or _camera_world_rect.has_point(wpos)


func _process(delta: float) -> void:
	if is_game_over:
		return

	var perf_on: bool = perf_log_enabled
	var t0: int = Time.get_ticks_usec() if perf_on else 0
	if perf_on:
		perf_gathering_usec = 0
		perf_gathering_calls = 0

	var chunks_us: int = 0
	if not is_headless_sim:
		_handle_camera_keyboard(delta)
		var visible_size := get_viewport_rect().size / camera.zoom
		_camera_world_rect = Rect2(camera.position - visible_size * 0.5, visible_size).grow(220.0)

		var t_chunks0: int = Time.get_ticks_usec() if perf_on else 0
		_chunk_check_timer += delta
		if _chunk_check_timer >= 0.18:
			_chunk_check_timer = 0.0
			_ensure_chunks_around(camera.position, 2, 2)
			_sync_visible_resource_chunks(false)
		_process_pending_chunks(2)
		chunks_us = (Time.get_ticks_usec() - t_chunks0) if perf_on else 0

		if _alert_hide_timer > 0.0:
			_alert_hide_timer -= delta
			if _alert_hide_timer <= 0.0 and alert_panel != null:
				alert_panel.visible = false
		if _inbox_flash_timer > 0.0:
			_inbox_flash_timer = maxf(0.0, _inbox_flash_timer - delta)

	var cal_us: int = 0
	var wel_us: int = 0
	var prod_us: int = 0
	var resident_us: int = 0
	var evt_us: int = 0
	var other_us: int = 0
	var sim_dt: float = SimClock.compute_sim_dt(delta, time_scale)
	if sim_dt > 0.0:
		var step_res: Dictionary = step_world_simulation(sim_dt, perf_on)
		if perf_on:
			var tmap: Dictionary = step_res.get("timings_us", {})
			cal_us = int(tmap.get("calendar", 0))
			wel_us = int(tmap.get("welfare", 0)) + int(tmap.get("taxes", 0))
			prod_us = int(tmap.get("buildings", 0))
			resident_us = int(tmap.get("residents", 0))
			evt_us = int(tmap.get("events", 0))
			other_us = (
				int(tmap.get("research", 0)) + int(tmap.get("hero", 0))
				+ int(tmap.get("projectiles", 0)) + int(tmap.get("vfx", 0))
				+ int(tmap.get("expedition", 0)) + int(tmap.get("caravan", 0))
				+ int(tmap.get("weather", 0)) + int(tmap.get("animals", 0))
			)
	if is_headless_sim:
		return

	if caravan_active and caravan_node != null and is_instance_valid(caravan_node):
		caravan_node.position = caravan_world_pos + Vector2(0.0, sin(Time.get_ticks_msec() * 0.005) * 2.5)
		if caravan_label != null:
			caravan_label.text = "流浪商队 · 剩%ds" % int(ceil(maxf(0.0, caravan_timer)))

	var hud_us: int = 0
	_hud_refresh_timer += delta
	if _hud_refresh_timer >= 0.2:
		var t_hud: int = Time.get_ticks_usec() if perf_on else 0
		_hud_refresh_timer = 0.0
		_refresh_hud()
		if selected_building_id != -1:
			_refresh_inspector()
		if tech_tree_modal != null and tech_tree_modal.is_open():
			tech_tree_modal.refresh()
		if hero_garrison_modal != null and hero_garrison_modal.is_open():
			hero_garrison_modal.refresh()
		if noble_rank_modal != null and noble_rank_modal.is_open():
			noble_rank_modal.refresh()
		if caravan_market_modal != null and caravan_market_modal.is_open():
			caravan_market_modal.refresh()
		if perf_on:
			hud_us = Time.get_ticks_usec() - t_hud

	if perf_on:
		perf_frame_stats["ctrl_total_us"] = Time.get_ticks_usec() - t0
		perf_frame_stats["chunks_us"] = chunks_us
		perf_frame_stats["calendar_us"] = cal_us
		perf_frame_stats["welfare_us"] = wel_us
		perf_frame_stats["production_us"] = prod_us
		perf_frame_stats["residents_us"] = resident_us
		perf_frame_stats["events_us"] = evt_us
		perf_frame_stats["other_ticks_us"] = other_us
		perf_frame_stats["hud_us"] = hud_us
		perf_frame_stats["gathering_us"] = perf_gathering_usec
		perf_frame_stats["gathering_calls"] = perf_gathering_calls


func _handle_camera_keyboard(delta: float) -> void:
	InputOps._handle_camera_keyboard(self, delta)


func _unhandled_input(event: InputEvent) -> void:
	InputOps._unhandled_input(self, event)


func _handle_world_click(wpos: Vector2) -> void:
	InputOps._handle_world_click(self, wpos)


func _select_building(bid: int) -> void:
	InspectorOps._select_building(self, bid)


func _close_inspector() -> void:
	InspectorOps._close_inspector(self)


func _upgrade_selected_building() -> void:
	InspectorOps._upgrade_selected_building(self)


func _repair_selected_building() -> void:
	InspectorOps._repair_selected_building(self)


func villager_repair_building(bid: int) -> bool:
	return ConstructionOps.villager_repair_building(self, bid)


func _demolish_building(bid: int) -> void:
	InspectorOps._demolish_building(self, bid)


func get_happiness_work_mult() -> float:
	return WelfareOps.get_happiness_work_mult(self)


func get_happiness_tax_mult() -> float:
	return WelfareOps.get_happiness_tax_mult(self)


func _tick_happiness(dt: float) -> void:
	WelfareOps._tick_happiness(self, dt)


func _tick_taxes(dt: float) -> void:
	WelfareOps._tick_taxes(self, dt)


func cycle_tax_rate() -> void:
	WelfareOps.cycle_tax_rate(self)


func _tick_vfx(dt: float) -> void:
	EffectsOps._tick_vfx(self, dt)


func _spawn_blast_fx(pos: Vector2, radius: float, col: Color, duration: float = 0.36) -> void:
	EffectsOps._spawn_blast_fx(self, pos, radius, col, duration)


func _spawn_heart_particles(pos: Vector2, count: int = 5, col: Color = Color(1.0, 0.42, 0.62, 1.0)) -> void:
	EffectsOps._spawn_heart_particles(self, pos, count, col)


func _tick_time_and_seasons(dt: float) -> void:
	CalendarOps._tick_time_and_seasons(self, dt)


func _tick_buildings(dt: float) -> void:
	ProductionOps._tick_buildings(self, dt)


func _recompute_irrigation() -> void:
	FarmingOps._recompute_irrigation(self)


func is_building_irrigated(wpos: Vector2) -> bool:
	return FarmingOps.is_building_irrigated(self, wpos)


func get_farm_irrigation_summary() -> Dictionary:
	return FarmingOps.get_farm_irrigation_summary(self)


func _update_farm_crop_badge(b: Dictionary) -> void:
	FarmingOps._update_farm_crop_badge(self, b)


func set_farm_crop(bid: int, crop_id: String, manual_pick: bool = true) -> void:
	FarmingOps.set_farm_crop(self, bid, crop_id, manual_pick)


func toggle_farm_auto_crop(bid: int) -> void:
	FarmingOps.toggle_farm_auto_crop(self, bid)


func _on_season_changed_crops() -> void:
	FarmingOps._on_season_changed_crops(self)


func get_item_count(item_id: String) -> int:
	return FarmingOps.get_item_count(self, item_id)


func consume_item(item_id: String, amount: int) -> bool:
	return FarmingOps.consume_item(self, item_id, amount)


func add_specialty_crop(crop_id: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void:
	FarmingOps.add_specialty_crop(self, crop_id, amount, world_pos)


func sell_specialty_crop(crop_id: String, max_qty: int = 3) -> bool:
	return FarmingOps.sell_specialty_crop(self, crop_id, max_qty)


func give_gift_to_villager(v: Node2D, item_id: String) -> Dictionary:
	return FarmingOps.give_gift_to_villager(self, v, item_id)


func _generate_one_commission(exclude_items: Array[String]) -> Dictionary:
	return CommissionsOps._generate_one_commission(self, exclude_items)


func _ensure_commissions() -> void:
	CommissionsOps._ensure_commissions(self)


func count_ready_commissions() -> int:
	return CommissionsOps.count_ready_commissions(self)


func complete_commission(comm_id: int) -> bool:
	return CommissionsOps.complete_commission(self, comm_id)


func refresh_commissions_paid() -> bool:
	return CommissionsOps.refresh_commissions_paid(self)


func _on_new_day_pastoral() -> void:
	CommissionsOps._on_new_day_pastoral(self)


func _open_pastoral_modal(tab_idx: int = 0, focus_villager: Node2D = null) -> void:
	CommissionsOps._open_pastoral_modal(self, tab_idx, focus_villager)


func _try_spread_fire(origin: Vector2) -> void:
	HazardsOps._try_spread_fire(self, origin)


func _fire_radiant_beams(start_pos: Vector2, max_range: float, target_mode: int, base_dmg: float, max_targets: int = 2) -> void:
	HazardsOps._fire_radiant_beams(self, start_pos, max_range, target_mode, base_dmg, max_targets)


func _find_secondary_enemy(from_pos: Vector2, max_range: float, exclude: Node2D) -> Node2D:
	return HazardsOps._find_secondary_enemy(self, from_pos, max_range, exclude)


func _fire_projectile(start_pos: Vector2, target: Node2D, dmg: float, kind: String, splash: float) -> void:
	HazardsOps._fire_projectile(self, start_pos, target, dmg, kind, splash)


func fire_enemy_siege_bomb(start_pos: Vector2, target_bid: int, dmg: float, ignite_chance: float) -> void:
	HazardsOps.fire_enemy_siege_bomb(self, start_pos, target_bid, dmg, ignite_chance)


func _tick_projectiles(dt: float) -> void:
	HazardsOps._tick_projectiles(self, dt)


func _tick_events(dt: float) -> void:
	EncountersOps._tick_events(self, dt)


func call_next_wave_early() -> void:
	EncountersOps.call_next_wave_early(self)


func ignite_building(bid: int) -> void:
	EncountersOps.ignite_building(self, bid)


func _trigger_fire_disaster() -> void:
	EncountersOps._trigger_fire_disaster(self)


func extinguish_building(bid: int, by_villager: bool) -> void:
	EncountersOps.extinguish_building(self, bid, by_villager)


func _angle_to_dir_name(angle: float) -> String:
	return EncountersOps._angle_to_dir_name(angle)


func _format_wave_composition(units: Array[Dictionary]) -> String:
	return EncountersOps._format_wave_composition(units)


func _build_wave_plan(next_wave_num: int, is_night: bool, is_seasonal: bool) -> Dictionary:
	return EncountersOps._build_wave_plan(self, next_wave_num, is_night, is_seasonal)


func _prepare_upcoming_wave_preview() -> void:
	EncountersOps._prepare_upcoming_wave_preview(self)


func _trigger_raid_warning(is_night: bool) -> void:
	EncountersOps._trigger_raid_warning(self, is_night)


func _launch_pending_wave() -> void:
	EncountersOps._launch_pending_wave(self)


func _spawn_queued_enemy(entry: Dictionary) -> void:
	EncountersOps._spawn_queued_enemy(self, entry)


func on_enemy_defeated(enemy: Node2D) -> void:
	EncountersOps.on_enemy_defeated(self, enemy)


func on_villager_died(v: Node2D, cause: String) -> void:
	EncountersOps.on_villager_died(self, v, cause)


func _trigger_game_over() -> void:
	EncountersOps._trigger_game_over(self)


func damage_building(bid: int, dmg: float) -> void:
	EncountersOps.damage_building(self, bid, dmg)


func _update_building_hp_visual(b: Dictionary) -> void:
	EncountersOps._update_building_hp_visual(b)


func _trigger_campfire_celebration(msg: String) -> void:
	EncountersOps._trigger_campfire_celebration(self, msg)


func get_villager_speed_mult() -> float:
	return QueriesOps.get_villager_speed_mult(self)


func get_gather_speed_mult() -> float:
	return QueriesOps.get_gather_speed_mult(self)


func get_tower_damage_mult() -> float:
	return QueriesOps.get_tower_damage_mult(self)


func has_warmth_coverage(wpos: Vector2) -> bool:
	return QueriesOps.has_warmth_coverage(self, wpos)


func has_house_nearby(wpos: Vector2) -> bool:
	return QueriesOps.has_house_nearby(self, wpos)


func has_building_type(btype: String) -> bool:
	return QueriesOps.has_building_type(self, btype)


func get_nearest_building_pos(btype: String, from_pos: Vector2) -> Vector2:
	return QueriesOps.get_nearest_building_pos(self, btype, from_pos)


func get_building_by_id(bid: int) -> Dictionary:
	return QueriesOps.get_building_by_id(self, bid)


func get_resource_node_by_id(rid: int) -> Dictionary:
	return QueriesOps.get_resource_node_by_id(self, rid)


func harvest_resource_node(rid: int, amount: int) -> Dictionary:
	return QueriesOps.harvest_resource_node(self, rid, amount)


func find_burning_building_id(from_pos: Vector2) -> int:
	return QueriesOps.find_burning_building_id(self, from_pos)


func find_damaged_building_id(from_pos: Vector2) -> int:
	return QueriesOps.find_damaged_building_id(self, from_pos)


func find_nearest_enemy(from_pos: Vector2, max_range: float) -> Node2D:
	return QueriesOps.find_nearest_enemy(self, from_pos, max_range)


func find_priority_enemy(from_pos: Vector2, max_range: float, target_mode: int = 0) -> Node2D:
	return QueriesOps.find_priority_enemy(self, from_pos, max_range, target_mode)


func find_nearest_guard(from_pos: Vector2, max_range: float) -> Node2D:
	return QueriesOps.find_nearest_guard(self, from_pos, max_range)


func is_threat_active() -> bool:
	return QueriesOps.is_threat_active(self)


func find_nearest_shelter(from_pos: Vector2, threat_pos: Vector2 = Vector2.ZERO) -> Dictionary:
	return QueriesOps.find_nearest_shelter(self, from_pos, threat_pos)


func find_nearest_villager(from_pos: Vector2, max_range: float) -> Node2D:
	return QueriesOps.find_nearest_villager(self, from_pos, max_range)


func find_nearest_building(from_pos: Vector2, prefer_defense: bool = false) -> Dictionary:
	return QueriesOps.find_nearest_building(self, from_pos, prefer_defense)


func _rebuild_unlocked_res_ids() -> void:
	GatheringOps._rebuild_unlocked_res_ids(self)


func find_best_resource_node_id(from_pos: Vector2, pref_type: String = "", exclude_ids: Dictionary = {}) -> int:
	return GatheringOps.find_best_resource_node_id(self, from_pos, pref_type, exclude_ids)


func find_best_reachable_resource_node_id(score_origin: Vector2, pref_type: String = "", exclude_ids: Dictionary = {}, path_origin: Vector2 = Vector2.INF) -> int:
	return GatheringOps.find_best_reachable_resource_node_id(self, score_origin, pref_type, exclude_ids, path_origin)


func get_nearest_dropoff_pos(from_pos: Vector2) -> Vector2:
	return GatheringOps.get_nearest_dropoff_pos(self, from_pos)


func get_home_rest_pos(from_pos: Vector2) -> Vector2:
	return GatheringOps.get_home_rest_pos(self, from_pos)


func pick_random_production_building() -> Dictionary:
	return GatheringOps.pick_random_production_building(self)


func _is_near_building_type(wpos: Vector2, btype: String, rad: float) -> bool:
	return GatheringOps._is_near_building_type(self, wpos, btype, rad)


func _spawn_starter_clusters() -> void:
	GatheringOps._spawn_starter_clusters(self)


func _is_near_natural_water(wpos: Vector2, tile_rad: int = 3) -> bool:
	return GatheringOps._is_near_natural_water(self, wpos, tile_rad)


func _is_near_water_or_well(wpos: Vector2) -> bool:
	return GatheringOps._is_near_water_or_well(self, wpos)


func _is_near_resource(wpos: Vector2, rtype: String, rad: float) -> bool:
	return GatheringOps._is_near_resource(self, wpos, rtype, rad)


func _count_buildings(btype: String) -> int:
	return GatheringOps._count_buildings(self, btype)


func _respawn_wild_resources(max_add: int = 6) -> void:
	GatheringOps._respawn_wild_resources(self, max_add)


func has_tech(tech_id: String) -> bool:
	return ResearchOps.has_tech(self, tech_id)


func are_tech_prereqs_met(tech_id: String) -> bool:
	return ResearchOps.are_tech_prereqs_met(self, tech_id)


func get_building_required_tech_id(btype: String) -> String:
	return ResearchOps.get_building_required_tech_id(btype)


func is_building_unlocked(btype: String) -> bool:
	return ResearchOps.is_building_unlocked(self, btype)


func get_academy_total_levels() -> int:
	return ResearchOps.get_academy_total_levels(self)


func get_research_speed_mult() -> float:
	return ResearchOps.get_research_speed_mult(self)


func can_start_research(tech_id: String) -> Dictionary:
	return ResearchOps.can_start_research(self, tech_id)


func start_research(tech_id: String) -> bool:
	return ResearchOps.start_research(self, tech_id)


func cancel_research() -> void:
	ResearchOps.cancel_research(self)


func _tick_research(dt: float) -> void:
	ResearchOps._tick_research(self, dt)


func _complete_research(tech_id: String) -> void:
	ResearchOps._complete_research(self, tech_id)


func _toggle_tech_tree_modal(focus_tech_id: String = "") -> void:
	ResearchOps._toggle_tech_tree_modal(self, focus_tech_id)


func get_rank_prod_mult() -> float:
	return RankOps.get_rank_prod_mult(self)


func get_rank_tax_mult() -> float:
	return RankOps.get_rank_tax_mult(self)


func _sync_rank_territory_radius() -> void:
	RankOps._sync_rank_territory_radius(self)


func get_prestige_breakdown() -> Dictionary:
	return RankOps.get_prestige_breakdown(self)


func can_promote_rank() -> Dictionary:
	return RankOps.can_promote_rank(self)


func promote_noble_rank() -> bool:
	return RankOps.promote_noble_rank(self)


func _toggle_noble_rank_modal() -> void:
	RankOps._toggle_noble_rank_modal(self)


func _refresh_market_prices(decay_supply: bool = true) -> void:
	MarketOps._refresh_market_prices(self, decay_supply)


func get_market_quote(item_id: String) -> Dictionary:
	return MarketOps.get_market_quote(self, item_id)


## Execute the exact quote displayed by the market panel through the current session.
func submit_market_quote(item_id: String, request_id: String, quote: Dictionary, buying: bool) -> Dictionary:
	if buying:
		return MarketOps.try_market_buy(self, item_id, request_id, quote)
	return MarketOps.try_market_sell(self, item_id, request_id, quote)


func market_buy_item(item_id: String, request_id: String = "") -> bool:
	return MarketOps.market_buy_item(self, item_id, request_id)


func market_sell_item(item_id: String, request_id: String = "") -> bool:
	return MarketOps.market_sell_item(self, item_id, request_id)


func _get_caravan_dock_pos() -> Vector2:
	return MarketOps._get_caravan_dock_pos(self)


func _ensure_caravan_visual() -> void:
	MarketOps._ensure_caravan_visual(self)


func _sync_caravan_visual() -> void:
	MarketOps._sync_caravan_visual(self)


func _generate_caravan_orders() -> Array[Dictionary]:
	return MarketOps._generate_caravan_orders(self)


func _spawn_caravan_visit() -> void:
	MarketOps._spawn_caravan_visit(self)


func _depart_caravan_visit() -> void:
	MarketOps._depart_caravan_visit(self)


func _tick_caravan(dt: float) -> void:
	MarketOps._tick_caravan(self, dt)


func count_ready_caravan_orders() -> int:
	return MarketOps.count_ready_caravan_orders(self)


func complete_caravan_order(order_id: int, request_id: String = "") -> bool:
	return MarketOps.complete_caravan_order(self, order_id, request_id)


func _open_caravan_market_modal(tab_idx: int = -1) -> void:
	MarketOps._open_caravan_market_modal(self, tab_idx)


func _execute_trade(trade_def: Dictionary) -> void:
	MarketOps._execute_trade(self, trade_def)


func _launch_expedition(exp_def: Dictionary) -> void:
	ExpeditionOps._launch_expedition(self, exp_def)


func _tick_expedition(dt: float) -> void:
	ExpeditionOps._tick_expedition(self, dt)


func _complete_expedition() -> void:
	ExpeditionOps._complete_expedition(self)


func _check_milestones() -> void:
	MilestonesOps._check_milestones(self)


func _update_milestone_ui() -> void:
	MilestonesOps._update_milestone_ui(self)


func _init_weather_particles() -> void:
	WeatherOps._init_weather_particles(self)


func _tick_weather(dt: float) -> void:
	WeatherOps._tick_weather(self, dt)


func get_weather_snapshot() -> Dictionary:
	return WeatherOps.get_weather_snapshot(self)


func _build_save_dict() -> Dictionary:
	return PersistenceOps._build_save_dict(self)


func load_ai_config(path: String = "user://ai_config.json") -> Dictionary:
	return PersistenceOps.load_ai_config(path)


func save_ai_config(cfg: Dictionary, path: String = "user://ai_config.json") -> Dictionary:
	return PersistenceOps.save_ai_config(cfg, path)


func _setup_auto_save() -> void:
	PersistenceOps._setup_auto_save(self)


func _save_checkpoint() -> Dictionary:
	return await PersistenceOps._save_checkpoint(self)


func _hydrate_from_save(data: Dictionary) -> void:
	PersistenceOps._hydrate_from_save(self, data)


func _make_hud_vsep() -> ColorRect:
	return HudBuildOps._make_hud_vsep()


func _make_res_inline(rkey: String, is_touch: bool, with_name: bool = false) -> HBoxContainer:
	return HudBuildOps._make_res_inline(self, rkey, is_touch, with_name)


func _set_build_drawer_open(is_open: bool) -> void:
	HudBuildOps._set_build_drawer_open(self, is_open)


func _update_build_active_chip() -> void:
	HudBuildOps._update_build_active_chip(self)


func _build_hud() -> void:
	HudBuildOps._build_hud(self)
	var minimap := MinimapWidget.new()
	hud_layer.get_child(0).add_child(minimap)
	minimap.setup(self)


func _cycle_selected_turret_target() -> void:
	InspectorOps._cycle_selected_turret_target(self)


func _refresh_inspector() -> void:
	InspectorOps._refresh_inspector(self)


func _on_inspector_action() -> void:
	InspectorOps._on_inspector_action(self)


func _build_expedition_modal(ui_theme: Theme) -> void:
	DialogsOps._build_expedition_modal(self, ui_theme)


func _build_pause_modal(ui_theme: Theme) -> void:
	DialogsOps._build_pause_modal(self, ui_theme)


func _build_help_modal(ui_theme: Theme) -> void:
	DialogsOps._build_help_modal(self, ui_theme)


func _build_game_over_modal(ui_theme: Theme) -> void:
	DialogsOps._build_game_over_modal(self, ui_theme)


func _open_expedition_modal() -> void:
	DialogsOps._open_expedition_modal(self)


func _toggle_pause_modal() -> void:
	DialogsOps._toggle_pause_modal(self)


func _set_time_scale(val: float) -> void:
	HudRefreshOps._set_time_scale(self, val)


func set_time_scale(val: float) -> void:
	CalendarOps.set_time_scale(self, val)


func _clear_build_selection() -> void:
	HudRefreshOps._clear_build_selection(self)


func _refresh_build_bar() -> void:
	HudRefreshOps._refresh_build_bar(self)


func _format_cost_short(cost: Dictionary) -> String:
	return HudRefreshOps._format_cost_short(cost)


func _format_cost_full(cost: Dictionary) -> String:
	return HudRefreshOps._format_cost_full(cost)


func _update_tooltip(bid: String) -> void:
	HudRefreshOps._update_tooltip(self, bid)


func _refresh_happiness_panel() -> void:
	HudRefreshOps._refresh_happiness_panel(self)


func _refresh_hud() -> void:
	HudRefreshOps._refresh_hud(self)


func show_alert(msg: String, col: Color = Color(1.0, 0.92, 0.65), duration: float = 4.0) -> void:
	HudRefreshOps.show_alert(self, msg, col, duration)


func _make_default_event_state(current_day: int, is_legacy_save: bool) -> Dictionary:
	return EventsOps._make_default_event_state(current_day, is_legacy_save)


func _build_extensions_save_dict() -> Dictionary:
	return PersistenceOps._build_extensions_save_dict(self)


func _hydrate_people_state_from_data(data: Dictionary) -> void:
	PersistenceOps._hydrate_people_state_from_data(self, data)


func _hydrate_extensions(data: Dictionary) -> void:
	PersistenceOps._hydrate_extensions(self, data)


func _sanitize_event_state(raw: Dictionary) -> Dictionary:
	return EventsOps._sanitize_event_state(self, raw)


func _on_new_day_settled() -> bool:
	return EventsOps._on_new_day_settled(self)


func _flush_pending_event_rewards() -> void:
	EventsOps._flush_pending_event_rewards(self)


func _deliver_due_followup_events(cur_day: int) -> bool:
	return EventsOps._deliver_due_followup_events(self, cur_day)


func _deliver_periodic_town_event(cur_day: int, has_followup_today: bool = false) -> bool:
	return EventsOps._deliver_periodic_town_event(self, cur_day, has_followup_today)


func _pick_periodic_event_id(day: int) -> String:
	return EventsOps._pick_periodic_event_id(self, day)


func _append_pending_event(event_id: String, created_day: int, due_day: int, source_key: String, is_followup: bool, payload: Dictionary, reservation_id: String = "") -> int:
	return EventsOps._append_pending_event(self, event_id, created_day, due_day, source_key, is_followup, payload, reservation_id)


func _has_pending_reservation(reservation_id: String) -> bool:
	return EventsOps._has_pending_reservation(self, reservation_id)


func _has_event_source_key(source_key: String) -> bool:
	return EventsOps._has_event_source_key(self, source_key)


func enqueue_event(source_key: String, event_id: String, payload: Dictionary = {}) -> int:
	return EventsOps.enqueue_event(self, source_key, event_id, payload)


func resolve_event(instance_id: int, option_id: String) -> Dictionary:
	return EventsOps.resolve_event(self, instance_id, option_id)


func _has_scheduled_reservation(reservation_id: String) -> bool:
	return EventsOps._has_scheduled_reservation(self, reservation_id)


func get_inbox_counts() -> Dictionary:
	return EventsOps.get_inbox_counts(self)


func mark_all_events_read() -> void:
	EventsOps.mark_all_events_read(self)


func _open_event_inbox_modal(tab_idx: int = 0) -> void:
	EventsOps._open_event_inbox_modal(self, tab_idx)


func _on_modal_closed() -> void:
	EventsOps._on_modal_closed(self)


func _is_any_blocking_modal_open() -> bool:
	if ai_settings_modal != null and ai_settings_modal.is_open():
		return true
	if has_meta("town_journal_modal") and get_meta("town_journal_modal").is_open():
		return true
	return EventsOps._is_any_blocking_modal_open(self)


func _find_building_by_cell_and_type(cell: Vector2i, btype: String) -> int:
	return AssignmentsOps._find_building_by_cell_and_type(self, cell, btype)


func _clear_assignment_for_building(cell: Vector2i, btype: String) -> void:
	AssignmentsOps._clear_assignment_for_building(self, cell, btype)


func _clear_assignment_for_resident(rid: int) -> void:
	AssignmentsOps._clear_assignment_for_resident(self, rid)


func get_villager_by_resident_id(rid: int) -> Node2D:
	return AssignmentsOps.get_villager_by_resident_id(self, rid)


func get_building_assignment_resident_id(bid: int) -> int:
	return AssignmentsOps.get_building_assignment_resident_id(self, bid)


func get_resident_assignment_building_id(rid: int) -> int:
	return AssignmentsOps.get_resident_assignment_building_id(self, rid)


func get_building_worker(bid: int) -> Node2D:
	return AssignmentsOps.get_building_worker(self, bid)


func get_worker_duty_status(v: Node2D) -> Dictionary:
	return AssignmentsOps.get_worker_duty_status(v)


func get_building_production_speed_info(bid: int) -> Dictionary:
	return AssignmentsOps.get_building_production_speed_info(self, bid)


func assign_villager_to_building(rid: int, bid: int, confirm_replace: bool = false) -> Dictionary:
	return AssignmentsOps.assign_villager_to_building(self, rid, bid, confirm_replace)


func clear_building_assignment(bid: int) -> void:
	AssignmentsOps.clear_building_assignment(self, bid)


func _on_toggle_assign_picker() -> void:
	AssignmentsOps._on_toggle_assign_picker(self)


func _rebuild_assign_picker(bid: int) -> void:
	AssignmentsOps._rebuild_assign_picker(self, bid)


func _refresh_inspector_worker_section(bid: int, btype: String) -> void:
	AssignmentsOps._refresh_inspector_worker_section(self, bid, btype)


func surface_at(cell: Vector2i) -> String:
	return SurfacesOps.surface_at(self, cell)


## Expose the surface layer to the minimap and roadside income rules.
func get_road_at(cell: Vector2i) -> int:
	match surface_at(cell):
		"stone_road": return 2
		"dirt_road": return 1
	return 0


## Keep movement on the same surface rules as villagers.
func get_road_speed_mult(world_pos: Vector2) -> float:
	var cell := _world_to_cell(world_pos)
	var surface := surface_at(cell)
	if surface.is_empty() and get_terrain_at(cell) == 3:
		return 1.18
	return SurfaceRules.get_speed_mult(surface)


## Only the best adjacent road contributes to building income.
func get_roadside_tax_mult(cell: Vector2i) -> float:
	var tier := get_road_at(cell)
	for direction in [Vector2i.UP, Vector2i.DOWN, Vector2i.RIGHT, Vector2i.LEFT]:
		tier = maxi(tier, get_road_at(cell + direction))
	return [1.0, 1.08, 1.15][tier]


func get_flowerbeds_near(center_cell: Vector2i, radius_cells: int = 2) -> Array[Vector2i]:
	return SurfacesOps.get_flowerbeds_near(self, center_cell, radius_cells)


func _populate_surface_build_bar() -> void:
	SurfacesOps._populate_surface_build_bar(self)


func _cancel_surface_drag() -> void:
	SurfacesOps._cancel_surface_drag(self)


func _refresh_surface_preview_cells() -> void:
	SurfacesOps._refresh_surface_preview_cells(self)


func _raw_bridge_preview_cells(start_cell: Vector2i, end_cell: Vector2i) -> Array[Vector2i]:
	return SurfacesOps._raw_bridge_preview_cells(start_cell, end_cell)


func validate_bridge_span(start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	return SurfacesOps.validate_bridge_span(self, start_cell, end_cell)


func get_surface_batch_preview_info(surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	return SurfacesOps.get_surface_batch_preview_info(self, surface_id, start_cell, end_cell)


func _update_surface_drag_tooltip() -> void:
	SurfacesOps._update_surface_drag_tooltip(self)


func place_surface_line(surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	return SurfacesOps.place_surface_line(self, surface_id, start_cell, end_cell)


func request_remove_surface_at(cell: Vector2i) -> Dictionary:
	return SurfacesOps.request_remove_surface_at(self, cell)


func remove_surface_at(cell: Vector2i, confirm: bool = false) -> Dictionary:
	return SurfacesOps.remove_surface_at(self, cell, confirm)


func _build_surfaces_save_dict() -> Dictionary:
	return SurfacesOps._build_surfaces_save_dict(self)


func _hydrate_surfaces_from_data(data: Dictionary) -> void:
	SurfacesOps._hydrate_surfaces_from_data(self, data)


func _reset_landmarks_state() -> void:
	LandmarksOps._reset_landmarks_state(self)


func _is_landmark_cell_legal(cell: Vector2i) -> bool:
	return LandmarksOps._is_landmark_cell_legal(self, cell)


func _try_generate_chunk_landmark(cpos: Vector2i) -> void:
	LandmarksOps._try_generate_chunk_landmark(self, cpos)


func _ensure_first_village_if_needed() -> void:
	LandmarksOps._ensure_first_village_if_needed(self)


func _register_landmark(raw: Dictionary) -> void:
	LandmarksOps._register_landmark(self, raw)


func _check_landmark_discoveries(emit_alerts: bool) -> void:
	LandmarksOps._check_landmark_discoveries(self, emit_alerts)


func _mount_landmark_visual(lm: Dictionary) -> void:
	LandmarksOps._mount_landmark_visual(self, lm)


func _apply_landmark_visual_style(lm: Dictionary) -> void:
	LandmarksOps._apply_landmark_visual_style(self, lm)


func _unmount_landmark_visual(lm: Dictionary) -> void:
	LandmarksOps._unmount_landmark_visual(lm)


func open_landmark_modal(landmark_id: String) -> void:
	LandmarksOps.open_landmark_modal(self, landmark_id)


func resolve_landmark_action(landmark_id: String, action_id: String) -> Dictionary:
	return LandmarksOps.resolve_landmark_action(self, landmark_id, action_id)


func claim_landmark_rewards(landmark_id: String) -> Dictionary:
	return LandmarksOps.claim_landmark_rewards(self, landmark_id)


func schedule_followup_event(source_key: String, event_id: String, due_day: int, payload: Dictionary = {}) -> bool:
	return LandmarksOps.schedule_followup_event(self, source_key, event_id, due_day, payload)


func get_landmark_records() -> Array[Dictionary]:
	return LandmarksOps.get_landmark_records(self)


func get_landmark_info(landmark_id: String) -> Dictionary:
	return LandmarksOps.get_landmark_info(self, landmark_id)


func _build_landmarks_save_dict() -> Dictionary:
	return LandmarksOps._build_landmarks_save_dict(self)


func _hydrate_landmarks_from_data(data: Dictionary) -> bool:
	return LandmarksOps._hydrate_landmarks_from_data(self, data)


func get_festival_plaza_center() -> Vector2:
	return FestivalsOps.get_festival_plaza_center(self)


func _sync_festival_season_state() -> bool:
	return FestivalsOps._sync_festival_season_state(self)


func get_festival_calendar_snapshot() -> Dictionary:
	return FestivalsOps.get_festival_calendar_snapshot(self)


func prepare_current_festival() -> Dictionary:
	return FestivalsOps.prepare_current_festival(self)


func _settle_daily_festival() -> bool:
	return FestivalsOps._settle_daily_festival(self)


func _record_festival_history(cur_key: String, fdef: Dictionary, is_prep: bool, deltas: Dictionary, morale_delta: float) -> void:
	FestivalsOps._record_festival_history(self, cur_key, fdef, is_prep, deltas, morale_delta)


func _build_festivals_save_dict() -> Dictionary:
	return FestivalsOps._build_festivals_save_dict(self)


func _hydrate_festivals_from_data(data: Dictionary) -> void:
	FestivalsOps._hydrate_festivals_from_data(self, data)


func _make_default_pet_state() -> Dictionary:
	return PetsOps._make_default_pet_state()


func _reset_pet_state() -> void:
	PetsOps._reset_pet_state(self)


func _ensure_cat_near_house(house_bid: int, house_cell: Vector2i) -> void:
	PetsOps._ensure_cat_near_house(self, house_bid, house_cell)


func _find_cat_spawn_cell(center: Vector2i) -> Vector2i:
	return PetsOps._find_cat_spawn_cell(self, center)


func _spawn_pet_cat_node(start_cell: Vector2i) -> void:
	PetsOps._spawn_pet_cat_node(self, start_cell)


func _sync_cat_node_from_state() -> void:
	PetsOps._sync_cat_node_from_state(self)


func _redirect_pet_home_to_campfire() -> void:
	PetsOps._redirect_pet_home_to_campfire(self)


func _tick_town_animals(sim_dt: float) -> void:
	PetsOps._tick_town_animals(self, sim_dt)


func _sync_town_animals() -> void:
	PetsOps._sync_town_animals(self)


func open_pet_modal() -> void:
	PetsOps.open_pet_modal(self)


func feed_pet_bread() -> Dictionary:
	return PetsOps.feed_pet_bread(self)


func confirm_pet_adoption(raw_name: String, comp_rid: int) -> Dictionary:
	return PetsOps.confirm_pet_adoption(self, raw_name, comp_rid)


func _build_pet_save_dict() -> Dictionary:
	return PetsOps._build_pet_save_dict(self)


func _hydrate_pet_from_data(data: Dictionary) -> void:
	PetsOps._hydrate_pet_from_data(self, data)


func _reset_neighborhood_cache() -> void:
	NeighborhoodOps._reset_neighborhood_cache(self)


func _invalidate_neighborhood_near(center_cell: Vector2i, radius: int = 3) -> void:
	NeighborhoodOps._invalidate_neighborhood_near(self, center_cell, radius)


func _invalidate_all_neighborhood() -> void:
	NeighborhoodOps._invalidate_all_neighborhood(self)


func _collect_neighborhood_sources() -> Dictionary:
	return NeighborhoodOps._collect_neighborhood_sources(self)


func _ensure_neighborhood_cache_ready() -> void:
	NeighborhoodOps._ensure_neighborhood_cache_ready(self)


func get_building_neighborhood_info(bid: int) -> Dictionary:
	return NeighborhoodOps.get_building_neighborhood_info(self, bid)


func get_average_house_neighborhood_score() -> float:
	return NeighborhoodOps.get_average_house_neighborhood_score(self)


func get_neighborhood_preview_at(cand_type: String, cell: Vector2i) -> Dictionary:
	return NeighborhoodOps.get_neighborhood_preview_at(self, cand_type, cell)


func compute_neighborhood_oracle_snapshot() -> Dictionary:
	return NeighborhoodOps.compute_neighborhood_oracle_snapshot(self)


func _hydrate_policy_from_data(data: Dictionary) -> void:
	PolicyOps._hydrate_policy_from_data(self, data)


func _build_policy_save_dict() -> Dictionary:
	return PolicyOps._build_policy_save_dict(self)


func get_policy_prod_mult(btype: String) -> float:
	return PolicyOps.get_policy_prod_mult(self, btype)


func get_policy_commerce_mult() -> float:
	return PolicyOps.get_policy_commerce_mult(self)


func get_policy_scholarship_mult() -> float:
	return PolicyOps.get_policy_scholarship_mult(self)


func get_policy_caravan_gold(base_gold: int) -> int:
	return PolicyOps.get_policy_caravan_gold(self, base_gold)


func choose_town_policy(route_id: String) -> Dictionary:
	return PolicyOps.choose_town_policy(self, route_id)


func dispatch_choose_policy(actor: String, request_id: String, route_id: String, step: String = "commit") -> Dictionary:
	return PolicyOps.dispatch_choose_policy(self, actor, request_id, route_id, step)


func query_policy_snapshot() -> Dictionary:
	return PolicyOps.query_policy_snapshot(self)


func build_policy_project(route_id: String) -> Dictionary:
	return PolicyOps.build_policy_project(self, route_id)


func subscribe_policy_changed(cb: Callable) -> Callable:
	return PolicyOps.subscribe_policy_changed(self, cb)


func _hydrate_families_from_data(data: Dictionary) -> void:
	FamiliesOps._hydrate_families_from_data(self, data)


func _build_family_residents_info() -> Array[Dictionary]:
	return FamiliesOps._build_family_residents_info(self)


func _build_family_residents_map() -> Dictionary:
	return FamiliesOps._build_family_residents_map(self)


func _run_daily_family_step(cur_day: int) -> bool:
	return FamiliesOps._run_daily_family_step(self, cur_day)


func _validate_family_partner_accept(payload: Dictionary) -> Dictionary:
	return FamiliesOps._validate_family_partner_accept(self, payload)


func _validate_family_child_accept(payload: Dictionary) -> Dictionary:
	return FamiliesOps._validate_family_child_accept(self, payload)


func _archive_cancelled_family_event(pending_idx: int, entry: Dictionary, ev_def: Dictionary, reason: String) -> Dictionary:
	return FamiliesOps._archive_cancelled_family_event(self, pending_idx, entry, ev_def, reason)


func _apply_family_partner_accept(payload: Dictionary) -> void:
	FamiliesOps._apply_family_partner_accept(self, payload)


func _pick_child_name(child_rid: int) -> String:
	return FamiliesOps._pick_child_name(self, child_rid)


func _apply_family_child_accept(payload: Dictionary) -> void:
	FamiliesOps._apply_family_child_accept(self, payload)


func _on_villager_died_family_cleanup(v: Node2D) -> void:
	FamiliesOps._on_villager_died_family_cleanup(self, v)


func _hydrate_collection_from_data(data: Dictionary) -> void:
	MuseumOps._hydrate_collection_from_data(self, data)


func _record_collectible_harvest(node_type: String, raw_taken: int, wpos: Vector2) -> void:
	MuseumOps._record_collectible_harvest(self, node_type, raw_taken, wpos)


func grant_collectible(item_id: String, qty: int = 1) -> Dictionary:
	return MuseumOps.grant_collectible(self, item_id, qty)


func donate_collectible(item_id: String) -> Dictionary:
	return MuseumOps.donate_collectible(self, item_id)


func sell_extra_collectible(item_id: String) -> Dictionary:
	return MuseumOps.sell_extra_collectible(self, item_id)


func claim_collection_set_reward(set_id: String) -> Dictionary:
	return MuseumOps.claim_collection_set_reward(self, set_id)


func get_collection_summary() -> Dictionary:
	return MuseumOps.get_collection_summary(self)


func open_museum_modal(focus_id: String = "") -> void:
	MuseumOps.open_museum_modal(self, focus_id)


func _hydrate_director_from_data(data: Dictionary) -> void:
	DirectorOps._hydrate_director_from_data(self, data)


func _build_director_snapshot(cur_day: int, has_followup_today: bool) -> Dictionary:
	return DirectorOps._build_director_snapshot(self, cur_day, has_followup_today)


func build_ai_story_pools(plants_catalog: Array = [], reward_pool: Dictionary = {"blueprint": 1}) -> Dictionary:
	return DirectorOps.build_ai_story_pools(self, plants_catalog, reward_pool)


func propose_and_enqueue_ai_story(pools: Dictionary, candidate_spec: Dictionary, source_key: String, ignore_cooldown: bool = false) -> Dictionary:
	return DirectorOps.propose_and_enqueue_ai_story(self, pools, candidate_spec, source_key, ignore_cooldown)


func _hydrate_diplomacy_from_data(data: Dictionary) -> void:
	DiplomacyOps._hydrate_diplomacy_from_data(self, data)


func _flush_queued_diplomacy_letters(cur_day: int) -> bool:
	return DiplomacyOps._flush_queued_diplomacy_letters(self, cur_day)


func _record_diplomacy_aid_success(faction_id: String, via_label: String) -> int:
	return DiplomacyOps._record_diplomacy_aid_success(self, faction_id, via_label)


func aid_diplomacy_faction(faction_id: String) -> Dictionary:
	return DiplomacyOps.aid_diplomacy_faction(self, faction_id)


func sign_diplomacy_treaty(faction_id: String) -> Dictionary:
	return DiplomacyOps.sign_diplomacy_treaty(self, faction_id)


func confirm_ai_negotiated_treaty(draft: Dictionary, request_id: String, settled_ids: Dictionary) -> Dictionary:
	return DiplomacyOps.confirm_ai_negotiated_treaty(self, draft, request_id, settled_ids)


func _settle_daily_diplomacy_treaty(cur_day: int) -> bool:
	return DiplomacyOps._settle_daily_diplomacy_treaty(self, cur_day)


func get_diplomacy_met_factions() -> Array[Dictionary]:
	return DiplomacyOps.get_diplomacy_met_factions(self)


func _hydrate_cave_from_data(data: Dictionary) -> void:
	CaveOps._hydrate_cave_from_data(self, data)


func has_cave_active_or_pending() -> bool:
	return CaveOps.has_cave_active_or_pending(self)


func can_start_cave_run(landmark_id: String) -> Dictionary:
	return CaveOps.can_start_cave_run(self, landmark_id)


func start_cave_run(landmark_id: String) -> Dictionary:
	return CaveOps.start_cave_run(self, landmark_id)


func step_cave_run(target_node_id: String) -> Dictionary:
	return CaveOps.step_cave_run(self, target_node_id)


func retreat_cave_run() -> Dictionary:
	return CaveOps.retreat_cave_run(self)


func claim_cave_pending() -> Dictionary:
	return CaveOps.claim_cave_pending(self)


func open_cave_modal() -> void:
	CaveOps.open_cave_modal(self)


func _hydrate_outpost_from_data(data: Dictionary) -> void:
	OutpostOps._hydrate_outpost_from_data(self, data)


func _count_in_town_adults() -> int:
	return OutpostOps._count_in_town_adults(self)


func _is_villager_eligible_for_outpost(v: Node2D) -> bool:
	return OutpostOps._is_villager_eligible_for_outpost(self, v)


func get_eligible_outpost_transfer_villagers() -> Array[Node2D]:
	return OutpostOps.get_eligible_outpost_transfer_villagers(self)


func get_outpost_founding_quote() -> Dictionary:
	return OutpostOps.get_outpost_founding_quote(self)


func _snapshot_villager_for_outpost(v: Node2D) -> Dictionary:
	return OutpostOps._snapshot_villager_for_outpost(self, v)


func _detach_villager_to_outpost(v: Node2D) -> Dictionary:
	return OutpostOps._detach_villager_to_outpost(self, v)


func found_outpost(outpost_name: String, route_id: String, chosen_rids: Array) -> Dictionary:
	return OutpostOps.found_outpost(self, outpost_name, route_id, chosen_rids)


func _settle_outpost_arrivals(cur_day: int) -> bool:
	return OutpostOps._settle_outpost_arrivals(self, cur_day)


func _settle_outpost_daily(cur_day: int) -> bool:
	return OutpostOps._settle_outpost_daily(self, cur_day)


func dispatch_outpost_shipment(dir: String, item_id: String, qty: int) -> Dictionary:
	return OutpostOps.dispatch_outpost_shipment(self, dir, item_id, qty)


func return_outpost_shipment(batch_id: int) -> Dictionary:
	return OutpostOps.return_outpost_shipment(self, batch_id)


func transfer_villager_to_outpost(rid: int) -> Dictionary:
	return OutpostOps.transfer_villager_to_outpost(self, rid)


func recall_villager_from_outpost(rid: int) -> Dictionary:
	return OutpostOps.recall_villager_from_outpost(self, rid)


func open_outpost_modal() -> void:
	OutpostOps.open_outpost_modal(self)
