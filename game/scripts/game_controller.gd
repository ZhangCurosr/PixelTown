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
var caravan_node: Node2D = null
var caravan_label: Label = null
var caravan_world_pos: Vector2 = Vector2.ZERO
var loaded_schema_version: int = 8
var save_extensions: Dictionary = {}
var event_state: Dictionary = {}
var people_state: Dictionary = {"next_id": 1, "assignments": []}
var periodic_event_picker: Callable = Callable()
const EVENT_PENDING_CAP: int = 3
const EVENT_HISTORY_CAP: int = 20

# Infinite Procedural Chunk World
var world_seed: int = 202612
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
var family_state: Dictionary = {}
var collection_state: Dictionary = {}
var director_state: Dictionary = {}
var diplomacy_state: Dictionary = {}
var cave_state: Dictionary = {}
var outpost_state: Dictionary = {}
var is_settling_new_day: bool = false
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
var help_modal: Control
var game_over_modal: Control
var game_over_stats_label: Label


func _ready() -> void:
	if PillowfortGamepad != null:
		PillowfortGamepad.clear_controls()
	world_renderer.controller = self
	fx_root.controller = self

	_build_hud()

	if GameData.pending_load_save and not GameData.cached_save_data.is_empty():
		_hydrate_from_save(GameData.cached_save_data)
		GameData.pending_load_save = false
	else:
		_start_fresh_settlement()

	_prepare_upcoming_wave_preview()
	_init_weather_particles()
	_setup_auto_save()
	_refresh_hud()
	_refresh_build_bar()
	_update_milestone_ui()

	camera.position = get_town_center_pos()
	camera.zoom = Vector2(1.0, 1.0)
	_ensure_chunks_around(camera.position, 2, 99)
	_recompute_irrigation()
	_sync_visible_resource_chunks(true)


func _exit_tree() -> void:
	if _unsub_auto_save.is_valid():
		_unsub_auto_save.call()


func get_town_center_pos() -> Vector2:
	var ts := float(GameData.TILE_SIZE)
	return Vector2(0.5 * ts, 0.5 * ts)


func _cell_to_world(cell: Vector2i) -> Vector2:
	var ts := float(GameData.TILE_SIZE)
	return Vector2((cell.x + 0.5) * ts, (cell.y + 0.5) * ts)


func _world_to_cell(wpos: Vector2) -> Vector2i:
	var ts := float(GameData.TILE_SIZE)
	return Vector2i(int(floor(wpos.x / ts)), int(floor(wpos.y / ts)))


func _cell_to_chunk(cell: Vector2i) -> Vector2i:
	var cs := float(GameData.CHUNK_SIZE)
	return Vector2i(int(floor(float(cell.x) / cs)), int(floor(float(cell.y) / cs)))


func _init_noise(seed_val: int) -> void:
	world_seed = seed_val
	noise_elev = FastNoiseLite.new()
	noise_elev.seed = world_seed
	noise_elev.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise_elev.frequency = 0.026
	noise_elev.fractal_octaves = 3

	noise_moist = FastNoiseLite.new()
	noise_moist.seed = world_seed + 1337
	noise_moist.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise_moist.frequency = 0.024
	noise_moist.fractal_octaves = 3

	noise_river = FastNoiseLite.new()
	noise_river.seed = world_seed + 4242
	noise_river.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise_river.frequency = 0.042
	noise_river.fractal_octaves = 2

	noise_magic = FastNoiseLite.new()
	noise_magic.seed = world_seed + 9001
	noise_magic.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise_magic.frequency = 0.032
	noise_magic.fractal_octaves = 2

	noise_forest = FastNoiseLite.new()
	noise_forest.seed = world_seed + 5511
	noise_forest.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise_forest.frequency = 0.105
	noise_forest.fractal_octaves = 2

	noise_ore = FastNoiseLite.new()
	noise_ore.seed = world_seed + 7733
	noise_ore.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise_ore.frequency = 0.155
	noise_ore.fractal_octaves = 2

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(world_seed, 314159))
	# Choose a scenic diagonal or flowing river angle so it sweeps visibly across the 16:9 viewport
	var angle := rng.randf_range(0.45, 1.25) if rng.randf() < 0.65 else rng.randf_range(-1.25, -0.45)
	_river_dir = Vector2(cos(angle), sin(angle))
	_river_perp = Vector2(-sin(angle), cos(angle))
	var abs_y := absf(_river_perp.y)
	var base_dist := rng.randf_range(5.8, 6.6) if abs_y > 0.72 else rng.randf_range(6.4, 7.6)
	_river_offset = base_dist * (1.0 if rng.randf() < 0.5 else -1.0)
	_river_phase1 = rng.randf_range(0.0, TAU)
	_river_phase2 = rng.randf_range(0.0, TAU)
	_river_m0 = _river_meander_raw(0.0, 0)


func _river_meander_raw(u: float, band_idx: int) -> float:
	var p1 := _river_phase1 + float(band_idx) * 2.13
	var p2 := _river_phase2 + float(band_idx) * 1.47
	return (
		4.0 * sin(u * 0.082 + p1)
		+ 2.1 * sin(u * 0.175 + p2)
		+ 2.4 * noise_river.get_noise_2d(u * 0.55, float(band_idx) * 37.0 + 11.3)
	)


func _is_river_cell(cell: Vector2i) -> bool:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var u := fx * _river_dir.x + fy * _river_dir.y
	var v := fx * _river_perp.x + fy * _river_perp.y

	# Primary & parallel repeating frontier rivers (spacing 42 tiles, always 2-3 tiles wide)
	var spacing := 42.0
	var band_idx := int(round((v - _river_offset) / spacing))
	var base_v := _river_offset + float(band_idx) * spacing
	var offset_m := _river_meander_raw(u, band_idx) - (_river_m0 if band_idx == 0 else 0.0)
	var center_v := base_v + offset_m
	# Keep main river gracefully outside the starting plaza without ever pinching it
	if band_idx == 0 and absf(u) < 9.0:
		var sgn := 1.0 if _river_offset >= 0.0 else -1.0
		if center_v * sgn < 5.9:
			center_v = 5.9 * sgn
	var half_w := clampf(
		1.28 + 0.28 * sin(u * 0.12 + _river_phase2 + float(band_idx))
		+ 0.22 * noise_river.get_noise_2d(u * 0.85, -23.1 + float(band_idx) * 17.0),
		1.12,
		1.78
	)
	if absf(v - center_v) <= half_w:
		return true

	# Secondary outer tributaries flowing across outer frontier bands (outside starter valley)
	var trib_spacing := 54.0
	var t_idx := int(round(u / trib_spacing))
	if t_idx != 0:
		var t_center_u := float(t_idx) * trib_spacing + 3.6 * sin(v * 0.095 + float(t_idx) * 1.9 + _river_phase1)
		var t_half_w := clampf(1.16 + 0.18 * sin(v * 0.15 + float(t_idx)), 1.08, 1.42)
		if absf(u - t_center_u) <= t_half_w:
			return true
	return false


func _is_pond_cell(cell: Vector2i) -> bool:
	var fx := float(cell.x)
	var fy := float(cell.y)
	if fx * fx + fy * fy < 88.0:
		return false
	var macro := 24
	var mx := int(floor(fx / float(macro)))
	var my := int(floor(fy / float(macro)))
	if mx == 0 and my == 0:
		return false
	var h := absi(hash(Vector3i(world_seed + 601, mx, my)))
	if (h % 100) >= 48:
		return false
	var cx := float(mx * macro) + 6.0 + float((h / 100) % (macro - 12))
	var cy := float(my * macro) + 6.0 + float((h / 2300) % (macro - 12))
	if cx * cx + cy * cy < 110.0:
		return false
	# Ponds only sit in low/moderate terrain valleys, never on high rocky peaks
	if noise_elev.get_noise_2d(cx, cy) > 0.16:
		return false
	var rx := 2.1 + float((h / 51000) % 12) * 0.11
	var ry := 1.9 + float((h / 730000) % 11) * 0.11
	var dx := (fx - cx) / rx
	var dy := (fy - cy) / ry
	var wobble := 0.18 * noise_river.get_noise_2d(fx * 2.4, fy * 2.4)
	return (dx * dx + dy * dy) <= (1.0 + wobble)


func _compute_terrain_type(cell: Vector2i) -> int:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var dist_center := Vector2(fx, fy).length()
	var plaza_edge := 3.55 + 0.32 * noise_moist.get_noise_2d(fx * 4.0, fy * 4.0)
	if dist_center < plaza_edge:
		return 3 # Town dirt & cobblestone plaza
	if _is_river_cell(cell) or _is_pond_cell(cell):
		return 1 # Continuous river or natural valley pond
	var elev := noise_elev.get_noise_2d(fx, fy)
	var moist := noise_moist.get_noise_2d(fx, fy)
	var magic := noise_magic.get_noise_2d(fx, fy)
	if magic > 0.34 and dist_center > 10.5:
		return 4 # Crystal Ruins (distinct mid/outer zone)
	if elev > 0.24 and moist < -0.14 and dist_center > 12.5:
		return 5 # Volcanic / Arid Frontier (outer rich ore zone)
	if elev > 0.20 and dist_center > 7.2:
		return 2 # Rocky Highlands (clustered stone/iron hills)
	return 0 # Lush Meadow / Forest Valley


func _is_adjacent_to_water_raw(cell: Vector2i) -> bool:
	for dr in range(-1, 2):
		for dc in range(-1, 2):
			if dc == 0 and dr == 0:
				continue
			if _compute_terrain_type(Vector2i(cell.x + dc, cell.y + dr)) == 1:
				return true
	return false


func _pick_clustered_resource(cell: Vector2i, btype: int, dist_center: float, rng: RandomNumberGenerator) -> Dictionary:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var forest_n := noise_forest.get_noise_2d(fx, fy)
	var ore_n := noise_ore.get_noise_2d(fx, fy)
	var roll := rng.randf()
	var dist_mult := 1.0 + clampf((dist_center - 8.0) / 36.0, 0.0, 0.65)
	var rtype := ""
	var base_min := 20
	var base_max := 32

	match btype:
		0: # Lush Meadow: clustered oak forests, forest-edge berry groves, clear farmland plains & riverbanks
			if _is_adjacent_to_water_raw(cell):
				if roll < 0.06:
					rtype = "berry"
					base_min = 18
					base_max = 28
				elif roll < 0.085 and forest_n > 0.30:
					rtype = "wood"
					base_min = 24
					base_max = 34
			elif forest_n > 0.22:
				# Dense oak forest cluster (great Lumber Camp spot)
				if roll < 0.48:
					rtype = "wood"
					base_min = 26
					base_max = 38
				elif roll < 0.54:
					rtype = "berry"
					base_min = 18
					base_max = 28
			elif forest_n > 0.04:
				# Forest fringe: wild berry bushes & sparse boundary trees
				if roll < 0.11:
					rtype = "berry"
					base_min = 18
					base_max = 28
				elif roll < 0.18:
					rtype = "wood"
					base_min = 24
					base_max = 34
			elif ore_n > 0.54 and dist_center > 6.5:
				# Occasional compact limestone boulder outcrop on plains
				if roll < 0.42:
					rtype = "stone"
					base_min = 22
					base_max = 32
			else:
				# Open sunlit meadow kept spacious for farms & town building
				if roll < 0.022:
					rtype = "wood"
					base_min = 22
					base_max = 32
				elif roll < 0.036:
					rtype = "berry"
					base_min = 16
					base_max = 24
		2: # Rocky Highlands: distinct iron veins, gold seams, stone clusters + open quarry ground
			if ore_n > 0.34:
				if roll < 0.46:
					rtype = "ore"
					base_min = 26
					base_max = 38
				elif roll < 0.62:
					rtype = "stone"
					base_min = 26
					base_max = 38
			elif ore_n < -0.42:
				if roll < 0.40:
					rtype = "gold_ore"
					base_min = 24
					base_max = 36
				elif roll < 0.54:
					rtype = "ore"
					base_min = 24
					base_max = 34
			elif ore_n > 0.08:
				if roll < 0.32:
					rtype = "stone"
					base_min = 24
					base_max = 36
				elif roll < 0.40:
					rtype = "ore"
					base_min = 22
					base_max = 32
			elif roll < 0.04:
				rtype = "stone"
				base_min = 20
				base_max = 30
		4: # Crystal Ruins: concentrated crystal spires & ancient gold seams
			if ore_n > 0.24:
				if roll < 0.50:
					rtype = "crystal"
					base_min = 26
					base_max = 40
				elif roll < 0.62:
					rtype = "gold_ore"
					base_min = 24
					base_max = 36
			elif ore_n < -0.34:
				if roll < 0.38:
					rtype = "gold_ore"
					base_min = 26
					base_max = 38
				elif roll < 0.52:
					rtype = "ore"
					base_min = 24
					base_max = 34
			elif roll < 0.06:
				rtype = "crystal"
				base_min = 22
				base_max = 32
		5: # Volcanic Frontier: high-yield metal veins
			if ore_n > 0.22:
				if roll < 0.46:
					rtype = "ore"
					base_min = 30
					base_max = 44
				elif roll < 0.68:
					rtype = "gold_ore"
					base_min = 26
					base_max = 40
			elif ore_n < -0.30:
				if roll < 0.34:
					rtype = "stone"
					base_min = 26
					base_max = 38
				elif roll < 0.50:
					rtype = "gold_ore"
					base_min = 24
					base_max = 36
			elif roll < 0.05:
				rtype = "ore"
				base_min = 26
				base_max = 36

	if rtype.is_empty():
		return {}
	var amt := int(round(float(rng.randi_range(base_min, base_max)) * dist_mult))
	return {"type": rtype, "amount": amt}


func get_terrain_at(cell: Vector2i) -> int:
	var cpos := _cell_to_chunk(cell)
	if not chunks.has(cpos):
		return _compute_terrain_type(cell)
	var cs := GameData.CHUNK_SIZE
	var lx := posmod(cell.x, cs)
	var ly := posmod(cell.y, cs)
	var arr: PackedInt32Array = chunks[cpos]
	return arr[ly * cs + lx]


func _generate_chunk(cpos: Vector2i, spawn_resources: bool = true) -> void:
	if chunks.has(cpos):
		return
	var cs := GameData.CHUNK_SIZE
	var arr := PackedInt32Array()
	arr.resize(cs * cs)

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(world_seed, cpos.x, cpos.y))

	for ly in range(cs):
		for lx in range(cs):
			var cell := Vector2i(cpos.x * cs + lx, cpos.y * cs + ly)
			var btype := _compute_terrain_type(cell)
			arr[ly * cs + lx] = btype

			if not spawn_resources:
				continue
			if btype == 1 or btype == 3:
				continue
			if occupancy.has(cell):
				continue
			var dist_center := Vector2(float(cell.x), float(cell.y)).length()
			if dist_center < 4.4:
				continue

			var picked := _pick_clustered_resource(cell, btype, dist_center, rng)
			if not picked.is_empty():
				_spawn_resource_node(str(picked["type"]), cell, int(picked["amount"]))

	chunks[cpos] = arr
	if spawn_resources:
		_try_generate_chunk_landmark(cpos)


func _ensure_chunks_around(world_pos: Vector2, chunk_radius: int = 2, max_per_call: int = 3) -> void:
	var center_chunk := _cell_to_chunk(_world_to_cell(world_pos))
	var generated := 0
	for dy in range(-chunk_radius, chunk_radius + 1):
		for dx in range(-chunk_radius, chunk_radius + 1):
			var cpos := Vector2i(center_chunk.x + dx, center_chunk.y + dy)
			if not chunks.has(cpos):
				if generated < max_per_call:
					_generate_chunk(cpos, true)
					generated += 1
				elif not _pending_chunks.has(cpos):
					_pending_chunks.append(cpos)


func _process_pending_chunks(max_per_frame: int = 2) -> void:
	var done := 0
	while done < max_per_frame and not _pending_chunks.is_empty():
		var cpos: Vector2i = _pending_chunks.pop_front()
		if not chunks.has(cpos):
			_generate_chunk(cpos, true)
			done += 1
	if done > 0:
		_sync_visible_resource_chunks(true)


func _mark_territory_dirty() -> void:
	territory_version += 1
	_unlocked_res_dirty = true
	if _settlement_ready:
		_check_landmark_discoveries(not _suppress_landmark_alerts)
		_sync_visible_resource_chunks(true)
		_sync_town_animals()
		if world_renderer != null:
			world_renderer.queue_redraw()


func get_buildings_of_type(btype: String) -> Array:
	return buildings_by_type.get(btype, [])


func _index_building_add(bid: int, btype: String) -> void:
	if not buildings_by_type.has(btype):
		buildings_by_type[btype] = []
	(buildings_by_type[btype] as Array).append(bid)
	if btype == "sprinkler" or btype == "farm" or btype == "orchard":
		_irrigation_dirty = true
	_jobs_dirty = true
	if buildings.has(bid):
		var bcell: Vector2i = buildings[bid]["cell"]
		_bid_cell_cache[bid] = bcell
		if btype in ["house", "bakery", "warehouse", "smelter"]:
			_neighborhood_dirty_bids[bid] = true
			_invalidate_neighborhood_near(bcell, 3)


func _index_building_remove(bid: int, btype: String) -> void:
	if buildings_by_type.has(btype):
		(buildings_by_type[btype] as Array).erase(bid)
	if btype == "sprinkler" or btype == "farm" or btype == "orchard":
		_irrigation_dirty = true
	_jobs_dirty = true
	_neighborhood_cache.erase(bid)
	_neighborhood_dirty_bids.erase(bid)
	var has_c: bool = _bid_cell_cache.has(bid)
	var old_cell: Vector2i = _bid_cell_cache.get(bid, Vector2i.ZERO)
	_bid_cell_cache.erase(bid)
	if has_c and btype in ["house", "bakery", "warehouse", "smelter"]:
		_invalidate_neighborhood_near(old_cell, 3)
	else:
		_neighborhood_avg_dirty = true


func _sync_villager_jobs() -> void:
	_jobs_dirty = false
	var alive: Array[Node2D] = []
	var by_rid: Dictionary = {}
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			alive.append(v)
			if int(v.resident_id) > 0:
				by_rid[int(v.resident_id)] = v
	if alive.is_empty():
		return

	var claimed_bids: Dictionary = {}
	var claimed_rids: Dictionary = {}
	var valid_assignments: Array = []
	var raw_assigns: Array = people_state.get("assignments", [])
	for entry in raw_assigns:
		if not (entry is Dictionary):
			continue
		var rid: int = int(entry.get("resident_id", 0))
		var btype: String = str(entry.get("type", ""))
		var cell := Vector2i(int(entry.get("cx", 0)), int(entry.get("cy", 0)))
		var bid: int = _find_building_by_cell_and_type(cell, btype)
		if bid == -1 or not by_rid.has(rid):
			continue
		if claimed_bids.has(bid) or claimed_rids.has(rid):
			continue
		var av: Node2D = by_rid[rid]
		# Child villagers never take workplace jobs (Manual or Auto)
		if av.is_child():
			av.assign_job(-1, "")
			continue
		claimed_bids[bid] = true
		claimed_rids[rid] = true
		av.assign_job(bid, btype)
		valid_assignments.append({"cx": cell.x, "cy": cell.y, "type": btype, "resident_id": rid})
	people_state["assignments"] = valid_assignments

	# Build ordered workplace slots: pass 1 covers 1 slot per unique building type for max visual diversity,
	# pass 2 adds extra duplicate buildings of the same type if we have spare villagers.
	var slots: Array[Dictionary] = []
	var used_first_bids: Dictionary = {}
	for btype in VillagerAppearance.JOB_ASSIGN_PRIORITY:
		var bids: Array = get_buildings_of_type(btype)
		for bid_v in bids:
			var bid := int(bid_v)
			if buildings.has(bid):
				slots.append({"bid": bid, "type": btype})
				used_first_bids[bid] = true
				break
	for btype in VillagerAppearance.JOB_ASSIGN_PRIORITY:
		var bids2: Array = get_buildings_of_type(btype)
		for bid_v in bids2:
			var bid := int(bid_v)
			if buildings.has(bid) and not used_first_bids.has(bid):
				slots.append({"bid": bid, "type": btype})

	var unassigned_v: Array[Node2D] = []
	for v in alive:
		if v.is_child():
			v.assign_job(-1, "")
			continue
		if not claimed_rids.has(int(v.resident_id)):
			unassigned_v.append(v)

	var auto_slots_needed: int = unassigned_v.size()
	var auto_slots: Array[Dictionary] = []
	var auto_bid_set: Dictionary = {}
	for s in slots:
		var sbid := int(s["bid"])
		if claimed_bids.has(sbid):
			continue
		auto_slots.append(s)
		auto_bid_set[sbid] = str(s["type"])
		if auto_slots.size() >= auto_slots_needed:
			break

	var need_assign_v: Array[Node2D] = []
	for v in unassigned_v:
		var cur_bid: int = int(v.job_building_id)
		if cur_bid != -1 and auto_bid_set.has(cur_bid) and not claimed_bids.has(cur_bid):
			claimed_bids[cur_bid] = true
			v.assign_job(cur_bid, str(auto_bid_set[cur_bid]))
		else:
			need_assign_v.append(v)

	var free_slots: Array[Dictionary] = []
	for s in auto_slots:
		var sbid := int(s["bid"])
		if not claimed_bids.has(sbid):
			free_slots.append(s)

	for i in range(need_assign_v.size()):
		var v: Node2D = need_assign_v[i]
		if i < free_slots.size():
			v.assign_job(int(free_slots[i]["bid"]), str(free_slots[i]["type"]))
		else:
			v.assign_job(-1, "")



func _get_cached_tex(cache: Dictionary, path: String) -> Texture2D:
	if cache.has(path):
		return cache[path]
	var tex: Texture2D = load(path)
	cache[path] = tex
	return tex


func _start_fresh_settlement() -> void:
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
	festival_state = Festivals.make_season_state(year, season_index, day_in_season)
	policy_state = TownPolicy.make_default_state()
	family_state = Households.make_default_state()
	collection_state = CollectionCatalog.make_default_state()
	director_state = EventDirector.make_default_state(villagers_lost, total_days_survived)
	diplomacy_state = Diplomacy.make_default_state()
	cave_state = CaveRun.make_default_state()
	outpost_state = Outpost.make_default_state()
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
	_refresh_market_prices(false)
	caravan_active = false
	caravan_timer = 14.0
	caravan_visit_count = 0
	caravan_orders.clear()
	_sync_caravan_visual()
	loaded_schema_version = 8
	save_extensions.clear()
	event_state = _make_default_event_state(total_days_survived, false)

	# Spawn Frontier Captain Hero
	_spawn_hero(get_town_center_pos())
	_sync_villager_jobs()

	show_alert("欢迎来到无尽边境！【%s】模式：种植四季作物、完成流浪商队订单积累声望晋升爵位 [R]，与队长「%s」共建繁荣小镇！" % [str(diff_cfg["name"]), GameData.HERO_NAME], Color(0.42, 0.92, 0.62), 8.0)


func _spawn_villager(vname: String, pos: Vector2, trait_id: String = "", init_affinity: int = 0, p_resident_id: int = 0, p_talent_id: String = "", p_job_xp: Dictionary = {}, p_birth_day: int = -1) -> Node2D:
	var rid: int = p_resident_id
	if rid <= 0:
		rid = int(people_state.get("next_id", 1))
		people_state["next_id"] = rid + 1
	else:
		people_state["next_id"] = maxi(int(people_state.get("next_id", 1)), rid + 1)
	var chosen_talent: String = p_talent_id if ProfessionRules.TALENTS.has(p_talent_id) else ProfessionRules.roll_talent(world_seed, rid)
	var v: Node2D = VILLAGER_SCENE.instantiate()
	v.appearance_variant = villagers.size()
	entities_root.add_child(v)
	v.setup(self, vname, pos, trait_id, init_affinity, rid, chosen_talent, p_job_xp, p_birth_day)
	villagers.append(v)
	if family_state.is_empty():
		family_state = Households.make_default_state()
	var names_map: Dictionary = family_state.get("names", {})
	names_map[str(rid)] = vname
	family_state["names"] = names_map
	if p_birth_day >= 0:
		var bdays: Dictionary = family_state.get("birth_days", {})
		bdays[str(rid)] = p_birth_day
		family_state["birth_days"] = bdays
	_jobs_dirty = true
	return v


func _spawn_hero(pos: Vector2) -> Node2D:
	if hero != null and is_instance_valid(hero):
		hero.revive_at(pos)
		return hero
	var h: Node2D = HERO_SCENE.instantiate()
	entities_root.add_child(h)
	h.setup(self, pos)
	hero = h
	return h


func on_hero_downed(_h: Node2D) -> void:
	hero_respawn_timer = 20.0
	_spawn_floating_text("队长重伤休整!", _h.position + Vector2(0, -28), Color(1.0, 0.52, 0.32))
	show_alert("边境队长「%s」重伤撤回营地休整，20 秒后重返战场！" % GameData.HERO_NAME, Color(1.0, 0.58, 0.35), 4.5)


func get_hero_stats() -> Dictionary:
	var lv := clampi(hero_level, 1, GameData.HERO_MAX_LEVEL)
	var wdef: Dictionary = GameData.get_hero_weapon_def(hero_weapon_tier)
	var adef: Dictionary = GameData.get_hero_armor_def(hero_armor_tier)
	var max_hp_val := 220.0 + float(lv - 1) * 32.0 + float(adef["hp_bonus"])
	var atk_val := 24.0 + float(lv - 1) * 5.0 + float(wdef["atk_bonus"])
	var spd_val := 112.0 + float(lv - 1) * 3.5
	var base_int := maxf(0.38, 0.64 - float(lv - 1) * 0.024)
	var atk_int := base_int / (1.0 + float(wdef["atk_speed_bonus"]))
	if has_tech("tech_radiant_beacon"):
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


func get_guard_stats(barracks_level: int = 1) -> Dictionary:
	var glv := clampi(garrison_level, 1, GameData.GARRISON_MAX_LEVEL)
	var gdef: Dictionary = GameData.get_guard_gear_def(guard_gear_tier)
	var hp_val := (115.0 + float(barracks_level - 1) * 45.0 + float(glv - 1) * 18.0) * float(gdef["hp_mult"])
	var atk_val := (16.0 + float(barracks_level - 1) * 7.0 + float(glv - 1) * 3.5) * float(gdef["atk_mult"])
	var spd_val := 96.0 + float(glv - 1) * 2.5
	if has_tech("tech_radiant_beacon"):
		hp_val *= 1.30
		atk_val *= 1.30
	return {
		"max_hp": hp_val,
		"attack_damage": atk_val,
		"move_speed": spd_val,
		"damage_reduction": float(gdef["damage_reduction"]),
		"tint": gdef["tint"],
	}


func get_hero_expedition_bonuses() -> Dictionary:
	var lv := clampi(hero_level, 1, GameData.HERO_MAX_LEVEL)
	var gear_sum := hero_weapon_tier + hero_armor_tier
	return {
		"speed_mult": 1.0 + float(lv - 1) * 0.04 + float(gear_sum) * 0.05,
		"loot_mult": 1.0 + float(lv - 1) * 0.05 + float(hero_weapon_tier) * 0.10 + float(hero_armor_tier) * 0.05,
		"success_bonus": float(lv - 1) * 0.025 + float(gear_sum) * 0.04,
		"villager_bonus": float(lv - 1) * 0.02 + float(hero_armor_tier) * 0.04,
	}


func award_combat_xp(hero_gain: int, garrison_gain: int, fx_pos: Vector2 = Vector2.ZERO) -> void:
	var pos := fx_pos if fx_pos != Vector2.ZERO else get_town_center_pos()
	if hero_gain > 0 and hero_level < GameData.HERO_MAX_LEVEL:
		hero_xp += hero_gain
		var leveled := false
		while hero_level < GameData.HERO_MAX_LEVEL:
			var need := GameData.get_hero_xp_needed(hero_level)
			if need <= 0 or hero_xp < need:
				break
			hero_xp -= need
			hero_level += 1
			leveled = true
		if hero_level >= GameData.HERO_MAX_LEVEL:
			hero_xp = 0
		if leveled:
			if hero != null and is_instance_valid(hero):
				hero.refresh_stats(false)
				hero.heal(hero.max_hp * 0.45)
				_spawn_blast_fx(hero.position, 72.0, Color(1.0, 0.90, 0.35, 0.85), 0.42)
				_spawn_floating_text("队长升级 Lv.%d!" % hero_level, hero.position + Vector2(0, -34), Color(1.0, 0.92, 0.38))
			SfxManager.play_sfx("celebrate", 0.05, -2.0)
			show_alert("边境队长「%s」晋升至 Lv.%d！生命、攻击与移速全面提升！" % [GameData.HERO_NAME, hero_level], Color(1.0, 0.92, 0.42), 5.0)
	if garrison_gain > 0 and garrison_level < GameData.GARRISON_MAX_LEVEL:
		garrison_xp += garrison_gain
		var g_leveled := false
		while garrison_level < GameData.GARRISON_MAX_LEVEL:
			var gneed := GameData.get_garrison_xp_needed(garrison_level)
			if gneed <= 0 or garrison_xp < gneed:
				break
			garrison_xp -= gneed
			garrison_level += 1
			g_leveled = true
		if garrison_level >= GameData.GARRISON_MAX_LEVEL:
			garrison_xp = 0
		if g_leveled:
			for g in guards:
				if is_instance_valid(g) and not g.is_queued_for_deletion():
					g.refresh_progression_stats(false)
			_spawn_floating_text("驻军晋升 Lv.%d!" % garrison_level, pos + Vector2(0, -38), Color(0.55, 0.92, 1.0))
			show_alert("全体边境驻军卫兵晋升至 Lv.%d！生命、攻击与移速提升！" % garrison_level, Color(0.58, 0.92, 1.0), 4.5)


func can_forge_upgrade(track: String) -> Dictionary:
	if not has_building_type("blacksmith"):
		return {"ok": false, "reason": "需建铁匠铺"}
	var next_def: Dictionary = {}
	if track == "hero_weapon":
		if hero_weapon_tier >= GameData.HERO_WEAPONS.size() - 1:
			return {"ok": false, "reason": "已满级"}
		next_def = GameData.get_hero_weapon_def(hero_weapon_tier + 1)
	elif track == "hero_armor":
		if hero_armor_tier >= GameData.HERO_ARMORS.size() - 1:
			return {"ok": false, "reason": "已满级"}
		next_def = GameData.get_hero_armor_def(hero_armor_tier + 1)
	elif track == "guard_gear":
		if guard_gear_tier >= GameData.GUARD_GEAR_TIERS.size() - 1:
			return {"ok": false, "reason": "已满级"}
		next_def = GameData.get_guard_gear_def(guard_gear_tier + 1)
	else:
		return {"ok": false, "reason": "无效项目"}
	var cost: Dictionary = next_def.get("cost", {})
	if not has_enough_resources(cost):
		return {"ok": false, "reason": "资源不足"}
	return {"ok": true, "reason": ""}


func forge_upgrade(track: String) -> bool:
	var chk := can_forge_upgrade(track)
	if not bool(chk["ok"]):
		show_alert("无法锻造：%s" % str(chk["reason"]), Color(1.0, 0.55, 0.35), 2.5)
		return false
	var next_def: Dictionary = {}
	if track == "hero_weapon":
		next_def = GameData.get_hero_weapon_def(hero_weapon_tier + 1)
		if not _consume_resources(next_def["cost"]):
			return false
		hero_weapon_tier += 1
		if hero != null and is_instance_valid(hero):
			hero.refresh_stats(false)
			_spawn_blast_fx(hero.position, 64.0, Color(0.60, 0.94, 1.0, 0.85), 0.38)
		show_alert("铁匠铺锻造完成！队长「%s」装备【%s】！" % [GameData.HERO_NAME, str(next_def["name"])], Color(0.65, 0.96, 1.0), 5.0)
	elif track == "hero_armor":
		next_def = GameData.get_hero_armor_def(hero_armor_tier + 1)
		if not _consume_resources(next_def["cost"]):
			return false
		hero_armor_tier += 1
		if hero != null and is_instance_valid(hero):
			hero.refresh_stats(false)
			_spawn_blast_fx(hero.position, 64.0, Color(0.58, 0.98, 0.68, 0.85), 0.38)
		show_alert("铁匠铺锻造完成！队长「%s」换装【%s】！" % [GameData.HERO_NAME, str(next_def["name"])], Color(0.58, 0.98, 0.68), 5.0)
	elif track == "guard_gear":
		next_def = GameData.get_guard_gear_def(guard_gear_tier + 1)
		if not _consume_resources(next_def["cost"]):
			return false
		guard_gear_tier += 1
		for g in guards:
			if is_instance_valid(g) and not g.is_queued_for_deletion():
				g.refresh_progression_stats(false)
				_spawn_blast_fx(g.position, 44.0, Color(1.0, 0.90, 0.45, 0.80), 0.32)
		show_alert("铁匠铺军备升级！全体兵营卫兵换装【%s】！" % str(next_def["name"]), Color(1.0, 0.92, 0.48), 5.0)
	SfxManager.play_sfx("celebrate", 0.04, -2.0)
	_refresh_hud()
	_save_checkpoint()
	return true


func cast_hero_whirlwind() -> bool:
	if hero == null or not is_instance_valid(hero) or hero.is_downed:
		show_alert("队长「%s」正在营地休整，暂无法释放战技！" % GameData.HERO_NAME, Color(1.0, 0.55, 0.35), 2.5)
		return false
	if hero_whirlwind_cd > 0.05:
		show_alert("【旋风斩】冷却中（剩余 %.1f 秒）" % hero_whirlwind_cd, Color(0.95, 0.78, 0.42), 2.0)
		return false
	var ab: Dictionary = GameData.HERO_ABILITIES["whirlwind"]
	hero_whirlwind_cd = float(ab["cooldown"])
	var rad: float = float(ab["radius"])
	var stun_dur: float = float(ab["stun_duration"])
	var st := get_hero_stats()
	var dmg := float(st["attack_damage"]) * 2.8 + float(hero_level) * 12.0
	if hero_warcry_timer > 0.0:
		dmg *= 1.35

	hero.trigger_whirlwind_visual()
	_spawn_blast_fx(hero.position, rad, Color(0.55, 0.96, 1.0, 0.90), 0.42)
	var hit_cnt := 0
	for e in enemies.duplicate():
		if is_instance_valid(e) and not e.is_queued_for_deletion():
			var diff: Vector2 = e.position - hero.position
			var dist := diff.length()
			if dist <= rad:
				hit_cnt += 1
				var kb := (diff.normalized() if dist > 1.0 else Vector2.RIGHT) * 48.0
				if e.has_method("apply_stun"):
					e.apply_stun(stun_dur, kb)
				if e.has_method("take_damage"):
					e.take_damage(dmg, "pierce", 1.0)
	SfxManager.play_sfx("build", 0.14, 1.0)
	_spawn_floating_text("旋风斩! (%d敌)" % hit_cnt if hit_cnt > 0 else "旋风斩!", hero.position + Vector2(0, -36), Color(0.58, 0.96, 1.0))
	_refresh_hud()
	return true


func cast_hero_warcry() -> bool:
	if hero == null or not is_instance_valid(hero) or hero.is_downed:
		show_alert("队长「%s」正在营地休整，暂无法释放战技！" % GameData.HERO_NAME, Color(1.0, 0.55, 0.35), 2.5)
		return false
	if hero_warcry_cd > 0.05:
		show_alert("【战吼鼓舞】冷却中（剩余 %.1f 秒）" % hero_warcry_cd, Color(0.95, 0.78, 0.42), 2.0)
		return false
	var ab: Dictionary = GameData.HERO_ABILITIES["warcry"]
	hero_warcry_cd = float(ab["cooldown"])
	hero_warcry_timer = float(ab["duration"])
	var heal_amt: float = float(hero.max_hp) * float(ab["heal_ratio"])
	hero.heal(heal_amt)
	for g in guards:
		if is_instance_valid(g) and not g.is_queued_for_deletion():
			g.heal(float(g.max_hp) * 0.25)
			_spawn_blast_fx(g.position, 36.0, Color(1.0, 0.88, 0.32, 0.78), 0.35)
	_spawn_blast_fx(hero.position, 190.0, Color(1.0, 0.86, 0.28, 0.88), 0.48)
	SfxManager.play_sfx("celebrate", 0.06, -1.0)
	_spawn_floating_text("战吼鼓舞! +35%战力", hero.position + Vector2(0, -36), Color(1.0, 0.92, 0.36))
	show_alert("队长「%s」吹响战吼号角！10 秒内英雄、全体卫兵与防御塔攻速及伤害 +35%%！" % GameData.HERO_NAME, Color(1.0, 0.92, 0.42), 4.0)
	_refresh_hud()
	return true


func focus_camera_on_hero() -> void:
	if hero != null and is_instance_valid(hero) and not hero.is_downed:
		camera.position = hero.position
	else:
		camera.position = get_town_center_pos()


func _toggle_hero_garrison_modal() -> void:
	if hero_garrison_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if hero_garrison_modal.is_open():
		hero_garrison_modal.close()
	else:
		if tech_tree_modal != null and tech_tree_modal.is_open():
			tech_tree_modal.close()
		if caravan_market_modal != null and caravan_market_modal.is_open():
			caravan_market_modal.close()
		if noble_rank_modal != null and noble_rank_modal.is_open():
			noble_rank_modal.close()
		if event_inbox_modal != null and event_inbox_modal.is_open():
			event_inbox_modal.close()
		expedition_modal.visible = false
		hero_garrison_modal.open()


func _tick_hero_and_abilities(dt: float) -> void:
	if hero_whirlwind_cd > 0.0:
		hero_whirlwind_cd = maxf(0.0, hero_whirlwind_cd - dt)
	if hero_warcry_cd > 0.0:
		hero_warcry_cd = maxf(0.0, hero_warcry_cd - dt)
	if hero_warcry_timer > 0.0:
		hero_warcry_timer = maxf(0.0, hero_warcry_timer - dt)
	if hero_respawn_timer > 0.0:
		hero_respawn_timer = maxf(0.0, hero_respawn_timer - dt)
		if hero_respawn_timer <= 0.0:
			var rpos := get_nearest_building_pos("barracks", get_town_center_pos()) if has_building_type("barracks") else get_town_center_pos()
			_spawn_hero(rpos)
			_spawn_blast_fx(rpos, 64.0, Color(1.0, 0.92, 0.42, 0.85), 0.42)
			show_alert("边境队长「%s」已康复重返防线！" % GameData.HERO_NAME, Color(0.62, 0.98, 0.72), 4.0)


func _spawn_guard(barracks_id: int, barracks_pos: Vector2, barracks_level: int) -> Node2D:
	var g: Node2D = GUARD_SCENE.instantiate()
	entities_root.add_child(g)
	g.setup(self, barracks_id, barracks_pos, barracks_level)
	guards.append(g)
	return g


func _count_guards_for_barracks(barracks_id: int) -> int:
	var cnt := 0
	for g in guards:
		if is_instance_valid(g) and not g.is_queued_for_deletion() and int(g.home_building_id) == barracks_id:
			cnt += 1
	return cnt


func on_guard_fallen(g: Node2D) -> void:
	guards.erase(g)
	_spawn_floating_text("卫兵阵亡!", g.position + Vector2(0, -24), Color(1.0, 0.45, 0.35))


func _get_res_visual_meta(rtype: String) -> Array:
	match rtype:
		"wood": return ["res://assets/sprites/tree_oak.png", 56.0]
		"stone": return ["res://assets/sprites/rock_ore.png", 42.0]
		"ore": return ["res://assets/sprites/node_iron_ore.png", 44.0]
		"gold_ore": return ["res://assets/sprites/node_gold_ore.png", 44.0]
		"crystal": return ["res://assets/sprites/node_crystal.png", 48.0]
		"berry": return ["res://assets/sprites/node_berry.png", 38.0]
	return ["res://assets/sprites/tree_oak.png", 54.0]


func _build_resource_atlas() -> void:
	if _res_atlas_tex != null:
		return
	var types: Array[String] = ["wood", "stone", "ore", "gold_ore", "crystal", "berry"]
	var imgs: Dictionary = {}
	var pad := 4
	var total_w := pad
	var max_h := 0
	for rt in types:
		var meta := _get_res_visual_meta(rt)
		var tex: Texture2D = _get_cached_tex(_res_tex_cache, str(meta[0]))
		if tex == null:
			continue
		var im := tex.get_image()
		if im == null:
			continue
		if im.is_compressed():
			im.decompress()
		if im.get_format() != Image.FORMAT_RGBA8:
			im.convert(Image.FORMAT_RGBA8)
		imgs[rt] = im
		total_w += im.get_width() + pad
		max_h = maxi(max_h, im.get_height())
	if imgs.is_empty() or max_h <= 0:
		return
	var atlas_img := Image.create(total_w, max_h + pad * 2, false, Image.FORMAT_RGBA8)
	atlas_img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var rects: Dictionary = {}
	var cursor_x := pad
	for rt in types:
		if not imgs.has(rt):
			continue
		var im: Image = imgs[rt]
		var w := im.get_width()
		var h := im.get_height()
		atlas_img.blit_rect(im, Rect2i(0, 0, w, h), Vector2i(cursor_x, pad))
		rects[rt] = Rect2(cursor_x, pad, w, h)
		cursor_x += w + pad
	_res_atlas_tex = ImageTexture.create_from_image(atlas_img)
	for rt in rects.keys():
		var at := AtlasTexture.new()
		at.atlas = _res_atlas_tex
		at.region = rects[rt]
		_res_atlas_regions[rt] = at


func _mount_resource_node_visual(rn: Dictionary) -> void:
	if rn.get("node") != null and is_instance_valid(rn["node"]):
		return
	if _res_atlas_tex == null:
		_build_resource_atlas()

	var rtype := str(rn["type"])
	var meta := _get_res_visual_meta(rtype)
	var tex: Texture2D = _res_atlas_regions.get(rtype, _get_cached_tex(_res_tex_cache, str(meta[0])))
	var target_h: float = float(meta[1])
	var spr := Sprite2D.new()
	spr.position = rn["world_pos"]
	spr.texture = tex
	if tex != null:
		var s := target_h / maxf(1.0, float(tex.get_height()))
		spr.scale = Vector2(s, s)
		spr.offset = Vector2(0, -tex.get_height() * 0.20)
	entities_root.add_child(spr)

	rn["node"] = spr
	rn["sprite"] = spr
	rn["prio_label"] = null
	if bool(rn.get("priority", false)):
		_set_resource_priority_visual(rn, true)


func _unmount_resource_node_visual(rn: Dictionary) -> void:
	var n: Variant = rn.get("node")
	if n != null and is_instance_valid(n):
		(n as Node).queue_free()
	rn["node"] = null
	rn["sprite"] = null
	rn["prio_label"] = null


func _set_resource_priority_visual(rn: Dictionary, is_prio: bool) -> void:
	var lbl: Variant = rn.get("prio_label")
	if not is_prio:
		if lbl != null and is_instance_valid(lbl):
			(lbl as Label).visible = false
		return
	var root: Variant = rn.get("node")
	if root == null or not is_instance_valid(root):
		return
	if lbl == null or not is_instance_valid(lbl):
		var spr_root := root as Node2D
		var inv_x := 1.0 / maxf(0.05, spr_root.scale.x)
		var inv_y := 1.0 / maxf(0.05, spr_root.scale.y)
		var prio_label := Label.new()
		prio_label.text = "★优先"
		prio_label.position = Vector2(-22.0 * inv_x, -46.0 * inv_y)
		prio_label.scale = Vector2(inv_x, inv_y)
		prio_label.add_theme_font_size_override("font_size", 12)
		prio_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.3))
		prio_label.add_theme_constant_override("outline_size", 3)
		prio_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		prio_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		spr_root.add_child(prio_label)
		rn["prio_label"] = prio_label
		lbl = prio_label
	(lbl as Label).visible = true


func _sync_visible_resource_chunks(force: bool = false) -> void:
	if camera == null:
		return
	var ts := float(GameData.TILE_SIZE)
	var cs := float(GameData.CHUNK_SIZE)
	var chunk_px := ts * cs
	var vp_size := get_viewport_rect().size
	var half_w := (vp_size.x * 0.5) / maxf(0.25, camera.zoom.x)
	var half_h := (vp_size.y * 0.5) / maxf(0.25, camera.zoom.y)
	var cam_pos := camera.position

	var pad_px := 96.0
	var min_cx := int(floor((cam_pos.x - half_w - pad_px) / chunk_px))
	var max_cx := int(floor((cam_pos.x + half_w + pad_px) / chunk_px))
	var min_cy := int(floor((cam_pos.y - half_h - pad_px) / chunk_px))
	var max_cy := int(floor((cam_pos.y + half_h + pad_px) / chunk_px))
	var vis_rect := Rect2i(min_cx, min_cy, max_cx - min_cx + 1, max_cy - min_cy + 1)

	if not force and vis_rect == _last_vis_chunk_rect:
		return
	_last_vis_chunk_rect = vis_rect

	# Mount chunks inside visible rect + 1 margin
	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var cpos := Vector2i(cx, cy)
			if not chunk_resource_ids.has(cpos) and not chunk_landmark_ids.has(cpos):
				continue
			_active_res_chunks[cpos] = true
			if chunk_resource_ids.has(cpos):
				for rid in chunk_resource_ids[cpos]:
					if resource_nodes.has(rid):
						_mount_resource_node_visual(resource_nodes[rid])
			if chunk_landmark_ids.has(cpos):
				for lmid in chunk_landmark_ids[cpos]:
					if landmarks_by_id.has(lmid):
						var lm: Dictionary = landmarks_by_id[lmid]
						if is_cell_unlocked(lm["cell"]):
							_mount_landmark_visual(lm)
						else:
							_unmount_landmark_visual(lm)

	# Unmount chunks outside visible rect + 2 hysteresis margin
	var to_remove: Array[Vector2i] = []
	for cpos in _active_res_chunks.keys():
		var cp: Vector2i = cpos
		if cp.x < min_cx - 1 or cp.x > max_cx + 1 or cp.y < min_cy - 1 or cp.y > max_cy + 1:
			to_remove.append(cp)
	for cp in to_remove:
		_active_res_chunks.erase(cp)
		if chunk_resource_ids.has(cp):
			for rid in chunk_resource_ids[cp]:
				if resource_nodes.has(rid):
					_unmount_resource_node_visual(resource_nodes[rid])
		if chunk_landmark_ids.has(cp):
			for lmid in chunk_landmark_ids[cp]:
				if landmarks_by_id.has(lmid):
					_unmount_landmark_visual(landmarks_by_id[lmid])
	if _settlement_ready:
		_sync_town_animals()


func _spawn_resource_node(rtype: String, cell: Vector2i, amount: int) -> int:
	if occupancy.has(cell) or landmark_cell_index.has(cell) or get_terrain_at(cell) == 1 or not surface_at(cell).is_empty():
		return -1

	var id := next_entity_id
	next_entity_id += 1
	var wpos := _cell_to_world(cell)
	var cpos := _cell_to_chunk(cell)

	occupancy[cell] = -id
	var rn: Dictionary = {
		"id": id,
		"type": rtype,
		"cell": cell,
		"chunk": cpos,
		"world_pos": wpos,
		"amount": amount,
		"max_amount": amount,
		"priority": false,
		"node": null,
		"sprite": null,
		"prio_label": null,
	}
	resource_nodes[id] = rn
	if not chunk_resource_ids.has(cpos):
		chunk_resource_ids[cpos] = []
	(chunk_resource_ids[cpos] as Array).append(id)
	if not _unlocked_res_dirty and is_cell_unlocked(cell):
		_unlocked_res_ids.append(id)
	if _active_res_chunks.has(cpos):
		_mount_resource_node_visual(rn)
	return id


func _spawn_building(btype: String, cell: Vector2i, free_placement: bool = false, init_level: int = 1, batch_mode: bool = false) -> int:
	var bdef: Dictionary = GameData.BUILDINGS.get(btype, {})
	if bdef.is_empty():
		return -1
	if not free_placement:
		if not can_place_building(btype, cell):
			return -1
		var cost: Dictionary = bdef.get("cost", {})
		for rkey in cost.keys():
			resources[rkey] = maxi(0, int(resources.get(rkey, 0)) - int(cost[rkey]))

	var id := next_entity_id
	next_entity_id += 1
	var wpos := _cell_to_world(cell)

	var root := Node2D.new()
	root.position = wpos
	entities_root.add_child(root)

	var spr := Sprite2D.new()
	var wall_vis: Node2D = null
	if btype == "wall":
		spr.visible = false
		wall_vis = Node2D.new()
		wall_vis.set_script(WALL_VISUAL_SCRIPT)
		root.add_child(wall_vis)
	else:
		BuildingVisuals.apply_sprite_to_node(spr, btype, init_level, _bld_tex_cache)
	root.add_child(spr)

	# Tiny crisp crop badge on farms so player sees planted specialty crop at a glance
	var crop_badge: Sprite2D = null
	var init_crop_id := GameData.get_default_crop_for_season(season_index)
	if btype == "farm":
		crop_badge = Sprite2D.new()
		var ctex: Texture2D = GameData.get_item_icon(init_crop_id)
		crop_badge.texture = ctex
		if ctex != null:
			var cs := 18.0 / maxf(1.0, float(ctex.get_height()))
			crop_badge.scale = Vector2(cs, cs)
		crop_badge.position = Vector2(-14, -14)
		crop_badge.z_index = 2
		root.add_child(crop_badge)

	if not free_placement:
		root.scale = Vector2(0.4, 1.35)
		var tw := create_tween()
		tw.tween_property(root, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		if not batch_mode:
			SfxManager.play_sfx("build")
			_spawn_floating_text("建造 " + str(bdef["name"]), wpos + Vector2(0, -28), Color(0.65, 1.0, 0.65))

	# Level badge
	var lv_label := Label.new()
	lv_label.text = ""
	lv_label.position = Vector2(12, -36)
	lv_label.add_theme_font_size_override("font_size", 11)
	lv_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.35))
	lv_label.add_theme_constant_override("outline_size", 3)
	lv_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	lv_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.add_child(lv_label)

	# Fire flame overlay
	var flame := Sprite2D.new()
	var ftex: Texture2D = _get_cached_tex(_bld_tex_cache, "res://assets/sprites/fire_flame.png")
	flame.texture = ftex
	if ftex != null:
		var fs := 44.0 / maxf(1.0, float(ftex.get_height()))
		flame.scale = Vector2(fs, fs)
	flame.position = Vector2(0, -14)
	flame.visible = false
	root.add_child(flame)

	# HP bar
	var hp_bg := ColorRect.new()
	hp_bg.color = Color(0.12, 0.08, 0.08, 0.85)
	hp_bg.size = Vector2(40, 5)
	hp_bg.position = Vector2(-20, -38)
	hp_bg.visible = false
	root.add_child(hp_bg)

	var hp_fill := ColorRect.new()
	hp_fill.color = Color(0.32, 0.9, 0.38, 1.0)
	hp_fill.size = Vector2(40, 5)
	hp_bg.add_child(hp_fill)

	occupancy[cell] = id
	var lv := clampi(init_level, 1, 3)
	var hp_tech_mult := 1.30 if has_tech("tech_masonry") else 1.0
	var max_hp := float(bdef.get("max_hp", 100)) * (1.0 + float(lv - 1) * 0.55) * hp_tech_mult
	buildings[id] = {
		"id": id,
		"type": btype,
		"level": lv,
		"cell": cell,
		"world_pos": wpos,
		"hp": max_hp,
		"max_hp": max_hp,
		"on_fire": false,
		"prod_timer": 0.0,
		"fire_timer": 0.0,
		"target_mode": 0, # 0=最近, 1=重甲/高血, 2=攻城/最快
		"crop_id": init_crop_id,
		"auto_crop": true,
		"is_irrigated": false,
		"status_note": "运转正常",
		"node": root,
		"sprite": spr,
		"crop_badge": crop_badge,
		"wall_visual": wall_vis,
		"lv_label": lv_label,
		"flame": flame,
		"hp_bg": hp_bg,
		"hp_fill": hp_fill,
	}
	if lv > 1:
		lv_label.text = "Lv.%d" % lv
	_index_building_add(id, btype)
	if btype == "wall" and not batch_mode:
		_refresh_wall_connections_around(cell)

	# Special building effects
	if btype == "beacon":
		var rad := float(bdef.get("radius", 320.0)) + float(lv - 1) * 110.0
		territory_zones.append({"pos": wpos, "radius": rad, "bid": id})
		_mark_territory_dirty()
		_ensure_chunks_around(wpos, 2, 2)
		if not free_placement:
			show_alert("拓荒界碑已激活！领地向无尽荒野大幅扩张，新金矿与遗迹已显现！", Color(0.3, 0.92, 0.85), 4.5)
	elif btype == "sprinkler" and not free_placement:
		show_alert("自动洒水器启动！范围内麦田与果园自动灌溉，生长速度与产量 +35%% 并抗旱！", Color(0.45, 0.92, 1.0), 4.8)
	elif btype == "notice_board" and not free_placement:
		show_alert("镇民告示牌落成！点击告示牌或右侧【镇民委托】即可查看并交付镇民请求！", Color(1.0, 0.90, 0.48), 4.5)
	elif btype == "farm" and not free_placement:
		var cname := GameData.get_item_name(init_crop_id)
		show_alert("麦田开垦完成！已自动播下本季良种【%s】，点击麦田可随时切换作物！" % cname, Color(0.65, 0.98, 0.68), 4.5)
	elif btype == "workshop":
		for _c in range(lv):
			_spawn_pushcart(wpos)
		if not free_placement:
			show_alert("自动工坊已运转！自动推车开始巡回搬运物资！", Color(0.95, 0.8, 0.35), 4.5)
	elif btype == "barracks":
		for _g in range(lv):
			_spawn_guard(id, wpos, lv)
		if not free_placement:
			show_alert("边境兵营落成！武装卫兵已出列巡逻，优先拦截攻城爆破兵！", Color(0.45, 0.85, 1.0), 4.5)
	elif btype == "academy" and not free_placement:
		show_alert("研究院落成！点击研究院或顶部【科技树】按钮（快捷键 T）开启科技研发！", Color(0.62, 0.94, 1.0), 5.5)
	elif btype == "radiant_tower" and not free_placement:
		show_alert("圣光哨塔建成！双目标穿透圣光束将无情净化来犯兽潮！", Color(1.0, 0.92, 0.42), 5.0)
	elif btype == "market" and not free_placement:
		show_alert("边境集市开张！持续收取商队金币，点击即可进行金币贸易！", Color(1.0, 0.85, 0.42), 4.5)
	elif btype == "windmill" and not free_placement:
		show_alert("风车磨坊转动！自动将小麦磨成面粉，并使周边麦田增产 +25%！", Color(1.0, 0.92, 0.58), 4.5)
	elif btype == "blacksmith" and not free_placement:
		show_alert("铁匠铺开炉！锻造精良武器，大幅增强全镇采集、防御塔与卫兵战力！", Color(0.85, 0.92, 1.0), 4.5)
	elif btype == "frost_tower" and not free_placement:
		show_alert("冰霜塔就绪！范围寒霜大幅减速敌群，配合迫击炮塔威力倍增！", Color(0.45, 0.92, 1.0), 4.5)
	elif btype == "repair_pylon" and not free_placement:
		show_alert("修理站上线！战时自动发射翡翠光束修复周边石墙与防御塔！", Color(0.35, 1.0, 0.65), 4.5)
	elif btype == "smelter" and not free_placement:
		show_alert("炼铁炉点火！自动将【铁矿+木材】熔炼为精铁锭！", Color(1.0, 0.72, 0.35), 4.5)
	elif btype == "bakery" and not free_placement:
		show_alert("面包房飘香！将【面粉+水源】烘焙为高营养精制面包！", Color(1.0, 0.84, 0.48), 4.5)
	elif btype == "clinic" and not free_placement:
		show_alert("草药医馆落成！受伤或生病的村民将自动前往救治！", Color(0.45, 0.96, 0.65), 4.5)
	elif btype == "sheep_farm" and not free_placement:
		show_alert("牧羊场开牧！持续产出【羊毛】，搭配织布坊与裁缝铺可缝制御寒衣物！", Color(0.95, 0.95, 0.88), 4.5)
	elif btype == "weaving_mill" and not free_placement:
		show_alert("织布坊织机运转！自动将【羊毛】织成【布匹】供应裁缝铺！", Color(0.75, 0.90, 1.0), 4.5)
	elif btype == "tailor" and not free_placement:
		show_alert("裁缝铺开张！缝制【御寒衣物】满足镇民衣物需求，大幅降低严冬冻伤！", Color(1.0, 0.76, 0.72), 4.8)
	elif btype == "orchard" and not free_placement:
		show_alert("果园栽种完成！葡萄与浆果产出【鲜果】，可送往酿酒坊酿制美酒！", Color(0.88, 0.68, 1.0), 4.5)
	elif btype == "brewery" and not free_placement:
		show_alert("酿酒坊开酿！将【鲜果+水源】酿造成【麦酒】，为酒馆提供高额娱乐与金币！", Color(1.0, 0.84, 0.44), 4.8)
	elif btype == "church" and not free_placement:
		show_alert("圣钟教堂落成！悠扬钟声满足镇民【祈祷/信仰】需求，全镇幸福度稳步攀升！", Color(1.0, 0.95, 0.68), 5.0)

	if btype == "house" and _settlement_ready:
		_ensure_cat_near_house(id, cell)

	if not batch_mode:
		_recalc_caps()
		_check_milestones()
		_refresh_hud()
	return id


func _spawn_pushcart(workshop_pos: Vector2) -> void:
	var cart: Node2D = PUSHCART_SCENE.instantiate()
	entities_root.add_child(cart)
	cart.setup(self, workshop_pos)
	pushcarts.append(cart)


func _recalc_caps() -> void:
	var rank_def: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
	var cap := 250 + int(rank_def.get("storage_bonus", 0))
	var wh_mult := 1.40 if has_tech("tech_automation") else 1.0
	for bid in get_buildings_of_type("warehouse"):
		if buildings.has(bid):
			cap += int(round(150.0 * float(int(buildings[bid].get("level", 1))) * wh_mult))
	resource_cap = cap


func get_pop_cap() -> int:
	var rank_def: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
	var cap := 4 + int(rank_def.get("pop_cap_bonus", 0))
	var house_bonus := 1 if has_tech("tech_frontier_prosperity") else 0
	for bid in get_buildings_of_type("house"):
		if buildings.has(bid):
			cap += 2 * int(buildings[bid].get("level", 1)) + house_bonus
	return cap


func is_cell_unlocked(cell: Vector2i) -> bool:
	var wpos := _cell_to_world(cell)
	for z in territory_zones:
		var r := float(z["radius"])
		if wpos.distance_squared_to(z["pos"]) <= r * r:
			return true
	return false


func has_enough_resources(cost: Dictionary) -> bool:
	for k in cost.keys():
		if int(resources.get(k, 0)) < int(cost[k]):
			return false
	return true


func _consume_resources(cost: Dictionary) -> bool:
	if not has_enough_resources(cost):
		return false
	for k in cost.keys():
		resources[k] = maxi(0, int(resources.get(k, 0)) - int(cost[k]))
	return true


func can_place_building_terrain_only(btype: String, cell: Vector2i) -> bool:
	if not is_building_unlocked(btype):
		return false
	if not is_cell_unlocked(cell):
		return false
	if get_terrain_at(cell) == 1:
		return false
	if occupancy.has(cell) or landmark_cell_index.has(cell):
		return false
	if not surface_at(cell).is_empty():
		return false
	return GameData.BUILDINGS.has(btype)


func can_place_building(btype: String, cell: Vector2i) -> bool:
	if not can_place_building_terrain_only(btype, cell):
		return false
	var bdef: Dictionary = GameData.BUILDINGS.get(btype, {})
	return has_enough_resources(bdef.get("cost", {}))


func is_wall_at(cell: Vector2i) -> bool:
	var occ: int = int(occupancy.get(cell, 0))
	if occ > 0 and buildings.has(occ):
		return str(buildings[occ]["type"]) == "wall"
	return false


func _get_wall_mask(cell: Vector2i) -> int:
	var m: int = 0
	if is_wall_at(cell + Vector2i(0, -1)):
		m |= 1
	if is_wall_at(cell + Vector2i(1, 0)):
		m |= 2
	if is_wall_at(cell + Vector2i(0, 1)):
		m |= 4
	if is_wall_at(cell + Vector2i(-1, 0)):
		m |= 8
	return m


func _refresh_wall_visual_at(cell: Vector2i) -> void:
	var occ: int = int(occupancy.get(cell, 0))
	if occ <= 0 or not buildings.has(occ):
		return
	var b: Dictionary = buildings[occ]
	if str(b["type"]) != "wall":
		return
	var wvis: Variant = b.get("wall_visual", null)
	if wvis != null and is_instance_valid(wvis) and wvis.has_method("update_wall"):
		wvis.update_wall(_get_wall_mask(cell), int(b.get("level", 1)))


func _refresh_wall_connections_around(cell: Vector2i) -> void:
	_refresh_wall_visual_at(cell)
	_refresh_wall_visual_at(cell + Vector2i(0, -1))
	_refresh_wall_visual_at(cell + Vector2i(1, 0))
	_refresh_wall_visual_at(cell + Vector2i(0, 1))
	_refresh_wall_visual_at(cell + Vector2i(-1, 0))


func _refresh_all_wall_connections() -> void:
	for b in buildings.values():
		if str(b["type"]) == "wall":
			_refresh_wall_visual_at(b["cell"])


func _compute_wall_drag_cells(start_cell: Vector2i, end_cell: Vector2i, horiz_first: bool) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var max_len: int = 40
	if start_cell == end_cell:
		out.append(start_cell)
		return out
	var dx := end_cell.x - start_cell.x
	var dy := end_cell.y - start_cell.y
	var sx := 1 if dx >= 0 else -1
	var sy := 1 if dy >= 0 else -1
	if horiz_first:
		var x := start_cell.x
		while true:
			out.append(Vector2i(x, start_cell.y))
			if x == end_cell.x or out.size() >= max_len:
				break
			x += sx
		if dy != 0 and out.size() < max_len:
			var y := start_cell.y + sy
			while true:
				out.append(Vector2i(end_cell.x, y))
				if y == end_cell.y or out.size() >= max_len:
					break
				y += sy
	else:
		var y := start_cell.y
		while true:
			out.append(Vector2i(start_cell.x, y))
			if y == end_cell.y or out.size() >= max_len:
				break
			y += sy
		if dx != 0 and out.size() < max_len:
			var x := start_cell.x + sx
			while true:
				out.append(Vector2i(x, end_cell.y))
				if x == end_cell.x or out.size() >= max_len:
					break
				x += sx
	return out


func get_wall_batch_preview_info(cells: Array[Vector2i]) -> Dictionary:
	var unit_cost: Dictionary = GameData.BUILDINGS["wall"]["cost"]
	var running_cost: Dictionary = {}
	var statuses: Dictionary = {}
	var valid_cells: Array[Vector2i] = []
	var blocked_count: int = 0
	var short_count: int = 0
	var fog_blocked: bool = false

	for cell in cells:
		if not can_place_building_terrain_only("wall", cell):
			statuses[cell] = "blocked"
			blocked_count += 1
			if not is_cell_unlocked(cell):
				fog_blocked = true
			continue
		var can_afford_next := true
		for k in unit_cost.keys():
			var needed := int(running_cost.get(k, 0)) + int(unit_cost[k])
			if int(resources.get(k, 0)) < needed:
				can_afford_next = false
				break
		if can_afford_next:
			statuses[cell] = "valid"
			valid_cells.append(cell)
			for k in unit_cost.keys():
				running_cost[k] = int(running_cost.get(k, 0)) + int(unit_cost[k])
		else:
			statuses[cell] = "no_res"
			short_count += 1

	return {
		"statuses": statuses,
		"valid_cells": valid_cells,
		"total_cost": running_cost,
		"valid_count": valid_cells.size(),
		"blocked_count": blocked_count,
		"short_count": short_count,
		"fog_blocked": fog_blocked,
	}


func _cancel_wall_drag() -> void:
	is_dragging_wall = false
	wall_preview_cells.clear()
	if not selected_build_id.is_empty():
		_update_tooltip(selected_build_id)


func _update_wall_drag_tooltip() -> void:
	if not is_dragging_wall or wall_preview_cells.is_empty():
		return
	var info := get_wall_batch_preview_info(wall_preview_cells)
	var vcnt: int = int(info["valid_count"])
	var scnt: int = int(info["short_count"])
	var bcnt: int = int(info["blocked_count"])
	var total_cost: Dictionary = info["total_cost"]
	if tooltip_panel != null:
		tooltip_panel.visible = true
		tooltip_title.text = "批量建造石墙 · 预计建造 %d 段" % vcnt
		if vcnt > 0:
			var cost_str := _format_cost_full(total_cost)
			if scnt > 0:
				cost_str += "（另有 %d 段资源不足）" % scnt
			tooltip_cost.text = cost_str
			tooltip_cost.add_theme_color_override("font_color", Color(0.55, 1.0, 0.72) if scnt == 0 else Color(1.0, 0.76, 0.35))
		else:
			tooltip_cost.text = "当前选区无法建造（资源不足 %d · 不可建 %d）" % [scnt, bcnt]
			tooltip_cost.add_theme_color_override("font_color", Color(1.0, 0.45, 0.38))
		tooltip_desc.text = "松开鼠标左键即可一键建造所有绿色格，相邻石墙将自动连接；右键或 ESC 取消。"


func _commit_wall_batch(cells: Array[Vector2i]) -> void:
	if cells.is_empty():
		return
	var info := get_wall_batch_preview_info(cells)
	var valid_cells: Array = info["valid_cells"]
	if valid_cells.is_empty():
		SfxManager.play_sfx("click", 0.05, -2.0)
		if bool(info["fog_blocked"]):
			show_alert("该区域尚在边境迷雾中！建造【拓荒界碑】即可向无尽地图扩张领地。", Color(0.95, 0.65, 0.35), 3.0)
		else:
			show_alert("此处无法建造或资源不足！", Color(0.95, 0.4, 0.35), 2.5)
		return

	var placed_cells: Array[Vector2i] = []
	for c_raw in valid_cells:
		var cell: Vector2i = c_raw
		var bid := _spawn_building("wall", cell, false, 1, true)
		if bid != -1:
			placed_cells.append(cell)

	if placed_cells.is_empty():
		return

	for cell in placed_cells:
		_refresh_wall_connections_around(cell)

	SfxManager.play_sfx("build")
	var mid_cell: Vector2i = placed_cells[int(placed_cells.size() / 2)]
	var txt := "建造石墙" if placed_cells.size() == 1 else "批量建造 %d 段石墙" % placed_cells.size()
	_spawn_floating_text(txt, _cell_to_world(mid_cell) + Vector2(0, -28), Color(0.65, 1.0, 0.65))
	_recalc_caps()
	_check_milestones()
	_refresh_hud()
	_refresh_build_bar()


func add_resource(rtype: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void:
	if amount <= 0:
		return
	var cur: int = int(resources.get(rtype, 0))
	if rtype == "blueprint" or rtype == "gold":
		resources[rtype] = cur + amount
	else:
		resources[rtype] = mini(resource_cap, cur + amount)
	if world_pos != Vector2.ZERO:
		var col := Color(0.95, 0.85, 0.55)
		match rtype:
			"wood": col = Color(0.85, 0.68, 0.42)
			"stone": col = Color(0.78, 0.82, 0.88)
			"ore": col = Color(0.92, 0.64, 0.36)
			"iron": col = Color(0.76, 0.88, 1.0)
			"tools": col = Color(0.65, 0.92, 1.0)
			"food": col = Color(0.95, 0.72, 0.42)
			"flour": col = Color(0.98, 0.95, 0.86)
			"ration": col = Color(1.0, 0.84, 0.42)
			"water": col = Color(0.42, 0.85, 1.0)
			"gold": col = Color(1.0, 0.90, 0.25)
			"blueprint": col = Color(0.45, 1.0, 0.92)
			"wool": col = Color(0.96, 0.95, 0.90)
			"cloth": col = Color(0.68, 0.86, 1.0)
			"clothes": col = Color(1.0, 0.62, 0.58)
			"fruit": col = Color(0.86, 0.56, 1.0)
			"ale": col = Color(1.0, 0.80, 0.34)
		_spawn_floating_text("+%d %s" % [amount, GameData.get_resource_name(rtype)], world_pos + Vector2(0, -18), col)
	SfxManager.play_sfx("resource", 0.1, -5.0)


func adjust_morale(delta_val: float) -> void:
	morale = clampf(morale + delta_val, 0.0, 100.0)


func _spawn_floating_text(txt: String, wpos: Vector2, col: Color) -> void:
	var lbl := Label.new()
	lbl.text = txt
	lbl.position = wpos + Vector2(-28, 0)
	lbl.z_index = 4000
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", col)
	lbl.add_theme_constant_override("outline_size", 3)
	lbl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	lbl.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	fx_root.add_child(lbl)

	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(lbl, "position:y", lbl.position.y - 34.0, 1.1).set_ease(Tween.EASE_OUT)
	tw.tween_property(lbl, "modulate:a", 0.0, 1.1).set_delay(0.2)
	tw.chain().tween_callback(lbl.queue_free)


func _process(delta: float) -> void:
	if is_game_over:
		return

	_handle_camera_keyboard(delta)

	_chunk_check_timer += delta
	if _chunk_check_timer >= 0.18:
		_chunk_check_timer = 0.0
		_ensure_chunks_around(camera.position, 2, 2)
		_sync_visible_resource_chunks(false)
	_process_pending_chunks(2)

	if _alert_hide_timer > 0.0:
		_alert_hide_timer -= delta
		if _alert_hide_timer <= 0.0 and alert_panel != null:
			alert_panel.visible = false
	if _inbox_flash_timer > 0.0:
		_inbox_flash_timer = maxf(0.0, _inbox_flash_timer - delta)

	var sim_dt := delta * time_scale
	if sim_dt > 0.0:
		_tick_time_and_seasons(sim_dt)
		_tick_happiness(sim_dt)
		_tick_taxes(sim_dt)
		_tick_buildings(sim_dt)
		_tick_research(sim_dt)
		_tick_hero_and_abilities(sim_dt)
		_tick_projectiles(sim_dt)
		_tick_vfx(sim_dt)
		_tick_expedition(sim_dt)
		_tick_caravan(sim_dt)
		_tick_events(sim_dt)
		_tick_weather(sim_dt)
		_tick_town_animals(sim_dt)

	if caravan_active and caravan_node != null and is_instance_valid(caravan_node):
		caravan_node.position = caravan_world_pos + Vector2(0.0, sin(Time.get_ticks_msec() * 0.005) * 2.5)
		if caravan_label != null:
			caravan_label.text = "流浪商队 · 剩%ds" % int(ceil(maxf(0.0, caravan_timer)))

	_hud_refresh_timer += delta
	if _hud_refresh_timer >= 0.2:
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


func _handle_camera_keyboard(delta: float) -> void:
	var move := Vector2.ZERO
	if Input.is_action_pressed("cam_left"):
		move.x -= 1.0
	if Input.is_action_pressed("cam_right"):
		move.x += 1.0
	if Input.is_action_pressed("cam_up"):
		move.y -= 1.0
	if Input.is_action_pressed("cam_down"):
		move.y += 1.0
	if move != Vector2.ZERO:
		camera.position += move.normalized() * (480.0 / camera.zoom.x) * delta


func _unhandled_input(event: InputEvent) -> void:
	if is_game_over:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				if is_dragging_wall:
					_cancel_wall_drag()
				elif is_dragging_surface:
					_cancel_surface_drag()
				elif event_inbox_modal != null and event_inbox_modal.is_open():
					event_inbox_modal.close()
				elif landmark_modal != null and landmark_modal.is_open():
					landmark_modal.close()
				elif pet_modal != null and pet_modal.is_open():
					pet_modal.close()
				elif museum_modal != null and museum_modal.is_open():
					museum_modal.close()
				elif cave_modal != null and cave_modal.is_open():
					cave_modal.close()
				elif outpost_modal != null and outpost_modal.is_open():
					outpost_modal.close()
				elif noble_rank_modal != null and noble_rank_modal.is_open():
					noble_rank_modal.close()
				elif caravan_market_modal != null and caravan_market_modal.is_open():
					caravan_market_modal.close()
				elif pastoral_modal != null and pastoral_modal.is_open():
					pastoral_modal.close()
				elif hero_garrison_modal != null and hero_garrison_modal.is_open():
					hero_garrison_modal.close()
				elif tech_tree_modal != null and tech_tree_modal.is_open():
					tech_tree_modal.close()
				elif inventory_popover != null and inventory_popover.visible:
					inventory_popover.visible = false
				elif quick_menu_popover != null and quick_menu_popover.visible:
					quick_menu_popover.visible = false
				elif _build_drawer_open:
					_set_build_drawer_open(false)
				elif not selected_build_id.is_empty() or not selected_surface_id.is_empty() or demolish_mode:
					_clear_build_selection()
				elif selected_building_id != -1:
					_close_inspector()
				else:
					_toggle_pause_modal()
			KEY_B:
				SfxManager.play_sfx("click", 0.04, -3.0)
				_set_build_drawer_open(not _build_drawer_open)
			KEY_R:
				_toggle_noble_rank_modal()
			KEY_M:
				_open_caravan_market_modal()
			KEY_T:
				_toggle_tech_tree_modal()
			KEY_G:
				_toggle_hero_garrison_modal()
			KEY_V:
				_open_pastoral_modal(0)
			KEY_B:
				_open_pastoral_modal(1)
			KEY_Q:
				cast_hero_whirlwind()
			KEY_E:
				cast_hero_warcry()
			KEY_SPACE:
				_set_time_scale(0.0 if time_scale > 0.0 else 1.0)
			KEY_1: _set_time_scale(1.0)
			KEY_2: _set_time_scale(2.0)
			KEY_3: _set_time_scale(3.0)
			KEY_H:
				camera.position = get_town_center_pos()

	elif event is InputEventMouseMotion:
		var wpos := get_global_mouse_position()
		var prev_hc := hover_cell
		hover_cell = _world_to_cell(wpos)
		if hover_cell != prev_hc and (not selected_build_id.is_empty() or not selected_surface_id.is_empty()):
			var active_id: String = selected_build_id if not selected_build_id.is_empty() else selected_surface_id
			_update_tooltip(active_id)
			if world_renderer != null:
				world_renderer.queue_redraw()
		if is_dragging_surface:
			if hover_cell != surface_drag_end:
				surface_drag_end = hover_cell
				_refresh_surface_preview_cells()
				_update_surface_drag_tooltip()
		if is_dragging_wall:
			if hover_cell != wall_drag_end:
				if wall_drag_end == wall_drag_start:
					wall_drag_horiz_first = absi(hover_cell.x - wall_drag_start.x) >= absi(hover_cell.y - wall_drag_start.y)
				wall_drag_end = hover_cell
				wall_preview_cells = _compute_wall_drag_cells(wall_drag_start, wall_drag_end, wall_drag_horiz_first)
				_update_wall_drag_tooltip()
		if is_dragging_cam:
			var diff: Vector2 = (last_drag_pos - event.position) / camera.zoom.x
			camera.position += diff
			last_drag_pos = event.position

	elif event is InputEventMouseButton:
		if _is_any_blocking_modal_open() or Engine.get_process_frames() == _modal_closed_frame:
			is_dragging_cam = false
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			var z := clampf(camera.zoom.x * 1.12, 0.50, 1.65)
			camera.zoom = Vector2(z, z)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			var z := clampf(camera.zoom.x * 0.89, 0.50, 1.65)
			camera.zoom = Vector2(z, z)
		elif event.button_index == MOUSE_BUTTON_MIDDLE or event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				if event.button_index == MOUSE_BUTTON_RIGHT and is_dragging_wall:
					_cancel_wall_drag()
				elif event.button_index == MOUSE_BUTTON_RIGHT and is_dragging_surface:
					_cancel_surface_drag()
				elif event.button_index == MOUSE_BUTTON_RIGHT and (not selected_build_id.is_empty() or not selected_surface_id.is_empty() or demolish_mode):
					_clear_build_selection()
				else:
					is_dragging_cam = true
					last_drag_pos = event.position
			else:
				is_dragging_cam = false
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				var wpos := get_global_mouse_position()
				if selected_build_id == "wall" and not demolish_mode:
					var scell := _world_to_cell(wpos)
					is_dragging_wall = true
					wall_drag_start = scell
					wall_drag_end = scell
					wall_drag_horiz_first = true
					wall_preview_cells = [scell]
					_update_wall_drag_tooltip()
				elif not selected_surface_id.is_empty() and not demolish_mode:
					var scell := _world_to_cell(wpos)
					is_dragging_surface = true
					surface_drag_start = scell
					surface_drag_end = scell
					_refresh_surface_preview_cells()
					_update_surface_drag_tooltip()
				else:
					_handle_world_click(wpos)
			elif is_dragging_wall:
				var cells_to_build := wall_preview_cells.duplicate()
				is_dragging_wall = false
				wall_preview_cells.clear()
				_commit_wall_batch(cells_to_build)
				if not selected_build_id.is_empty():
					_update_tooltip(selected_build_id)
			elif is_dragging_surface:
				var s_start := surface_drag_start
				var s_end := surface_drag_end
				var s_id := selected_surface_id
				is_dragging_surface = false
				surface_preview_cells.clear()
				if not s_id.is_empty():
					var sres: Dictionary = place_surface_line(s_id, s_start, s_end)
					if not bool(sres.get("ok", false)):
						show_alert(str(sres.get("reason", "无法铺设地表")), Color(0.95, 0.45, 0.35), 2.8)
					_update_tooltip(s_id)

	elif event is InputEventScreenTouch:
		if _is_any_blocking_modal_open() or Engine.get_process_frames() == _modal_closed_frame:
			is_dragging_cam = false
			return
		if event.pressed:
			if selected_build_id == "wall" and not demolish_mode:
				var wpos: Vector2 = get_canvas_transform().affine_inverse() * event.position
				var scell := _world_to_cell(wpos)
				is_dragging_wall = true
				is_dragging_cam = false
				wall_drag_start = scell
				wall_drag_end = scell
				wall_drag_horiz_first = true
				wall_preview_cells = [scell]
				_update_wall_drag_tooltip()
			else:
				is_dragging_cam = true
				touch_drag_moved = false
				last_drag_pos = event.position
		else:
			if is_dragging_wall:
				var cells_to_build := wall_preview_cells.duplicate()
				is_dragging_wall = false
				wall_preview_cells.clear()
				_commit_wall_batch(cells_to_build)
				if not selected_build_id.is_empty():
					_update_tooltip(selected_build_id)
			else:
				is_dragging_cam = false
				if not touch_drag_moved:
					var wpos: Vector2 = get_canvas_transform().affine_inverse() * event.position
					_handle_world_click(wpos)

	elif event is InputEventScreenDrag:
		if is_dragging_wall:
			var wpos: Vector2 = get_canvas_transform().affine_inverse() * event.position
			var cur_cell := _world_to_cell(wpos)
			hover_cell = cur_cell
			if cur_cell != wall_drag_end:
				if wall_drag_end == wall_drag_start:
					wall_drag_horiz_first = absi(cur_cell.x - wall_drag_start.x) >= absi(cur_cell.y - wall_drag_start.y)
				wall_drag_end = cur_cell
				wall_preview_cells = _compute_wall_drag_cells(wall_drag_start, wall_drag_end, wall_drag_horiz_first)
				_update_wall_drag_tooltip()
		else:
			var diff: Vector2 = (last_drag_pos - event.position) / camera.zoom.x
			if diff.length() > 3.0:
				touch_drag_moved = true
			camera.position += diff
			last_drag_pos = event.position


func _handle_world_click(wpos: Vector2) -> void:
	if _is_any_blocking_modal_open() or Engine.get_process_frames() == _modal_closed_frame:
		return
	var cell := _world_to_cell(wpos)

	# 1. Demolish mode
	if demolish_mode:
		var occ: int = int(occupancy.get(cell, 0))
		if occ > 0 and buildings.has(occ):
			_demolish_building(occ)
		elif not surface_at(cell).is_empty():
			request_remove_surface_at(cell)
		elif landmark_cell_index.has(cell) and is_cell_unlocked(cell):
			show_alert("野外地标无法拆除。", Color(0.95, 0.65, 0.35), 2.5)
		return

	# 2. Build / surface placement mode
	if not selected_build_id.is_empty():
		if can_place_building(selected_build_id, cell):
			_spawn_building(selected_build_id, cell, false)
			if selected_build_id != "wall" and not Input.is_key_pressed(KEY_SHIFT):
				_clear_build_selection()
		else:
			SfxManager.play_sfx("click", 0.05, -2.0)
			if not is_cell_unlocked(cell):
				show_alert("该区域尚在边境迷雾中！建造【拓荒界碑】即可向无尽地图扩张领地。", Color(0.95, 0.65, 0.35), 3.0)
			elif landmark_cell_index.has(cell):
				show_alert("该格为野外地标，无法在此建造！", Color(0.95, 0.45, 0.35), 2.5)
			else:
				show_alert("此处无法建造或资源不足！", Color(0.95, 0.4, 0.35), 2.5)
		return
	if not selected_surface_id.is_empty():
		if landmark_cell_index.has(cell) and is_cell_unlocked(cell):
			SfxManager.play_sfx("click", 0.05, -2.0)
			show_alert("该格为野外地标，无法铺设地表！", Color(0.95, 0.45, 0.35), 2.5)
		return

	# 3. Direct interaction with Pet Cat (prioritized over nearby building), Caravan, Hero, Villager, building, or resource node
	for cnode in town_cats:
		if is_instance_valid(cnode) and not cnode.is_queued_for_deletion() and cnode.has_method("contains_world_point") and cnode.contains_world_point(wpos):
			_close_inspector()
			open_pet_modal()
			return

	if caravan_active and wpos.distance_to(caravan_world_pos) <= 46.0:
		_close_inspector()
		_open_caravan_market_modal(0)
		return

	if hero != null and is_instance_valid(hero) and hero.has_method("contains_world_point") and hero.contains_world_point(wpos):
		_close_inspector()
		_toggle_hero_garrison_modal()
		return

	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and v.has_method("contains_world_point") and v.contains_world_point(wpos):
			_close_inspector()
			_open_pastoral_modal(0, v)
			return

	var occ_id: int = int(occupancy.get(cell, 0))
	if occ_id > 0 and buildings.has(occ_id):
		var b: Dictionary = buildings[occ_id]
		if bool(b["on_fire"]):
			if int(resources["water"]) >= 5:
				resources["water"] -= 5
				extinguish_building(occ_id, false)
			else:
				show_alert("水源不足（需要 5 水源）！快建水井或通过集市换水！", Color(1.0, 0.45, 0.3), 3.0)
			return
		_select_building(occ_id)
		return

	elif occ_id < 0:
		_close_inspector()
		var rnode_id := -occ_id
		if resource_nodes.has(rnode_id):
			var rn: Dictionary = resource_nodes[rnode_id]
			rn["priority"] = not bool(rn["priority"])
			_set_resource_priority_visual(rn, bool(rn["priority"]))
			var h := harvest_resource_node(rnode_id, 2)
			if not h.is_empty():
				add_resource(str(h["type"]), int(h["amount"]), rn["world_pos"])
			SfxManager.play_sfx("chop" if (rn["type"] == "wood" or rn["type"] == "berry") else "mine")
			return
	else:
		_close_inspector()
		if landmark_cell_index.has(cell) and is_cell_unlocked(cell):
			open_landmark_modal(str(landmark_cell_index[cell]))
			return


func _select_building(bid: int) -> void:
	if selected_building_id != bid:
		_insp_assign_picker_open = false
		_pending_assign_rid = -1
	selected_building_id = bid
	SfxManager.play_sfx("click", 0.04, -3.0)
	_refresh_inspector()


func _close_inspector() -> void:
	selected_building_id = -1
	_insp_assign_picker_open = false
	_pending_assign_rid = -1
	if inspector_panel != null:
		inspector_panel.visible = false


func _upgrade_selected_building() -> void:
	if not buildings.has(selected_building_id):
		return
	var b: Dictionary = buildings[selected_building_id]
	var lv: int = int(b.get("level", 1))
	if lv >= 3:
		return
	var cost: Dictionary = GameData.get_upgrade_cost(str(b["type"]), lv)
	if not _consume_resources(cost):
		show_alert("升级资源不足！", Color(1.0, 0.45, 0.35), 2.5)
		return

	var new_lv := lv + 1
	b["level"] = new_lv
	var bdef: Dictionary = GameData.BUILDINGS[b["type"]]
	var hp_tech_mult := 1.30 if has_tech("tech_masonry") else 1.0
	b["max_hp"] = float(bdef.get("max_hp", 100)) * (1.0 + float(new_lv - 1) * 0.55) * hp_tech_mult
	b["hp"] = float(b["max_hp"])
	(b["lv_label"] as Label).text = "Lv.%d" % new_lv
	_update_building_hp_visual(b)
	if str(b["type"]) != "wall":
		BuildingVisuals.apply_sprite_to_node(b["sprite"] as Sprite2D, str(b["type"]), new_lv, _bld_tex_cache)

	# Upgrade special effects
	if b["type"] == "wall":
		_refresh_wall_visual_at(b["cell"])
	elif b["type"] == "beacon":
		for z in territory_zones:
			if int(z.get("bid", -999)) == selected_building_id:
				z["radius"] = float(bdef.get("radius", 320.0)) + float(new_lv - 1) * 110.0
		_mark_territory_dirty()
		_ensure_chunks_around(b["world_pos"], 3, 2)
	elif b["type"] == "sprinkler":
		_irrigation_dirty = true
	elif b["type"] == "workshop":
		_spawn_pushcart(b["world_pos"])
	elif b["type"] == "barracks":
		_spawn_guard(selected_building_id, b["world_pos"], new_lv)

	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	_spawn_floating_text("升级 Lv.%d!" % new_lv, (b["world_pos"] as Vector2) + Vector2(0, -32), Color(1.0, 0.92, 0.38))
	_recalc_caps()
	_refresh_hud()
	_refresh_inspector()


func _repair_selected_building() -> void:
	if not buildings.has(selected_building_id):
		return
	var b: Dictionary = buildings[selected_building_id]
	if float(b["hp"]) >= float(b["max_hp"]) * 0.99:
		return
	var cost := {"wood": 6, "stone": 4}
	if not _consume_resources(cost):
		show_alert("修缮需要 6 木材、4 石料！", Color(1.0, 0.45, 0.35), 2.5)
		return
	b["hp"] = float(b["max_hp"])
	_update_building_hp_visual(b)
	SfxManager.play_sfx("build", 0.08, -2.0)
	_spawn_floating_text("已修缮完好!", (b["world_pos"] as Vector2) + Vector2(0, -28), Color(0.5, 1.0, 0.65))
	_refresh_inspector()


func villager_repair_building(bid: int) -> bool:
	if not buildings.has(bid):
		return false
	var b: Dictionary = buildings[bid]
	if float(b["hp"]) >= float(b["max_hp"]) * 0.99:
		return false
	if int(resources.get("wood", 0)) < 2:
		return false
	resources["wood"] -= 2
	b["hp"] = minf(float(b["max_hp"]), float(b["hp"]) + 28.0)
	_update_building_hp_visual(b)
	_spawn_floating_text("+28 耐久", (b["world_pos"] as Vector2) + Vector2(0, -24), Color(0.65, 1.0, 0.65))
	return float(b["hp"]) < float(b["max_hp"]) * 0.99


func _demolish_building(bid: int) -> void:
	if not buildings.has(bid):
		return
	var b: Dictionary = buildings[bid]
	var was_wall := str(b["type"]) == "wall"
	var bdef: Dictionary = GameData.BUILDINGS[b["type"]]
	var cost: Dictionary = bdef.get("cost", {})
	for k in cost.keys():
		var refund := int(floor(float(cost[k]) * 0.5))
		if refund > 0:
			add_resource(k, refund, b["world_pos"])
	var cell: Vector2i = b["cell"]
	occupancy.erase(cell)
	if b["type"] == "beacon":
		for i in range(territory_zones.size() - 1, -1, -1):
			if int(territory_zones[i].get("bid", -999)) == bid:
				territory_zones.remove_at(i)
		_mark_territory_dirty()
	if is_instance_valid(b["node"]):
		(b["node"] as Node).queue_free()
	var btype_rm := str(b["type"])
	buildings.erase(bid)
	_index_building_remove(bid, btype_rm)
	_clear_assignment_for_building(cell, btype_rm)
	if bool(pet_state.get("exists", false)) and int(pet_state.get("home_bid", -1)) == bid:
		_redirect_pet_home_to_campfire()
	if was_wall:
		_refresh_wall_connections_around(cell)
	if selected_building_id == bid:
		_close_inspector()
	SfxManager.play_sfx("demolish")
	_recalc_caps()
	_refresh_hud()


func get_happiness_work_mult() -> float:
	# High happiness (>=75%) boosts work speed up to +30%; low happiness (<40%) reduces efficiency
	return clampf(0.55 + morale * 0.0075, 0.55, 1.30)


func get_happiness_tax_mult() -> float:
	# High happiness boosts tax revenue up to +35%; low happiness reduces tax collection
	return clampf(0.30 + morale * 0.0105, 0.30, 1.35)


func _tick_happiness(dt: float) -> void:
	var active_count := 0
	var sum_fw := 0.0
	var sum_cl := 0.0
	var sum_ent := 0.0
	var sum_faith := 0.0
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion():
			active_count += 1
			sum_fw += (float(v.hunger) + float(v.thirst)) * 0.5
			sum_cl += float(v.clothing_need)
			sum_ent += float(v.entertainment_need)
			sum_faith += float(v.faith_need)

	if active_count <= 0:
		return

	var avg_fw := sum_fw / float(active_count)
	var avg_cl := sum_cl / float(active_count)
	var avg_ent := sum_ent / float(active_count)
	var avg_faith := sum_faith / float(active_count)
	happiness_breakdown["food_water"] = avg_fw
	happiness_breakdown["clothing"] = avg_cl
	happiness_breakdown["entertainment"] = avg_ent
	happiness_breakdown["faith"] = avg_faith

	var target_hap := 0.34 * avg_fw + 0.24 * avg_cl + 0.21 * avg_ent + 0.21 * avg_faith
	if tax_rate_index == 0:
		target_hap += 7.0
	elif tax_rate_index == 2:
		target_hap -= 12.0
	if celebration_buff_timer > 0.0:
		target_hap += 12.0
	target_hap += get_average_house_neighborhood_score()
	target_hap = clampf(target_hap, 5.0, 100.0)
	morale = move_toward(morale, target_hap, dt * 3.0)


func _tick_taxes(dt: float) -> void:
	tax_timer += dt
	if tax_timer < 12.0:
		return
	tax_timer = 0.0
	var tax_cfg: Dictionary = GameData.TAX_RATES[clampi(tax_rate_index, 0, GameData.TAX_RATES.size() - 1)]
	var morale_delta: float = float(tax_cfg["morale_delta"])
	if morale_delta != 0.0:
		adjust_morale(morale_delta)

	# Unhappy villagers refuse to pay full tax; high happiness boosts tax income
	var morale_pay := get_happiness_tax_mult()
	var house_levels := 0
	for b in buildings.values():
		if b["type"] == "house":
			house_levels += int(b.get("level", 1))
	var base_gold := float(villagers.size()) * 1.4 + float(house_levels) * 2.5
	var tech_gold_mult := get_rank_tax_mult()
	if has_tech("tech_automation"):
		tech_gold_mult += 0.20
	if has_tech("tech_frontier_prosperity"):
		tech_gold_mult += 0.20
	var tax_gold := int(round(base_gold * float(tax_cfg["gold_mult"]) * morale_pay * tech_gold_mult))
	if tax_gold > 0:
		add_resource("gold", tax_gold, get_town_center_pos() + Vector2(0, -14))


func _tick_vfx(dt: float) -> void:
	var bi := active_repair_beams.size() - 1
	while bi >= 0:
		active_repair_beams[bi]["ttl"] = float(active_repair_beams[bi]["ttl"]) - dt
		if float(active_repair_beams[bi]["ttl"]) <= 0.0:
			active_repair_beams.remove_at(bi)
		bi -= 1

	var ri := active_radiant_beams.size() - 1
	while ri >= 0:
		active_radiant_beams[ri]["ttl"] = float(active_radiant_beams[ri]["ttl"]) - dt
		if float(active_radiant_beams[ri]["ttl"]) <= 0.0:
			active_radiant_beams.remove_at(ri)
		ri -= 1

	var fi := blast_effects.size() - 1
	while fi >= 0:
		blast_effects[fi]["ttl"] = float(blast_effects[fi]["ttl"]) - dt
		if float(blast_effects[fi]["ttl"]) <= 0.0:
			blast_effects.remove_at(fi)
		fi -= 1

	var hi := heart_particles.size() - 1
	while hi >= 0:
		var hp: Dictionary = heart_particles[hi]
		hp["ttl"] = float(hp["ttl"]) - dt
		var vel: Vector2 = hp["vel"]
		hp["pos"] = (hp["pos"] as Vector2) + vel * dt
		if float(hp["ttl"]) <= 0.0:
			heart_particles.remove_at(hi)
		hi -= 1


func _spawn_blast_fx(pos: Vector2, radius: float, col: Color, duration: float = 0.36) -> void:
	blast_effects.append({
		"pos": pos,
		"radius": radius,
		"col": col,
		"ttl": duration,
		"max_ttl": duration,
	})


func _spawn_heart_particles(pos: Vector2, count: int = 5, col: Color = Color(1.0, 0.42, 0.62, 1.0)) -> void:
	for i in range(count):
		var ox := randf_range(-16.0, 16.0)
		var oy := randf_range(-34.0, -18.0)
		var dur := randf_range(0.95, 1.45)
		heart_particles.append({
			"pos": pos + Vector2(ox, oy),
			"vel": Vector2(randf_range(-10.0, 10.0), randf_range(-28.0, -18.0)),
			"col": col,
			"size": randf_range(1.8, 2.5),
			"ttl": dur,
			"max_ttl": dur,
		})


func _tick_time_and_seasons(dt: float) -> void:
	if celebration_buff_timer > 0.0:
		celebration_buff_timer = maxf(0.0, celebration_buff_timer - dt)
	if drought_timer > 0.0:
		drought_timer = maxf(0.0, drought_timer - dt)
	if blizzard_timer > 0.0:
		blizzard_timer = maxf(0.0, blizzard_timer - dt)

	day_progress += dt / SECONDS_PER_DAY
	# Nighttime skirmish pressure (only after Wave 1 is cleared so early game stays fair)
	if day_progress > 0.72 and not _night_raid_checked:
		_night_raid_checked = true
		if wave_number >= 1 and total_days_survived >= 3 and enemies.is_empty() and active_spawn_queue.is_empty() and raid_warning_timer <= 0.0:
			var diff_r: float = float(GameData.get_difficulty_cfg()["raid_mult"])
			if next_wave_timer > 10.0 and next_wave_timer <= 28.0 and randf() < 0.30 * diff_r:
				next_wave_timer = minf(next_wave_timer, 10.0)
				pending_night_raid = true
				_prepare_upcoming_wave_preview()
				show_alert("夜幕降临，荒野传来嚎叫！第 %d 波夜袭即将提前逼近！" % (wave_number + 1), Color(0.75, 0.78, 1.0), 4.5)

	if day_progress >= 1.0:
		day_progress -= 1.0
		_night_raid_checked = false
		day_in_season += 1
		total_days_survived += 1
		_respawn_wild_resources(5)
		_on_new_day_pastoral()
		_refresh_market_prices(true)

		var season_changed: bool = day_in_season > DAYS_PER_SEASON
		if season_changed:
			day_in_season = 1
			season_index = (season_index + 1) % 4
			weather_fade_alpha = 0.05
			if season_index == 0:
				year += 1
				_check_milestones()
			_on_season_changed_crops()
			_refresh_market_prices(true)
			if not caravan_active and caravan_timer > 10.0:
				caravan_timer = 8.0
			var sdata: Dictionary = GameData.SEASONS[season_index]
			show_alert("季节更替：【%s · %s】— %s" % [sdata["name"], sdata["subtitle"], sdata["tip"]], Color(0.98, 0.84, 0.42), 6.5)
			if season_index == 3:
				blizzard_timer = 22.0
			_respawn_wild_resources(10)
			if enemies.is_empty() and active_spawn_queue.is_empty() and raid_warning_timer <= 0.0:
				_prepare_upcoming_wave_preview()
		elif day_in_season == 4 and enemies.is_empty() and active_spawn_queue.is_empty() and raid_warning_timer <= 0.0:
			_prepare_upcoming_wave_preview()

		var events_dirty: bool = _on_new_day_settled()
		if season_changed or events_dirty:
			_save_checkpoint()

	# Smooth day/night + seasonal tint
	var target_s_tint: Color = GameData.SEASONS[season_index]["tint"]
	_smooth_season_tint = _smooth_season_tint.lerp(target_s_tint, minf(1.0, dt * 1.8))
	var s_tint: Color = _smooth_season_tint
	var night_factor := 0.0
	if day_progress > 0.70:
		night_factor = sin(((day_progress - 0.70) / 0.30) * PI) * 0.42
	var final_tint := Color(
		s_tint.r * (1.0 - night_factor * 0.65),
		s_tint.g * (1.0 - night_factor * 0.55),
		s_tint.b * (1.0 - night_factor * 0.22),
		1.0
	)
	day_modulate.color = final_tint

	# Population growth when houses have room, food/water/morale are healthy
	if villagers.size() < get_pop_cap() and (int(resources["food"]) + int(resources["ration"]) * 2) >= 24 and int(resources["water"]) >= 16 and morale >= 65.0:
		villager_growth_timer += dt
		if villager_growth_timer >= 28.0:
			villager_growth_timer = 0.0
			var vname := GameData.VILLAGER_NAMES[(villagers.size() + villagers_lost) % GameData.VILLAGER_NAMES.size()]
			_spawn_villager(vname, get_town_center_pos() + Vector2(randf_range(-40, 40), randf_range(-40, 40)))
			show_alert("新伙伴【%s】慕名加入小镇！当前人口 %d/%d" % [vname, villagers.size(), get_pop_cap()], Color(0.45, 0.95, 0.62), 4.5)
			SfxManager.play_sfx("celebrate")


func _tick_buildings(dt: float) -> void:
	var season_crop: float = float(GameData.SEASONS[season_index]["crop_mult"])
	if drought_timer > 0.0:
		season_crop *= 0.65
	var morale_mult := get_happiness_work_mult()
	if celebration_buff_timer > 0.0:
		morale_mult += 0.25
	var rank_def: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
	var prod_speed_tech := 1.0 + float(rank_def.get("prod_mult", 0.0))
	if has_tech("tech_efficiency"):
		prod_speed_tech += 0.25
	if has_tech("tech_frontier_prosperity"):
		prod_speed_tech += 0.20
	var tower_dmg_mult := get_tower_damage_mult()
	var turret_range_mult := 1.18 if has_tech("tech_siege_artillery") else 1.0
	var has_masonry := has_tech("tech_masonry")
	var has_frost_spread := has_tech("tech_frost_spread")
	var has_irrigation := has_tech("tech_irrigation")
	var has_metallurgy := has_tech("tech_metallurgy")
	var market_gold_mult := 1.0 + float(rank_def.get("tax_mult", 0.0)) + (0.20 if has_tech("tech_automation") else 0.0) + (0.20 if has_tech("tech_frontier_prosperity") else 0.0)

	if _irrigation_dirty:
		_recompute_irrigation()
	if _jobs_dirty:
		_sync_villager_jobs()

	for bid in buildings.keys():
		if not buildings.has(bid):
			continue
		var b: Dictionary = buildings[bid]
		var btype: String = str(b["type"])
		var bdef: Dictionary = GameData.BUILDINGS[btype]
		var lv: int = int(b.get("level", 1))
		var lv_mult := 1.0 + float(lv - 1) * 0.55

		# Fire damage tick (can spread to adjacent buildings if ignored!)
		if bool(b["on_fire"]):
			var fl: Sprite2D = b["flame"]
			fl.visible = true
			fl.scale.y = (44.0 / maxf(1.0, float(fl.texture.get_height()))) * (0.92 + sin(Time.get_ticks_msec() * 0.025 + float(bid)) * 0.14)
			b["fire_timer"] = float(b["fire_timer"]) + dt
			if float(b["fire_timer"]) >= 1.1:
				b["fire_timer"] = 0.0
				damage_building(bid, 6.5)
				if randf() < 0.12:
					_try_spread_fire(b["world_pos"])
			continue

		# Passive masonry auto-repair on non-burning damaged buildings
		if has_masonry and float(b["hp"]) < float(b["max_hp"]):
			b["hp"] = minf(float(b["max_hp"]), float(b["hp"]) + 2.5 * dt)
			_update_building_hp_visual(b)

		# Blizzard mild structural wear on outer walls/buildings
		if blizzard_timer > 0.0 and randf() < 0.04 * dt:
			damage_building(bid, 2.5)
			if not buildings.has(bid):
				continue

		# Research Academy status note
		if btype == "academy":
			var spd := get_research_speed_mult()
			if not active_research.is_empty():
				var ardef: Dictionary = GameData.TECHNOLOGIES.get(str(active_research["id"]), {})
				var pct := clampf(float(active_research["elapsed"]) / maxf(1.0, float(active_research["duration"])) * 100.0, 0.0, 100.0)
				b["status_note"] = "研发中：%s (%.0f%% · %.2fx)" % [str(ardef.get("name", "")), pct, spd]
			else:
				b["status_note"] = "待机中 · 研发速度 %.2fx" % spd
			continue

		# Tactical RTS Turrets: Watchtower, Mortar (ballista), Frost Tower, Radiant Tower
		if btype == "watchtower" or btype == "ballista" or btype == "frost_tower" or btype == "radiant_tower":
			var warcry_spd := 1.35 if hero_warcry_timer > 0.0 else 1.0
			b["prod_timer"] = float(b["prod_timer"]) + dt * (1.0 + float(lv - 1) * 0.22) * warcry_spd
			var interval := float(bdef.get("fire_interval", 1.1))
			if float(b["prod_timer"]) >= interval:
				var rng_rad := (float(bdef.get("radius", 270.0)) + float(lv - 1) * 35.0) * turret_range_mult
				var tmode := int(b.get("target_mode", 0))
				var enemy := find_priority_enemy(b["world_pos"], rng_rad, tmode)
				if enemy != null:
					b["prod_timer"] = 0.0
					var dmg := float(bdef.get("damage", 18.0)) * (1.0 + float(lv - 1) * 0.45) * tower_dmg_mult
					if btype == "ballista":
						_fire_projectile(b["world_pos"] + Vector2(0, -28), enemy, dmg, "boulder", float(bdef.get("splash_radius", 86.0)))
					elif btype == "frost_tower":
						var frost_splash := float(bdef.get("splash_radius", 78.0)) * (1.35 if has_frost_spread else 1.0)
						_fire_projectile(b["world_pos"] + Vector2(0, -30), enemy, dmg, "frost", frost_splash)
					elif btype == "radiant_tower":
						_fire_radiant_beams(b["world_pos"] + Vector2(0, -34), rng_rad, tmode, dmg, 2)
					else:
						_fire_projectile(b["world_pos"] + Vector2(0, -24), enemy, dmg, "arrow", 0.0)
						if has_tech("tech_siege_artillery"):
							var second := _find_secondary_enemy(b["world_pos"], rng_rad, enemy)
							var volley_tgt := second if second != null else enemy
							_fire_projectile(b["world_pos"] + Vector2(6, -26), volley_tgt, dmg * 0.85, "arrow", 0.0)

		# Repair Pylon: auto-repairs up to (1 + lv) nearby damaged buildings with green beams!
		elif btype == "repair_pylon":
			b["prod_timer"] = float(b["prod_timer"]) + dt
			if float(b["prod_timer"]) >= 0.75:
				b["prod_timer"] = 0.0
				var rad := float(bdef.get("radius", 240.0)) + float(lv - 1) * 35.0
				var max_targets := 1 + lv
				var repaired := 0
				var heal_amt := 14.0 * lv_mult * (1.35 if has_masonry else 1.0)
				for obid in buildings.keys():
					if repaired >= max_targets:
						break
					var ob: Dictionary = buildings[obid]
					if float(ob["hp"]) < float(ob["max_hp"]) * 0.995:
						if (b["world_pos"] as Vector2).distance_to(ob["world_pos"]) <= rad:
							ob["hp"] = minf(float(ob["max_hp"]), float(ob["hp"]) + heal_amt)
							_update_building_hp_visual(ob)
							active_repair_beams.append({
								"from": (b["world_pos"] as Vector2) + Vector2(0, -26),
								"to": (ob["world_pos"] as Vector2) + Vector2(0, -10),
								"ttl": 0.45,
							})
							repaired += 1
				b["status_note"] = ("正在修复 %d 座建筑" % repaired) if repaired > 0 else "待机巡检中"

		# Barracks: replenish fallen guards up to level cap
		elif btype == "barracks":
			var cur_g := _count_guards_for_barracks(int(bid))
			if cur_g < lv:
				b["prod_timer"] = float(b["prod_timer"]) + dt
				b["status_note"] = "训练新卫兵 (%d/%d)" % [cur_g, lv]
				if float(b["prod_timer"]) >= 16.0:
					b["prod_timer"] = 0.0
					_spawn_guard(int(bid), b["world_pos"], lv)
					_spawn_floating_text("卫兵出列!", (b["world_pos"] as Vector2) + Vector2(0, -28), Color(0.45, 0.88, 1.0))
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
				if int(resources.get("ale", 0)) >= 2:
					resources["ale"] -= 2
					for v in villagers:
						if served >= max_guests:
							break
						if is_instance_valid(v) and not v.is_queued_for_deletion():
							v.entertainment_need = minf(100.0, float(v.entertainment_need) + 28.0 * lv_mult)
							served += 1
					adjust_morale(4.5 * lv_mult)
					var gold_gain := int(round((12.0 + float(villagers.size()) * 1.5) * lv_mult * market_gold_mult))
					add_resource("gold", gold_gain, b["world_pos"])
					b["status_note"] = "麦酒飘香 (娱乐大幅提升, +%d金)" % gold_gain
				elif int(resources.get("food", 0)) >= 2 and int(resources.get("water", 0)) >= 1:
					resources["food"] -= 2
					resources["water"] -= 1
					for v in villagers:
						if served >= max_guests:
							break
						if is_instance_valid(v) and not v.is_queued_for_deletion():
							v.entertainment_need = minf(100.0, float(v.entertainment_need) + 14.0 * lv_mult)
							served += 1
					adjust_morale(2.2 * lv_mult)
					var gold_gain := int(round((6.0 + float(villagers.size()) * 0.9) * lv_mult * market_gold_mult))
					add_resource("gold", gold_gain, b["world_pos"])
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
				for v in villagers:
					if blessed >= max_blessed:
						break
					if is_instance_valid(v) and not v.is_queued_for_deletion():
						v.faith_need = minf(100.0, float(v.faith_need) + 24.0 * lv_mult)
						blessed += 1
				adjust_morale(2.0 * lv_mult)
				b["status_note"] = "钟声庇佑 %d/%d 名镇民 (信仰+%.0f)" % [blessed, max_blessed, 24.0 * lv_mult]

		# Market: passive caravan gold income
		elif btype == "market":
			b["prod_timer"] = float(b["prod_timer"]) + dt * morale_mult
			if float(b["prod_timer"]) >= 10.5:
				b["prod_timer"] = 0.0
				var mgold := int(round((11.0 + float(villagers.size()) * 1.4) * lv_mult * market_gold_mult))
				add_resource("gold", mgold, b["world_pos"])
				b["status_note"] = "商队往来 (+%d金币/轮)" % mgold

		# Irrigation Sprinkler: reads cached covered farms & orchards count
		elif btype == "sprinkler":
			var covered: int = int(b.get("covered_count", 0))
			b["status_note"] = "自动灌溉中 · 覆盖 %d 处农田/果园 (+35%%生长与产量)" % covered

		# Town Notice Board: displays active & ready villager commissions
		elif btype == "notice_board":
			var rcnt := count_ready_commissions()
			b["status_note"] = "当前 %d 项委托 (%d 项可交付)" % [active_commissions.size(), rcnt]

		# Production & Multi-Step Processing buildings
		elif bdef.has("produce_type"):
			var extra_speed := 1.0
			var irrigated := false
			if btype == "farm" or btype == "orchard":
				irrigated = bool(b.get("is_irrigated", false))
				if irrigated:
					extra_speed *= 1.35

			# Seasonal specialty crop check on farms
			if btype == "farm":
				var cid: String = str(b.get("crop_id", GameData.get_default_crop_for_season(season_index)))
				var cdef: Dictionary = GameData.SEASONAL_CROPS.get(cid, GameData.SEASONAL_CROPS["golden_wheat"])
				var suited: bool = GameData.is_crop_suited_for_season(cid, season_index)
				var irr_tag := " · 已灌溉+35%%" if irrigated else ""
				if not suited:
					if season_index == 3:
						b["status_note"] = "休眠冻停：【%s】不耐严冬（请切换寒霜萝卜或开启自动应季）" % str(cdef["name"])
						continue
					extra_speed *= 0.35
					b["status_note"] = "非应季减缓：【%s】%s" % [str(cdef["name"]), irr_tag]
				else:
					b["status_note"] = "种植【%s】%s" % [str(cdef["name"]), irr_tag]

			b["prod_timer"] = float(b["prod_timer"]) + dt * morale_mult * prod_speed_tech * extra_speed * float(get_building_production_speed_info(bid).get("mult", 1.0))
			var p_int := float(bdef.get("produce_interval", 6.0))
			if float(b["prod_timer"]) >= p_int:
				b["prod_timer"] = 0.0
				var ptype: String = str(bdef["produce_type"])
				var amt: float = float(bdef.get("produce_amount", 4)) * lv_mult
				var spd_snap: Dictionary = get_building_production_speed_info(bid)

				# Special fallback for Bakery: prefers Flour (high yield), falls back to raw Wheat (low yield)
				if btype == "bakery":
					if _consume_resources({"flour": 2, "water": 2}):
						b["status_note"] = "精制烘焙中 (面粉高效)"
					elif _consume_resources({"food": 4, "water": 2}):
						amt *= 0.5
						b["status_note"] = "缺面粉 (小麦低效烘焙，建磨坊产率翻倍)"
					else:
						b["status_note"] = "等待原料：粉2 水2 (或麦4 水2)"
						continue
				elif btype == "brewery":
					if _consume_resources({"fruit": 3, "water": 2}):
						b["status_note"] = "果酒陈酿中 (鲜果高效)"
					elif _consume_resources({"food": 4, "water": 2}):
						amt *= 0.6
						b["status_note"] = "缺鲜果 (小麦低效酿造，建果园产率大增)"
					else:
						b["status_note"] = "等待原料：果3 水2 (或麦4 水2)"
						continue
				elif bdef.has("input_cost"):
					var icost: Dictionary = bdef["input_cost"]
					if not _consume_resources(icost):
						b["status_note"] = "等待原料：" + _format_cost_short(icost)
						continue
					b["status_note"] = "高效运转中"
				elif btype != "farm":
					b["status_note"] = "高效运转中"

				if btype == "farm":
					var cid: String = str(b.get("crop_id", GameData.get_default_crop_for_season(season_index)))
					var cdef: Dictionary = GameData.SEASONAL_CROPS.get(cid, GameData.SEASONAL_CROPS["golden_wheat"])
					var suited: bool = GameData.is_crop_suited_for_season(cid, season_index)
					var eff_season_mult := season_crop
					if cid == "frost_radish" and season_index == 3:
						eff_season_mult = 1.0 # Frost radish thrives in Winter!
					elif irrigated and drought_timer > 0.0:
						eff_season_mult = float(GameData.SEASONS[season_index]["crop_mult"]) # Sprinkler prevents drought loss
					amt *= eff_season_mult * float(cdef.get("food_mult", 1.0))
					if not suited:
						amt *= 0.5
					if irrigated:
						amt *= 1.35
					if _is_near_water_or_well(b["world_pos"]):
						amt *= 1.35
					if _is_near_building_type(b["world_pos"], "windmill", 220.0):
						amt *= 1.25
					if has_irrigation:
						amt *= 1.25

					# Also harvest seasonal specialty crop into granary!
					var cyield := float(cdef.get("crop_yield", 3)) * lv_mult * (1.35 if irrigated else 1.0) * (1.0 if suited else 0.45)
					add_specialty_crop(cid, maxi(1, int(round(cyield))), (b["world_pos"] as Vector2) + Vector2(-10, -16))
					var bres := str(cdef.get("bonus_res", ""))
					var bamt := int(cdef.get("bonus_amt", 0))
					if suited and not bres.is_empty() and bamt > 0:
						add_resource(bres, maxi(1, int(round(float(bamt) * lv_mult))), (b["world_pos"] as Vector2) + Vector2(14, -14))
				elif btype == "sheep_farm":
					if get_terrain_at(b["cell"]) == 0:
						amt *= 1.30
					if _is_near_water_or_well(b["world_pos"]):
						amt *= 1.20
				elif btype == "orchard":
					var orch_mult := float(GameData.SEASONS[season_index]["crop_mult"]) if (irrigated and drought_timer > 0.0) else season_crop
					amt *= maxf(0.35, orch_mult)
					if irrigated:
						amt *= 1.35
						b["status_note"] = "自动灌溉中 (+35%生长与产量)"
					if _is_near_water_or_well(b["world_pos"]):
						amt *= 1.30
					if has_irrigation:
						amt *= 1.20
				elif btype == "well":
					var near_river := _is_near_natural_water(b["world_pos"], 3)
					if drought_timer > 0.0 and lv == 1 and not has_irrigation:
						amt *= 0.75 if near_river else 0.5
						b["status_note"] = "临河抗旱 (-25%)" if near_river else "干旱减产 (-50%，临河、升级或节水灌溉可抗旱)"
					elif near_river:
						amt *= 1.25
						b["status_note"] = "临近河湖活水 (+25%产水)"
					if has_irrigation:
						amt *= 1.25
				elif btype == "lumber_camp":
					if _is_near_resource(b["world_pos"], "wood", 170.0):
						amt *= 1.5
				elif btype == "smelter" or btype == "blacksmith":
					if has_metallurgy:
						amt *= 1.35
				elif btype == "quarry":
					var bterr := get_terrain_at(b["cell"])
					if bterr == 2 or bterr == 4 or bterr == 5:
						amt *= 1.5
					add_resource("ore", maxi(1, lv), (b["world_pos"] as Vector2) + Vector2(12, -14))
					if bterr == 4 and randf() < 0.14:
						add_resource("blueprint", 1, (b["world_pos"] as Vector2) + Vector2(0, -24))
						show_alert("晶石遗迹矿场挖出一份古代蓝图！", Color(0.45, 0.95, 1.0), 3.5)
				elif btype == "iron_mine":
					var mterr := get_terrain_at(b["cell"])
					if mterr == 2 or mterr == 4 or mterr == 5:
						amt *= 1.5
						add_resource("gold", 3 * lv, (b["world_pos"] as Vector2) + Vector2(14, -14))
				var before_main: int = int(resources.get(ptype, 0))
				add_resource(ptype, maxi(1, int(round(amt))), b["world_pos"])
				var after_main: int = int(resources.get(ptype, 0))
				if after_main - before_main > 0 and ProfessionRules.is_tracked_job(btype):
					var wnode: Variant = spd_snap.get("worker", null)
					if wnode is Node2D and is_instance_valid(wnode) and bool(spd_snap.get("on_duty", false)):
						var cur_xp: int = int((wnode as Node2D).job_xp.get(btype, 0))
						(wnode as Node2D).job_xp[btype] = cur_xp + 1
				if ptype == "iron" or ptype == "tools" or ptype == "flour" or ptype == "clothes" or ptype == "ale":
					_check_milestones()


# --- Pastoral Simulation Helpers (Seasonal Crops, Irrigation, Bonds & Commissions) ---

func _recompute_irrigation() -> void:
	_irrigation_dirty = false
	var active_sprinklers: Array[Dictionary] = []
	for sid in get_buildings_of_type("sprinkler"):
		if not buildings.has(sid):
			continue
		var sb: Dictionary = buildings[sid]
		sb["covered_count"] = 0
		if not bool(sb.get("on_fire", false)):
			var srad := 165.0 + float(int(sb.get("level", 1)) - 1) * 45.0
			active_sprinklers.append({"b": sb, "pos": sb["world_pos"], "rad_sq": srad * srad})
	for ftype in ["farm", "orchard"]:
		for fid in get_buildings_of_type(ftype):
			if not buildings.has(fid):
				continue
			var fb: Dictionary = buildings[fid]
			var fpos: Vector2 = fb["world_pos"]
			var irr := false
			for sp in active_sprinklers:
				if fpos.distance_squared_to(sp["pos"]) <= float(sp["rad_sq"]):
					irr = true
					var sb: Dictionary = sp["b"]
					sb["covered_count"] = int(sb.get("covered_count", 0)) + 1
			fb["is_irrigated"] = irr


func is_building_irrigated(wpos: Vector2) -> bool:
	for sid in get_buildings_of_type("sprinkler"):
		if not buildings.has(sid):
			continue
		var b: Dictionary = buildings[sid]
		if not bool(b.get("on_fire", false)):
			var srad := 165.0 + float(int(b.get("level", 1)) - 1) * 45.0
			if wpos.distance_squared_to(b["world_pos"]) <= srad * srad:
				return true
	return false


func get_farm_irrigation_summary() -> Dictionary:
	if _irrigation_dirty:
		_recompute_irrigation()
	if _jobs_dirty:
		_sync_villager_jobs()
	var total := 0
	var irrigated := 0
	for fid in get_buildings_of_type("farm"):
		if not buildings.has(fid):
			continue
		total += 1
		if bool(buildings[fid].get("is_irrigated", false)):
			irrigated += 1
	return {"total": total, "irrigated": irrigated}


func _update_farm_crop_badge(b: Dictionary) -> void:
	if b.get("crop_badge") == null:
		return
	var badge: Sprite2D = b["crop_badge"]
	if not is_instance_valid(badge):
		return
	var cid: String = str(b.get("crop_id", "golden_wheat"))
	var ctex: Texture2D = GameData.get_item_icon(cid)
	badge.texture = ctex
	if ctex != null:
		var cs := 18.0 / maxf(1.0, float(ctex.get_height()))
		badge.scale = Vector2(cs, cs)
	var suited := GameData.is_crop_suited_for_season(cid, season_index)
	badge.modulate = Color.WHITE if suited else Color(0.65, 0.58, 0.52, 0.85)


func set_farm_crop(bid: int, crop_id: String, manual_pick: bool = true) -> void:
	if not buildings.has(bid) or not GameData.SEASONAL_CROPS.has(crop_id):
		return
	var b: Dictionary = buildings[bid]
	if str(b["type"]) != "farm":
		return
	b["crop_id"] = crop_id
	if manual_pick:
		b["auto_crop"] = false
	_update_farm_crop_badge(b)
	SfxManager.play_sfx("click", 0.04, -3.0)
	_spawn_floating_text("改种 " + GameData.get_item_name(crop_id), (b["world_pos"] as Vector2) + Vector2(0, -24), Color(0.68, 0.98, 0.72))
	_refresh_inspector()


func toggle_farm_auto_crop(bid: int) -> void:
	if not buildings.has(bid):
		return
	var b: Dictionary = buildings[bid]
	if str(b["type"]) != "farm":
		return
	var next_auto := not bool(b.get("auto_crop", true))
	b["auto_crop"] = next_auto
	if next_auto:
		b["crop_id"] = GameData.get_default_crop_for_season(season_index)
		_update_farm_crop_badge(b)
	SfxManager.play_sfx("click", 0.04, -3.0)
	_refresh_inspector()


func _on_season_changed_crops() -> void:
	var def_crop := GameData.get_default_crop_for_season(season_index)
	var switched := 0
	for b in buildings.values():
		if str(b["type"]) == "farm":
			if bool(b.get("auto_crop", true)):
				b["crop_id"] = def_crop
				switched += 1
			_update_farm_crop_badge(b)
	if switched > 0:
		show_alert("应季换种：%d 座麦田已自动播种本季良种【%s】！" % [switched, GameData.get_item_name(def_crop)], Color(0.62, 0.98, 0.72), 4.5)
	if selected_building_id != -1:
		_refresh_inspector()


func get_item_count(item_id: String) -> int:
	if GameData.SEASONAL_CROPS.has(item_id):
		return int(specialty_crops.get(item_id, 0))
	return int(resources.get(item_id, 0))


func consume_item(item_id: String, amount: int) -> bool:
	if amount <= 0:
		return true
	if get_item_count(item_id) < amount:
		return false
	if GameData.SEASONAL_CROPS.has(item_id):
		specialty_crops[item_id] = maxi(0, int(specialty_crops.get(item_id, 0)) - amount)
	else:
		resources[item_id] = maxi(0, int(resources.get(item_id, 0)) - amount)
	return true


func add_specialty_crop(crop_id: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void:
	if amount <= 0 or not GameData.SEASONAL_CROPS.has(crop_id):
		return
	specialty_crops[crop_id] = mini(999, int(specialty_crops.get(crop_id, 0)) + amount)
	if world_pos != Vector2.ZERO:
		var cdef: Dictionary = GameData.SEASONAL_CROPS[crop_id]
		_spawn_floating_text("+%d %s" % [amount, str(cdef["name"])], world_pos, cdef.get("color", Color(0.95, 0.92, 0.55)))


func sell_specialty_crop(crop_id: String, max_qty: int = 3) -> bool:
	if not GameData.SEASONAL_CROPS.has(crop_id):
		return false
	var have := get_item_count(crop_id)
	if have <= 0:
		return false
	var qty := mini(have, max_qty)
	var price := int(GameData.SEASONAL_CROPS[crop_id]["sell_gold"]) * qty
	if not consume_item(crop_id, qty):
		return false
	add_resource("gold", price, get_town_center_pos() + Vector2(0, -18))
	SfxManager.play_sfx("resource", 0.06, -2.0)
	show_alert("向商队售出 %d 份【%s】，获得 +%d 金币！" % [qty, GameData.get_item_name(crop_id), price], Color(1.0, 0.90, 0.38), 3.0)
	_refresh_hud()
	return true


func give_gift_to_villager(v: Node2D, item_id: String) -> Dictionary:
	if v == null or not is_instance_valid(v) or bool(v.is_dead):
		return {"ok": false}
	if int(v.gifts_today) >= 2:
		show_alert("【%s】今天已经收过 2 份心意了，明天再来吧！" % str(v.villager_name), Color(1.0, 0.78, 0.42), 2.8)
		return {"ok": false}
	if not consume_item(item_id, 1):
		show_alert("库存不足，无法送出【%s】！" % GameData.get_item_name(item_id), Color(1.0, 0.52, 0.35), 2.5)
		return {"ok": false}

	v.gifts_today = int(v.gifts_today) + 1
	var react: Dictionary = GameData.get_gift_reaction(str(v.trait_id), item_id)
	var pts: int = int(react["points"])
	var leveled: bool = v.add_affinity(pts)
	var heart_cnt := 8 if str(react["tier"]) == "favorite" else (5 if str(react["tier"]) == "like" else 3)
	_spawn_heart_particles(v.position, heart_cnt, react.get("color", Color(1.0, 0.48, 0.68)))
	_spawn_floating_text("♥+%d %s" % [pts, str(react["label"]).left(2)], v.position + Vector2(0, -34), react.get("color", Color(1.0, 0.62, 0.78)))
	adjust_morale(2.0 if str(react["tier"]) == "favorite" else 1.0)
	SfxManager.play_sfx("celebrate" if leveled else "resource", 0.05, -2.0)

	if leveled:
		var blv: int = v.get_bond_level()
		var btitle: String = GameData.BOND_TITLES[clampi(blv, 0, GameData.BOND_TITLES.size() - 1)]
		show_alert("羁绊提升！与【%s】的关系晋升为「%s (♥%d)」：工作移速 +%d%%、采集暴击 +%d%%！" % [
			str(v.villager_name), btitle, blv, blv * 6, blv * 5
		], Color(1.0, 0.72, 0.86), 5.0)
	_refresh_hud()
	react["ok"] = true
	return react


func _generate_one_commission(exclude_items: Array[String]) -> Dictionary:
	var vname := "小禾"
	var living: Array[Node2D] = []
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			living.append(v)
	if not living.is_empty():
		var chosen_v: Node2D = living[randi() % living.size()]
		vname = str(chosen_v.villager_name)

	# Mix of current-season specialty crops + everyday town goods
	var pool: Array[String] = []
	for cid in GameData.SEASONAL_CROP_ORDER:
		if GameData.is_crop_suited_for_season(cid, season_index):
			pool.append(cid)
			pool.append(cid) # Higher weight for in-season specialty crops
	pool.append_array(["ration", "ale", "fruit", "clothes", "flour", "wood", "stone"])

	var filtered: Array[String] = []
	for p in pool:
		if not exclude_items.has(p):
			filtered.append(p)
	if filtered.is_empty():
		filtered = pool

	var req_item: String = filtered[randi() % filtered.size()]
	var is_crop := GameData.SEASONAL_CROPS.has(req_item)
	var req_amt := randi_range(3, 5) if is_crop else (randi_range(8, 14) if req_item in ["wood", "stone"] else randi_range(2, 4))
	var rew_gold := req_amt * (int(GameData.SEASONAL_CROPS[req_item]["sell_gold"]) + 4) if is_crop else (26 + req_amt * 5)
	var rew_aff := randi_range(48, 68)
	var rew_mor := randi_range(4, 7)
	var iname := GameData.get_item_name(req_item)
	var title := "急需 %d 份%s" % [req_amt, iname]
	var desc := "「最近正在筹备%s储备，能否帮忙筹集 %d 份%s？定有重谢！」" % [str(GameData.SEASONS[season_index]["name"]), req_amt, iname]

	var cid_num := next_commission_id
	next_commission_id += 1
	return {
		"id": cid_num,
		"villager_name": vname,
		"title": title,
		"desc": desc,
		"req_item": req_item,
		"req_amount": req_amt,
		"reward_gold": rew_gold,
		"reward_affinity": rew_aff,
		"reward_morale": rew_mor,
		"days_left": randi_range(3, 5),
	}


func _ensure_commissions() -> void:
	while active_commissions.size() < 3:
		var used: Array[String] = []
		for c in active_commissions:
			used.append(str(c.get("req_item", "")))
		active_commissions.append(_generate_one_commission(used))


func count_ready_commissions() -> int:
	var cnt := 0
	for c in active_commissions:
		if get_item_count(str(c.get("req_item", ""))) >= int(c.get("req_amount", 1)):
			cnt += 1
	return cnt


func complete_commission(comm_id: int) -> bool:
	var idx := -1
	for i in range(active_commissions.size()):
		if int(active_commissions[i].get("id", -1)) == comm_id:
			idx = i
			break
	if idx == -1:
		return false
	var comm: Dictionary = active_commissions[idx]
	var req_item := str(comm["req_item"])
	var req_amt := int(comm["req_amount"])
	if not consume_item(req_item, req_amt):
		show_alert("委托所需【%s】数量不足！" % GameData.get_item_name(req_item), Color(1.0, 0.55, 0.35), 2.5)
		return false

	var rgold := int(comm["reward_gold"])
	var raff := int(comm["reward_affinity"])
	var rmor := float(comm["reward_morale"])
	var vname := str(comm["villager_name"])
	add_resource("gold", rgold, get_town_center_pos() + Vector2(0, -24))
	adjust_morale(rmor)

	# Award affinity to the requesting villager
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and str(v.villager_name) == vname:
			v.add_affinity(raff)
			_spawn_heart_particles(v.position, 8, Color(1.0, 0.52, 0.72))
			_spawn_floating_text("委托完成 ♥+%d!" % raff, v.position + Vector2(0, -34), Color(1.0, 0.72, 0.86))
			break

	active_commissions.remove_at(idx)
	_ensure_commissions()
	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	show_alert("完成【%s】的委托！获得 +%d 金币、+%d 好感、+%d 幸福度！" % [vname, rgold, raff, int(rmor)], Color(0.58, 0.98, 0.70), 4.5)
	_refresh_hud()
	_save_checkpoint()
	return true


func refresh_commissions_paid() -> bool:
	if not _consume_resources({"gold": 5}):
		show_alert("刷新委托需要 5 金币！", Color(1.0, 0.55, 0.35), 2.5)
		return false
	active_commissions.clear()
	_ensure_commissions()
	SfxManager.play_sfx("click", 0.04, -2.0)
	show_alert("告示牌已张贴 3 项全新镇民委托！", Color(1.0, 0.90, 0.48), 3.0)
	_refresh_hud()
	return true


func _on_new_day_pastoral() -> void:
	# 1. Reset daily gift limit & roll thank-you gifts from high-bond villagers (>= 2 hearts)
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		v.gifts_today = 0
	if outpost_state is Dictionary and outpost_state.get("residents") is Array:
		for ores in outpost_state["residents"]:
			if ores is Dictionary:
				(ores as Dictionary)["gifts_today"] = 0
	var thank_given := false
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var blv: int = v.get_bond_level()
		if not thank_given and blv >= 2 and randf() < float(blv) * 0.14:
			thank_given = true
			var roll := randi() % 3
			if roll == 0:
				add_resource("gold", 5 + blv * 2, v.position)
				show_alert("挚友回礼：【%s】(♥%d) 感谢你的关照，赠予小镇 +%d 金币！" % [str(v.villager_name), blv, 5 + blv * 2], Color(1.0, 0.86, 0.56), 4.5)
			elif roll == 1:
				var scrop := GameData.get_default_crop_for_season(season_index)
				add_specialty_crop(scrop, 2, v.position)
				show_alert("挚友回礼：【%s】(♥%d) 悄悄送来了 2 份【%s】！" % [str(v.villager_name), blv, GameData.get_item_name(scrop)], Color(1.0, 0.78, 0.88), 4.5)
			else:
				add_resource("ration", 2, v.position)
				show_alert("挚友回礼：【%s】(♥%d) 亲手烘烤了 2 份精制面包送入仓库！" % [str(v.villager_name), blv], Color(1.0, 0.88, 0.58), 4.5)
			_spawn_heart_particles(v.position, 6, Color(1.0, 0.56, 0.74))

	# 2. Age & rotate town commissions
	var ci := active_commissions.size() - 1
	while ci >= 0:
		active_commissions[ci]["days_left"] = int(active_commissions[ci].get("days_left", 1)) - 1
		if int(active_commissions[ci]["days_left"]) <= 0:
			active_commissions.remove_at(ci)
		ci -= 1
	_ensure_commissions()
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.refresh()


func _open_pastoral_modal(tab_idx: int = 0, focus_villager: Node2D = null) -> void:
	if pastoral_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if tech_tree_modal != null and tech_tree_modal.is_open():
		tech_tree_modal.close()
	if hero_garrison_modal != null and hero_garrison_modal.is_open():
		hero_garrison_modal.close()
	if expedition_modal != null:
		expedition_modal.visible = false
	if caravan_market_modal != null and caravan_market_modal.is_open():
		caravan_market_modal.close()
	if noble_rank_modal != null and noble_rank_modal.is_open():
		noble_rank_modal.close()
	if event_inbox_modal != null and event_inbox_modal.is_open():
		event_inbox_modal.close()
	pastoral_modal.open(tab_idx, focus_villager)


func _try_spread_fire(origin: Vector2) -> void:
	for bid in buildings.keys():
		var b: Dictionary = buildings[bid]
		if not bool(b["on_fire"]) and b["type"] != "well" and b["type"] != "campfire":
			if origin.distance_to(b["world_pos"]) <= 72.0:
				ignite_building(int(bid))
				return


func _fire_radiant_beams(start_pos: Vector2, max_range: float, target_mode: int, base_dmg: float, max_targets: int = 2) -> void:
	var targets: Array[Node2D] = []
	var primary := find_priority_enemy(start_pos, max_range, target_mode)
	if primary != null:
		targets.append(primary)
	if targets.size() < max_targets:
		var second := _find_secondary_enemy(start_pos, max_range, primary)
		if second != null:
			targets.append(second)
	if targets.is_empty():
		return
	SfxManager.play_sfx("arrow", 0.06, -1.0)
	for tgt in targets:
		if not is_instance_valid(tgt) or tgt.is_queued_for_deletion():
			continue
		var dmg := base_dmg
		if tgt.species == "beetle" or tgt.species == "siege_bomber":
			dmg *= 1.35
		active_radiant_beams.append({
			"from": start_pos,
			"to": tgt.position + Vector2(0, -10),
			"ttl": 0.28,
		})
		tgt.take_damage(dmg, "radiant")


func _find_secondary_enemy(from_pos: Vector2, max_range: float, exclude: Node2D) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	for e in enemies:
		if e == exclude or not is_instance_valid(e) or e.is_queued_for_deletion():
			continue
		var d := from_pos.distance_to(e.position)
		if d < best_d:
			best_d = d
			best = e
	return best


func _fire_projectile(start_pos: Vector2, target: Node2D, dmg: float, kind: String, splash: float) -> void:
	var speed := 440.0
	if kind == "boulder":
		speed = 310.0
	elif kind == "frost":
		speed = 370.0
	var dir := (target.position - start_pos).normalized()
	projectiles.append({
		"pos": start_pos,
		"vel": dir * speed,
		"speed": speed,
		"target": target,
		"target_bid": -1,
		"damage": dmg,
		"kind": kind,
		"splash": splash,
		"ignite": 0.0,
		"life": 1.8,
	})
	SfxManager.play_sfx("arrow", 0.12, -3.0)


func fire_enemy_siege_bomb(start_pos: Vector2, target_bid: int, dmg: float, ignite_chance: float) -> void:
	if not buildings.has(target_bid):
		return
	var dest: Vector2 = buildings[target_bid]["world_pos"]
	var speed := 215.0
	var dir := (dest - start_pos).normalized()
	projectiles.append({
		"pos": start_pos,
		"vel": dir * speed,
		"speed": speed,
		"target": null,
		"target_bid": target_bid,
		"dest_pos": dest,
		"damage": dmg,
		"kind": "siege_bomb",
		"splash": 48.0,
		"ignite": ignite_chance,
		"life": 2.4,
	})
	SfxManager.play_sfx("demolish", 0.12, -8.0)


func _tick_projectiles(dt: float) -> void:
	var i := projectiles.size() - 1
	while i >= 0:
		var p: Dictionary = projectiles[i]
		p["life"] = float(p["life"]) - dt
		var kind: String = str(p.get("kind", "arrow"))
		var spd := float(p.get("speed", 420.0))

		if kind == "siege_bomb":
			var dest: Vector2 = p.get("dest_pos", Vector2.ZERO)
			var tbid := int(p.get("target_bid", -1))
			if tbid != -1 and buildings.has(tbid):
				dest = buildings[tbid]["world_pos"]
				p["dest_pos"] = dest
			var dir := (dest - (p["pos"] as Vector2)).normalized()
			p["vel"] = dir * spd
			p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * dt
			if (p["pos"] as Vector2).distance_to(dest) < 22.0 or float(p["life"]) <= 0.0:
				_spawn_blast_fx(dest, 52.0, Color(1.0, 0.42, 0.16), 0.35)
				if tbid != -1 and buildings.has(tbid):
					damage_building(tbid, float(p["damage"]))
					if float(p.get("ignite", 0.0)) > 0.0 and randf() < float(p["ignite"]):
						ignite_building(tbid)
				projectiles.remove_at(i)
			i -= 1
			continue

		var tgt: Variant = p["target"]
		if tgt != null and is_instance_valid(tgt) and not (tgt as Node).is_queued_for_deletion():
			var dir := ((tgt as Node2D).position - (p["pos"] as Vector2)).normalized()
			p["vel"] = dir * spd
		p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * dt

		var hit := false
		if tgt != null and is_instance_valid(tgt) and not (tgt as Node).is_queued_for_deletion():
			if (p["pos"] as Vector2).distance_to((tgt as Node2D).position) < 24.0:
				var splash := float(p.get("splash", 0.0))
				if kind == "boulder":
					_spawn_blast_fx(p["pos"], splash, Color(1.0, 0.58, 0.18), 0.38)
					for e in enemies.duplicate():
						if is_instance_valid(e) and not e.is_queued_for_deletion():
							if e.position.distance_to(p["pos"]) <= splash:
								e.take_damage(float(p["damage"]), "explosive")
					_spawn_floating_text("炮击!", p["pos"], Color(1.0, 0.65, 0.3))
				elif kind == "frost":
					_spawn_blast_fx(p["pos"], splash, Color(0.38, 0.88, 1.0), 0.34)
					var slow_dur := 5.0 if has_tech("tech_frost_spread") else 3.2
					for e in enemies.duplicate():
						if is_instance_valid(e) and not e.is_queued_for_deletion():
							if e.position.distance_to(p["pos"]) <= splash:
								if e.has_method("apply_slow"):
									e.apply_slow(slow_dur, 0.48)
								e.take_damage(float(p["damage"]), "frost")
				else:
					(tgt as Node2D).take_damage(float(p["damage"]), "arrow")
				hit = true
		if hit or float(p["life"]) <= 0.0:
			projectiles.remove_at(i)
		i -= 1


func _tick_events(dt: float) -> void:
	# 1. Process staggered sub-wave spawn queue
	if not active_spawn_queue.is_empty():
		var qi := active_spawn_queue.size() - 1
		while qi >= 0:
			var entry: Dictionary = active_spawn_queue[qi]
			entry["delay"] = float(entry["delay"]) - dt
			if float(entry["delay"]) <= 0.0:
				_spawn_queued_enemy(entry)
				active_spawn_queue.remove_at(qi)
			qi -= 1

	# 2. Tactical RTS Wave Countdown
	if raid_warning_timer > 0.0:
		raid_warning_timer -= dt
		if raid_warning_timer <= 0.0:
			_launch_pending_wave()
	elif enemies.is_empty() and active_spawn_queue.is_empty():
		next_wave_timer -= dt
		if next_wave_timer <= 0.0:
			var is_night := pending_night_raid or (wave_number >= 1 and day_progress > 0.70)
			pending_night_raid = false
			_trigger_raid_warning(is_night)

	# 3. Environmental disasters (fires, summer drought)
	event_timer -= dt
	if event_timer > 0.0:
		return

	var diff_d: float = float(GameData.get_difficulty_cfg()["disaster_mult"])
	event_timer = randf_range(32.0, 46.0) / maxf(0.5, diff_d)

	if total_days_survived <= 1:
		return

	var fire_risk: float = float(GameData.SEASONS[season_index]["fire_risk"])
	var roll := randf()

	if season_index == 1 and drought_timer <= 0.0 and roll < 0.36:
		drought_timer = 26.0
		SfxManager.play_sfx("alarm")
		show_alert("炎夏旱灾来袭！Lv.1水井产水减半、村民口渴加剧、火灾风险激增！", Color(1.0, 0.58, 0.22), 7.0)
		return

	if roll < 0.34 * fire_risk + 0.12 and buildings.size() >= 3:
		_trigger_fire_disaster()


func call_next_wave_early() -> void:
	if raid_warning_timer > 0.0 or not enemies.is_empty() or not active_spawn_queue.is_empty():
		show_alert("当前已有敌袭逼近或正在交战！", Color(1.0, 0.75, 0.35), 2.5)
		return
	var bonus_gold := maxi(8, int(round(next_wave_timer * 0.45)))
	add_resource("gold", bonus_gold, get_town_center_pos() + Vector2(0, -24))
	next_wave_timer = 0.0
	var is_night := pending_night_raid or (wave_number >= 1 and day_progress > 0.70)
	pending_night_raid = false
	_trigger_raid_warning(is_night)
	show_alert("提前吹响迎敌号角！获得战术赏金 +%d 金币！" % bonus_gold, Color(1.0, 0.88, 0.32), 4.0)


func ignite_building(bid: int) -> void:
	if not buildings.has(bid):
		return
	var b: Dictionary = buildings[bid]
	if bool(b["on_fire"]) or b["type"] == "well" or b["type"] == "campfire":
		return
	b["on_fire"] = true
	b["fire_timer"] = 0.0
	(b["flame"] as Sprite2D).visible = true
	if str(b["type"]) == "sprinkler":
		_irrigation_dirty = true
	SfxManager.play_sfx("alarm")
	var bname := str(GameData.BUILDINGS[b["type"]]["name"])
	show_alert("火警！【%s】起火了！点击着火建筑泼水灭火，或等待村民扑救（不扑灭会蔓延）！" % bname, Color(1.0, 0.35, 0.22), 6.5)


func _trigger_fire_disaster() -> void:
	var candidates: Array[int] = []
	for bid in buildings.keys():
		var b: Dictionary = buildings[bid]
		if not bool(b["on_fire"]) and b["type"] != "well" and b["type"] != "campfire":
			candidates.append(int(bid))
	if candidates.is_empty():
		return
	var target_id: int = candidates[randi() % candidates.size()]
	ignite_building(target_id)


func extinguish_building(bid: int, by_villager: bool) -> void:
	if not buildings.has(bid):
		return
	var b: Dictionary = buildings[bid]
	if not bool(b["on_fire"]):
		return
	b["on_fire"] = false
	(b["flame"] as Sprite2D).visible = false
	if str(b["type"]) == "sprinkler":
		_irrigation_dirty = true
	b["hp"] = minf(float(b["max_hp"]), float(b["hp"]) + 15.0)
	_update_building_hp_visual(b)
	SfxManager.play_sfx("splash")
	_spawn_floating_text("火势扑灭!", b["world_pos"] + Vector2(0, -28), Color(0.45, 0.9, 1.0))

	if by_villager and int(resources["water"]) >= 2:
		resources["water"] -= 2

	if find_burning_building_id(Vector2.ZERO) == -1:
		_trigger_campfire_celebration("齐心协力扑灭了火灾！全镇士气恢复！")


func _angle_to_dir_name(angle: float) -> String:
	if absf(cos(angle)) > absf(sin(angle)):
		return "东侧荒野" if cos(angle) > 0.0 else "西侧林地"
	return "南侧荒原" if sin(angle) > 0.0 else "北侧山岭"


func _format_wave_composition(units: Array[Dictionary]) -> String:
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


func _build_wave_plan(next_wave_num: int, is_night: bool, is_seasonal: bool) -> Dictionary:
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
		raw_scale = 1.10 + float(next_wave_num - 4) * 0.11 + float(year - 1) * 0.22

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
		var raider := "ember_hound" if season_index == 1 else "frostwolf"
		units.append({"species": raider, "delay": 3.0, "flank": false, "elite": false})
		if not is_casual:
			units.append({"species": "frostwolf", "delay": 4.2, "flank": false, "elite": false})
	elif next_wave_num == 3:
		# Wave 3: First Armored Vanguard (1 beetle + melee & fast escort)
		title = "重甲先锋"
		units.append({"species": "beetle", "delay": 0.0, "flank": false, "elite": is_seasonal})
		units.append({"species": "boar", "delay": 1.1, "flank": false, "elite": false})
		var flank_sp := "ember_hound" if season_index == 1 else "frostwolf"
		units.append({"species": flank_sp, "delay": 3.2, "flank": false, "elite": false})
		units.append({"species": "frostwolf" if season_index == 3 else "boar", "delay": 4.4, "flank": false, "elite": false})
		if is_hard:
			units.append({"species": flank_sp, "delay": 5.4, "flank": false, "elite": false})
	elif next_wave_num == 4:
		# Wave 4: First Mixed Siege Squad (armored front + ranged siege sapper)
		title = "攻城试探"
		units.append({"species": "beetle", "delay": 0.0, "flank": false, "elite": is_seasonal})
		units.append({"species": "boar", "delay": 1.1, "flank": false, "elite": false})
		units.append({"species": "siege_bomber", "delay": 3.4, "flank": false, "elite": false})
		var w4_fast := "ember_hound" if season_index == 1 else "frostwolf"
		units.append({"species": w4_fast, "delay": 4.4, "flank": false, "elite": false})
		if not is_casual:
			units.append({"species": w4_fast, "delay": 5.5, "flank": false, "elite": false})
	else:
		# Wave 5+: Layered Vanguard -> Main Pack -> Siege/Flank
		var base_total := clampi(int(round((3.6 + float(next_wave_num) * 0.82 + float(villagers.size()) * 0.15) * diff_r)), 5, 14)
		has_flank = (is_night or is_seasonal or next_wave_num >= 6) and base_total >= 6
		var elite_lead := is_seasonal or (next_wave_num % 3 == 0)

		# Vanguard (tanks + bruisers)
		var tank_cnt := clampi(1 + int(next_wave_num / 4), 1, 3)
		if season_index == 2:
			tank_cnt = mini(tank_cnt + 1, 3)
		for ti in range(tank_cnt):
			units.append({"species": "beetle", "delay": float(ti) * 1.1, "flank": false, "elite": elite_lead and ti == 0})

		# Ranged siege support
		var siege_cnt := clampi(1 + int((next_wave_num - 4) / 3), 1, 3)
		if season_index == 2:
			siege_cnt = mini(siege_cnt + 1, 3)
		for si in range(siege_cnt):
			units.append({"species": "siege_bomber", "delay": 3.4 + float(si) * 1.4, "flank": false, "elite": false})

		# Remaining fast/seasonal raiders (split into main + optional flank squad)
		var rem := maxi(2, base_total - tank_cnt - siege_cnt)
		var flank_cnt := clampi(int(rem / 2), 1, 3) if has_flank else 0
		for ri in range(rem):
			var sp := "boar"
			if season_index == 1:
				sp = "ember_hound" if (ri % 2 == 0) else "boar"
			elif season_index == 3:
				sp = "frostwolf" if (ri % 3 != 2) else "boar"
			elif season_index == 2:
				sp = "frostwolf" if (ri % 2 == 0) else "boar"
			else:
				sp = "frostwolf" if (ri % 3 == 1) else ("ember_hound" if (next_wave_num >= 7 and ri % 4 == 3) else "boar")
			var is_flank_unit := has_flank and ri >= (rem - flank_cnt)
			var u_delay := (3.8 + float(ri - (rem - flank_cnt)) * 1.0) if is_flank_unit else (1.5 + float(ri) * 0.9)
			units.append({"species": sp, "delay": u_delay, "flank": is_flank_unit, "elite": false})

		title = "合围兽潮" if has_flank else "边境兽潮"

	# Seasonal raid identity override (Wave 2+)
	if is_seasonal and next_wave_num >= 2:
		match season_index:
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
		var night_sp := "ember_hound" if season_index == 1 else "frostwolf"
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


func _prepare_upcoming_wave_preview() -> void:
	var next_w := wave_number + 1
	var is_seasonal := (next_w >= 2 and season_index != 0 and day_in_season >= 4) or (next_w >= 2 and season_index == 3 and blizzard_timer > 0.0)
	upcoming_wave_plan = _build_wave_plan(next_w, pending_night_raid, is_seasonal)


func _trigger_raid_warning(is_night: bool) -> void:
	wave_number += 1
	var is_seasonal := (wave_number >= 2 and season_index != 0 and day_in_season >= 4) or (wave_number >= 2 and season_index == 3 and blizzard_timer > 0.0)
	var plan: Dictionary = _build_wave_plan(wave_number, is_night, is_seasonal)
	upcoming_wave_plan = plan

	var angle := randf() * TAU
	var spawn_dist := 450.0
	for z in territory_zones:
		var zpos: Vector2 = z["pos"]
		var d := zpos.length() + float(z["radius"]) + 90.0
		if d > spawn_dist:
			spawn_dist = d
	pending_raid_pos = get_town_center_pos() + Vector2(cos(angle), sin(angle)) * spawn_dist
	_ensure_chunks_around(pending_raid_pos, 1, 6)
	pending_raid_dir = _angle_to_dir_name(angle)

	pending_has_flank = bool(plan.get("has_flank", false))
	if pending_has_flank:
		var flank_angle := angle + (1.35 if randf() < 0.5 else -1.35)
		pending_flank_pos = get_town_center_pos() + Vector2(cos(flank_angle), sin(flank_angle)) * spawn_dist
		_ensure_chunks_around(pending_flank_pos, 1, 6)
		pending_flank_dir = _angle_to_dir_name(flank_angle)
	else:
		pending_flank_pos = Vector2.ZERO
		pending_flank_dir = ""

	pending_raid_count = int(plan.get("total_count", 2))
	current_wave_is_night = bool(plan.get("is_night", false))
	current_wave_is_seasonal = bool(plan.get("is_seasonal", false))
	current_wave_title = str(plan.get("title", "荒野来袭"))
	raid_warning_timer = 7.5
	SfxManager.play_sfx("alarm")

	var dir_desc := "%s与%s夹击" % [pending_raid_dir, pending_flank_dir] if pending_has_flank else "%s逼近" % pending_raid_dir
	var summary_txt: String = str(plan.get("summary", ""))
	var alert_col := Color(0.76, 0.72, 1.0) if current_wave_is_night else (Color(1.0, 0.62, 0.22) if current_wave_is_seasonal else Color(1.0, 0.45, 0.22))
	show_alert("第 %d 波【%s】警报！%s（%s），村民将自动进屋躲避，请依托箭塔、卫兵与城墙迎敌！" % [wave_number, current_wave_title, dir_desc, summary_txt], alert_col, 7.2)


func _launch_pending_wave() -> void:
	var plan: Dictionary = upcoming_wave_plan
	if plan.is_empty():
		plan = _build_wave_plan(maxi(1, wave_number), current_wave_is_night, current_wave_is_seasonal)
	var units: Array = plan.get("units", [])
	var hp_scale: float = float(plan.get("hp_scale", 1.0))
	var dmg_scale: float = float(plan.get("dmg_scale", 1.0))

	active_spawn_queue.clear()
	for u_raw in units:
		var u: Dictionary = u_raw
		var use_flank := bool(u.get("flank", false)) and pending_has_flank
		var base_origin := pending_flank_pos if use_flank else pending_raid_pos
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
			_spawn_queued_enemy(entry)
		else:
			active_spawn_queue.append(entry)


func _spawn_queued_enemy(entry: Dictionary) -> void:
	var w: Node2D = WILDLIFE_SCENE.instantiate()
	entities_root.add_child(w)
	var spos: Vector2 = entry["pos"]
	w.setup(
		self,
		str(entry["species"]),
		spos,
		float(entry["hp_scale"]),
		float(entry["dmg_scale"]),
		bool(entry.get("elite", false))
	)
	enemies.append(w)
	blast_effects.append({
		"pos": spos,
		"radius": 28.0 if bool(entry.get("elite", false)) else 20.0,
		"ttl": 0.35,
		"max_ttl": 0.35,
		"col": Color(1.0, 0.72, 0.25, 0.85) if bool(entry.get("elite", false)) else Color(1.0, 0.35, 0.25, 0.72),
	})


func on_enemy_defeated(enemy: Node2D) -> void:
	enemies.erase(enemy)
	var edef: Dictionary = GameData.ENEMY_DEFS.get(enemy.species, GameData.ENEMY_DEFS["boar"])
	var gold_reward: int = int(edef.get("gold", 6))
	var bonus_res: String = str(edef.get("bonus_res", "food"))
	var bonus_amt: int = int(edef.get("bonus_amt", 8))
	if enemy.is_elite:
		gold_reward = int(round(float(gold_reward) * 1.6))
		bonus_amt = int(round(float(bonus_amt) * 1.5))

	add_resource("gold", gold_reward, enemy.position)
	add_resource(bonus_res, bonus_amt, enemy.position + Vector2(0, -16))
	if enemy.species == "beetle" and randf() < (0.75 if enemy.is_elite else 0.40):
		add_resource("blueprint", 1, enemy.position + Vector2(0, -26))
	elif enemy.is_elite and randf() < 0.35:
		add_resource("blueprint", 1, enemy.position + Vector2(0, -26))

	# Award Hero & Garrison XP
	var base_xp := 16
	if enemy.species == "beetle" or enemy.species == "siege_bomber":
		base_xp = 28
	elif enemy.species == "ember_hound":
		base_xp = 22
	if enemy.is_elite:
		base_xp = int(round(float(base_xp) * 1.65))
	award_combat_xp(base_xp, int(round(float(base_xp) * 0.75)), enemy.position)

	if enemies.is_empty() and active_spawn_queue.is_empty():
		raids_repelled += 1
		award_combat_xp(25 + wave_number * 4, 18 + wave_number * 3, get_town_center_pos())
		var bonus_msg := ""
		if current_wave_is_night or current_wave_is_seasonal:
			var extra_gold := 12 + wave_number * 3
			add_resource("gold", extra_gold, get_town_center_pos() + Vector2(0, -32))
			bonus_msg = " 额外赏金 +%d 金币！" % extra_gold
		var diff_r: float = float(GameData.get_difficulty_cfg()["raid_mult"])
		next_wave_timer = clampf(58.0 / maxf(0.78, diff_r) - float(wave_number) * 1.1, 34.0, 66.0)
		pending_has_flank = false
		_prepare_upcoming_wave_preview()
		_check_milestones()
		_trigger_campfire_celebration("成功击退第 %d 波【%s】！全镇士气高涨！%s" % [raids_repelled, current_wave_title, bonus_msg])


func on_villager_died(v: Node2D, cause: String) -> void:
	_on_villager_died_family_cleanup(v)
	_clear_assignment_for_resident(int(v.resident_id))
	if bool(pet_state.get("exists", false)) and int(pet_state.get("companion_rid", 0)) == int(v.resident_id):
		pet_state["companion_rid"] = 0
		_sync_cat_node_from_state()
	villagers.erase(v)
	villagers_lost += 1
	_jobs_dirty = true
	adjust_morale(-18.0)
	SfxManager.play_sfx("alarm")
	show_alert("噩耗！村民【%s】%s！剩余人口 %d" % [v.villager_name, cause, villagers.size()], Color(1.0, 0.26, 0.26), 7.0)
	_refresh_hud()
	if villagers.is_empty():
		_trigger_game_over()


func _trigger_game_over() -> void:
	is_game_over = true
	time_scale = 0.0
	if cave_modal != null and cave_modal.is_open():
		cave_modal.close()
	if outpost_modal != null and outpost_modal.is_open():
		outpost_modal.close()
	if game_over_stats_label != null:
		var sname: String = str(GameData.SEASONS[season_index]["name"])
		game_over_stats_label.text = "存活时间：第 %d 年 %s（共 %d 天）\n击退兽潮：%d 波   ·   建成建筑：%d 座\n阵亡村民：%d 人   ·   完成探险：%d 次" % [
			year, sname, total_days_survived, raids_repelled, buildings.size(), villagers_lost, expeditions_completed
		]
	if game_over_modal != null:
		game_over_modal.visible = true


func damage_building(bid: int, dmg: float) -> void:
	if not buildings.has(bid):
		return
	var b: Dictionary = buildings[bid]
	b["hp"] = float(b["hp"]) - dmg
	_update_building_hp_visual(b)
	if float(b["hp"]) <= 0.0:
		var was_wall := str(b["type"]) == "wall"
		var bname := str(GameData.BUILDINGS[b["type"]]["name"])
		var cell: Vector2i = b["cell"]
		occupancy.erase(cell)
		if b["type"] == "beacon":
			for i in range(territory_zones.size() - 1, -1, -1):
				if int(territory_zones[i].get("bid", -999)) == bid:
					territory_zones.remove_at(i)
			_mark_territory_dirty()
		if is_instance_valid(b["node"]):
			(b["node"] as Node).queue_free()
		var btype_dead := str(b["type"])
		buildings.erase(bid)
		_index_building_remove(bid, btype_dead)
		_clear_assignment_for_building(cell, btype_dead)
		if bool(pet_state.get("exists", false)) and int(pet_state.get("home_bid", -1)) == bid:
			_redirect_pet_home_to_campfire()
		if was_wall:
			_refresh_wall_connections_around(cell)
		if selected_building_id == bid:
			_close_inspector()
		SfxManager.play_sfx("demolish")
		adjust_morale(-6.0)
		show_alert("【%s】已彻底损毁！请加强城防并及时修缮！" % bname, Color(1.0, 0.35, 0.3), 4.5)
		_recalc_caps()


func _update_building_hp_visual(b: Dictionary) -> void:
	var bg: ColorRect = b["hp_bg"]
	var fill: ColorRect = b["hp_fill"]
	var ratio := clampf(float(b["hp"]) / maxf(1.0, float(b["max_hp"])), 0.0, 1.0)
	bg.visible = ratio < 0.99
	fill.size.x = bg.size.x * ratio
	fill.color = Color(0.32, 0.9, 0.38) if ratio > 0.5 else Color(0.95, 0.35, 0.25)


func _trigger_campfire_celebration(msg: String) -> void:
	celebration_buff_timer = 12.0
	adjust_morale(14.0)
	var cpos := get_town_center_pos()
	for b in buildings.values():
		if b["type"] == "campfire":
			cpos = b["world_pos"]
			break
	for v in villagers:
		if is_instance_valid(v):
			v.start_celebration(cpos, 6.5)
	SfxManager.play_sfx("celebrate")
	show_alert("★ 篝火庆典！" + msg + "（生产效率 +25%）", Color(1.0, 0.85, 0.32), 6.0)


# --- Helper Queries for AI ---

func get_villager_speed_mult() -> float:
	var m := clampf(0.65 + morale * 0.005, 0.62, 1.15)
	if has_tech("tech_efficiency"):
		m += 0.12
	if celebration_buff_timer > 0.0:
		m += 0.20
	if season_index == 3:
		m *= 0.86
	return m


func get_gather_speed_mult() -> float:
	var m := clampf(0.65 + morale * 0.005, 0.62, 1.15)
	var ind_bonus := 0.0
	for b in buildings.values():
		if b["type"] == "smelter":
			ind_bonus += 0.15 * float(int(b.get("level", 1)))
		elif b["type"] == "blacksmith":
			ind_bonus += 0.20 * float(int(b.get("level", 1)))
	m += minf(1.4, ind_bonus)
	var metal_mult := 2.0 if has_tech("tech_metallurgy") else 1.0
	if int(resources.get("iron", 0)) > 0:
		m += 0.12 * metal_mult
	if int(resources.get("tools", 0)) > 0:
		m += 0.22 * metal_mult
	if _count_buildings("workshop") > 0:
		m += 0.25
	if has_tech("tech_efficiency"):
		m += 0.25
	if celebration_buff_timer > 0.0:
		m += 0.25
	return m


func get_tower_damage_mult() -> float:
	var m := 1.0
	var bs_bonus := 0.0
	for b in buildings.values():
		if b["type"] == "blacksmith":
			bs_bonus += 0.15 * float(int(b.get("level", 1)))
	m += minf(0.90, bs_bonus)
	if int(resources.get("tools", 0)) > 0:
		m += 0.15
	if has_tech("tech_piercing_arrows"):
		m += 0.25
	if hero_warcry_timer > 0.0:
		m *= 1.35
	return m


func has_warmth_coverage(wpos: Vector2) -> bool:
	for bt in ["campfire", "tavern", "house"]:
		var rad := 300.0 if bt != "house" else 140.0
		var rad_sq := rad * rad
		for bid in get_buildings_of_type(bt):
			if buildings.has(bid) and wpos.distance_squared_to(buildings[bid]["world_pos"]) <= rad_sq:
				return true
	return false


func has_house_nearby(wpos: Vector2) -> bool:
	for bid in get_buildings_of_type("house"):
		if buildings.has(bid) and wpos.distance_squared_to(buildings[bid]["world_pos"]) <= 8100.0:
			return true
	return false


func has_building_type(btype: String) -> bool:
	return not get_buildings_of_type(btype).is_empty()


func get_nearest_building_pos(btype: String, from_pos: Vector2) -> Vector2:
	var best := get_town_center_pos()
	var best_d_sq := INF
	for bid in get_buildings_of_type(btype):
		if not buildings.has(bid):
			continue
		var bpos: Vector2 = buildings[bid]["world_pos"]
		var d_sq := from_pos.distance_squared_to(bpos)
		if d_sq < best_d_sq:
			best_d_sq = d_sq
			best = bpos
	return best


func get_building_by_id(bid: int) -> Dictionary:
	return buildings.get(bid, {})


func get_resource_node_by_id(rid: int) -> Dictionary:
	return resource_nodes.get(rid, {})


func harvest_resource_node(rid: int, amount: int) -> Dictionary:
	if not resource_nodes.has(rid):
		return {}
	var rn: Dictionary = resource_nodes[rid]
	var raw_taken: int = mini(amount, int(rn["amount"]))
	rn["amount"] = int(rn["amount"]) - raw_taken
	var node_type: String = str(rn["type"])
	var yield_type := node_type
	var taken: int = raw_taken
	if node_type == "berry":
		yield_type = "food"
	elif node_type == "gold_ore":
		yield_type = "gold"
		taken = maxi(2, int(round(float(raw_taken) * 1.4))) if raw_taken > 0 else 0
	elif node_type == "crystal":
		yield_type = "ore" if randf() < 0.6 else "stone"
		if raw_taken > 0 and randf() < 0.18:
			add_resource("blueprint", 1, (rn["world_pos"] as Vector2) + Vector2(0, -24))
			show_alert("从晶石矿脉中采集到 1 份古代蓝图！", Color(0.45, 1.0, 0.92), 3.5)

	if raw_taken > 0:
		_record_collectible_harvest(node_type, raw_taken, rn["world_pos"] as Vector2)

	if is_instance_valid(rn["sprite"]):
		var spr: Sprite2D = rn["sprite"]
		var tw := create_tween()
		tw.tween_property(spr, "rotation", 0.14, 0.06)
		tw.tween_property(spr, "rotation", 0.0, 0.08)
	if int(rn["amount"]) <= 0:
		var cell: Vector2i = rn["cell"]
		var cpos: Vector2i = rn.get("chunk", _cell_to_chunk(cell))
		occupancy.erase(cell)
		if chunk_resource_ids.has(cpos):
			(chunk_resource_ids[cpos] as Array).erase(rid)
		if is_instance_valid(rn["node"]):
			(rn["node"] as Node).queue_free()
		resource_nodes.erase(rid)
	return {"type": yield_type, "amount": taken}


func find_burning_building_id(from_pos: Vector2) -> int:
	var best_id := -1
	var best_dist := INF
	for bid in buildings.keys():
		var b: Dictionary = buildings[bid]
		if bool(b["on_fire"]):
			var d := from_pos.distance_to(b["world_pos"])
			if d < best_dist:
				best_dist = d
				best_id = int(bid)
	return best_id


func find_damaged_building_id(from_pos: Vector2) -> int:
	var best_id := -1
	var best_dist := INF
	for bid in buildings.keys():
		var b: Dictionary = buildings[bid]
		if not bool(b["on_fire"]) and float(b["hp"]) < float(b["max_hp"]) * 0.9:
			var d := from_pos.distance_to(b["world_pos"])
			if d < best_dist:
				best_dist = d
				best_id = int(bid)
	return best_id


func find_nearest_enemy(from_pos: Vector2, max_range: float) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	for e in enemies:
		if is_instance_valid(e) and not e.is_queued_for_deletion():
			var d := from_pos.distance_to(e.position)
			if d < best_d:
				best_d = d
				best = e
	return best


func find_priority_enemy(from_pos: Vector2, max_range: float, target_mode: int = 0) -> Node2D:
	# target_mode: 0=最近, 1=重甲/最高血量, 2=攻城兵/最快
	var best: Node2D = null
	var best_score := -INF
	for e in enemies:
		if not is_instance_valid(e) or e.is_queued_for_deletion():
			continue
		var d := from_pos.distance_to(e.position)
		if d > max_range:
			continue
		var score := -d
		if target_mode == 1:
			score = float(e.hp) * 2.5 - d * 0.25
		elif target_mode == 2:
			var siege_bonus := 500.0 if e.species == "siege_bomber" else 0.0
			score = siege_bonus + float(e.move_speed) * 2.0 - d * 0.3
		if score > best_score:
			best_score = score
			best = e
	return best


func find_nearest_guard(from_pos: Vector2, max_range: float) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	if hero != null and is_instance_valid(hero) and not hero.is_queued_for_deletion() and not hero.is_downed:
		var hd := from_pos.distance_to(hero.position)
		if hd < best_d:
			best_d = hd
			best = hero
	for g in guards:
		if is_instance_valid(g) and not g.is_queued_for_deletion():
			var d := from_pos.distance_to(g.position)
			if d < best_d:
				best_d = d
				best = g
	return best


func is_threat_active() -> bool:
	return (not enemies.is_empty()) or (not active_spawn_queue.is_empty()) or (raid_warning_timer > 0.0)


func find_nearest_shelter(from_pos: Vector2, threat_pos: Vector2 = Vector2.ZERO) -> Dictionary:
	# Prefer intact, non-burning civilian buildings (houses, campfire plaza, warehouse, church, tavern, clinic, etc.)
	# Exclude front-line walls, turrets, and barracks so villagers hide safely behind defenses.
	var best: Dictionary = {}
	var best_score := INF
	for bid in buildings.keys():
		var b: Dictionary = buildings[bid]
		var bt: String = str(b["type"])
		if _DEFENSE_BUILDING_SET.has(bt):
			continue
		if bool(b.get("on_fire", false)):
			continue
		var bpos: Vector2 = b["world_pos"]
		var d := from_pos.distance_to(bpos)
		var score := d
		if _PRIORITY_SHELTER_SET.has(bt):
			score -= 90.0
		# Prefer shelters farther away from the active threat so villagers don't run toward enemies
		if threat_pos != Vector2.ZERO:
			var threat_dist := bpos.distance_to(threat_pos)
			score -= clampf(threat_dist * 0.45, 0.0, 220.0)
			if threat_dist < 90.0:
				score += 240.0
		if score < best_score:
			best_score = score
			best = {
				"id": int(bid),
				"pos": bpos,
				"name": str(GameData.BUILDINGS.get(bt, {}).get("name", "建筑")),
			}
	if best.is_empty():
		var safe_pos := get_town_center_pos()
		if threat_pos != Vector2.ZERO:
			var away := (from_pos - threat_pos)
			if away.length() > 1.0:
				safe_pos = from_pos + away.normalized() * 140.0
		return {"id": -1, "pos": safe_pos, "name": "安全区"}
	return best


func find_nearest_villager(from_pos: Vector2, max_range: float) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and v.visible and not bool(v.get("is_hiding")):
			var d := from_pos.distance_to(v.position)
			if d < best_d:
				best_d = d
				best = v
	return best


func find_nearest_building(from_pos: Vector2, prefer_defense: bool = false) -> Dictionary:
	var best: Dictionary = {}
	var best_score := INF
	for b in buildings.values():
		var d := from_pos.distance_to(b["world_pos"])
		var score := d
		if prefer_defense and _DEFENSE_BUILDING_SET.has(str(b["type"])):
			score -= 160.0
		if score < best_score:
			best_score = score
			best = b
	return best


func _rebuild_unlocked_res_ids() -> void:
	_unlocked_res_dirty = false
	_unlocked_res_ids.clear()
	for rid in resource_nodes.keys():
		var rn: Dictionary = resource_nodes[rid]
		if is_cell_unlocked(rn["cell"]):
			_unlocked_res_ids.append(int(rid))


func find_best_resource_node_id(from_pos: Vector2, pref_type: String = "", exclude_ids: Dictionary = {}) -> int:
	if _unlocked_res_dirty:
		_rebuild_unlocked_res_ids()
	var best_id := -1
	var best_score := INF
	var has_stale := false
	for rid in _unlocked_res_ids:
		if exclude_ids.has(rid):
			continue
		if not resource_nodes.has(rid):
			has_stale = true
			continue
		var rn: Dictionary = resource_nodes[rid]
		var d_sq := from_pos.distance_squared_to(rn["world_pos"])
		var score := d_sq - (1960000.0 if bool(rn["priority"]) else 0.0)
		if not pref_type.is_empty():
			var rtype := str(rn["type"])
			if rtype == pref_type or (pref_type == "ore" and (rtype == "gold_ore" or rtype == "crystal")):
				score -= 360000.0
		if score < best_score:
			best_score = score
			best_id = rid
	if has_stale:
		_unlocked_res_ids = _unlocked_res_ids.filter(func(x: int) -> bool: return resource_nodes.has(x))
	return best_id


func find_best_reachable_resource_node_id(score_origin: Vector2, pref_type: String = "", exclude_ids: Dictionary = {}, path_origin: Vector2 = Vector2.INF) -> int:
	if _unlocked_res_dirty:
		_rebuild_unlocked_res_ids()
	var start_pos: Vector2 = score_origin if path_origin == Vector2.INF else path_origin
	var start_cell: Vector2i = _world_to_cell(start_pos)
	var candidates: Array[Dictionary] = []
	var has_stale := false
	for rid in _unlocked_res_ids:
		if exclude_ids.has(rid):
			continue
		if not resource_nodes.has(rid):
			has_stale = true
			continue
		var rn: Dictionary = resource_nodes[rid]
		var d_sq := score_origin.distance_squared_to(rn["world_pos"])
		var score := d_sq - (1960000.0 if bool(rn["priority"]) else 0.0)
		if not pref_type.is_empty():
			var rtype := str(rn["type"])
			if rtype == pref_type or (pref_type == "ore" and (rtype == "gold_ore" or rtype == "crystal")):
				score -= 360000.0
		candidates.append({"id": rid, "score": score, "cell": rn["cell"]})
	if has_stale:
		_unlocked_res_ids = _unlocked_res_ids.filter(func(x: int) -> bool: return resource_nodes.has(x))
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
	var checked: int = 0
	for c in candidates:
		if checked >= 2:
			break
		checked += 1
		var gcell: Vector2i = c["cell"]
		if not HaulRoute.find_route(self, start_cell, gcell, 600).is_empty():
			return int(c["id"])
	return -1


func get_nearest_dropoff_pos(from_pos: Vector2) -> Vector2:
	var best := get_town_center_pos()
	var best_d_sq := from_pos.distance_squared_to(best)
	for bt in ["warehouse", "campfire"]:
		for bid in get_buildings_of_type(bt):
			if not buildings.has(bid):
				continue
			var bpos: Vector2 = buildings[bid]["world_pos"]
			var d_sq := from_pos.distance_squared_to(bpos)
			if d_sq < best_d_sq:
				best_d_sq = d_sq
				best = bpos
	return best


func get_home_rest_pos(from_pos: Vector2) -> Vector2:
	var best := get_town_center_pos()
	var best_d_sq := INF
	for bt in ["house", "tavern", "campfire"]:
		for bid in get_buildings_of_type(bt):
			if not buildings.has(bid):
				continue
			var bpos: Vector2 = buildings[bid]["world_pos"]
			var d_sq := from_pos.distance_squared_to(bpos)
			if d_sq < best_d_sq:
				best_d_sq = d_sq
				best = bpos
	return best


func pick_random_production_building() -> Dictionary:
	var list: Array[Dictionary] = []
	for b in buildings.values():
		var bdef: Dictionary = GameData.BUILDINGS[b["type"]]
		if bdef.has("produce_type"):
			list.append(b)
	if list.is_empty():
		return {}
	return list[randi() % list.size()]


func _is_near_building_type(wpos: Vector2, btype: String, rad: float) -> bool:
	var rad_sq := rad * rad
	for bid in get_buildings_of_type(btype):
		if buildings.has(bid) and wpos.distance_squared_to(buildings[bid]["world_pos"]) <= rad_sq:
			return true
	return false


func _spawn_starter_clusters() -> void:
	# Place starter oak grove + berry fringe on the side opposite the main river,
	# and a compact stone/iron/gold outcrop along an adjacent dry flank.
	var away_dir := (-_river_perp if _river_offset >= 0.0 else _river_perp).normalized()
	var flank_dir := _river_dir.normalized()

	var grove_center := Vector2i(int(round(away_dir.x * 6.0)), int(round(away_dir.y * 6.0)))
	var grove_plan: Array = [
		["wood", Vector2i(0, 0), 32],
		["wood", Vector2i(1, 0), 30],
		["wood", Vector2i(-1, 1), 30],
		["wood", Vector2i(0, -1), 28],
		["wood", Vector2i(1, 1), 28],
		["berry", Vector2i(-1, -1), 24],
		["berry", Vector2i(2, 0), 24],
	]
	for item in grove_plan:
		var cell: Vector2i = grove_center + (item[1] as Vector2i)
		var bt := get_terrain_at(cell)
		if bt != 1 and bt != 3 and not occupancy.has(cell):
			_spawn_resource_node(str(item[0]), cell, int(item[2]))

	var ore_center := Vector2i(int(round((flank_dir.x * 5.8 + away_dir.x * 2.2))), int(round((flank_dir.y * 5.8 + away_dir.y * 2.2))))
	var ore_plan: Array = [
		["stone", Vector2i(0, 0), 30],
		["stone", Vector2i(1, 0), 28],
		["ore", Vector2i(0, 1), 32],
		["ore", Vector2i(-1, 1), 30],
		["gold_ore", Vector2i(1, -1), 26],
	]
	for item in ore_plan:
		var cell: Vector2i = ore_center + (item[1] as Vector2i)
		var bt := get_terrain_at(cell)
		if bt != 1 and bt != 3 and not occupancy.has(cell):
			_spawn_resource_node(str(item[0]), cell, int(item[2]))


func _is_near_natural_water(wpos: Vector2, tile_rad: int = 3) -> bool:
	var cell := _world_to_cell(wpos)
	for dr in range(-tile_rad, tile_rad + 1):
		for dc in range(-tile_rad, tile_rad + 1):
			if get_terrain_at(Vector2i(cell.x + dc, cell.y + dr)) == 1:
				return true
	return false


func _is_near_water_or_well(wpos: Vector2) -> bool:
	for bid in get_buildings_of_type("well"):
		if buildings.has(bid) and wpos.distance_squared_to(buildings[bid]["world_pos"]) <= 48400.0:
			return true
	return _is_near_natural_water(wpos, 3)


func _is_near_resource(wpos: Vector2, rtype: String, rad: float) -> bool:
	var rad_sq := rad * rad
	var center_c := _cell_to_chunk(_world_to_cell(wpos))
	var cr := int(ceil(rad / float(GameData.CHUNK_SIZE * GameData.TILE_SIZE)))
	for dy in range(-cr, cr + 1):
		for dx in range(-cr, cr + 1):
			var cpos := Vector2i(center_c.x + dx, center_c.y + dy)
			if not chunk_resource_ids.has(cpos):
				continue
			for rid in chunk_resource_ids[cpos]:
				if not resource_nodes.has(rid):
					continue
				var rn: Dictionary = resource_nodes[rid]
				if rn["type"] == rtype and wpos.distance_squared_to(rn["world_pos"]) <= rad_sq:
					return true
	return false


func _count_buildings(btype: String) -> int:
	return get_buildings_of_type(btype).size()


func _respawn_wild_resources(max_add: int = 6) -> void:
	if chunks.is_empty():
		return
	var chunk_keys := chunks.keys()
	var added := 0
	var cs := GameData.CHUNK_SIZE
	for _i in range(max_add * 10):
		if added >= max_add:
			break
		var cpos: Vector2i = chunk_keys[randi() % chunk_keys.size()]
		var cell := Vector2i(cpos.x * cs + randi() % cs, cpos.y * cs + randi() % cs)
		if occupancy.has(cell):
			continue
		var btype := get_terrain_at(cell)
		if btype == 1 or btype == 3:
			continue
		if Vector2(float(cell.x), float(cell.y)).length() < 5.0:
			continue
		var rtype := ""
		match btype:
			0:
				var fn := noise_forest.get_noise_2d(float(cell.x), float(cell.y))
				if _is_adjacent_to_water_raw(cell):
					continue
				if fn > 0.16:
					rtype = "wood" if randf() < 0.80 else "berry"
				elif fn > 0.02:
					rtype = "berry"
			2:
				var on := noise_ore.get_noise_2d(float(cell.x), float(cell.y))
				if on > 0.28:
					rtype = "ore"
				elif on < -0.35:
					rtype = "gold_ore"
				elif on > 0.06:
					rtype = "stone"
			4:
				var on4 := noise_ore.get_noise_2d(float(cell.x), float(cell.y))
				if on4 > 0.18:
					rtype = "crystal"
				elif on4 < -0.28:
					rtype = "gold_ore"
			5:
				var on5 := noise_ore.get_noise_2d(float(cell.x), float(cell.y))
				if on5 > 0.18:
					rtype = "ore" if randf() < 0.65 else "gold_ore"
		if rtype.is_empty():
			continue
		_spawn_resource_node(rtype, cell, randi_range(22, 34))
		added += 1


# --- Research & Technology Tree ---

func has_tech(tech_id: String) -> bool:
	return researched_techs.has(tech_id)


func are_tech_prereqs_met(tech_id: String) -> bool:
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tech_id, {})
	if tdef.is_empty():
		return false
	var prereqs: Array = tdef.get("prereqs", [])
	for pid in prereqs:
		if not has_tech(str(pid)):
			return false
	return true


func get_building_required_tech_id(btype: String) -> String:
	var bdef: Dictionary = GameData.BUILDINGS.get(btype, {})
	return str(bdef.get("requires_tech", ""))


func is_building_unlocked(btype: String) -> bool:
	var req := get_building_required_tech_id(btype)
	if req.is_empty():
		return true
	return has_tech(req)


func get_academy_total_levels() -> int:
	var total := 0
	for bid in get_buildings_of_type("academy"):
		if buildings.has(bid) and not bool(buildings[bid].get("on_fire", false)):
			total += int(buildings[bid].get("level", 1))
	return total


func get_research_speed_mult() -> float:
	var total_lv := get_academy_total_levels()
	if total_lv <= 0:
		return 0.0
	return (1.0 + float(total_lv - 1) * 0.35) * get_policy_scholarship_mult()


func can_start_research(tech_id: String) -> Dictionary:
	if not GameData.TECHNOLOGIES.has(tech_id):
		return {"ok": false, "short_reason": "无效科技"}
	if has_tech(tech_id):
		return {"ok": false, "short_reason": "已完成"}
	if get_academy_total_levels() <= 0:
		return {"ok": false, "short_reason": "需建研究院"}
	if not active_research.is_empty():
		return {"ok": false, "short_reason": "已有研发中"}
	if not are_tech_prereqs_met(tech_id):
		return {"ok": false, "short_reason": "需前置科技"}
	var tdef: Dictionary = GameData.TECHNOLOGIES[tech_id]
	if not has_enough_resources(tdef.get("cost", {})):
		return {"ok": false, "short_reason": "资源不足"}
	return {"ok": true, "short_reason": "开始研发"}


func start_research(tech_id: String) -> bool:
	var chk := can_start_research(tech_id)
	if not bool(chk["ok"]):
		show_alert("无法开始研发：%s" % str(chk["short_reason"]), Color(1.0, 0.52, 0.35), 2.8)
		return false
	var tdef: Dictionary = GameData.TECHNOLOGIES[tech_id]
	var cost: Dictionary = tdef.get("cost", {})
	if not _consume_resources(cost):
		return false
	active_research = {
		"id": tech_id,
		"elapsed": 0.0,
		"duration": float(tdef.get("duration", 20.0)),
	}
	SfxManager.play_sfx("build", 0.05, -2.0)
	show_alert("研究院启动新课题：【%s】！" % str(tdef["name"]), Color(0.55, 0.94, 1.0), 4.0)
	_refresh_hud()
	_save_checkpoint()
	return true


func cancel_research() -> void:
	if active_research.is_empty():
		return
	var tid: String = str(active_research["id"])
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tid, {})
	var cost: Dictionary = tdef.get("cost", {})
	for k in cost.keys():
		var refund := int(floor(float(cost[k]) * 0.5))
		if refund > 0:
			add_resource(str(k), refund, get_nearest_building_pos("academy", get_town_center_pos()))
	active_research.clear()
	SfxManager.play_sfx("demolish", 0.06, -4.0)
	show_alert("已取消研发【%s】，退还 50%% 物资。" % str(tdef.get("name", "")), Color(1.0, 0.78, 0.42), 3.2)
	_refresh_hud()


func _tick_research(dt: float) -> void:
	if active_research.is_empty():
		if research_status_bar != null:
			research_status_bar.visible = false
		return

	var spd := get_research_speed_mult()
	var tid: String = str(active_research["id"])
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tid, {})
	if tdef.is_empty():
		active_research.clear()
		return

	var dur := maxf(1.0, float(active_research.get("duration", 20.0)))
	if spd > 0.0:
		active_research["elapsed"] = float(active_research.get("elapsed", 0.0)) + dt * spd

	var elapsed := clampf(float(active_research.get("elapsed", 0.0)), 0.0, dur)
	if research_status_bar != null:
		research_status_bar.visible = true
		research_progress.value = (elapsed / dur) * 100.0
		if spd <= 0.0:
			research_status_label.text = "研发暂停：%s (需研究院)" % str(tdef["name"])
		else:
			var rem := maxf(0.0, (dur - elapsed) / spd)
			research_status_label.text = "研发中：%s (剩余 %ds)" % [str(tdef["name"]), int(ceil(rem))]

	if elapsed >= dur:
		_complete_research(tid)


func _complete_research(tech_id: String) -> void:
	researched_techs[tech_id] = true
	active_research.clear()
	var tdef: Dictionary = GameData.TECHNOLOGIES.get(tech_id, {})
	var tname: String = str(tdef.get("name", tech_id))
	var apos := get_nearest_building_pos("academy", get_town_center_pos())

	# Retroactive upgrades on existing buildings / guards
	if tech_id == "tech_masonry":
		for b in buildings.values():
			var bdef: Dictionary = GameData.BUILDINGS.get(b["type"], {})
			var lv := int(b.get("level", 1))
			var old_max := maxf(1.0, float(b["max_hp"]))
			var new_max := float(bdef.get("max_hp", 100)) * (1.0 + float(lv - 1) * 0.55) * 1.30
			var hp_gain := maxf(0.0, new_max - old_max)
			b["max_hp"] = new_max
			b["hp"] = minf(new_max, float(b["hp"]) + hp_gain)
			_update_building_hp_visual(b)
	elif tech_id == "tech_radiant_beacon":
		for g in guards:
			if is_instance_valid(g) and not g.is_queued_for_deletion():
				g.max_hp *= 1.30
				g.hp = minf(g.max_hp, g.hp * 1.30)
				if g.has_method("_update_hp_bar"):
					g._update_hp_bar()

	_recalc_caps()
	_refresh_build_bar()
	_refresh_hud()
	_check_milestones()
	if tech_tree_modal != null and tech_tree_modal.is_open():
		tech_tree_modal.refresh()

	SfxManager.play_sfx("celebrate")
	_spawn_floating_text("科技突破：%s!" % tname, apos + Vector2(0, -36), Color(0.55, 1.0, 0.85))
	var unlock_b: String = str(tdef.get("unlocks_building", ""))
	if not unlock_b.is_empty() and GameData.BUILDINGS.has(unlock_b):
		var ub_name := str(GameData.BUILDINGS[unlock_b]["name"])
		show_alert("★ 科技研发完成：【%s】！已解锁高级建筑【%s】！" % [tname, ub_name], Color(0.45, 1.0, 0.82), 7.0)
	else:
		show_alert("★ 科技研发完成：【%s】— %s" % [tname, str(tdef.get("short_effect", ""))], Color(0.45, 1.0, 0.82), 6.5)
	_save_checkpoint()


func _toggle_tech_tree_modal(focus_tech_id: String = "") -> void:
	if tech_tree_modal == null:
		return
	SfxManager.play_sfx("click")
	if tech_tree_modal.is_open() and focus_tech_id.is_empty():
		tech_tree_modal.close()
	else:
		if event_inbox_modal != null and event_inbox_modal.is_open():
			event_inbox_modal.close()
		tech_tree_modal.open(focus_tech_id)


# --- Market Trading ---

# --- Territory Prestige & Noble Rank Progression ---

func get_rank_prod_mult() -> float:
	var rdef: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
	return 1.0 + float(rdef.get("prod_mult", 0.0))


func get_rank_tax_mult() -> float:
	var rdef: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
	return 1.0 + float(rdef.get("tax_mult", 0.0))


func _sync_rank_territory_radius() -> void:
	var rdef: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
	var target_r: float = 385.0 + float(rdef.get("radius_bonus", 0.0))
	for z in territory_zones:
		if int(z.get("bid", 0)) == -1:
			z["radius"] = target_r
			_mark_territory_dirty()
			return
	territory_zones.insert(0, {"pos": get_town_center_pos(), "radius": target_r, "bid": -1})
	_mark_territory_dirty()


func get_prestige_breakdown() -> Dictionary:
	var pop_pts: int = villagers.size() * 14
	var building_pts: int = 0
	for b in buildings.values():
		var lv: int = int(b.get("level", 1))
		building_pts += 10 + (lv - 1) * 14
	var happiness_pts: int = int(round(maxf(0.0, morale - 40.0) * 1.5))
	var defense_pts: int = raids_repelled * 35
	var order_pts: int = earned_prestige
	var total: int = pop_pts + building_pts + happiness_pts + defense_pts + order_pts
	return {
		"pop_pts": pop_pts,
		"building_pts": building_pts,
		"happiness_pts": happiness_pts,
		"defense_pts": defense_pts,
		"order_pts": order_pts,
		"total": total,
	}


func can_promote_rank() -> Dictionary:
	if noble_rank_index >= GameData.NOBLE_RANKS.size() - 1:
		return {"ok": false, "is_max": true}
	var next_def: Dictionary = GameData.get_noble_rank_def(noble_rank_index + 1)
	var bd: Dictionary = get_prestige_breakdown()
	var total_p: int = int(bd["total"])
	var ok_p: bool = total_p >= int(next_def["req_prestige"])
	var ok_pop: bool = villagers.size() >= int(next_def["req_pop"])
	var ok_mor: bool = int(round(morale)) >= int(next_def["req_morale"])
	return {
		"ok": ok_p and ok_pop and ok_mor,
		"is_max": false,
		"next_def": next_def,
		"ok_prestige": ok_p,
		"ok_pop": ok_pop,
		"ok_morale": ok_mor,
	}


func promote_noble_rank() -> bool:
	var check: Dictionary = can_promote_rank()
	if not bool(check.get("ok", false)):
		SfxManager.play_sfx("click", 0.05, -2.0)
		return false
	noble_rank_index += 1
	var rdef: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
	_sync_rank_territory_radius()
	_recalc_caps()
	var center_pos := get_town_center_pos()
	_ensure_chunks_around(center_pos, 3, 18)

	var r_gold: int = int(rdef.get("reward_gold", 0))
	var r_bp: int = int(rdef.get("reward_blueprint", 0))
	if r_gold > 0:
		add_resource("gold", r_gold, center_pos + Vector2(-18, -22))
	if r_bp > 0:
		add_resource("blueprint", r_bp, center_pos + Vector2(18, -22))

	_spawn_blast_fx(center_pos, 180.0, Color(1.0, 0.88, 0.32, 1.0), 0.75)
	_spawn_heart_particles(center_pos, 10, Color(1.0, 0.88, 0.36, 1.0))
	_spawn_floating_text("★ 晋升爵位：%s ★" % str(rdef["title"]), center_pos + Vector2(0, -46), Color(1.0, 0.94, 0.42))
	_trigger_campfire_celebration("普天同庆！领主正式受封【%s】，领地疆界大幅扩张，获赐 %d 金币与 %d 蓝图！" % [str(rdef["title"]), r_gold, r_bp])
	SfxManager.play_sfx("celebrate")
	_save_checkpoint()
	_refresh_hud()
	return true


func _toggle_noble_rank_modal() -> void:
	if noble_rank_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if noble_rank_modal.is_open():
		noble_rank_modal.close()
	else:
		if caravan_market_modal != null and caravan_market_modal.is_open():
			caravan_market_modal.close()
		if pastoral_modal != null and pastoral_modal.is_open():
			pastoral_modal.close()
		if tech_tree_modal != null and tech_tree_modal.is_open():
			tech_tree_modal.close()
		if hero_garrison_modal != null and hero_garrison_modal.is_open():
			hero_garrison_modal.close()
		if event_inbox_modal != null and event_inbox_modal.is_open():
			event_inbox_modal.close()
		noble_rank_modal.open()


# --- Dynamic Market & Wandering Caravan System ---

func _refresh_market_prices(decay_supply: bool = true) -> void:
	var s_idx := clampi(season_index, 0, 3)
	for item_def in GameData.DYNAMIC_MARKET_ITEMS:
		var item_id: String = str(item_def["id"])
		var sbias_arr: Array = item_def.get("season_bias", [1.0, 1.0, 1.0, 1.0])
		var sbias: float = float(sbias_arr[s_idx])
		var shift: float = float(market_supply_shift.get(item_id, 0.0))
		if decay_supply:
			shift *= 0.65
			if absf(shift) < 0.01:
				shift = 0.0
			market_supply_shift[item_id] = shift
		var noise_v: float = randf_range(-0.10, 0.10)
		var mult: float = clampf(sbias + shift + noise_v, 0.70, 1.50)
		market_price_mults[item_id] = snappedf(mult, 0.01)
		if mult >= 1.12:
			market_price_trends[item_id] = 1
		elif mult <= 0.90:
			market_price_trends[item_id] = -1
		else:
			market_price_trends[item_id] = 0


func get_market_quote(item_id: String) -> Dictionary:
	var item_def: Dictionary = GameData.get_dynamic_market_item(item_id)
	if item_def.is_empty():
		return {"unit_qty": 1, "buy_price": 10, "sell_price": 0, "mult": 1.0, "trend": 0}
	var mult: float = float(market_price_mults.get(item_id, 1.0))
	var trend: int = int(market_price_trends.get(item_id, 0))
	var buy_p: int = maxi(4, int(round(float(item_def["base_buy"]) * mult)))
	var base_sell: int = int(item_def.get("base_sell", 0))
	var sell_p: int = maxi(2, int(round(float(base_sell) * mult))) if base_sell > 0 else 0
	return {
		"unit_qty": int(item_def["unit_qty"]),
		"buy_price": buy_p,
		"sell_price": sell_p,
		"mult": mult,
		"trend": trend,
	}


func market_buy_item(item_id: String) -> bool:
	var quote: Dictionary = get_market_quote(item_id)
	var buy_p: int = int(quote["buy_price"])
	var qty: int = int(quote["unit_qty"])
	if int(resources.get("gold", 0)) < buy_p:
		show_alert("金币不足，无法采购！", Color(1.0, 0.45, 0.32), 2.5)
		return false
	resources["gold"] = int(resources["gold"]) - buy_p
	var dock_pos := _get_caravan_dock_pos()
	add_resource(item_id, qty, dock_pos)
	var cur_shift: float = float(market_supply_shift.get(item_id, 0.0))
	market_supply_shift[item_id] = clampf(cur_shift + 0.06, -0.25, 0.25)
	var new_m: float = clampf(float(market_price_mults.get(item_id, 1.0)) + 0.05, 0.70, 1.50)
	market_price_mults[item_id] = snappedf(new_m, 0.01)
	market_price_trends[item_id] = 1 if new_m >= 1.12 else (-1 if new_m <= 0.90 else 0)
	SfxManager.play_sfx("resource")
	_refresh_hud()
	return true


func market_sell_item(item_id: String) -> bool:
	var quote: Dictionary = get_market_quote(item_id)
	var sell_p: int = int(quote["sell_price"])
	var qty: int = int(quote["unit_qty"])
	if sell_p <= 0 or int(resources.get(item_id, 0)) < qty:
		show_alert("库存不足，无法出售！", Color(1.0, 0.45, 0.32), 2.5)
		return false
	resources[item_id] = maxi(0, int(resources[item_id]) - qty)
	var dock_pos := _get_caravan_dock_pos()
	add_resource("gold", sell_p, dock_pos)
	var cur_shift: float = float(market_supply_shift.get(item_id, 0.0))
	market_supply_shift[item_id] = clampf(cur_shift - 0.06, -0.25, 0.25)
	var new_m: float = clampf(float(market_price_mults.get(item_id, 1.0)) - 0.05, 0.70, 1.50)
	market_price_mults[item_id] = snappedf(new_m, 0.01)
	market_price_trends[item_id] = 1 if new_m >= 1.12 else (-1 if new_m <= 0.90 else 0)
	SfxManager.play_sfx("resource")
	_refresh_hud()
	return true


func _get_caravan_dock_pos() -> Vector2:
	if has_building_type("market"):
		var mpos := get_nearest_building_pos("market", get_town_center_pos())
		return mpos + Vector2(54.0, 26.0)
	return get_town_center_pos() + Vector2(106.0, 56.0)


func _ensure_caravan_visual() -> void:
	if caravan_node != null and is_instance_valid(caravan_node):
		return
	caravan_node = Node2D.new()
	caravan_node.z_index = 6
	caravan_node.visible = false
	entities_root.add_child(caravan_node)

	var spr := Sprite2D.new()
	spr.texture = load("res://assets/sprites/caravan_wagon.png")
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var s_scale := 58.0 / maxf(1.0, float(spr.texture.get_height()))
	spr.scale = Vector2(s_scale, s_scale)
	spr.offset = Vector2(0, -10)
	caravan_node.add_child(spr)

	caravan_label = Label.new()
	caravan_label.text = "流浪商队"
	caravan_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caravan_label.position = Vector2(-60, -54)
	caravan_label.custom_minimum_size = Vector2(120, 0)
	caravan_label.add_theme_font_size_override("font_size", 11)
	caravan_label.add_theme_color_override("font_color", Color(1.0, 0.94, 0.48))
	caravan_label.add_theme_color_override("font_outline_color", Color(0.08, 0.04, 0.02, 0.95))
	caravan_label.add_theme_constant_override("outline_size", 3)
	caravan_node.add_child(caravan_label)


func _sync_caravan_visual() -> void:
	_ensure_caravan_visual()
	caravan_world_pos = _get_caravan_dock_pos()
	caravan_node.visible = caravan_active
	caravan_node.position = caravan_world_pos


func _generate_caravan_orders() -> Array[Dictionary]:
	var pool: Array[Dictionary] = []
	var fallback_pool: Array[Dictionary] = []
	for tpl in GameData.CARAVAN_ORDER_TEMPLATES:
		var min_r: int = int(tpl.get("min_rank", 0))
		if min_r > noble_rank_index + 1:
			continue
		var seasons: Array = tpl.get("seasons", [0, 1, 2, 3])
		if seasons.has(season_index):
			pool.append(tpl)
		else:
			fallback_pool.append(tpl)
	pool.shuffle()
	fallback_pool.shuffle()
	var count := 3 if (noble_rank_index >= 1 or caravan_visit_count >= 2) else 2
	var out: Array[Dictionary] = []
	var used_ids: Dictionary = {}
	for src in [pool, fallback_pool]:
		for tpl in src:
			if out.size() >= count:
				break
			var tid: String = str(tpl["id"])
			if used_ids.has(tid):
				continue
			used_ids[tid] = true
			var oid := next_caravan_order_id
			next_caravan_order_id += 1
			out.append({
				"id": oid,
				"template_id": tid,
				"title": str(tpl["title"]),
				"desc": str(tpl["desc"]),
				"req": (tpl["req"] as Dictionary).duplicate(),
				"reward_gold": int(tpl["reward_gold"]),
				"reward_prestige": int(tpl["reward_prestige"]),
				"completed": false,
			})
	return out


func _spawn_caravan_visit() -> void:
	caravan_active = true
	caravan_visit_count += 1
	caravan_timer = CARAVAN_STAY_DURATION
	caravan_orders = _generate_caravan_orders()
	_sync_caravan_visual()
	_spawn_blast_fx(caravan_world_pos, 68.0, Color(1.0, 0.88, 0.35, 1.0), 0.55)
	_spawn_floating_text("流浪商队抵达!", caravan_world_pos + Vector2(0, -40), Color(1.0, 0.92, 0.45))
	SfxManager.play_sfx("celebrate")
	show_alert("【流浪商队抵达】第 %d 批远行商队携 %d 份高额限时订单停靠集市！按 [M] 或点击商队马车查看订单！" % [caravan_visit_count, caravan_orders.size()], Color(1.0, 0.90, 0.42), 6.5)


func _depart_caravan_visit() -> void:
	caravan_active = false
	caravan_timer = CARAVAN_INTERVAL
	caravan_orders.clear()
	_sync_caravan_visual()
	loaded_schema_version = 8
	save_extensions.clear()
	event_state = _make_default_event_state(total_days_survived, false)
	show_alert("流浪商队已启程离开边境小镇，下一批商队预计 %d 秒后再度来访。" % int(CARAVAN_INTERVAL), Color(0.75, 0.88, 0.98), 4.0)


func _tick_caravan(dt: float) -> void:
	caravan_timer -= dt
	if caravan_active:
		if caravan_timer <= 0.0:
			_depart_caravan_visit()
	else:
		if caravan_timer <= 0.0:
			_spawn_caravan_visit()


func count_ready_caravan_orders() -> int:
	if not caravan_active:
		return 0
	var c := 0
	for ord in caravan_orders:
		if not bool(ord.get("completed", false)) and has_enough_resources(ord.get("req", {})):
			c += 1
	return c


func complete_caravan_order(order_id: int) -> bool:
	if not caravan_active:
		return false
	for i in range(caravan_orders.size()):
		var ord: Dictionary = caravan_orders[i]
		if int(ord["id"]) != order_id:
			continue
		if bool(ord.get("completed", false)):
			return false
		var req: Dictionary = ord.get("req", {})
		if not _consume_resources(req):
			show_alert("库存不足，无法交付该商队订单！", Color(1.0, 0.45, 0.32), 2.5)
			return false
		ord["completed"] = true
		var r_gold: int = get_policy_caravan_gold(int(ord.get("reward_gold", 100)))
		var r_prest: int = int(ord.get("reward_prestige", 20))
		add_resource("gold", r_gold, caravan_world_pos + Vector2(-12, -16))
		earned_prestige += r_prest
		_spawn_floating_text("+%d金 +%d声望★" % [r_gold, r_prest], caravan_world_pos + Vector2(0, -44), Color(1.0, 0.92, 0.38))
		_spawn_heart_particles(caravan_world_pos, 5, Color(1.0, 0.88, 0.36, 1.0))
		SfxManager.play_sfx("celebrate")

		var all_done := true
		for o2 in caravan_orders:
			if not bool(o2.get("completed", false)):
				all_done = false
				break
		if all_done:
			earned_prestige += 15
			show_alert("商队订单【%s】已交付！全单清空额外奖励 +15 领地声望！" % str(ord["title"]), Color(0.55, 0.98, 0.68), 5.0)
		else:
			show_alert("成功交付商队订单【%s】：获得 +%d 金币 与 +%d 领地声望！" % [str(ord["title"]), r_gold, r_prest], Color(0.55, 0.98, 0.68), 4.5)
		_save_checkpoint()
		_refresh_hud()
		return true
	return false


func _open_caravan_market_modal(tab_idx: int = -1) -> void:
	if caravan_market_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if caravan_market_modal.is_open() and tab_idx == -1:
		caravan_market_modal.close()
	else:
		if noble_rank_modal != null and noble_rank_modal.is_open():
			noble_rank_modal.close()
		if pastoral_modal != null and pastoral_modal.is_open():
			pastoral_modal.close()
		if tech_tree_modal != null and tech_tree_modal.is_open():
			tech_tree_modal.close()
		if hero_garrison_modal != null and hero_garrison_modal.is_open():
			hero_garrison_modal.close()
		if event_inbox_modal != null and event_inbox_modal.is_open():
			event_inbox_modal.close()
		caravan_market_modal.open(tab_idx if tab_idx >= 0 else (0 if caravan_active else 1))


func _execute_trade(trade_def: Dictionary) -> void:
	var give_cost: Dictionary = trade_def["give"]
	var get_rew: Dictionary = trade_def["get"]
	if not _consume_resources(give_cost):
		show_alert("交易物资不足！", Color(1.0, 0.45, 0.35), 2.5)
		return
	var mpos := get_nearest_building_pos("market", get_town_center_pos())
	for k in get_rew.keys():
		add_resource(k, int(get_rew[k]), mpos)
	SfxManager.play_sfx("celebrate", 0.05, -3.0)
	show_alert("商队交易完成：【%s】！" % str(trade_def["title"]), Color(0.55, 0.98, 0.68), 3.0)
	_refresh_hud()


# --- Expeditions ---

func _launch_expedition(exp_def: Dictionary) -> void:
	if not active_expedition.is_empty():
		show_alert("当前已有探险小队正在野外探索中！", Color(0.95, 0.75, 0.35), 3.0)
		return
	var cf: int = int(exp_def["cost_food"])
	var cw: int = int(exp_def["cost_water"])
	if int(resources["food"]) < cf or int(resources["water"]) < cw:
		show_alert("补给不足！需要 %d 生粮与 %d 水源。" % [cf, cw], Color(1.0, 0.45, 0.35), 3.0)
		return

	resources["food"] -= cf
	resources["water"] -= cw

	var sent_indices: Array[int] = []
	for idx in range(villagers.size()):
		if sent_indices.size() >= 2:
			break
		var v: Node2D = villagers[idx]
		if is_instance_valid(v) and not v.is_child() and v.state != v.State.ON_EXPEDITION:
			v.send_on_expedition()
			sent_indices.append(idx)

	var hero_b := get_hero_expedition_bonuses()
	var eff_dur := maxf(8.0, float(exp_def["duration"]) / float(hero_b["speed_mult"]))
	var base_sr := 0.92
	var risk_str: String = str(exp_def.get("risk", "低风险"))
	if risk_str == "中风险":
		base_sr = 0.82
	elif risk_str == "高风险":
		base_sr = 0.70
	var eff_sr := clampf(base_sr + float(hero_b["success_bonus"]), 0.70, 1.0)

	active_expedition = {
		"id": exp_def["id"],
		"name": exp_def["name"],
		"risk": risk_str,
		"time_left": eff_dur,
		"duration": eff_dur,
		"villager_indices": sent_indices,
		"rewards": exp_def["rewards"],
		"villager_chance": clampf(float(exp_def["villager_chance"]) + float(hero_b["villager_bonus"]), 0.0, 0.98),
		"loot_mult": float(hero_b["loot_mult"]),
		"success_rate": eff_sr,
	}
	expedition_modal.visible = false
	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	show_alert("探险小队在队长「%s」(Lv.%d)指挥下前往【%s】！预计 %d 秒后凯旋（成功率 %d%%）。" % [GameData.HERO_NAME, hero_level, exp_def["name"], int(ceil(eff_dur)), int(round(eff_sr * 100.0))], Color(0.45, 0.9, 1.0), 5.0)
	_refresh_hud()


func _tick_expedition(dt: float) -> void:
	if active_expedition.is_empty():
		if expedition_status_bar != null:
			expedition_status_bar.visible = false
		return

	active_expedition["time_left"] = float(active_expedition["time_left"]) - dt
	if expedition_status_bar != null:
		expedition_status_bar.visible = true
		var dur: float = maxf(1.0, float(active_expedition["duration"]))
		var left: float = maxf(0.0, float(active_expedition["time_left"]))
		expedition_progress.value = (1.0 - left / dur) * 100.0
		expedition_status_label.text = "探险中：%s (剩余 %ds)" % [active_expedition["name"], int(ceil(left))]

	if float(active_expedition["time_left"]) <= 0.0:
		_complete_expedition()


func _complete_expedition() -> void:
	var exp_name: String = str(active_expedition["name"])
	var risk_str: String = str(active_expedition.get("risk", "低风险"))
	var rewards: Dictionary = active_expedition["rewards"]
	var loot_mult: float = float(active_expedition.get("loot_mult", 1.0))
	var sr: float = float(active_expedition.get("success_rate", 1.0))
	var full_success := randf() <= sr
	var final_mult := loot_mult if full_success else (loot_mult * 0.65)
	var spawn_pos := get_nearest_building_pos("expedition_guild", get_town_center_pos())

	for idx in active_expedition["villager_indices"]:
		if idx >= 0 and idx < villagers.size() and is_instance_valid(villagers[idx]):
			villagers[idx].return_from_expedition(spawn_pos)

	var reward_parts: Array[String] = []
	for k in rewards.keys():
		var amt := maxi(1, int(round(float(int(rewards[k])) * final_mult)))
		add_resource(k, amt, spawn_pos + Vector2(randf_range(-24, 24), randf_range(-24, 24)))
		reward_parts.append("+%d%s" % [amt, GameData.get_resource_name(k)])

	if full_success and randf() < float(active_expedition.get("villager_chance", 0.4)) and villagers.size() < get_pop_cap():
		var vname := GameData.VILLAGER_NAMES[(villagers.size() + villagers_lost) % GameData.VILLAGER_NAMES.size()]
		_spawn_villager(vname, spawn_pos)
		reward_parts.append("营救新村民【%s】" % vname)

	var exp_hero_xp := 45 if risk_str == "低风险" else (75 if risk_str == "中风险" else 115)
	var exp_guard_xp := 30 if risk_str == "低风险" else (50 if risk_str == "中风险" else 75)
	award_combat_xp(exp_hero_xp, exp_guard_xp, spawn_pos)
	reward_parts.append("英雄+%d经验" % exp_hero_xp)

	expeditions_completed += 1
	active_expedition.clear()
	SfxManager.play_sfx("celebrate")
	if full_success:
		show_alert("探险队从【%s】大获全胜而归：%s！" % [exp_name, "、".join(reward_parts)], Color(0.45, 1.0, 0.78), 6.5)
	else:
		show_alert("探险队在【%s】遭遇强敌险胜撤回（升级队长装备可提至100%%成功率）：%s！" % [exp_name, "、".join(reward_parts)], Color(1.0, 0.82, 0.45), 6.5)
	_check_milestones()
	_save_checkpoint()


# --- Milestones ---

func _check_milestones() -> void:
	var newly_done := false
	for m in GameData.MILESTONES:
		var mid: String = str(m["id"])
		if completed_milestones.has(mid):
			continue
		var ok := false
		match mid:
			"m_survival_base":
				ok = _count_buildings("house") >= 1 and _count_buildings("farm") >= 1 and _count_buildings("well") >= 1
			"m_food_chain":
				ok = _count_buildings("windmill") >= 1 and _count_buildings("bakery") >= 1
			"m_happy_town":
				var hap_cnt := int(_count_buildings("tailor") >= 1) + int(_count_buildings("tavern") >= 1) + int(_count_buildings("church") >= 1)
				ok = hap_cnt >= 2
			"m_academy":
				ok = _count_buildings("academy") >= 1 and researched_techs.size() >= 1
			"m_defense_line":
				ok = _count_buildings("watchtower") >= 1 and (_count_buildings("frost_tower") >= 1 or _count_buildings("repair_pylon") >= 1) and _count_buildings("wall") >= 2
			"m_iron_age":
				ok = _count_buildings("smelter") >= 1 and _count_buildings("blacksmith") >= 1 and int(resources.get("tools", 0)) >= 1
			"m_expand":
				ok = _count_buildings("beacon") >= 1 and _count_buildings("barracks") >= 1
			"m_frontier_city":
				ok = _count_buildings("ballista") >= 1 and _count_buildings("workshop") >= 1 and raids_repelled >= 4
		if ok:
			completed_milestones[mid] = true
			newly_done = true
			var rew: Dictionary = m["reward"]
			for k in rew.keys():
				if k == "new_villager":
					var vname := GameData.VILLAGER_NAMES[(villagers.size() + villagers_lost) % GameData.VILLAGER_NAMES.size()]
					_spawn_villager(vname, get_town_center_pos())
				else:
					add_resource(k, int(rew[k]), get_town_center_pos())
			SfxManager.play_sfx("celebrate")
			show_alert("★ 达成拓荒目标【%s】！获得奖励：%s" % [m["title"], m["reward_text"]], Color(1.0, 0.9, 0.35), 6.0)
	if newly_done:
		_update_milestone_ui()
		_save_checkpoint()


func _update_milestone_ui() -> void:
	if milestone_title == null:
		return
	var arrow := " ▴" if _milestone_expanded else " ▾"
	for m in GameData.MILESTONES:
		if not completed_milestones.has(m["id"]):
			var title_str := str(m["title"])
			milestone_title.text = "目标：" + title_str
			milestone_desc.text = str(m["desc"])
			milestone_reward.text = "奖励：" + str(m["reward_text"])
			if milestone_toggle_btn != null:
				milestone_toggle_btn.text = "★ " + title_str + arrow
			return
	milestone_title.text = "无尽边境霸主！"
	milestone_desc.text = "全部里程碑已达成，继续向无尽荒野扩张你的钢铁之城吧！"
	milestone_reward.text = "无尽生存沙盒"
	if milestone_toggle_btn != null:
		milestone_toggle_btn.text = "★ 无尽边境霸主" + arrow


# --- Weather Particles (Camera-relative for infinite world) ---

func _init_weather_particles() -> void:
	weather_particles.clear()
	var autumn_palette: Array[Color] = [
		Color(0.98, 0.76, 0.20, 0.88),
		Color(0.95, 0.50, 0.16, 0.90),
		Color(0.86, 0.24, 0.14, 0.88),
		Color(0.76, 0.36, 0.14, 0.86),
	]
	for i in range(96):
		var depth := randf_range(0.55, 1.35)
		weather_particles.append({
			"pos": camera.position + Vector2(randf_range(-740, 740), randf_range(-440, 440)),
			"vel": Vector2(randf_range(-18, 24), randf_range(26, 56)),
			"size": randf_range(2.6, 5.4) * depth,
			"depth": depth,
			"phase": randf_range(0.0, TAU),
			"sway": randf_range(12.0, 28.0),
			"leaf_col": autumn_palette[i % autumn_palette.size()],
			"col": Color(1.0, 0.85, 0.90, 0.72),
		})


func _tick_weather(dt: float) -> void:
	weather_fade_alpha = minf(1.0, weather_fade_alpha + dt * 0.65)
	var cpos := camera.position
	var hw := 780.0 / maxf(0.45, camera.zoom.x)
	var hh := 470.0 / maxf(0.45, camera.zoom.y)
	var wtype: String = str(GameData.SEASONS[season_index]["weather"])
	var t_sec := Time.get_ticks_msec() * 0.001
	var is_dusk := day_progress > 0.60

	for wp in weather_particles:
		var pos: Vector2 = wp["pos"]
		var vel: Vector2 = wp["vel"]
		var depth: float = float(wp.get("depth", 1.0))
		var phase: float = float(wp.get("phase", 0.0))
		var sway: float = float(wp.get("sway", 18.0))

		if drought_timer > 0.0:
			wp["col"] = Color(1.0, 0.60, 0.22, 0.68)
			pos += Vector2(vel.x * 0.5 + sin(t_sec * 2.2 + phase) * 10.0, -vel.y * 0.45) * depth * dt
		elif wtype == "petals":
			wp["col"] = Color(1.0, 0.80, 0.88, 0.76)
			pos += Vector2(vel.x * 0.75 + sin(t_sec * 2.0 + phase) * sway, vel.y * 0.52) * depth * dt
		elif wtype == "sunmotes":
			if is_dusk:
				# Fireflies drifting lazily with gentle figure-8 motion
				wp["col"] = Color(0.92, 1.0, 0.48, 0.88)
				pos += Vector2(sin(t_sec * 1.4 + phase) * 22.0, cos(t_sec * 1.1 + phase) * 16.0 - 6.0) * depth * dt
			else:
				# Warm summer breeze carrying sunlit pollen diagonally
				wp["col"] = Color(1.0, 0.96, 0.68, 0.56)
				pos += Vector2(26.0 + vel.x * 0.35, sin(t_sec * 1.8 + phase) * 12.0 - vel.y * 0.14) * depth * dt
		elif wtype == "leaves":
			# Autumn: diagonal golden/crimson leaves drifting with gentle sway
			wp["col"] = wp.get("leaf_col", Color(0.95, 0.56, 0.22, 0.86))
			var wind_x := 30.0 + sin(t_sec * 1.9 + phase) * sway
			pos += Vector2(vel.x * 0.85 + wind_x, vel.y * 0.82) * depth * dt
		else: # snow
			# Winter: multi-depth crisp pixel snowflakes
			var a_snow := 0.58 if depth < 0.85 else (0.82 if depth < 1.05 else 0.96)
			wp["col"] = Color(0.92, 0.97, 1.0, a_snow)
			var gust := -54.0 if blizzard_timer > 0.0 else (-16.0 + sin(t_sec * 1.6 + phase) * 14.0)
			var fall := vel.y * (1.75 if blizzard_timer > 0.0 else 1.15)
			pos += Vector2(vel.x * 0.5 + gust, fall) * depth * dt

		if pos.y > cpos.y + hh: pos.y = cpos.y - hh
		if pos.y < cpos.y - hh: pos.y = cpos.y + hh
		if pos.x > cpos.x + hw: pos.x = cpos.x - hw
		if pos.x < cpos.x - hw: pos.x = cpos.x + hw
		wp["pos"] = pos


# --- Save / Load via PillowfortStorage ---

func _build_save_dict() -> Dictionary:
	var b_list: Array = []
	for b in buildings.values():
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
	for v in villagers:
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
	for c in active_commissions:
		c_list.append(c.duplicate())

	var co_list: Array = []
	for co in caravan_orders:
		co_list.append(co.duplicate(true))

	return {
		"schemaVersion": maxi(8, loaded_schema_version),
		"world_seed": world_seed,
		"difficulty": GameData.selected_difficulty,
		"resources": resources.duplicate(),
		"specialty_crops": specialty_crops.duplicate(),
		"morale": snappedf(morale, 0.1),
		"tax_rate_index": tax_rate_index,
		"wave_number": wave_number,
		"year": year,
		"season_index": season_index,
		"day_in_season": day_in_season,
		"total_days_survived": total_days_survived,
		"villager_count": v_list.size(),
		"villagers_data": v_list,
		"active_commissions": c_list,
		"next_commission_id": next_commission_id,
		"noble_rank_index": noble_rank_index,
		"earned_prestige": earned_prestige,
		"caravan_active": caravan_active,
		"caravan_timer": snappedf(caravan_timer, 0.1),
		"caravan_visit_count": caravan_visit_count,
		"next_caravan_order_id": next_caravan_order_id,
		"caravan_orders": co_list,
		"market_price_mults": market_price_mults.duplicate(),
		"market_price_trends": market_price_trends.duplicate(),
		"market_supply_shift": market_supply_shift.duplicate(),
		"raids_repelled": raids_repelled,
		"villagers_lost": villagers_lost,
		"expeditions_completed": expeditions_completed,
		"completed_milestones": completed_milestones.duplicate(),
		"researched_techs": researched_techs.duplicate(),
		"active_research": active_research.duplicate(),
		"hero_level": hero_level,
		"hero_xp": hero_xp,
		"hero_weapon_tier": hero_weapon_tier,
		"hero_armor_tier": hero_armor_tier,
		"garrison_level": garrison_level,
		"garrison_xp": garrison_xp,
		"guard_gear_tier": guard_gear_tier,
		"buildings": b_list,
		"extensions": _build_extensions_save_dict(),
	}


func _setup_auto_save() -> void:
	_unsub_auto_save = PillowfortStorage.on_auto_save(func(_reason: String) -> Dictionary:
		if is_game_over:
			return {}
		return {GameData.SAVE_KEY: _build_save_dict()}
	, {"intervalMs": 15000})


func _save_checkpoint() -> void:
	if is_game_over:
		return
	PillowfortStorage.set_value(GameData.SAVE_KEY, _build_save_dict())


func _hydrate_from_save(data: Dictionary) -> void:
	loaded_schema_version = maxi(7, int(data.get("schemaVersion", 7)))
	_init_noise(int(data.get("world_seed", 202612)))
	_reset_landmarks_state()
	_reset_pet_state()
	_reset_neighborhood_cache()
	_suppress_landmark_alerts = true
	_settlement_ready = false
	GameData.selected_difficulty = clampi(int(data.get("difficulty", 1)), 0, 2)
	territory_zones = [{"pos": get_town_center_pos(), "radius": 385.0, "bid": -1}]
	_mark_territory_dirty()

	if data.get("resources") is Dictionary:
		var rdict: Dictionary = data["resources"]
		for k in resources.keys():
			resources[k] = int(rdict.get(k, resources[k]))
	if data.get("specialty_crops") is Dictionary:
		var scdict: Dictionary = data["specialty_crops"]
		for sk in specialty_crops.keys():
			specialty_crops[sk] = int(scdict.get(sk, 0))
	morale = clampf(float(data.get("morale", 80.0)), 10.0, 100.0)
	tax_rate_index = clampi(int(data.get("tax_rate_index", 1)), 0, 2)
	wave_number = maxi(0, int(data.get("wave_number", 0)))
	year = maxi(1, int(data.get("year", 1)))
	season_index = clampi(int(data.get("season_index", 0)), 0, 3)
	day_in_season = clampi(int(data.get("day_in_season", 1)), 1, DAYS_PER_SEASON)
	total_days_survived = maxi(1, int(data.get("total_days_survived", 1)))
	raids_repelled = maxi(0, int(data.get("raids_repelled", 0)))
	villagers_lost = maxi(0, int(data.get("villagers_lost", 0)))
	expeditions_completed = maxi(0, int(data.get("expeditions_completed", 0)))
	hero_level = clampi(int(data.get("hero_level", 1)), 1, GameData.HERO_MAX_LEVEL)
	hero_xp = maxi(0, int(data.get("hero_xp", 0)))
	hero_weapon_tier = clampi(int(data.get("hero_weapon_tier", 0)), 0, GameData.HERO_WEAPONS.size() - 1)
	hero_armor_tier = clampi(int(data.get("hero_armor_tier", 0)), 0, GameData.HERO_ARMORS.size() - 1)
	garrison_level = clampi(int(data.get("garrison_level", 1)), 1, GameData.GARRISON_MAX_LEVEL)
	garrison_xp = maxi(0, int(data.get("garrison_xp", 0)))
	guard_gear_tier = clampi(int(data.get("guard_gear_tier", 0)), 0, GameData.GUARD_GEAR_TIERS.size() - 1)
	if data.get("completed_milestones") is Dictionary:
		completed_milestones = (data["completed_milestones"] as Dictionary).duplicate()
	researched_techs.clear()
	if data.get("researched_techs") is Dictionary:
		for tk in (data["researched_techs"] as Dictionary).keys():
			if GameData.TECHNOLOGIES.has(str(tk)):
				researched_techs[str(tk)] = true
	active_research.clear()
	if data.get("active_research") is Dictionary:
		var ar: Dictionary = data["active_research"]
		var arid := str(ar.get("id", ""))
		if not arid.is_empty() and GameData.TECHNOLOGIES.has(arid) and not researched_techs.has(arid):
			active_research = {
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
				var bid := _spawn_building(btype, cell, true, lv)
				if bid != -1 and buildings.has(bid):
					buildings[bid]["hp"] = float(item.get("hp", buildings[bid]["max_hp"]))
					buildings[bid]["target_mode"] = clampi(int(item.get("target_mode", 0)), 0, 2)
					if btype == "farm":
						var scrop := str(item.get("crop_id", GameData.get_default_crop_for_season(season_index)))
						if GameData.SEASONAL_CROPS.has(scrop):
							buildings[bid]["crop_id"] = scrop
						buildings[bid]["auto_crop"] = bool(item.get("auto_crop", true))
						_update_farm_crop_badge(buildings[bid])
					_update_building_hp_visual(buildings[bid])
	_refresh_all_wall_connections()
	_hydrate_surfaces_from_data(data)
	_invalidate_all_neighborhood()
	_ensure_neighborhood_cache_ready()
	var had_lm_save: bool = _hydrate_landmarks_from_data(data)

	_ensure_chunks_around(get_town_center_pos(), 2, 30)
	_hydrate_people_state_from_data(data)

	if data.get("villagers_data") is Array and not (data["villagers_data"] as Array).is_empty():
		var vdata: Array = data["villagers_data"]
		var vlen := vdata.size()
		var max_existing_rid: int = 0
		for vd_scan in vdata:
			if vd_scan is Dictionary:
				max_existing_rid = maxi(max_existing_rid, int(vd_scan.get("resident_id", 0)))
		var next_alloc: int = maxi(int(people_state.get("next_id", 1)), max_existing_rid + 1)
		var seen_rids: Dictionary = {}
		for i in range(vlen):
			var vd: Variant = vdata[i]
			if vd is Dictionary:
				var angle := float(i) * TAU / float(maxi(1, vlen))
				var vpos := get_town_center_pos() + Vector2(cos(angle), sin(angle)) * 68.0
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
				var vnode := _spawn_villager(vn, vpos, vt, va, rid, vtalent, vxp, vbirth)
				vnode.gifts_today = clampi(int(vd.get("gifts_today", 0)), 0, 2)
		people_state["next_id"] = maxi(int(people_state.get("next_id", 1)), next_alloc)
	else:
		var vcount := clampi(int(data.get("villager_count", 4)), 1, 30)
		for i in range(vcount):
			var angle := float(i) * TAU / float(vcount)
			var vpos := get_town_center_pos() + Vector2(cos(angle), sin(angle)) * 68.0
			_spawn_villager(GameData.VILLAGER_NAMES[i % GameData.VILLAGER_NAMES.size()], vpos)

	active_commissions.clear()
	next_commission_id = maxi(1, int(data.get("next_commission_id", 1)))
	if data.get("active_commissions") is Array:
		for c in data["active_commissions"]:
			if c is Dictionary and c.has("req_item"):
				active_commissions.append(c.duplicate())
	_ensure_commissions()

	# Hydrate Noble Rank & Prestige
	noble_rank_index = clampi(int(data.get("noble_rank_index", 0)), 0, GameData.NOBLE_RANKS.size() - 1)
	earned_prestige = maxi(0, int(data.get("earned_prestige", 0)))
	_sync_rank_territory_radius()
	_recalc_caps()

	# Hydrate Dynamic Market & Wandering Caravan
	market_price_mults.clear()
	market_price_trends.clear()
	market_supply_shift.clear()
	if data.get("market_price_mults") is Dictionary:
		for mk in (data["market_price_mults"] as Dictionary).keys():
			var mv: float = float((data["market_price_mults"] as Dictionary)[mk])
			if not is_nan(mv) and not is_inf(mv):
				market_price_mults[str(mk)] = clampf(mv, 0.65, 1.55)
	if data.get("market_price_trends") is Dictionary:
		for tk in (data["market_price_trends"] as Dictionary).keys():
			market_price_trends[str(tk)] = clampi(int((data["market_price_trends"] as Dictionary)[tk]), -1, 1)
	if data.get("market_supply_shift") is Dictionary:
		for sk in (data["market_supply_shift"] as Dictionary).keys():
			var sv: float = float((data["market_supply_shift"] as Dictionary)[sk])
			if not is_nan(sv) and not is_inf(sv):
				market_supply_shift[str(sk)] = clampf(sv, -0.25, 0.25)
	if market_price_mults.is_empty():
		_refresh_market_prices(false)

	caravan_active = bool(data.get("caravan_active", false))
	var saved_ct: float = float(data.get("caravan_timer", 18.0))
	if is_nan(saved_ct) or is_inf(saved_ct):
		saved_ct = 18.0
	caravan_timer = clampf(saved_ct, 1.0, CARAVAN_STAY_DURATION)
	caravan_visit_count = maxi(0, int(data.get("caravan_visit_count", 0)))
	next_caravan_order_id = maxi(1, int(data.get("next_caravan_order_id", 1)))
	caravan_orders.clear()
	if data.get("caravan_orders") is Array:
		for ord_v in data["caravan_orders"]:
			if ord_v is Dictionary and ord_v.has("req"):
				caravan_orders.append((ord_v as Dictionary).duplicate(true))
	if caravan_active and caravan_orders.is_empty():
		caravan_orders = _generate_caravan_orders()
	_sync_caravan_visual()
	_hydrate_extensions(data)
	_sync_villager_jobs()
	_hydrate_pet_from_data(data)
	if not had_lm_save:
		_ensure_first_village_if_needed()
	_check_landmark_discoveries(false)
	_suppress_landmark_alerts = false
	_settlement_ready = true
	_sync_visible_resource_chunks(true)
	_sync_town_animals()
	_sync_town_animals()

	var hero_pos := get_nearest_building_pos("barracks", get_town_center_pos()) if has_building_type("barracks") else get_town_center_pos()
	_spawn_hero(hero_pos)

	show_alert("欢迎回到无尽边境！已载入你的第 %d 天拓荒存档。" % total_days_survived, Color(0.45, 0.9, 1.0), 4.5)


# --- HUD & Modals Construction ---

func _make_hud_vsep() -> ColorRect:
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(1, 18)
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep.color = Color(0.56, 0.43, 0.25, 0.42)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep


func _make_res_inline(rkey: String, is_touch: bool, with_name: bool = false) -> HBoxContainer:
	var rbox := HBoxContainer.new()
	rbox.add_theme_constant_override("separation", 4)
	rbox.tooltip_text = GameData.get_resource_name(rkey)
	var icon := TextureRect.new()
	icon.texture = GameData.get_resource_icon(rkey)
	icon.custom_minimum_size = Vector2(17, 17)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	rbox.add_child(icon)
	if with_name:
		var nlbl := Label.new()
		nlbl.text = GameData.get_resource_name(rkey)
		nlbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nlbl.add_theme_font_size_override("font_size", 12)
		nlbl.add_theme_color_override("font_color", Color(0.84, 0.80, 0.72))
		rbox.add_child(nlbl)
	var lbl := Label.new()
	lbl.text = "0"
	lbl.custom_minimum_size = Vector2(22, 0)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if with_name else HORIZONTAL_ALIGNMENT_LEFT
	lbl.add_theme_font_size_override("font_size", 14 if is_touch else 13)
	rbox.add_child(lbl)
	res_labels[rkey] = lbl
	return rbox


func _set_build_drawer_open(is_open: bool) -> void:
	_build_drawer_open = is_open
	if build_drawer != null:
		build_drawer.visible = is_open
	if build_toggle_btn != null:
		UITheme.style_button(build_toggle_btn, "hud_btn_primary" if is_open else "hud_btn")
	if tooltip_panel != null:
		tooltip_panel.offset_bottom = -176 if is_open else -96
		if not is_open and selected_build_id.is_empty() and selected_surface_id.is_empty():
			tooltip_panel.visible = false
	_update_build_active_chip()


func _update_build_active_chip() -> void:
	if build_active_chip == null or build_active_label == null:
		return
	if _build_drawer_open:
		build_active_chip.visible = false
		return
	if demolish_mode:
		build_active_label.text = "拆除模式 · 左键拆建筑(退50%)或地表(需确认且不退料) · 右键/Esc退出"
		build_active_label.add_theme_color_override("font_color", Color(1.0, 0.56, 0.48))
		build_active_chip.visible = true
	elif not selected_surface_id.is_empty() and SurfaceRules.is_valid_surface(selected_surface_id):
		var sname := str(SurfaceRules.SURFACES[selected_surface_id]["name"])
		build_active_label.text = "铺设中：【%s】 · 拖拽拉线(最多20格) · 右键/Esc取消" % sname
		build_active_label.add_theme_color_override("font_color", Color(0.68, 0.98, 0.72))
		build_active_chip.visible = true
	elif not selected_build_id.is_empty() and GameData.BUILDINGS.has(selected_build_id):
		var bname := str(GameData.BUILDINGS[selected_build_id]["name"])
		build_active_label.text = "建造中：【%s】 · 左键放置 · [B]换建筑 · 右键/Esc取消" % bname
		build_active_label.add_theme_color_override("font_color", Color(0.68, 0.98, 0.72))
		build_active_chip.visible = true
	else:
		build_active_chip.visible = false


func _build_hud() -> void:
	var ui_theme := GameData.create_ui_theme()
	var is_touch := DisplayServer.is_touchscreen_available()

	hud_layer = CanvasLayer.new()
	hud_layer.layer = 10
	add_child(hud_layer)

	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.theme = ui_theme
	hud_layer.add_child(root)

	# --- 1A. TOP-LEFT FLOATING RESOURCE ISLAND (Single slim translucent bar) ---
	var top_left_island := PanelContainer.new()
	top_left_island.anchor_left = 0.0
	top_left_island.anchor_right = 0.0
	top_left_island.anchor_top = 0.0
	top_left_island.anchor_bottom = 0.0
	top_left_island.offset_left = 12
	top_left_island.offset_top = 10
	top_left_island.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(top_left_island, "hud_island")
	root.add_child(top_left_island)

	var tl_hb := HBoxContainer.new()
	tl_hb.add_theme_constant_override("separation", 9)
	top_left_island.add_child(tl_hb)

	var primary_res := ["gold", "wood", "stone", "food", "water", "blueprint"]
	for rkey in primary_res:
		tl_hb.add_child(_make_res_inline(rkey, is_touch, false))

	tl_hb.add_child(_make_hud_vsep())

	pop_label = Label.new()
	pop_label.text = "人 4/4"
	pop_label.add_theme_font_size_override("font_size", 13)
	tl_hb.add_child(pop_label)

	happiness_btn = Button.new()
	happiness_btn.text = "幸 80% ▾"
	happiness_btn.focus_mode = Control.FOCUS_NONE
	happiness_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(happiness_btn, "hud_ghost")
	happiness_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		if inventory_popover != null:
			inventory_popover.visible = false
		if happiness_panel != null:
			happiness_panel.visible = not happiness_panel.visible
			_refresh_happiness_panel()
	)
	tl_hb.add_child(happiness_btn)
	morale_label = null

	var inv_btn := Button.new()
	inv_btn.text = "仓库 ▾"
	inv_btn.focus_mode = Control.FOCUS_NONE
	inv_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(inv_btn, "hud_btn")
	inv_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		if happiness_panel != null:
			happiness_panel.visible = false
		if quick_menu_popover != null:
			quick_menu_popover.visible = false
		if inventory_popover != null:
			inventory_popover.visible = not inventory_popover.visible
	)
	tl_hb.add_child(inv_btn)

	# --- 1B. SECONDARY INVENTORY POPOVER (10 processed/lifestyle resources) ---
	inventory_popover = PanelContainer.new()
	inventory_popover.visible = false
	inventory_popover.z_index = 25
	inventory_popover.anchor_left = 0.0
	inventory_popover.anchor_top = 0.0
	inventory_popover.offset_left = 12
	inventory_popover.offset_top = 50
	inventory_popover.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(inventory_popover, "hud_drawer")
	root.add_child(inventory_popover)

	var inv_vb := VBoxContainer.new()
	inv_vb.add_theme_constant_override("separation", 6)
	inventory_popover.add_child(inv_vb)

	var inv_hdr := HBoxContainer.new()
	var inv_title := Label.new()
	inv_title.text = "加工与生活库存"
	inv_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inv_title.add_theme_font_size_override("font_size", 13)
	inv_title.add_theme_color_override("font_color", Color(1.0, 0.90, 0.54))
	var inv_close := Button.new()
	inv_close.text = "×"
	inv_close.custom_minimum_size = Vector2(22, 22)
	inv_close.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(inv_close, "hud_ghost")
	inv_close.pressed.connect(func() -> void: inventory_popover.visible = false)
	inv_hdr.add_child(inv_title)
	inv_hdr.add_child(inv_close)
	inv_vb.add_child(inv_hdr)

	var inv_grid := GridContainer.new()
	inv_grid.columns = 2
	inv_grid.add_theme_constant_override("h_separation", 18)
	inv_grid.add_theme_constant_override("v_separation", 6)
	var extra_res := ["ore", "iron", "tools", "flour", "ration", "wool", "cloth", "clothes", "fruit", "ale"]
	for ekey in extra_res:
		var cell_row := _make_res_inline(ekey, is_touch, true)
		cell_row.custom_minimum_size = Vector2(118, 0)
		inv_grid.add_child(cell_row)
	inv_vb.add_child(inv_grid)

	# --- 1C. TOP-RIGHT FLOATING TIME / SPEED / WAVE ISLAND ---
	var right_col := VBoxContainer.new()
	right_col.anchor_left = 1.0
	right_col.anchor_right = 1.0
	right_col.anchor_top = 0.0
	right_col.anchor_bottom = 0.0
	right_col.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	right_col.offset_right = -12
	right_col.offset_top = 10
	right_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_col.add_theme_constant_override("separation", 6)
	root.add_child(right_col)

	var top_right_island := PanelContainer.new()
	top_right_island.size_flags_horizontal = Control.SIZE_SHRINK_END
	top_right_island.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(top_right_island, "hud_island")
	right_col.add_child(top_right_island)

	var tr_hb := HBoxContainer.new()
	tr_hb.add_theme_constant_override("separation", 6)
	top_right_island.add_child(tr_hb)

	time_label = Label.new()
	time_label.text = "1年春 D1 昼"
	time_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.62))
	time_label.add_theme_font_size_override("font_size", 12)
	tr_hb.add_child(time_label)

	tr_hb.add_child(_make_hud_vsep())

	var speed_box := HBoxContainer.new()
	speed_box.add_theme_constant_override("separation", 2)
	for sp_item in [["⏸", 0.0], ["1x", 1.0], ["2x", 2.0], ["3x", 3.0]]:
		var btn := Button.new()
		btn.text = str(sp_item[0])
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 12)
		UITheme.style_button(btn, "hud_ghost")
		var sp_val: float = float(sp_item[1])
		btn.pressed.connect(func() -> void: _set_time_scale(sp_val))
		speed_box.add_child(btn)
		speed_buttons[sp_val] = btn
	tr_hb.add_child(speed_box)

	tr_hb.add_child(_make_hud_vsep())

	var gear_btn := Button.new()
	gear_btn.text = "⚙"
	gear_btn.focus_mode = Control.FOCUS_NONE
	gear_btn.add_theme_font_size_override("font_size", 15)
	UITheme.style_button(gear_btn, "hud_ghost")
	gear_btn.add_theme_color_override("font_color", Color(0.96, 0.90, 0.76, 1.0))
	gear_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		if inventory_popover != null:
			inventory_popover.visible = false
		if happiness_panel != null:
			happiness_panel.visible = false
		if quick_menu_popover != null:
			quick_menu_popover.visible = not quick_menu_popover.visible
	)
	tr_hb.add_child(gear_btn)

	# Wave slim capsule directly under top-right island
	var wave_island := PanelContainer.new()
	wave_island.size_flags_horizontal = Control.SIZE_SHRINK_END
	wave_island.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(wave_island, "hud_island")
	right_col.add_child(wave_island)

	var wave_hb := HBoxContainer.new()
	wave_hb.add_theme_constant_override("separation", 8)
	wave_island.add_child(wave_hb)

	status_badge_label = Label.new()
	status_badge_label.text = "第1波 (52s)"
	status_badge_label.add_theme_font_size_override("font_size", 12)
	status_badge_label.add_theme_color_override("font_color", Color(0.68, 0.95, 0.78))
	wave_hb.add_child(status_badge_label)

	wave_call_btn = Button.new()
	wave_call_btn.text = "迎敌+金"
	wave_call_btn.focus_mode = Control.FOCUS_NONE
	wave_call_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(wave_call_btn, "hud_btn_active")
	wave_call_btn.pressed.connect(call_next_wave_early)
	wave_hb.add_child(wave_call_btn)

	# Quick Menu Popover (Anchored directly beneath gear button, floating over wave bar!)
	quick_menu_popover = PanelContainer.new()
	quick_menu_popover.visible = false
	quick_menu_popover.z_index = 25
	quick_menu_popover.anchor_left = 1.0
	quick_menu_popover.anchor_right = 1.0
	quick_menu_popover.anchor_top = 0.0
	quick_menu_popover.anchor_bottom = 0.0
	quick_menu_popover.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	quick_menu_popover.offset_right = -12
	quick_menu_popover.offset_top = 50
	quick_menu_popover.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(quick_menu_popover, "hud_drawer")
	root.add_child(quick_menu_popover)

	var qm_vb := VBoxContainer.new()
	qm_vb.add_theme_constant_override("separation", 5)
	quick_menu_popover.add_child(qm_vb)

	var qm_row1 := HBoxContainer.new()
	qm_row1.add_theme_constant_override("separation", 5)
	tax_btn = Button.new()
	tax_btn.text = "税:平税"
	tax_btn.focus_mode = Control.FOCUS_NONE
	tax_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(tax_btn, "hud_btn")
	tax_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		tax_rate_index = (tax_rate_index + 1) % GameData.TAX_RATES.size()
		var tcfg: Dictionary = GameData.TAX_RATES[tax_rate_index]
		show_alert("调整税率为【%s】：%s" % [tcfg["name"], tcfg["desc"]], Color(1.0, 0.9, 0.45), 3.0)
		_refresh_hud()
	)
	qm_row1.add_child(tax_btn)

	var home_btn := Button.new()
	home_btn.text = "回城 [H]"
	home_btn.focus_mode = Control.FOCUS_NONE
	home_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(home_btn, "hud_btn")
	home_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.05, -4.0)
		camera.position = get_town_center_pos()
	)
	qm_row1.add_child(home_btn)

	mute_btn = Button.new()
	mute_btn.text = "音效"
	mute_btn.focus_mode = Control.FOCUS_NONE
	mute_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(mute_btn, "hud_btn")
	mute_btn.pressed.connect(func() -> void:
		SfxManager.set_muted(not SfxManager.muted)
		mute_btn.text = "静音" if SfxManager.muted else "音效"
		UITheme.style_button(mute_btn, "hud_btn_danger" if SfxManager.muted else "hud_btn")
	)
	qm_row1.add_child(mute_btn)
	qm_vb.add_child(qm_row1)

	var qm_row2 := HBoxContainer.new()
	qm_row2.add_theme_constant_override("separation", 5)
	var zoom_out_btn := Button.new()
	zoom_out_btn.text = "缩小 -"
	zoom_out_btn.focus_mode = Control.FOCUS_NONE
	zoom_out_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(zoom_out_btn, "hud_btn")
	zoom_out_btn.pressed.connect(func() -> void:
		var z := clampf(camera.zoom.x * 0.85, 0.50, 1.65)
		camera.zoom = Vector2(z, z)
	)
	qm_row2.add_child(zoom_out_btn)

	var zoom_in_btn := Button.new()
	zoom_in_btn.text = "放大 +"
	zoom_in_btn.focus_mode = Control.FOCUS_NONE
	zoom_in_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(zoom_in_btn, "hud_btn")
	zoom_in_btn.pressed.connect(func() -> void:
		var z := clampf(camera.zoom.x * 1.18, 0.50, 1.65)
		camera.zoom = Vector2(z, z)
	)
	qm_row2.add_child(zoom_in_btn)

	var help_btn := Button.new()
	help_btn.text = "指南"
	help_btn.focus_mode = Control.FOCUS_NONE
	help_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(help_btn, "hud_btn")
	help_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		quick_menu_popover.visible = false
		help_modal.visible = not help_modal.visible
	)
	qm_row2.add_child(help_btn)

	var menu_btn := Button.new()
	menu_btn.text = "系统"
	menu_btn.focus_mode = Control.FOCUS_NONE
	menu_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(menu_btn, "hud_btn_active")
	menu_btn.pressed.connect(func() -> void:
		quick_menu_popover.visible = false
		_toggle_pause_modal()
	)
	qm_row2.add_child(menu_btn)
	qm_vb.add_child(qm_row2)

	# --- 2A. TOP-CENTER FLOATING ALERT BANNER (Always visible even over CaveModal!) ---
	var alert_layer := CanvasLayer.new()
	alert_layer.layer = 30
	alert_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(alert_layer)

	alert_panel = PanelContainer.new()
	alert_panel.visible = false
	alert_panel.anchor_left = 0.5
	alert_panel.anchor_right = 0.5
	alert_panel.anchor_top = 0.0
	alert_panel.anchor_bottom = 0.0
	alert_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	alert_panel.offset_top = 56
	alert_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(alert_panel, "hud_alert")
	alert_label = Label.new()
	alert_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	alert_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	alert_label.custom_minimum_size = Vector2(460, 0)
	alert_label.add_theme_font_size_override("font_size", 13)
	alert_label.add_theme_constant_override("outline_size", 2)
	alert_label.add_theme_color_override("font_outline_color", Color(0.08, 0.03, 0.02, 0.92))
	alert_panel.add_child(alert_label)
	alert_layer.add_child(alert_panel)

	# --- 2B. TOP-LEFT ACTIVE PROGRESS CHIPS (Expedition & Research, hidden when idle) ---
	var mid_left := VBoxContainer.new()
	mid_left.anchor_left = 0.0
	mid_left.anchor_top = 0.0
	mid_left.offset_left = 12
	mid_left.offset_top = 54
	mid_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid_left.add_theme_constant_override("separation", 5)
	root.add_child(mid_left)

	expedition_status_bar = PanelContainer.new()
	expedition_status_bar.visible = false
	expedition_status_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UITheme.style_panel(expedition_status_bar, "hud_island")
	var exp_vb := VBoxContainer.new()
	exp_vb.add_theme_constant_override("separation", 3)
	expedition_status_label = Label.new()
	expedition_status_label.text = "探险中..."
	expedition_status_label.add_theme_color_override("font_color", Color(0.65, 0.95, 1.0))
	expedition_status_label.add_theme_font_size_override("font_size", 12)
	expedition_progress = ProgressBar.new()
	expedition_progress.custom_minimum_size = Vector2(210, 10)
	expedition_progress.show_percentage = false
	exp_vb.add_child(expedition_status_label)
	exp_vb.add_child(expedition_progress)
	expedition_status_bar.add_child(exp_vb)
	mid_left.add_child(expedition_status_bar)

	research_status_bar = PanelContainer.new()
	research_status_bar.visible = false
	research_status_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UITheme.style_panel(research_status_bar, "hud_island")
	var res_vb := VBoxContainer.new()
	res_vb.add_theme_constant_override("separation", 3)
	var res_hdr := HBoxContainer.new()
	res_hdr.add_theme_constant_override("separation", 6)
	research_status_label = Label.new()
	research_status_label.text = "研发中..."
	research_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	research_status_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.52))
	research_status_label.add_theme_font_size_override("font_size", 12)
	var res_open_btn := Button.new()
	res_open_btn.text = "查看"
	res_open_btn.focus_mode = Control.FOCUS_NONE
	res_open_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(res_open_btn, "hud_ghost")
	res_open_btn.pressed.connect(func() -> void: _toggle_tech_tree_modal())
	res_hdr.add_child(research_status_label)
	res_hdr.add_child(res_open_btn)
	research_progress = ProgressBar.new()
	research_progress.custom_minimum_size = Vector2(210, 10)
	research_progress.show_percentage = false
	res_vb.add_child(res_hdr)
	res_vb.add_child(research_progress)
	research_status_bar.add_child(res_vb)
	mid_left.add_child(research_status_bar)

	# --- 3. HAPPINESS POPOVER (Anchored below top-left island) ---
	happiness_panel = PanelContainer.new()
	happiness_panel.visible = false
	happiness_panel.z_index = 25
	happiness_panel.anchor_left = 0.0
	happiness_panel.anchor_top = 0.0
	happiness_panel.offset_left = 180
	happiness_panel.offset_top = 50
	happiness_panel.custom_minimum_size = Vector2(292, 0)
	happiness_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(happiness_panel, "hud_drawer")
	root.add_child(happiness_panel)

	var hvb := VBoxContainer.new()
	hvb.add_theme_constant_override("separation", 6)
	happiness_panel.add_child(hvb)

	var h_hdr := HBoxContainer.new()
	h_hdr.add_theme_constant_override("separation", 6)
	hap_overall_label = Label.new()
	hap_overall_label.text = "镇民幸福度：80%"
	hap_overall_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hap_overall_label.add_theme_font_size_override("font_size", 14)
	hap_overall_label.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
	var h_close := Button.new()
	h_close.text = "×"
	h_close.custom_minimum_size = Vector2(24, 24)
	h_close.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(h_close, "hud_ghost")
	h_close.pressed.connect(func() -> void: happiness_panel.visible = false)
	h_hdr.add_child(hap_overall_label)
	h_hdr.add_child(h_close)
	hvb.add_child(h_hdr)

	hap_effect_label = Label.new()
	hap_effect_label.text = "工作效率 +15% · 税收 +14%"
	hap_effect_label.add_theme_font_size_override("font_size", 12)
	hap_effect_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.56))
	hvb.add_child(hap_effect_label)

	var need_defs := [
		["food_water", "饮食饮水", "麦田·水井·面包房"],
		["clothing", "御寒衣物", "牧羊场→织布坊→裁缝铺"],
		["entertainment", "酒馆娱乐", "果园→酿酒坊→边境酒馆"],
		["faith", "祈祷信仰", "圣钟教堂 (每级庇佑6人)"],
	]
	for nd in need_defs:
		var nid: String = str(nd[0])
		var nbox := VBoxContainer.new()
		nbox.add_theme_constant_override("separation", 2)
		var nrow := HBoxContainer.new()
		var nlbl := Label.new()
		nlbl.text = "%s (%s)" % [str(nd[1]), str(nd[2])]
		nlbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nlbl.add_theme_font_size_override("font_size", 12)
		nlbl.add_theme_color_override("font_color", Color(0.94, 0.92, 0.85))
		var vlbl := Label.new()
		vlbl.text = "80%"
		vlbl.add_theme_font_size_override("font_size", 12)
		vlbl.add_theme_color_override("font_color", Color(0.62, 0.96, 0.72))
		nrow.add_child(nlbl)
		nrow.add_child(vlbl)
		var bar := ProgressBar.new()
		bar.custom_minimum_size = Vector2(260, 9)
		bar.max_value = 100.0
		bar.value = 80.0
		bar.show_percentage = false
		nbox.add_child(nrow)
		nbox.add_child(bar)
		hvb.add_child(nbox)
		hap_bars[nid] = bar
		hap_val_labels[nid] = vlbl

	var htip_pill := PanelContainer.new()
	UITheme.style_panel(htip_pill, "hud_chip")
	hap_tip_label = Label.new()
	hap_tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hap_tip_label.custom_minimum_size = Vector2(256, 0)
	hap_tip_label.add_theme_font_size_override("font_size", 12)
	hap_tip_label.add_theme_color_override("font_color", Color(0.75, 0.94, 1.0))
	htip_pill.add_child(hap_tip_label)
	hvb.add_child(htip_pill)

	# --- 4. BUILDING INSPECTOR (Docked inside right_col under wave bar, hidden until click) ---
	inspector_panel = PanelContainer.new()
	inspector_panel.visible = false
	inspector_panel.custom_minimum_size = Vector2(268, 0)
	inspector_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(inspector_panel, "hud_drawer")
	var ivb := VBoxContainer.new()
	ivb.add_theme_constant_override("separation", 6)

	var ihdr := HBoxContainer.new()
	ihdr.add_theme_constant_override("separation", 6)
	var icon_slot := PanelContainer.new()
	UITheme.style_panel(icon_slot, "hud_chip")
	insp_icon = TextureRect.new()
	insp_icon.custom_minimum_size = Vector2(26, 26)
	insp_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	insp_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	insp_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon_slot.add_child(insp_icon)
	ihdr.add_child(icon_slot)

	insp_title = Label.new()
	insp_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insp_title.add_theme_font_size_override("font_size", 14)
	insp_title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
	ihdr.add_child(insp_title)

	var iclose := Button.new()
	iclose.text = "×"
	iclose.custom_minimum_size = Vector2(24, 24)
	iclose.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(iclose, "hud_ghost")
	iclose.pressed.connect(_close_inspector)
	ihdr.add_child(iclose)
	ivb.add_child(ihdr)

	insp_hp_bar = ProgressBar.new()
	insp_hp_bar.custom_minimum_size = Vector2(0, 9)
	insp_hp_bar.show_percentage = false
	ivb.add_child(insp_hp_bar)

	insp_stats = Label.new()
	insp_stats.custom_minimum_size = Vector2(240, 0)
	insp_stats.add_theme_font_size_override("font_size", 12)
	insp_stats.add_theme_color_override("font_color", Color(0.75, 0.94, 1.0))
	insp_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ivb.add_child(insp_stats)

	var desc_pill := PanelContainer.new()
	UITheme.style_panel(desc_pill, "hud_chip")
	insp_desc = Label.new()
	insp_desc.custom_minimum_size = Vector2(232, 0)
	insp_desc.add_theme_font_size_override("font_size", 12)
	insp_desc.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
	insp_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_pill.add_child(insp_desc)
	ivb.add_child(desc_pill)

	insp_crop_box = VBoxContainer.new()
	insp_crop_box.visible = false
	insp_crop_box.add_theme_constant_override("separation", 4)
	var crop_hdr_row := HBoxContainer.new()
	crop_hdr_row.add_theme_constant_override("separation", 4)
	insp_crop_header = Label.new()
	insp_crop_header.text = "种植作物："
	insp_crop_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insp_crop_header.add_theme_font_size_override("font_size", 12)
	insp_crop_header.add_theme_color_override("font_color", Color(0.68, 0.98, 0.74))
	crop_hdr_row.add_child(insp_crop_header)
	insp_auto_crop_btn = Button.new()
	insp_auto_crop_btn.text = "自动应季:开"
	insp_auto_crop_btn.focus_mode = Control.FOCUS_NONE
	insp_auto_crop_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(insp_auto_crop_btn, "hud_btn_active")
	insp_auto_crop_btn.pressed.connect(func() -> void:
		if selected_building_id != -1:
			toggle_farm_auto_crop(selected_building_id)
	)
	crop_hdr_row.add_child(insp_auto_crop_btn)
	insp_crop_box.add_child(crop_hdr_row)

	var crop_grid := GridContainer.new()
	crop_grid.columns = 2
	crop_grid.add_theme_constant_override("h_separation", 4)
	crop_grid.add_theme_constant_override("v_separation", 4)
	for cid in GameData.SEASONAL_CROP_ORDER:
		var cdef: Dictionary = GameData.SEASONAL_CROPS[cid]
		var cbtn := Button.new()
		cbtn.text = "%s(%s)" % [str(cdef["name"]), str(cdef["season_label"]).left(1)]
		cbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cbtn.focus_mode = Control.FOCUS_NONE
		cbtn.add_theme_font_size_override("font_size", 11)
		UITheme.style_button(cbtn, "hud_btn")
		var crop_key := cid
		cbtn.pressed.connect(func() -> void:
			if selected_building_id != -1:
				set_farm_crop(selected_building_id, crop_key, true)
		)
		crop_grid.add_child(cbtn)
		insp_crop_buttons[cid] = cbtn
	insp_crop_box.add_child(crop_grid)
	ivb.add_child(insp_crop_box)

	insp_action_btn = Button.new()
	insp_action_btn.visible = false
	insp_action_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(insp_action_btn, "hud_btn_active")
	insp_action_btn.pressed.connect(_on_inspector_action)
	ivb.add_child(insp_action_btn)

	insp_target_btn = Button.new()
	insp_target_btn.visible = false
	insp_target_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(insp_target_btn, "hud_btn")
	insp_target_btn.pressed.connect(_cycle_selected_turret_target)
	ivb.add_child(insp_target_btn)

	insp_assign_box = VBoxContainer.new()
	insp_assign_box.visible = false
	insp_assign_box.add_theme_constant_override("separation", 4)
	var worker_pill := PanelContainer.new()
	UITheme.style_panel(worker_pill, "hud_chip")
	var worker_vb := VBoxContainer.new()
	worker_vb.add_theme_constant_override("separation", 2)
	insp_worker_line1 = Label.new()
	insp_worker_line1.custom_minimum_size = Vector2(232, 0)
	insp_worker_line1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	insp_worker_line1.add_theme_font_size_override("font_size", 11)
	insp_worker_line1.add_theme_color_override("font_color", Color(0.95, 0.92, 0.80))
	insp_worker_line2 = Label.new()
	insp_worker_line2.custom_minimum_size = Vector2(232, 0)
	insp_worker_line2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	insp_worker_line2.add_theme_font_size_override("font_size", 11)
	insp_worker_line2.add_theme_color_override("font_color", Color(0.62, 0.96, 0.76))
	worker_vb.add_child(insp_worker_line1)
	worker_vb.add_child(insp_worker_line2)
	worker_pill.add_child(worker_vb)
	insp_assign_box.add_child(worker_pill)

	var assign_btn_row := HBoxContainer.new()
	assign_btn_row.add_theme_constant_override("separation", 4)
	insp_assign_btn = Button.new()
	insp_assign_btn.text = "指定镇民"
	insp_assign_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insp_assign_btn.focus_mode = Control.FOCUS_NONE
	insp_assign_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(insp_assign_btn, "hud_btn")
	insp_assign_btn.pressed.connect(_on_toggle_assign_picker)
	insp_auto_assign_btn = Button.new()
	insp_auto_assign_btn.text = "恢复自动"
	insp_auto_assign_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insp_auto_assign_btn.focus_mode = Control.FOCUS_NONE
	insp_auto_assign_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(insp_auto_assign_btn, "hud_btn")
	insp_auto_assign_btn.pressed.connect(func() -> void:
		if selected_building_id != -1:
			clear_building_assignment(selected_building_id)
	)
	assign_btn_row.add_child(insp_assign_btn)
	assign_btn_row.add_child(insp_auto_assign_btn)
	insp_assign_box.add_child(assign_btn_row)

	insp_assign_picker_vb = VBoxContainer.new()
	insp_assign_picker_vb.visible = false
	insp_assign_picker_vb.add_theme_constant_override("separation", 3)
	insp_assign_box.add_child(insp_assign_picker_vb)

	insp_assign_confirm_box = VBoxContainer.new()
	insp_assign_confirm_box.visible = false
	insp_assign_confirm_box.add_theme_constant_override("separation", 3)
	insp_assign_confirm_lbl = Label.new()
	insp_assign_confirm_lbl.custom_minimum_size = Vector2(232, 0)
	insp_assign_confirm_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	insp_assign_confirm_lbl.add_theme_font_size_override("font_size", 11)
	insp_assign_confirm_lbl.add_theme_color_override("font_color", Color(1.0, 0.78, 0.42))
	insp_assign_confirm_box.add_child(insp_assign_confirm_lbl)
	var conf_row := HBoxContainer.new()
	conf_row.add_theme_constant_override("separation", 4)
	var conf_ok := Button.new()
	conf_ok.text = "确认替换"
	conf_ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	conf_ok.focus_mode = Control.FOCUS_NONE
	conf_ok.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(conf_ok, "hud_btn_primary")
	conf_ok.pressed.connect(func() -> void:
		if selected_building_id != -1 and _pending_assign_rid > 0:
			assign_villager_to_building(_pending_assign_rid, selected_building_id, true)
	)
	var conf_cancel := Button.new()
	conf_cancel.text = "取消"
	conf_cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	conf_cancel.focus_mode = Control.FOCUS_NONE
	conf_cancel.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(conf_cancel, "hud_btn")
	conf_cancel.pressed.connect(func() -> void:
		_pending_assign_rid = -1
		if insp_assign_confirm_box != null:
			insp_assign_confirm_box.visible = false
	)
	conf_row.add_child(conf_ok)
	conf_row.add_child(conf_cancel)
	insp_assign_confirm_box.add_child(conf_row)
	insp_assign_box.add_child(insp_assign_confirm_box)

	ivb.add_child(insp_assign_box)

	insp_upgrade_btn = Button.new()
	insp_upgrade_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(insp_upgrade_btn, "hud_btn_primary")
	insp_upgrade_btn.pressed.connect(_upgrade_selected_building)
	ivb.add_child(insp_upgrade_btn)

	var ibtn_row := HBoxContainer.new()
	ibtn_row.add_theme_constant_override("separation", 6)
	insp_repair_btn = Button.new()
	insp_repair_btn.text = "修缮"
	insp_repair_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insp_repair_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(insp_repair_btn, "hud_btn")
	insp_repair_btn.pressed.connect(_repair_selected_building)
	insp_demolish_btn = Button.new()
	insp_demolish_btn.text = "拆除"
	insp_demolish_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	insp_demolish_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(insp_demolish_btn, "hud_btn_danger")
	insp_demolish_btn.pressed.connect(func() -> void:
		if selected_building_id != -1:
			_demolish_building(selected_building_id)
	)
	ibtn_row.add_child(insp_repair_btn)
	ibtn_row.add_child(insp_demolish_btn)
	ivb.add_child(ibtn_row)

	inspector_panel.add_child(ivb)
	right_col.add_child(inspector_panel)

	# --- 5. FLOATING TOOLTIP & ACTIVE BUILD STATUS CHIP ---
	tooltip_panel = PanelContainer.new()
	tooltip_panel.visible = false
	tooltip_panel.anchor_left = 0.5
	tooltip_panel.anchor_right = 0.5
	tooltip_panel.anchor_top = 1.0
	tooltip_panel.anchor_bottom = 1.0
	tooltip_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	tooltip_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	tooltip_panel.offset_bottom = -96
	tooltip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(tooltip_panel, "hud_drawer")
	var tt_hb := HBoxContainer.new()
	tt_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tt_hb.add_theme_constant_override("separation", 10)
	var tt_icon_slot := PanelContainer.new()
	tt_icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(tt_icon_slot, "hud_chip")
	tooltip_icon = TextureRect.new()
	tooltip_icon.custom_minimum_size = Vector2(32, 32)
	tooltip_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tooltip_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tooltip_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tooltip_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tt_icon_slot.add_child(tooltip_icon)
	tt_hb.add_child(tt_icon_slot)

	var tt_vb := VBoxContainer.new()
	tt_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tt_vb.add_theme_constant_override("separation", 2)
	tooltip_title = Label.new()
	tooltip_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tooltip_title.add_theme_font_size_override("font_size", 14)
	tooltip_title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
	tooltip_cost = Label.new()
	tooltip_cost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tooltip_cost.add_theme_color_override("font_color", Color(0.68, 0.95, 1.0))
	tooltip_cost.add_theme_font_size_override("font_size", 12)
	tooltip_desc = Label.new()
	tooltip_desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tooltip_desc.add_theme_font_size_override("font_size", 12)
	tooltip_desc.add_theme_color_override("font_color", Color(0.95, 0.92, 0.85))
	tt_vb.add_child(tooltip_title)
	tt_vb.add_child(tooltip_cost)
	tt_vb.add_child(tooltip_desc)
	tt_hb.add_child(tt_vb)
	tooltip_panel.add_child(tt_hb)
	root.add_child(tooltip_panel)

	build_active_chip = PanelContainer.new()
	build_active_chip.visible = false
	build_active_chip.anchor_left = 0.5
	build_active_chip.anchor_right = 0.5
	build_active_chip.anchor_top = 1.0
	build_active_chip.anchor_bottom = 1.0
	build_active_chip.grow_horizontal = Control.GROW_DIRECTION_BOTH
	build_active_chip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	build_active_chip.offset_bottom = -64
	build_active_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(build_active_chip, "hud_island")
	build_active_label = Label.new()
	build_active_label.add_theme_font_size_override("font_size", 12)
	build_active_chip.add_child(build_active_label)
	root.add_child(build_active_chip)

	surface_confirm_panel = PanelContainer.new()
	surface_confirm_panel.visible = false
	surface_confirm_panel.anchor_left = 0.5
	surface_confirm_panel.anchor_right = 0.5
	surface_confirm_panel.anchor_top = 1.0
	surface_confirm_panel.anchor_bottom = 1.0
	surface_confirm_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	surface_confirm_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	surface_confirm_panel.offset_bottom = -96
	surface_confirm_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(surface_confirm_panel, "hud_drawer")
	var sc_hb := HBoxContainer.new()
	sc_hb.add_theme_constant_override("separation", 8)
	surface_confirm_label = Label.new()
	surface_confirm_label.text = "确认拆除该地表？（不退还材料）"
	surface_confirm_label.add_theme_font_size_override("font_size", 12)
	surface_confirm_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.52))
	sc_hb.add_child(surface_confirm_label)
	var sc_ok := Button.new()
	sc_ok.text = "确认拆除"
	sc_ok.focus_mode = Control.FOCUS_NONE
	sc_ok.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(sc_ok, "hud_btn_danger")
	sc_ok.pressed.connect(func() -> void:
		if pending_demolish_surface_cell.x < 900000:
			var r: Dictionary = remove_surface_at(pending_demolish_surface_cell, true)
			if not bool(r.get("ok", false)) and not str(r.get("reason", "")).is_empty():
				show_alert(str(r["reason"]), Color(1.0, 0.52, 0.38), 3.0)
	)
	var sc_cancel := Button.new()
	sc_cancel.text = "取消"
	sc_cancel.focus_mode = Control.FOCUS_NONE
	sc_cancel.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(sc_cancel, "hud_btn")
	sc_cancel.pressed.connect(func() -> void:
		pending_demolish_surface_cell = Vector2i(999999, 999999)
		if surface_confirm_panel != null:
			surface_confirm_panel.visible = false
	)
	sc_hb.add_child(sc_ok)
	sc_hb.add_child(sc_cancel)
	surface_confirm_panel.add_child(sc_hb)
	root.add_child(surface_confirm_panel)

	# --- 6A. POP-UP BUILD DRAWER (Hidden by default; toggles via Build button or [B]) ---
	build_drawer = PanelContainer.new()
	build_drawer.visible = false
	build_drawer.anchor_left = 0.5
	build_drawer.anchor_right = 0.5
	build_drawer.anchor_top = 1.0
	build_drawer.anchor_bottom = 1.0
	build_drawer.grow_horizontal = Control.GROW_DIRECTION_BOTH
	build_drawer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	build_drawer.offset_bottom = -64
	build_drawer.custom_minimum_size = Vector2(780, 0)
	build_drawer.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(build_drawer, "hud_drawer")
	root.add_child(build_drawer)

	var bot_vb := VBoxContainer.new()
	bot_vb.add_theme_constant_override("separation", 6)
	build_drawer.add_child(bot_vb)

	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 5)
	bot_vb.add_child(tab_row)

	for cat in GameData.CATEGORIES:
		var cid: String = str(cat["id"])
		var btn := Button.new()
		btn.text = str(cat["name"])
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 12)
		UITheme.style_button(btn, "hud_btn")
		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click")
			selected_category = cid
			_refresh_build_bar()
		)
		tab_row.add_child(btn)
		cat_buttons[cid] = btn

	var tab_spacer := Control.new()
	tab_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_row.add_child(tab_spacer)

	demolish_btn = Button.new()
	demolish_btn.text = "拆除(退50%)"
	demolish_btn.focus_mode = Control.FOCUS_NONE
	demolish_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(demolish_btn, "hud_btn")
	demolish_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		demolish_mode = not demolish_mode
		if demolish_mode:
			selected_build_id = ""
			tooltip_panel.visible = false
			_set_build_drawer_open(false)
		_refresh_build_bar()
		_update_build_active_chip()
	)
	tab_row.add_child(demolish_btn)

	var cancel_btn := Button.new()
	cancel_btn.text = "取消"
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(cancel_btn, "hud_ghost")
	cancel_btn.pressed.connect(_clear_build_selection)
	tab_row.add_child(cancel_btn)

	var close_drawer_btn := Button.new()
	close_drawer_btn.text = "×"
	close_drawer_btn.custom_minimum_size = Vector2(24, 24)
	close_drawer_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(close_drawer_btn, "hud_ghost")
	close_drawer_btn.pressed.connect(func() -> void: _set_build_drawer_open(false))
	tab_row.add_child(close_drawer_btn)

	var build_scroll := ScrollContainer.new()
	build_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	build_scroll.custom_minimum_size = Vector2(760, 58)
	bot_vb.add_child(build_scroll)

	build_grid = HBoxContainer.new()
	build_grid.add_theme_constant_override("separation", 6)
	build_scroll.add_child(build_grid)

	# --- 6B. BOTTOM-CENTER COMPACT FLOATING ACTION DOCK ---
	var center_dock := PanelContainer.new()
	center_dock.anchor_left = 0.5
	center_dock.anchor_right = 0.5
	center_dock.anchor_top = 1.0
	center_dock.anchor_bottom = 1.0
	center_dock.grow_horizontal = Control.GROW_DIRECTION_BOTH
	center_dock.grow_vertical = Control.GROW_DIRECTION_BEGIN
	center_dock.offset_bottom = -12
	center_dock.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(center_dock, "hud_island")
	root.add_child(center_dock)

	var dock_hb := HBoxContainer.new()
	dock_hb.add_theme_constant_override("separation", 6)
	center_dock.add_child(dock_hb)

	build_toggle_btn = Button.new()
	build_toggle_btn.text = "建造 [B]"
	build_toggle_btn.focus_mode = Control.FOCUS_NONE
	build_toggle_btn.custom_minimum_size = Vector2(82, 32)
	build_toggle_btn.add_theme_font_size_override("font_size", 13)
	UITheme.style_button(build_toggle_btn, "hud_btn")
	build_toggle_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		_set_build_drawer_open(not _build_drawer_open)
	)
	dock_hb.add_child(build_toggle_btn)

	dock_hb.add_child(_make_hud_vsep())

	research_btn = Button.new()
	research_btn.text = "科技"
	research_btn.focus_mode = Control.FOCUS_NONE
	research_btn.custom_minimum_size = Vector2(76, 32)
	research_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(research_btn, "hud_btn")
	research_btn.pressed.connect(func() -> void: _toggle_tech_tree_modal())
	dock_hb.add_child(research_btn)

	noble_rank_btn = Button.new()
	noble_rank_btn.text = "村长·0★"
	noble_rank_btn.icon = load("res://assets/sprites/icon_crown.png")
	noble_rank_btn.expand_icon = true
	noble_rank_btn.custom_minimum_size = Vector2(118, 32)
	noble_rank_btn.focus_mode = Control.FOCUS_NONE
	noble_rank_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(noble_rank_btn, "hud_btn")
	noble_rank_btn.pressed.connect(_toggle_noble_rank_modal)
	dock_hb.add_child(noble_rank_btn)

	caravan_market_btn = Button.new()
	caravan_market_btn.text = "集市"
	caravan_market_btn.custom_minimum_size = Vector2(74, 32)
	caravan_market_btn.focus_mode = Control.FOCUS_NONE
	caravan_market_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(caravan_market_btn, "hud_btn")
	caravan_market_btn.pressed.connect(func() -> void: _open_caravan_market_modal())
	dock_hb.add_child(caravan_market_btn)

	villagers_btn = Button.new()
	villagers_btn.text = "镇民(4)"
	villagers_btn.custom_minimum_size = Vector2(74, 32)
	villagers_btn.focus_mode = Control.FOCUS_NONE
	villagers_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(villagers_btn, "hud_btn")
	villagers_btn.pressed.connect(func() -> void: _open_pastoral_modal(0))
	dock_hb.add_child(villagers_btn)

	commissions_btn = Button.new()
	commissions_btn.text = "委托(3)"
	commissions_btn.custom_minimum_size = Vector2(74, 32)
	commissions_btn.focus_mode = Control.FOCUS_NONE
	commissions_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(commissions_btn, "hud_btn")
	commissions_btn.pressed.connect(func() -> void: _open_pastoral_modal(1))
	dock_hb.add_child(commissions_btn)

	inbox_btn = Button.new()
	inbox_btn.text = "信箱"
	inbox_btn.tooltip_text = "查看镇长信箱与来信历史"
	inbox_btn.custom_minimum_size = Vector2(74, 32)
	inbox_btn.focus_mode = Control.FOCUS_NONE
	inbox_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(inbox_btn, "hud_btn")
	inbox_btn.pressed.connect(func() -> void: _open_event_inbox_modal(0))
	dock_hb.add_child(inbox_btn)

	cave_resume_btn = Button.new()
	cave_resume_btn.text = "继续探洞"
	cave_resume_btn.tooltip_text = "打开当前地下矿洞行程或待领战利品"
	cave_resume_btn.custom_minimum_size = Vector2(82, 32)
	cave_resume_btn.focus_mode = Control.FOCUS_NONE
	cave_resume_btn.visible = false
	cave_resume_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(cave_resume_btn, "hud_btn_active")
	cave_resume_btn.pressed.connect(func() -> void: open_cave_modal())
	dock_hb.add_child(cave_resume_btn)

	outpost_btn = Button.new()
	outpost_btn.text = "分镇"
	outpost_btn.tooltip_text = "管理第一座分镇的库存、运输与驻民"
	outpost_btn.custom_minimum_size = Vector2(68, 32)
	outpost_btn.focus_mode = Control.FOCUS_NONE
	outpost_btn.visible = false
	outpost_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(outpost_btn, "hud_btn")
	outpost_btn.pressed.connect(func() -> void: open_outpost_modal())
	dock_hb.add_child(outpost_btn)

	# --- 6C. BOTTOM-LEFT COMPACT MILESTONE CHIP + MINI HERO SKILL POD ---
	var bl_col := VBoxContainer.new()
	bl_col.anchor_left = 0.0
	bl_col.anchor_right = 0.0
	bl_col.anchor_top = 1.0
	bl_col.anchor_bottom = 1.0
	bl_col.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bl_col.offset_left = 12
	bl_col.offset_bottom = -12
	bl_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bl_col.add_theme_constant_override("separation", 6)
	root.add_child(bl_col)

	var m_panel := PanelContainer.new()
	m_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	m_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(m_panel, "hud_island")
	var m_vb := VBoxContainer.new()
	m_vb.add_theme_constant_override("separation", 4)

	milestone_toggle_btn = Button.new()
	milestone_toggle_btn.text = "★ 绝境立足 ▾"
	milestone_toggle_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	milestone_toggle_btn.focus_mode = Control.FOCUS_NONE
	milestone_toggle_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(milestone_toggle_btn, "hud_ghost")
	milestone_toggle_btn.add_theme_color_override("font_color", Color(1.0, 0.90, 0.46))
	milestone_toggle_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		_milestone_expanded = not _milestone_expanded
		if milestone_body_box != null:
			milestone_body_box.visible = _milestone_expanded
		_update_milestone_ui()
	)
	m_vb.add_child(milestone_toggle_btn)

	milestone_body_box = VBoxContainer.new()
	milestone_body_box.visible = false
	milestone_body_box.add_theme_constant_override("separation", 3)
	milestone_title = Label.new()
	milestone_title.visible = false
	milestone_desc = Label.new()
	milestone_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	milestone_desc.custom_minimum_size = Vector2(228, 0)
	milestone_desc.add_theme_font_size_override("font_size", 12)
	milestone_desc.add_theme_color_override("font_color", Color(0.95, 0.92, 0.85))
	var m_rew_pill := PanelContainer.new()
	m_rew_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(m_rew_pill, "hud_chip")
	milestone_reward = Label.new()
	milestone_reward.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	milestone_reward.custom_minimum_size = Vector2(216, 0)
	milestone_reward.add_theme_font_size_override("font_size", 11)
	milestone_reward.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
	m_rew_pill.add_child(milestone_reward)
	milestone_body_box.add_child(milestone_title)
	milestone_body_box.add_child(milestone_desc)
	milestone_body_box.add_child(m_rew_pill)
	m_vb.add_child(milestone_body_box)
	m_panel.add_child(m_vb)
	bl_col.add_child(m_panel)

	hero_skill_bar = PanelContainer.new()
	hero_skill_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	hero_skill_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(hero_skill_bar, "hud_island")
	bl_col.add_child(hero_skill_bar)

	var hsb := HBoxContainer.new()
	hsb.add_theme_constant_override("separation", 5)
	hero_skill_bar.add_child(hsb)

	var hero_prof_btn := Button.new()
	hero_prof_btn.focus_mode = Control.FOCUS_NONE
	hero_prof_btn.custom_minimum_size = Vector2(92, 36)
	hero_prof_btn.tooltip_text = "打开英雄与驻防面板 [G]"
	UITheme.style_button(hero_prof_btn, "hud_ghost")
	hero_prof_btn.pressed.connect(func() -> void: _toggle_hero_garrison_modal())
	var hpb_hb := HBoxContainer.new()
	hpb_hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hpb_hb.add_theme_constant_override("separation", 5)
	hpb_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hpb_icon := TextureRect.new()
	hpb_icon.texture = load("res://assets/sprites/unit_hero.png")
	hpb_icon.custom_minimum_size = Vector2(22, 28)
	hpb_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hpb_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hpb_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	hpb_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hpb_hb.add_child(hpb_icon)
	var hpb_vb := VBoxContainer.new()
	hpb_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hpb_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	hpb_vb.add_theme_constant_override("separation", 2)
	hpb_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero_hud_lv_label = Label.new()
	hero_hud_lv_label.text = "艾伦1"
	hero_hud_lv_label.add_theme_font_size_override("font_size", 11)
	hero_hud_lv_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
	hero_hud_lv_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero_hud_hp_bar = ProgressBar.new()
	hero_hud_hp_bar.custom_minimum_size = Vector2(56, 6)
	hero_hud_hp_bar.show_percentage = false
	hero_hud_hp_bar.value = 100.0
	hero_hud_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hpb_vb.add_child(hero_hud_lv_label)
	hpb_vb.add_child(hero_hud_hp_bar)
	hpb_hb.add_child(hpb_vb)
	hero_prof_btn.add_child(hpb_hb)
	hsb.add_child(hero_prof_btn)
	hero_btn = null

	hero_ww_btn = Button.new()
	hero_ww_btn.text = "Q"
	hero_ww_btn.tooltip_text = "[Q] 旋风斩 · 范围斩击并击退附近敌人"
	hero_ww_btn.icon = load("res://assets/sprites/icon_skill_whirlwind.png")
	hero_ww_btn.expand_icon = true
	hero_ww_btn.custom_minimum_size = Vector2(54, 36)
	hero_ww_btn.focus_mode = Control.FOCUS_NONE
	hero_ww_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(hero_ww_btn, "hud_btn_primary")
	hero_ww_btn.pressed.connect(func() -> void: cast_hero_whirlwind())
	hsb.add_child(hero_ww_btn)

	hero_wc_btn = Button.new()
	hero_wc_btn.text = "E"
	hero_wc_btn.tooltip_text = "[E] 战吼 · 鼓舞全镇卫兵与英雄提升攻速伤害"
	hero_wc_btn.icon = load("res://assets/sprites/icon_skill_warcry.png")
	hero_wc_btn.expand_icon = true
	hero_wc_btn.custom_minimum_size = Vector2(54, 36)
	hero_wc_btn.focus_mode = Control.FOCUS_NONE
	hero_wc_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(hero_wc_btn, "hud_btn_active")
	hero_wc_btn.pressed.connect(func() -> void: cast_hero_warcry())
	hsb.add_child(hero_wc_btn)

	# --- MODAL LAYER ---
	modal_layer = CanvasLayer.new()
	modal_layer.layer = 20
	modal_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(modal_layer)

	tech_tree_modal = TechTreeModal.new()
	tech_tree_modal.build(self, modal_layer, ui_theme)
	hero_garrison_modal = HeroGarrisonModal.new()
	hero_garrison_modal.build(self, modal_layer, ui_theme)
	pastoral_modal = PastoralModal.new()
	pastoral_modal.build(self, modal_layer, ui_theme)
	noble_rank_modal = NobleRankModal.new()
	noble_rank_modal.build(self, modal_layer, ui_theme)
	caravan_market_modal = CaravanMarketModal.new()
	caravan_market_modal.build(self, modal_layer, ui_theme)
	event_inbox_modal = EventInboxModal.new()
	event_inbox_modal.build(self, modal_layer, ui_theme)
	landmark_modal = LandmarkModal.new()
	landmark_modal.build(self, modal_layer, ui_theme)
	pet_modal = PetModal.new()
	pet_modal.build(self, modal_layer, ui_theme)
	museum_modal = MuseumModal.new()
	museum_modal.build(self, modal_layer, ui_theme)
	cave_modal = CaveModal.new()
	cave_modal.build(self, modal_layer, ui_theme)
	outpost_modal = OutpostModal.new()
	outpost_modal.build(self, modal_layer, ui_theme)
	_build_expedition_modal(ui_theme)
	_build_pause_modal(ui_theme)
	_build_help_modal(ui_theme)
	_build_game_over_modal(ui_theme)


func _cycle_selected_turret_target() -> void:
	if selected_building_id == -1 or not buildings.has(selected_building_id):
		return
	var b: Dictionary = buildings[selected_building_id]
	b["target_mode"] = (int(b.get("target_mode", 0)) + 1) % 3
	SfxManager.play_sfx("click")
	_refresh_inspector()


func _refresh_inspector() -> void:
	if inspector_panel == null:
		return
	if selected_building_id == -1 or not buildings.has(selected_building_id):
		inspector_panel.visible = false
		return
	var b: Dictionary = buildings[selected_building_id]
	var btype: String = str(b["type"])
	var bdef: Dictionary = GameData.BUILDINGS[btype]
	var lv: int = int(b.get("level", 1))

	inspector_panel.visible = true
	if insp_icon != null:
		insp_icon.texture = load(str(bdef["sprite"]))
	insp_title.text = "%s (Lv.%d/3)" % [bdef["name"], lv]
	if insp_hp_bar != null:
		insp_hp_bar.max_value = maxf(1.0, float(b["max_hp"]))
		insp_hp_bar.value = float(b["hp"])
	insp_stats.text = "耐久：%d/%d  ·  %s" % [int(b["hp"]), int(b["max_hp"]), str(b.get("status_note", "运转正常"))]
	var nb_info: Dictionary = get_building_neighborhood_info(selected_building_id)
	var nb_srcs: Array = nb_info.get("sources", [])
	if not nb_srcs.is_empty():
		var nb_parts: Array[String] = []
		for src in nb_srcs:
			var sc: Vector2i = src["cell"]
			nb_parts.append("%s(%d,%d 距%d格): %s" % [str(src["label"]), sc.x, sc.y, int(src["dist"]), str(src["effect"])])
		insp_stats.text += "\n邻近：" + "；".join(nb_parts)
	elif btype == "house":
		insp_stats.text += "\n邻近：暂无加成/减益（住宅分 0）"
	insp_desc.text = str(bdef["desc"])

	# Farm seasonal crop selector & irrigation status
	if insp_crop_box != null:
		if btype == "farm":
			insp_crop_box.visible = true
			var cur_crop: String = str(b.get("crop_id", GameData.get_default_crop_for_season(season_index)))
			var is_auto: bool = bool(b.get("auto_crop", true))
			var irrigated: bool = is_building_irrigated(b["world_pos"])
			b["is_irrigated"] = irrigated
			insp_crop_header.text = "作物：%s (%s)" % [GameData.get_item_name(cur_crop), "已灌溉+35%" if irrigated else "未灌溉"]
			insp_crop_header.add_theme_color_override("font_color", Color(0.48, 0.94, 1.0) if irrigated else Color(0.95, 0.90, 0.70))
			insp_auto_crop_btn.text = "自动应季:开" if is_auto else "自动应季:关"
			UITheme.style_button(insp_auto_crop_btn, "compact_active" if is_auto else "compact")
			for cid in insp_crop_buttons.keys():
				var cbtn: Button = insp_crop_buttons[cid]
				var suited: bool = GameData.is_crop_suited_for_season(str(cid), season_index)
				var is_cur: bool = (str(cid) == cur_crop)
				var cdef: Dictionary = GameData.SEASONAL_CROPS[cid]
				cbtn.text = "%s%s" % [str(cdef["name"]), "★" if suited else "(%s)" % str(cdef["season_label"]).left(1)]
				UITheme.style_button(cbtn, "compact_active" if is_cur else "compact")
		else:
			insp_crop_box.visible = false

	# Turret targeting priority selector
	if bool(bdef.get("is_turret", false)):
		insp_target_btn.visible = true
		var tmode := int(b.get("target_mode", 0))
		var tnames := ["最近目标", "优先重甲", "优先攻城/快敌"]
		insp_target_btn.text = "集火策略：%s" % tnames[clampi(tmode, 0, 2)]
	else:
		insp_target_btn.visible = false

	_refresh_inspector_worker_section(selected_building_id, btype)

	# Contextual action button
	insp_action_btn.visible = true
	if bool(b["on_fire"]):
		insp_action_btn.text = "紧急泼水灭火 (5水源)"
		UITheme.style_button(insp_action_btn, "danger")
	elif btype == "notice_board":
		var rcnt := count_ready_commissions()
		insp_action_btn.text = "查看镇民委托 (%d项可交)" % rcnt if rcnt > 0 else "打开镇民委托告示牌"
		UITheme.style_button(insp_action_btn, "primary" if rcnt > 0 else "gold")
	elif btype == "farm":
		insp_action_btn.text = "打开四季作物仓 (出售/查看)"
		UITheme.style_button(insp_action_btn, "gold")
	elif btype == "academy":
		insp_action_btn.text = "打开科技研发树"
		UITheme.style_button(insp_action_btn, "gold")
	elif btype == "blacksmith":
		insp_action_btn.text = "铁匠锻造：英雄与卫兵装备"
		UITheme.style_button(insp_action_btn, "gold")
	elif btype == "barracks":
		insp_action_btn.text = "查看驻军与英雄养成"
		UITheme.style_button(insp_action_btn, "gold")
	elif btype == "market":
		insp_action_btn.text = "开启商队订单与动态市场 [M]" if caravan_active else "打开动态市场与商队 [M]"
		UITheme.style_button(insp_action_btn, "gold")
	elif btype == "expedition_guild":
		insp_action_btn.text = "派遣野外探险队"
		UITheme.style_button(insp_action_btn, "gold")
	elif btype == "campfire":
		insp_action_btn.text = "举办篝火庆典"
		UITheme.style_button(insp_action_btn, "gold")
	else:
		insp_action_btn.visible = false

	# Upgrade button
	if lv >= 3:
		insp_upgrade_btn.text = "已达最高等级 (Lv.3)"
		insp_upgrade_btn.disabled = true
	else:
		var ucost := GameData.get_upgrade_cost(btype, lv)
		insp_upgrade_btn.text = "升级 Lv.%d (%s)" % [lv + 1, _format_cost_short(ucost)]
		insp_upgrade_btn.disabled = not has_enough_resources(ucost)

	# Repair button
	var needs_rep := float(b["hp"]) < float(b["max_hp"]) * 0.99
	insp_repair_btn.disabled = not needs_rep
	insp_repair_btn.text = "修缮 (6木4石)" if needs_rep else "完好"


func _on_inspector_action() -> void:
	if selected_building_id == -1 or not buildings.has(selected_building_id):
		return
	var b: Dictionary = buildings[selected_building_id]
	if bool(b["on_fire"]):
		if int(resources["water"]) >= 5:
			resources["water"] -= 5
			extinguish_building(selected_building_id, false)
		else:
			show_alert("水源不足（需要 5 水源）！", Color(1.0, 0.45, 0.3), 2.5)
	elif b["type"] == "notice_board":
		_open_pastoral_modal(1)
	elif b["type"] == "farm":
		_open_pastoral_modal(2)
	elif b["type"] == "academy":
		_toggle_tech_tree_modal()
	elif b["type"] == "blacksmith" or b["type"] == "barracks":
		_toggle_hero_garrison_modal()
	elif b["type"] == "market":
		_open_caravan_market_modal(0 if caravan_active else 1)
	elif b["type"] == "expedition_guild":
		_open_expedition_modal()
	elif b["type"] == "campfire":
		if celebration_buff_timer <= 0.0:
			_trigger_campfire_celebration("村民们围着篝火欢聚一堂，士气大振！")
		else:
			show_alert("庆典buff仍在生效中！", Color(1.0, 0.88, 0.45), 2.5)


func _build_expedition_modal(ui_theme: Theme) -> void:
	expedition_modal = ColorRect.new()
	expedition_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	expedition_modal.color = Color(0.03, 0.02, 0.02, 0.68)
	expedition_modal.visible = false
	expedition_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	expedition_modal.theme = ui_theme
	modal_layer.add_child(expedition_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	expedition_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(590, 0)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var hdr := HBoxContainer.new()
	var title := Label.new()
	title.text = "探险营地 — 派遣野外与洞窟探险队"
	UITheme.style_title_label(title, 22, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(close_btn, "compact_danger")
	close_btn.pressed.connect(func() -> void: expedition_modal.visible = false)
	hdr.add_child(title)
	hdr.add_child(close_btn)
	vb.add_child(hdr)
	vb.add_child(UITheme.make_divider())

	var exp_hero_pill := PanelContainer.new()
	UITheme.style_panel(exp_hero_pill, "pill")
	expedition_hero_bonus_label = Label.new()
	expedition_hero_bonus_label.text = "队长「艾伦」Lv.1 指挥加成：速度 +0% · 战利品 +0% · 成功率 +0%"
	expedition_hero_bonus_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	expedition_hero_bonus_label.add_theme_font_size_override("font_size", 12)
	expedition_hero_bonus_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.50))
	exp_hero_pill.add_child(expedition_hero_bonus_label)
	vb.add_child(exp_hero_pill)

	expedition_list_box = VBoxContainer.new()
	expedition_list_box.add_theme_constant_override("separation", 8)
	vb.add_child(expedition_list_box)

	for exp_def in GameData.EXPEDITIONS:
		var row_panel := PanelContainer.new()
		UITheme.style_panel(row_panel, "card")
		var rhb := HBoxContainer.new()
		rhb.add_theme_constant_override("separation", 12)
		row_panel.add_child(rhb)

		var info_vb := VBoxContainer.new()
		info_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vb.add_theme_constant_override("separation", 3)
		var ename := Label.new()
		ename.text = "%s  [%s · %d秒]" % [exp_def["name"], exp_def["risk"], int(exp_def["duration"])]
		ename.add_theme_font_size_override("font_size", 15)
		ename.add_theme_color_override("font_color", Color(0.58, 0.96, 1.0))
		var edesc := Label.new()
		edesc.text = str(exp_def["desc"])
		edesc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		edesc.add_theme_font_size_override("font_size", 13)
		var ecost := Label.new()
		ecost.text = "消耗：%d 小麦, %d 水源" % [int(exp_def["cost_food"]), int(exp_def["cost_water"])]
		ecost.add_theme_font_size_override("font_size", 12)
		ecost.add_theme_color_override("font_color", Color(1.0, 0.84, 0.52))
		info_vb.add_child(ename)
		info_vb.add_child(edesc)
		info_vb.add_child(ecost)
		rhb.add_child(info_vb)

		var go_btn := Button.new()
		go_btn.text = "派遣小队"
		go_btn.focus_mode = Control.FOCUS_NONE
		go_btn.custom_minimum_size = Vector2(104, 44)
		UITheme.style_button(go_btn, "primary")
		var captured_exp: Dictionary = exp_def
		go_btn.pressed.connect(func() -> void: _launch_expedition(captured_exp))
		rhb.add_child(go_btn)

		expedition_list_box.add_child(row_panel)


func _build_pause_modal(ui_theme: Theme) -> void:
	pause_modal = ColorRect.new()
	pause_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pause_modal.color = Color(0.03, 0.02, 0.02, 0.68)
	pause_modal.visible = false
	pause_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	pause_modal.theme = ui_theme
	modal_layer.add_child(pause_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pause_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(360, 0)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var title := Label.new()
	title.text = "边境营地菜单"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.style_title_label(title, 24, Color(1.0, 0.92, 0.48), 4)
	vb.add_child(title)
	vb.add_child(UITheme.make_divider())

	var resume_btn := Button.new()
	resume_btn.text = "继续游玩"
	resume_btn.custom_minimum_size = Vector2(0, 44)
	resume_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(resume_btn, "primary")
	resume_btn.pressed.connect(_toggle_pause_modal)
	vb.add_child(resume_btn)

	var save_btn := Button.new()
	save_btn.text = "立即保存进度"
	save_btn.custom_minimum_size = Vector2(0, 42)
	save_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(save_btn, "gold")
	save_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		_save_checkpoint()
		show_alert("拓荒进度已安全保存！", Color(0.45, 0.95, 0.65), 3.0)
		_toggle_pause_modal()
	)
	vb.add_child(save_btn)

	var restart_btn := Button.new()
	restart_btn.text = "重新开局（新种子）"
	restart_btn.custom_minimum_size = Vector2(0, 42)
	restart_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(restart_btn, "wood")
	restart_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		get_tree().paused = false
		GameData.pending_load_save = false
		get_tree().change_scene_to_file("res://scenes/main.tscn")
	)
	vb.add_child(restart_btn)

	var title_btn := Button.new()
	title_btn.text = "保存并返回主菜单"
	title_btn.custom_minimum_size = Vector2(0, 42)
	title_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(title_btn, "danger")
	title_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		_save_checkpoint()
		get_tree().paused = false
		get_tree().change_scene_to_file("res://scenes/title_screen.tscn")
	)
	vb.add_child(title_btn)


func _build_help_modal(ui_theme: Theme) -> void:
	help_modal = ColorRect.new()
	help_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	help_modal.color = Color(0.03, 0.02, 0.02, 0.68)
	help_modal.visible = false
	help_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	help_modal.theme = ui_theme
	modal_layer.add_child(help_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	help_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(580, 0)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var title := Label.new()
	title.text = "《像素边境小镇》无尽生存指南"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.style_title_label(title, 22, Color(1.0, 0.92, 0.48), 3)
	vb.add_child(title)
	vb.add_child(UITheme.make_divider())

	var body_card := PanelContainer.new()
	UITheme.style_panel(body_card, "card")
	var body := Label.new()
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override("font_size", 14)
	body.text = "1. 无尽程序化地图与四季天象：拖动视角探索无尽森林、河谷、高地与遗迹；春樱、夏风流萤、金秋枫叶与严冬飞雪随季节交替影响产出与城防。\n2. 英雄与驻军养成（快捷键 G）：边境队长「艾伦」与兵营卫兵可通过击敌与探险升级！建造【铁匠铺】可锻造升级英雄武器、护甲与全体卫兵军备，战时可按 [Q] 释放旋风斩、[E] 吹响战吼鼓舞全军与防御塔！\n3. 镇民生活需求与多阶产业链：\n  · 粮食链：麦田 → 风车磨坊 → 面包房  |  纺织链：牧羊场 → 织布坊 → 裁缝铺(御寒)\n  · 酿造链：果园 → 酿酒坊 → 边境酒馆  |  军工链：铁矿井 → 炼铁炉 → 铁匠铺\n4. 城墙与科技：选中【石墙】按住左键拖拽即可批量建造自动连接的城墙；建造【研究院】开启科技研发（快捷键 T）解锁高级防御塔与自动工坊！"
	body_card.add_child(body)
	vb.add_child(body_card)

	var ok_btn := Button.new()
	ok_btn.text = "我知道了！"
	ok_btn.custom_minimum_size = Vector2(180, 44)
	ok_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ok_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(ok_btn, "primary")
	ok_btn.pressed.connect(func() -> void: help_modal.visible = false)
	vb.add_child(ok_btn)


func _build_game_over_modal(ui_theme: Theme) -> void:
	game_over_modal = ColorRect.new()
	game_over_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	game_over_modal.color = Color(0.08, 0.02, 0.02, 0.78)
	game_over_modal.visible = false
	game_over_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	game_over_modal.theme = ui_theme
	modal_layer.add_child(game_over_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	game_over_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(460, 0)
	UITheme.style_panel(card, "alert")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	card.add_child(vb)

	var title := Label.new()
	title.text = "小镇沦陷"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.style_title_label(title, 30, Color(1.0, 0.42, 0.34), 4)
	vb.add_child(title)
	vb.add_child(UITheme.make_divider())

	var sub := Label.new()
	sub.text = "所有边境拓荒者都已倒下，篝火渐渐熄灭在荒野寒风中……"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(sub)

	var stats_card := PanelContainer.new()
	UITheme.style_panel(stats_card, "card")
	game_over_stats_label = Label.new()
	game_over_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	game_over_stats_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.65))
	stats_card.add_child(game_over_stats_label)
	vb.add_child(stats_card)

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", 14)

	var retry_btn := Button.new()
	retry_btn.text = "重新拓荒"
	retry_btn.custom_minimum_size = Vector2(150, 44)
	retry_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(retry_btn, "primary")
	retry_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		GameData.pending_load_save = false
		get_tree().change_scene_to_file("res://scenes/main.tscn")
	)
	btn_row.add_child(retry_btn)

	var menu_btn := Button.new()
	menu_btn.text = "返回主菜单"
	menu_btn.custom_minimum_size = Vector2(150, 44)
	menu_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(menu_btn, "wood")
	menu_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		get_tree().change_scene_to_file("res://scenes/title_screen.tscn")
	)
	btn_row.add_child(menu_btn)

	vb.add_child(btn_row)


func _open_expedition_modal() -> void:
	SfxManager.play_sfx("click")
	if expedition_hero_bonus_label != null:
		var hb := get_hero_expedition_bonuses()
		expedition_hero_bonus_label.text = "队长「%s」Lv.%d (武T%d/甲T%d) 指挥加成：探险速度 +%d%% · 战利品 +%d%% · 成功率 +%d%%" % [
			GameData.HERO_NAME,
			hero_level,
			hero_weapon_tier,
			hero_armor_tier,
			int(round((float(hb["speed_mult"]) - 1.0) * 100.0)),
			int(round((float(hb["loot_mult"]) - 1.0) * 100.0)),
			int(round(float(hb["success_bonus"]) * 100.0)),
		]
	expedition_modal.visible = true


func _toggle_pause_modal() -> void:
	SfxManager.play_sfx("click")
	pause_modal.visible = not pause_modal.visible
	get_tree().paused = pause_modal.visible


func _set_time_scale(val: float) -> void:
	SfxManager.play_sfx("click", 0.04, -4.0)
	time_scale = val
	_refresh_hud()


func _clear_build_selection() -> void:
	selected_build_id = ""
	selected_surface_id = ""
	demolish_mode = false
	is_dragging_wall = false
	wall_preview_cells.clear()
	is_dragging_surface = false
	surface_preview_cells.clear()
	pending_demolish_surface_cell = Vector2i(999999, 999999)
	if surface_confirm_panel != null:
		surface_confirm_panel.visible = false
	if tooltip_panel != null:
		tooltip_panel.visible = false
	_refresh_build_bar()
	_update_build_active_chip()


func _refresh_build_bar() -> void:
	if build_grid == null:
		return
	for ch in build_grid.get_children():
		ch.queue_free()
	build_buttons.clear()

	for cid in cat_buttons.keys():
		var cb: Button = cat_buttons[cid]
		UITheme.style_button(cb, "hud_btn_active" if cid == selected_category else "hud_btn")

	if demolish_btn != null:
		UITheme.style_button(demolish_btn, "hud_btn_danger" if demolish_mode else "hud_btn")

	if selected_category == "surface":
		_populate_surface_build_bar()
		return

	for bid in GameData.BUILDINGS.keys():
		var bdef: Dictionary = GameData.BUILDINGS[bid]
		if str(bdef["category"]) != selected_category:
			continue
		var captured_id := str(bid)
		var is_sel := (selected_build_id == captured_id)
		var is_unlocked := is_building_unlocked(captured_id)
		var req_tech_id := get_building_required_tech_id(captured_id)
		var can_afford := has_enough_resources(bdef.get("cost", {}))

		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(148, 52)
		UITheme.style_button(btn, "hud_card_selected" if is_sel else "hud_card")
		if not is_unlocked:
			btn.modulate = Color(0.74, 0.72, 0.76, 0.92)

		var hb := HBoxContainer.new()
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hb.add_theme_constant_override("separation", 6)

		var icon_slot := PanelContainer.new()
		icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		UITheme.style_panel(icon_slot, "hud_chip")
		var ic := TextureRect.new()
		ic.texture = _get_cached_tex(_bld_tex_cache, str(bdef["sprite"]))
		ic.custom_minimum_size = Vector2(28, 28)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if not is_unlocked:
			ic.modulate = Color(0.55, 0.55, 0.62, 0.85)
		icon_slot.add_child(ic)
		hb.add_child(icon_slot)

		var tvb := VBoxContainer.new()
		tvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tvb.alignment = BoxContainer.ALIGNMENT_CENTER
		tvb.add_theme_constant_override("separation", 2)
		var nl := Label.new()
		nl.text = str(bdef["name"]) if is_unlocked else ("🔒 " + str(bdef["name"]))
		nl.add_theme_font_size_override("font_size", 12)
		nl.add_theme_color_override("font_color", Color(1.0, 0.96, 0.78) if is_sel else (Color(0.98, 0.95, 0.88) if is_unlocked else Color(0.78, 0.76, 0.82)))
		nl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var cl := Label.new()
		if is_unlocked:
			cl.text = _format_cost_short(bdef["cost"])
			cl.add_theme_color_override("font_color", Color(0.76, 0.95, 0.72) if can_afford else Color(1.0, 0.52, 0.45))
		else:
			var rtech_name := str(GameData.TECHNOLOGIES.get(req_tech_id, {}).get("name", "科技"))
			cl.text = "需:" + rtech_name
			cl.add_theme_color_override("font_color", Color(0.62, 0.86, 1.0))
		cl.add_theme_font_size_override("font_size", 11)
		cl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tvb.add_child(nl)
		tvb.add_child(cl)
		hb.add_child(tvb)

		var margin := MarginContainer.new()
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		margin.add_theme_constant_override("margin_left", 6)
		margin.add_theme_constant_override("margin_right", 6)
		margin.add_theme_constant_override("margin_top", 3)
		margin.add_theme_constant_override("margin_bottom", 3)
		margin.add_child(hb)
		btn.add_child(margin)

		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click")
			if not is_building_unlocked(captured_id):
				var rtid := get_building_required_tech_id(captured_id)
				var rtname := str(GameData.TECHNOLOGIES.get(rtid, {}).get("name", "科技"))
				show_alert("【%s】尚未解锁！需先在研究院研发【%s】。" % [str(bdef["name"]), rtname], Color(0.62, 0.90, 1.0), 3.8)
				_toggle_tech_tree_modal(rtid)
				return
			demolish_mode = false
			_close_inspector()
			selected_surface_id = ""
			selected_build_id = "" if selected_build_id == captured_id else captured_id
			if not selected_build_id.is_empty():
				_set_build_drawer_open(false)
			_update_tooltip(selected_build_id)
			_refresh_build_bar()
			_update_build_active_chip()
		)
		btn.mouse_entered.connect(func() -> void: _update_tooltip(captured_id))
		btn.mouse_exited.connect(func() -> void:
			if selected_build_id.is_empty() and selected_surface_id.is_empty():
				tooltip_panel.visible = false
			else:
				_update_tooltip(selected_build_id if not selected_build_id.is_empty() else selected_surface_id)
		)

		build_grid.add_child(btn)
		build_buttons[captured_id] = btn


func _format_cost_short(cost: Dictionary) -> String:
	var parts: Array[String] = []
	for k in cost.keys():
		parts.append("%s%d" % [GameData.get_resource_short(k), int(cost[k])])
	return " ".join(parts)


func _format_cost_full(cost: Dictionary) -> String:
	var parts: Array[String] = []
	for k in cost.keys():
		parts.append("%s %d" % [GameData.get_resource_name(k), int(cost[k])])
	return "消耗：" + " · ".join(parts)


func _update_tooltip(bid: String) -> void:
	if SurfaceRules.is_valid_surface(bid):
		var sdef: Dictionary = SurfaceRules.get_surface_def(bid)
		if tooltip_icon != null:
			tooltip_icon.texture = load(str(sdef["icon"]))
		tooltip_title.text = str(sdef["name"])
		tooltip_cost.text = _format_cost_full(sdef["cost"]) + " / 格"
		tooltip_cost.add_theme_color_override("font_color", Color(0.68, 0.95, 1.0))
		tooltip_desc.text = str(sdef["desc"])
		if bid == "flowerbed":
			var fprev: Dictionary = get_neighborhood_preview_at("flowerbed", hover_cell)
			if not str(fprev.get("summary", "")).is_empty():
				tooltip_desc.text += "\n邻近预览：" + str(fprev["summary"])
		tooltip_panel.visible = true
		return
	if bid.is_empty() or not GameData.BUILDINGS.has(bid):
		tooltip_panel.visible = false
		return
	var bdef: Dictionary = GameData.BUILDINGS[bid]
	if tooltip_icon != null:
		tooltip_icon.texture = load(str(bdef["sprite"]))
	var is_unlocked := is_building_unlocked(bid)
	if is_unlocked:
		tooltip_title.text = str(bdef["name"])
		tooltip_cost.text = _format_cost_full(bdef["cost"])
		tooltip_cost.add_theme_color_override("font_color", Color(0.68, 0.95, 1.0))
	else:
		var rtid := get_building_required_tech_id(bid)
		var rtname := str(GameData.TECHNOLOGIES.get(rtid, {}).get("name", "科技"))
		tooltip_title.text = "🔒 %s（未解锁）" % str(bdef["name"])
		tooltip_cost.text = "需先在【研究院】研发科技【%s】 · %s" % [rtname, _format_cost_full(bdef["cost"])]
		tooltip_cost.add_theme_color_override("font_color", Color(1.0, 0.72, 0.42))
	tooltip_desc.text = str(bdef["desc"])
	if is_unlocked and bid in ["house", "bakery", "warehouse", "smelter"]:
		var bprev: Dictionary = get_neighborhood_preview_at(bid, hover_cell)
		if not str(bprev.get("summary", "")).is_empty():
			tooltip_desc.text += "\n邻近预览：" + str(bprev["summary"])
	tooltip_panel.visible = true


func _refresh_happiness_panel() -> void:
	if happiness_panel == null or not happiness_panel.visible:
		return
	var h_int := int(round(morale))
	if hap_overall_label != null:
		var mood_tag := "欣欣向荣" if h_int >= 75 else ("平稳安居" if h_int >= 50 else ("心生怨言" if h_int >= 30 else "濒临罢工!"))
		hap_overall_label.text = "镇民幸福度：%d%% (%s)" % [h_int, mood_tag]
		var hcol := Color(0.55, 0.98, 0.68) if h_int >= 75 else (Color(1.0, 0.90, 0.45) if h_int >= 50 else Color(1.0, 0.42, 0.35))
		hap_overall_label.add_theme_color_override("font_color", hcol)
	if hap_effect_label != null:
		var work_pct := int(round((get_happiness_work_mult() - 1.0) * 100.0))
		var tax_pct := int(round((get_happiness_tax_mult() - 1.0) * 100.0))
		var w_sign := "+" if work_pct >= 0 else ""
		var t_sign := "+" if tax_pct >= 0 else ""
		hap_effect_label.text = "当前加成：工作效率 %s%d%% · 税收 %s%d%% · 住宅邻近 %+.1f" % [
			w_sign, work_pct, t_sign, tax_pct, get_average_house_neighborhood_score()
		]

	var lowest_key := "food_water"
	var lowest_val := 999.0
	for nid in ["food_water", "clothing", "entertainment", "faith"]:
		var val := clampf(float(happiness_breakdown.get(nid, 80.0)), 0.0, 100.0)
		if val < lowest_val:
			lowest_val = val
			lowest_key = nid
		if hap_bars.has(nid):
			(hap_bars[nid] as ProgressBar).value = val
		if hap_val_labels.has(nid):
			var vlbl: Label = hap_val_labels[nid]
			vlbl.text = "%d%%" % int(round(val))
			var vcol := Color(0.55, 0.98, 0.68) if val >= 70.0 else (Color(1.0, 0.88, 0.42) if val >= 45.0 else Color(1.0, 0.42, 0.35))
			vlbl.add_theme_color_override("font_color", vcol)

	if hap_tip_label != null:
		var tip := ""
		match lowest_key:
			"food_water":
				tip = "建议：补充【麦田】【清泉水井】与【面包房】，确保粮水充沛！"
			"clothing":
				tip = "建议：搭建【牧羊场→织布坊→裁缝铺】生产御寒衣物，冬季还能大幅减少冻伤！"
			"entertainment":
				tip = "建议：建造【果园→酿酒坊】酿造麦酒，并在【边境酒馆】供应以大增娱乐与金币！"
			"faith":
				tip = "建议：在「民生」栏建造或升级【圣钟教堂】，每级可庇佑 6 名镇民提升信仰！"
		if lowest_val >= 75.0:
			tip = "各项生活需求均已满足！镇民士气高涨，生产与税收均处于高效状态。"
		hap_tip_label.text = tip


func _refresh_hud() -> void:
	for rkey in res_labels.keys():
		var lbl: Label = res_labels[rkey]
		var val: int = int(resources.get(rkey, 0))
		lbl.text = "%d" % val
		if (rkey == "food" and val < 8 and int(resources.get("ration", 0)) < 2) or (rkey == "water" and val < 8) or (rkey == "clothes" and val == 0 and season_index == 3):
			lbl.add_theme_color_override("font_color", Color(1.0, 0.35, 0.30))
		elif rkey == "gold":
			lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.32))
		else:
			lbl.add_theme_color_override("font_color", Color(0.97, 0.94, 0.86))

	if pop_label != null:
		var g_txt := ("+%d卫" % guards.size()) if not guards.is_empty() else ""
		pop_label.text = "人 %d/%d%s" % [villagers.size(), get_pop_cap(), g_txt]
		pop_label.add_theme_color_override("font_color", Color(1.0, 0.4, 0.35) if villagers.size() <= 1 else Color(0.97, 0.94, 0.86))
	if happiness_btn != null:
		var buff_txt := "★" if celebration_buff_timer > 0.0 else ("⚠" if morale < 35.0 else "")
		happiness_btn.text = "%s幸 %d%% ▾" % [buff_txt, int(round(morale))]
		var hap_style := "hud_btn_danger" if morale < 40.0 else ("hud_ghost" if morale < 75.0 else "hud_ghost")
		if hap_style != _last_hap_btn_style:
			_last_hap_btn_style = hap_style
			UITheme.style_button(happiness_btn, hap_style)
		var hcol := Color(0.56, 0.96, 0.68) if morale >= 75.0 else (Color(1.0, 0.90, 0.48) if morale >= 45.0 else Color(1.0, 0.50, 0.44))
		happiness_btn.add_theme_color_override("font_color", hcol)
	if happiness_panel != null and happiness_panel.visible:
		_refresh_happiness_panel()
	if time_label != null:
		var sdict: Dictionary = GameData.SEASONS[season_index]
		var sname: String = str(sdict["name"])
		var tod := "夜" if day_progress > 0.72 else "昼"
		time_label.text = "%d年%s D%d %s" % [year, sname.left(1), day_in_season, tod]
		var s_cols := [
			Color(0.76, 0.98, 0.74),
			Color(1.0, 0.92, 0.54),
			Color(1.0, 0.74, 0.42),
			Color(0.74, 0.92, 1.0),
		]
		time_label.add_theme_color_override("font_color", s_cols[clampi(season_index, 0, 3)])
	if tax_btn != null:
		var tcfg: Dictionary = GameData.TAX_RATES[clampi(tax_rate_index, 0, GameData.TAX_RATES.size() - 1)]
		tax_btn.text = "税:" + str(tcfg["name"])
	if research_btn != null:
		var acad_lv := get_academy_total_levels()
		var desired_rstyle := "hud_btn"
		if not active_research.is_empty():
			var pct := clampf(float(active_research.get("elapsed", 0.0)) / maxf(1.0, float(active_research.get("duration", 1.0))) * 100.0, 0.0, 100.0)
			research_btn.text = "科技 %.0f%%" % pct
			desired_rstyle = "hud_btn_active"
		elif acad_lv > 0:
			research_btn.text = "科技 %d/%d" % [researched_techs.size(), GameData.TECHNOLOGIES.size()]
			desired_rstyle = "hud_btn"
		else:
			research_btn.text = "科技"
			desired_rstyle = "hud_btn"
		if desired_rstyle != _last_research_btn_style:
			_last_research_btn_style = desired_rstyle
			UITheme.style_button(research_btn, desired_rstyle)
	if status_badge_label != null:
		var prev_title: String = str(upcoming_wave_plan.get("title", "荒野来袭"))
		var prev_sum: String = str(upcoming_wave_plan.get("summary", ""))
		var sum_tag := (" · " + prev_sum) if not prev_sum.is_empty() else ""
		if raid_warning_timer > 0.0:
			var dir_tag := ("%s+%s" % [pending_raid_dir.left(2), pending_flank_dir.left(2)]) if pending_has_flank else pending_raid_dir
			status_badge_label.text = "⚠ 第%d波 (%ds·%s)%s" % [wave_number, int(ceil(raid_warning_timer)), dir_tag, sum_tag]
			status_badge_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.25))
		elif not enemies.is_empty() or not active_spawn_queue.is_empty():
			var rem_total := enemies.size() + active_spawn_queue.size()
			status_badge_label.text = "⚔ 第%d波·%s (剩%d敌)" % [wave_number, current_wave_title, rem_total]
			status_badge_label.add_theme_color_override("font_color", Color(1.0, 0.42, 0.28))
		elif drought_timer > 0.0:
			status_badge_label.text = "☀ 干旱%ds · 第%d波 %ds" % [int(ceil(drought_timer)), wave_number + 1, int(ceil(next_wave_timer))]
			status_badge_label.add_theme_color_override("font_color", Color(1.0, 0.65, 0.25))
		elif blizzard_timer > 0.0:
			status_badge_label.text = "❄ 暴雪%ds · 第%d波 %ds" % [int(ceil(blizzard_timer)), wave_number + 1, int(ceil(next_wave_timer))]
			status_badge_label.add_theme_color_override("font_color", Color(0.6, 0.88, 1.0))
		else:
			status_badge_label.text = "第%d波·%s (%ds)%s" % [wave_number + 1, prev_title, int(ceil(next_wave_timer)), sum_tag]
			status_badge_label.add_theme_color_override("font_color", Color(0.76, 0.94, 0.82))
	if wave_call_btn != null:
		wave_call_btn.disabled = (raid_warning_timer > 0.0 or not enemies.is_empty() or not active_spawn_queue.is_empty())

	if hero_btn != null:
		hero_btn.text = "英雄 Lv.%d" % hero_level
	if hero_hud_lv_label != null and hero_hud_hp_bar != null:
		var hero_alive: bool = hero != null and is_instance_valid(hero) and not bool(hero.is_downed)
		if hero_alive:
			hero_hud_lv_label.text = "%s Lv.%d" % [GameData.HERO_NAME, hero_level]
			hero_hud_hp_bar.max_value = maxf(1.0, float(hero.max_hp))
			hero_hud_hp_bar.value = float(hero.hp)
		else:
			hero_hud_lv_label.text = "休整 %ds" % int(ceil(maxf(0.0, hero_respawn_timer)))
			hero_hud_hp_bar.max_value = 100.0
			hero_hud_hp_bar.value = 0.0
		if hero_ww_btn != null:
			hero_ww_btn.disabled = (not hero_alive) or hero_whirlwind_cd > 0.05
			hero_ww_btn.text = ("%.0fs" % ceil(hero_whirlwind_cd)) if hero_whirlwind_cd > 0.05 else "Q"
		if hero_wc_btn != null:
			hero_wc_btn.disabled = (not hero_alive) or hero_warcry_cd > 0.05
			if hero_warcry_timer > 0.05:
				hero_wc_btn.text = "%.0fs" % ceil(hero_warcry_timer)
			elif hero_warcry_cd > 0.05:
				hero_wc_btn.text = "%.0fs" % ceil(hero_warcry_cd)
			else:
				hero_wc_btn.text = "E"

	if villagers_btn != null:
		villagers_btn.text = "镇民(%d)" % villagers.size()
	if commissions_btn != null:
		var rcnt := count_ready_commissions()
		commissions_btn.text = "可交(%d)" % rcnt if rcnt > 0 else "委托(%d)" % active_commissions.size()
		var cstyle := "hud_btn_active" if rcnt > 0 else "hud_btn"
		if cstyle != _last_comm_btn_style:
			_last_comm_btn_style = cstyle
			UITheme.style_button(commissions_btn, cstyle)
	if noble_rank_btn != null:
		var rdef: Dictionary = GameData.get_noble_rank_def(noble_rank_index)
		var bd: Dictionary = get_prestige_breakdown()
		var pchk: Dictionary = can_promote_rank()
		var can_prom: bool = bool(pchk.get("ok", false))
		if can_prom:
			noble_rank_btn.text = "★可晋升"
		else:
			noble_rank_btn.text = "%s %d★" % [str(rdef["title"]).right(2), int(bd["total"])]
		var nstyle := "hud_btn_active" if can_prom else "hud_btn"
		if nstyle != _last_noble_btn_style:
			_last_noble_btn_style = nstyle
			UITheme.style_button(noble_rank_btn, nstyle)
	if caravan_market_btn != null:
		var c_ready := count_ready_caravan_orders()
		var desired_cm_style := "hud_btn"
		if caravan_active:
			if c_ready > 0:
				caravan_market_btn.text = "商队(%d)" % c_ready
			else:
				caravan_market_btn.text = "商队%ds" % int(ceil(maxf(0.0, caravan_timer)))
			desired_cm_style = "hud_btn_active"
		else:
			caravan_market_btn.text = "集市"
			desired_cm_style = "hud_btn"
		if desired_cm_style != _last_caravan_btn_style:
			_last_caravan_btn_style = desired_cm_style
			UITheme.style_button(caravan_market_btn, desired_cm_style)
	if inbox_btn != null:
		var icounts: Dictionary = get_inbox_counts()
		var p_cnt: int = int(icounts.get("pending", 0))
		var u_cnt: int = int(icounts.get("unread", 0))
		if u_cnt > 0:
			inbox_btn.text = "信箱(%d)" % u_cnt
		elif p_cnt > 0:
			inbox_btn.text = "信箱[%d]" % p_cnt
		else:
			inbox_btn.text = "信箱"
		var desired_in_style := "hud_btn"
		if _inbox_flash_timer > 0.0:
			desired_in_style = "hud_btn_active" if (int(Time.get_ticks_msec() / 250) % 2 == 0) else "hud_btn"
		elif u_cnt > 0:
			desired_in_style = "hud_btn_active"
		if desired_in_style != _last_inbox_btn_style:
			_last_inbox_btn_style = desired_in_style
			UITheme.style_button(inbox_btn, desired_in_style)
	if cave_resume_btn != null:
		var has_cave: bool = has_cave_active_or_pending()
		cave_resume_btn.visible = has_cave
		if has_cave:
			var pc_nonempty: bool = not (cave_state.get("pending_claim", {}) as Dictionary).is_empty()
			cave_resume_btn.text = "待领洞利" if pc_nonempty else "继续探洞"
	if outpost_btn != null:
		var has_outpost: bool = bool(outpost_state.get("exists", false))
		outpost_btn.visible = has_outpost
		if has_outpost:
			var opop: int = (outpost_state.get("residents", []) as Array).size()
			outpost_btn.text = "分镇(%d)" % opop

	if not is_equal_approx(_last_speed_scale, time_scale):
		_last_speed_scale = time_scale
		for sp_val in speed_buttons.keys():
			var sb: Button = speed_buttons[sp_val]
			UITheme.style_button(sb, "hud_btn_active" if is_equal_approx(float(sp_val), time_scale) else "hud_ghost")


func show_alert(msg: String, col: Color = Color(1.0, 0.92, 0.65), duration: float = 4.0) -> void:
	if alert_panel == null or alert_label == null:
		return
	alert_label.text = msg
	alert_label.add_theme_color_override("font_color", col)
	alert_panel.visible = true
	_alert_hide_timer = duration


# --- Town Events & Save Extensions (01-B+) ---

func _make_default_event_state(current_day: int, is_legacy_save: bool) -> Dictionary:
	var next_p_day: int = 5
	if is_legacy_save and current_day >= 2:
		next_p_day = ((current_day - 2) / 3 + 1) * 3 + 2
	return {
		"last_day": current_day,
		"next_seq": 1,
		"next_periodic_day": next_p_day,
		"pending": [],
		"scheduled": [],
		"history": [],
		"pending_rewards": {},
	}


func _build_extensions_save_dict() -> Dictionary:
	var out: Dictionary = save_extensions.duplicate(true)
	if event_state.is_empty():
		event_state = _make_default_event_state(total_days_survived, false)
	out["events"] = event_state.duplicate(true)
	out["people"] = people_state.duplicate(true)
	out["surfaces"] = _build_surfaces_save_dict()
	out["landmarks"] = _build_landmarks_save_dict()
	out["festivals"] = _build_festivals_save_dict()
	out["pet"] = _build_pet_save_dict()
	out["policy"] = policy_state.duplicate(true)
	out["families"] = family_state.duplicate(true)
	out["collection"] = collection_state.duplicate(true)
	out["director"] = director_state.duplicate(true)
	out["diplomacy"] = diplomacy_state.duplicate(true)
	out["cave"] = cave_state.duplicate(true)
	out["outpost"] = outpost_state.duplicate(true)
	return out


func _hydrate_people_state_from_data(data: Dictionary) -> void:
	people_state = {"next_id": 1, "assignments": []}
	festival_state = Festivals.make_season_state(year, season_index, day_in_season)
	policy_state = TownPolicy.make_default_state()
	family_state = Households.make_default_state()
	collection_state = CollectionCatalog.make_default_state()
	director_state = EventDirector.make_default_state(villagers_lost, total_days_survived)
	diplomacy_state = Diplomacy.make_default_state()
	cave_state = CaveRun.make_default_state()
	outpost_state = Outpost.make_default_state()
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
	people_state = {
		"next_id": maxi(1, int(raw_p.get("next_id", 1))),
		"assignments": clean_assigns,
	}


func _hydrate_extensions(data: Dictionary) -> void:
	save_extensions.clear()
	if data.get("extensions") is Dictionary:
		save_extensions = (data["extensions"] as Dictionary).duplicate(true)

	if save_extensions.get("events") is Dictionary:
		event_state = _sanitize_event_state(save_extensions["events"] as Dictionary)
	else:
		event_state = _make_default_event_state(total_days_survived, true)

	_hydrate_festivals_from_data(data)
	_hydrate_policy_from_data(data)
	_hydrate_families_from_data(data)
	_hydrate_collection_from_data(data)
	_hydrate_director_from_data(data)
	_hydrate_diplomacy_from_data(data)
	_hydrate_cave_from_data(data)
	_hydrate_outpost_from_data(data)


func _sanitize_event_state(raw: Dictionary) -> Dictionary:
	var clean_pending: Array = []
	if raw.get("pending") is Array:
		for item in raw["pending"]:
			if item is Dictionary and TownEvents.EVENTS.has(str(item.get("event_id", ""))):
				clean_pending.append({
					"instance_id": int(item.get("instance_id", 0)),
					"event_id": str(item.get("event_id", "")),
					"created_day": int(item.get("created_day", 1)),
					"due_day": int(item.get("due_day", 0)),
					"source_key": str(item.get("source_key", "")),
					"reservation_id": str(item.get("reservation_id", "")),
					"is_followup": bool(item.get("is_followup", false)),
					"unread": bool(item.get("unread", true)),
					"payload": (item["payload"] as Dictionary).duplicate(true) if item.get("payload") is Dictionary else {},
				})

	var clean_scheduled: Array = []
	if raw.get("scheduled") is Array:
		for item in raw["scheduled"]:
			if item is Dictionary and TownEvents.EVENTS.has(str(item.get("event_id", ""))):
				clean_scheduled.append({
					"reservation_id": str(item.get("reservation_id", "")),
					"event_id": str(item.get("event_id", "")),
					"due_day": int(item.get("due_day", 1)),
					"source_instance_id": int(item.get("source_instance_id", 0)),
					"source_key": str(item.get("source_key", "")),
					"payload": (item["payload"] as Dictionary).duplicate(true) if item.get("payload") is Dictionary else {},
				})

	var clean_history: Array = []
	if raw.get("history") is Array:
		for item in raw["history"]:
			if item is Dictionary:
				var h_deltas: Dictionary = {}
				if item.get("deltas") is Dictionary:
					for dk in (item["deltas"] as Dictionary).keys():
						h_deltas[str(dk)] = int((item["deltas"] as Dictionary)[dk])
				var h_pending_rewards: Dictionary = {}
				if item.get("pending_rewards") is Dictionary:
					for pk in (item["pending_rewards"] as Dictionary).keys():
						h_pending_rewards[str(pk)] = int((item["pending_rewards"] as Dictionary)[pk])
				clean_history.append({
					"instance_id": int(item.get("instance_id", 0)),
					"event_id": str(item.get("event_id", "")),
					"title": str(item.get("title", "")),
					"option_id": str(item.get("option_id", "")),
					"option_label": str(item.get("option_label", "")),
					"day": int(item.get("day", 1)),
					"source_key": str(item.get("source_key", "")),
					"deltas": h_deltas,
					"morale_delta": float(item.get("morale_delta", 0.0)),
					"pending_rewards": h_pending_rewards,
				})
	while clean_history.size() > EVENT_HISTORY_CAP:
		clean_history.remove_at(0)

	var clean_rewards: Dictionary = {}
	if raw.get("pending_rewards") is Dictionary:
		for rk in (raw["pending_rewards"] as Dictionary).keys():
			var amt: int = int((raw["pending_rewards"] as Dictionary)[rk])
			if amt > 0:
				clean_rewards[str(rk)] = amt

	return {
		"last_day": maxi(1, int(raw.get("last_day", total_days_survived))),
		"next_seq": maxi(1, int(raw.get("next_seq", 1))),
		"next_periodic_day": maxi(5, int(raw.get("next_periodic_day", 5))),
		"pending": clean_pending,
		"scheduled": clean_scheduled,
		"history": clean_history,
		"pending_rewards": clean_rewards,
	}


func _on_new_day_settled() -> bool:
	if event_state.is_empty():
		event_state = _make_default_event_state(total_days_survived, false)
	var cur_day: int = total_days_survived
	if cur_day <= int(event_state.get("last_day", 0)):
		return false
	event_state["last_day"] = cur_day
	is_settling_new_day = true

	# Order per workorder spec: 1) arrivals/treaties/outpost/families, 2) festivals, 3) followups/diplo, 4) EventDirector
	_flush_pending_event_rewards()
	var ship_dirty: bool = _settle_outpost_arrivals(cur_day)
	var diplo_dirty: bool = _settle_daily_diplomacy_treaty(cur_day)
	var outpost_dirty: bool = _settle_outpost_daily(cur_day)
	var family_dirty: bool = _run_daily_family_step(cur_day)
	var fest_dirty: bool = _settle_daily_festival()
	var added_followup: bool = _deliver_due_followup_events(cur_day)
	var added_diplo_letter: bool = _flush_queued_diplomacy_letters(cur_day)
	var added_periodic: bool = _deliver_periodic_town_event(cur_day, added_followup or added_diplo_letter)
	is_settling_new_day = false

	if added_followup or added_diplo_letter or added_periodic or family_dirty:
		_inbox_flash_timer = 5.0
		_refresh_hud()
		if event_inbox_modal != null and event_inbox_modal.is_open():
			event_inbox_modal.refresh()
	if fest_dirty or family_dirty:
		_refresh_hud()
		if pastoral_modal != null and pastoral_modal.is_open():
			pastoral_modal.refresh()
	if diplo_dirty or added_diplo_letter:
		_refresh_hud()
		if caravan_market_modal != null and caravan_market_modal.is_open():
			caravan_market_modal.refresh()
	if ship_dirty or outpost_dirty:
		_refresh_hud()
		if outpost_modal != null and outpost_modal.is_open():
			outpost_modal.refresh()
		if noble_rank_modal != null and noble_rank_modal.is_open():
			noble_rank_modal.refresh()
	return fest_dirty or added_followup or added_diplo_letter or added_periodic or family_dirty or diplo_dirty or ship_dirty or outpost_dirty


func _flush_pending_event_rewards() -> void:
	if event_state.is_empty():
		return
	var pending_r: Dictionary = event_state.get("pending_rewards", {})
	for rtype in pending_r.keys().duplicate():
		var amt: int = int(pending_r[rtype])
		if amt <= 0:
			pending_r.erase(rtype)
			continue
		if rtype == "gold" or rtype == "blueprint":
			add_resource(str(rtype), amt, get_town_center_pos())
			pending_r.erase(rtype)
			continue
		var cur: int = int(resources.get(rtype, 0))
		var space: int = maxi(0, resource_cap - cur)
		if space > 0:
			var give: int = mini(amt, space)
			add_resource(str(rtype), give, get_town_center_pos())
			if amt - give > 0:
				pending_r[rtype] = amt - give
			else:
				pending_r.erase(rtype)

	for lmid in landmarks_by_id.keys():
		claim_landmark_rewards(str(lmid))


func _deliver_due_followup_events(cur_day: int) -> bool:
	var scheduled: Array = event_state.get("scheduled", [])
	if scheduled.is_empty():
		return false
	var changed: bool = false
	var remaining: Array = []
	var delivered_any: bool = false
	for item in scheduled:
		if not (item is Dictionary):
			continue
		var due_day: int = int(item.get("due_day", 0))
		if due_day > cur_day:
			remaining.append(item)
			continue
		var res_id: String = str(item.get("reservation_id", ""))
		if not res_id.is_empty() and _has_pending_reservation(res_id):
			changed = true
			continue
		var pending: Array = event_state.get("pending", [])
		if pending.size() >= EVENT_PENDING_CAP:
			item["due_day"] = cur_day + 1
			remaining.append(item)
			changed = true
			continue
		var ev_id: String = str(item.get("event_id", ""))
		var src_key: String = str(item.get("source_key", ""))
		var payload: Dictionary = (item["payload"] as Dictionary).duplicate(true) if item.get("payload") is Dictionary else {}
		_append_pending_event(ev_id, cur_day, due_day, src_key, true, payload, res_id)
		delivered_any = true
		changed = true
	if changed:
		event_state["scheduled"] = remaining
	return delivered_any


func _deliver_periodic_town_event(cur_day: int, has_followup_today: bool = false) -> bool:
	var pending: Array = event_state.get("pending", [])
	if cur_day == 2:
		var day2_key: String = "daily:2:travelers"
		if _has_event_source_key(day2_key) or pending.size() >= EVENT_PENDING_CAP:
			return false
		if _append_pending_event("travelers", cur_day, cur_day, day2_key, false, {}) != -1:
			if director_state.is_empty():
				director_state = EventDirector.make_default_state(villagers_lost, cur_day)
			EventDirector.update_daily_loss_window(director_state, cur_day, villagers_lost)
			EventDirector.record_enqueued(director_state, "travelers", cur_day, {"reason": "第 2 天固定来信"})
			return true
		return false

	if periodic_event_picker.is_valid():
		var next_p_day: int = int(event_state.get("next_periodic_day", 5))
		if cur_day < next_p_day:
			return false
		event_state["next_periodic_day"] = cur_day + 3
		if pending.size() >= EVENT_PENDING_CAP:
			return false
		var override_id: String = str(periodic_event_picker.call(cur_day))
		if override_id.is_empty():
			return false
		var okey: String = "daily:%d:%s" % [cur_day, override_id]
		if _has_event_source_key(okey):
			return false
		return _append_pending_event(override_id, cur_day, cur_day, okey, false, {}) != -1

	if director_state.is_empty():
		director_state = EventDirector.make_default_state(villagers_lost, cur_day)
	if int(director_state.get("last_evaluated_day", 0)) >= cur_day:
		return false

	var snap: Dictionary = _build_director_snapshot(cur_day, has_followup_today)
	var eval_res: Dictionary = EventDirector.evaluate_daily(director_state, snap)
	var ev_id: String = str(eval_res.get("selected_id", ""))
	if ev_id.is_empty():
		EventDirector.record_skipped(director_state, cur_day, eval_res)
		return false
	var skey: String = "daily:%d:%s" % [cur_day, ev_id]
	if _has_event_source_key(skey):
		EventDirector.record_skipped(director_state, cur_day, eval_res)
		return false
	if _append_pending_event(ev_id, cur_day, cur_day, skey, false, {}) != -1:
		EventDirector.record_enqueued(director_state, ev_id, cur_day, eval_res)
		return true
	EventDirector.record_skipped(director_state, cur_day, eval_res)
	return false


func _pick_periodic_event_id(day: int) -> String:
	if periodic_event_picker.is_valid():
		return str(periodic_event_picker.call(day))
	return TownEvents.pick_random_event_id(world_seed, day)


func _append_pending_event(event_id: String, created_day: int, due_day: int, source_key: String, is_followup: bool, payload: Dictionary, reservation_id: String = "") -> int:
	if not TownEvents.EVENTS.has(event_id):
		return -1
	var seq: int = int(event_state.get("next_seq", 1))
	event_state["next_seq"] = seq + 1
	var entry: Dictionary = {
		"instance_id": seq,
		"event_id": event_id,
		"created_day": created_day,
		"due_day": due_day,
		"source_key": source_key,
		"reservation_id": reservation_id,
		"is_followup": is_followup,
		"unread": true,
		"payload": payload.duplicate(true),
	}
	var pending: Array = event_state.get("pending", [])
	pending.append(entry)
	event_state["pending"] = pending
	return seq


func _has_pending_reservation(reservation_id: String) -> bool:
	if reservation_id.is_empty():
		return false
	for item in event_state.get("pending", []):
		if item is Dictionary and str(item.get("reservation_id", "")) == reservation_id:
			return true
	return false


func _has_event_source_key(source_key: String) -> bool:
	if source_key.is_empty():
		return false
	for item in event_state.get("pending", []):
		if item is Dictionary and str(item.get("source_key", "")) == source_key:
			return true
	for item in event_state.get("scheduled", []):
		if item is Dictionary and str(item.get("source_key", "")) == source_key:
			return true
	for item in event_state.get("history", []):
		if item is Dictionary and str(item.get("source_key", "")) == source_key:
			return true
	return false


func enqueue_event(source_key: String, event_id: String, payload: Dictionary = {}) -> int:
	if event_state.is_empty():
		event_state = _make_default_event_state(total_days_survived, false)
	if not TownEvents.EVENTS.has(event_id):
		return -1
	if not source_key.is_empty() and _has_event_source_key(source_key):
		return -1
	var due_day: int = int(payload.get("due_day", total_days_survived))
	var is_followup: bool = bool(payload.get("is_followup", false))
	var seq: int = _append_pending_event(event_id, total_days_survived, due_day, source_key, is_followup, payload)
	if seq != -1:
		_inbox_flash_timer = 5.0
		_refresh_hud()
		if event_inbox_modal != null and event_inbox_modal.is_open():
			event_inbox_modal.refresh()
	return seq


func resolve_event(instance_id: int, option_id: String) -> Dictionary:
	if event_state.is_empty():
		return {"ok": false, "reason": "事件状态尚未初始化"}
	var pending: Array = event_state.get("pending", [])
	var pending_idx: int = -1
	for i in range(pending.size()):
		var item: Variant = pending[i]
		if item is Dictionary and int(item.get("instance_id", -1)) == instance_id:
			pending_idx = i
			break
	if pending_idx == -1:
		return {"ok": false, "reason": "信件不存在或已处理"}

	var entry: Dictionary = pending[pending_idx]
	var event_id: String = str(entry.get("event_id", ""))
	var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
	var ev_def: Dictionary = TownEvents.get_event(event_id)
	if event_id == "family_partner" and option_id == "accept":
		var fchk: Dictionary = _validate_family_partner_accept(payload)
		if not bool(fchk.get("ok", false)):
			return _archive_cancelled_family_event(pending_idx, entry, ev_def, str(fchk.get("reason", "计划有变")))
	elif event_id == "family_child" and option_id == "accept":
		var cchk: Dictionary = _validate_family_child_accept(payload)
		if not bool(cchk.get("ok", false)):
			return _archive_cancelled_family_event(pending_idx, entry, ev_def, str(cchk.get("reason", "计划有变")))
	elif (event_id == "diplomacy_ridge" or event_id == "diplomacy_grove") and option_id == "accept":
		var dfid_pre: String = "ridge" if event_id == "diplomacy_ridge" else "grove"
		var achk: Dictionary = Diplomacy.check_aid(diplomacy_state, dfid_pre, total_days_survived, resources)
		if not bool(achk.get("ok", false)):
			return {"ok": false, "reason": str(achk.get("reason", "当前不可援助"))}

	var snap: Dictionary = {"resources": resources.duplicate(), "day": total_days_survived}
	var prev: Dictionary = TownEvents.preview(event_id, option_id, snap)
	if not bool(prev.get("ok", false)):
		return {"ok": false, "reason": str(prev.get("reason", "无法执行该选择"))}

	var opt_def: Dictionary = TownEvents.get_option(event_id, option_id)
	var cost: Dictionary = opt_def.get("cost", {})
	var reward: Dictionary = opt_def.get("reward", {})
	if not cost.is_empty() and not _consume_resources(cost):
		return {"ok": false, "reason": "库存不足，无法扣除所需物资"}

	var actual_deltas: Dictionary = {}
	for ck in cost.keys():
		var ckey: String = str(ck)
		actual_deltas[ckey] = int(actual_deltas.get(ckey, 0)) - int(cost[ck])

	var overflow_map: Dictionary = {}
	for rk in reward.keys():
		var rkey: String = str(rk)
		var amt: int = int(reward[rk])
		if amt <= 0:
			continue
		if rkey == "gold" or rkey == "blueprint":
			add_resource(rkey, amt, get_town_center_pos())
			actual_deltas[rkey] = int(actual_deltas.get(rkey, 0)) + amt
		else:
			var cur: int = int(resources.get(rkey, 0))
			var space: int = maxi(0, resource_cap - cur)
			var give: int = mini(amt, space)
			var overflow: int = amt - give
			if give > 0:
				add_resource(rkey, give, get_town_center_pos())
				actual_deltas[rkey] = int(actual_deltas.get(rkey, 0)) + give
			if overflow > 0:
				var pr: Dictionary = event_state.get("pending_rewards", {})
				pr[rkey] = int(pr.get(rkey, 0)) + overflow
				event_state["pending_rewards"] = pr
				overflow_map[rkey] = overflow

	var morale_delta: float = float(opt_def.get("morale_delta", 0.0))
	if not is_zero_approx(morale_delta):
		adjust_morale(morale_delta)

	if option_id == "accept":
		if event_id == "family_partner":
			_apply_family_partner_accept(payload)
		elif event_id == "family_child":
			_apply_family_child_accept(payload)
		elif event_id == "diplomacy_ridge" or event_id == "diplomacy_grove":
			var dfid_done: String = "ridge" if event_id == "diplomacy_ridge" else "grove"
			_record_diplomacy_aid_success(dfid_done, "来信援助")

	var followup_id: String = str(prev.get("followup_event_id", ""))
	var due_day: int = int(prev.get("due_day", 0))
	if not followup_id.is_empty():
		var res_id: String = "followup_%d" % instance_id
		if not _has_scheduled_reservation(res_id):
			var scheduled: Array = event_state.get("scheduled", [])
			scheduled.append({
				"reservation_id": res_id,
				"event_id": followup_id,
				"due_day": due_day,
				"source_instance_id": instance_id,
				"source_key": "followup:%d:%s" % [instance_id, followup_id],
				"payload": {},
			})
			event_state["scheduled"] = scheduled

	pending.remove_at(pending_idx)
	event_state["pending"] = pending

	var history: Array = event_state.get("history", [])
	history.append({
		"instance_id": instance_id,
		"event_id": event_id,
		"title": str(payload.get("title_text", ev_def.get("title", event_id))),
		"option_id": option_id,
		"option_label": str(opt_def.get("label", option_id)),
		"day": total_days_survived,
		"source_key": str(entry.get("source_key", "")),
		"deltas": actual_deltas,
		"morale_delta": morale_delta,
		"pending_rewards": overflow_map,
	})
	while history.size() > EVENT_HISTORY_CAP:
		history.remove_at(0)
	event_state["history"] = history

	_refresh_hud()
	_save_checkpoint()
	if event_inbox_modal != null and event_inbox_modal.is_open():
		event_inbox_modal.refresh()
	return {
		"ok": true,
		"reason": "",
		"deltas": actual_deltas,
		"morale_delta": morale_delta,
		"pending_rewards": overflow_map,
		"followup_event_id": followup_id,
		"due_day": due_day,
	}


func _has_scheduled_reservation(reservation_id: String) -> bool:
	if reservation_id.is_empty():
		return false
	for item in event_state.get("scheduled", []):
		if item is Dictionary and str(item.get("reservation_id", "")) == reservation_id:
			return true
	return false


func get_inbox_counts() -> Dictionary:
	var pending: Array = event_state.get("pending", [])
	var unread_cnt: int = 0
	for item in pending:
		if item is Dictionary and bool(item.get("unread", false)):
			unread_cnt += 1
	return {
		"pending": pending.size(),
		"unread": unread_cnt,
	}


func mark_all_events_read() -> void:
	for item in event_state.get("pending", []):
		if item is Dictionary:
			item["unread"] = false
	_inbox_flash_timer = 0.0
	_refresh_hud()


func _open_event_inbox_modal(tab_idx: int = 0) -> void:
	if event_inbox_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if event_inbox_modal.is_open():
		event_inbox_modal.close()
		return
	if tech_tree_modal != null and tech_tree_modal.is_open():
		tech_tree_modal.close()
	if hero_garrison_modal != null and hero_garrison_modal.is_open():
		hero_garrison_modal.close()
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.close()
	if noble_rank_modal != null and noble_rank_modal.is_open():
		noble_rank_modal.close()
	if caravan_market_modal != null and caravan_market_modal.is_open():
		caravan_market_modal.close()
	if expedition_modal != null:
		expedition_modal.visible = false
	_inbox_flash_timer = 0.0
	event_inbox_modal.open(tab_idx)
	_refresh_hud()


func _on_modal_closed() -> void:
	_modal_closed_frame = Engine.get_process_frames()
	_refresh_hud()


func _is_any_blocking_modal_open() -> bool:
	return (
		(event_inbox_modal != null and event_inbox_modal.is_open())
		or (landmark_modal != null and landmark_modal.is_open())
		or (pet_modal != null and pet_modal.is_open())
		or (museum_modal != null and museum_modal.is_open())
		or (cave_modal != null and cave_modal.is_open())
		or (outpost_modal != null and outpost_modal.is_open())
		or (pastoral_modal != null and pastoral_modal.is_open())
		or (noble_rank_modal != null and noble_rank_modal.is_open())
		or (caravan_market_modal != null and caravan_market_modal.is_open())
		or (hero_garrison_modal != null and hero_garrison_modal.is_open())
		or (tech_tree_modal != null and tech_tree_modal.is_open())
		or (expedition_modal != null and expedition_modal.visible)
		or (pause_modal != null and pause_modal.visible)
		or (help_modal != null and help_modal.visible)
	)


# --- Villager Profession, Assignment & Mastery Helpers (02-A..02-E) ---

func _find_building_by_cell_and_type(cell: Vector2i, btype: String) -> int:
	var occ: int = int(occupancy.get(cell, 0))
	if occ > 0 and buildings.has(occ):
		if str(buildings[occ]["type"]) == btype:
			return occ
	for bid in buildings.keys():
		var b: Dictionary = buildings[bid]
		if (b["cell"] as Vector2i) == cell and str(b["type"]) == btype:
			return int(bid)
	return -1


func _clear_assignment_for_building(cell: Vector2i, btype: String) -> void:
	var assigns: Array = people_state.get("assignments", [])
	var kept: Array = []
	var changed: bool = false
	for item in assigns:
		if item is Dictionary and int(item.get("cx", 0)) == cell.x and int(item.get("cy", 0)) == cell.y and str(item.get("type", "")) == btype:
			changed = true
			continue
		kept.append(item)
	if changed:
		people_state["assignments"] = kept
		_jobs_dirty = true


func _clear_assignment_for_resident(rid: int) -> void:
	if rid <= 0:
		return
	var assigns: Array = people_state.get("assignments", [])
	var kept: Array = []
	var changed: bool = false
	for item in assigns:
		if item is Dictionary and int(item.get("resident_id", 0)) == rid:
			changed = true
			continue
		kept.append(item)
	if changed:
		people_state["assignments"] = kept
		_jobs_dirty = true


func get_villager_by_resident_id(rid: int) -> Node2D:
	if rid <= 0:
		return null
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and int(v.resident_id) == rid:
			return v
	return null


func get_building_assignment_resident_id(bid: int) -> int:
	if not buildings.has(bid):
		return 0
	var b: Dictionary = buildings[bid]
	var cell: Vector2i = b["cell"]
	var btype: String = str(b["type"])
	for item in people_state.get("assignments", []):
		if item is Dictionary and int(item.get("cx", 0)) == cell.x and int(item.get("cy", 0)) == cell.y and str(item.get("type", "")) == btype:
			return int(item.get("resident_id", 0))
	return 0


func get_resident_assignment_building_id(rid: int) -> int:
	if rid <= 0:
		return -1
	for item in people_state.get("assignments", []):
		if item is Dictionary and int(item.get("resident_id", 0)) == rid:
			return _find_building_by_cell_and_type(Vector2i(int(item.get("cx", 0)), int(item.get("cy", 0))), str(item.get("type", "")))
	return -1


func get_building_worker(bid: int) -> Node2D:
	if not buildings.has(bid):
		return null
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and int(v.job_building_id) == bid:
			return v
	return null


func get_worker_duty_status(v: Node2D) -> Dictionary:
	if v == null or not is_instance_valid(v):
		return {"on_duty": false, "reason": "空岗"}
	if bool(v.is_dead):
		return {"on_duty": false, "reason": "已阵亡"}
	if int(v.state) == int(v.State.ON_EXPEDITION):
		return {"on_duty": false, "reason": "外出探险中"}
	if bool(v.is_hiding) or int(v.state) == int(v.State.HIDING):
		return {"on_duty": false, "reason": "避难躲藏中"}
	if int(v.state) == int(v.State.FLEEING):
		return {"on_duty": false, "reason": "躲避敌袭中"}
	if int(v.state) == int(v.State.STRIKING):
		return {"on_duty": false, "reason": "罢工中"}
	return {"on_duty": true, "reason": "在岗"}


func get_building_production_speed_info(bid: int) -> Dictionary:
	if not buildings.has(bid):
		return {"mult": 1.0, "worker": null, "on_duty": false, "reason": "空岗", "talent_name": "", "talent_bonus": 0.0, "mastery_title": "", "mastery_bonus": 0.0, "batches": 0, "is_manual": false, "neighborhood_mult": 1.0, "policy_mult": 1.0}
	var b: Dictionary = buildings[bid]
	var btype: String = str(b["type"])
	var nb_info: Dictionary = get_building_neighborhood_info(bid)
	var nb_mult: float = float(nb_info.get("prod_mult", 1.0))
	var pol_mult: float = get_policy_prod_mult(btype)
	var is_manual: bool = get_building_assignment_resident_id(bid) > 0
	var worker: Node2D = get_building_worker(bid)
	if worker == null:
		return {"mult": nb_mult * pol_mult, "worker": null, "on_duty": false, "reason": "空岗", "talent_name": "", "talent_bonus": 0.0, "mastery_title": "", "mastery_bonus": 0.0, "batches": 0, "is_manual": is_manual, "neighborhood_mult": nb_mult, "policy_mult": pol_mult}

	var duty: Dictionary = get_worker_duty_status(worker)
	var on_duty: bool = bool(duty["on_duty"])
	var tid: String = str(worker.talent_id)
	var tdef: Dictionary = ProfessionRules.get_talent_def(tid)
	var tname: String = str(tdef.get("name", "无"))
	var tbonus: float = ProfessionRules.get_talent_bonus(tid, btype)
	var batches: int = int(worker.job_xp.get(btype, 0))
	var minfo: Dictionary = ProfessionRules.get_mastery_info(batches)
	var worker_mult: float = ProfessionRules.compute_worker_speed_mult(tid, btype, batches) if on_duty else 1.0
	var mult: float = worker_mult * nb_mult * pol_mult
	return {
		"mult": mult,
		"worker": worker,
		"on_duty": on_duty,
		"reason": str(duty["reason"]),
		"talent_name": tname,
		"talent_bonus": tbonus,
		"mastery_title": str(minfo["title"]),
		"mastery_bonus": float(minfo["bonus"]),
		"batches": batches,
		"is_manual": is_manual,
		"neighborhood_mult": nb_mult,
		"policy_mult": pol_mult,
	}


func assign_villager_to_building(rid: int, bid: int, confirm_replace: bool = false) -> Dictionary:
	if not buildings.has(bid):
		return {"ok": false, "needs_confirm": false, "reason": "目标建筑不存在"}
	var b: Dictionary = buildings[bid]
	var btype: String = str(b["type"])
	if not ProfessionRules.is_tracked_job(btype):
		return {"ok": false, "needs_confirm": false, "reason": "该建筑不支持指定岗位"}
	var v: Node2D = get_villager_by_resident_id(rid)
	if v == null:
		return {"ok": false, "needs_confirm": false, "reason": "镇民不存在"}
	if v.is_child():
		return {"ok": false, "needs_confirm": false, "reason": "孩童尚未成年，无法指派工作岗位"}

	var current_holder_rid: int = get_building_assignment_resident_id(bid)
	var current_worker: Node2D = get_building_worker(bid)
	var prev_bid: int = get_resident_assignment_building_id(rid)
	if current_holder_rid == rid:
		return {"ok": true, "needs_confirm": false, "reason": ""}

	if not confirm_replace:
		var conflicts: Array[String] = []
		if current_holder_rid > 0:
			var holder_v: Node2D = get_villager_by_resident_id(current_holder_rid)
			var hname: String = str(holder_v.villager_name) if holder_v != null else "#%d" % current_holder_rid
			conflicts.append("原任：#%d %s" % [current_holder_rid, hname])
		elif current_worker != null and int(current_worker.resident_id) != rid:
			conflicts.append("当前在岗：#%d %s" % [int(current_worker.resident_id), str(current_worker.villager_name)])
		if prev_bid != -1 and prev_bid != bid and buildings.has(prev_bid):
			var pbtype: String = str(buildings[prev_bid]["type"])
			conflicts.append("#%d %s 将离开原指定【%s】" % [rid, str(v.villager_name), ProfessionRules.get_job_display_name(pbtype)])
		if not conflicts.is_empty():
			_pending_assign_rid = rid
			if insp_assign_confirm_box != null and insp_assign_confirm_lbl != null:
				insp_assign_confirm_lbl.text = "%s，确认替换？" % "；".join(conflicts)
				insp_assign_confirm_box.visible = true
			return {"ok": false, "needs_confirm": true, "reason": "；".join(conflicts)}

	_clear_assignment_for_resident(rid)
	_clear_assignment_for_building(b["cell"], btype)
	var assigns: Array = people_state.get("assignments", [])
	assigns.append({
		"cx": (b["cell"] as Vector2i).x,
		"cy": (b["cell"] as Vector2i).y,
		"type": btype,
		"resident_id": rid,
	})
	people_state["assignments"] = assigns
	_pending_assign_rid = -1
	_insp_assign_picker_open = false
	if insp_assign_confirm_box != null:
		insp_assign_confirm_box.visible = false
	if insp_assign_picker_vb != null:
		insp_assign_picker_vb.visible = false
	_sync_villager_jobs()
	_refresh_inspector()
	_save_checkpoint()
	return {"ok": true, "needs_confirm": false, "reason": ""}


func clear_building_assignment(bid: int) -> void:
	if not buildings.has(bid):
		return
	var b: Dictionary = buildings[bid]
	_clear_assignment_for_building(b["cell"], str(b["type"]))
	_pending_assign_rid = -1
	_insp_assign_picker_open = false
	if insp_assign_confirm_box != null:
		insp_assign_confirm_box.visible = false
	if insp_assign_picker_vb != null:
		insp_assign_picker_vb.visible = false
	_sync_villager_jobs()
	_refresh_inspector()
	_save_checkpoint()


func _on_toggle_assign_picker() -> void:
	_insp_assign_picker_open = not _insp_assign_picker_open
	_pending_assign_rid = -1
	if insp_assign_confirm_box != null:
		insp_assign_confirm_box.visible = false
	if insp_assign_picker_vb != null:
		insp_assign_picker_vb.visible = _insp_assign_picker_open
		if _insp_assign_picker_open:
			_rebuild_assign_picker(selected_building_id)


func _rebuild_assign_picker(bid: int) -> void:
	if insp_assign_picker_vb == null or not buildings.has(bid):
		return
	for child in insp_assign_picker_vb.get_children():
		child.queue_free()
	var btype: String = str(buildings[bid]["type"])
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		var tdef: Dictionary = ProfessionRules.get_talent_def(str(v.talent_id))
		var t_match: String = "★" if str(tdef.get("job", "")) == btype else ""
		var minfo: Dictionary = ProfessionRules.get_mastery_info(int(v.job_xp.get(btype, 0)))
		var cur_tag: String = v.get_job_title()
		var btn := Button.new()
		btn.text = "#%d %s %s%s · %s (%s)" % [rid, str(v.villager_name), t_match, str(tdef.get("name", "")), str(minfo["title"]), cur_tag]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 11)
		UITheme.style_button(btn, "hud_btn")
		btn.pressed.connect(func() -> void:
			assign_villager_to_building(rid, bid, false)
		)
		insp_assign_picker_vb.add_child(btn)


func _refresh_inspector_worker_section(bid: int, btype: String) -> void:
	if insp_assign_box == null:
		return
	if not ProfessionRules.is_tracked_job(btype):
		insp_assign_box.visible = false
		return
	insp_assign_box.visible = true
	var info: Dictionary = get_building_production_speed_info(bid)
	var worker: Variant = info.get("worker", null)
	var is_manual: bool = bool(info.get("is_manual", false))
	var tag_mode: String = "指定" if is_manual else "自动"
	if worker is Node2D and is_instance_valid(worker):
		var wn: Node2D = worker as Node2D
		var duty_str: String = str(info.get("reason", "在岗"))
		insp_worker_line1.text = "当班[%s]：#%d %s（%s）" % [tag_mode, int(wn.resident_id), str(wn.villager_name), duty_str]
		var tname: String = str(info.get("talent_name", "无"))
		var t_pct: int = int(round(float(info.get("talent_bonus", 0.0)) * 100.0))
		var m_title: String = str(info.get("mastery_title", "学徒"))
		var m_pct: int = int(round(float(info.get("mastery_bonus", 0.0)) * 100.0))
		var batches: int = int(info.get("batches", 0))
		var m_desc: String = "大师(已满级+%d%%)" % m_pct if m_title == "大师" else "%s(+%d%%,%d批)" % [m_title, m_pct, batches]
		insp_worker_line2.text = "天赋：%s(+%d%%) · %s · 产速×%.2f" % [tname, t_pct, m_desc, float(info.get("mult", 1.0))]
	else:
		insp_worker_line1.text = "当班[空岗]：无人值守（保留原产速）"
		insp_worker_line2.text = "天赋：无 · 熟练度：无 · 产速×1.00"
	if insp_auto_assign_btn != null:
		insp_auto_assign_btn.disabled = not is_manual


# --- Roads, Bridges & Flowerbed Surfaces (03-A..03-F) ---

func surface_at(cell: Vector2i) -> String:
	if surfaces.has(cell):
		return str(surfaces[cell].get("type", ""))
	return ""


func get_flowerbeds_near(center_cell: Vector2i, radius_cells: int = 2) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell_v in surfaces.keys():
		var c: Vector2i = cell_v
		if str(surfaces[c].get("type", "")) == "flowerbed":
			if maxi(absi(c.x - center_cell.x), absi(c.y - center_cell.y)) <= radius_cells:
				out.append(c)
	return out


func _populate_surface_build_bar() -> void:
	for sid in SurfaceRules.SURFACE_ORDER:
		var sdef: Dictionary = SurfaceRules.get_surface_def(sid)
		var captured_id := sid
		var is_sel := (selected_surface_id == captured_id)
		var can_afford := has_enough_resources(sdef.get("cost", {}))

		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(148, 52)
		UITheme.style_button(btn, "hud_card_selected" if is_sel else "hud_card")

		var hb := HBoxContainer.new()
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hb.add_theme_constant_override("separation", 6)

		var icon_slot := PanelContainer.new()
		icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		UITheme.style_panel(icon_slot, "hud_chip")
		var ic := TextureRect.new()
		ic.texture = _get_cached_tex(_bld_tex_cache, str(sdef["icon"]))
		ic.custom_minimum_size = Vector2(28, 28)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_slot.add_child(ic)
		hb.add_child(icon_slot)

		var tvb := VBoxContainer.new()
		tvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tvb.alignment = BoxContainer.ALIGNMENT_CENTER
		tvb.add_theme_constant_override("separation", 2)
		var nl := Label.new()
		nl.text = str(sdef["name"])
		nl.add_theme_font_size_override("font_size", 12)
		nl.add_theme_color_override("font_color", Color(1.0, 0.96, 0.78) if is_sel else Color(0.98, 0.95, 0.88))
		nl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var cl := Label.new()
		cl.text = _format_cost_short(sdef["cost"])
		cl.add_theme_color_override("font_color", Color(0.76, 0.95, 0.72) if can_afford else Color(1.0, 0.52, 0.45))
		cl.add_theme_font_size_override("font_size", 11)
		cl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tvb.add_child(nl)
		tvb.add_child(cl)
		hb.add_child(tvb)

		var margin := MarginContainer.new()
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		margin.add_theme_constant_override("margin_left", 6)
		margin.add_theme_constant_override("margin_right", 6)
		margin.add_theme_constant_override("margin_top", 3)
		margin.add_theme_constant_override("margin_bottom", 3)
		margin.add_child(hb)
		btn.add_child(margin)

		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click")
			demolish_mode = false
			_close_inspector()
			selected_build_id = ""
			selected_surface_id = "" if selected_surface_id == captured_id else captured_id
			if not selected_surface_id.is_empty():
				_set_build_drawer_open(false)
			_update_tooltip(selected_surface_id)
			_refresh_build_bar()
			_update_build_active_chip()
		)
		btn.mouse_entered.connect(func() -> void: _update_tooltip(captured_id))
		btn.mouse_exited.connect(func() -> void:
			if selected_build_id.is_empty() and selected_surface_id.is_empty():
				tooltip_panel.visible = false
			else:
				_update_tooltip(selected_build_id if not selected_build_id.is_empty() else selected_surface_id)
		)

		build_grid.add_child(btn)
		build_buttons[captured_id] = btn


func _cancel_surface_drag() -> void:
	is_dragging_surface = false
	surface_preview_cells.clear()
	if not selected_surface_id.is_empty():
		_update_tooltip(selected_surface_id)


func _refresh_surface_preview_cells() -> void:
	if selected_surface_id == "bridge":
		var span: Dictionary = validate_bridge_span(surface_drag_start, surface_drag_end)
		if bool(span["ok"]):
			surface_preview_cells = span["all_cells"]
		else:
			surface_preview_cells = _raw_bridge_preview_cells(surface_drag_start, surface_drag_end)
	else:
		surface_preview_cells = SurfaceRules.compute_axis_line(surface_drag_start, surface_drag_end, SurfaceRules.MAX_DRAG_CELLS)


func _raw_bridge_preview_cells(start_cell: Vector2i, end_cell: Vector2i) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if start_cell == end_cell:
		return [start_cell]
	if start_cell.x != end_cell.x and start_cell.y != end_cell.y:
		return [start_cell, end_cell]
	var step := Vector2i(signi(end_cell.x - start_cell.x), signi(end_cell.y - start_cell.y))
	var cur := start_cell
	var limit: int = 0
	while limit < 12:
		cells.append(cur)
		if cur == end_cell:
			break
		cur += step
		limit += 1
	return cells


func validate_bridge_span(start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	if start_cell == end_cell:
		return {"ok": false, "reason": "桥必须横跨到对岸，不能只点单岸", "water_cells": [], "all_cells": [start_cell], "cost": {}}
	if start_cell.x != end_cell.x and start_cell.y != end_cell.y:
		return {"ok": false, "reason": "木桥只能沿横向或纵向拉直，不能斜建", "water_cells": [], "all_cells": [], "cost": {}}
	for endp in [start_cell, end_cell]:
		if not is_cell_unlocked(endp):
			return {"ok": false, "reason": "桥头两岸必须在已解锁领地内", "water_cells": [], "all_cells": [], "cost": {}}
		if get_terrain_at(endp) == SurfaceRules.TERRAIN_WATER:
			return {"ok": false, "reason": "桥头两端必须落在陆地岸边（不能悬在水中）", "water_cells": [], "all_cells": [], "cost": {}}
		if occupancy.has(endp) or landmark_cell_index.has(endp):
			return {"ok": false, "reason": "桥头岸格已有建筑或资源占用", "water_cells": [], "all_cells": [], "cost": {}}
		var esurf: String = surface_at(endp)
		if not esurf.is_empty() and esurf != "dirt_road" and esurf != "stone_road":
			return {"ok": false, "reason": "桥头只能接空陆格或道路格", "water_cells": [], "all_cells": [], "cost": {}}

	var step := Vector2i(signi(end_cell.x - start_cell.x), signi(end_cell.y - start_cell.y))
	var water_cells: Array[Vector2i] = []
	var cur: Vector2i = start_cell + step
	while cur != end_cell:
		if not is_cell_unlocked(cur):
			return {"ok": false, "reason": "桥面水域必须在已解锁领地内", "water_cells": [], "all_cells": [], "cost": {}}
		if get_terrain_at(cur) != SurfaceRules.TERRAIN_WATER:
			return {"ok": false, "reason": "桥梁中间不能夹杂陆地格", "water_cells": [], "all_cells": [], "cost": {}}
		if occupancy.has(cur) or landmark_cell_index.has(cur) or not surface_at(cur).is_empty():
			return {"ok": false, "reason": "桥面与已有地表或占用重叠", "water_cells": [], "all_cells": [], "cost": {}}
		water_cells.append(cur)
		if water_cells.size() > SurfaceRules.MAX_BRIDGE_WATER_CELLS:
			return {"ok": false, "reason": "木桥跨水最多 5 格，当前过长", "water_cells": [], "all_cells": [], "cost": {}}
		cur += step

	if water_cells.size() < SurfaceRules.MIN_BRIDGE_WATER_CELLS:
		return {"ok": false, "reason": "两端之间没有连续水面", "water_cells": [], "all_cells": [], "cost": {}}

	var all_cells: Array[Vector2i] = [start_cell]
	all_cells.append_array(water_cells)
	all_cells.append(end_cell)
	var cost: Dictionary = SurfaceRules.quote_cells("bridge", water_cells.size())
	return {"ok": true, "reason": "", "water_cells": water_cells, "all_cells": all_cells, "cost": cost}


func get_surface_batch_preview_info(surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	if surface_id == "bridge":
		var span: Dictionary = validate_bridge_span(start_cell, end_cell)
		var ok_span: bool = bool(span["ok"])
		var cost_b: Dictionary = span["cost"]
		var affordable_b: bool = ok_span and has_enough_resources(cost_b)
		return {
			"ok": ok_span and affordable_b,
			"valid_geometry": ok_span,
			"affordable": affordable_b,
			"reason": str(span["reason"]) if not ok_span else ("" if affordable_b else "资源不足"),
			"cells": span["all_cells"] if ok_span else _raw_bridge_preview_cells(start_cell, end_cell),
			"charge_count": (span["water_cells"] as Array).size() if ok_span else 0,
			"cost": cost_b,
		}
	var cells: Array[Vector2i] = SurfaceRules.compute_axis_line(start_cell, end_cell, SurfaceRules.MAX_DRAG_CELLS)
	var all_ok: bool = not cells.is_empty()
	var fail_reason: String = ""
	for c in cells:
		var chk: Dictionary = SurfaceRules.validate_place(surface_id, get_terrain_at(c), is_cell_unlocked(c), occupancy.has(c) or landmark_cell_index.has(c), surface_at(c))
		if not bool(chk["ok"]):
			all_ok = false
			fail_reason = str(chk["reason"])
			break
	var total_cost: Dictionary = SurfaceRules.quote_cells(surface_id, cells.size())
	var affordable: bool = all_ok and has_enough_resources(total_cost)
	if all_ok and not affordable:
		fail_reason = "资源不足"
	return {
		"ok": all_ok and affordable,
		"valid_geometry": all_ok,
		"affordable": affordable,
		"reason": fail_reason,
		"cells": cells,
		"charge_count": cells.size(),
		"cost": total_cost,
	}


func _update_surface_drag_tooltip() -> void:
	if not is_dragging_surface or selected_surface_id.is_empty() or tooltip_panel == null:
		return
	var info: Dictionary = get_surface_batch_preview_info(selected_surface_id, surface_drag_start, surface_drag_end)
	var sdef: Dictionary = SurfaceRules.get_surface_def(selected_surface_id)
	tooltip_panel.visible = true
	tooltip_title.text = "%s ×%d" % [str(sdef["name"]), int(info["charge_count"])]
	if bool(info["ok"]):
		tooltip_cost.text = _format_cost_full(info["cost"])
		tooltip_cost.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
	else:
		tooltip_cost.text = "%s（%s）" % [str(info["reason"]), _format_cost_full(info["cost"])] if not (info["cost"] as Dictionary).is_empty() else str(info["reason"])
		tooltip_cost.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
	tooltip_desc.text = str(sdef["desc"])


func place_surface_line(surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	if not SurfaceRules.is_valid_surface(surface_id):
		return {"ok": false, "reason": "未知地表类型"}
	if surface_id == "bridge":
		var span: Dictionary = validate_bridge_span(start_cell, end_cell)
		if not bool(span["ok"]):
			return {"ok": false, "reason": str(span["reason"])}
		var bcost: Dictionary = span["cost"]
		if not has_enough_resources(bcost):
			return {"ok": false, "reason": "木材不足，无法建桥"}
		if not _consume_resources(bcost):
			return {"ok": false, "reason": "木材扣除失败"}
		var bid: int = next_bridge_id
		next_bridge_id += 1
		var wcells: Array[Vector2i] = []
		for wc in span["water_cells"]:
			wcells.append(wc)
			surfaces[wc] = {"type": "bridge", "bridge_id": bid}
		bridges[bid] = {"id": bid, "start": start_cell, "end": end_cell, "water_cells": wcells}
		surface_version += 1
		_sync_town_animals()
		SfxManager.play_sfx("build", 0.05, -2.0)
		_refresh_hud()
		_refresh_build_bar()
		_save_checkpoint()
		return {"ok": true, "bridge_id": bid, "cells": wcells, "cost": bcost}

	var cells: Array[Vector2i] = SurfaceRules.compute_axis_line(start_cell, end_cell, SurfaceRules.MAX_DRAG_CELLS)
	for c in cells:
		var chk: Dictionary = SurfaceRules.validate_place(surface_id, get_terrain_at(c), is_cell_unlocked(c), occupancy.has(c) or landmark_cell_index.has(c), surface_at(c))
		if not bool(chk["ok"]):
			return {"ok": false, "reason": str(chk["reason"])}
	var total_cost: Dictionary = SurfaceRules.quote_cells(surface_id, cells.size())
	if not has_enough_resources(total_cost):
		return {"ok": false, "reason": "资源不足，整段未扣除"}
	if not _consume_resources(total_cost):
		return {"ok": false, "reason": "资源扣除失败"}
	for c in cells:
		surfaces[c] = {"type": surface_id, "bridge_id": 0}
	surface_version += 1
	if surface_id == "flowerbed":
		for c in cells:
			_invalidate_neighborhood_near(c, 3)
	SfxManager.play_sfx("build", 0.05, -2.0)
	_refresh_hud()
	_refresh_build_bar()
	_save_checkpoint()
	return {"ok": true, "cells": cells, "cost": total_cost}


func request_remove_surface_at(cell: Vector2i) -> Dictionary:
	return remove_surface_at(cell, false)


func remove_surface_at(cell: Vector2i, confirm: bool = false) -> Dictionary:
	var stype: String = surface_at(cell)
	if stype.is_empty():
		return {"ok": false, "needs_confirm": false, "reason": "此处没有地表可拆"}
	if not confirm:
		pending_demolish_surface_cell = cell
		if surface_confirm_panel != null and surface_confirm_label != null:
			var sname: String = str(SurfaceRules.SURFACES.get(stype, {}).get("name", stype))
			surface_confirm_label.text = "确认拆除【%s】？（不退还材料）" % sname
			surface_confirm_panel.visible = true
		return {"ok": false, "needs_confirm": true, "reason": "请确认是否拆除（不退还材料）"}

	var sdata: Dictionary = surfaces[cell]
	var bid: int = int(sdata.get("bridge_id", 0))
	if stype == "bridge" and bid > 0 and bridges.has(bid):
		var br: Dictionary = bridges[bid]
		var wcells: Array = br.get("water_cells", [])
		for v in villagers:
			if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and int(v.state) != int(v.State.ON_EXPEDITION):
				var vcell: Vector2i = _world_to_cell(v.position)
				if wcells.has(vcell):
					show_alert("有镇民正在桥上，请稍后再拆！", Color(1.0, 0.56, 0.36), 3.0)
					return {"ok": false, "needs_confirm": false, "reason": "有镇民正在桥上，请稍后再拆"}
		for wc in wcells:
			surfaces.erase(wc)
		bridges.erase(bid)
	else:
		surfaces.erase(cell)
		if stype == "flowerbed":
			_invalidate_neighborhood_near(cell, 3)

	pending_demolish_surface_cell = Vector2i(999999, 999999)
	if surface_confirm_panel != null:
		surface_confirm_panel.visible = false
	surface_version += 1
	SfxManager.play_sfx("demolish", 0.05, -3.0)
	_refresh_hud()
	_save_checkpoint()
	return {"ok": true, "needs_confirm": false, "reason": ""}


func _build_surfaces_save_dict() -> Dictionary:
	var items_arr: Array = []
	for cell_v in surfaces.keys():
		var c: Vector2i = cell_v
		var sinfo: Dictionary = surfaces[c]
		var stype: String = str(sinfo.get("type", ""))
		if stype == "bridge" or stype.is_empty():
			continue
		items_arr.append({"cx": c.x, "cy": c.y, "type": stype})

	var bridges_arr: Array = []
	for bid in bridges.keys():
		var br: Dictionary = bridges[bid]
		var s: Vector2i = br["start"]
		var e: Vector2i = br["end"]
		var warr: Array = []
		for wc in br.get("water_cells", []):
			var wcv: Vector2i = wc
			warr.append([wcv.x, wcv.y])
		bridges_arr.append({
			"id": int(bid),
			"ax": s.x,
			"ay": s.y,
			"bx": e.x,
			"by": e.y,
			"cells": warr,
		})
	return {
		"next_bridge_id": next_bridge_id,
		"items": items_arr,
		"bridges": bridges_arr,
	}


func _hydrate_surfaces_from_data(data: Dictionary) -> void:
	surfaces.clear()
	bridges.clear()
	next_bridge_id = 1
	var had_conflict: bool = false
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("surfaces") is Dictionary:
			var raw_s: Dictionary = exts["surfaces"]
			next_bridge_id = maxi(1, int(raw_s.get("next_bridge_id", 1)))
			if raw_s.get("items") is Array:
				for item in raw_s["items"]:
					if not (item is Dictionary):
						continue
					var stype: String = str(item.get("type", ""))
					if not SurfaceRules.is_valid_surface(stype) or stype == "bridge":
						continue
					var c := Vector2i(int(item.get("cx", 0)), int(item.get("cy", 0)))
					if int(occupancy.get(c, 0)) > 0:
						had_conflict = true
						continue
					surfaces[c] = {"type": stype, "bridge_id": 0}
			if raw_s.get("bridges") is Array:
				for br in raw_s["bridges"]:
					if not (br is Dictionary):
						continue
					var bid: int = int(br.get("id", 0))
					if bid <= 0:
						bid = next_bridge_id
						next_bridge_id += 1
					next_bridge_id = maxi(next_bridge_id, bid + 1)
					var s := Vector2i(int(br.get("ax", 0)), int(br.get("ay", 0)))
					var e := Vector2i(int(br.get("bx", 0)), int(br.get("by", 0)))
					var wcells: Array[Vector2i] = []
					var conflict_br: bool = false
					if br.get("cells") is Array:
						for wc in br["cells"]:
							if wc is Array and (wc as Array).size() == 2:
								var wcv := Vector2i(int(wc[0]), int(wc[1]))
								if int(occupancy.get(wcv, 0)) > 0:
									conflict_br = true
								else:
									wcells.append(wcv)
					if conflict_br:
						had_conflict = true
					if not wcells.is_empty():
						bridges[bid] = {"id": bid, "start": s, "end": e, "water_cells": wcells}
						for wcv in wcells:
							surfaces[wcv] = {"type": "bridge", "bridge_id": bid}
	surface_version += 1
	if had_conflict:
		push_warning("PixelTown: 读档发现地表与建筑格冲突，已保留建筑并跳过冲突地表格。")
		show_alert("读档发现地表与建筑位置冲突，已保留建筑。", Color(1.0, 0.78, 0.36), 4.0)


# --- Landmarks & Frontier Ruins (05-A..05-E) ---

func _reset_landmarks_state() -> void:
	for lm in landmarks_by_id.values():
		_unmount_landmark_visual(lm)
	landmarks_by_id.clear()
	landmark_cell_index.clear()
	chunk_landmark_ids.clear()
	generated_landmark_chunks.clear()
	first_village_info = {}


func _is_landmark_cell_legal(cell: Vector2i) -> bool:
	var bt: int = get_terrain_at(cell)
	if bt == 1 or bt == 3:
		return false
	if Landmarks.is_plaza_cell(cell):
		return false
	if occupancy.has(cell) or landmark_cell_index.has(cell):
		return false
	if not surface_at(cell).is_empty():
		return false
	return true


func _try_generate_chunk_landmark(cpos: Vector2i) -> void:
	if generated_landmark_chunks.has(cpos):
		return
	generated_landmark_chunks[cpos] = true
	if cpos == Vector2i.ZERO:
		return
	var cand: Dictionary = Landmarks.get_chunk_candidate_slots(world_seed, cpos, GameData.CHUNK_SIZE)
	if cand.is_empty():
		return
	var ltype: String = str(cand["type"])
	var cells: Array = cand["cells"]
	for cell_v in cells:
		var cell: Vector2i = cell_v
		if _is_landmark_cell_legal(cell):
			var lm_id: String = Landmarks.make_landmark_id(cpos, cell)
			_register_landmark({
				"id": lm_id,
				"type": ltype,
				"cell": cell,
				"chunk": cpos,
				"discovered": is_cell_unlocked(cell) and not _suppress_landmark_alerts,
				"outcome": "",
				"surveyed": false,
				"pending_rewards": {},
				"is_first_village": false,
			})
			return


func _ensure_first_village_if_needed() -> void:
	if not first_village_info.is_empty():
		var fid: String = str(first_village_info.get("id", ""))
		if landmarks_by_id.has(fid):
			return
	for lm_id in landmarks_by_id.keys():
		var lm: Dictionary = landmarks_by_id[lm_id]
		if bool(lm.get("is_first_village", false)):
			first_village_info = {"id": str(lm_id), "cx": (lm["cell"] as Vector2i).x, "cy": (lm["cell"] as Vector2i).y}
			return
	var cands: Array[Vector2i] = Landmarks.get_first_village_candidate_cells(world_seed)
	for cell in cands:
		var cpos: Vector2i = _cell_to_chunk(cell)
		if not chunks.has(cpos):
			_generate_chunk(cpos, true)
		if _is_landmark_cell_legal(cell):
			var lm_id: String = Landmarks.make_landmark_id(cpos, cell)
			_register_landmark({
				"id": lm_id,
				"type": "old_village",
				"cell": cell,
				"chunk": cpos,
				"discovered": false,
				"outcome": "",
				"surveyed": false,
				"pending_rewards": {},
				"is_first_village": true,
			})
			first_village_info = {"id": lm_id, "cx": cell.x, "cy": cell.y}
			return


func _register_landmark(raw: Dictionary) -> void:
	var lm_id: String = str(raw.get("id", ""))
	var ltype: String = str(raw.get("type", ""))
	if lm_id.is_empty() or not Landmarks.is_valid_type(ltype):
		return
	var cell: Vector2i = raw["cell"]
	if landmark_cell_index.has(cell):
		return
	var cpos: Vector2i = raw.get("chunk", _cell_to_chunk(cell))
	var entry: Dictionary = {
		"id": lm_id,
		"type": ltype,
		"cell": cell,
		"chunk": cpos,
		"world_pos": _cell_to_world(cell),
		"discovered": bool(raw.get("discovered", false)),
		"outcome": str(raw.get("outcome", "")),
		"surveyed": bool(raw.get("surveyed", false)),
		"pending_rewards": (raw.get("pending_rewards", {}) as Dictionary).duplicate(),
		"is_first_village": bool(raw.get("is_first_village", false)),
		"node": null,
		"sprite": null,
		"label": null,
	}
	landmarks_by_id[lm_id] = entry
	landmark_cell_index[cell] = lm_id
	if not chunk_landmark_ids.has(cpos):
		chunk_landmark_ids[cpos] = []
	var arr: Array = chunk_landmark_ids[cpos]
	if not arr.has(lm_id):
		arr.append(lm_id)


func _check_landmark_discoveries(emit_alerts: bool) -> void:
	for lm_id in landmarks_by_id.keys():
		var lm: Dictionary = landmarks_by_id[lm_id]
		if bool(lm.get("discovered", false)):
			continue
		var cell: Vector2i = lm["cell"]
		if is_cell_unlocked(cell):
			lm["discovered"] = true
			if emit_alerts:
				var title: String = Landmarks.get_display_name(str(lm["type"]), str(lm.get("outcome", "")))
				show_alert("拨开迷雾发现【%s】！点击该地标即可进行调查。" % title, Color(1.0, 0.86, 0.36), 4.0)
				_spawn_floating_text("发现：%s" % title, (lm["world_pos"] as Vector2) + Vector2(0, -34), Color(1.0, 0.90, 0.42))


func _mount_landmark_visual(lm: Dictionary) -> void:
	var existing: Variant = lm.get("node")
	if existing != null and is_instance_valid(existing):
		_apply_landmark_visual_style(lm)
		return
	if entities_root == null:
		return

	var root := Node2D.new()
	root.position = lm["world_pos"]
	root.z_as_relative = false
	root.z_index = 2

	var spr := Sprite2D.new()
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.add_child(spr)

	var lbl := Label.new()
	lbl.position = Vector2(-42.0, -48.0)
	lbl.custom_minimum_size = Vector2(84.0, 0.0)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_constant_override("outline_size", 3)
	lbl.add_theme_color_override("font_outline_color", Color(0.06, 0.04, 0.02, 0.95))
	lbl.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.add_child(lbl)

	entities_root.add_child(root)
	lm["node"] = root
	lm["sprite"] = spr
	lm["label"] = lbl
	_apply_landmark_visual_style(lm)


func _apply_landmark_visual_style(lm: Dictionary) -> void:
	var spr: Sprite2D = lm.get("sprite") as Sprite2D
	var lbl: Label = lm.get("label") as Label
	if spr == null or lbl == null:
		return
	var ltype: String = str(lm.get("type", ""))
	var outcome: String = str(lm.get("outcome", ""))
	var def: Dictionary = Landmarks.CATALOG.get(ltype, {})
	var spath: String = str(def.get("sprite", "res://assets/sprites/bld_house.png"))
	if outcome == "outpost" and ResourceLoader.exists("res://assets/sprites/bld_expedition.png"):
		spath = "res://assets/sprites/bld_expedition.png"
	var tex: Texture2D = null
	if _landmark_tex_cache.has(spath):
		tex = _landmark_tex_cache[spath]
	else:
		tex = load(spath)
		_landmark_tex_cache[spath] = tex
	spr.texture = tex
	if tex != null:
		var th: float = 46.0
		var h: float = maxf(1.0, float(tex.get_height()))
		var s: float = th / h
		spr.scale = Vector2(s, s)
		spr.offset = Vector2(0.0, -h * 0.14)

	if outcome.is_empty():
		spr.modulate = Color(0.86, 0.82, 0.72, 1.0)
		lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.44))
	elif outcome == "ruins":
		spr.modulate = Color(0.56, 0.54, 0.56, 0.90)
		lbl.add_theme_color_override("font_color", Color(0.76, 0.78, 0.84))
	elif outcome == "outpost":
		spr.modulate = Color(1.0, 0.98, 0.92, 1.0)
		lbl.add_theme_color_override("font_color", Color(0.56, 0.96, 0.78))
	else:
		spr.modulate = Color(0.76, 0.84, 0.86, 0.95)
		lbl.add_theme_color_override("font_color", Color(0.68, 0.92, 0.96))

	lbl.text = Landmarks.get_display_name(ltype, outcome)


func _unmount_landmark_visual(lm: Dictionary) -> void:
	var n: Variant = lm.get("node")
	if n != null and is_instance_valid(n):
		(n as Node).queue_free()
	lm["node"] = null
	lm["sprite"] = null
	lm["label"] = null


## Opens the investigation modal for a discovered landmark ID.
func open_landmark_modal(landmark_id: String) -> void:
	if landmark_modal == null or not landmarks_by_id.has(landmark_id):
		return
	var lm: Dictionary = landmarks_by_id[landmark_id]
	if not is_cell_unlocked(lm["cell"]):
		return
	if tech_tree_modal != null and tech_tree_modal.is_open():
		tech_tree_modal.close()
	if hero_garrison_modal != null and hero_garrison_modal.is_open():
		hero_garrison_modal.close()
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.close()
	if noble_rank_modal != null and noble_rank_modal.is_open():
		noble_rank_modal.close()
	if caravan_market_modal != null and caravan_market_modal.is_open():
		caravan_market_modal.close()
	if event_inbox_modal != null and event_inbox_modal.is_open():
		event_inbox_modal.close()
	SfxManager.play_sfx("click", 0.04, -3.0)
	landmark_modal.open(landmark_id)


## Resolves one mutually exclusive or one-time action on a frontier landmark.
func resolve_landmark_action(landmark_id: String, action_id: String) -> Dictionary:
	if not landmarks_by_id.has(landmark_id):
		return {"ok": false, "reason": "未找到该地标"}
	var lm: Dictionary = landmarks_by_id[landmark_id]
	if not is_cell_unlocked(lm["cell"]):
		return {"ok": false, "reason": "地标尚在迷雾之中"}
	if not str(lm.get("outcome", "")).is_empty():
		return {"ok": false, "reason": "该地标已完成抉择"}

	var acts: Array[Dictionary] = Landmarks.build_action_states(lm, resources)
	var chosen: Dictionary = {}
	for act in acts:
		if str(act["id"]) == action_id:
			chosen = act
			break
	if chosen.is_empty():
		return {"ok": false, "reason": "未知地标指令"}
	if not bool(chosen.get("enabled", false)):
		return {"ok": false, "reason": str(chosen.get("reason", "资源不足"))}

	var cost: Dictionary = chosen.get("cost", {})
	if not cost.is_empty() and not _consume_resources(cost):
		return {"ok": false, "reason": "资源不足，未能扣款"}

	var new_outcome: String = str(chosen.get("outcome", ""))
	lm["outcome"] = new_outcome
	if new_outcome == "surveyed":
		lm["surveyed"] = true
	lm["discovered"] = true

	var reward: Dictionary = chosen.get("reward", {})
	var pending_r: Dictionary = lm.get("pending_rewards", {})
	var granted: Dictionary = {}
	var overflowed: Dictionary = {}
	var wpos: Vector2 = lm["world_pos"]
	for rk in reward.keys():
		var rkey: String = str(rk)
		var amt: int = int(reward[rk])
		if amt <= 0:
			continue
		if rkey == "gold" or rkey == "blueprint":
			add_resource(rkey, amt, wpos)
			granted[rkey] = amt
		else:
			var cur: int = int(resources.get(rkey, 0))
			var space: int = maxi(0, resource_cap - cur)
			var give: int = mini(amt, space)
			var rem: int = amt - give
			if give > 0:
				add_resource(rkey, give, wpos)
				granted[rkey] = give
			if rem > 0:
				pending_r[rkey] = int(pending_r.get(rkey, 0)) + rem
				overflowed[rkey] = rem
	lm["pending_rewards"] = pending_r

	var followup_ev: String = str(chosen.get("followup_event", ""))
	if not followup_ev.is_empty():
		var src_key: String = "%s:repair" % landmark_id
		schedule_followup_event(src_key, followup_ev, total_days_survived + 1, {"landmark_id": landmark_id})

	var lm_type: String = str(lm["type"])
	if CollectionCatalog.LANDMARK_DROPS.has(lm_type):
		if collection_state.is_empty():
			collection_state = CollectionCatalog.make_default_state()
		var migrated: Dictionary = collection_state.get("migrated_landmarks", {})
		migrated[landmark_id] = true
		collection_state["migrated_landmarks"] = migrated
		var col_id: String = str(CollectionCatalog.LANDMARK_DROPS[lm_type])
		var gres: Dictionary = CollectionCatalog.grant(collection_state, col_id, 1, total_days_survived)
		if bool(gres.get("ok", false)):
			var cname: String = str((CollectionCatalog.ITEMS[col_id] as Dictionary)["name"])
			show_alert("旅途拾遗：获得藏品【%s】x1，可前往田园「博物展柜」捐赠！" % cname, Color(1.0, 0.88, 0.45), 5.0)

	var dfid: String = Diplomacy.get_faction_for_landmark(lm_type)
	if not dfid.is_empty():
		if diplomacy_state.is_empty():
			diplomacy_state = Diplomacy.make_default_state()
		if Diplomacy.mark_met(diplomacy_state, dfid, total_days_survived, true):
			var dname: String = str((Diplomacy.FACTIONS[dfid] as Dictionary)["name"])
			show_alert("邻邦初识：已结识【%s】！可打开集市「邻邦外交」页查看详情。" % dname, Color(0.68, 0.96, 0.82), 5.0)
			_flush_queued_diplomacy_letters(total_days_survived)

	_apply_landmark_visual_style(lm)
	if world_renderer != null:
		world_renderer.queue_redraw()
	_refresh_hud()
	_save_checkpoint()

	var msg: String = "已决定：%s" % Landmarks.get_display_name(str(lm["type"]), new_outcome)
	if not overflowed.is_empty():
		msg += "（部分物资因仓库已满，暂存于地标待领）"
	return {
		"ok": true,
		"outcome": new_outcome,
		"granted": granted,
		"pending_rewards": overflowed,
		"message": msg,
	}


## Transfers stored landmark overflow rewards into settlement stock up to resource_cap.
func claim_landmark_rewards(landmark_id: String) -> Dictionary:
	if not landmarks_by_id.has(landmark_id):
		return {}
	var lm: Dictionary = landmarks_by_id[landmark_id]
	var pending_r: Dictionary = lm.get("pending_rewards", {})
	if not (pending_r is Dictionary) or pending_r.is_empty():
		return {}
	var claimed: Dictionary = {}
	for rk in pending_r.keys().duplicate():
		var rkey: String = str(rk)
		var amt: int = int(pending_r[rk])
		if amt <= 0:
			pending_r.erase(rk)
			continue
		if rkey == "gold" or rkey == "blueprint":
			add_resource(rkey, amt, lm["world_pos"])
			claimed[rkey] = amt
			pending_r.erase(rk)
		else:
			var cur: int = int(resources.get(rkey, 0))
			var space: int = maxi(0, resource_cap - cur)
			if space > 0:
				var give: int = mini(amt, space)
				add_resource(rkey, give, lm["world_pos"])
				claimed[rkey] = give
				if amt - give > 0:
					pending_r[rkey] = amt - give
				else:
					pending_r.erase(rk)
	lm["pending_rewards"] = pending_r
	if not claimed.is_empty():
		_refresh_hud()
		_save_checkpoint()
	return claimed


## Schedules a deduplicated follow-up letter in Card 01's event queue by source_key.
func schedule_followup_event(source_key: String, event_id: String, due_day: int, payload: Dictionary = {}) -> bool:
	if event_state.is_empty():
		event_state = _make_default_event_state(total_days_survived, false)
	if not TownEvents.EVENTS.has(event_id):
		return false
	if not source_key.is_empty() and _has_event_source_key(source_key):
		return false
	var res_id: String = "lm_%s" % source_key
	if _has_scheduled_reservation(res_id) or _has_pending_reservation(res_id):
		return false
	var scheduled: Array = event_state.get("scheduled", [])
	scheduled.append({
		"reservation_id": res_id,
		"event_id": event_id,
		"due_day": maxi(total_days_survived + 1, due_day),
		"source_instance_id": 0,
		"source_key": source_key,
		"payload": payload.duplicate(true),
	})
	event_state["scheduled"] = scheduled
	return true


## Read-only summary list of all active landmarks for downstream cards (11, 13, 14).
func get_landmark_records() -> Array[Dictionary]:
	var keys: Array = landmarks_by_id.keys()
	keys.sort()
	var out: Array[Dictionary] = []
	for k in keys:
		out.append(get_landmark_info(str(k)))
	return out


## Read-only deep-copy query for one landmark ID.
func get_landmark_info(landmark_id: String) -> Dictionary:
	if not landmarks_by_id.has(landmark_id):
		return {}
	var lm: Dictionary = landmarks_by_id[landmark_id]
	var c: Vector2i = lm["cell"]
	var out_str: String = str(lm.get("outcome", ""))
	return {
		"id": str(lm["id"]),
		"type": str(lm["type"]),
		"cell": c,
		"discovered": bool(lm.get("discovered", false)),
		"outcome": out_str,
		"surveyed": bool(lm.get("surveyed", false)),
		"resolved": not out_str.is_empty(),
		"pending_rewards": (lm.get("pending_rewards", {}) as Dictionary).duplicate(),
		"is_first_village": bool(lm.get("is_first_village", false)),
	}


func _build_landmarks_save_dict() -> Dictionary:
	var rec_arr: Array = []
	var keys: Array = landmarks_by_id.keys()
	keys.sort()
	for lm_id in keys:
		var lm: Dictionary = landmarks_by_id[lm_id]
		var pr: Dictionary = lm.get("pending_rewards", {})
		var is_first: bool = bool(lm.get("is_first_village", false))
		var disc: bool = bool(lm.get("discovered", false))
		var out_str: String = str(lm.get("outcome", ""))
		if not is_first and not disc and out_str.is_empty() and pr.is_empty():
			continue
		var c: Vector2i = lm["cell"]
		var cp: Vector2i = lm["chunk"]
		var item: Dictionary = {
			"id": str(lm["id"]),
			"type": str(lm["type"]),
			"cx": c.x,
			"cy": c.y,
			"chunk_x": cp.x,
			"chunk_y": cp.y,
			"discovered": disc,
			"outcome": out_str,
			"surveyed": bool(lm.get("surveyed", false)),
		}
		if not pr.is_empty():
			item["pending_rewards"] = pr.duplicate()
		if is_first:
			item["is_first_village"] = true
		rec_arr.append(item)

	return {
		"first_village": first_village_info.duplicate(),
		"records": rec_arr,
	}


func _hydrate_landmarks_from_data(data: Dictionary) -> bool:
	if not (data.get("extensions") is Dictionary):
		return false
	var exts: Dictionary = data["extensions"]
	if not (exts.get("landmarks") is Dictionary):
		return false
	var raw: Dictionary = exts["landmarks"]
	if raw.get("first_village") is Dictionary and not (raw["first_village"] as Dictionary).is_empty():
		var fv: Dictionary = raw["first_village"]
		first_village_info = {"id": str(fv.get("id", "")), "cx": int(fv.get("cx", 0)), "cy": int(fv.get("cy", 0))}

	if raw.get("records") is Array:
		for item in raw["records"]:
			if not (item is Dictionary):
				continue
			var lm_id: String = str(item.get("id", ""))
			var ltype: String = str(item.get("type", ""))
			if lm_id.is_empty() or not Landmarks.is_valid_type(ltype):
				continue
			var cell := Vector2i(int(item.get("cx", 0)), int(item.get("cy", 0)))
			var cpos := Vector2i(int(item.get("chunk_x", _cell_to_chunk(cell).x)), int(item.get("chunk_y", _cell_to_chunk(cell).y)))
			# Existing buildings in save take precedence over a conflicting landmark coordinate
			if int(occupancy.get(cell, 0)) > 0:
				continue
			var is_first: bool = bool(item.get("is_first_village", false))
			if not is_first and cpos != Vector2i.ZERO:
				generated_landmark_chunks[cpos] = true
			var pr_clean: Dictionary = {}
			if item.get("pending_rewards") is Dictionary:
				for rk in (item["pending_rewards"] as Dictionary).keys():
					var amt: int = int((item["pending_rewards"] as Dictionary)[rk])
					if amt > 0:
						pr_clean[str(rk)] = amt
			_register_landmark({
				"id": lm_id,
				"type": ltype,
				"cell": cell,
				"chunk": cpos,
				"discovered": bool(item.get("discovered", false)),
				"outcome": str(item.get("outcome", "")),
				"surveyed": bool(item.get("surveyed", false)),
				"pending_rewards": pr_clean,
				"is_first_village": is_first,
			})
	return true


# --- Seasonal Festivals (06-A..06-D) ---

## Returns the world anchor for plaza decorations: first alive campfire, or town center if none.
func get_festival_plaza_center() -> Vector2:
	for bid in get_buildings_of_type("campfire"):
		if buildings.has(bid):
			return buildings[bid]["world_pos"]
	return get_town_center_pos()


## Ensures festival_state matches the active year & season without altering existing prep/settlement data.
func _sync_festival_season_state() -> bool:
	var cur_key: String = Festivals.make_instance_key(year, season_index)
	if festival_state.is_empty() or str(festival_state.get("season_key", "")) != cur_key:
		var prev_settled: String = str(festival_state.get("last_settled_key", ""))
		festival_state = Festivals.make_season_state(year, season_index, day_in_season, prev_settled)
		return true
	return false


## Returns read-only festival calendar snapshot for PastoralModal tab 3.
func get_festival_calendar_snapshot() -> Dictionary:
	_sync_festival_season_state()
	return {
		"year": year,
		"season_index": season_index,
		"day_in_season": day_in_season,
		"state": festival_state.duplicate(true),
	}


## Consumes the current season's full preparation batch (days 1-2 only, non-refundable).
func prepare_current_festival() -> Dictionary:
	_sync_festival_season_state()
	var chk: Dictionary = Festivals.get_prep_check(season_index, day_in_season, festival_state, resources)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "当前不可筹备"))}

	var fdef: Dictionary = Festivals.get_festival(season_index)
	var cost: Dictionary = fdef.get("cost", {})
	if not _consume_resources(cost):
		return {"ok": false, "reason": "库存扣除失败"}

	festival_state["prepared"] = true
	SfxManager.play_sfx("build", 0.05, -2.0)
	_refresh_hud()
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.refresh()
	_save_checkpoint()
	return {"ok": true, "reason": "", "season_key": str(festival_state["season_key"])}


func _settle_daily_festival() -> bool:
	var dirty: bool = _sync_festival_season_state()
	var cur_key: String = Festivals.make_instance_key(year, season_index)
	var fdef: Dictionary = Festivals.get_festival(season_index)

	if day_in_season == Festivals.CELEBRATION_DAY:
		if str(festival_state.get("last_settled_key", "")) == cur_key:
			return dirty
		festival_state["last_settled_key"] = cur_key
		var is_prep: bool = bool(festival_state.get("prepared", false))
		var reward: Dictionary = (fdef.get("reward", {}) as Dictionary).duplicate() if is_prep else {}
		var deltas: Dictionary = {}
		var morale_delta: float = 0.0

		if is_prep:
			var center_pos: Vector2 = get_festival_plaza_center()
			for rk in reward.keys():
				var rkey: String = str(rk)
				var amt: int = int(reward[rk])
				if amt <= 0:
					continue
				if rkey == "morale":
					adjust_morale(float(amt))
					morale_delta += float(amt)
				else:
					add_resource(rkey, amt, center_pos)
					deltas[rkey] = amt
			festival_state["result"] = "rewarded"
			show_alert("【%s】开幕！筹备充分，全镇同庆（%s）！" % [str(fdef["name"]), str(fdef["reward_text"])], Color(1.0, 0.88, 0.42), 4.5)
		else:
			festival_state["result"] = "skipped"
			show_alert("【%s】今日举行，未提前筹备，全镇照常过节。" % str(fdef["name"]), Color(0.86, 0.88, 0.94), 3.5)

		_record_festival_history(cur_key, fdef, is_prep, deltas, morale_delta)
		if fx_root != null:
			fx_root.queue_redraw()
		return true

	if day_in_season >= Festivals.ENDED_START_DAY and str(festival_state.get("result", "")).is_empty():
		festival_state["result"] = "missed"
		festival_state["last_settled_key"] = cur_key
		dirty = true

	if fx_root != null:
		fx_root.queue_redraw()
	return dirty


func _record_festival_history(cur_key: String, fdef: Dictionary, is_prep: bool, deltas: Dictionary, morale_delta: float) -> void:
	if event_state.is_empty():
		event_state = _make_default_event_state(total_days_survived, false)
	var src_key: String = "festival:%s" % cur_key
	var history: Array = event_state.get("history", [])
	for item in history:
		if item is Dictionary and str(item.get("source_key", "")) == src_key:
			return
	var seq: int = int(event_state.get("next_seq", 1))
	event_state["next_seq"] = seq + 1
	history.append({
		"instance_id": seq,
		"event_id": "festival_%s" % str(fdef["id"]),
		"title": "节日：%s" % str(fdef["name"]),
		"option_id": "celebrated" if is_prep else "skipped",
		"option_label": "如期筹备过节" if is_prep else "未筹备平淡过节",
		"day": total_days_survived,
		"source_key": src_key,
		"deltas": deltas,
		"morale_delta": morale_delta,
		"pending_rewards": {},
	})
	while history.size() > EVENT_HISTORY_CAP:
		history.remove_at(0)
	event_state["history"] = history


func _build_festivals_save_dict() -> Dictionary:
	_sync_festival_season_state()
	return {
		"season_key": str(festival_state.get("season_key", Festivals.make_instance_key(year, season_index))),
		"prepared": bool(festival_state.get("prepared", false)),
		"result": str(festival_state.get("result", "")),
		"last_settled_key": str(festival_state.get("last_settled_key", "")),
	}


func _hydrate_festivals_from_data(data: Dictionary) -> void:
	var cur_key: String = Festivals.make_instance_key(year, season_index)
	if not (data.get("extensions") is Dictionary):
		festival_state = Festivals.make_season_state(year, season_index, day_in_season)
		return
	var exts: Dictionary = data["extensions"]
	if not (exts.get("festivals") is Dictionary):
		festival_state = Festivals.make_season_state(year, season_index, day_in_season)
		return
	var raw: Dictionary = exts["festivals"]
	var saved_key: String = str(raw.get("season_key", ""))
	var last_settled: String = str(raw.get("last_settled_key", ""))
	if saved_key != cur_key:
		festival_state = Festivals.make_season_state(year, season_index, day_in_season, last_settled)
		return
	festival_state = {
		"season_key": cur_key,
		"prepared": bool(raw.get("prepared", false)),
		"result": str(raw.get("result", "")),
		"last_settled_key": last_settled,
		"reward_summary": {},
	}


# --- Peaceful Town Animals & Cat Adoption (07-A..07-D) ---

func _make_default_pet_state() -> Dictionary:
	return {
		"exists": false,
		"name": "",
		"feed_count": 0,
		"last_fed_day": 0,
		"adopted": false,
		"companion_rid": 0,
		"home_cx": 0,
		"home_cy": 0,
		"home_house_cx": 0,
		"home_house_cy": 0,
		"home_is_campfire": false,
		"home_bid": -1,
	}


func _reset_pet_state() -> void:
	for cnode in town_cats:
		if is_instance_valid(cnode):
			cnode.queue_free()
	town_cats.clear()
	for dnode in town_ducks:
		if is_instance_valid(dnode):
			dnode.queue_free()
	town_ducks.clear()
	pet_state = _make_default_pet_state()


func _ensure_cat_near_house(house_bid: int, house_cell: Vector2i) -> void:
	if town_cats.size() >= 1:
		return
	if bool(pet_state.get("exists", false)):
		return
	var spawn_cell := _find_cat_spawn_cell(house_cell)
	if spawn_cell == Vector2i(999999, 999999):
		return
	pet_state = {
		"exists": true,
		"name": "",
		"feed_count": 0,
		"last_fed_day": 0,
		"adopted": false,
		"companion_rid": 0,
		"home_cx": spawn_cell.x,
		"home_cy": spawn_cell.y,
		"home_house_cx": house_cell.x,
		"home_house_cy": house_cell.y,
		"home_is_campfire": false,
		"home_bid": house_bid,
	}
	_spawn_pet_cat_node(spawn_cell)


func _find_cat_spawn_cell(center: Vector2i) -> Vector2i:
	for r in range(1, 4):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := center + Vector2i(dx, dy)
				if int(get_terrain_at(c)) == SurfaceRules.TERRAIN_WATER:
					continue
				if occupancy.has(c) or landmark_cell_index.has(c):
					continue
				return c
	if int(get_terrain_at(center)) != SurfaceRules.TERRAIN_WATER:
		return center
	return Vector2i(999999, 999999)


func _spawn_pet_cat_node(start_cell: Vector2i) -> void:
	if town_cats.size() >= 1 or entities_root == null:
		return
	var node: Node2D = TOWN_ANIMAL_SCENE.instantiate()
	entities_root.add_child(node)
	var home_c := Vector2i(int(pet_state.get("home_cx", start_cell.x)), int(pet_state.get("home_cy", start_cell.y)))
	node.setup(self, "cat", start_cell, home_c)
	town_cats.append(node)
	_sync_cat_node_from_state()


func _sync_cat_node_from_state() -> void:
	if town_cats.is_empty():
		return
	var cnode: Node2D = town_cats[0]
	if not is_instance_valid(cnode):
		return
	cnode.pet_name = str(pet_state.get("name", ""))
	cnode.adopted = bool(pet_state.get("adopted", false))
	cnode.companion_rid = int(pet_state.get("companion_rid", 0))
	cnode.home_cell = Vector2i(int(pet_state.get("home_cx", 0)), int(pet_state.get("home_cy", 0)))
	cnode.refresh_label()


func _redirect_pet_home_to_campfire() -> void:
	if not bool(pet_state.get("exists", false)):
		return
	var cf_ids: Array = get_buildings_of_type("campfire")
	var cf_bid: int = int(cf_ids[0]) if not cf_ids.is_empty() else -1
	var target_cell: Vector2i = Vector2i.ZERO
	if cf_bid != -1 and buildings.has(cf_bid):
		target_cell = buildings[cf_bid]["cell"]
	var home_land: Vector2i = _find_cat_spawn_cell(target_cell)
	if home_land == Vector2i(999999, 999999):
		home_land = target_cell
	pet_state["home_bid"] = cf_bid
	pet_state["home_house_cx"] = target_cell.x
	pet_state["home_house_cy"] = target_cell.y
	pet_state["home_is_campfire"] = true
	pet_state["home_cx"] = home_land.x
	pet_state["home_cy"] = home_land.y
	_sync_cat_node_from_state()


func _tick_town_animals(sim_dt: float) -> void:
	for cnode in town_cats:
		if is_instance_valid(cnode):
			cnode.tick_animal(sim_dt)
	for dnode in town_ducks:
		if is_instance_valid(dnode):
			dnode.tick_animal(sim_dt)


func _sync_town_animals() -> void:
	if entities_root == null or camera == null:
		return
	# Clean invalid cat refs & ensure at most 1 cat when at least 1 house exists
	for i in range(town_cats.size() - 1, -1, -1):
		if not is_instance_valid(town_cats[i]):
			town_cats.remove_at(i)
	while town_cats.size() > 1:
		var extra: Node2D = town_cats.pop_back()
		if is_instance_valid(extra):
			extra.queue_free()

	if town_cats.is_empty():
		if bool(pet_state.get("exists", false)):
			var hcell := Vector2i(int(pet_state.get("home_cx", 0)), int(pet_state.get("home_cy", 0)))
			_spawn_pet_cat_node(hcell)
		elif has_building_type("house"):
			var hids: Array = get_buildings_of_type("house")
			if not hids.is_empty() and buildings.has(int(hids[0])):
				var hb: Dictionary = buildings[int(hids[0])]
				_ensure_cat_near_house(int(hids[0]), hb["cell"])

	# Prune off-screen or bridge-overlapped ducks (transient, <= 3 on visible unlocked pure water)
	var ts := float(GameData.TILE_SIZE)
	var vp := get_viewport_rect().size
	var half_w := (vp.x * 0.5) / maxf(0.25, camera.zoom.x) + ts * 4.0
	var half_h := (vp.y * 0.5) / maxf(0.25, camera.zoom.y) + ts * 4.0
	var cam_p := camera.position

	for i in range(town_ducks.size() - 1, -1, -1):
		var dnode: Node2D = town_ducks[i]
		if not is_instance_valid(dnode):
			town_ducks.remove_at(i)
			continue
		var dcell: Vector2i = _world_to_cell(dnode.position)
		var offscreen: bool = absf(dnode.position.x - cam_p.x) > half_w or absf(dnode.position.y - cam_p.y) > half_h
		var bad_water: bool = (int(get_terrain_at(dcell)) != SurfaceRules.TERRAIN_WATER) or (not surface_at(dcell).is_empty()) or (not is_cell_unlocked(dcell))
		if offscreen or bad_water:
			dnode.queue_free()
			town_ducks.remove_at(i)

	if town_ducks.size() >= 3:
		return

	var min_c := int(floor((cam_p.x - half_w + ts * 2.0) / ts))
	var max_c := int(ceil((cam_p.x + half_w - ts * 2.0) / ts))
	var min_r := int(floor((cam_p.y - half_h + ts * 2.0) / ts))
	var max_r := int(ceil((cam_p.y + half_h - ts * 2.0) / ts))
	var water_cands: Array[Vector2i] = []
	for r in range(min_r, max_r + 1):
		for c in range(min_c, max_c + 1):
			var cell := Vector2i(c, r)
			if int(get_terrain_at(cell)) == SurfaceRules.TERRAIN_WATER and surface_at(cell).is_empty() and is_cell_unlocked(cell):
				water_cands.append(cell)

	if water_cands.is_empty():
		return

	var stride: int = maxi(1, int(water_cands.size() / 4))
	var idx: int = 0
	while town_ducks.size() < 3 and idx < water_cands.size():
		var chosen: Vector2i = water_cands[idx]
		var too_close: bool = false
		for d in town_ducks:
			if d.position.distance_to(_cell_to_world(chosen)) < ts * 2.0:
				too_close = true
				break
		if not too_close:
			var dnode: Node2D = TOWN_ANIMAL_SCENE.instantiate()
			entities_root.add_child(dnode)
			dnode.setup(self, "duck", chosen, chosen)
			town_ducks.append(dnode)
		idx += stride


## Opens the cat feeding/adoption modal if a town cat exists.
func open_pet_modal() -> void:
	if pet_modal == null or not bool(pet_state.get("exists", false)):
		return
	if tech_tree_modal != null and tech_tree_modal.is_open():
		tech_tree_modal.close()
	if hero_garrison_modal != null and hero_garrison_modal.is_open():
		hero_garrison_modal.close()
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.close()
	if noble_rank_modal != null and noble_rank_modal.is_open():
		noble_rank_modal.close()
	if caravan_market_modal != null and caravan_market_modal.is_open():
		caravan_market_modal.close()
	if event_inbox_modal != null and event_inbox_modal.is_open():
		event_inbox_modal.close()
	if landmark_modal != null and landmark_modal.is_open():
		landmark_modal.close()
	SfxManager.play_sfx("click", 0.04, -3.0)
	pet_modal.open()


## Feeds the town cat 1 bread (max once per settled day); 3 feeds unlock adoption.
func feed_pet_bread() -> Dictionary:
	if not bool(pet_state.get("exists", false)):
		return {"ok": false, "reason": "镇里还没有猫咪"}
	if int(pet_state.get("last_fed_day", 0)) >= total_days_survived:
		return {"ok": false, "reason": "今天已经喂过面包了，明天再来吧！"}
	if int(resources.get("ration", 0)) < 1:
		return {"ok": false, "reason": "面包不足（需要 1 个面包）"}
	resources["ration"] = int(resources["ration"]) - 1
	pet_state["last_fed_day"] = total_days_survived
	var new_cnt: int = int(pet_state.get("feed_count", 0)) + 1
	pet_state["feed_count"] = new_cnt
	if new_cnt >= 3:
		pet_state["adopted"] = true
	_refresh_hud()
	_save_checkpoint()
	var msg: String = "喂食成功！第 %d 次投喂，已解锁领养与取名！" % new_cnt if new_cnt >= 3 else "喂食成功！累计 %d / 3 次。" % new_cnt
	return {"ok": true, "feed_count": new_cnt, "adopted": bool(pet_state["adopted"]), "message": msg}


## Confirms cat name (trimmed 1..8 chars, pure text) and in-town companion resident_id.
func confirm_pet_adoption(raw_name: String, comp_rid: int) -> Dictionary:
	if not bool(pet_state.get("exists", false)) or not bool(pet_state.get("adopted", false)):
		return {"ok": false, "reason": "需要先累计喂食 3 天面包才能领养"}
	var trimmed: String = raw_name.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "reason": "宠物名字不能为空，请输入 1~8 个字符"}
	if trimmed.length() > 8:
		return {"ok": false, "reason": "宠物名字过长，最多 8 个字符"}

	if comp_rid > 0:
		var comp_v: Node2D = get_villager_by_resident_id(comp_rid)
		if comp_v == null or not is_instance_valid(comp_v) or bool(comp_v.is_dead):
			return {"ok": false, "reason": "选中的镇民已不在镇上，请重新选择"}
		if int(comp_v.state) == int(comp_v.State.ON_EXPEDITION):
			return {"ok": false, "reason": "镇民【%s】正在离镇远征中，不能指定为当前陪伴对象！" % str(comp_v.villager_name)}

	pet_state["name"] = trimmed
	pet_state["companion_rid"] = maxi(0, comp_rid)
	_sync_cat_node_from_state()
	_save_checkpoint()
	return {"ok": true, "name": trimmed, "companion_rid": int(pet_state["companion_rid"]), "message": "已命名【%s】并更新陪伴对象！" % trimmed}


func _build_pet_save_dict() -> Dictionary:
	if not bool(pet_state.get("exists", false)):
		return {}
	return {
		"exists": true,
		"name": str(pet_state.get("name", "")),
		"feed_count": int(pet_state.get("feed_count", 0)),
		"last_fed_day": int(pet_state.get("last_fed_day", 0)),
		"adopted": bool(pet_state.get("adopted", false)),
		"companion_rid": int(pet_state.get("companion_rid", 0)),
		"home_cx": int(pet_state.get("home_cx", 0)),
		"home_cy": int(pet_state.get("home_cy", 0)),
		"home_house_cx": int(pet_state.get("home_house_cx", 0)),
		"home_house_cy": int(pet_state.get("home_house_cy", 0)),
		"home_is_campfire": bool(pet_state.get("home_is_campfire", false)),
	}


func _hydrate_pet_from_data(data: Dictionary) -> void:
	pet_state = _make_default_pet_state()
	var loaded_pet: bool = false
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("pet") is Dictionary and bool((exts["pet"] as Dictionary).get("exists", false)):
			var raw: Dictionary = exts["pet"]
			var hcell := Vector2i(int(raw.get("home_cx", 0)), int(raw.get("home_cy", 0)))
			var hhcell := Vector2i(int(raw.get("home_house_cx", hcell.x)), int(raw.get("home_house_cy", hcell.y)))
			var is_cf: bool = bool(raw.get("home_is_campfire", false))
			var crid: int = maxi(0, int(raw.get("companion_rid", 0)))
			if crid > 0:
				var cv: Node2D = get_villager_by_resident_id(crid)
				if cv == null or not is_instance_valid(cv) or bool(cv.is_dead):
					crid = 0
			var resolved_bid: int = -1
			if is_cf:
				var cf_ids: Array = get_buildings_of_type("campfire")
				resolved_bid = int(cf_ids[0]) if not cf_ids.is_empty() else -1
			else:
				resolved_bid = _find_building_by_cell_and_type(hhcell, "house")
			pet_state = {
				"exists": true,
				"name": str(raw.get("name", "")).strip_edges().left(8),
				"feed_count": maxi(0, int(raw.get("feed_count", 0))),
				"last_fed_day": maxi(0, int(raw.get("last_fed_day", 0))),
				"adopted": bool(raw.get("adopted", false)),
				"companion_rid": crid,
				"home_cx": hcell.x,
				"home_cy": hcell.y,
				"home_house_cx": hhcell.x,
				"home_house_cy": hhcell.y,
				"home_is_campfire": is_cf,
				"home_bid": resolved_bid,
			}
			loaded_pet = true
			if not is_cf and resolved_bid == -1:
				_redirect_pet_home_to_campfire()
			_spawn_pet_cat_node(Vector2i(int(pet_state["home_cx"]), int(pet_state["home_cy"])))

	if not loaded_pet and has_building_type("house"):
		var hids: Array = get_buildings_of_type("house")
		if not hids.is_empty() and buildings.has(int(hids[0])):
			var hb: Dictionary = buildings[int(hids[0])]
			_ensure_cat_near_house(int(hids[0]), hb["cell"])


# --- Neighborhood Synergy & Dirty Cache (08-A..08-D) ---

func _reset_neighborhood_cache() -> void:
	_neighborhood_cache.clear()
	_neighborhood_dirty_bids.clear()
	_bid_cell_cache.clear()
	_neighborhood_avg_score = 0.0
	_neighborhood_avg_dirty = true
	_neighborhood_recompute_count = 0


func _invalidate_neighborhood_near(center_cell: Vector2i, radius: int = 3) -> void:
	for btype in ["house", "bakery"]:
		for bid in get_buildings_of_type(btype):
			if buildings.has(bid):
				var bc: Vector2i = buildings[bid]["cell"]
				if Neighborhood.manhattan_dist(bc, center_cell) <= radius:
					_neighborhood_dirty_bids[bid] = true
	_neighborhood_avg_dirty = true


func _invalidate_all_neighborhood() -> void:
	_neighborhood_cache.clear()
	_neighborhood_dirty_bids.clear()
	for btype in ["house", "bakery"]:
		for bid in get_buildings_of_type(btype):
			_neighborhood_dirty_bids[bid] = true
	_neighborhood_avg_dirty = true


func _collect_neighborhood_sources() -> Dictionary:
	var wh: Array[Vector2i] = []
	for bid in get_buildings_of_type("warehouse"):
		if buildings.has(bid):
			wh.append(buildings[bid]["cell"])
	var sm: Array[Vector2i] = []
	for bid in get_buildings_of_type("smelter"):
		if buildings.has(bid):
			sm.append(buildings[bid]["cell"])
	var fb: Array[Vector2i] = []
	for c_v in surfaces.keys():
		if str((surfaces[c_v] as Dictionary).get("type", "")) == "flowerbed":
			fb.append(c_v as Vector2i)
	return {"wh": wh, "sm": sm, "fb": fb}


func _ensure_neighborhood_cache_ready() -> void:
	if not _neighborhood_dirty_bids.is_empty():
		var srcs: Dictionary = _collect_neighborhood_sources()
		var wh: Array[Vector2i] = srcs["wh"]
		var sm: Array[Vector2i] = srcs["sm"]
		var fb: Array[Vector2i] = srcs["fb"]
		for bid_v in _neighborhood_dirty_bids.keys():
			var bid: int = int(bid_v)
			if not buildings.has(bid):
				_neighborhood_cache.erase(bid)
				continue
			var b: Dictionary = buildings[bid]
			_neighborhood_cache[bid] = Neighborhood.evaluate_building(str(b["type"]), b["cell"], wh, sm, fb)
			_neighborhood_recompute_count += 1
		_neighborhood_dirty_bids.clear()
		_neighborhood_avg_dirty = true

	if _neighborhood_avg_dirty:
		var h_list: Array = get_buildings_of_type("house")
		if h_list.is_empty():
			_neighborhood_avg_score = 0.0
		else:
			var total_s: float = 0.0
			var cnt: int = 0
			for hbid in h_list:
				if buildings.has(hbid):
					total_s += float((_neighborhood_cache.get(hbid, {}) as Dictionary).get("house_score", 0))
					cnt += 1
			_neighborhood_avg_score = total_s / float(cnt) if cnt > 0 else 0.0
		_neighborhood_avg_dirty = false


## Returns cached neighborhood evaluation for bid ("prod_mult", "house_score", "sources").
func get_building_neighborhood_info(bid: int) -> Dictionary:
	_ensure_neighborhood_cache_ready()
	if _neighborhood_cache.has(bid):
		return (_neighborhood_cache[bid] as Dictionary).duplicate(true)
	return {"prod_mult": 1.0, "house_score": 0, "sources": []}


## Returns the arithmetic mean of residential neighborhood scores across all houses (0.0 when no houses).
func get_average_house_neighborhood_score() -> float:
	_ensure_neighborhood_cache_ready()
	return _neighborhood_avg_score


## Returns read-only placement preview impact at cell without mutating buildings or caches.
func get_neighborhood_preview_at(cand_type: String, cell: Vector2i) -> Dictionary:
	var srcs: Dictionary = _collect_neighborhood_sources()
	var houses: Array[Dictionary] = []
	for hbid in get_buildings_of_type("house"):
		if buildings.has(hbid):
			houses.append({"id": hbid, "cell": buildings[hbid]["cell"]})
	var bakeries: Array[Dictionary] = []
	for bbid in get_buildings_of_type("bakery"):
		if buildings.has(bbid):
			bakeries.append({"id": bbid, "cell": buildings[bbid]["cell"]})
	return Neighborhood.preview_candidate(cand_type, cell, houses, bakeries, srcs["wh"], srcs["sm"], srcs["fb"])


## Independent full-scan neighborhood calculation oracle for E2E cache consistency tests.
func compute_neighborhood_oracle_snapshot() -> Dictionary:
	var srcs: Dictionary = _collect_neighborhood_sources()
	var per_bid: Dictionary = {}
	var sum_h: float = 0.0
	var cnt_h: int = 0
	for btype in ["house", "bakery"]:
		for bid in get_buildings_of_type(btype):
			if buildings.has(bid):
				var res: Dictionary = Neighborhood.evaluate_building(btype, buildings[bid]["cell"], srcs["wh"], srcs["sm"], srcs["fb"])
				per_bid[int(bid)] = res
				if btype == "house":
					sum_h += float(res["house_score"])
					cnt_h += 1
	return {
		"per_bid": per_bid,
		"avg_house_score": sum_h / float(cnt_h) if cnt_h > 0 else 0.0,
	}


# --- Town Specialization Policy & Projects (09-A..09-D) ---

func _hydrate_policy_from_data(data: Dictionary) -> void:
	if not (data.get("extensions") is Dictionary):
		policy_state = TownPolicy.make_default_state()
		return
	var exts: Dictionary = data["extensions"]
	if not (exts.get("policy") is Dictionary):
		policy_state = TownPolicy.make_default_state()
		return
	policy_state = TownPolicy.sanitize_state(exts["policy"] as Dictionary)


## Returns the agriculture policy speed multiplier (1.15 or 1.25) for farms/orchards, else 1.0.
func get_policy_prod_mult(btype: String) -> float:
	if btype != "farm" and btype != "orchard":
		return 1.0
	return TownPolicy.get_route_multiplier(policy_state, "agriculture")


## Returns the active commerce route multiplier (1.0, 1.15, or 1.25).
func get_policy_commerce_mult() -> float:
	return TownPolicy.get_route_multiplier(policy_state, "commerce")


## Returns the active scholarship route multiplier (1.0, 1.15, or 1.25).
func get_policy_scholarship_mult() -> float:
	return TownPolicy.get_route_multiplier(policy_state, "scholarship")


## Computes final rounded caravan order gold with active commerce policy multiplier.
func get_policy_caravan_gold(base_gold: int) -> int:
	return TownPolicy.compute_caravan_gold(base_gold, policy_state)


## Selects or switches the settlement specialization route (first pick free; 10-day cooldown & 40 gold to switch).
func choose_town_policy(route_id: String) -> Dictionary:
	if policy_state.is_empty():
		policy_state = TownPolicy.make_default_state()
	var chk: Dictionary = TownPolicy.can_choose_route(policy_state, route_id, noble_rank_index, total_days_survived, int(resources.get("gold", 0)))
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "当前不可切换路线"))}

	var gcost: int = int(chk.get("gold_cost", 0))
	if gcost > 0 and not _consume_resources({"gold": gcost}):
		return {"ok": false, "reason": "金币不足"}

	if str(policy_state.get("route_id", "")).is_empty():
		policy_state["chosen_day"] = total_days_survived
	policy_state["route_id"] = route_id
	policy_state["last_switch_day"] = total_days_survived
	_refresh_hud()
	if caravan_market_modal != null and caravan_market_modal.is_open():
		caravan_market_modal.refresh()
	if noble_rank_modal != null and noble_rank_modal.is_open():
		noble_rank_modal.refresh()
	_save_checkpoint()
	var rname: String = str((TownPolicy.ROUTES[route_id] as Dictionary)["name"])
	return {"ok": true, "route_id": route_id, "message": "已确立城镇方向：【%s】！" % rname}


## Builds the exclusive permanent town project for route_id once (30 wood, 20 stone, 1 blueprint).
func build_policy_project(route_id: String) -> Dictionary:
	if policy_state.is_empty():
		policy_state = TownPolicy.make_default_state()
	var chk: Dictionary = TownPolicy.can_build_project(policy_state, route_id, resources)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "当前不可兴建"))}
	if not _consume_resources(TownPolicy.PROJECT_COST):
		return {"ok": false, "reason": "资源扣除失败"}

	var pid: String = str((TownPolicy.ROUTES[route_id] as Dictionary)["project_id"])
	var projs: Array = policy_state.get("projects", [])
	if not projs.has(pid):
		projs.append(pid)
	policy_state["projects"] = projs
	_refresh_hud()
	if caravan_market_modal != null and caravan_market_modal.is_open():
		caravan_market_modal.refresh()
	if noble_rank_modal != null and noble_rank_modal.is_open():
		noble_rank_modal.refresh()
	_save_checkpoint()
	var pname: String = str((TownPolicy.ROUTES[route_id] as Dictionary)["project_name"])
	return {"ok": true, "project_id": pid, "message": "永久工程【%s】已建成，路线倍率升至 ×1.25！" % pname}


# ============================================================================
# Card 10: Households, Daily Dinner, Aging Children, Kinship & Memories
# ============================================================================

func _hydrate_families_from_data(data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("families") is Dictionary:
			family_state = Households.sanitize_state(exts["families"] as Dictionary)
		else:
			family_state = Households.make_default_state()
	else:
		family_state = Households.make_default_state()

	var bdays: Dictionary = family_state.get("birth_days", {})
	var names_map: Dictionary = family_state.get("names", {})
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rk: String = str(int(v.resident_id))
		names_map[rk] = str(v.villager_name)
		if v.birth_day >= 0:
			bdays[rk] = int(v.birth_day)
		elif bdays.has(rk):
			v.birth_day = int(bdays[rk])
		v.refresh_age_visual()
	family_state["birth_days"] = bdays
	family_state["names"] = names_map


func _build_family_residents_info() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		if rid <= 0:
			continue
		out.append({
			"rid": rid,
			"name": str(v.villager_name),
			"alive": true,
			"in_town": v.state != v.State.ON_EXPEDITION,
			"talent_id": str(v.talent_id),
			"birth_day": int(v.birth_day),
		})
	return out


func _build_family_residents_map() -> Dictionary:
	var by_rid: Dictionary = {}
	for r in _build_family_residents_info():
		by_rid[int(r["rid"])] = r
	return by_rid


func _run_daily_family_step(cur_day: int) -> bool:
	if family_state.is_empty():
		family_state = Households.make_default_state()
	var changed: bool = false
	var names_map: Dictionary = family_state.get("names", {})
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			names_map[str(int(v.resident_id))] = str(v.villager_name)
	family_state["names"] = names_map

	# 1. Partner-loss grief penalty: -5 entertainment/day (min 0) for 2 settled days
	var grief_until: Dictionary = family_state.get("grief_until", {})
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rk: String = str(int(v.resident_id))
		if not grief_until.has(rk):
			continue
		var until_d: int = int(grief_until[rk])
		if cur_day <= until_d:
			v.entertainment_need = maxf(0.0, float(v.entertainment_need) - Households.GRIEF_ENTERTAINMENT_PENALTY)
			changed = true
		else:
			grief_until.erase(rk)
			changed = true
	family_state["grief_until"] = grief_until

	# 2. Child coming-of-age check at age >= CHILD_ADULT_DAYS (20 days)
	var adult_logged: Dictionary = family_state.get("adult_logged", {})
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		var rk: String = str(rid)
		if v.birth_day >= 0 and (cur_day - int(v.birth_day)) >= Households.CHILD_ADULT_DAYS and not bool(adult_logged.get(rk, false)):
			adult_logged[rk] = true
			Households.append_memory(family_state, rid, cur_day, "adult", 0, "")
			v.refresh_age_visual()
			_jobs_dirty = true
			changed = true
			show_alert("喜讯！【%s】今日正式成年，可以参加劳作与探险！" % str(v.villager_name), Color(0.55, 0.96, 0.72), 5.0)
	family_state["adult_logged"] = adult_logged

	var res_info: Array[Dictionary] = _build_family_residents_info()
	var res_map: Dictionary = {}
	for r in res_info:
		res_map[int(r["rid"])] = r

	# 3. Daily adult partner duration counter + 1 deterministic daily dinner (+20 bond)
	if int(family_state.get("last_dinner_day", 0)) < cur_day:
		family_state["last_dinner_day"] = cur_day
		var partners: Dictionary = family_state.get("partners", {})
		var pdays: Dictionary = family_state.get("partner_days", {})
		var counted_pks: Dictionary = {}
		for rk_str in partners.keys():
			var ra: int = int(rk_str)
			var rb: int = int(partners[rk_str])
			var pk_p: String = Households.pair_key(ra, rb)
			if pk_p.is_empty() or counted_pks.has(pk_p):
				continue
			counted_pks[pk_p] = true
			if res_map.has(ra) and res_map.has(rb):
				pdays[pk_p] = int(pdays.get(pk_p, 0)) + 1
				changed = true
		family_state["partner_days"] = pdays

		var pair: Array[int] = Households.pick_daily_dinner_pair(family_state, res_info, cur_day)
		if pair.size() == 2:
			var a: int = pair[0]
			var b: int = pair[1]
			var pk: String = Households.pair_key(a, b)
			var bonds: Dictionary = family_state.get("bonds", {})
			var rec: Dictionary = (bonds[pk] as Dictionary).duplicate() if (bonds.has(pk) and bonds[pk] is Dictionary) else {"score": 0, "last_day": 0}
			var old_score: int = int(rec.get("score", 0))
			var new_score: int = mini(Households.MAX_BOND_SCORE, old_score + Households.DINNER_BOND_GAIN)
			rec["score"] = new_score
			rec["last_day"] = cur_day
			bonds[pk] = rec
			family_state["bonds"] = bonds
			changed = true
			if old_score < Households.FRIEND_THRESHOLD and new_score >= Households.FRIEND_THRESHOLD:
				var na: String = str(res_map[a]["name"])
				var nb: String = str(res_map[b]["name"])
				Households.append_memory(family_state, a, cur_day, "friend", b, nb)
				Households.append_memory(family_state, b, cur_day, "friend", a, na)

	# 4. Trigger partner & child inbox invitations when preconditions hold
	var pending: Array = event_state.get("pending", [])
	var has_house: bool = _count_buildings("house") >= 1
	var asked_partners: Dictionary = family_state.get("asked_partner_pairs", {})
	var rids_sorted: Array[int] = []
	for rid_k in res_map.keys():
		rids_sorted.append(int(rid_k))
	rids_sorted.sort()

	for i in range(rids_sorted.size()):
		for j in range(i + 1, rids_sorted.size()):
			if pending.size() >= EVENT_PENDING_CAP:
				break
			var ra: int = rids_sorted[i]
			var rb: int = rids_sorted[j]
			var pk: String = Households.pair_key(ra, rb)
			if bool(asked_partners.get(pk, false)):
				continue
			if Households.get_bond_score(family_state, ra, rb) < Households.PARTNER_THRESHOLD:
				continue
			var pchk: Dictionary = Households.can_pair_up(family_state, ra, rb, res_map, cur_day, has_house)
			if not bool(pchk.get("ok", false)):
				continue
			var skey: String = "family_partner:%s" % pk
			if _has_event_source_key(skey):
				continue
			asked_partners[pk] = true
			var na: String = str(res_map[ra]["name"])
			var nb: String = str(res_map[rb]["name"])
			enqueue_event(skey, "family_partner", {
				"rid_a": ra,
				"rid_b": rb,
				"title_text": "良缘佳音：%s 与 %s" % [na, nb],
				"body_text": "「%s」与「%s」每日同食、情意相投，希望能正式结为伴侣、共建新家。" % [na, nb],
			})
			changed = true
			break
	family_state["asked_partner_pairs"] = asked_partners

	var asked_children: Dictionary = family_state.get("asked_child_pairs", {})
	var had_children: Dictionary = family_state.get("had_child_pairs", {})
	var pdays2: Dictionary = family_state.get("partner_days", {})
	var partners2: Dictionary = family_state.get("partners", {})
	var seen_child_pks: Dictionary = {}
	for rk_str in partners2.keys():
		if pending.size() >= EVENT_PENDING_CAP:
			break
		var ra: int = int(rk_str)
		var rb: int = int(partners2[rk_str])
		var pk: String = Households.pair_key(ra, rb)
		if pk.is_empty() or seen_child_pks.has(pk):
			continue
		seen_child_pks[pk] = true
		if bool(had_children.get(pk, false)) or bool(asked_children.get(pk, false)):
			continue
		if int(pdays2.get(pk, 0)) < Households.CHILD_PARTNER_WAIT_DAYS:
			continue
		if not has_house or villagers.size() >= get_pop_cap():
			continue
		if not res_map.has(ra) or not res_map.has(rb):
			continue
		if not bool(res_map[ra]["in_town"]) or not bool(res_map[rb]["in_town"]):
			continue
		var ckey: String = "family_child:%s" % pk
		if _has_event_source_key(ckey):
			continue
		asked_children[pk] = true
		var na: String = str(res_map[ra]["name"])
		var nb: String = str(res_map[rb]["name"])
		enqueue_event(ckey, "family_child", {
			"rid_a": ra,
			"rid_b": rb,
			"title_text": "新生命诞生：%s 与 %s" % [na, nb],
			"body_text": "伴侣「%s」与「%s」已相守 %d 天，期盼迎来一位新成员（需备 4 干粮与 4 清水）。" % [na, nb, int(pdays2.get(pk, 0))],
		})
		changed = true
	family_state["asked_child_pairs"] = asked_children
	return changed


func _validate_family_partner_accept(payload: Dictionary) -> Dictionary:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	return Households.can_pair_up(family_state, ra, rb, _build_family_residents_map(), total_days_survived, _count_buildings("house") >= 1)


func _validate_family_child_accept(payload: Dictionary) -> Dictionary:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	var pk: String = Households.pair_key(ra, rb)
	if pk.is_empty():
		return {"ok": false, "reason": "家庭信息无效"}
	var res_map: Dictionary = _build_family_residents_map()
	if not res_map.has(ra) or not res_map.has(rb):
		return {"ok": false, "reason": "父母双方已不在镇上"}
	if Households.get_partner_rid(family_state, ra) != rb:
		return {"ok": false, "reason": "伴侣关系已变更"}
	if bool((family_state.get("had_child_pairs", {}) as Dictionary).get(pk, false)):
		return {"ok": false, "reason": "该伴侣已育有子女"}
	if _count_buildings("house") < 1:
		return {"ok": false, "reason": "需保留民居才可迎接新生"}
	if villagers.size() >= get_pop_cap():
		return {"ok": false, "reason": "镇上人口已满"}
	return {"ok": true, "reason": ""}


func _archive_cancelled_family_event(pending_idx: int, entry: Dictionary, ev_def: Dictionary, reason: String) -> Dictionary:
	var pending: Array = event_state.get("pending", [])
	pending.remove_at(pending_idx)
	event_state["pending"] = pending
	var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
	var history: Array = event_state.get("history", [])
	history.append({
		"instance_id": int(entry.get("instance_id", 0)),
		"event_id": str(entry.get("event_id", "")),
		"title": str(payload.get("title_text", ev_def.get("title", ""))),
		"option_id": "cancelled",
		"option_label": "计划有变（%s）" % reason,
		"day": total_days_survived,
		"source_key": str(entry.get("source_key", "")),
		"deltas": {},
		"morale_delta": 0.0,
		"pending_rewards": {},
	})
	while history.size() > EVENT_HISTORY_CAP:
		history.remove_at(0)
	event_state["history"] = history
	_refresh_hud()
	_save_checkpoint()
	if event_inbox_modal != null and event_inbox_modal.is_open():
		event_inbox_modal.refresh()
	return {
		"ok": true,
		"cancelled": true,
		"reason": "计划有变：%s" % reason,
		"deltas": {},
		"morale_delta": 0.0,
		"pending_rewards": {},
		"followup_event_id": "",
		"due_day": 0,
	}


func _apply_family_partner_accept(payload: Dictionary) -> void:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	var pk: String = Households.pair_key(ra, rb)
	if pk.is_empty():
		return
	var partners: Dictionary = family_state.get("partners", {})
	partners[str(ra)] = rb
	partners[str(rb)] = ra
	family_state["partners"] = partners
	var pdays: Dictionary = family_state.get("partner_days", {})
	pdays[pk] = 0
	family_state["partner_days"] = pdays
	var names_map: Dictionary = family_state.get("names", {})
	var na: String = str(names_map.get(str(ra), "#%d" % ra))
	var nb: String = str(names_map.get(str(rb), "#%d" % rb))
	Households.append_memory(family_state, ra, total_days_survived, "partner", rb, nb)
	Households.append_memory(family_state, rb, total_days_survived, "partner", ra, na)
	show_alert("喜结连理！【%s】与【%s】正式结为伴侣！" % [na, nb], Color(1.0, 0.80, 0.86), 5.0)
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.refresh()


func _pick_child_name(child_rid: int) -> String:
	var used: Dictionary = {}
	for v in villagers:
		if is_instance_valid(v):
			used[str(v.villager_name)] = true
	for n_v in GameData.VILLAGER_NAMES:
		var cand: String = str(n_v)
		if not used.has(cand):
			return cand
	return "新芽#%d" % child_rid


func _apply_family_child_accept(payload: Dictionary) -> void:
	var ra: int = int(payload.get("rid_a", 0))
	var rb: int = int(payload.get("rid_b", 0))
	var pk: String = Households.pair_key(ra, rb)
	var child_rid: int = int(people_state.get("next_id", 1))
	var va: Node2D = get_villager_by_resident_id(ra)
	var vb: Node2D = get_villager_by_resident_id(rb)
	var ta: String = str(va.talent_id) if va != null else ""
	var tb: String = str(vb.talent_id) if vb != null else ""
	var inherited_talent: String = Households.pick_inherited_talent(child_rid, ra, ta, rb, tb, world_seed)
	var cname: String = _pick_child_name(child_rid)
	var spawn_pos: Vector2 = get_town_center_pos() + Vector2(randf_range(-42.0, 42.0), randf_range(24.0, 56.0))
	var cnode: Node2D = _spawn_villager(cname, spawn_pos, "", 20, child_rid, inherited_talent, {}, total_days_survived)

	var parents_map: Dictionary = family_state.get("parents", {})
	parents_map[str(child_rid)] = [ra, rb]
	family_state["parents"] = parents_map

	var children_map: Dictionary = family_state.get("children", {})
	for prid in [ra, rb]:
		var prk: String = str(prid)
		var arr: Array = children_map.get(prk, [])
		if not arr.has(child_rid):
			arr.append(child_rid)
		children_map[prk] = arr
	family_state["children"] = children_map

	var had_map: Dictionary = family_state.get("had_child_pairs", {})
	had_map[pk] = true
	family_state["had_child_pairs"] = had_map

	Households.append_memory(family_state, child_rid, total_days_survived, "birth", 0, "")
	Households.append_memory(family_state, ra, total_days_survived, "birth", child_rid, cname)
	Households.append_memory(family_state, rb, total_days_survived, "birth", child_rid, cname)
	_jobs_dirty = true
	if is_instance_valid(cnode):
		cnode.refresh_age_visual()
	show_alert("喜迎新生！【%s】出生了，正在小镇广场成长！" % cname, Color(0.75, 0.96, 1.0), 5.5)
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.refresh()


func _on_villager_died_family_cleanup(v: Node2D) -> void:
	if family_state.is_empty() or not is_instance_valid(v):
		return
	var rid: int = int(v.resident_id)
	var vname: String = str(v.villager_name)
	var names_map: Dictionary = family_state.get("names", {})
	names_map[str(rid)] = vname
	family_state["names"] = names_map

	var partner_rid: int = Households.get_partner_rid(family_state, rid)
	if partner_rid > 0:
		var partners: Dictionary = family_state.get("partners", {})
		partners.erase(str(rid))
		partners.erase(str(partner_rid))
		family_state["partners"] = partners
		var grief_until: Dictionary = family_state.get("grief_until", {})
		grief_until[str(partner_rid)] = total_days_survived + Households.GRIEF_DAYS
		family_state["grief_until"] = grief_until
		Households.append_memory(family_state, partner_rid, total_days_survived, "loss", rid, vname)

	for child_v in (family_state.get("children", {}) as Dictionary).get(str(rid), []):
		var crid: int = int(child_v)
		if crid > 0:
			Households.append_memory(family_state, crid, total_days_survived, "loss", rid, vname)


# ============================================================================
# Card 11: Frontier Museum & Collectibles Catalog
# ============================================================================

func _hydrate_collection_from_data(data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("collection") is Dictionary:
			collection_state = CollectionCatalog.sanitize_state(exts["collection"] as Dictionary)
		else:
			collection_state = CollectionCatalog.make_default_state()
	else:
		collection_state = CollectionCatalog.make_default_state()

	# One-time migration: grant matching homeland collectible for Card 05 landmarks already resolved prior to Card 11
	var migrated: Dictionary = collection_state.get("migrated_landmarks", {})
	for lm in landmarks_by_id.values():
		if not (lm is Dictionary):
			continue
		if str(lm.get("outcome", "")).is_empty():
			continue
		var lm_id: String = str(lm.get("id", ""))
		var ltype: String = str(lm.get("type", ""))
		if lm_id.is_empty() or bool(migrated.get(lm_id, false)):
			continue
		if CollectionCatalog.LANDMARK_DROPS.has(ltype):
			migrated[lm_id] = true
			CollectionCatalog.grant(collection_state, str(CollectionCatalog.LANDMARK_DROPS[ltype]), 1, total_days_survived)
	collection_state["migrated_landmarks"] = migrated


func _record_collectible_harvest(node_type: String, raw_taken: int, wpos: Vector2) -> void:
	if raw_taken <= 0 or not CollectionCatalog.HARVEST_DROPS.has(node_type):
		return
	if collection_state.is_empty():
		collection_state = CollectionCatalog.make_default_state()
	var drops: Array[String] = CollectionCatalog.record_harvest(collection_state, node_type, raw_taken, total_days_survived)
	if not drops.is_empty():
		var col_id: String = drops[0]
		var cname: String = str((CollectionCatalog.ITEMS[col_id] as Dictionary)["name"])
		show_alert("采集奇遇：发现藏品【%s】x%d！" % [cname, drops.size()], Color(0.82, 0.96, 1.0), 4.5)
		if is_instance_valid(fx_root):
			_spawn_floating_text("+%s x%d" % [cname, drops.size()], wpos + Vector2(0, -18), Color(1.0, 0.92, 0.50))


## Public collectible grant entrypoint (used by landmarks, harvests, and Card 14 quests).
func grant_collectible(item_id: String, qty: int = 1) -> Dictionary:
	if collection_state.is_empty():
		collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.grant(collection_state, item_id, qty, total_days_survived)
	if bool(res.get("ok", false)):
		if museum_modal != null and museum_modal.is_open():
			museum_modal.refresh()
		if pastoral_modal != null and pastoral_modal.is_open():
			pastoral_modal.refresh()
		_save_checkpoint()
	return res


## Donates 1 copy of item_id from the collectible bag to the museum showcase permanently.
func donate_collectible(item_id: String) -> Dictionary:
	if collection_state.is_empty():
		collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.donate(collection_state, item_id)
	if not bool(res.get("ok", false)):
		return res
	var cname: String = str((CollectionCatalog.ITEMS[item_id] as Dictionary)["name"])
	res["message"] = "已将【%s】永久捐入博物展柜！" % cname
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.refresh()
	_save_checkpoint()
	return res


## Sells 1 duplicate copy of an already-exhibited collectible from bag for 5 gold.
func sell_extra_collectible(item_id: String) -> Dictionary:
	if collection_state.is_empty():
		collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.sell_extra(collection_state, item_id)
	if not bool(res.get("ok", false)):
		return res
	var gain: int = int(res.get("gold", CollectionCatalog.SELL_PRICE_GOLD))
	add_resource("gold", gain, get_town_center_pos())
	var cname: String = str((CollectionCatalog.ITEMS[item_id] as Dictionary)["name"])
	res["message"] = "已出售多余【%s】，获 +%d 金币！" % [cname, gain]
	_refresh_hud()
	if pastoral_modal != null and pastoral_modal.is_open():
		pastoral_modal.refresh()
	_save_checkpoint()
	return res


## Claims the completion reward (1 blueprint or 20 gold) and plaque once all 3 distinct items of set_id are exhibited.
func claim_collection_set_reward(set_id: String) -> Dictionary:
	if collection_state.is_empty():
		collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.claim_set_reward(collection_state, set_id)
	if not bool(res.get("ok", false)):
		return res
	var rew: Dictionary = res.get("reward", {})
	for rk in rew.keys():
		var amt: int = int(rew[rk])
		if amt > 0:
			add_resource(str(rk), amt, get_town_center_pos())
	var sdef: Dictionary = CollectionCatalog.SETS[set_id]
	res["message"] = "集齐【%s】，已铭刻「%s」并获 %s！" % [str(sdef["name"]), str(res.get("plaque", "")), str(sdef["reward_label"])]
	_refresh_hud()
	_save_checkpoint()
	return res


func get_collection_summary() -> Dictionary:
	if collection_state.is_empty():
		return {"donated": 0, "total": CollectionCatalog.ITEM_ORDER.size(), "bag_total": 0}
	return {
		"donated": CollectionCatalog.get_donated_count(collection_state),
		"total": CollectionCatalog.ITEM_ORDER.size(),
		"bag_total": CollectionCatalog.get_total_bag_count(collection_state),
	}


func open_museum_modal(focus_id: String = "") -> void:
	if museum_modal == null:
		return
	museum_modal.open(focus_id)


# ============================================================================
# Card 12: Situation-Aware Event Director & Snapshot History
# ============================================================================

func _hydrate_director_from_data(data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("director") is Dictionary:
			director_state = EventDirector.sanitize_state(exts["director"] as Dictionary, villagers_lost, total_days_survived)
			return
	director_state = EventDirector.make_default_state(villagers_lost, total_days_survived)


func _build_director_snapshot(cur_day: int, has_followup_today: bool) -> Dictionary:
	var in_town_pop: int = 0
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and v.state != v.State.ON_EXPEDITION:
			in_town_pop += 1

	var pending_reg: int = 0
	var pending: Array = event_state.get("pending", [])
	for item in pending:
		if not (item is Dictionary):
			continue
		if bool(item.get("is_followup", false)):
			continue
		var peid: String = str(item.get("event_id", ""))
		if not peid.begins_with("family_"):
			pending_reg += 1

	return {
		"day": cur_day,
		"seed": world_seed,
		"is_festival_day": day_in_season == Festivals.CELEBRATION_DAY,
		"wheat": int(resources.get("food", 0)),
		"bread": int(resources.get("ration", 0)),
		"pop": in_town_pop,
		"gold": int(resources.get("gold", 0)),
		"villagers_lost": villagers_lost,
		"pending_regular_count": pending_reg,
		"has_followup_today": has_followup_today,
		"inbox_full": pending.size() >= EVENT_PENDING_CAP,
	}


# ============================================================================
# Card 13: Neighbor Diplomacy, Aid Cooldowns & 3-Day Treaties
# ============================================================================

func _hydrate_diplomacy_from_data(data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("diplomacy") is Dictionary:
			diplomacy_state = Diplomacy.sanitize_state(exts["diplomacy"] as Dictionary)
		else:
			diplomacy_state = Diplomacy.make_default_state()
	else:
		diplomacy_state = Diplomacy.make_default_state()

	# Pre-13 save migration: mark met only for already-resolved landmarks without granting aid/treaty rewards
	for lm in landmarks_by_id.values():
		if not (lm is Dictionary) or str(lm.get("outcome", "")).is_empty():
			continue
		var dfid: String = Diplomacy.get_faction_for_landmark(str(lm.get("type", "")))
		if not dfid.is_empty():
			Diplomacy.mark_met(diplomacy_state, dfid, total_days_survived, false)


func _flush_queued_diplomacy_letters(cur_day: int) -> bool:
	if diplomacy_state.is_empty():
		return false
	var ql: Array = diplomacy_state.get("queued_letters", [])
	if ql.is_empty():
		return false
	ql.sort()
	var dlk: Dictionary = diplomacy_state.get("delivered_letter_keys", {})
	var pending: Array = event_state.get("pending", [])
	var remaining: Array[String] = []
	var sent_any: bool = false
	for qv in ql:
		var fid: String = str(qv)
		if not Diplomacy.FACTIONS.has(fid):
			continue
		var skey: String = "diplomacy_contact:%s" % fid
		if bool(dlk.get(skey, false)) or _has_event_source_key(skey):
			dlk[skey] = true
			continue
		if pending.size() >= EVENT_PENDING_CAP:
			remaining.append(fid)
			continue
		var ev_id: String = str((Diplomacy.FACTIONS[fid] as Dictionary)["event_id"])
		if _append_pending_event(ev_id, cur_day, cur_day, skey, true, {"faction_id": fid}) != -1:
			dlk[skey] = true
			sent_any = true
		else:
			remaining.append(fid)
	diplomacy_state["queued_letters"] = remaining
	diplomacy_state["delivered_letter_keys"] = dlk
	return sent_any


func _record_diplomacy_aid_success(faction_id: String, via_label: String) -> int:
	if diplomacy_state.is_empty():
		diplomacy_state = Diplomacy.make_default_state()
	var facs: Dictionary = diplomacy_state.get("factions", {})
	var fstate: Dictionary = facs.get(faction_id, {})
	fstate["last_aid_day"] = total_days_survived
	facs[faction_id] = fstate
	diplomacy_state["factions"] = facs
	var new_rel: int = Diplomacy.adjust_relation(diplomacy_state, faction_id, Diplomacy.AID_REL_GAIN)
	var fdef: Dictionary = Diplomacy.FACTIONS[faction_id]
	Diplomacy.append_history(diplomacy_state, faction_id, {
		"day": total_days_survived,
		"kind": "aid",
		"status": "aid_ok",
		"detail": "%s %s（消耗 %s）" % [via_label, str(fdef["short_name"]), str(fdef["aid_label"])],
		"rel_delta": Diplomacy.AID_REL_GAIN,
		"rel_after": new_rel,
		"treaty_id": 0,
	})
	if caravan_market_modal != null and caravan_market_modal.is_open() and not is_settling_new_day:
		caravan_market_modal.refresh()
	return new_rel


## Manual aid action triggered from CaravanMarketModal's Neighbor Diplomacy tab.
func aid_diplomacy_faction(faction_id: String) -> Dictionary:
	if diplomacy_state.is_empty():
		diplomacy_state = Diplomacy.make_default_state()
	var chk: Dictionary = Diplomacy.check_aid(diplomacy_state, faction_id, total_days_survived, resources)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "无法援助"))}
	var cost: Dictionary = chk.get("cost", {})
	if not _consume_resources(cost):
		return {"ok": false, "reason": "库存不足，扣款失败"}
	var new_rel: int = _record_diplomacy_aid_success(faction_id, "主动援助")
	_refresh_hud()
	_save_checkpoint()
	var fname: String = str((Diplomacy.FACTIONS[faction_id] as Dictionary)["name"])
	return {"ok": true, "relation": new_rel, "message": "已向【%s】援助 %s，关系升至 %d！" % [fname, str((Diplomacy.FACTIONS[faction_id] as Dictionary)["aid_label"]), new_rel]}


## Signs a 3-day treaty with faction_id (starts cur_day + 1, no resources deducted on signing day).
func sign_diplomacy_treaty(faction_id: String) -> Dictionary:
	if diplomacy_state.is_empty():
		diplomacy_state = Diplomacy.make_default_state()
	var res: Dictionary = Diplomacy.sign_treaty(diplomacy_state, faction_id, total_days_survived)
	if not bool(res.get("ok", false)):
		return res
	_refresh_hud()
	_save_checkpoint()
	var fname: String = str((Diplomacy.FACTIONS[faction_id] as Dictionary)["name"])
	res["message"] = "已签署【%s】三日协议 #%d（第 %d~%d 天每日交割）！" % [fname, int(res["treaty_id"]), int(res["start_day"]), int(res["end_day"])]
	return res


func _settle_daily_diplomacy_treaty(cur_day: int) -> bool:
	if diplomacy_state.is_empty():
		return false
	var active: Dictionary = diplomacy_state.get("active_treaty", {})
	if active.is_empty():
		return false
	var tid: int = int(active.get("id", 0))
	var fid: String = str(active.get("faction_id", ""))
	if not Diplomacy.FACTIONS.has(fid):
		return false
	var start_d: int = int(active.get("start_day", 999999))
	var runs: int = int(active.get("total_runs", 0))
	if cur_day < start_d or runs >= Diplomacy.TREATY_DURATION_DAYS:
		return false
	var ddays: Dictionary = active.get("delivered_days", {})
	if ddays.has(str(cur_day)):
		return false

	var fdef: Dictionary = Diplomacy.FACTIONS[fid]
	var give_d: Dictionary = fdef["treaty_give"]
	var take_d: Dictionary = fdef["treaty_take"]
	var gkey: String = str(give_d.keys()[0])
	var gneed: int = int(give_d[gkey])
	var tkey: String = str(take_d.keys()[0])
	var tgain: int = int(take_d[tkey])

	var prev_g: int = int(resources.get(gkey, 0))
	var prev_t: int = int(resources.get(tkey, 0))
	var after_g: int = prev_g
	var after_t: int = prev_t
	var status: String = ""
	var rel_delta: int = 0
	var summary_txt: String = ""

	if prev_g < gneed:
		status = "shortage"
		rel_delta = Diplomacy.TREATY_SHORTAGE_REL
		summary_txt = "协议#%d 缺货违约（%s %d/%d→不变）" % [tid, GameData.get_resource_name(gkey), prev_g, gneed]
	elif prev_t + tgain > resource_cap:
		status = "warehouse_full"
		rel_delta = 0
		summary_txt = "协议#%d 仓库已满暂停（%s %d/%d，双方不动）" % [tid, GameData.get_resource_name(tkey), prev_t, resource_cap]
	else:
		_consume_resources(give_d)
		add_resource(tkey, tgain, get_town_center_pos())
		after_g = int(resources.get(gkey, 0))
		after_t = int(resources.get(tkey, 0))
		status = "success"
		rel_delta = Diplomacy.TREATY_SUCCESS_REL
		summary_txt = "协议#%d 交割：%s %d→%d，%s %d→%d" % [
			tid,
			GameData.get_resource_name(gkey), prev_g, after_g,
			GameData.get_resource_name(tkey), prev_t, after_t,
		]

	ddays[str(cur_day)] = status
	active["delivered_days"] = ddays
	active["total_runs"] = runs + 1
	active["last_result"] = summary_txt
	active["last_reason"] = status
	diplomacy_state["active_treaty"] = active

	var new_rel: int = Diplomacy.adjust_relation(diplomacy_state, fid, rel_delta)
	Diplomacy.append_history(diplomacy_state, fid, {
		"day": cur_day,
		"kind": "treaty_day",
		"status": status,
		"detail": summary_txt,
		"rel_delta": rel_delta,
		"rel_after": new_rel,
		"treaty_id": tid,
	})

	if int(active["total_runs"]) >= Diplomacy.TREATY_DURATION_DAYS:
		Diplomacy.append_history(diplomacy_state, fid, {
			"day": cur_day,
			"kind": "treaty_archive",
			"status": "archived",
			"detail": "协议 #%d 已完成全部 %d 次交割并归档" % [tid, Diplomacy.TREATY_DURATION_DAYS],
			"rel_delta": 0,
			"rel_after": new_rel,
			"treaty_id": tid,
		})
		diplomacy_state["active_treaty"] = {}
	return true


## Read-only query returning met neighbor settlements (used by Card 15 annual chronicle & modal summaries).
func get_diplomacy_met_factions() -> Array[Dictionary]:
	if diplomacy_state.is_empty():
		return []
	return Diplomacy.get_met_factions(diplomacy_state)


# ============================================================================
# Card 14: Underground Mine Cave Graph Exploration
# ============================================================================

func _hydrate_cave_from_data(data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("cave") is Dictionary:
			cave_state = CaveRun.sanitize_state(exts["cave"] as Dictionary)
			return
	cave_state = CaveRun.make_default_state()


func has_cave_active_or_pending() -> bool:
	if cave_state.is_empty():
		return false
	return (not (cave_state.get("active_run", {}) as Dictionary).is_empty()) or (not (cave_state.get("pending_claim", {}) as Dictionary).is_empty())


func can_start_cave_run(landmark_id: String) -> Dictionary:
	if cave_state.is_empty():
		cave_state = CaveRun.make_default_state()
	var lm: Dictionary = get_landmark_info(landmark_id)
	return CaveRun.can_start_run(cave_state, landmark_id, lm, total_days_survived, resources)


func start_cave_run(landmark_id: String) -> Dictionary:
	if cave_state.is_empty():
		cave_state = CaveRun.make_default_state()
	var chk: Dictionary = can_start_cave_run(landmark_id)
	if not bool(chk.get("ok", false)):
		return chk
	if not _consume_resources(CaveRun.ENTRY_COST):
		return {"ok": false, "reason": "物资扣除失败"}
	var res: Dictionary = CaveRun.begin_run(cave_state, landmark_id, total_days_survived)
	_refresh_hud()
	_save_checkpoint()
	return res


func step_cave_run(target_node_id: String) -> Dictionary:
	if cave_state.is_empty():
		return {"ok": false, "reason": "无进行中的探洞"}
	var res: Dictionary = CaveRun.step_to(cave_state, target_node_id)
	if not bool(res.get("ok", false)):
		return res
	if bool(res.get("finished", false)):
		var mode: String = str(res.get("exit_mode", ""))
		if mode == "safe_return":
			res["message"] = "安全返回洞口！全部战利品已转入待领，请点击结清。"
		else:
			res["message"] = "灯油已耗尽触发紧急撤离！普通资源已减半，蓝图与藏品全数保留。"
	else:
		var nname: String = str((CaveRun.NODES[target_node_id] as Dictionary)["name"])
		if bool(res.get("first_visit", false)):
			res["message"] = "抵达【%s】并完成搜寻！" % nname
		else:
			res["message"] = "返回【%s】（已搜过，消耗 1 灯油）。" % nname
	_refresh_hud()
	_save_checkpoint()
	return res


func retreat_cave_run() -> Dictionary:
	if cave_state.is_empty():
		return {"ok": false, "reason": "无进行中的探洞"}
	var res: Dictionary = CaveRun.retreat_now(cave_state)
	if not bool(res.get("ok", false)):
		return res
	res["message"] = "已主动撤离矿洞（普通资源折半保留，蓝图与藏品全留），请一次性结清战利品。"
	_refresh_hud()
	_save_checkpoint()
	return res


func claim_cave_pending() -> Dictionary:
	if cave_state.is_empty():
		return {"ok": false, "reason": "暂无待领探洞战利品"}
	var chk: Dictionary = CaveRun.can_claim_pending(cave_state, resources, resource_cap)
	if not bool(chk.get("ok", false)):
		return chk
	var pc: Dictionary = cave_state["pending_claim"]
	var pres: Dictionary = pc.get("resources", {})
	var pcol: Dictionary = pc.get("collectibles", {})
	for rk in pres.keys():
		var amt: int = int(pres[rk])
		if amt > 0:
			add_resource(str(rk), amt, get_town_center_pos())
	for ck in pcol.keys():
		var camt: int = int(pcol[ck])
		if camt > 0:
			grant_collectible(str(ck), camt)
	cave_state["pending_claim"] = {}
	_refresh_hud()
	_save_checkpoint()
	return {"ok": true, "message": "战利品已一次性全部结清带回小镇！"}


func open_cave_modal() -> void:
	if cave_modal == null:
		return
	cave_modal.open()


# ============================================================================
# Card 15: First Outpost, Daily Simulation, Two-Way Shipments & Transfers
# ============================================================================

func _hydrate_outpost_from_data(data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("outpost") is Dictionary:
			outpost_state = Outpost.sanitize_state(exts["outpost"] as Dictionary)
		else:
			outpost_state = Outpost.make_default_state()
	else:
		outpost_state = Outpost.make_default_state()

	# Keep next resident ID above any resident currently stationed at the outpost
	var max_orid: int = 0
	for r in outpost_state.get("residents", []):
		if r is Dictionary:
			max_orid = maxi(max_orid, int((r as Dictionary).get("resident_id", 0)))
	if max_orid > 0:
		people_state["next_id"] = maxi(int(people_state.get("next_id", 1)), max_orid + 1)


func _count_in_town_adults() -> int:
	var cnt: int = 0
	for v in villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			if not v.is_child() and v.state != v.State.ON_EXPEDITION:
				cnt += 1
	return cnt


func _is_villager_eligible_for_outpost(v: Node2D) -> bool:
	if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
		return false
	if v.is_child():
		return false
	if v.state == v.State.ON_EXPEDITION or bool(v.is_hiding) or v.state == v.State.HIDING:
		return false
	if int(v.carry_amount) > 0 or not str(v.carry_type).is_empty():
		return false
	var rid: int = int(v.resident_id)
	if rid <= 0:
		return false
	if Households.get_partner_rid(family_state, rid) > 0:
		return false
	for cid_v in (family_state.get("children", {}) as Dictionary).get(str(rid), []):
		var cid: int = int(cid_v)
		if cid > 0 and not Households.is_adult(family_state, cid, total_days_survived):
			return false
	return true


## Returns live main-town villagers meeting all 15-B/15-E outpost transfer eligibility rules.
func get_eligible_outpost_transfer_villagers() -> Array[Node2D]:
	var out: Array[Node2D] = []
	for v in villagers:
		if _is_villager_eligible_for_outpost(v):
			out.append(v)
	return out


## Read-only founding quote evaluating rank, neighbor contact, adult counts, and stocks without mutating anything.
func get_outpost_founding_quote() -> Dictionary:
	if outpost_state.is_empty():
		outpost_state = Outpost.make_default_state()
	var total_adults: int = _count_in_town_adults()
	var elig_cnt: int = get_eligible_outpost_transfer_villagers().size()
	var met_cnt: int = get_diplomacy_met_factions().size()
	return Outpost.get_founding_quote(outpost_state, resources, noble_rank_index, met_cnt, total_adults, elig_cnt)


func _snapshot_villager_for_outpost(v: Node2D) -> Dictionary:
	var xp_copy: Dictionary = {}
	for jk in v.job_xp.keys():
		xp_copy[str(jk)] = int(v.job_xp[jk])
	return {
		"resident_id": int(v.resident_id),
		"name": str(v.villager_name),
		"trait_id": str(v.trait_id),
		"talent_id": str(v.talent_id),
		"affinity": int(v.affinity),
		"gifts_today": int(v.gifts_today),
		"job_xp": xp_copy,
		"birth_day": int(v.birth_day),
		"appearance_variant": int(v.appearance_variant),
		"moved_day": total_days_survived,
	}


func _detach_villager_to_outpost(v: Node2D) -> Dictionary:
	var snap: Dictionary = _snapshot_villager_for_outpost(v)
	var rid: int = int(v.resident_id)
	_clear_assignment_for_resident(rid)
	if bool(pet_state.get("exists", false)) and int(pet_state.get("companion_rid", 0)) == rid:
		pet_state["companion_rid"] = 0
		_sync_cat_node_from_state()
	villagers.erase(v)
	v.queue_free()
	_jobs_dirty = true
	return snap


## Founds the player's first outpost after full precondition validation; never calls on_villager_died.
func found_outpost(outpost_name: String, route_id: String, chosen_rids: Array) -> Dictionary:
	if outpost_state.is_empty():
		outpost_state = Outpost.make_default_state()
	var tname: String = outpost_name.strip_edges()
	if tname.length() < 1 or tname.length() > Outpost.NAME_MAX_LEN:
		return {"ok": false, "reason": "分镇名称须为 1 至 %d 个字符" % Outpost.NAME_MAX_LEN}
	if not Outpost.ROUTES.has(route_id):
		return {"ok": false, "reason": "请选择农庄或矿镇路线"}
	if chosen_rids.size() != 2 or int(chosen_rids[0]) == int(chosen_rids[1]):
		return {"ok": false, "reason": "须选择 2 名不同的成年镇民出发"}

	var q: Dictionary = get_outpost_founding_quote()
	if not bool(q.get("ok", false)):
		return {"ok": false, "reason": "；".join(q.get("reasons", ["条件尚不满足"]))}

	var v1: Node2D = get_villager_by_resident_id(int(chosen_rids[0]))
	var v2: Node2D = get_villager_by_resident_id(int(chosen_rids[1]))
	if not _is_villager_eligible_for_outpost(v1) or not _is_villager_eligible_for_outpost(v2):
		return {"ok": false, "reason": "所选镇民不满足分镇派遣条件"}
	if (_count_in_town_adults() - 2) < Outpost.MIN_MAIN_ADULTS_LEFT:
		return {"ok": false, "reason": "主镇须保留至少 %d 名成年人" % Outpost.MIN_MAIN_ADULTS_LEFT}

	var total_cost: Dictionary = q["total_cost"]
	if not _consume_resources(total_cost):
		return {"ok": false, "reason": "主镇物资扣除失败"}

	var s1: Dictionary = _detach_villager_to_outpost(v1)
	var s2: Dictionary = _detach_villager_to_outpost(v2)
	outpost_state["exists"] = true
	outpost_state["name"] = tname
	outpost_state["route"] = route_id
	outpost_state["founded_day"] = total_days_survived
	outpost_state["last_settled_day"] = total_days_survived
	outpost_state["stock"] = {"wood": 0, "stone": 0, "food": int(Outpost.INIT_TRANSFER["food"]), "water": int(Outpost.INIT_TRANSFER["water"]), "ore": 0}
	outpost_state["residents"] = [s1, s2]
	outpost_state["last_daily_note"] = "第 %d 天建镇成立，明日开始每日消费与生产" % total_days_survived
	Outpost.append_ledger(outpost_state, total_days_survived, "found", "成立分镇【%s】，%s、%s 驻守（携 20 小麦 20 水）" % [tname, str(s1["name"]), str(s2["name"])], {"food": 20, "water": 20})
	_refresh_hud()
	_save_checkpoint()
	show_alert("分镇【%s】正式建成！可在顶部「分镇」按钮管理运输与人员。" % tname, Color(0.55, 0.96, 0.72), 5.5)
	return {"ok": true, "message": "分镇【%s】建立成功！" % tname}


func _settle_outpost_arrivals(cur_day: int) -> bool:
	if outpost_state.is_empty() or not bool(outpost_state.get("exists", false)):
		return false
	var res: Dictionary = ShipmentRules.process_arrivals(outpost_state, resources, resource_cap, cur_day)
	var settled: Array = res.get("settled", [])
	var waiting: Array = res.get("waiting", [])
	for sb in settled:
		var dir_lbl: String = "主镇→分镇" if str(sb["dir"]) == "to_outpost" else "分镇→主镇"
		var rnote: String = "（退回返仓）" if bool(sb.get("returned", false)) else ""
		Outpost.append_ledger(outpost_state, cur_day, "shipment_arrived", "批次 #%d 到货%s：%s %s x%d" % [
			int(sb["id"]), rnote, dir_lbl, GameData.get_resource_name(str(sb["item"])), int(sb["qty"])
		], {})
	for wb in waiting:
		Outpost.append_ledger(outpost_state, cur_day, "shipment_wait", "批次 #%d 目标仓满待卸：%s x%d" % [
			int(wb["id"]), GameData.get_resource_name(str(wb["item"])), int(wb["qty"])
		], {})
	return (not settled.is_empty()) or (not waiting.is_empty())


func _settle_outpost_daily(cur_day: int) -> bool:
	if outpost_state.is_empty() or not bool(outpost_state.get("exists", false)):
		return false
	var res: Dictionary = Outpost.settle_daily(outpost_state, cur_day)
	return bool(res.get("settled", false))


## Dispatches 1..20 units of wood/stone/food/water/ore between main town and outpost (arrives after 2 days).
func dispatch_outpost_shipment(dir: String, item_id: String, qty: int) -> Dictionary:
	if outpost_state.is_empty():
		outpost_state = Outpost.make_default_state()
	var res: Dictionary = ShipmentRules.create_shipment(outpost_state, dir, item_id, qty, resources, total_days_survived)
	if not bool(res.get("ok", false)):
		return res
	var b: Dictionary = res["batch"]
	var dir_lbl: String = "主镇→分镇" if dir == "to_outpost" else "分镇→主镇"
	Outpost.append_ledger(outpost_state, total_days_survived, "shipment_send", "发出批次 #%d（%s）：%s x%d，预计第 %d 天到达" % [
		int(b["id"]), dir_lbl, GameData.get_resource_name(item_id), qty, int(b["arrive_day"])
	], {})
	_refresh_hud()
	_save_checkpoint()
	res["message"] = "已发出批次 #%d（%s x%d），将于第 %d 天到达！" % [int(b["id"]), GameData.get_resource_name(item_id), qty, int(b["arrive_day"])]
	return res


## Returns a waiting_unload batch back toward its original sender keeping batch ID and origin slot locked.
func return_outpost_shipment(batch_id: int) -> Dictionary:
	if outpost_state.is_empty():
		return {"ok": false, "reason": "尚未建立分镇"}
	var res: Dictionary = ShipmentRules.return_waiting_shipment(outpost_state, batch_id, total_days_survived)
	if not bool(res.get("ok", false)):
		return res
	var b: Dictionary = res["batch"]
	Outpost.append_ledger(outpost_state, total_days_survived, "shipment_return", "批次 #%d 已发起退回（%s x%d，第 %d 天返抵）" % [
		batch_id, GameData.get_resource_name(str(b["item"])), int(b["qty"]), int(b["arrive_day"])
	], {})
	_refresh_hud()
	_save_checkpoint()
	res["message"] = "批次 #%d 已退回原仓库，预计第 %d 天到达！" % [batch_id, int(b["arrive_day"])]
	return res


## Transfers one eligible adult villager from main town to outpost (cap 4, keeping >=2 main adults).
func transfer_villager_to_outpost(rid: int) -> Dictionary:
	if outpost_state.is_empty() or not bool(outpost_state.get("exists", false)):
		return {"ok": false, "reason": "尚未建立分镇"}
	var o_res: Array = outpost_state.get("residents", [])
	if o_res.size() >= Outpost.MAX_OUTPOST_POP:
		return {"ok": false, "reason": "分镇人口已达上限（%d 人）" % Outpost.MAX_OUTPOST_POP}
	if (_count_in_town_adults() - 1) < Outpost.MIN_MAIN_ADULTS_LEFT:
		return {"ok": false, "reason": "主镇须保留至少 %d 名成年人" % Outpost.MIN_MAIN_ADULTS_LEFT}
	var v: Node2D = get_villager_by_resident_id(rid)
	if not _is_villager_eligible_for_outpost(v):
		return {"ok": false, "reason": "该镇民不满足派遣条件"}
	var snap: Dictionary = _detach_villager_to_outpost(v)
	o_res.append(snap)
	outpost_state["residents"] = o_res
	Outpost.append_ledger(outpost_state, total_days_survived, "resident_in", "调派 #%d %s 前往分镇驻守" % [rid, str(snap["name"])], {})
	_refresh_hud()
	_save_checkpoint()
	return {"ok": true, "message": "已将 #%d %s 调往分镇！" % [rid, str(snap["name"])]}


## Recalls one resident from outpost back to main town preserving resident_id, XP, traits, gifts_today & family.
func recall_villager_from_outpost(rid: int) -> Dictionary:
	if outpost_state.is_empty() or not bool(outpost_state.get("exists", false)):
		return {"ok": false, "reason": "尚未建立分镇"}
	if villagers.size() >= get_pop_cap():
		return {"ok": false, "reason": "主镇人口已满，无法接回驻民"}
	var o_res: Array = outpost_state.get("residents", [])
	if o_res.size() <= Outpost.MIN_OUTPOST_POP_LEFT:
		return {"ok": false, "reason": "分镇须保留至少 %d 名驻民" % Outpost.MIN_OUTPOST_POP_LEFT}

	var found_idx: int = -1
	var snap: Dictionary = {}
	for i in range(o_res.size()):
		if o_res[i] is Dictionary and int((o_res[i] as Dictionary).get("resident_id", 0)) == rid:
			found_idx = i
			snap = o_res[i]
			break
	if found_idx == -1:
		return {"ok": false, "reason": "分镇中未找到居民 #%d" % rid}

	o_res.remove_at(found_idx)
	outpost_state["residents"] = o_res
	var spawn_pos: Vector2 = get_town_center_pos() + Vector2(randf_range(-36.0, 36.0), randf_range(18.0, 48.0))
	var vnode: Node2D = _spawn_villager(
		str(snap.get("name", "")),
		spawn_pos,
		str(snap.get("trait_id", "")),
		int(snap.get("affinity", 0)),
		rid,
		str(snap.get("talent_id", "")),
		snap.get("job_xp", {}),
		int(snap.get("birth_day", -1))
	)
	vnode.gifts_today = clampi(int(snap.get("gifts_today", 0)), 0, 2)
	if snap.has("appearance_variant"):
		vnode.appearance_variant = int(snap["appearance_variant"])
		vnode._refresh_appearance()
	Outpost.append_ledger(outpost_state, total_days_survived, "resident_out", "接回 #%d %s 返回主镇" % [rid, str(snap.get("name", ""))], {})
	_refresh_hud()
	_save_checkpoint()
	return {"ok": true, "message": "已将 #%d %s 接回主镇！" % [rid, str(snap.get("name", ""))]}


func open_outpost_modal() -> void:
	if outpost_modal == null:
		return
	outpost_modal.open()
