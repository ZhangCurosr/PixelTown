extends Node2D

const PopulationApi = preload("res://modules/population/population_api.gd")
const AgentAiApi = preload("res://modules/intelligence/agent_ai_api.gd")

@export var villager_name: String = "阿木"
@export var move_speed: float = 82.0
@export var max_energy: float = 100.0
@export var max_hp: float = 65.0

enum State {
	IDLE,
	MOVING,
	GATHERING,
	HAULING,
	EXTINGUISHING,
	REPAIRING,
	FLEEING,
	HIDING,
	RESTING,
	HEALING,
	CELEBRATING,
	ON_EXPEDITION,
	STRIKING,
}

var state: State = State.IDLE
var strike_timer: float = 0.0
var energy: float = 100.0
var hunger: float = 95.0 # 0..100
var thirst: float = 95.0 # 0..100
var clothing_need: float = 84.0 # 0..100
var entertainment_need: float = 82.0 # 0..100
var faith_need: float = 82.0 # 0..100
var hp: float = 65.0
var is_sick: bool = false
var is_dead: bool = false
var is_hiding: bool = false

# Pastoral Bond & Personality State
var resident_id: int = 0
var talent_id: String = ""
var job_xp: Dictionary = {"farm": 0, "iron_mine": 0, "bakery": 0}
var trait_id: String = "industrious"
var affinity: int = 0 # 0..500 (100 per heart, max 5 hearts)
var gifts_today: int = 0

# Assigned workplace building & profession appearance
var job_building_id: int = -1
var job_type: String = ""
var birth_day: int = -1
var appearance_variant: int = 0
var _using_custom_sprite: bool = false
var _custom_base_scale: float = 1.0
var _appearance_mat: ShaderMaterial = null
var hat_overlay: Sprite2D = null
var tool_overlay: Sprite2D = null

var carry_type: String = ""
var carry_amount: int = 0

var target_pos: Vector2 = Vector2.ZERO
var target_node_id: int = -1
var target_building_id: int = -1
var shelter_building_id: int = -1
var shelter_name: String = ""
var work_timer: float = 0.0
var idle_timer: float = 0.4
var anim_timer: float = 0.0
var anim_frame_idx: int = 0
var _lod_tier: String = "L1"
var _lod_accum_dt: float = 0.0
var celebration_timer: float = 0.0
var _status_text: String = ""
var _warn_cooldown: float = 0.0
var _route_cells: Array[Vector2i] = []
var _route_idx: int = 0
var _route_goal_cell: Vector2i = Vector2i(999999, 999999)
var _route_surface_ver: int = -1
var _route_is_unreachable: bool = false
var route_search_count: int = 0
var decision_count: int = 0
var _unreachable_nodes: Dictionary = {} # rid -> surface_version
var last_ai_decision: Dictionary = {}
var ai_known_messages: Array[Dictionary] = []
var ai_commitments: Dictionary = {}
var ai_next_reeval_time: float = 0.0
var ai_current_task_id: String = ""
var ai_wait_state: Dictionary = {}
var ai_long_wait_sec: float = 0.0
var ai_sim_clock_sec: float = 0.0

const WALK_FRAMES: Array[int] = [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]
const WALK_FPS: float = 11.0
const SHEET_COLS: int = 6
const SHEET_ROWS: int = 5
const BASE_SPRITE_SCALE: float = 38.0 / 251.0
const CHILD_VISUAL_SCALE: float = 0.76

var controller: Node = null

@onready var shadow: ColorRect = $Shadow
@onready var sprite: Sprite2D = $Sprite2D
@onready var carry_icon: Sprite2D = $CarryIcon
@onready var name_label: Label = $NameLabel
@onready var status_label: Label = $StatusLabel

var hp_bar_bg: ColorRect
var hp_bar_fill: ColorRect


func _ready() -> void:
	_setup_visuals()


func _setup_visuals() -> void:
	var walk_tex: Texture2D = load("res://assets/sprites/villager_walk_6x5.png")
	if walk_tex != null and sprite != null:
		sprite.texture = walk_tex
		sprite.hframes = SHEET_COLS
		sprite.vframes = SHEET_ROWS
		sprite.frame = 0
		var s := 38.0 / 251.0
		sprite.scale = Vector2(s, s)
		sprite.offset = Vector2(0, -110)
		_appearance_mat = ShaderMaterial.new()
		_appearance_mat.shader = VillagerAppearance.get_shared_shader()
		sprite.material = _appearance_mat

	hat_overlay = Sprite2D.new()
	hat_overlay.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	hat_overlay.position = Vector2(0, -32)
	hat_overlay.z_index = 2
	add_child(hat_overlay)

	tool_overlay = Sprite2D.new()
	tool_overlay.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tool_overlay.position = Vector2(12, -13)
	tool_overlay.z_index = 2
	add_child(tool_overlay)

	_refresh_appearance()
	if name_label != null:
		_refresh_name_label()
		name_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	if status_label != null:
		status_label.text = ""
		status_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	if carry_icon != null:
		carry_icon.visible = false

	# Compact HP bar shown when villager is injured or starving
	hp_bar_bg = ColorRect.new()
	hp_bar_bg.color = Color(0.1, 0.06, 0.06, 0.85)
	hp_bar_bg.size = Vector2(28, 4)
	hp_bar_bg.position = Vector2(-14, -42)
	hp_bar_bg.visible = false
	add_child(hp_bar_bg)

	hp_bar_fill = ColorRect.new()
	hp_bar_fill.color = Color(0.32, 0.92, 0.42, 1.0)
	hp_bar_fill.size = Vector2(28, 4)
	hp_bar_bg.add_child(hp_bar_fill)


func setup(p_controller: Node, p_name: String, start_pos: Vector2, p_trait_id: String = "", p_affinity: int = 0, p_resident_id: int = 0, p_talent_id: String = "", p_job_xp: Dictionary = {}, p_birth_day: int = -1, p_roll_needs: bool = true) -> void:
	controller = p_controller
	villager_name = p_name
	position = start_pos
	resident_id = p_resident_id
	talent_id = p_talent_id
	birth_day = p_birth_day
	job_xp = {"farm": 0, "iron_mine": 0, "bakery": 0}
	for jk in job_xp.keys():
		if p_job_xp.has(jk):
			job_xp[jk] = maxi(0, int(p_job_xp[jk]))
	if p_trait_id.is_empty():
		var idx := absi(p_name.hash()) % GameData.VILLAGER_TRAITS.size()
		trait_id = str(GameData.VILLAGER_TRAITS[idx]["id"])
	else:
		trait_id = p_trait_id
	affinity = clampi(p_affinity, 0, 500)
	gifts_today = 0
	if p_roll_needs:
		var streams_v: Variant = controller.get("rng_streams") if controller != null else null
		if streams_v != null:
			hunger = streams_v.randf_range_stream("residents", 85.0, 100.0)
			thirst = streams_v.randf_range_stream("residents", 85.0, 100.0)
			clothing_need = streams_v.randf_range_stream("residents", 76.0, 92.0)
			entertainment_need = streams_v.randf_range_stream("residents", 74.0, 90.0)
			faith_need = streams_v.randf_range_stream("residents", 74.0, 90.0)
			energy = streams_v.randf_range_stream("residents", 85.0, 100.0)
		else:
			hunger = randf_range(85.0, 100.0)
			thirst = randf_range(85.0, 100.0)
			clothing_need = randf_range(76.0, 92.0)
			entertainment_need = randf_range(74.0, 90.0)
			faith_need = randf_range(74.0, 90.0)
			energy = randf_range(85.0, 100.0)
	hp = max_hp
	_refresh_appearance()
	_refresh_name_label()


func assign_job(bid: int, btype: String) -> void:
	if job_building_id == bid and job_type == btype:
		return
	job_building_id = bid
	job_type = btype
	_refresh_appearance()
	_refresh_name_label()


func export_resident_record() -> Dictionary:
	return PopulationApi.make_resident_record(
		resident_id,
		villager_name,
		trait_id,
		affinity,
		talent_id,
		job_xp,
		birth_day,
		carry_type,
		carry_amount,
		str(State.keys()[int(state)])
	)


func get_job_title() -> String:
	return VillagerAppearance.get_job_title(job_type, villager_name)


func is_child() -> bool:
	if birth_day < 0 or controller == null:
		return false
	return (int(controller.total_days_survived) - birth_day) < Households.CHILD_ADULT_DAYS


func refresh_age_visual() -> void:
	_refresh_appearance()
	_refresh_name_label()


func get_portrait_texture() -> Texture2D:
	var custom_tex := VillagerAppearance.get_custom_sprite_texture(job_type, appearance_variant)
	if custom_tex != null:
		return custom_tex
	return load("res://assets/sprites/villager.png")


func _refresh_appearance() -> void:
	var prof := VillagerAppearance.get_profile(job_type, villager_name, appearance_variant)
	var child_mode: bool = is_child()
	var age_scale: float = CHILD_VISUAL_SCALE if child_mode else 1.0
	var custom_tex := VillagerAppearance.get_custom_sprite_texture(job_type, appearance_variant)
	if custom_tex != null and sprite != null:
		_using_custom_sprite = true
		sprite.texture = custom_tex
		sprite.hframes = 1
		sprite.vframes = 1
		sprite.frame = 0
		sprite.material = null
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_custom_base_scale = (46.0 / maxf(1.0, float(custom_tex.get_height()))) * age_scale
		sprite.scale = Vector2(_custom_base_scale, _custom_base_scale)
		sprite.offset = Vector2(0.0, -float(custom_tex.get_height()) * 0.48)
		if hat_overlay != null:
			hat_overlay.visible = false
		if tool_overlay != null:
			tool_overlay.visible = false
		if carry_icon != null:
			carry_icon.position = Vector2(0.0, -48.0 * age_scale)
		if status_label != null:
			status_label.offset_top = -62.0
			status_label.offset_bottom = -46.0
		if hp_bar_bg != null:
			hp_bar_bg.position = Vector2(-14.0, -52.0)
		return

	_using_custom_sprite = false
	var walk_tex: Texture2D = load("res://assets/sprites/villager_walk_6x5.png")
	if walk_tex != null and sprite != null:
		sprite.texture = walk_tex
		sprite.hframes = SHEET_COLS
		sprite.vframes = SHEET_ROWS
		sprite.frame = 0
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		sprite.scale = Vector2(BASE_SPRITE_SCALE * age_scale, BASE_SPRITE_SCALE * age_scale)
		sprite.offset = Vector2(0, -110)
		sprite.material = _appearance_mat
	if _appearance_mat != null:
		VillagerAppearance.apply_to_material(_appearance_mat, job_type, villager_name, appearance_variant)
	if hat_overlay != null:
		var hstyle := str(prof.get("hat_style", "straw_leaf"))
		var bcol: Color = prof.get("band", Color(0.24, 0.50, 0.80))
		hat_overlay.texture = VillagerAppearance.get_hat_texture(hstyle, bcol)
		hat_overlay.scale = Vector2(age_scale, age_scale)
		hat_overlay.visible = not is_hiding
	if tool_overlay != null:
		var tid := str(prof.get("tool", "satchel"))
		tool_overlay.texture = VillagerAppearance.get_tool_texture(tid)
		var showing_carry := carry_icon != null and carry_icon.visible
		tool_overlay.visible = (not is_hiding) and (not showing_carry) and (not child_mode)


func get_bond_level() -> int:
	return clampi(affinity / 100, 0, 5)


func get_bond_speed_mult() -> float:
	return 1.0 + float(get_bond_level()) * 0.06


func get_bond_crit_chance() -> float:
	return float(get_bond_level()) * 0.05


func add_affinity(points: int) -> bool:
	var old_lv := get_bond_level()
	affinity = clampi(affinity + points, 0, 500)
	_refresh_name_label()
	return get_bond_level() > old_lv


func _refresh_name_label() -> void:
	if name_label == null:
		return
	var blv := get_bond_level()
	var prefix := "[孩童] " if is_child() else ""
	if not is_child() and not job_type.is_empty():
		prefix = get_job_title() + "·"
	var heart := (" ♥%d" % blv) if blv > 0 else ""
	name_label.text = "%s%s%s" % [prefix, villager_name, heart]
	if not job_type.is_empty():
		var prof := VillagerAppearance.get_profile(job_type, villager_name)
		var accent: Color = prof.get("accent", Color(0.96, 0.94, 0.86))
		name_label.add_theme_color_override("font_color", accent.lerp(Color(1.0, 0.98, 0.92), 0.35))
	elif blv > 0:
		name_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.72) if blv < 3 else Color(1.0, 0.78, 0.84))
	else:
		name_label.add_theme_color_override("font_color", Color(0.96, 0.94, 0.86))


func contains_world_point(wpos: Vector2) -> bool:
	if is_dead or is_hiding or not visible or state == State.ON_EXPEDITION:
		return false
	return position.distance_to(wpos) <= 26.0


func start_celebration(campfire_pos: Vector2, duration: float = 8.0) -> void:
	if state == State.ON_EXPEDITION or is_dead:
		return
	if is_hiding:
		_reveal_from_hiding()
	shelter_building_id = -1
	shelter_name = ""
	state = State.CELEBRATING
	celebration_timer = duration
	var angle := randf() * TAU
	target_pos = campfire_pos + Vector2(cos(angle), sin(angle)) * randf_range(38.0, 72.0)
	_set_status("庆典啦!", Color(1.0, 0.9, 0.4))
	energy = minf(max_energy, energy + 40.0)
	entertainment_need = minf(100.0, entertainment_need + 28.0)
	faith_need = minf(100.0, faith_need + 12.0)


func send_on_expedition() -> void:
	if is_hiding:
		_reveal_from_hiding()
	shelter_building_id = -1
	shelter_name = ""
	state = State.ON_EXPEDITION
	visible = false
	_set_status("探险中")


func return_from_expedition(spawn_pos: Vector2) -> void:
	position = spawn_pos + Vector2(randf_range(-24, 24), randf_range(-24, 24))
	visible = true
	is_hiding = false
	state = State.IDLE
	energy = max_energy
	hunger = 80.0
	thirst = 80.0
	clothing_need = maxf(clothing_need, 65.0)
	entertainment_need = maxf(entertainment_need, 75.0)
	_set_status("凯旋!", Color(0.5, 1.0, 0.7))


var _hit_flash_timer: float = 0.0
var _status_col: Color = Color.TRANSPARENT
var _warmth_check_timer: float = 0.0
var _has_warmth_cached: bool = true


func take_damage(amount: float, cause: String = "重伤", flash: bool = true) -> void:
	if state == State.ON_EXPEDITION or is_dead:
		return
	# Villagers safely hidden inside an intact shelter cannot be hit by enemy attacks
	if is_hiding and cause == "被荒野敌袭重伤":
		return
	hp -= amount
	_update_hp_visual()
	if flash and sprite != null:
		_hit_flash_timer = 0.16
		sprite.modulate = Color(1.5, 0.45, 0.45, 1.0)
	if hp <= 0.0:
		is_dead = true
		if controller != null:
			controller.on_villager_died(self, cause)
		queue_free()


func _update_hp_visual() -> void:
	if hp_bar_bg == null or hp_bar_fill == null:
		return
	var ratio := clampf(hp / maxf(1.0, max_hp), 0.0, 1.0)
	hp_bar_bg.visible = ratio < 0.98
	hp_bar_fill.size.x = hp_bar_bg.size.x * ratio
	hp_bar_fill.color = Color(0.32, 0.92, 0.42) if ratio > 0.5 else Color(0.95, 0.3, 0.25)


func _set_status(txt: String, col: Color = Color(0.96, 0.94, 0.85)) -> void:
	if _status_text == txt and _status_col == col:
		return
	_status_text = txt
	_status_col = col
	if status_label != null:
		status_label.text = txt
		status_label.add_theme_color_override("font_color", col)


func _update_carry_visual() -> void:
	if carry_icon == null:
		return
	if carry_amount > 0 and not carry_type.is_empty():
		var tex: Texture2D = GameData.get_resource_icon(carry_type)
		carry_icon.texture = tex
		if tex != null:
			var s := 16.0 / maxf(1.0, float(tex.get_height()))
			carry_icon.scale = Vector2(s, s)
		carry_icon.visible = true
		if tool_overlay != null:
			tool_overlay.visible = false
	else:
		carry_icon.visible = false
		if tool_overlay != null:
			tool_overlay.visible = (not is_hiding) and (not _using_custom_sprite) and (not is_child())


func _compute_lod_tier() -> String:
	if controller == null:
		return PopulationApi.LOD_L1_VISIBLE
	var is_focused := false
	if controller.pastoral_modal != null and controller.pastoral_modal.is_open():
		is_focused = int(controller.pastoral_modal.selected_resident_id) == resident_id
	if is_focused:
		return PopulationApi.LOD_L0_FOCUSED
	if controller.camera == null:
		return PopulationApi.LOD_L1_VISIBLE
	var cam: Camera2D = controller.camera
	var vp_size: Vector2 = controller.get_viewport_rect().size
	var hw: float = (vp_size.x * 0.5) / maxf(0.25, cam.zoom.x) + 120.0
	var hh: float = (vp_size.y * 0.5) / maxf(0.25, cam.zoom.y) + 120.0
	var in_view: bool = absf(position.x - cam.position.x) <= hw and absf(position.y - cam.position.y) <= hh
	return PopulationApi.classify_lod_tier(false, in_view, true, false)


func _has_emergency_interrupt() -> bool:
	if is_sick or is_hiding:
		return true
	if state == State.FLEEING or state == State.HIDING or state == State.EXTINGUISHING or state == State.HEALING:
		return true
	if hunger < 42.0 or thirst < 42.0:
		return true
	return false


func export_lod_handoff() -> Dictionary:
	var cur_day: int = int(controller.total_days_survived) if controller != null else 1
	var resv := {"job_building_id": job_building_id, "target_node_id": target_node_id, "target_building_id": target_building_id}
	return PopulationApi.build_lod_handoff(
		resident_id,
		_lod_tier,
		cur_day,
		resv,
		carry_type,
		carry_amount,
		str(State.keys()[int(state)]),
		job_building_id,
		_lod_accum_dt
	)


func _process(delta: float) -> void:
	if controller == null or state == State.ON_EXPEDITION or is_dead:
		return
	var sim_dt: float = delta * controller.time_scale
	if sim_dt <= 0.0:
		return

	if _hit_flash_timer > 0.0:
		_hit_flash_timer -= sim_dt
		if _hit_flash_timer <= 0.0 and sprite != null:
			sprite.modulate = Color.WHITE

	var next_tier: String = _compute_lod_tier()
	_lod_tier = next_tier
	var eff_dt: float = sim_dt
	if next_tier == PopulationApi.LOD_L2_OFFSCREEN_TOWN and not _has_emergency_interrupt():
		_lod_accum_dt += sim_dt
		if _lod_accum_dt < PopulationApi.L2_INTERVAL_SEC:
			return
		eff_dt = _lod_accum_dt
		_lod_accum_dt = 0.0
	elif _lod_accum_dt > 0.0:
		# Returning to L0/L1 or emergency interrupt: flush accumulated unsettled time exactly once.
		eff_dt = sim_dt + _lod_accum_dt
		_lod_accum_dt = 0.0

	_tick_needs(eff_dt)
	if is_dead:
		return
	_tick_ai(eff_dt)


func _tick_needs(dt: float) -> void:
	var season: Dictionary = GameData.SEASONS[controller.season_index]
	var diff_drain: float = float(GameData.get_difficulty_cfg()["drain_mult"])
	var has_warm_clothes := clothing_need >= 35.0
	var food_rate: float = 1.25 * float(season["food_drain"]) * diff_drain
	if controller.season_index == 3 and has_warm_clothes:
		food_rate *= 0.75 # Warm clothes conserve energy & firewood in winter
	var thirst_rate: float = 1.45 * float(season["thirst_drain"]) * diff_drain
	if controller.drought_timer > 0.0:
		thirst_rate *= 1.45

	hunger = maxf(0.0, hunger - food_rate * dt)
	thirst = maxf(0.0, thirst - thirst_rate * dt)

	# Living needs: Clothing, Entertainment, Faith/Prayer
	var cloth_rate: float = (0.95 if controller.season_index == 3 else 0.45) * diff_drain
	var ent_rate: float = 0.46 * diff_drain
	var faith_rate: float = 0.42 * diff_drain
	clothing_need = maxf(0.0, clothing_need - cloth_rate * dt)
	entertainment_need = maxf(0.0, entertainment_need - ent_rate * dt)
	faith_need = maxf(0.0, faith_need - faith_rate * dt)

	if _warn_cooldown > 0.0:
		_warn_cooldown -= dt

	# Automatic eating when hungry
	if hunger < 38.0:
		if controller._consume_resources({"ration": 1}):
			hunger = minf(100.0, hunger + 72.0)
			energy = minf(max_energy, energy + 14.0)
			controller.adjust_morale(1.2)
		elif controller._consume_resources({"food": 2}):
			hunger = minf(100.0, hunger + 46.0)

	# Automatic drinking when thirsty
	if thirst < 38.0:
		if controller._consume_resources({"water": 2}):
			thirst = minf(100.0, thirst + 64.0)

	# Automatic dressing when clothing wears out
	if clothing_need < 42.0:
		if controller._consume_resources({"clothes": 1}):
			clothing_need = minf(100.0, clothing_need + 68.0)
			controller.adjust_morale(1.0)

	# Starvation / Dehydration damage
	if hunger <= 0.1:
		_set_status("饥饿!", Color(1.0, 0.35, 0.3))
		controller.adjust_morale(-1.2 * dt)
		take_damage(3.4 * dt, "因食物短缺饿死", false)
		if is_dead:
			return
	elif thirst <= 0.1:
		_set_status("脱水!", Color(1.0, 0.45, 0.25))
		controller.adjust_morale(-1.4 * dt)
		take_damage(4.2 * dt, "因水源枯竭脱水而亡", false)
		if is_dead:
			return

	# Winter freeze hazard if town lacks campfire/tavern warmth (throttled check)
	if not is_hiding and controller.season_index == 3:
		_warmth_check_timer -= dt
		if _warmth_check_timer <= 0.0:
			_warmth_check_timer = 0.4
			_has_warmth_cached = controller.has_warmth_coverage(position)
		if not _has_warmth_cached:
			var freeze_dmg := (0.45 if has_warm_clothes else 1.8) * dt
			take_damage(freeze_dmg, "在严冬暴雪中冻僵", false)
			if is_dead:
				return
			var sick_chance := (0.006 if has_warm_clothes else 0.03) * dt
			if not is_sick and randf() < sick_chance:
				is_sick = true
				_set_status("冻伤生病!", Color(0.6, 0.85, 1.0))

	if is_sick:
		energy = maxf(0.0, energy - 2.5 * dt)
		take_damage(1.1 * dt, "因伤病未及时医治离世", false)
		if is_dead:
			return


func _start_fleeing(near_enemy: Node2D = null) -> void:
	if is_hiding:
		_reveal_from_hiding()
	if sprite != null:
		sprite.rotation = 0.0
		sprite.position.y = 0.0
	var threat_pos := Vector2.ZERO
	if near_enemy != null and is_instance_valid(near_enemy):
		threat_pos = near_enemy.position
	elif controller.raid_warning_timer > 0.0:
		threat_pos = controller.pending_raid_pos
	var shelter: Dictionary = controller.find_nearest_shelter(position, threat_pos)
	shelter_building_id = int(shelter.get("id", -1))
	shelter_name = str(shelter.get("name", "营地"))
	target_pos = shelter.get("pos", controller.get_town_center_pos())
	state = State.FLEEING
	_set_status("遇敌躲避!", Color(1.0, 0.78, 0.32))


func _enter_hiding() -> void:
	is_hiding = true
	state = State.HIDING
	if sprite != null:
		sprite.visible = false
	if hat_overlay != null:
		hat_overlay.visible = false
	if tool_overlay != null:
		tool_overlay.visible = false
	if shadow != null:
		shadow.visible = false
	if carry_icon != null:
		carry_icon.visible = false
	if name_label != null:
		name_label.visible = false
	if hp_bar_bg != null:
		hp_bar_bg.visible = false
	_set_status("躲避中", Color(0.55, 0.92, 1.0))


func _reveal_from_hiding() -> void:
	is_hiding = false
	if sprite != null:
		sprite.visible = true
	if hat_overlay != null:
		hat_overlay.visible = not _using_custom_sprite
	if shadow != null:
		shadow.visible = true
	if name_label != null:
		name_label.visible = true
	_update_carry_visual()
	_update_hp_visual()


func _exit_hiding_to_work() -> void:
	if is_hiding:
		_reveal_from_hiding()
		var ang := randf() * TAU
		position += Vector2(cos(ang), sin(ang)) * randf_range(10.0, 22.0)
	shelter_building_id = -1
	shelter_name = ""
	if carry_amount > 0 and not carry_type.is_empty():
		target_pos = controller.get_nearest_dropoff_pos(position)
		state = State.HAULING
		_set_status("搬运" + GameData.get_resource_name(carry_type))
	else:
		state = State.IDLE
		idle_timer = 0.15
		_set_status("")


func _tick_ai(dt: float) -> void:
	ai_sim_clock_sec += dt
	var speed_mult: float = controller.get_villager_speed_mult() * get_bond_speed_mult()
	if is_sick or hunger < 15.0 or thirst < 15.0:
		speed_mult *= 0.65
	var is_moving := false

	# Priority threat check: regular villagers NEVER fight enemies — they immediately flee to shelter!
	var near_enemy: Node2D = controller.find_nearest_enemy(position, 360.0)
	var threat_active: bool = (near_enemy != null) or controller.is_threat_active()
	if threat_active and state != State.FLEEING and state != State.HIDING:
		_start_fleeing(near_enemy)

	match state:
		State.FLEEING:
			if not threat_active:
				_exit_hiding_to_work()
			else:
				# Re-pick shelter if current target building was destroyed or caught fire
				if shelter_building_id != -1:
					var sb: Dictionary = controller.get_building_by_id(shelter_building_id)
					if sb.is_empty() or bool(sb.get("on_fire", false)):
						_start_fleeing(near_enemy)
				var to_shelter := target_pos - position
				var dist_s := to_shelter.length()
				if dist_s <= 24.0:
					_enter_hiding()
				else:
					var move_dir := to_shelter / dist_s
					# If an enemy is dangerously close along the path, veer away from the enemy while heading to shelter
					if near_enemy != null and is_instance_valid(near_enemy):
						var from_enemy := position - near_enemy.position
						var edist := from_enemy.length()
						if edist > 0.1 and edist < 140.0:
							var away := from_enemy / edist
							if (-away).dot(move_dir) > 0.2:
								var perp := Vector2(-away.y, away.x)
								if perp.dot(move_dir) < 0.0:
									perp = -perp
								move_dir = (away * 0.65 + perp * 0.55 + move_dir * 0.35).normalized()
					position += move_dir * move_speed * dt * speed_mult * 1.45
					if sprite != null and absf(move_dir.x) > 0.05:
						sprite.flip_h = move_dir.x < 0.0
					is_moving = true

		State.HIDING:
			if shelter_building_id != -1:
				var sb: Dictionary = controller.get_building_by_id(shelter_building_id)
				if sb.is_empty() or bool(sb.get("on_fire", false)):
					_reveal_from_hiding()
					if threat_active:
						_start_fleeing(near_enemy)
					else:
						_exit_hiding_to_work()
					_animate(dt, false)
					return
			if not threat_active:
				_exit_hiding_to_work()
			else:
				energy = minf(max_energy, energy + dt * 6.0)
				_set_status("躲避中", Color(0.55, 0.92, 1.0))

		State.CELEBRATING:
			celebration_timer -= dt
			var dist := position.distance_to(target_pos)
			if dist > 6.0:
				_move_towards(target_pos, dt * speed_mult * 1.15)
				is_moving = true
			else:
				if sprite != null:
					sprite.position.y = -absf(sin(Time.get_ticks_msec() * 0.012 + float(get_instance_id() % 10))) * 7.0
			if celebration_timer <= 0.0:
				if sprite != null:
					sprite.position.y = 0.0
				state = State.IDLE
				_set_status("")

		State.HEALING:
			var dist_h := position.distance_to(target_pos)
			if dist_h > 18.0:
				_move_towards(target_pos, dt * speed_mult * 0.9)
				is_moving = true
			else:
				hp = minf(max_hp, hp + dt * 18.0)
				energy = minf(max_energy, energy + dt * 18.0)
				is_sick = false
				_update_hp_visual()
				_set_status("医馆疗伤", Color(0.55, 1.0, 0.72))
				if hp >= max_hp * 0.95:
					state = State.IDLE
					_set_status("")

		State.RESTING:
			var dist_r := position.distance_to(target_pos)
			if dist_r > 14.0:
				_move_towards(target_pos, dt * speed_mult * 0.9)
				is_moving = true
			else:
				var house_bonus := 1.45 if controller.has_house_nearby(position) else 1.0
				energy = minf(max_energy, energy + dt * 22.0 * house_bonus)
				if hunger > 25.0 and thirst > 25.0:
					hp = minf(max_hp, hp + dt * 4.5 * house_bonus)
				_update_hp_visual()
				_set_status("休息中", Color(0.85, 0.92, 1.0))
				if energy >= max_energy * 0.92 and hp >= max_hp * 0.8:
					state = State.IDLE
					_set_status("")

		State.EXTINGUISHING:
			var bld: Dictionary = controller.get_building_by_id(target_building_id)
			if bld.is_empty() or not bool(bld.get("on_fire", false)):
				state = State.IDLE
				_set_status("")
			else:
				var bpos: Vector2 = bld["world_pos"]
				if position.distance_to(bpos) > 36.0:
					_move_towards(bpos, dt * speed_mult * 1.35)
					is_moving = true
				else:
					work_timer += dt
					if work_timer >= 0.9:
						work_timer = 0.0
						controller.extinguish_building(target_building_id, true)
						state = State.IDLE
						_set_status("")

		State.REPAIRING:
			var bld: Dictionary = controller.get_building_by_id(target_building_id)
			if bld.is_empty() or float(bld.get("hp", 0)) >= float(bld.get("max_hp", 100)) * 0.98:
				state = State.IDLE
				_set_status("")
			else:
				var bpos: Vector2 = bld["world_pos"]
				if position.distance_to(bpos) > 36.0:
					_move_towards(bpos, dt * speed_mult * 1.1)
					is_moving = true
				else:
					work_timer += dt
					if sprite != null:
						sprite.rotation = sin(work_timer * 18.0) * 0.14
					if work_timer >= 1.1 / controller.get_gather_speed_mult():
						work_timer = 0.0
						if sprite != null:
							sprite.rotation = 0.0
						if not controller.villager_repair_building(target_building_id):
							state = State.IDLE
							_set_status("")
						energy = maxf(0.0, energy - 6.0)

		State.STRIKING:
			strike_timer -= dt
			_set_status("士气低落·罢工!", Color(1.0, 0.42, 0.35))
			if strike_timer <= 0.0 or controller.morale >= 38.0:
				state = State.IDLE
				_set_status("")

		State.HAULING:
			if position.distance_to(target_pos) > 28.0:
				if _follow_route_towards(target_pos, dt * speed_mult):
					is_moving = true
					ai_long_wait_sec = 0.0
					ai_wait_state.erase("hauling_dropoff")
				else:
					ai_long_wait_sec += dt
					AgentAiApi.mark_waiting_condition(ai_wait_state, "hauling_dropoff", int(controller.surface_version), ai_sim_clock_sec)
					_set_status("等待路通", Color(1.0, 0.78, 0.36))
			else:
				ai_long_wait_sec = 0.0
				ai_wait_state.erase("hauling_dropoff")
				var carry_box := {"type": carry_type, "amount": carry_amount}
				carry_type = ""
				carry_amount = 0
				PopulationApi.deliver_carry(carry_box, controller.resources, controller.resource_cap, func(rtype: String, amt: int) -> void:
					controller.add_resource(rtype, amt, position)
				)
				_clear_route_cache()
				_update_carry_visual()
				state = State.IDLE
				_set_status("")

		State.GATHERING:
			var rnode: Dictionary = controller.get_resource_node_by_id(target_node_id)
			if rnode.is_empty() or int(rnode.get("amount", 0)) <= 0:
				target_node_id = -1
				_clear_route_cache()
				state = State.IDLE
				_set_status("")
			else:
				var rpos: Vector2 = rnode["world_pos"]
				if position.distance_to(rpos) > 32.0:
					if _follow_route_towards(rpos, dt * speed_mult):
						is_moving = true
					else:
						var s_ver_fail: int = int(controller.surface_version)
						_unreachable_nodes[target_node_id] = s_ver_fail
						AgentAiApi.mark_waiting_condition(ai_wait_state, "node_%d" % target_node_id, s_ver_fail, ai_sim_clock_sec)
						var alt_id: int = controller.find_best_reachable_resource_node_id(position, _get_job_pref_res(), _get_active_unreachable_nodes(), position)
						if alt_id != -1 and alt_id != target_node_id:
							target_node_id = alt_id
							_clear_route_cache()
						else:
							target_node_id = -1
							_clear_route_cache()
							state = State.IDLE
							_set_status("")
				else:
					work_timer += dt
					if sprite != null:
						sprite.rotation = sin(work_timer * 18.0) * 0.14
					if work_timer >= 1.55 / (controller.get_gather_speed_mult() * get_bond_speed_mult()):
						work_timer = 0.0
						if sprite != null:
							sprite.rotation = 0.0
						var harvested: Dictionary = controller.harvest_resource_node(target_node_id, 4)
						if not harvested.is_empty():
							carry_type = str(harvested["type"])
							carry_amount = int(harvested["amount"])
							var crit_ch := get_bond_crit_chance()
							if crit_ch > 0.0 and randf() < crit_ch:
								var bonus_amt := 2
								carry_amount += bonus_amt
								controller._spawn_floating_text("挚友丰收 +%d!" % bonus_amt, position + Vector2(0, -32), Color(1.0, 0.72, 0.86))
							_update_carry_visual()
							energy = maxf(0.0, energy - 9.0)
							target_pos = controller.get_nearest_dropoff_pos(position)
							state = State.HAULING
							_set_status("搬运" + GameData.get_resource_name(carry_type))
						else:
							state = State.IDLE
							_set_status("")

		State.IDLE, State.MOVING:
			if sprite != null:
				sprite.rotation = 0.0
			idle_timer -= dt
			if idle_timer <= 0.0:
				idle_timer = 0.35
				_pick_next_task()
			elif state == State.MOVING:
				if position.distance_to(target_pos) > 8.0:
					_move_towards(target_pos, dt * speed_mult * 0.72)
					is_moving = true
				else:
					state = State.IDLE

	_animate(dt, is_moving)


func _pick_next_task() -> void:
	# 0. Safety first: if any threat is active, flee to shelter immediately (never fight!)
	var near_enemy: Node2D = controller.find_nearest_enemy(position, 360.0)
	if near_enemy != null or controller.is_threat_active():
		_start_fleeing(near_enemy)
		return

	# 0b. Morale strike check when morale drops critically low
	if controller.morale < 30.0 and randf() < 0.45:
		state = State.STRIKING
		strike_timer = randf_range(5.0, 9.0)
		_set_status("士气低落·罢工!", Color(1.0, 0.42, 0.35))
		return

	# 1. Heal at clinic if sick or badly injured
	if (is_sick or hp < max_hp * 0.55) and controller.has_building_type("clinic"):
		target_pos = controller.get_nearest_building_pos("clinic", position)
		state = State.HEALING
		_set_status("前往医馆", Color(0.55, 1.0, 0.72))
		return

	# Children stay near the town center to rest or play; they never work, repair, extinguish, or gather
	if is_child():
		if energy < 24.0:
			target_pos = controller.get_home_rest_pos(position)
			state = State.RESTING
			_set_status("回家休息", Color(0.85, 0.92, 1.0))
			return
		var child_anchor: Vector2 = controller.get_town_center_pos()
		target_pos = child_anchor + Vector2(randf_range(-100.0, 100.0), randf_range(-80.0, 80.0))
		state = State.MOVING
		_set_status("玩耍", Color(0.95, 0.92, 0.72))
		return

	# 2. Fire emergency
	var burning_id: int = controller.find_burning_building_id(position)
	if burning_id != -1 and int(controller.resources.get("water", 0)) >= 2:
		target_building_id = burning_id
		work_timer = 0.0
		state = State.EXTINGUISHING
		_set_status("紧急灭火!", Color(0.45, 0.9, 1.0))
		return

	# 3. Repair damaged buildings when safe
	if controller.enemies.is_empty():
		var dmg_bid: int = controller.find_damaged_building_id(position)
		if dmg_bid != -1 and int(controller.resources.get("wood", 0)) >= 2:
			target_building_id = dmg_bid
			work_timer = 0.0
			state = State.REPAIRING
			_set_status("修缮建筑", Color(0.95, 0.85, 0.45))
			return

	# 4. Rest if tired
	if energy < 24.0:
		target_pos = controller.get_home_rest_pos(position)
		state = State.RESTING
		_set_status("回家休息", Color(0.85, 0.92, 1.0))
		return

	# 5-7. Normal work scored through AgentAiApi (need_gain + preference + commitment - travel_cost with hysteresis)
	var pref_res := _get_job_pref_res()
	var normal_cands: Array[Dictionary] = []

	var tend_jb: Dictionary = {}
	var tend_pos: Vector2 = Vector2.ZERO
	if job_building_id != -1 and pref_res.is_empty():
		tend_jb = controller.get_building_by_id(job_building_id)
		if not tend_jb.is_empty() and not bool(tend_jb.get("on_fire", false)):
			tend_pos = tend_jb["world_pos"]
			normal_cands.append({
				"id": "work_tend",
				"label": get_job_title() + "值守",
				"need_gain": 16.0,
				"preference": 10.0,
				"travel_cost": clampf(position.distance_to(tend_pos) / 48.0, 0.0, 12.0),
				"feasible": true,
			})

	var search_origin := position
	if job_building_id != -1 and not pref_res.is_empty():
		var jb2: Dictionary = controller.get_building_by_id(job_building_id)
		if not jb2.is_empty():
			search_origin = jb2["world_pos"]
	var node_id: int = controller.find_best_resource_node_id(search_origin, pref_res, _get_active_unreachable_nodes())
	var gather_node: Dictionary = {}
	if node_id != -1:
		gather_node = controller.get_resource_node_by_id(node_id)
		var gpos: Vector2 = gather_node.get("world_pos", position)
		var g_key := "node_%d" % node_id
		var g_feasible: bool = AgentAiApi.can_retry_wait(ai_wait_state, g_key, int(controller.surface_version))
		normal_cands.append({
			"id": "gather_res",
			"label": "采集资源",
			"need_gain": 24.0 if not pref_res.is_empty() else 20.0,
			"preference": 8.0 if not pref_res.is_empty() else 4.0,
			"travel_cost": clampf(position.distance_to(gpos) / 48.0, 0.0, 18.0),
			"feasible": g_feasible,
			"blocked_reason": "" if g_feasible else "waiting_condition_change",
		})

	normal_cands.append({
		"id": "stroll",
		"label": "巡逻",
		"need_gain": 4.0,
		"preference": 2.0,
		"travel_cost": 1.0,
		"feasible": true,
	})

	var dec: Dictionary = AgentAiApi.decide_normal_work({
		"current_task_id": ai_current_task_id,
		"known_messages": ai_known_messages,
		"commitments": ai_commitments,
		"wait_state": ai_wait_state,
		"condition_version": int(controller.surface_version),
	}, normal_cands, ai_sim_clock_sec)
	decision_count += 1
	last_ai_decision = dec
	ai_next_reeval_time = float(dec.get("next_reeval_time", ai_sim_clock_sec + AgentAiApi.NORMAL_REEVAL_SEC))
	var chosen_id: String = str(dec.get("chosen_id", ""))
	if not chosen_id.is_empty():
		ai_current_task_id = chosen_id

	if chosen_id == "work_tend" and not tend_jb.is_empty():
		target_pos = tend_pos + Vector2(randf_range(-34.0, 34.0), randf_range(-20.0, 26.0))
		state = State.MOVING
		_set_status(get_job_title() + "值守")
		return

	if chosen_id == "gather_res" and node_id != -1:
		target_node_id = node_id
		work_timer = 0.0
		state = State.GATHERING
		var rtype := str(gather_node.get("type", "wood"))
		match rtype:
			"wood": _set_status("伐木")
			"stone": _set_status("采石")
			"ore": _set_status("采铁矿")
			"gold_ore": _set_status("采金矿")
			"crystal": _set_status("采晶石")
			"berry": _set_status("采浆果")
			_: _set_status("采集")
		return

	# Fallback stroll near workplace or campfire/town center
	var anchor: Vector2 = controller.get_town_center_pos()
	if job_building_id != -1:
		var jb3: Dictionary = controller.get_building_by_id(job_building_id)
		if not jb3.is_empty():
			anchor = jb3["world_pos"]
	target_pos = anchor + Vector2(randf_range(-110, 110), randf_range(-90, 90))
	state = State.MOVING
	_set_status("巡逻")


func _move_towards(dest: Vector2, dt: float) -> void:
	var dir := dest - position
	var dist := dir.length()
	if dist <= 0.1:
		return
	var step := minf(dist, move_speed * dt)
	position += (dir / dist) * step
	if sprite != null and absf(dir.x) > 1.0:
		sprite.flip_h = dir.x < 0.0


func _get_active_unreachable_nodes() -> Dictionary:
	var s_ver: int = int(controller.surface_version) if controller != null else 0
	var out: Dictionary = {}
	for k in _unreachable_nodes.keys():
		if int(_unreachable_nodes[k]) == s_ver:
			out[k] = true
	return out


func _get_job_pref_res() -> String:
	match job_type:
		"lumber_camp": return "wood"
		"quarry": return "stone"
		"iron_mine": return "ore"
		"orchard", "farm": return "berry"
	return ""


func _clear_route_cache() -> void:
	_route_cells.clear()
	_route_idx = 0
	_route_goal_cell = Vector2i(999999, 999999)
	_route_surface_ver = -1
	_route_is_unreachable = false


func _follow_route_towards(dest: Vector2, effective_dt: float) -> bool:
	if controller == null:
		return false
	var my_cell: Vector2i = controller._world_to_cell(position)
	var goal_cell: Vector2i = controller._world_to_cell(dest)
	var s_ver: int = int(controller.surface_version)
	if goal_cell != _route_goal_cell or s_ver != _route_surface_ver:
		_route_goal_cell = goal_cell
		_route_surface_ver = s_ver
		route_search_count += 1
		_route_cells = HaulRoute.find_route(controller, my_cell, goal_cell)
		_route_idx = 1 if _route_cells.size() > 1 else 0
		_route_is_unreachable = _route_cells.is_empty()

	if _route_is_unreachable or _route_cells.is_empty():
		return false

	var surf_mult: float = SurfaceRules.get_speed_mult(controller.surface_at(my_cell))
	var step_dt: float = effective_dt * surf_mult
	if _route_idx >= _route_cells.size():
		_move_towards(dest, step_dt)
		return true

	var wp_cell: Vector2i = _route_cells[_route_idx]
	var wp_pos: Vector2 = dest if (_route_idx == _route_cells.size() - 1) else controller._cell_to_world(wp_cell)
	if position.distance_to(wp_pos) <= 4.0 and _route_idx < _route_cells.size() - 1:
		_route_idx += 1
		wp_cell = _route_cells[_route_idx]
		wp_pos = dest if (_route_idx == _route_cells.size() - 1) else controller._cell_to_world(wp_cell)
	_move_towards(wp_pos, step_dt)
	return true


func _animate(dt: float, is_moving: bool) -> void:
	if sprite == null:
		return
	if _using_custom_sprite:
		if is_moving:
			anim_timer += dt * 11.5
			var s_val := sin(anim_timer)
			var hop := absf(s_val)
			sprite.position.y = -hop * 3.4
			sprite.rotation = s_val * 0.068
			sprite.scale = Vector2(_custom_base_scale * (1.0 - hop * 0.045), _custom_base_scale * (1.0 + hop * 0.045))
		elif state != State.CELEBRATING and state != State.GATHERING and state != State.REPAIRING:
			anim_timer += dt * 2.4
			var breath := sin(anim_timer) * 0.014
			sprite.position.y = lerpf(sprite.position.y, 0.0, minf(1.0, dt * 12.0))
			sprite.rotation = lerpf(sprite.rotation, 0.0, minf(1.0, dt * 12.0))
			sprite.scale = Vector2(_custom_base_scale * (1.0 + breath), _custom_base_scale * (1.0 - breath))
		return

	var bob := 0.0
	if is_moving:
		anim_timer += dt * WALK_FPS
		if anim_timer >= 1.0:
			anim_timer -= 1.0
			anim_frame_idx = (anim_frame_idx + 1) % WALK_FRAMES.size()
			sprite.frame = WALK_FRAMES[anim_frame_idx]
		bob = -1.0 if (anim_frame_idx % 2 == 1) else 0.0
	else:
		sprite.frame = 0
	var facing := -1.0 if sprite.flip_h else 1.0
	var age_scale: float = CHILD_VISUAL_SCALE if is_child() else 1.0
	if hat_overlay != null:
		hat_overlay.flip_h = sprite.flip_h
		hat_overlay.position = Vector2(0.0, -32.0 * age_scale + bob + sprite.position.y)
	if tool_overlay != null:
		tool_overlay.flip_h = sprite.flip_h
		tool_overlay.position = Vector2(12.0 * facing * age_scale, -13.0 * age_scale + bob + sprite.position.y)
