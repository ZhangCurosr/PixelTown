## Godot 4.5+ · res://perf/fast_sim.tscn
## Standalone headless multi-seed fast simulator for ARCH-26.
## Inputs (after `--`): --seeds=101,102 --days=5 [--save=PATH] [--commands=PATH] [--out-dir=PATH] [--checkpoint-day=2] [--step-sec=1.0] [--resume]
## Outputs per-seed daily JSON summaries (pop, resources, food_shortage, events, step_ms, unavailable economic metrics).
extends Node

const WorldScheduler = preload("res://core/scheduler/world_scheduler.gd")

var _seeds: Array[int] = [202612]
var _days: int = 5
var _save_path: String = ""
var _commands_path: String = ""
var _out_dir: String = ""
var _checkpoint_day: int = 0
var _step_sec: float = 1.0
var _resume: bool = false


func _ready() -> void:
	_parse_args()
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	call_deferred("_run")


func _parse_args() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			_seeds.clear()
			for tok in a.substr(8).split(",", false):
				_seeds.append(int(tok))
		elif a.begins_with("--seed="):
			_seeds = [int(a.substr(7))]
		elif a.begins_with("--days="):
			_days = maxi(1, int(a.substr(7)))
		elif a.begins_with("--save="):
			_save_path = a.substr(7)
		elif a.begins_with("--commands="):
			_commands_path = a.substr(11)
		elif a.begins_with("--out-dir="):
			_out_dir = a.substr(10)
		elif a.begins_with("--checkpoint-day="):
			_checkpoint_day = maxi(0, int(a.substr(17)))
		elif a.begins_with("--step-sec="):
			_step_sec = clampf(float(a.substr(11)), 0.1, 28.0)
		elif a == "--resume":
			_resume = true


func _load_json_file(path: String) -> Variant:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var txt := f.get_as_text()
	f.close()
	return JSON.parse_string(txt)


func _save_json_file(path: String, payload: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(payload, "\t"))
		f.close()


func _load_commands() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var parsed: Variant = _load_json_file(_commands_path)
	if parsed is Array:
		for item in parsed:
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	return out


func _apply_day_commands(ctrl: Node, cur_day: int, cmds: Array[Dictionary], applied: Dictionary) -> void:
	for idx in range(cmds.size()):
		if applied.has(idx):
			continue
		var cmd: Dictionary = cmds[idx]
		if int(cmd.get("day", 1)) > cur_day:
			continue
		applied[idx] = true
		var cname: String = str(cmd.get("cmd", ""))
		if cname == "ChoosePolicy":
			ctrl.noble_rank_index = maxi(int(ctrl.noble_rank_index), int(cmd.get("min_rank", 1)))
			ctrl.dispatch_choose_policy(
				str(cmd.get("actor", "sim")),
				str(cmd.get("request_id", "sim_%d_%d" % [cur_day, idx])),
				str(cmd.get("route_id", "agriculture")),
				str(cmd.get("step", "commit"))
			)
		elif cname == "GrantResources":
			var grant: Dictionary = cmd.get("resources", {})
			for rk in grant.keys():
				ctrl.resources[str(rk)] = int(ctrl.resources.get(str(rk), 0)) + int(grant[rk])


func _snapshot_day(ctrl: Node, day_num: int, step_ms: float) -> Dictionary:
	var pop: int = int(ctrl.villagers.size())
	var food_total: int = int(ctrl.resources.get("food", 0)) + int(ctrl.resources.get("ration", 0)) * 2
	return {
		"day": day_num,
		"total_days_survived": int(ctrl.total_days_survived),
		"season_index": int(ctrl.season_index),
		"pop": pop,
		"resources": {
			"wood": int(ctrl.resources.get("wood", 0)),
			"stone": int(ctrl.resources.get("stone", 0)),
			"food": int(ctrl.resources.get("food", 0)),
			"water": int(ctrl.resources.get("water", 0)),
			"gold": int(ctrl.resources.get("gold", 0)),
		},
		"food_shortage": food_total < pop,
		"events_pending": (ctrl.event_state.get("pending", []) as Array).size(),
		"events_history": (ctrl.event_state.get("history", []) as Array).size(),
		"step_ms": snappedf(step_ms, 0.001),
		"economic_metrics": {
			"gdp": "unavailable",
			"wages": "unavailable",
			"cpi": "unavailable",
		},
	}


func _run() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	var cmds: Array[Dictionary] = _load_commands()
	var init_save_raw: Variant = _load_json_file(_save_path)
	var all_reports: Array[Dictionary] = []

	for wseed in _seeds:
		var out_path := _out_dir.path_join("seed_%d.json" % wseed) if not _out_dir.is_empty() else ""
		if _resume and not out_path.is_empty() and FileAccess.file_exists(out_path):
			var prev: Variant = _load_json_file(out_path)
			if prev is Dictionary and bool((prev as Dictionary).get("completed", false)) and int((prev as Dictionary).get("target_days", 0)) >= _days:
				print("FAST_SIM_SKIP_DONE | seed=%d | days=%d" % [wseed, _days])
				all_reports.append(prev as Dictionary)
				continue

		seed(wseed)
		if init_save_raw is Dictionary and not (init_save_raw as Dictionary).is_empty():
			GameData.force_world_seed = -1
			GameData.cached_save_data = (init_save_raw as Dictionary).duplicate(true)
			GameData.pending_load_save = true
		else:
			GameData.force_world_seed = wseed
			GameData.pending_load_save = false
			GameData.cached_save_data = {}

		var ctrl: Node = packed.instantiate()
		ctrl.is_headless_sim = true
		ctrl.time_scale = 0.0
		add_child(ctrl)
		GameData.force_world_seed = -1
		ctrl.time_scale = 0.0
		ctrl.world_renderer.set_process(false)
		ctrl.fx_root.set_process(false)
		ctrl.hud_layer.visible = false
		ctrl.caravan_timer = 999.0
		for v in ctrl.villagers:
			if is_instance_valid(v):
				v.set_process(false)

		var daily_rows: Array[Dictionary] = []
		var applied_cmds: Dictionary = {}
		var start_day: int = int(ctrl.total_days_survived)
		var loaded_from_save: bool = init_save_raw is Dictionary and not (init_save_raw as Dictionary).is_empty()
		if loaded_from_save:
			for cidx in range(cmds.size()):
				if int(cmds[cidx].get("day", 1)) < start_day:
					applied_cmds[cidx] = true
		var remaining_days: int = maxi(0, _days - (start_day - 1)) if loaded_from_save else _days
		var total_sim_us: int = 0
		var steps_per_day: int = int(round(ctrl.SECONDS_PER_DAY / _step_sec))
		var dt_per_step: float = ctrl.SECONDS_PER_DAY / float(maxi(1, steps_per_day))

		for d_off in range(remaining_days):
			var cur_d: int = int(ctrl.total_days_survived)
			_apply_day_commands(ctrl, cur_d, cmds, applied_cmds)
			var t0: int = Time.get_ticks_usec()
			for _st in range(steps_per_day):
				ctrl.step_world_simulation(dt_per_step)
			var day_us: int = Time.get_ticks_usec() - t0
			total_sim_us += day_us
			var snap_d: Dictionary = _snapshot_day(ctrl, int(ctrl.total_days_survived), float(day_us) / 1000.0)
			daily_rows.append(snap_d)

			if _checkpoint_day > 0 and int(ctrl.total_days_survived) == _checkpoint_day and not _out_dir.is_empty():
				var ck_path := _out_dir.path_join("checkpoint_day%d_seed_%d.json" % [_checkpoint_day, wseed])
				_save_json_file(ck_path, ctrl._build_save_dict())

		ctrl.is_headless_sim = false
		var avg_day_ms: float = (float(total_sim_us) / 1000.0) / float(maxi(1, daily_rows.size()))
		var rep: Dictionary = {
			"seed": wseed,
			"target_days": _days,
			"completed": true,
			"final_day": int(ctrl.total_days_survived),
			"final_season": int(ctrl.season_index),
			"final_pop": int(ctrl.villagers.size()),
			"final_resources": ctrl.resources.duplicate(true),
			"single_day_ms": snappedf(avg_day_ms, 0.001),
			"daily": daily_rows,
		}
		if not out_path.is_empty():
			_save_json_file(out_path, rep)
		all_reports.append(rep)
		print("FAST_SIM_DONE | seed=%d | days=%d | single_day_ms=%.3f | final_day=%d | pop=%d | food=%d | wood=%d" % [
			wseed, daily_rows.size(), avg_day_ms, int(ctrl.total_days_survived), int(ctrl.villagers.size()),
			int(ctrl.resources.get("food", 0)), int(ctrl.resources.get("wood", 0)),
		])
		ctrl.queue_free()
		await get_tree().process_frame

	if not _out_dir.is_empty():
		_save_json_file(_out_dir.path_join("summary.json"), {"runs": all_reports})
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	get_tree().quit(0)
