# Usage: godot --path game res://tests/test_cave_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 14-A through 14-E (unsurveyed/shortage/single-active-across-reload/daily cap,
# graph edges/6-oil exact roundtrip/surface alert over CaveModal, first-visit loot vs repeat,
# retreat half-ordinary vs 0-oil entrance full return, warehouse-full atomic block across reload,
# fogged cave resume button, game-over close, 3 real button paths + fossil museum screenshot).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []
var _capture_dir: String = ""


func _assert_eq(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		print(msg)
		_failures.append(msg)


func _assert_true(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("PASS | %s | %s" % [label, detail])
	else:
		var msg := "FAIL | %s | %s" % [label, detail]
		print(msg)
		_failures.append(msg)


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			_capture_dir = arg.substr("--capture-dir=".length())
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	call_deferred("_run_all")


func _make_ctrl(packed: PackedScene, save_dict: Dictionary = {}) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		GameData.cached_save_data = JSON.parse_string(JSON.stringify(save_dict)) as Dictionary
		GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	return ctrl


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _spawn_test_mine(ctrl: Node, lm_id: String, cell: Vector2i, surveyed: bool) -> int:
	var wpos: Vector2 = ctrl._cell_to_world(cell)
	var bcn_bid: int = ctrl._spawn_building("beacon", cell + Vector2i(0, 1), true)
	ctrl._register_landmark({
		"id": lm_id,
		"type": "mine_shaft",
		"cell": cell,
		"chunk": Vector2i(0, 0),
		"discovered": true,
		"outcome": "surveyed" if surveyed else "",
		"surveyed": surveyed,
		"pending_rewards": {},
		"is_first_village": false,
	})
	return bcn_bid


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 14-A & 14-B & 14-C & 14-D checks ---
	var ctrl: Node = _make_ctrl(packed)
	ctrl.total_days_survived = 3
	_spawn_test_mine(ctrl, "mine_un", Vector2i(14, 0), false)
	var beacon_bid: int = _spawn_test_mine(ctrl, "mine_a", Vector2i(16, 0), true)
	_spawn_test_mine(ctrl, "mine_b", Vector2i(18, 0), true)

	var chk_un: Dictionary = ctrl.can_start_cave_run("mine_un")
	_assert_eq("14A_unsurveyed_blocked", bool(chk_un["ok"]), false)
	ctrl.resources["ration"] = 10
	ctrl.resources["water"] = 2
	var chk_w: Dictionary = ctrl.can_start_cave_run("mine_a")
	_assert_eq("14A_short_water_blocked", bool(chk_w["ok"]), false)

	ctrl.resources["water"] = 10
	var pop_before: int = ctrl.villagers.size()
	var s1: Dictionary = ctrl.start_cave_run("mine_a")
	_assert_eq("14A_start_ok", bool(s1["ok"]), true)
	_assert_eq("14A_cost_ration_6", int(ctrl.resources["ration"]), 6)
	_assert_eq("14A_cost_water_6", int(ctrl.resources["water"]), 6)
	_assert_eq("14A_pop_unchanged", ctrl.villagers.size(), pop_before)
	var s_dup: Dictionary = ctrl.start_cave_run("mine_a")
	_assert_eq("14A_second_start_blocked", bool(s_dup["ok"]), false)

	# 14-B: direct entrance->ruin forbidden; close/reopen keeps state & 0 oil spent; alert visible on surface sim
	_assert_eq("14B_no_direct_ruin", bool(ctrl.step_cave_run("ruin")["ok"]), false)
	ctrl.open_cave_modal()
	await get_tree().process_frame
	ctrl.cave_modal.close()
	ctrl.open_cave_modal()
	await get_tree().process_frame
	_assert_eq("14B_reopen_oil_still_6", int(ctrl.cave_state["active_run"]["oil"]), 6)
	ctrl.show_alert("表面警报测试", Color(1.0, 0.5, 0.3), 5.0)
	ctrl.time_scale = 1.0
	ctrl._process(0.2)
	ctrl.time_scale = 0.0
	_assert_true("14B_surface_alert_visible", ctrl.alert_panel.visible)

	# Walk shallow_mine -> entrance -> shallow_mine (revisit must NOT grant second 3 ore)
	ctrl.step_cave_run("shallow_mine")
	_assert_eq("14C_shallow_1st_ore_3", int(ctrl.cave_state["active_run"]["bag_resources"].get("ore", 0)), 3)
	ctrl.step_cave_run("crystal_chamber")
	# Reload mid-run at crystal_chamber -> museum bag still 0, mine_b STILL blocked!
	var mid_save: Dictionary = ctrl._build_save_dict()
	ctrl.queue_free()
	await get_tree().process_frame
	var ctrl2: Node = _make_ctrl(packed, mid_save)
	_assert_eq("14C_midrun_museum_bag_still_0", int(ctrl2.collection_state["bag"].get("cluster", 0)), 0)
	_assert_eq("14A_reload_mine_b_still_blocked", bool(ctrl2.can_start_cave_run("mine_b")["ok"]), false)

	# Continue to ruin (3 oil spent total), then back crystal_chamber -> shallow_mine -> entrance (exact 0 oil safe return!)
	ctrl2.step_cave_run("ruin")
	_assert_eq("14B_oil_after_ruin_3", int(ctrl2.cave_state["active_run"]["oil"]), 3)
	ctrl2.step_cave_run("crystal_chamber")
	ctrl2.step_cave_run("shallow_mine")
	_assert_eq("14C_revisit_shallow_still_3_ore", int(ctrl2.cave_state["active_run"]["bag_resources"].get("ore", 0)), 3)
	var ret0: Dictionary = ctrl2.step_cave_run("entrance")
	_assert_eq("14D_0oil_at_entrance_safe_return", str(ret0.get("exit_mode", "")), "safe_return")
	_assert_eq("14D_0oil_full_3_ore", int(ctrl2.cave_state["pending_claim"]["resources"].get("ore", 0)), 3)
	_assert_eq("14D_0oil_full_1_bp", int(ctrl2.cave_state["pending_claim"]["resources"].get("blueprint", 0)), 1)
	_assert_eq("14D_0oil_full_1_cluster", int(ctrl2.cave_state["pending_claim"]["collectibles"].get("cluster", 0)), 1)

	# Full warehouse blocks claim atomically; reload -> free space -> single museum grant
	ctrl2.resources["ore"] = ctrl2.resource_cap
	ctrl2.resources["blueprint"] = 0
	var clm_full: Dictionary = ctrl2.claim_cave_pending()
	_assert_eq("14D_full_warehouse_blocked", bool(clm_full["ok"]), false)
	_assert_eq("14D_full_cluster_not_granted_yet", int(ctrl2.collection_state["bag"].get("cluster", 0)), 0)
	var full_save: Dictionary = ctrl2._build_save_dict()
	ctrl2.queue_free()
	await get_tree().process_frame
	var ctrl3: Node = _make_ctrl(packed, full_save)
	ctrl3.resources["ore"] = 0
	var clm_ok: Dictionary = ctrl3.claim_cave_pending()
	_assert_eq("14D_claim_after_space_ok", bool(clm_ok["ok"]), true)
	_assert_eq("14D_claimed_ore_3", int(ctrl3.resources["ore"]), 3)
	_assert_eq("14D_claimed_bp_1", int(ctrl3.resources["blueprint"]), 1)
	_assert_eq("14D_claimed_cluster_1", int(ctrl3.collection_state["bag"].get("cluster", 0)), 1)
	_assert_eq("14D_reclaim_blocked", bool(ctrl3.claim_cave_pending()["ok"]), false)
	# Same mine_a blocked for rest of Day 3
	_assert_eq("14A_same_day_mine_a_locked", bool(ctrl3.can_start_cave_run("mine_a")["ok"]), false)
	ctrl3.queue_free()
	await get_tree().process_frame

	# --- 14-D Retreat loss check (3 ore, 1 bp, 1 cluster -> 1 ore, 1 bp, 1 cluster) ---
	var ctrl_r: Node = _make_ctrl(packed)
	_spawn_test_mine(ctrl_r, "mine_ret", Vector2i(14, 0), true)
	ctrl_r.resources["ration"] = 20
	ctrl_r.resources["water"] = 20
	ctrl_r.start_cave_run("mine_ret")
	ctrl_r.step_cave_run("shallow_mine")
	ctrl_r.step_cave_run("crystal_chamber")
	ctrl_r.step_cave_run("ruin")
	var ret_res: Dictionary = ctrl_r.retreat_cave_run()
	_assert_eq("14D_retreat_mode", str(ret_res["exit_mode"]), "manual_retreat")
	_assert_eq("14D_retreat_ore_1", int(ctrl_r.cave_state["pending_claim"]["resources"].get("ore", 0)), 1)
	_assert_eq("14D_retreat_bp_1", int(ctrl_r.cave_state["pending_claim"]["resources"].get("blueprint", 0)), 1)
	_assert_eq("14D_retreat_col_1", int(ctrl_r.cave_state["pending_claim"]["collectibles"].get("cluster", 0)), 1)
	_assert_eq("14D_retreat_lost_2_ore", int(ctrl_r.cave_state["pending_claim"]["losses"].get("ore", 0)), 2)
	ctrl_r.queue_free()
	await get_tree().process_frame

	# --- 14-E Three real button-driven paths + fogged beacon HUD + game over close + screenshots ---
	var ctrl_e: Node = _make_ctrl(packed)
	ctrl_e.total_days_survived = 5
	var bcn_e: int = _spawn_test_mine(ctrl_e, "mine_e1", Vector2i(18, 0), true)
	_spawn_test_mine(ctrl_e, "mine_e2", Vector2i(20, 0), true)
	_spawn_test_mine(ctrl_e, "mine_e3", Vector2i(22, 0), true)
	ctrl_e.resources["ration"] = 40
	ctrl_e.resources["water"] = 40
	ctrl_e.resources["ore"] = 0
	ctrl_e.resources["blueprint"] = 0

	# Path 1 (UI buttons): entrance -> shallow_mine -> crystal_chamber -> shallow_mine -> entrance (oil 6->2)
	ctrl_e.start_cave_run("mine_e1")
	ctrl_e.open_cave_modal()
	await get_tree().process_frame
	for step_id in ["shallow_mine", "crystal_chamber", "shallow_mine", "entrance"]:
		(ctrl_e.cave_modal.node_btns[step_id] as Button).pressed.emit()
		await get_tree().process_frame
	var pc1: Dictionary = ctrl_e.cave_state["pending_claim"]
	print("CAVE_PATH_1 | nodes=%s | mode=%s | kept=%s" % [str(pc1["path_log"]), str(pc1["exit_mode"]), JSON.stringify(pc1["resources"])])
	_assert_eq("14E_path1_safe", str(pc1["exit_mode"]), "safe_return")
	ctrl_e.cave_modal.claim_btn.pressed.emit()
	await get_tree().process_frame
	ctrl_e.cave_modal.close()

	# Path 2 (Dark river -> fossil beach -> ruin -> dark river... back to entrance + test fog HUD button)
	ctrl_e.total_days_survived = 6
	ctrl_e.start_cave_run("mine_e2")
	# Demolish nearby beacon so mine_e2 falls under fog -> resume HUD button must stay visible!
	if ctrl_e.buildings.has(bcn_e):
		ctrl_e.damage_building(bcn_e, 9999.0)
	ctrl_e._refresh_hud()
	_assert_true("14E_fogged_hud_resume_visible", ctrl_e.cave_resume_btn.visible)
	ctrl_e.open_cave_modal()
	await get_tree().process_frame
	for step_id in ["dark_river", "fossil_beach", "ruin", "fossil_beach", "dark_river"]:
		(ctrl_e.cave_modal.node_btns[step_id] as Button).pressed.emit()
		await get_tree().process_frame
	await _capture("14e_cave_map.png")
	(ctrl_e.cave_modal.node_btns["entrance"] as Button).pressed.emit()
	await get_tree().process_frame
	var pc2: Dictionary = ctrl_e.cave_state["pending_claim"]
	print("CAVE_PATH_2 | nodes=%s | mode=%s | kept=%s | col=%s" % [str(pc2["path_log"]), str(pc2["exit_mode"]), JSON.stringify(pc2["resources"]), JSON.stringify(pc2["collectibles"])])
	_assert_eq("14E_path2_fossil_queued", int(pc2["collectibles"].get("fossil", 0)), 1)
	ctrl_e.cave_modal.claim_btn.pressed.emit()
	await get_tree().process_frame
	ctrl_e.cave_modal.close()

	# Donate fossil & capture Museum Underground section screenshot
	ctrl_e.donate_collectible("fossil")
	ctrl_e.open_museum_modal("fossil")
	await get_tree().process_frame
	await _capture("14e_museum_underground.png")
	ctrl_e.museum_modal.close()

	# Path 3 (Detour exhaustion): shallow -> crystal -> shallow -> crystal -> ruin -> fossil_beach (oil 6->0 out_of_oil)
	ctrl_e.total_days_survived = 7
	ctrl_e.start_cave_run("mine_e3")
	ctrl_e.open_cave_modal()
	await get_tree().process_frame
	for step_id in ["shallow_mine", "crystal_chamber", "shallow_mine", "crystal_chamber", "ruin", "fossil_beach"]:
		(ctrl_e.cave_modal.node_btns[step_id] as Button).pressed.emit()
		await get_tree().process_frame
	var pc3: Dictionary = ctrl_e.cave_state["pending_claim"]
	print("CAVE_PATH_3 | nodes=%s | mode=%s | kept=%s | lost=%s" % [str(pc3["path_log"]), str(pc3["exit_mode"]), JSON.stringify(pc3["resources"]), JSON.stringify(pc3["losses"])])
	_assert_eq("14E_path3_out_of_oil", str(pc3["exit_mode"]), "out_of_oil")
	_assert_eq("14E_path3_half_ore_1", int(pc3["resources"].get("ore", 0)), 1)
	_assert_eq("14E_path3_full_bp_1", int(pc3["resources"].get("blueprint", 0)), 1)

	# Verify original expedition modal opens independently & game over closes cave_modal cleanly
	ctrl_e.cave_modal.close()
	ctrl_e._open_expedition_modal()
	_assert_true("14E_expedition_modal_independent", ctrl_e.expedition_modal.visible)
	ctrl_e.expedition_modal.visible = false
	ctrl_e.open_cave_modal()
	ctrl_e._trigger_game_over()
	_assert_eq("14E_gameover_closes_cave_modal", ctrl_e.cave_modal.is_open(), false)
	ctrl_e.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_14_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)
