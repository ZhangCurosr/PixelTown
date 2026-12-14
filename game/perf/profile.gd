extends Node
## Phase profiler for PixelTown. Freezes the live scene, then times each subsystem
## loop and each daily-settlement phase in isolation. Headless only; numbers are
## CPU time, not GPU.
##
##   godot --headless --path game res://perf/profile.tscn --fixed-fps 60 -- \
##       --villagers=60 --buildings=120 --enemies=40 --iters=120 \
##       --seed=20261214
##
## Args after `--`:
##   --iters=N        loop iterations (default 120)
##   --villagers=N    extra villagers around the town center
##   --buildings=N    extra production buildings around the town center
##   --enemies=N      extra enemies away from the town center
##   --seed=N         fresh-run world seed (also sets GameData.force_world_seed)
##   --save=PATH      load a JSON save instead of starting fresh; wins over --seed
##   --static         disable waves and freeze spawned enemies
##
## PHASE lines are independent measurements. Do not add a parent block to its child
## blocks; the controller and day-settlement phases overlap by design.

const EventsOps = preload("res://scripts/controller/events.gd")

var _controller: Node = null
var _iters := 120
var _extra_villagers := 0
var _extra_buildings := 0
var _extra_enemies := 0
var _static_scene := false
var _seed_override := -1
var _save_path := ""


func _ready() -> void:
	_parse_args()
	if not _save_path.is_empty():
		var sf := FileAccess.open(_save_path, FileAccess.READ)
		if sf != null:
			var parsed: Variant = JSON.parse_string(sf.get_as_text())
			sf.close()
			if parsed is Dictionary:
				GameData.cached_save_data = parsed as Dictionary
				GameData.pending_load_save = true
	else:
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	if GameData.pending_load_save:
		GameData.force_world_seed = -1
	elif _seed_override > 0:
		GameData.force_world_seed = _seed_override
		seed(_seed_override)
	else:
		GameData.force_world_seed = -1
	var packed: PackedScene = load("res://scenes/main.tscn")
	_controller = packed.instantiate()
	add_child(_controller)
	GameData.force_world_seed = -1
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	_apply_stress()
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var meta_line := (
		"PROFILE_META seed=%d save=%s world_seed=%d "
		+ "villagers=%d buildings=%d enemies=%d iters=%d"
	)
	print(meta_line % [
		_seed_override, _save_path, int(_controller.world_seed),
		_controller.villagers.size(), _controller.buildings.size(),
		_controller.enemies.size(), _iters,
	])
	_freeze(_controller)
	_run()


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			continue
		var body := arg.substr(2)
		var eq := body.find("=")
		var key := body if eq < 0 else body.substr(0, eq)
		var value := "" if eq < 0 else body.substr(eq + 1)
		match key:
			"iters":
				_iters = maxi(1, int(value))
			"villagers":
				_extra_villagers = maxi(0, int(value))
			"buildings":
				_extra_buildings = maxi(0, int(value))
			"enemies":
				_extra_enemies = maxi(0, int(value))
			"seed":
				_seed_override = int(value)
			"save":
				_save_path = value
			"static":
				_static_scene = true


func _apply_stress() -> void:
	var center: Vector2 = _controller.get_town_center_pos()
	var center_cell: Vector2i = _controller._world_to_cell(center)
	for i in range(_extra_villagers):
		var ring := 1 + (i / 18)
		var angle := float(i % 18) / 18.0 * TAU
		var pos := center + Vector2(cos(angle), sin(angle)) * (34.0 + float(ring) * 24.0)
		_controller._spawn_villager("压力村民%d" % (i + 1), pos)
	var cycle: Array[String] = [
		"farm", "windmill", "bakery", "well", "house", "watchtower",
		"lumber_camp", "quarry", "smelter", "blacksmith", "orchard", "brewery",
		"sheep_farm", "weaving_mill", "tailor", "market", "church", "barracks",
	]
	var placed := 0
	var radius := 1
	while placed < _extra_buildings and radius < 60:
		var btype: String = cycle[placed % cycle.size()]
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				if placed >= _extra_buildings:
					break
				if absi(dx) != radius and absi(dy) != radius:
					continue
				var cell := center_cell + Vector2i(dx, dy)
				if _controller.occupancy.has(cell):
					continue
				if _controller._spawn_building(btype, cell, true, 1, true) != -1:
					placed += 1
		radius += 1
	for i in range(_extra_enemies):
		var angle := float(i) / maxf(1.0, float(_extra_enemies)) * TAU
		var pos := center + Vector2(cos(angle), sin(angle)) * (360.0 + float(i % 7) * 20.0)
		_controller._spawn_queued_enemy({
			"species": ["boar", "frostwolf", "ember_hound", "beetle", "siege_bomber"][i % 5],
			"pos": pos,
			"hp_scale": 4.0,
			"dmg_scale": 0.2,
			"elite": i % 6 == 0,
		})
	if _static_scene:
		_controller.active_spawn_queue.clear()
		_controller.next_wave_timer = 99999.0
		_controller.raid_warning_timer = 0.0
		for e in _controller.enemies:
			if is_instance_valid(e):
				e.move_speed = 0.0
				e.attack_damage = 0.0
				e.attack_cooldown = 999.0
				e.ignite_chance = 0.0
				e.max_hp = 1.0e9
				e.hp = 1.0e9


func _freeze(node: Node) -> void:
	node.set_process(false)
	node.set_physics_process(false)
	for child in node.get_children():
		_freeze(child)


func _refill() -> void:
	for key in _controller.resources.keys():
		_controller.resources[key] = 9999
	for v in _controller.villagers:
		if is_instance_valid(v):
			v.hunger = 100.0
			v.thirst = 100.0
			v.clothing_need = 100.0
			v.entertainment_need = 100.0
			v.faith_need = 100.0


func _time_block(label: String, callable: Callable, iters: int) -> void:
	_refill()
	var start := Time.get_ticks_usec()
	for i in range(iters):
		callable.call()
	var usec := Time.get_ticks_usec() - start
	print("PHASE %-22s %8.1f us/iter  total=%dms" % [label, float(usec) / float(iters), usec / 1000])


## Independent preference check for the search oracle, including ore substitutes.
func _matches_preference(resource_type: String, preference: String) -> bool:
	if preference.is_empty():
		return false
	return resource_type == preference or (
		preference == "ore" and resource_type in ["gold_ore", "crystal"]
	)


func _check_resource_search() -> void:
	if _controller._unlocked_res_dirty:
		_controller._rebuild_unlocked_res_ids()
	var mismatches := 0
	var checks := 0
	var center: Vector2 = _controller.get_town_center_pos()
	for i in range(80):
		var pos := center + Vector2(randf_range(-900.0, 900.0), randf_range(-700.0, 700.0))
		for pref in ["", "wood", "ore", "stone"]:
			var got: int = _controller.find_best_resource_node_id(pos, pref)
			var got_score := INF
			if got != -1 and _controller.resource_nodes.has(got):
				var rn: Dictionary = _controller.resource_nodes[got]
				got_score = pos.distance_squared_to(rn["world_pos"])
				if bool(rn.get("priority", false)):
					got_score -= 1960000.0
				if _matches_preference(str(rn["type"]), pref):
					got_score -= 360000.0
			var want_score := INF
			for rid in _controller._unlocked_res_ids:
				if not _controller.resource_nodes.has(rid):
					continue
				var rn: Dictionary = _controller.resource_nodes[rid]
				var score: float = pos.distance_squared_to(rn["world_pos"])
				if bool(rn.get("priority", false)):
					score -= 1960000.0
				if _matches_preference(str(rn["type"]), pref):
					score -= 360000.0
				want_score = minf(want_score, score)
			checks += 1
			if absf(got_score - want_score) > 0.5:
				mismatches += 1
	print("RES_CHECK checks=%d mismatches=%d unlocked=%d" % [
		checks, mismatches, _controller._unlocked_res_ids.size(),
	])


func _phase_callable(callback: Callable) -> Callable:
	var day := int(_controller.total_days_survived)
	return func() -> void:
		callback.call(day, {})


func _run() -> void:
	var dt := 1.0 / 60.0
	print("COUNTS villagers=%d buildings=%d resources=%d unlocked=%d enemies=%d" % [
		_controller.villagers.size(), _controller.buildings.size(),
		_controller.resource_nodes.size(), _controller._unlocked_res_ids.size(),
		_controller.enemies.size(),
	])
	var states: Dictionary = {}
	for v in _controller.villagers:
		if is_instance_valid(v):
			states[int(v.state)] = int(states.get(int(v.state), 0)) + 1
	print("STATES ", states)
	_check_resource_search()
	_time_block("controller._process", func() -> void: _controller._process(dt), _iters)
	_time_block("calendar._tick", func() -> void: _controller._tick_time_and_seasons(dt), _iters)
	_time_block("_tick_buildings", func() -> void: _controller._tick_buildings(dt), _iters)
	_time_block("_tick_happiness", func() -> void: _controller._tick_happiness(dt), _iters)
	_time_block("_tick_taxes", func() -> void: _controller._tick_taxes(dt), _iters)
	_time_block("_tick_research", func() -> void: _controller._tick_research(dt), _iters)
	_time_block("_tick_hero", func() -> void: _controller._tick_hero_and_abilities(dt), _iters)
	_time_block("_tick_projectiles", func() -> void: _controller._tick_projectiles(dt), _iters)
	_time_block("_tick_vfx", func() -> void: _controller._tick_vfx(dt), _iters)
	_time_block("_tick_expedition", func() -> void: _controller._tick_expedition(dt), _iters)
	_time_block("_tick_caravan", func() -> void: _controller._tick_caravan(dt), _iters)
	_time_block("_tick_events", func() -> void: _controller._tick_events(dt), _iters)
	_time_block("_tick_weather", func() -> void: _controller._tick_weather(dt), _iters)
	_time_block("_refresh_hud", func() -> void: _controller._refresh_hud(), maxi(1, _iters / 12))
	_time_block("villagers", func() -> void:
		for v in _controller.villagers:
			if is_instance_valid(v):
				v._process(dt)
	, maxi(1, _iters / 2))
	_time_block("villager needs", func() -> void:
		for v in _controller.villagers:
			if is_instance_valid(v):
				v._tick_needs(dt)
	, maxi(1, _iters / 2))
	_time_block("villager ai", func() -> void:
		for v in _controller.villagers:
			if is_instance_valid(v):
				v._tick_ai(dt)
	, maxi(1, _iters / 2))
	_time_block("find_best_res", func() -> void:
		_controller.find_best_resource_node_id(_controller.get_town_center_pos(), "")
	, maxi(10, _iters * 4))
	_time_block("find_best_res(pref)", func() -> void:
		_controller.find_best_resource_node_id(_controller.get_town_center_pos(), "wood")
	, maxi(10, _iters * 4))
	_time_block("find_burning", func() -> void:
		_controller.find_burning_building_id(_controller.get_town_center_pos())
	, maxi(10, _iters * 4))
	_time_block("find_damaged", func() -> void:
		_controller.find_damaged_building_id(_controller.get_town_center_pos())
	, maxi(10, _iters * 4))
	_time_block("find_nearest_enemy", func() -> void:
		_controller.find_nearest_enemy(_controller.get_town_center_pos(), 360.0)
	, maxi(10, _iters * 4))
	_time_block("find_shelter", func() -> void:
		_controller.find_nearest_shelter(_controller.get_town_center_pos())
	, maxi(10, _iters * 4))
	_time_block("enemies", func() -> void:
		for e in _controller.enemies:
			if is_instance_valid(e):
				e._process(dt)
	, maxi(1, _iters / 2))
	_time_block("guards", func() -> void:
		for g in _controller.guards:
			if is_instance_valid(g):
				g._process(dt)
	, maxi(1, _iters / 2))
	_time_block("hero", func() -> void:
		if _controller.hero != null and is_instance_valid(_controller.hero):
			_controller.hero._process(dt)
	, maxi(1, _iters / 2))
	_time_block("pushcarts", func() -> void:
		for p in _controller.pushcarts:
			if is_instance_valid(p):
				p._process(dt)
	, maxi(1, _iters / 2))
	_time_block("world_renderer", func() -> void: _controller.world_renderer._process(dt), _iters)
	_time_block("world_overlay", func() -> void: _controller.fx_root._process(dt), _iters)
	_time_block("storage", func() -> void: PillowfortStorage._process(dt), _iters)
	_time_block("save.build_dict", func() -> void:
		_controller._build_save_dict()
	, maxi(1, _iters / 12))
	_time_block("save.set_value", func() -> void:
		PillowfortStorage.set_value(GameData.SAVE_KEY, _controller._build_save_dict())
	, maxi(1, _iters / 24))
	var scheduler: RefCounted = EventsOps.build_day_scheduler(_controller)
	var phases: Array = scheduler.get("_phases")
	for entry in phases:
		var phase_id: String = str(entry["id"])
		var callback: Callable = entry["cb"]
		_time_block("day.%s" % phase_id, _phase_callable(callback), maxi(1, _iters / 12))
	print("PROFILE_DONE world_seed=%d iters=%d" % [int(_controller.world_seed), _iters])
	get_tree().quit()
