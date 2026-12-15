## Godot 4.5+ · res://scenes/main.tscn
## One set of per-scene fields and typed cross-section callbacks. No gameplay loop.
@abstract
extends Node2D

const VILLAGER_SCENE: PackedScene = preload("res://scenes/entities/villager.tscn")
const WILDLIFE_SCENE: PackedScene = preload("res://scenes/entities/wildlife.tscn")
const PUSHCART_SCENE: PackedScene = preload("res://scenes/entities/pushcart.tscn")
const GUARD_SCENE: PackedScene = preload("res://scenes/entities/guard.tscn")
const HERO_SCENE: PackedScene = preload("res://scenes/entities/hero.tscn")
const TOWN_ANIMAL_SCENE: PackedScene = preload("res://scenes/entities/town_animal.tscn")
const WALL_VISUAL_SCRIPT: Script = preload("res://scripts/wall_visual.gd")

# Hero & Guard Garrison Progression State
var hero: Node2D = null
var hero_level: int = 1
var hero_xp: int = 0
var hero_weapon_tier: int = 0
var hero_armor_tier: int = 0
var garrison_level: int = 1
var garrison_xp: int = 0
var guard_gear_tier: int = 0
var hero_whirlwind_cd: float = 0.0
var hero_warcry_cd: float = 0.0
var hero_warcry_timer: float = 0.0
var hero_respawn_timer: float = 0.0

# Simulation State
var resources: Dictionary = {
	"wood": 52,
	"stone": 36,
	"ore": 12,
	"iron": 0,
	"tools": 0,
	"food": 36,
	"flour": 0,
	"ration": 4,
	"water": 32,
	"gold": 40,
	"blueprint": 1,
	"wool": 0,
	"cloth": 0,
	"clothes": 4,
	"fruit": 0,
	"ale": 2,
}
var resource_cap: int = 250
var morale: float = 80.0
var happiness_breakdown: Dictionary = {
	"food_water": 90.0,
	"clothing": 84.0,
	"entertainment": 82.0,
	"faith": 82.0,
}
var tax_rate_index: int = 1 # 0=轻税, 1=平税, 2=重税
var tax_timer: float = 0.0
var time_scale: float = 1.0
var year: int = 1
var season_index: int = 0 # 0=Spring, 1=Summer, 2=Autumn, 3=Winter
var day_in_season: int = 1
var total_days_survived: int = 1
var day_progress: float = 0.0 # 0..1
const SECONDS_PER_DAY: float = 28.0
const DAYS_PER_SEASON: int = 5

var celebration_buff_timer: float = 0.0
var drought_timer: float = 0.0
var blizzard_timer: float = 0.0
var villager_growth_timer: float = 0.0
var event_timer: float = 24.0
var wave_number: int = 0
var next_wave_timer: float = 64.0
var raid_warning_timer: float = 0.0
var pending_raid_dir: String = ""
var pending_raid_pos: Vector2 = Vector2.ZERO
var pending_raid_count: int = 2
var pending_flank_pos: Vector2 = Vector2.ZERO
var pending_flank_dir: String = ""
var pending_has_flank: bool = false
var pending_night_raid: bool = false
var current_wave_is_night: bool = false
var current_wave_is_seasonal: bool = false
var current_wave_title: String = ""
var upcoming_wave_plan: Dictionary = {}
var active_spawn_queue: Array[Dictionary] = []
var expeditions_completed: int = 0
var raids_repelled: int = 0
var villagers_lost: int = 0
var is_game_over: bool = false
var _night_raid_checked: bool = false

var active_expedition: Dictionary = {}
var completed_milestones: Dictionary = {}
var researched_techs: Dictionary = {} # tech_id -> true
var active_research: Dictionary = {} # {"id": String, "elapsed": float, "duration": float}

# Pastoral State: Seasonal Specialty Crops, Commissions & Heart VFX
var specialty_crops: Dictionary = {
	"golden_wheat": 0,
	"dewberry": 0,
	"sun_melon": 0,
	"amber_pumpkin": 0,
	"frostleaf_yam": 0,
	"frost_radish": 0,
}
var active_commissions: Array[Dictionary] = []
var next_commission_id: int = 1
var heart_particles: Array[Dictionary] = []

# Territory Prestige & Noble Rank Progression
var noble_rank_index: int = 0
var earned_prestige: int = 0

# Wandering Caravan & Dynamic Market
const CARAVAN_STAY_DURATION: float = 75.0
const CARAVAN_INTERVAL: float = 55.0
var caravan_active: bool = false
var caravan_timer: float = 14.0
var caravan_visit_count: int = 0
var caravan_orders: Array[Dictionary] = []
var next_caravan_order_id: int = 1
var market_price_mults: Dictionary = {}
var market_price_trends: Dictionary = {}
var market_supply_shift: Dictionary = {}
var market_quote_version: int = 1
var trade_records: Array[Dictionary] = []
var finance_ledger: Dictionary = {"next_tx_num": 1, "committed": [], "dedup_ids": []}
var caravan_node: Node2D = null
var caravan_label: Label = null
var caravan_world_pos: Vector2 = Vector2.ZERO
var loaded_schema_version: int = 8
var save_overwrite_blocked: bool = false
var save_extensions: Dictionary = {}
var last_save_result: Dictionary = {}
var last_save_bytes: int = 0
var last_pack_recovery_info: Dictionary = {}
var event_state: Dictionary = {}
var people_state: Dictionary = {"next_id": 1, "assignments": []}
## Personal plans and balances keyed by persistent resident ID, including outpost residents.
var life_state: Dictionary = {}
## Town economy firms, wallets, events and next id persisted in extensions.town_economy.
var economy_state: Dictionary = {}
var id_state: Dictionary = {"next_pet_id": 1}
var runtime_id_state: Dictionary = {"next_runtime_node_id": 1}
var rng_streams: RefCounted = null
var daily_weather_id: String = "clear"
var weather_history: Array[String] = []
var weather_particles_enabled: bool = true
var last_season_transition_order: Array[String] = []
var periodic_event_picker: Callable = Callable()
const EVENT_PENDING_CAP: int = 3
const EVENT_HISTORY_CAP: int = 20

# Infinite Procedural Chunk World
var world_seed: int = 202612
var terrain_ctx: Dictionary = {}
var noise_elev: FastNoiseLite
var noise_moist: FastNoiseLite
var noise_river: FastNoiseLite
var noise_magic: FastNoiseLite
var noise_forest: FastNoiseLite
var noise_ore: FastNoiseLite
var _river_dir: Vector2 = Vector2(0.86, 0.51)
var _river_perp: Vector2 = Vector2(-0.51, 0.86)
var _river_offset: float = 7.0
var _river_phase1: float = 0.0
var _river_phase2: float = 0.0
var _river_m0: float = 0.0

var chunks: Dictionary = {} # Vector2i(cx, cy) -> PackedInt32Array (CHUNK_SIZE * CHUNK_SIZE)
var occupancy: Dictionary = {} # Vector2i(cell_x, cell_y) -> int (>0 building_id, <0 resource_node_id)
var buildings: Dictionary = {} # id -> Dict
var resource_nodes: Dictionary = {} # id -> Dict
var next_entity_id: int = 1

var villagers: Array[Node2D] = []
var guards: Array[Node2D] = []
var enemies: Array[Node2D] = []
var pushcarts: Array[Node2D] = []

# Read-only frame instrumentation enabled only by perf/bench.gd --perf-log
var perf_log_enabled: bool = false
var perf_frame_stats: Dictionary = {}
var perf_gathering_usec: int = 0
var perf_gathering_calls: int = 0
var projectiles: Array[Dictionary] = []
var active_repair_beams: Array[Dictionary] = []
var active_radiant_beams: Array[Dictionary] = []
var blast_effects: Array[Dictionary] = []
var weather_particles: Array[Dictionary] = []
var weather_fade_alpha: float = 1.0
var _smooth_season_tint: Color = Color(1.02, 1.03, 0.96, 1.0)

# Territory expansion centers: [{pos: Vector2, radius: float, bid: int}]
var territory_zones: Array[Dictionary] = []
var territory_version: int = 1

# Performance spatial & type indexes
var buildings_by_type: Dictionary = {} # btype -> Array[int]
var chunk_resource_ids: Dictionary = {} # Vector2i -> Array[int]
var _active_res_chunks: Dictionary = {} # Vector2i -> true
var _last_vis_chunk_rect: Rect2i = Rect2i(999999, 999999, 0, 0)
var _unlocked_res_ids: Array[int] = []
var _unlocked_res_chunks: Dictionary = {}
var _priority_res_ids: Array[int] = []
var _camera_world_rect := Rect2()
var _float_labels: Array[Label] = []
var _float_ages: Array[float] = []
var _float_cursor := 0
var _unlocked_res_dirty: bool = true
var _irrigation_dirty: bool = true
var _jobs_dirty: bool = true
var _res_tex_cache: Dictionary = {}
var _res_atlas_tex: ImageTexture = null
var _res_atlas_regions: Dictionary = {} # rtype -> AtlasTexture
var _bld_tex_cache: Dictionary = {}
var _pending_chunks: Array[Vector2i] = []
var _neighborhood_cache: Dictionary = {}
var _neighborhood_dirty_bids: Dictionary = {}
var _neighborhood_avg_score: float = 0.0
var _neighborhood_avg_dirty: bool = true
var _neighborhood_recompute_count: int = 0
var _bid_cell_cache: Dictionary = {}

const _DEFENSE_BUILDING_SET: Dictionary = {
	"wall": true,
	"watchtower": true,
	"ballista": true,
	"frost_tower": true,
	"radiant_tower": true,
	"repair_pylon": true,
	"barracks": true,
}
const _PRIORITY_SHELTER_SET: Dictionary = {
	"house": true,
	"campfire": true,
	"warehouse": true,
	"church": true,
	"tavern": true,
	"clinic": true,
	"academy": true,
	"market": true,
	"expedition_guild": true,
}

# Build / Selection / Input State
var selected_category: String = "gather"
var selected_build_id: String = ""
var selected_building_id: int = -1
var demolish_mode: bool = false
var hover_cell: Vector2i = Vector2i(0, 0)
var is_dragging_cam: bool = false
var last_drag_pos: Vector2 = Vector2.ZERO
var touch_drag_moved: bool = false
var is_dragging_wall: bool = false
var wall_drag_start: Vector2i = Vector2i.ZERO
var wall_drag_end: Vector2i = Vector2i.ZERO
var wall_drag_horiz_first: bool = true
var wall_preview_cells: Array[Vector2i] = []
var selected_surface_id: String = ""
var is_dragging_surface: bool = false
var surface_drag_start: Vector2i = Vector2i.ZERO
var surface_drag_end: Vector2i = Vector2i.ZERO
var surface_preview_cells: Array[Vector2i] = []
var surfaces: Dictionary = {} # Vector2i -> {"type": String, "bridge_id": int}
var bridges: Dictionary = {} # bridge_id -> {"id": int, "start": Vector2i, "end": Vector2i, "water_cells": Array[Vector2i]}
var next_bridge_id: int = 1
var surface_version: int = 1
var pending_demolish_surface_cell: Vector2i = Vector2i(999999, 999999)
var surface_confirm_panel: PanelContainer
var surface_confirm_label: Label
var ai_session_id: int = 1
var ai_plan_seq: int = 0
var active_ai_build_plan: Dictionary = {}
var ai_plan_preview_cells: Array[Vector2i] = []
var settled_ai_plan_ids: Dictionary = {}

var _unsub_auto_save: Callable
var _alert_hide_timer: float = 0.0
var _hud_refresh_timer: float = 0.0
var _chunk_check_timer: float = 0.0

# Scene Nodes
@onready var camera: Camera2D = $Camera2D
@onready var world_renderer: Node2D = $WorldRenderer
@onready var entities_root: Node2D = $Entities
@onready var fx_root: Node2D = $Effects
@onready var day_modulate: CanvasModulate = $DayModulate

# HUD Nodes
var hud_layer: CanvasLayer
var modal_layer: CanvasLayer
var res_labels: Dictionary = {}
var pop_label: Label
var morale_label: Label
var happiness_btn: Button
var happiness_panel: PanelContainer
var hap_overall_label: Label
var hap_effect_label: Label
var hap_bars: Dictionary = {}
var hap_val_labels: Dictionary = {}
var hap_tip_label: Label
var status_badge_label: Label
var time_label: Label
var tax_btn: Button
var research_btn: Button
var hero_btn: Button
var wave_call_btn: Button
var villagers_btn: Button
var commissions_btn: Button
var _last_comm_btn_style: String = ""
var noble_rank_btn: Button
var _last_noble_btn_style: String = ""
var caravan_market_btn: Button
var _last_caravan_btn_style: String = ""
var inbox_btn: Button
var cave_resume_btn: Button
var outpost_btn: Button
var _last_inbox_btn_style: String = ""
var _inbox_flash_timer: float = 0.0
var _modal_closed_frame: int = -1
var hero_skill_bar: PanelContainer
var hero_hud_lv_label: Label
var hero_hud_hp_bar: ProgressBar
var hero_ww_btn: Button
var hero_wc_btn: Button
var expedition_hero_bonus_label: Label
var speed_buttons: Dictionary = {}
var cat_buttons: Dictionary = {}
var build_grid: HBoxContainer
var build_buttons: Dictionary = {}
var tooltip_panel: PanelContainer
var tooltip_icon: TextureRect
var tooltip_title: Label
var tooltip_desc: Label
var tooltip_cost: Label
var alert_panel: PanelContainer
var alert_label: Label
var milestone_title: Label
var milestone_desc: Label
var milestone_reward: Label
var expedition_status_bar: PanelContainer
var expedition_status_label: Label
var expedition_progress: ProgressBar
var research_status_bar: PanelContainer
var research_status_label: Label
var research_progress: ProgressBar
var demolish_btn: Button
var inventory_popover: PanelContainer
var quick_menu_popover: PanelContainer
var milestone_toggle_btn: Button
var milestone_body_box: VBoxContainer
var _milestone_expanded: bool = false
var build_drawer: PanelContainer
var build_toggle_btn: Button
var build_active_chip: PanelContainer
var build_active_label: Label
var _build_drawer_open: bool = false
var mute_btn: Button
var _last_research_btn_style: String = ""
var _last_speed_scale: float = -1.0
var _last_hap_btn_style: String = ""

# Building Inspector Card
var inspector_panel: PanelContainer
var insp_icon: TextureRect
var insp_title: Label
var insp_hp_bar: ProgressBar
var insp_stats: Label
var insp_desc: Label
var insp_crop_box: VBoxContainer
var insp_crop_header: Label
var insp_auto_crop_btn: Button
var insp_crop_buttons: Dictionary = {}
var insp_target_btn: Button
var insp_worker_line1: Label
var insp_worker_line2: Label
var insp_assign_box: VBoxContainer
var insp_assign_btn: Button
var insp_auto_assign_btn: Button
var insp_assign_picker_vb: VBoxContainer
var insp_assign_confirm_box: VBoxContainer
var insp_assign_confirm_lbl: Label
var _insp_assign_picker_open: bool = false
var _pending_assign_rid: int = -1
var insp_repair_btn: Button
var insp_upgrade_btn: Button
var insp_action_btn: Button
var insp_demolish_btn: Button

# Modals
var tech_tree_modal: TechTreeModal
var hero_garrison_modal: HeroGarrisonModal
var pastoral_modal: PastoralModal
var noble_rank_modal: NobleRankModal
var caravan_market_modal: CaravanMarketModal
var event_inbox_modal: EventInboxModal
var landmark_modal: LandmarkModal
var pet_modal: PetModal
var museum_modal: MuseumModal
var cave_modal: CaveModal
var outpost_modal: OutpostModal
var festival_state: Dictionary = {}
var policy_state: Dictionary = {}
var _policy_listeners: Dictionary = {}
var _next_policy_listener_id: int = 1
var app_session: RefCounted = null
var family_state: Dictionary = {}
var collection_state: Dictionary = {}
var director_state: Dictionary = {}
var diplomacy_state: Dictionary = {}
var cave_state: Dictionary = {}
var outpost_state: Dictionary = {}
var history_state: Dictionary = {}
var ai_memory_state: Dictionary = {}
var ai_press_state: Dictionary = {}
var is_settling_new_day: bool = false
var is_loading_save: bool = false
var day_scheduler: RefCounted = null
var world_scheduler: RefCounted = null
var is_headless_sim: bool = false
var last_day_settlement_order: Array[String] = []
var town_cats: Array[Node2D] = []
var town_ducks: Array[Node2D] = []
var pet_state: Dictionary = {}
var landmarks_by_id: Dictionary = {} # lm_id -> Dictionary
var landmark_cell_index: Dictionary = {} # Vector2i -> lm_id
var chunk_landmark_ids: Dictionary = {} # Vector2i -> Array[String]
var generated_landmark_chunks: Dictionary = {} # Vector2i -> true
var first_village_info: Dictionary = {}
var _suppress_landmark_alerts: bool = false
var _settlement_ready: bool = false
var _landmark_tex_cache: Dictionary = {}
var expedition_modal: Control
var expedition_list_box: VBoxContainer
var pause_modal: Control
var ai_settings_modal: RefCounted
var help_modal: Control
var game_over_modal: Control
var game_over_stats_label: Label


# Calls between legacy sections are implemented by the scene facade.
@abstract func _append_pending_event(event_id: String, created_day: int, due_day: int, source_key: String, is_followup: bool, payload: Dictionary, reservation_id: String = "") -> int
@abstract func _apply_family_child_accept(payload: Dictionary) -> void
@abstract func _apply_family_partner_accept(payload: Dictionary) -> void
@abstract func _archive_cancelled_family_event(pending_idx: int, entry: Dictionary, ev_def: Dictionary, reason: String) -> Dictionary
@abstract func _build_director_snapshot(cur_day: int, has_followup_today: bool) -> Dictionary
@abstract func _build_expedition_modal(ui_theme: Theme) -> void
@abstract func _build_festivals_save_dict() -> Dictionary
@abstract func _build_game_over_modal(ui_theme: Theme) -> void
@abstract func _build_help_modal(ui_theme: Theme) -> void
@abstract func _build_landmarks_save_dict() -> Dictionary
@abstract func _build_pause_modal(ui_theme: Theme) -> void
@abstract func _build_pet_save_dict() -> Dictionary
@abstract func _build_policy_save_dict() -> Dictionary
@abstract func _build_surfaces_save_dict() -> Dictionary
@abstract func _cancel_surface_drag() -> void
@abstract func _cancel_wall_drag() -> void
@abstract func _cell_to_chunk(cell: Vector2i) -> Vector2i
@abstract func _cell_to_world(cell: Vector2i) -> Vector2
@abstract func _check_landmark_discoveries(emit_alerts: bool) -> void
@abstract func _check_milestones() -> void
@abstract func _clear_assignment_for_building(cell: Vector2i, btype: String) -> void
@abstract func _clear_assignment_for_resident(rid: int) -> void
@abstract func _clear_build_selection() -> void
@abstract func _close_inspector() -> void
@abstract func _commit_wall_batch(cells: Array[Vector2i]) -> void
@abstract func _compute_terrain_type(cell: Vector2i) -> int
@abstract func _compute_wall_drag_cells(start_cell: Vector2i, end_cell: Vector2i, horiz_first: bool) -> Array[Vector2i]
@abstract func _consume_resources(cost: Dictionary) -> bool
@abstract func _count_buildings(btype: String) -> int
@abstract func _count_guards_for_barracks(barracks_id: int) -> int
@abstract func _cycle_selected_turret_target() -> void
@abstract func _demolish_building(bid: int) -> void
@abstract func _ensure_cat_near_house(house_bid: int, house_cell: Vector2i) -> void
@abstract func _ensure_chunks_around(world_pos: Vector2, chunk_radius: int = 2, max_per_call: int = 3) -> void
@abstract func _ensure_commissions() -> void
@abstract func _ensure_first_village_if_needed() -> void
@abstract func _ensure_neighborhood_cache_ready() -> void
@abstract func _find_building_by_cell_and_type(cell: Vector2i, btype: String) -> int
@abstract func _find_secondary_enemy(from_pos: Vector2, max_range: float, exclude: Node2D) -> Node2D
@abstract func _fire_projectile(start_pos: Vector2, target: Node2D, dmg: float, kind: String, splash: float) -> void
@abstract func _fire_radiant_beams(start_pos: Vector2, max_range: float, target_mode: int, base_dmg: float, max_targets: int = 2) -> void
@abstract func _flush_queued_diplomacy_letters(cur_day: int) -> bool
@abstract func _format_cost_full(cost: Dictionary) -> String
@abstract func _format_cost_short(cost: Dictionary) -> String
@abstract func _generate_caravan_orders() -> Array[Dictionary]
@abstract func _generate_chunk(cpos: Vector2i, spawn_resources: bool = true) -> void
@abstract func _get_cached_tex(cache: Dictionary, path: String) -> Texture2D
@abstract func _has_event_source_key(source_key: String) -> bool
@abstract func _has_pending_reservation(reservation_id: String) -> bool
@abstract func _has_scheduled_reservation(reservation_id: String) -> bool
@abstract func _hydrate_cave_from_data(data: Dictionary) -> void
@abstract func _hydrate_collection_from_data(data: Dictionary) -> void
@abstract func _hydrate_diplomacy_from_data(data: Dictionary) -> void
@abstract func _hydrate_director_from_data(data: Dictionary) -> void
@abstract func _hydrate_families_from_data(data: Dictionary) -> void
@abstract func _hydrate_festivals_from_data(data: Dictionary) -> void
@abstract func _hydrate_landmarks_from_data(data: Dictionary) -> bool
@abstract func _hydrate_outpost_from_data(data: Dictionary) -> void
@abstract func _hydrate_pet_from_data(data: Dictionary) -> void
@abstract func _hydrate_policy_from_data(data: Dictionary) -> void
@abstract func _hydrate_surfaces_from_data(data: Dictionary) -> void
@abstract func _index_building_add(bid: int, btype: String) -> void
@abstract func _index_building_remove(bid: int, btype: String) -> void
@abstract func _init_noise(seed_val: int) -> void
@abstract func _invalidate_all_neighborhood() -> void
@abstract func _invalidate_neighborhood_near(center_cell: Vector2i, radius: int = 3) -> void
@abstract func _is_adjacent_to_water_raw(cell: Vector2i) -> bool
@abstract func _is_any_blocking_modal_open() -> bool
@abstract func _is_near_building_type(wpos: Vector2, btype: String, rad: float) -> bool
@abstract func _is_near_natural_water(wpos: Vector2, tile_rad: int = 3) -> bool
@abstract func _is_near_resource(wpos: Vector2, rtype: String, rad: float) -> bool
@abstract func _is_near_water_or_well(wpos: Vector2) -> bool
@abstract func _launch_expedition(exp_def: Dictionary) -> void
@abstract func _make_default_event_state(current_day: int, is_legacy_save: bool) -> Dictionary
@abstract func _mark_territory_dirty() -> void
@abstract func _mount_landmark_visual(lm: Dictionary) -> void
@abstract func _mount_resource_node_visual(rn: Dictionary) -> void
@abstract func _on_inspector_action() -> void
@abstract func _on_new_day_pastoral() -> void
@abstract func _on_new_day_settled() -> bool
@abstract func _on_season_changed_crops() -> void
@abstract func _on_toggle_assign_picker() -> void
@abstract func _on_villager_died_family_cleanup(v: Node2D) -> void
@abstract func _open_caravan_market_modal(tab_idx: int = -1) -> void
@abstract func _open_event_inbox_modal(tab_idx: int = 0) -> void
@abstract func _open_expedition_modal() -> void
@abstract func _open_pastoral_modal(tab_idx: int = 0, focus_villager: Node2D = null) -> void
@abstract func _pick_clustered_resource(cell: Vector2i, btype: int, dist_center: float, rng: RandomNumberGenerator) -> Dictionary
@abstract func _populate_surface_build_bar() -> void
@abstract func _prepare_upcoming_wave_preview() -> void
@abstract func _recalc_caps() -> void
@abstract func _recompute_irrigation() -> void
@abstract func _record_collectible_harvest(node_type: String, raw_taken: int, wpos: Vector2) -> void
@abstract func _record_diplomacy_aid_success(faction_id: String, via_label: String) -> int
@abstract func _redirect_pet_home_to_campfire() -> void
@abstract func _refresh_all_wall_connections() -> void
@abstract func _refresh_build_bar() -> void
@abstract func _refresh_happiness_panel() -> void
@abstract func _refresh_hud() -> void
@abstract func _refresh_inspector() -> void
@abstract func _refresh_inspector_worker_section(bid: int, btype: String) -> void
@abstract func _refresh_market_prices(decay_supply: bool = true) -> void
@abstract func _refresh_surface_preview_cells() -> void
@abstract func _refresh_wall_connections_around(cell: Vector2i) -> void
@abstract func _refresh_wall_visual_at(cell: Vector2i) -> void
@abstract func _repair_selected_building() -> void
@abstract func _reset_landmarks_state() -> void
@abstract func _reset_neighborhood_cache() -> void
@abstract func _reset_pet_state() -> void
@abstract func _respawn_wild_resources(max_add: int = 6) -> void
@abstract func _run_daily_family_step(cur_day: int) -> bool
@abstract func _sanitize_event_state(raw: Dictionary) -> Dictionary
@abstract func _save_checkpoint() -> Dictionary
@abstract func _select_building(bid: int) -> void
@abstract func _set_build_drawer_open(is_open: bool) -> void
@abstract func _set_resource_priority_visual(rn: Dictionary, is_prio: bool) -> void
@abstract func _set_time_scale(val: float) -> void
@abstract func _settle_daily_diplomacy_treaty(cur_day: int) -> bool
@abstract func _settle_daily_festival() -> bool
@abstract func _settle_outpost_arrivals(cur_day: int) -> bool
@abstract func _settle_outpost_daily(cur_day: int) -> bool
@abstract func _spawn_blast_fx(pos: Vector2, radius: float, col: Color, duration: float = 0.36) -> void
@abstract func _spawn_building(btype: String, cell: Vector2i, free_placement: bool = false, init_level: int = 1, batch_mode: bool = false) -> int
@abstract func _spawn_floating_text(txt: String, wpos: Vector2, col: Color) -> void
@abstract func _spawn_guard(barracks_id: int, barracks_pos: Vector2, barracks_level: int) -> Node2D
@abstract func _spawn_heart_particles(pos: Vector2, count: int = 5, col: Color = Color(1.0, 0.42, 0.62, 1.0)) -> void
@abstract func _spawn_hero(pos: Vector2) -> Node2D
@abstract func _spawn_pushcart(workshop_pos: Vector2) -> void
@abstract func _spawn_resource_node(rtype: String, cell: Vector2i, amount: int) -> int
@abstract func _spawn_villager(vname: String, pos: Vector2, trait_id: String = "", init_affinity: int = 0, p_resident_id: int = 0, p_talent_id: String = "", p_job_xp: Dictionary = {}, p_birth_day: int = -1, p_roll_needs: bool = true) -> Node2D
@abstract func _sync_caravan_visual() -> void
@abstract func _sync_cat_node_from_state() -> void
@abstract func _sync_rank_territory_radius() -> void
@abstract func _sync_town_animals() -> void
@abstract func _sync_villager_jobs() -> void
@abstract func _sync_visible_resource_chunks(force: bool = false) -> void
@abstract func _toggle_hero_garrison_modal() -> void
@abstract func _toggle_noble_rank_modal() -> void
@abstract func _toggle_pause_modal() -> void
@abstract func _toggle_tech_tree_modal(focus_tech_id: String = "") -> void
@abstract func _trigger_campfire_celebration(msg: String) -> void
@abstract func _try_generate_chunk_landmark(cpos: Vector2i) -> void
@abstract func _try_spread_fire(origin: Vector2) -> void
@abstract func _unmount_landmark_visual(lm: Dictionary) -> void
@abstract func _update_build_active_chip() -> void
@abstract func _update_building_hp_visual(b: Dictionary) -> void
@abstract func _update_farm_crop_badge(b: Dictionary) -> void
@abstract func _update_milestone_ui() -> void
@abstract func _update_surface_drag_tooltip() -> void
@abstract func _update_tooltip(bid: String) -> void
@abstract func _update_wall_drag_tooltip() -> void
@abstract func _upgrade_selected_building() -> void
@abstract func _validate_family_child_accept(payload: Dictionary) -> Dictionary
@abstract func _validate_family_partner_accept(payload: Dictionary) -> Dictionary
@abstract func _world_to_cell(wpos: Vector2) -> Vector2i
@abstract func add_resource(rtype: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void
@abstract func add_specialty_crop(crop_id: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void
@abstract func adjust_morale(delta_val: float) -> void
@abstract func assign_villager_to_building(rid: int, bid: int, confirm_replace: bool = false) -> Dictionary
@abstract func award_combat_xp(hero_gain: int, garrison_gain: int, fx_pos: Vector2 = Vector2.ZERO) -> void
@abstract func call_next_wave_early() -> void
@abstract func can_place_building(btype: String, cell: Vector2i) -> bool
@abstract func can_promote_rank() -> Dictionary
@abstract func cast_hero_warcry() -> bool
@abstract func cast_hero_whirlwind() -> bool
@abstract func claim_landmark_rewards(landmark_id: String) -> Dictionary
@abstract func clear_building_assignment(bid: int) -> void
@abstract func consume_item(item_id: String, amount: int) -> bool
@abstract func count_ready_caravan_orders() -> int
@abstract func count_ready_commissions() -> int
@abstract func cycle_tax_rate() -> void
@abstract func damage_building(bid: int, dmg: float) -> void
@abstract func enqueue_event(source_key: String, event_id: String, payload: Dictionary = {}) -> int
@abstract func extinguish_building(bid: int, by_villager: bool) -> void
@abstract func find_burning_building_id(from_pos: Vector2) -> int
@abstract func find_priority_enemy(from_pos: Vector2, max_range: float, target_mode: int = 0) -> Node2D
@abstract func get_academy_total_levels() -> int
@abstract func get_average_house_neighborhood_score() -> float
@abstract func get_building_neighborhood_info(bid: int) -> Dictionary
@abstract func get_building_required_tech_id(btype: String) -> String
@abstract func get_buildings_of_type(btype: String) -> Array
@abstract func get_diplomacy_met_factions() -> Array[Dictionary]
@abstract func get_happiness_tax_mult() -> float
@abstract func get_happiness_work_mult() -> float
@abstract func get_hero_expedition_bonuses() -> Dictionary
@abstract func get_inbox_counts() -> Dictionary
@abstract func get_item_count(item_id: String) -> int
@abstract func get_landmark_info(landmark_id: String) -> Dictionary
@abstract func get_nearest_building_pos(btype: String, from_pos: Vector2) -> Vector2
@abstract func get_neighborhood_preview_at(cand_type: String, cell: Vector2i) -> Dictionary
@abstract func get_policy_caravan_gold(base_gold: int) -> int
@abstract func get_policy_prod_mult(btype: String) -> float
@abstract func get_policy_scholarship_mult() -> float
@abstract func get_pop_cap() -> int
@abstract func get_prestige_breakdown() -> Dictionary
@abstract func get_rank_tax_mult() -> float
@abstract func get_research_speed_mult() -> float
@abstract func get_terrain_at(cell: Vector2i) -> int
@abstract func get_tower_damage_mult() -> float
@abstract func get_town_center_pos() -> Vector2
@abstract func get_villager_by_resident_id(rid: int) -> Node2D
@abstract func grant_collectible(item_id: String, qty: int = 1) -> Dictionary
@abstract func harvest_resource_node(rid: int, amount: int) -> Dictionary
@abstract func has_building_type(btype: String) -> bool
@abstract func has_cave_active_or_pending() -> bool
@abstract func has_enough_resources(cost: Dictionary) -> bool
@abstract func has_tech(tech_id: String) -> bool
@abstract func ignite_building(bid: int) -> void
@abstract func is_building_irrigated(wpos: Vector2) -> bool
@abstract func is_building_unlocked(btype: String) -> bool
@abstract func is_cell_unlocked(cell: Vector2i) -> bool
@abstract func open_cave_modal() -> void
@abstract func open_landmark_modal(landmark_id: String) -> void
@abstract func open_outpost_modal() -> void
@abstract func open_pet_modal() -> void
@abstract func place_surface_line(surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary
@abstract func remove_surface_at(cell: Vector2i, confirm: bool = false) -> Dictionary
@abstract func request_remove_surface_at(cell: Vector2i) -> Dictionary
@abstract func set_farm_crop(bid: int, crop_id: String, manual_pick: bool = true) -> void
@abstract func set_time_scale(val: float) -> void
@abstract func show_alert(msg: String, col: Color = Color(1.0, 0.92, 0.65), duration: float = 4.0) -> void
@abstract func surface_at(cell: Vector2i) -> String
@abstract func get_roadside_tax_mult(cell: Vector2i) -> float
@abstract func toggle_farm_auto_crop(bid: int) -> void
