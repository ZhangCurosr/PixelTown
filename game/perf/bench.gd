extends Node
## Headless performance probe for PixelTown.
##
## Run (project root is game/):
##   godot --headless --path game res://perf/bench.tscn --fixed-fps 60 -- --frames=1200 --warmup=120
##
## Args after `--`:
##   --frames=N       measured frames after warmup (default 1200)
##   --warmup=N       warmup frames (default 120)
##   --villagers=N    extra villagers spawned around the town center
##   --buildings=N    extra production buildings spawned around the town center
##   --enemies=N      extra enemies spawned away from the town center
##   --time-scale=X   simulation speed multiplier (default 1.0)
##   --json=PATH      write raw results as JSON
##
## It prints one summary line per run; the JSON keeps raw frame times so two
## runs can be compared with tools/compare_perf.py.

const _BUILDING_CYCLE: Array[String] = [
	"farm", "windmill", "bakery", "well", "house", "watchtower",
	"lumber_camp", "quarry", "smelter", "blacksmith", "orchard", "brewery",
	"sheep_farm", "weaving_mill", "tailor", "market", "church", "barracks",
]

var _frames_target := 1200
var _warmup_target := 120
var _extra_villagers := 0
var _extra_buildings := 0
var _extra_enemies := 0
var _time_scale := 1.0
var _json_path := ""
var _save_path := ""
var _seed_override := -1
var _keep_autosave := false
var _static_scene := false
var _perf_log := false

var _controller: Node = null
var _frame_index := 0
var _last_usec := 0
var _frame_usec: PackedInt64Array = []
var _process_usec: PackedInt64Array = []
var _frame_details: Array[Dictionary] = []
var _start_villagers := 0
var _min_villagers := 999999
var _start_day := 0
var _prev_day := 0
var _prev_season := 0
var _settled_days := 0
var _season_changes := 0
var _min_nodes := 999999
var _max_nodes := 0
var _finished := false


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
	if _seed_override >= 0:
		seed(_seed_override)
	var packed: PackedScene = load("res://scenes/main.tscn")
	_controller = packed.instantiate()
	add_child(_controller)
	_controller.time_scale = _time_scale
	if _perf_log:
		_controller.set("perf_log_enabled", true)
	if PillowfortStorage != null and not _keep_autosave:
		PillowfortStorage.set_process(false)
	_apply_stress()
	_start_villagers = _controller.villagers.size()
	_min_villagers = _start_villagers
	_start_day = int(_controller.total_days_survived)
	_prev_day = _start_day
	_prev_season = int(_controller.season_index)
	_last_usec = Time.get_ticks_usec()
	# Let the scene settle before measuring (chunk baking, HUD building, tweens).
	_warmup_target = maxi(1, _warmup_target)


func _process(_delta: float) -> void:
	if _finished:
		return
	var now := Time.get_ticks_usec()
	var elapsed := now - _last_usec
	_last_usec = now
	var cur_pop: int = int(_controller.villagers.size())
	if cur_pop < _min_villagers:
		_min_villagers = cur_pop
	var cur_day := int(_controller.total_days_survived)
	var day_changed := cur_day != _prev_day
	if day_changed:
		_settled_days += maxi(1, cur_day - _prev_day)
		_prev_day = cur_day
	var cur_season := int(_controller.season_index)
	var season_changed := cur_season != _prev_season
	if season_changed:
		_season_changes += 1
		_prev_season = cur_season
	_frame_index += 1
	if _frame_index <= _warmup_target:
		return
	_frame_usec.append(elapsed)
	var proc_us := int(Performance.get_monitor(Performance.TIME_PROCESS) * 1_000_000.0)
	_process_usec.append(proc_us)
	var node_count := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	_min_nodes = mini(_min_nodes, node_count)
	_max_nodes = maxi(_max_nodes, node_count)
	if _perf_log:
		var detail: Dictionary = _controller.perf_frame_stats.duplicate()
		detail["frame"] = _frame_index - _warmup_target
		detail["frame_us"] = elapsed
		detail["proc_us"] = proc_us
		detail["villagers"] = cur_pop
		detail["nodes"] = node_count
		detail["draw_calls"] = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		detail["day"] = cur_day
		detail["season"] = cur_season
		detail["day_changed"] = day_changed
		detail["season_changed"] = season_changed
		_frame_details.append(detail)
	if _frame_usec.size() >= _frames_target:
		_finish()


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			continue
		var body := arg.substr(2)
		var eq := body.find("=")
		var key := body if eq < 0 else body.substr(0, eq)
		var value := "" if eq < 0 else body.substr(eq + 1)
		match key:
			"frames":
				_frames_target = maxi(1, int(value))
			"warmup":
				_warmup_target = maxi(0, int(value))
			"villagers":
				_extra_villagers = maxi(0, int(value))
			"buildings":
				_extra_buildings = maxi(0, int(value))
			"enemies":
				_extra_enemies = maxi(0, int(value))
			"time-scale":
				_time_scale = maxf(0.0, float(value))
			"json":
				_json_path = value
			"save":
				_save_path = value
			"seed":
				_seed_override = int(value)
			"keep-autosave":
				_keep_autosave = true
			"static":
				_static_scene = true
			"perf-log":
				_perf_log = true


func _apply_stress() -> void:
	var center: Vector2 = _controller.get_town_center_pos()
	var center_cell: Vector2i = _controller._world_to_cell(center)
	for t in _BUILDING_CYCLE:
		if not GameData.BUILDINGS.has(t):
			print("MISSING_BUILDING ", t)
	for i in range(_extra_villagers):
		var ring := 1 + (i / 18)
		var angle := float(i % 18) / 18.0 * TAU
		var pos := center + Vector2(cos(angle), sin(angle)) * (34.0 + float(ring) * 24.0)
		_controller._spawn_villager("压力村民%d" % (i + 1), pos)
	var placed := 0
	var fails: Dictionary = {}
	var radius := 1
	while placed < _extra_buildings and radius < 60:
		var btype: String = _BUILDING_CYCLE[placed % _BUILDING_CYCLE.size()]
		for dx in range(-radius, radius + 1):
			for dy in range(-radius, radius + 1):
				if placed >= _extra_buildings:
					break
				if absi(dx) != radius and absi(dy) != radius:
					continue
				var cell := center_cell + Vector2i(dx, dy)
				if _controller.occupancy.has(cell):
					continue
				var bid: int = _controller._spawn_building(btype, cell, true, 1, true)
				if bid != -1:
					placed += 1
				else:
					fails[btype] = int(fails.get(btype, 0)) + 1
		radius += 1
	if not fails.is_empty():
		print("SPAWN_FAILS ", fails)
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
	print("STRESS placed=%d villagers=%d buildings=%d enemies=%d" % [
		placed, _controller.villagers.size(), _controller.buildings.size(), _controller.enemies.size(),
	])


func _percentile(sorted_values: PackedInt64Array, pct: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var index := clampi(int(round(float(sorted_values.size() - 1) * pct)), 0, sorted_values.size() - 1)
	return float(sorted_values[index]) / 1000.0


func _finish() -> void:
	_finished = true
	var total_usec := 0
	for v in _frame_usec:
		total_usec += v
	var sorted := _frame_usec.duplicate()
	sorted.sort()
	var process_sorted := _process_usec.duplicate()
	process_sorted.sort()
	var over_50ms := 0
	for v in _frame_usec:
		if v > 50_000:
			over_50ms += 1
	var mean_ms := float(total_usec) / float(_frame_usec.size()) / 1000.0
	var fps := 1000.0 / mean_ms
	var result := {
		"frames": _frame_usec.size(),
		"mean_ms": mean_ms,
		"fps": fps,
		"p50_ms": _percentile(sorted, 0.50),
		"p95_ms": _percentile(sorted, 0.95),
		"p99_ms": _percentile(sorted, 0.99),
		"worst_ms": float(sorted[sorted.size() - 1]) / 1000.0,
		"over_50ms": over_50ms,
		"process_p50_ms": _percentile(process_sorted, 0.50),
		"process_p95_ms": _percentile(process_sorted, 0.95),
		"start_villagers": _start_villagers,
		"min_villagers": _min_villagers,
		"villagers": _controller.villagers.size(),
		"buildings": _controller.buildings.size(),
		"enemies": _controller.enemies.size(),
		"settled_days": _settled_days,
		"season_changes": _season_changes,
		"min_nodes": _min_nodes,
		"max_nodes": _max_nodes,
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"world_seed": int(_controller.world_seed),
		"renderer": RenderingServer.get_video_adapter_name(),
	}
	print("BENCH frames=%d fps=%.2f mean=%.3fms p50=%.3fms p95=%.3fms p99=%.3fms worst=%.3fms over50=%d proc_p50=%.3fms proc_p95=%.3fms villagers=%d->%d(min=%d) buildings=%d days=%d nodes=%d..%d" % [
		result["frames"], result["fps"], result["mean_ms"], result["p50_ms"], result["p95_ms"],
		result["p99_ms"], result["worst_ms"], result["over_50ms"], result["process_p50_ms"], result["process_p95_ms"],
		result["start_villagers"], result["villagers"], result["min_villagers"], result["buildings"],
		result["settled_days"], result["min_nodes"], result["max_nodes"],
	])
	var slow_sample: Dictionary = {}
	var normal_sample: Dictionary = {}
	if not _frame_details.is_empty():
		var p50_us := int(round(float(result["p50_ms"]) * 1000.0))
		var best_norm_diff := 999999999
		var max_us := -1
		for d in _frame_details:
			var fus := int(d["frame_us"])
			if fus > max_us:
				max_us = fus
				slow_sample = d
			var diff := absi(fus - p50_us)
			if diff < best_norm_diff:
				best_norm_diff = diff
				normal_sample = d
		print("SLOWEST_FRAME ", JSON.stringify(slow_sample))
		print("NORMAL_FRAME  ", JSON.stringify(normal_sample))
	if not _json_path.is_empty():
		var f := FileAccess.open(_json_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({
				"summary": result,
				"frame_usec": _frame_usec,
				"slow_sample": slow_sample,
				"normal_sample": normal_sample,
				"frame_details": _frame_details,
			}, "\t"))
			f.close()
	get_tree().quit()
