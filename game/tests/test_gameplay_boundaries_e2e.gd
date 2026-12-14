# Usage: godot --path game res://tests/test_gameplay_boundaries_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Closes the remaining first-party evidence gaps in cards 01, 03, 05, 06, 12, 14 and 15:
# 01-A/B/C/D preview + real inbox clicks (no build pass-through, spent inventory rejected, history, defer/Esc),
# 03-E/F surface pattern neighbours + seam + no ghost after pan + path order/74% timing/bridge cargo,
# 05-A fixed first-village coordinates for three seeds + 05-D well/mine downstream gates,
# 06-D full-year prepared/skipped ledger with festival history source keys and no ordinary inbox slot,
# 12-D 40-day complete candidate table, day-17 save/continue equality and ordinary-letter spacing,
# 14-E mid-run surface switch + save/load map/population + real-button path + actual claim delta,
# 15-E recall family/memory/gifts and 15-F day-4 in-transit & day-7 full-outpost double reload with per-item conservation.
# 16-A/B enclosed haul goals, adjacent start, passable goal, and repair after same-tick extinguish.
# Does not: Overwrite player saves when launched from an isolated test project copy, or repair production code.
extends Node

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")

var _failures: Array[String] = []
var _capture_dir: String = ""
var _packed: PackedScene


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


func _assert_approx(label: String, actual: float, expected: float, eps: float = 0.001) -> void:
	if absf(actual - expected) <= eps:
		print("PASS | %s | actual=%.4f" % [label, actual])
	else:
		var msg := "FAIL | %s | actual=%.4f | expected=%.4f" % [label, actual, expected]
		print(msg)
		_failures.append(msg)


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			_capture_dir = arg.substr("--capture-dir=".length())
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	if SfxManager != null:
		SfxManager.set_muted(true)
		SfxManager.stop_all()
	_packed = load("res://scenes/main.tscn")
	call_deferred("_run_all")


func _make_ctrl(save_dict: Dictionary = {}) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		GameData.cached_save_data = JSON.parse_string(JSON.stringify(save_dict)) as Dictionary
		GameData.pending_load_save = true
	var ctrl: Node = _packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	return ctrl


func _free_ctrl(ctrl: Node) -> void:
	if ctrl == null or not is_instance_valid(ctrl):
		return
	ctrl.queue_free()
	await get_tree().process_frame


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _advance_real_day(ctrl: Node) -> void:
	ctrl.day_progress = 0.999
	ctrl._tick_time_and_seasons(0.1)


func _advance_settle_day(ctrl: Node, day_num: int) -> void:
	ctrl.total_days_survived = day_num
	ctrl.day_in_season = ((day_num - 1) % 10) + 1
	ctrl._on_new_day_settled()


func _find_buttons(root: Node, out: Array[Button]) -> void:
	if root is Button:
		out.append(root as Button)
	for child in root.get_children():
		_find_buttons(child, out)


func _find_button(root: Node, text: String, prefix: bool = false) -> Button:
	var buttons: Array[Button] = []
	_find_buttons(root, buttons)
	for b in buttons:
		if (prefix and b.text.begins_with(text)) or (not prefix and b.text == text):
			return b
	return null


func _find_button_containing(root: Node, text: String) -> Button:
	var buttons: Array[Button] = []
	_find_buttons(root, buttons)
	for b in buttons:
		if b.text.contains(text):
			return b
	return null


func _has_label_text(root: Node, text: String) -> bool:
	if root is Label and (root as Label).text.contains(text):
		return true
	if root is Button and (root as Button).text.contains(text):
		return true
	for child in root.get_children():
		if _has_label_text(child, text):
			return true
	return false


func _option_button(modal, event_id: String, option_id: String) -> Button:
	var opt: Dictionary = TownEvents.get_option(event_id, option_id)
	var label: String = str(opt.get("label", option_id))
	return _find_button(modal.detail_options_vb, label)


func _resolve_all_pending(ctrl: Node) -> void:
	for p in (ctrl.event_state.get("pending", []) as Array).duplicate():
		if not (p is Dictionary):
			continue
		var eid: String = str((p as Dictionary).get("event_id", ""))
		var opts: Array = TownEvents.get_event(eid).get("options", [])
		if not opts.is_empty():
			ctrl.resolve_event(int((p as Dictionary).get("instance_id", -1)), str((opts[-1] as Dictionary).get("id", "")))


func _make_dry_chunk(ctrl: Node, cpos: Vector2i) -> void:
	var cs: int = GameData.CHUNK_SIZE
	var arr := PackedInt32Array()
	arr.resize(cs * cs)
	arr.fill(0)
	ctrl.chunks[cpos] = arr


func _set_cell_terrain(ctrl: Node, cell: Vector2i, terrain: int) -> void:
	var cs: int = GameData.CHUNK_SIZE
	var cpos: Vector2i = ctrl._cell_to_chunk(cell)
	if not ctrl.chunks.has(cpos):
		_make_dry_chunk(ctrl, cpos)
	var lx: int = posmod(cell.x, cs)
	var ly: int = posmod(cell.y, cs)
	var arr: PackedInt32Array = ctrl.chunks[cpos]
	arr[ly * cs + lx] = terrain
	ctrl.chunks[cpos] = arr


func _clear_area_for_surface_test(ctrl: Node) -> void:
	for r_id in ctrl.resource_nodes.keys().duplicate():
		var rn: Dictionary = ctrl.resource_nodes[r_id]
		ctrl.occupancy.erase(rn["cell"])
		if is_instance_valid(rn["node"]):
			(rn["node"] as Node).queue_free()
	ctrl.resource_nodes.clear()
	for b_id in ctrl.buildings.keys().duplicate():
		var b: Dictionary = ctrl.buildings[b_id]
		if str(b["type"]) != "campfire":
			ctrl.occupancy.erase(b["cell"])
			if is_instance_valid(b["node"]):
				(b["node"] as Node).queue_free()
			ctrl.buildings.erase(b_id)
			ctrl._index_building_remove(int(b_id), str(b["type"]))
	# Generated landmarks vary with the run seed; clear them so the surface grid is deterministic.
	ctrl._reset_landmarks_state()
	for cx in range(-2, 3):
		for cy in range(-2, 3):
			_make_dry_chunk(ctrl, Vector2i(cx, cy))
	ctrl.world_renderer._terrain_chunk_cache.clear()


func _generate_chunks_in_order(ctrl: Node, seed_val: int, order: Array[Vector2i]) -> Dictionary:
	ctrl._init_noise(seed_val)
	ctrl.chunks.clear()
	ctrl._reset_landmarks_state()
	for rn in ctrl.resource_nodes.values():
		ctrl._unmount_resource_node_visual(rn)
	ctrl.resource_nodes.clear()
	ctrl.chunk_resource_ids.clear()
	ctrl.occupancy.clear()
	for cp in order:
		ctrl._generate_chunk(cp, true)
	ctrl._ensure_first_village_if_needed()
	return ctrl.first_village_info.duplicate()


func _spawn_test_mine(ctrl: Node, lm_id: String, cell: Vector2i, surveyed: bool) -> int:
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
	await _run_events_01()
	await _run_surfaces_03()
	await _run_landmarks_05()
	await _run_festivals_06()
	await _run_director_12()
	await _run_cave_14()
	await _run_outpost_15()
	await _run_resident_paths_and_repair_16()

	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	if SfxManager != null:
		SfxManager.stop_all()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_GAMEPLAY_BOUNDARIES_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)


# ============================================================================
# 01-A/B/C/D · 信件预览、每日入口、按编号结算、真实信箱交互
# ============================================================================

func _run_events_01() -> void:
	# 01-A: preview is read-only, shortage is exact, thanks stays out of the random pool.
	var snap3: Dictionary = {"resources": {"food": 3}, "day": 2}
	var before_json: String = JSON.stringify(snap3)
	var p3: Dictionary = TownEvents.preview("travelers", "lend", snap3)
	var p3_again: Dictionary = TownEvents.preview("travelers", "lend", snap3)
	_assert_eq("01A_food3_preview_blocked", bool(p3.get("ok", true)), false)
	_assert_eq("01A_food3_shortage_1", int((p3.get("shortages", {}) as Dictionary).get("food", 0)), 1)
	_assert_true("01A_food3_reason_says_missing", str(p3.get("reason", "")).contains("1"), str(p3.get("reason", "")))
	_assert_eq("01A_preview_twice_same", p3, p3_again)
	_assert_eq("01A_preview_does_not_mutate_snapshot", JSON.stringify(snap3), before_json)
	var p4: Dictionary = TownEvents.preview("travelers", "lend", {"resources": {"food": 4}, "day": 2})
	_assert_eq("01A_food4_preview_ok", bool(p4.get("ok", false)), true)
	_assert_eq("01A_food4_cost_4", int((p4.get("deltas", {}) as Dictionary).get("food", 0)), -4)
	_assert_eq("01A_thanks_due_day_4", int(p4.get("due_day", 0)), 4)
	_assert_eq("01A_thanks_followup", str(p4.get("followup_event_id", "")), "thanks")
	_assert_eq("01A_thanks_not_random_pool", TownEvents.get_random_pool_ids().has("thanks"), false)
	_assert_eq("01A_unknown_event_rejected", bool(TownEvents.preview("no_such_letter", "x", snap3).get("ok", true)), false)

	# 01-B/C/D: real calendar day 2, real inbox buttons, inventory spent after the letter opened.
	var ctrl: Node = _make_ctrl()
	ctrl.resources["food"] = 10
	ctrl.resources["gold"] = 40
	_advance_real_day(ctrl)
	_assert_eq("01B_day2_travelers", int(ctrl.total_days_survived), 2)
	var pending_day2: Array = ctrl.event_state.get("pending", [])
	_assert_eq("01B_day2_one_letter", pending_day2.size(), 1)
	_assert_eq("01B_day2_event", str((pending_day2[0] as Dictionary).get("event_id", "")), "travelers")
	_assert_eq("01B_same_day_reentry_false", bool(ctrl._on_new_day_settled()), false)
	_assert_eq("01B_same_day_still_one", (ctrl.event_state.get("pending", []) as Array).size(), 1)

	var unread_before_open: int = int((ctrl.get_inbox_counts() as Dictionary).get("unread", 0))
	ctrl._open_event_inbox_modal(0)
	await get_tree().process_frame
	var modal = ctrl.event_inbox_modal
	_assert_eq("01D_inbox_open", bool(modal.is_open()), true)
	_assert_eq("01D_unread_count_1", unread_before_open, 1)
	_assert_eq("01D_open_marks_read", int((ctrl.get_inbox_counts() as Dictionary).get("unread", -1)), 0)
	var lend_btn: Button = _option_button(modal, "travelers", "lend")
	_assert_true("01D_lend_button_present", lend_btn != null)

	# Spend inventory while the letter detail is already on screen.
	_assert_eq("01C_spend_inventory_ok", bool(ctrl._consume_resources({"food": 7})), true)
	_assert_eq("01C_food_now_3", int(ctrl.resources["food"]), 3)
	lend_btn.pressed.emit()
	await get_tree().process_frame
	_assert_eq("01C_stale_click_rejected", (ctrl.event_state.get("pending", []) as Array).size(), 1)
	_assert_eq("01C_stale_click_keeps_food_3", int(ctrl.resources["food"]), 3)
	_assert_eq("01C_stale_click_keeps_no_history", (ctrl.event_state.get("history", []) as Array).size(), 0)
	_assert_true("01C_feedback_explains_shortage", modal.detail_feedback_lbl.text.contains("不足") or modal.detail_feedback_lbl.text.contains("缺"), modal.detail_feedback_lbl.text)

	# Restore stock; the refreshed button must settle exactly once.
	ctrl.resources["food"] = 10
	var lend_btn2: Button = _option_button(modal, "travelers", "lend")
	_assert_true("01C_refreshed_lend_button", lend_btn2 != null)
	lend_btn2.pressed.emit()
	await get_tree().process_frame
	_assert_eq("01C_lend_food_6", int(ctrl.resources["food"]), 6)
	_assert_eq("01C_pending_cleared", (ctrl.event_state.get("pending", []) as Array).size(), 0)
	_assert_eq("01C_history_1", (ctrl.event_state.get("history", []) as Array).size(), 1)
	var hist0: Dictionary = ctrl.event_state["history"][0]
	_assert_eq("01C_history_food_delta", int((hist0.get("deltas", {}) as Dictionary).get("food", 0)), -4)
	_assert_eq("01D_empty_detail_text", modal.detail_title_lbl.text, "暂时没有新信")
	_assert_true("01D_empty_list_text", _has_label_text(modal.pending_list_vb, "暂时没有新信"))
	modal._switch_tab(1)
	await get_tree().process_frame
	_assert_true("01D_history_tab_readable", _has_label_text(modal.history_list_vb, "过路人借粮"))
	_assert_true("01D_history_choice_readable", _has_label_text(modal.history_list_vb, "借出 4 小麦"))
	modal.close()
	await get_tree().process_frame

	# 01-C follow-up due day 4; double take_gold must not double-claim.
	_advance_real_day(ctrl)
	_advance_real_day(ctrl)
	_assert_eq("01C_day4_thanks", int(ctrl.total_days_survived), 4)
	var p4_list: Array = ctrl.event_state.get("pending", [])
	_assert_eq("01C_thanks_one_letter", p4_list.size(), 1)
	_assert_eq("01C_thanks_event", str((p4_list[0] as Dictionary).get("event_id", "")), "thanks")
	var gold_before_take: int = int(ctrl.resources["gold"])
	var thanks_instance: int = int((p4_list[0] as Dictionary).get("instance_id", -1))
	var take1: Dictionary = ctrl.resolve_event(thanks_instance, "take_gold")
	var take2: Dictionary = ctrl.resolve_event(thanks_instance, "take_gold")
	_assert_eq("01C_take_gold_first_ok", bool(take1.get("ok", false)), true)
	_assert_eq("01C_take_gold_second_false", bool(take2.get("ok", true)), false)
	_assert_eq("01C_gold_only_plus_12", int(ctrl.resources["gold"]), gold_before_take + 12)
	var claim_save: Dictionary = ctrl._build_save_dict()
	var gold_after_claim: int = int(ctrl.resources["gold"])
	await _free_ctrl(ctrl)
	var reload_claim: Node = _make_ctrl(claim_save)
	_assert_eq("01C_reload_no_second_thanks", (reload_claim.event_state.get("pending", []) as Array).size(), 0)
	_assert_eq("01C_reload_gold_unchanged", int(reload_claim.resources["gold"]), gold_after_claim)
	await _free_ctrl(reload_claim)

	# 01-B: day 5/6 crossing only once, defer via "稍后再看" and Esc keeps the letter.
	var defer_ctrl: Node = _make_ctrl()
	defer_ctrl.resources["food"] = 10
	defer_ctrl.resources["gold"] = 40
	_advance_real_day(defer_ctrl) # day 2
	_resolve_all_pending(defer_ctrl)
	_advance_real_day(defer_ctrl) # day 3
	_advance_real_day(defer_ctrl) # day 4
	_advance_real_day(defer_ctrl) # day 5
	_assert_eq("01B_day5_crossed_once", int(defer_ctrl.total_days_survived), 5)
	var defer_pending: Array = defer_ctrl.event_state.get("pending", [])
	_assert_true("01B_day5_has_letter_to_defer", defer_pending.size() >= 1, "pending=%d" % defer_pending.size())
	var defer_id: int = int((defer_pending[0] as Dictionary).get("instance_id", -1))
	defer_ctrl._open_event_inbox_modal(0)
	await get_tree().process_frame
	defer_ctrl.event_inbox_modal.later_btn.pressed.emit()
	await get_tree().process_frame
	_assert_eq("01D_later_closes", bool(defer_ctrl.event_inbox_modal.is_open()), false)
	_assert_eq("01D_later_keeps_letter", (defer_ctrl.event_state.get("pending", []) as Array).size(), defer_pending.size())
	_assert_eq("01D_later_same_instance", int((defer_ctrl.event_state["pending"][0] as Dictionary).get("instance_id", -1)), defer_id)
	defer_ctrl._open_event_inbox_modal(0)
	await get_tree().process_frame
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	defer_ctrl._unhandled_input(esc)
	await get_tree().process_frame
	_assert_eq("01D_esc_closes", bool(defer_ctrl.event_inbox_modal.is_open()), false)
	_assert_eq("01D_esc_keeps_letter", (defer_ctrl.event_state.get("pending", []) as Array).size(), defer_pending.size())
	_advance_real_day(defer_ctrl)
	_assert_eq("01B_day6_one_day_only", int(defer_ctrl.total_days_survived), 6)
	_assert_eq("01B_day6_deferred_still_there", int((defer_ctrl.event_state["pending"][0] as Dictionary).get("instance_id", -1)), defer_id)

	# 01-D: build mode + inbox. Decline must not place the selected building behind the modal.
	var build_ctrl: Node = _make_ctrl()
	build_ctrl.resources["wood"] = 200
	build_ctrl.resources["stone"] = 200
	var build_cell := Vector2i(999, 999)
	for gy in range(-8, 9):
		for gx in range(-8, 9):
			var cand := Vector2i(gx, gy)
			if build_ctrl.can_place_building("house", cand):
				build_cell = cand
				break
		if build_cell.x != 999:
			break
	_assert_true("01D_found_build_cell", build_cell.x != 999, "cell=%s" % str(build_cell))
	var building_count_before: int = build_ctrl.buildings.size()
	build_ctrl.selected_build_id = "house"
	build_ctrl.enqueue_event("audit_build_mode_decline", "travelers", {})
	build_ctrl._open_event_inbox_modal(0)
	await get_tree().process_frame
	var decline_btn: Button = _option_button(build_ctrl.event_inbox_modal, "travelers", "decline")
	_assert_true("01D_decline_button_present", decline_btn != null)
	decline_btn.pressed.emit()
	await get_tree().process_frame
	_assert_eq("01D_decline_no_building", build_ctrl.buildings.size(), building_count_before)
	_assert_eq("01D_decline_cell_still_empty", build_ctrl.occupancy.has(build_cell), false)
	_assert_eq("01D_blocking_modal_guard_true", bool(build_ctrl._is_any_blocking_modal_open()), true)
	build_ctrl._handle_world_click(build_ctrl._cell_to_world(build_cell))
	_assert_eq("01D_world_click_blocked_while_open", build_ctrl.buildings.size(), building_count_before)
	build_ctrl.event_inbox_modal.close()
	await get_tree().process_frame
	build_ctrl._handle_world_click(build_ctrl._cell_to_world(build_cell))
	_assert_eq("01D_positive_control_builds_after_close", build_ctrl.buildings.size(), building_count_before + 1)
	_assert_eq("01D_positive_control_cell_occupied", build_ctrl.occupancy.has(build_cell), true)
	await _free_ctrl(build_ctrl)

	await _free_ctrl(defer_ctrl)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}


# ============================================================================
# 03-E/F · 花坛/路网图案、接缝、断口、重进画面、路径与桥运输
# ============================================================================

func _run_surfaces_03() -> void:
	var ctrl: Node = _make_ctrl()
	_clear_area_for_surface_test(ctrl)
	ctrl.territory_zones.append({"pos": ctrl._cell_to_world(Vector2i(11, 4)), "radius": 360.0, "bid": -1})
	ctrl._mark_territory_dirty()
	ctrl.resources["wood"] = 200
	ctrl.resources["stone"] = 200
	ctrl.resources["water"] = 200
	var version_before: int = int(ctrl.surface_version)

	# Straight + corner.
	var straight: Dictionary = ctrl.place_surface_line("dirt_road", Vector2i(2, 0), Vector2i(5, 0))
	var corner: Dictionary = ctrl.place_surface_line("dirt_road", Vector2i(5, 1), Vector2i(5, 2))
	_assert_eq("03E_straight_ok", bool(straight.get("ok", false)), true)
	_assert_eq("03E_corner_ok", bool(corner.get("ok", false)), true)
	_assert_eq("03E_straight_cells_4", int(ctrl.surfaces.size()), 6)
	_assert_eq("03E_corner_left", ctrl.surface_at(Vector2i(4, 0)), "dirt_road")
	_assert_eq("03E_corner_right_empty", ctrl.surface_at(Vector2i(6, 0)), "")
	_assert_eq("03E_corner_down", ctrl.surface_at(Vector2i(5, 1)), "dirt_road")
	_assert_eq("03E_corner_up", ctrl.surface_at(Vector2i(5, -1)), "")
	_assert_true("03E_version_advanced", int(ctrl.surface_version) > version_before)

	# Cross. The vertical arms are placed as single cells so the centre is not overlapped twice.
	var cross_h: Dictionary = ctrl.place_surface_line("stone_road", Vector2i(7, 0), Vector2i(9, 0))
	var cross_up: Dictionary = ctrl.place_surface_line("stone_road", Vector2i(8, -1), Vector2i(8, -1))
	var cross_down: Dictionary = ctrl.place_surface_line("stone_road", Vector2i(8, 1), Vector2i(8, 1))
	_assert_eq("03E_cross_h_ok", bool(cross_h.get("ok", false)), true)
	_assert_eq("03E_cross_v_ok", bool(cross_up.get("ok", false)) and bool(cross_down.get("ok", false)), true)
	for nb in [Vector2i(7, 0), Vector2i(9, 0), Vector2i(8, -1), Vector2i(8, 1)]:
		_assert_eq("03E_cross_neighbor_%s" % str(nb), ctrl.surface_at(nb), "stone_road")

	# Chunk-seam: 11 and 12 are in different chunks because CHUNK_SIZE is 12.
	var seam: Dictionary = ctrl.place_surface_line("stone_road", Vector2i(11, 4), Vector2i(13, 4))
	_assert_eq("03E_seam_ok", bool(seam.get("ok", false)), true)
	_assert_eq("03E_seam_chunk_left", ctrl._cell_to_chunk(Vector2i(11, 4)), Vector2i(0, 0))
	_assert_eq("03E_seam_chunk_right", ctrl._cell_to_chunk(Vector2i(12, 4)), Vector2i(1, 0))
	_assert_eq("03E_seam_mid_connected_left", ctrl.surface_at(Vector2i(11, 4)), "stone_road")
	_assert_eq("03E_seam_mid_connected_right", ctrl.surface_at(Vector2i(13, 4)), "stone_road")
	ctrl.place_surface_line("stone_road", Vector2i(12, 3), Vector2i(12, 3))
	ctrl.place_surface_line("stone_road", Vector2i(12, 5), Vector2i(12, 5))
	_assert_eq("03E_seam_cross_up", ctrl.surface_at(Vector2i(12, 3)), "stone_road")
	_assert_eq("03E_seam_cross_down", ctrl.surface_at(Vector2i(12, 5)), "stone_road")

	ctrl.camera.position = ctrl._cell_to_world(Vector2i(8, 0))
	ctrl.camera.zoom = Vector2(1.1, 1.1)
	ctrl.world_renderer.queue_redraw()
	await _capture("03e_patterns_straight_corner_cross.png")
	ctrl.camera.position = ctrl._cell_to_world(Vector2i(12, 4))
	ctrl.world_renderer.queue_redraw()
	await _capture("03e_seam.png")

	# Remove the cross centre -> gap must show on all four arms; version advances.
	var surface_count_before_gap: int = ctrl.surfaces.size()
	var version_before_gap: int = int(ctrl.surface_version)
	var rm: Dictionary = ctrl.remove_surface_at(Vector2i(8, 0), true)
	_assert_eq("03E_remove_center_ok", bool(rm.get("ok", false)), true)
	_assert_eq("03E_remove_center_gone", ctrl.surface_at(Vector2i(8, 0)), "")
	_assert_eq("03E_remove_center_count", int(ctrl.surfaces.size()), surface_count_before_gap - 1)
	_assert_true("03E_remove_version_advanced", int(ctrl.surface_version) > version_before_gap)
	_assert_eq("03E_gap_left_arm", ctrl.surface_at(Vector2i(7, 0)), "stone_road")
	_assert_eq("03E_gap_right_arm", ctrl.surface_at(Vector2i(9, 0)), "stone_road")
	_assert_eq("03E_gap_up_arm", ctrl.surface_at(Vector2i(8, -1)), "stone_road")
	_assert_eq("03E_gap_down_arm", ctrl.surface_at(Vector2i(8, 1)), "stone_road")
	# The four arms no longer have a centre neighbour; this is exactly what _draw_road_cell reads.
	_assert_eq("03E_gap_left_no_right", ctrl.surface_at(Vector2i(8, 0)), "")
	_assert_eq("03E_gap_up_no_down", ctrl.surface_at(Vector2i(8, 0)), "")

	var nodes_before_pan: int = ctrl.world_renderer.get_child_count()
	var surfaces_before_pan: int = ctrl.surfaces.size()
	ctrl.camera.position = Vector2(9000, 9000)
	ctrl.world_renderer.queue_redraw()
	await get_tree().process_frame
	ctrl.camera.position = ctrl._cell_to_world(Vector2i(8, 0))
	ctrl.world_renderer.queue_redraw()
	await get_tree().process_frame
	await _capture("03e_after_remove_and_pan.png")
	_assert_eq("03E_pan_keeps_surface_count", int(ctrl.surfaces.size()), surfaces_before_pan)
	_assert_eq("03E_pan_keeps_renderer_children", ctrl.world_renderer.get_child_count(), nodes_before_pan)
	_assert_eq("03E_pan_no_duplicate_keys", int(ctrl.surfaces.size()), ctrl.surfaces.keys().size())
	await _free_ctrl(ctrl)

	await _run_surface_routing_03f()


func _run_surface_routing_03f() -> void:
	var ctrl: Node = _make_ctrl()
	_clear_area_for_surface_test(ctrl)
	for ry in range(-24, 36):
		_set_cell_terrain(ctrl, Vector2i(4, ry), 1)
		_set_cell_terrain(ctrl, Vector2i(5, ry), 1)
	ctrl.world_renderer._terrain_chunk_cache.clear()
	ctrl.territory_zones.append({"pos": ctrl._cell_to_world(Vector2i(5, 0)), "radius": 420.0, "bid": -1})
	ctrl.territory_zones.append({"pos": ctrl._cell_to_world(Vector2i(-7, -8)), "radius": 420.0, "bid": -1})
	ctrl._mark_territory_dirty()
	ctrl.resources["wood"] = 100
	ctrl.resources["stone"] = 100
	ctrl.resources["water"] = 100

	_assert_eq("03F_closed_river_unreachable", HaulRoute.find_route(ctrl, Vector2i(2, 0), Vector2i(7, 0)).is_empty(), true)

	# Path order: 10-step plain line, then the same 10-step stone road.
	var route_plain: Array[Vector2i] = HaulRoute.find_route(ctrl, Vector2i(-12, -8), Vector2i(-2, -8))
	_assert_eq("03F_plain_route_len_11", route_plain.size(), 11)
	var plain_sig: Array[String] = []
	for cell in route_plain:
		plain_sig.append("%d,%d" % [cell.x, cell.y])
	_assert_true("03F_plain_route_ordered", plain_sig[0] == "-12,-8" and plain_sig[10] == "-2,-8", str(plain_sig))

	var v_time: Node2D = ctrl.villagers[1]
	v_time.position = ctrl._cell_to_world(Vector2i(-12, -8))
	v_time.state = v_time.State.HAULING
	v_time.target_pos = ctrl._cell_to_world(Vector2i(-2, -8))
	v_time.carry_type = "wood"
	v_time.carry_amount = 2
	v_time._clear_route_cache()
	var plain_sec: float = 0.0
	var dt_step: float = 0.05
	while v_time.state == v_time.State.HAULING and plain_sec < 20.0:
		v_time._tick_ai(dt_step)
		plain_sec += dt_step

	var stone_res: Dictionary = ctrl.place_surface_line("stone_road", Vector2i(-12, -8), Vector2i(-2, -8))
	_assert_eq("03F_stone_road_ok", bool(stone_res.get("ok", false)), true)
	var route_stone: Array[Vector2i] = HaulRoute.find_route(ctrl, Vector2i(-12, -8), Vector2i(-2, -8))
	_assert_eq("03F_stone_route_len_11", route_stone.size(), 11)
	var stone_sig: Array[String] = []
	for cell in route_stone:
		stone_sig.append("%d,%d" % [cell.x, cell.y])
	_assert_eq("03F_route_cell_order_same", stone_sig, plain_sig)

	v_time.position = ctrl._cell_to_world(Vector2i(-12, -8))
	v_time.state = v_time.State.HAULING
	v_time.target_pos = ctrl._cell_to_world(Vector2i(-2, -8))
	v_time.carry_type = "wood"
	v_time.carry_amount = 2
	v_time._clear_route_cache()
	var stone_sec: float = 0.0
	while v_time.state == v_time.State.HAULING and stone_sec < 20.0:
		v_time._tick_ai(dt_step)
		stone_sec += dt_step
	var ratio: float = stone_sec / maxf(0.01, plain_sec)
	_assert_true("03F_stone_route_about_74pct", ratio >= 0.69 and ratio <= 0.79, "plain=%.2fs stone=%.2fs ratio=%.3f" % [plain_sec, stone_sec, ratio])

	# Bridge cross, cargo hold on removal, one delivery after rebuild, bridge count survives 2 reloads.
	var bridge_res: Dictionary = ctrl.place_surface_line("bridge", Vector2i(3, 0), Vector2i(6, 0))
	_assert_eq("03F_bridge_ok", bool(bridge_res.get("ok", false)), true)
	var route_bridge: Array[Vector2i] = HaulRoute.find_route(ctrl, Vector2i(2, 0), Vector2i(7, 0))
	_assert_true("03F_bridge_route_found", not route_bridge.is_empty(), "len=%d" % route_bridge.size())
	_assert_true("03F_bridge_route_crosses_water", route_bridge.has(Vector2i(4, 0)) and route_bridge.has(Vector2i(5, 0)))
	_assert_eq("03F_spawn_on_bridge_blocked", ctrl._spawn_resource_node("berry", Vector2i(4, 0), 20), -1)

	var v_br: Node2D = ctrl.villagers[0]
	var food_before: int = int(ctrl.resources["food"])
	v_br.position = ctrl._cell_to_world(Vector2i(7, 0))
	v_br.state = v_br.State.HAULING
	v_br.target_pos = ctrl._cell_to_world(Vector2i(0, 0))
	v_br.carry_type = "food"
	v_br.carry_amount = 4
	v_br._clear_route_cache()
	for _step in range(30):
		v_br._tick_ai(0.05)
	ctrl.camera.position = ctrl._cell_to_world(Vector2i(4, 0))
	ctrl.camera.zoom = Vector2(1.0, 1.0)
	ctrl.world_renderer.queue_redraw()
	await _capture("03f_villager_on_bridge.png")
	v_br.position = ctrl._cell_to_world(Vector2i(7, 0))
	ctrl.remove_surface_at(Vector2i(4, 0), true)
	v_br._tick_ai(0.05)
	var searches_at_wait: int = v_br.route_search_count
	for _w in range(10):
		v_br._tick_ai(0.05)
	_assert_eq("03F_no_research_while_waiting", v_br.route_search_count, searches_at_wait)
	_assert_eq("03F_cargo_kept_while_blocked", v_br.carry_amount, 4)
	_assert_eq("03F_no_early_delivery", int(ctrl.resources["food"]), food_before)
	ctrl.place_surface_line("bridge", Vector2i(3, 0), Vector2i(6, 0))
	for _f in range(260):
		if v_br.state != v_br.State.HAULING:
			break
		v_br._tick_ai(0.05)
	_assert_eq("03F_delivery_once_after_rebuild", int(ctrl.resources["food"]), food_before + 4)
	_assert_eq("03F_cargo_cleared", v_br.carry_amount, 0)

	var bridge_count: int = ctrl.bridges.size()
	var save1: Dictionary = ctrl._build_save_dict()
	await _free_ctrl(ctrl)
	var c1: Node = _make_ctrl(save1)
	_assert_eq("03F_reload1_bridge_count", c1.bridges.size(), bridge_count)
	var save2: Dictionary = c1._build_save_dict()
	await _free_ctrl(c1)
	var c2: Node = _make_ctrl(save2)
	_assert_eq("03F_reload2_bridge_count", c2.bridges.size(), bridge_count)
	await _free_ctrl(c2)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}


# ============================================================================
# 05-A/D · 首村固定坐标与古井/矿洞后续入口
# ============================================================================

func _run_landmarks_05() -> void:
	var ctrl: Node = _make_ctrl()
	var order_fwd: Array[Vector2i] = []
	for cy in range(-2, 3):
		for cx in range(-2, 3):
			if cx == 0 and cy == 0:
				continue
			order_fwd.append(Vector2i(cx, cy))
	var order_rev: Array[Vector2i] = order_fwd.duplicate()
	order_rev.reverse()
	var fv_fwd: Dictionary = _generate_chunks_in_order(ctrl, 202612, order_fwd)
	var fv_rev: Dictionary = _generate_chunks_in_order(ctrl, 202612, order_rev)
	_assert_eq("05A_fwd_rev_first_village_same", fv_fwd, fv_rev)
	_assert_true("05A_fwd_first_village_nonempty", not fv_fwd.is_empty(), str(fv_fwd))
	await _free_ctrl(ctrl)

	for seed_test in [10101, 202612, 778899]:
		var c_seed: Node = _make_ctrl()
		c_seed._init_noise(seed_test)
		c_seed._reset_landmarks_state()
		c_seed.chunks.clear()
		c_seed.resource_nodes.clear()
		c_seed.chunk_resource_ids.clear()
		c_seed.occupancy.clear()
		c_seed._ensure_chunks_around(c_seed.get_town_center_pos(), 2, 30)
		c_seed._spawn_starter_clusters()
		c_seed._ensure_first_village_if_needed()
		var fv: Dictionary = c_seed.first_village_info
		var fcell := Vector2i(int(fv.get("cx", 0)), int(fv.get("cy", 0)))
		var fdist: float = Vector2(float(fcell.x), float(fcell.y)).length()
		print("FIRST_VILLAGE | seed=%d | id=%s | cell=(%d,%d) | dist=%.2f" % [seed_test, str(fv.get("id", "")), fcell.x, fcell.y, fdist])
		_assert_true("05A_first_village_distance_%d" % seed_test, fdist >= 9.0 and fdist <= 18.0, "dist=%.2f" % fdist)
		var cands: Array[Vector2i] = Landmarks.get_first_village_candidate_cells(seed_test)
		_assert_true("05A_first_village_candidate_%d" % seed_test, cands.has(fcell), "id=%s" % str(fv.get("id", "")))
		_assert_eq("05A_first_village_id_matches_cell_%d" % seed_test, str(fv.get("id", "")), Landmarks.make_landmark_id(c_seed._cell_to_chunk(fcell), fcell))
		await _free_ctrl(c_seed)

	var ctrl_d: Node = _make_ctrl()
	ctrl_d.resources["water"] = ctrl_d.resource_cap
	ctrl_d.resources["gold"] = 50
	ctrl_d.resources["blueprint"] = 0
	ctrl_d.resources["ration"] = 20
	var wells: Array[Vector2i] = []
	var mine_cell := Vector2i(999, 999)
	for gy in range(-7, 8):
		for gx in range(-7, 8):
			var c := Vector2i(gx, gy)
			if not ctrl_d.is_cell_unlocked(c) or not ctrl_d._is_landmark_cell_legal(c):
				continue
			if wells.size() < 2:
				wells.append(c)
			elif mine_cell.x == 999:
				mine_cell = c
			if wells.size() >= 2 and mine_cell.x != 999:
				break
		if wells.size() >= 2 and mine_cell.x != 999:
			break
	_assert_true("05D_found_two_wells_and_mine", wells.size() == 2 and mine_cell.x != 999, "wells=%s mine=%s" % [str(wells), str(mine_cell)])
	var well1_id: String = Landmarks.make_landmark_id(ctrl_d._cell_to_chunk(wells[0]), wells[0])
	var well2_id: String = Landmarks.make_landmark_id(ctrl_d._cell_to_chunk(wells[1]), wells[1])
	var mine_id: String = Landmarks.make_landmark_id(ctrl_d._cell_to_chunk(mine_cell), mine_cell)
	ctrl_d._register_landmark({"id": well1_id, "type": "ancient_well", "cell": wells[0], "discovered": true})
	ctrl_d._register_landmark({"id": well2_id, "type": "ancient_well", "cell": wells[1], "discovered": true})
	ctrl_d._register_landmark({"id": mine_id, "type": "mine_shaft", "cell": mine_cell, "discovered": true})

	# Full warehouse: water stays pending; blueprint path is refused after water was chosen.
	var well_draw: Dictionary = ctrl_d.resolve_landmark_action(well1_id, "draw_water")
	_assert_eq("05D_well_draw_ok", bool(well_draw.get("ok", false)), true)
	_assert_eq("05D_well_pending_water_8", int((ctrl_d.get_landmark_info(well1_id)["pending_rewards"] as Dictionary).get("water", 0)), 8)
	_assert_eq("05D_well_bag_rope_1", int((ctrl_d.collection_state.get("bag", {}) as Dictionary).get("rope", 0)), 1)
	_assert_eq("05D_well_other_choice_refused", bool(ctrl_d.resolve_landmark_action(well1_id, "offer_gold").get("ok", true)), false)
	ctrl_d.resources["water"] = maxi(0, int(ctrl_d.resource_cap) - 10)
	var claimed_water: Dictionary = ctrl_d.claim_landmark_rewards(well1_id)
	_assert_eq("05D_well_claim_water_8", int(claimed_water.get("water", 0)), 8)
	_assert_eq("05D_well_claim_clears_pending", (ctrl_d.get_landmark_info(well1_id)["pending_rewards"] as Dictionary).is_empty(), true)

	var gold_before: int = int(ctrl_d.resources["gold"])
	var bp_before: int = int(ctrl_d.resources["blueprint"])
	_assert_eq("05D_well2_gold_ok", bool(ctrl_d.resolve_landmark_action(well2_id, "offer_gold").get("ok", false)), true)
	_assert_eq("05D_well2_blueprint_plus_1", int(ctrl_d.resources["blueprint"]), bp_before + 1)
	_assert_eq("05D_well2_gold_minus_2", int(ctrl_d.resources["gold"]), gold_before - 2)
	_assert_eq("05D_well2_water_refused", bool(ctrl_d.resolve_landmark_action(well2_id, "draw_water").get("ok", true)), false)

	# 14 gate: not surveyed -> can_start false; the modal shows only a disabled cave button.
	_assert_eq("05D_mine_unsurveyed_cave_blocked", bool(ctrl_d.can_start_cave_run(mine_id).get("ok", true)), false)
	ctrl_d.landmark_modal.open(mine_id)
	await get_tree().process_frame
	var cave_btn_before: Button = _find_button(ctrl_d.landmark_modal.modal_root, "下洞", true)
	_assert_true("05D_unsurveyed_cave_control_disabled", cave_btn_before == null or cave_btn_before.disabled, "button=%s" % ("" if cave_btn_before == null else cave_btn_before.text))
	ctrl_d.landmark_modal.close()

	var ore_before: int = int(ctrl_d.resources["ore"])
	var survey: Dictionary = ctrl_d.resolve_landmark_action(mine_id, "survey")
	_assert_eq("05D_mine_survey_ok", bool(survey.get("ok", false)), true)
	_assert_eq("05D_mine_ore_plus_3", int(ctrl_d.resources["ore"]), ore_before + 3)
	_assert_eq("05D_mine_surveyed_flag", bool(ctrl_d.get_landmark_info(mine_id)["surveyed"]), true)
	_assert_eq("05D_mine_bag_lamp_1", int((ctrl_d.collection_state.get("bag", {}) as Dictionary).get("lamp", 0)), 1)
	ctrl_d.resources["ration"] = 20
	ctrl_d.resources["water"] = 20
	_assert_eq("05D_mine_surveyed_cave_opens", bool(ctrl_d.can_start_cave_run(mine_id).get("ok", false)), true)
	ctrl_d.landmark_modal.open(mine_id)
	await get_tree().process_frame
	_assert_true("05D_mine_reopen_survey_record", ctrl_d.landmark_modal.status_lbl.text.contains("勘查记录"), ctrl_d.landmark_modal.status_lbl.text)
	var cave_btn_after: Button = _find_button(ctrl_d.landmark_modal.modal_root, "下洞", true)
	_assert_true("05D_surveyed_cave_button_visible", cave_btn_after != null and not cave_btn_after.disabled)
	ctrl_d.landmark_modal.close()
	var ro: Dictionary = ctrl_d.get_landmark_info(mine_id)
	ro["surveyed"] = false
	_assert_eq("05D_readonly_query_copy", bool(ctrl_d.get_landmark_info(mine_id)["surveyed"]), true)
	await _free_ctrl(ctrl_d)


# ============================================================================
# 06-D · 全年筹备/跳过账目、节日来源键、不占普通信名额
# ============================================================================

func _run_festival_year(prepare_all: bool) -> Dictionary:
	var ctrl: Node = _make_ctrl()
	ctrl.morale = 80.0
	ctrl.resources["food"] = 100
	ctrl.resources["water"] = 100
	ctrl.resources["ration"] = 100
	ctrl.resources["clothes"] = 100
	ctrl.resources["gold"] = 50
	ctrl.resources["blueprint"] = 1
	var morale_gain: float = 0.0
	var gold_gain: int = 0
	var bp_gain: int = 0
	var fest_pending_delta: int = 0
	var celebration_days: Array[int] = []
	for _step in range(20):
		if prepare_all and int(ctrl.day_in_season) <= Festivals.PREP_LAST_DAY and not bool(ctrl.festival_state.get("prepared", false)):
			ctrl.prepare_current_festival()
		var m_before: float = ctrl.morale
		var g_before: int = int(ctrl.resources["gold"])
		var b_before: int = int(ctrl.resources["blueprint"])
		var p_before: int = _count_regular_pending(ctrl)
		_advance_real_day(ctrl)
		if int(ctrl.day_in_season) == Festivals.CELEBRATION_DAY:
			celebration_days.append(int(ctrl.total_days_survived))
			morale_gain += ctrl.morale - m_before
			gold_gain += int(ctrl.resources["gold"]) - g_before
			bp_gain += int(ctrl.resources["blueprint"]) - b_before
			fest_pending_delta += _count_regular_pending(ctrl) - p_before
	var fest_sources: Array[String] = []
	for h in ctrl.event_state.get("history", []):
		if h is Dictionary and str(h.get("source_key", "")).begins_with("festival:"):
			fest_sources.append(str(h["source_key"]))
	fest_sources.sort()
	var out := {
		"morale_gain": morale_gain,
		"gold_gain": gold_gain,
		"bp_gain": bp_gain,
		"celebration_days": celebration_days,
		"fest_sources": fest_sources,
		"fest_pending_delta": fest_pending_delta,
		"year": int(ctrl.year),
		"season": int(ctrl.season_index),
		"day": int(ctrl.day_in_season),
		"pending_regular": _count_regular_pending(ctrl),
	}
	await _free_ctrl(ctrl)
	return out


func _count_regular_pending(ctrl: Node) -> int:
	var cnt: int = 0
	for p in ctrl.event_state.get("pending", []):
		if p is Dictionary and not bool((p as Dictionary).get("is_followup", false)) and not str((p as Dictionary).get("event_id", "")).begins_with("family_"):
			cnt += 1
	return cnt


func _run_festivals_06() -> void:
	var prep: Dictionary = await _run_festival_year(true)
	var skip: Dictionary = await _run_festival_year(false)
	print("FESTIVAL_LEDGER | prep=%s | skip=%s" % [JSON.stringify(prep), JSON.stringify(skip)])
	_assert_eq("06D_prep_celebration_days", prep["celebration_days"], [3, 8, 13, 18])
	_assert_eq("06D_skip_celebration_days", skip["celebration_days"], [3, 8, 13, 18])
	_assert_eq("06D_prep_morale_plus_8", is_equal_approx(float(prep["morale_gain"]), 8.0), true)
	_assert_eq("06D_prep_gold_plus_8", int(prep["gold_gain"]), 8)
	_assert_eq("06D_prep_bp_plus_1", int(prep["bp_gain"]), 1)
	_assert_eq("06D_skip_morale_0", is_equal_approx(float(skip["morale_gain"]), 0.0), true)
	_assert_eq("06D_skip_gold_0", int(skip["gold_gain"]), 0)
	_assert_eq("06D_skip_bp_0", int(skip["bp_gain"]), 0)
	_assert_eq("06D_year2_spring_day1", [int(prep["year"]), int(prep["season"]), int(prep["day"])], [2, 0, 1])
	_assert_eq("06D_festival_history_4", (prep["fest_sources"] as Array).size(), 4)
	_assert_eq("06D_festival_source_keys", prep["fest_sources"], ["festival:Y1:S0", "festival:Y1:S1", "festival:Y1:S2", "festival:Y1:S3"])
	_assert_eq("06D_prep_festival_pending_delta_0", int(prep["fest_pending_delta"]), 0)
	_assert_eq("06D_skip_festival_pending_delta_0", int(skip["fest_pending_delta"]), 0)

	# A festival must still settle with the ordinary inbox full. It is history, not a pending letter.
	var ctrl: Node = _make_ctrl()
	ctrl.year = 1
	ctrl.season_index = 1
	ctrl.day_in_season = 1
	ctrl.total_days_survived = 6
	ctrl.resources["water"] = 6
	ctrl._sync_festival_season_state()
	for i in range(3):
		ctrl.enqueue_event("audit_fest_slot_%d" % i, "antique_dealer", {})
	_assert_eq("06D_slot_pre_pending_3", _count_regular_pending(ctrl), 3)
	_assert_eq("06D_slot_prepare_ok", bool(ctrl.prepare_current_festival().get("ok", false)), true)
	var gold_before: int = int(ctrl.resources["gold"])
	ctrl.day_in_season = 3
	ctrl.total_days_survived = 7
	_assert_eq("06D_slot_settle_true", bool(ctrl._settle_daily_festival()), true)
	_assert_eq("06D_slot_pending_still_3", _count_regular_pending(ctrl), 3)
	_assert_eq("06D_slot_gold_plus_8", int(ctrl.resources["gold"]), gold_before + 8)
	var has_src: bool = false
	for h in ctrl.event_state.get("history", []):
		if h is Dictionary and str(h.get("source_key", "")) == "festival:Y1:S1":
			has_src = true
	_assert_eq("06D_slot_festival_source", has_src, true)
	await _free_ctrl(ctrl)


# ============================================================================
# 12-D · 40 天完整候选表、第 17 天存读续跑、普通信间距
# ============================================================================

func _set_calendar_for_day(ctrl: Node, day_num: int) -> void:
	ctrl.total_days_survived = day_num
	ctrl.year = ((day_num - 1) / 20) + 1
	ctrl.season_index = ((day_num - 1) / 5) % 4
	ctrl.day_in_season = ((day_num - 1) % 5) + 1


func _director_inputs(day_num: int) -> Dictionary:
	var food: int = 40
	var ration: int = 12
	var gold: int = 100
	var lost: int = 1 if day_num >= 22 else 0
	if day_num >= 6 and day_num <= 12:
		food = 2
		ration = 1
		gold = 10
	if day_num == 22:
		lost = 1
	return {"food": food, "ration": ration, "gold": gold, "lost": lost, "festival": day_num % 5 == 3, "backlog": day_num == 14 or day_num == 29}


func _director_preview(ctrl: Node, day_num: int) -> Dictionary:
	var snap: Dictionary = ctrl._build_director_snapshot(day_num, false)
	var state_copy: Dictionary = JSON.parse_string(JSON.stringify(ctrl.director_state)) as Dictionary
	var res: Dictionary = EventDirector.evaluate_daily(state_copy, snap)
	var score: float = EventDirector.compute_food_score(int(snap["wheat"]), int(snap["bread"]), int(snap["pop"]))
	var built: Dictionary = EventDirector.build_candidates(score, int(snap["gold"]), int(res.get("recent_2d_losses", 0)))
	var raw_parts: Array[String] = []
	for c in (built.get("candidates", []) as Array):
		raw_parts.append("%s:%d" % [str((c as Dictionary)["id"]), int((c as Dictionary)["weight"])])
	var elig_parts: Array[String] = []
	for c in (res.get("candidates", []) as Array):
		elig_parts.append("%s:%d" % [str((c as Dictionary)["id"]), int((c as Dictionary)["weight"])])
	return {
		"snap": snap,
		"score": score,
		"preview": res,
		"raw": ",".join(raw_parts),
		"eligible": ",".join(elig_parts),
		"built": built,
	}


func _actual_daily_event(ctrl: Node, day_num: int) -> String:
	for p in ctrl.event_state.get("pending", []):
		if p is Dictionary and str((p as Dictionary).get("source_key", "")).begins_with("daily:%d:" % day_num):
			return str((p as Dictionary).get("event_id", ""))
	return ""


func _director_reason_for_day(ctrl: Node, day_num: int) -> String:
	var reasons: Array = ctrl.director_state.get("reasons", [])
	for i in range(reasons.size() - 1, -1, -1):
		var r: Variant = reasons[i]
		if r is Dictionary and int((r as Dictionary).get("day", -1)) == day_num:
			return str((r as Dictionary).get("reason", ""))
	return ""


func _run_director_days(ctrl: Node, start_day: int, end_day: int, lines: Array[String], actual_days: Array[int], actual_ids: Array[String]) -> Dictionary:
	var last_save: Dictionary = {}
	for d in range(start_day, end_day + 1):
		_set_calendar_for_day(ctrl, d)
		_resolve_all_pending(ctrl)
		var inp: Dictionary = _director_inputs(d)
		ctrl.resources["food"] = int(inp["food"])
		ctrl.resources["ration"] = int(inp["ration"])
		ctrl.resources["gold"] = int(inp["gold"])
		ctrl.villagers_lost = int(inp["lost"])
		if bool(inp["backlog"]):
			ctrl.enqueue_event("audit_director_backlog_%d" % d, "antique_dealer", {})
		var pre: Dictionary = _director_preview(ctrl, d)
		var snap: Dictionary = pre["snap"]
		var preview: Dictionary = pre["preview"]
		ctrl._on_new_day_settled()
		var actual: String = _actual_daily_event(ctrl, d)
		var actual_reason: String = _director_reason_for_day(ctrl, d)
		var preview_id: String = str(preview.get("selected_id", ""))
		if d == 2:
			preview_id = "fixed"
			actual_reason = "第 2 天固定来信"
		_assert_eq("12D_preview_matches_actual_d%d" % d, preview_id, "fixed" if d == 2 else actual)
		if d == 2:
			_assert_eq("12D_day2_fixed_travelers", actual, "travelers")
		if bool(inp["festival"]) or bool(inp["backlog"]):
			_assert_eq("12D_no_new_letter_festival_or_backlog_d%d" % d, actual, "")
		if not actual.is_empty():
			actual_days.append(d)
			actual_ids.append(actual)
		var cands: String = str(pre["eligible"])
		if cands.is_empty():
			cands = "-"
		var line: String = "DIRECTOR | day=%d | food=%d | bread=%d | pop=%d | gold=%d | loss2=%d | fest=%s | backlog=%s | raw=%s | eligible=%s | roll=%d/%d | preview=%s | actual=%s | reason=%s" % [
			d, int(snap["wheat"]), int(snap["bread"]), int(snap["pop"]), int(snap["gold"]),
			int(preview.get("recent_2d_losses", 0)), str(bool(inp["festival"])), str(bool(inp["backlog"])),
			str(pre["raw"]), cands, int(preview.get("roll", -1)), int(preview.get("total_weight", 0)),
			preview_id, actual, actual_reason,
		]
		lines.append(line)
		if d == 17:
			last_save = ctrl._build_save_dict()
		if bool(inp["backlog"]):
			_resolve_all_pending(ctrl)
	return {"save": last_save}


func _run_director_12() -> void:
	var ctrl: Node = _make_ctrl()
	ctrl.world_seed = 9901
	var cont_lines: Array[String] = []
	var cont_days: Array[int] = []
	var cont_ids: Array[String] = []
	var cont: Dictionary = _run_director_days(ctrl, 2, 40, cont_lines, cont_days, cont_ids)
	var save_d17: Dictionary = cont["save"]
	var save_bytes: int = JSON.stringify(save_d17).to_utf8_buffer().size()
	print("DIRECTOR_SAVE_BYTES | day17=%d" % save_bytes)
	_assert_true("12D_day17_save_present", not save_d17.is_empty(), "bytes=%d" % save_bytes)
	await _free_ctrl(ctrl)

	var split_lines: Array[String] = []
	var split_days: Array[int] = []
	var split_ids: Array[String] = []
	var split_ctrl: Node = _make_ctrl(save_d17)
	_run_director_days(split_ctrl, 18, 40, split_lines, split_days, split_ids)
	await _free_ctrl(split_ctrl)

	var cont_tail: Array[String] = []
	for i in range(cont_lines.size()):
		var line: String = cont_lines[i]
		if line.begins_with("DIRECTOR | day=18 |") or line.begins_with("DIRECTOR | day=19 |") or int(line.split("|")[1].strip_edges().trim_prefix("day=")) >= 18:
			cont_tail.append(line)
	_assert_eq("12D_day18_to_40_exact_match", split_lines, cont_tail)
	_assert_eq("12D_actual_days_match", split_days, _tail_ints(cont_days, 18))

	# Ordinary letters at least 3 day numbers apart, including the fixed day-2 letter.
	var last_day: int = -99
	for i in range(cont_days.size()):
		var d: int = cont_days[i]
		if last_day > 0:
			_assert_true("12D_spacing_ge_3_d%d" % d, d - last_day >= 3, "gap=%d" % (d - last_day))
		last_day = d
	var dist: Dictionary = {}
	for eid in cont_ids:
		dist[eid] = int(dist.get(eid, 0)) + 1
	print("DIRECTOR_DIST | %s" % JSON.stringify(dist))
	_assert_true("12D_has_multiple_event_types", dist.size() >= 2, str(dist))

	# Original raid warning and caravan timers still run through their original entry points.
	var timer_ctrl: Node = _make_ctrl(save_d17)
	timer_ctrl.time_scale = 0.0
	timer_ctrl.enemies.clear()
	timer_ctrl.active_spawn_queue.clear()
	timer_ctrl.raid_warning_timer = 0.0
	timer_ctrl.next_wave_timer = 0.2
	timer_ctrl._tick_events(0.3)
	_assert_true("12D_raid_timer_preserved", timer_ctrl.raid_warning_timer > 0.0, "raid=%.2f" % timer_ctrl.raid_warning_timer)
	var caravan_before: float = float(timer_ctrl.caravan_timer)
	timer_ctrl._tick_caravan(0.5)
	_assert_true("12D_caravan_timer_preserved", float(timer_ctrl.caravan_timer) < caravan_before, "before=%.2f after=%.2f" % [caravan_before, timer_ctrl.caravan_timer])
	if not timer_ctrl.event_state.get("pending", []).is_empty():
		timer_ctrl._open_event_inbox_modal(0)
		await get_tree().process_frame
		await _capture("12d_director_real_inbox.png")
		timer_ctrl.event_inbox_modal.close()
	await _free_ctrl(timer_ctrl)


func _tail_ints(arr: Array[int], from_value: int) -> Array[int]:
	var out: Array[int] = []
	for v in arr:
		if v >= from_value:
			out.append(v)
	return out


# ============================================================================
# 14-E · 行程中切地表、存读地图/人口、真实按钮浅矿原路、实收差、雾中入口
# ============================================================================

func _run_cave_14() -> void:
	var ctrl: Node = _make_ctrl()
	ctrl.total_days_survived = 5
	var bcn1: int = _spawn_test_mine(ctrl, "audit_mine_e1", Vector2i(14, 0), true)
	_spawn_test_mine(ctrl, "audit_mine_e2", Vector2i(16, 0), true)
	ctrl.resources["ration"] = 30
	ctrl.resources["water"] = 30
	ctrl.resources["ore"] = 0
	ctrl.resources["blueprint"] = 0
	_assert_eq("14E_start_ok", bool(ctrl.start_cave_run("audit_mine_e1").get("ok", false)), true)
	ctrl.open_cave_modal()
	await get_tree().process_frame
	(ctrl.cave_modal.node_btns["shallow_mine"] as Button).pressed.emit()
	await get_tree().process_frame
	(ctrl.cave_modal.node_btns["crystal_chamber"] as Button).pressed.emit()
	await get_tree().process_frame
	var run_before: Dictionary = (ctrl.cave_state.get("active_run", {}) as Dictionary).duplicate(true)
	_assert_eq("14E_before_save_oil_4", int(run_before["oil"]), 4)
	_assert_eq("14E_before_save_ore_3", int((run_before.get("bag_resources", {}) as Dictionary).get("ore", 0)), 3)
	_assert_eq("14E_before_save_cluster_1", int((run_before.get("bag_collectibles", {}) as Dictionary).get("cluster", 0)), 1)
	var villagers_before: int = ctrl.villagers.size()
	var landmark_ids_before: Array[String] = _landmark_ids(ctrl)
	var mid_save: Dictionary = ctrl._build_save_dict()
	await _free_ctrl(ctrl)

	var r1: Node = _make_ctrl(mid_save)
	_assert_eq("14E_reload_same_villagers", r1.villagers.size(), villagers_before)
	_assert_eq("14E_reload_same_landmarks", _landmark_ids(r1), landmark_ids_before)
	_assert_eq("14E_reload_same_cave_path", str((r1.cave_state["active_run"] as Dictionary).get("path_log", [])), str(run_before.get("path_log", [])))
	_assert_eq("14E_reload_same_oil", int((r1.cave_state["active_run"] as Dictionary).get("oil", -1)), 4)
	r1.open_cave_modal()
	await get_tree().process_frame
	# Switch to the surface while the run is active: close modal, let the real clock tick, then reopen.
	r1.cave_modal.close()
	var day_before: float = float(r1.day_progress)
	var v0: Node2D = r1.villagers[0]
	var pos_before: Vector2 = v0.position
	r1.time_scale = 1.0
	r1._process(0.4)
	r1.time_scale = 0.0
	var surface_moved: bool = (not is_equal_approx(float(r1.day_progress), day_before)) or (v0.position != pos_before)
	_assert_true("14E_surface_keeps_running", surface_moved, "day=%.4f->%.4f" % [day_before, float(r1.day_progress)])
	r1.open_cave_modal()
	await get_tree().process_frame
	_assert_eq("14E_surface_switch_keeps_oil", int((r1.cave_state["active_run"] as Dictionary).get("oil", -1)), 4)
	var after_surface_save: Dictionary = r1._build_save_dict()
	var surface_villagers: int = r1.villagers.size()
	var surface_landmarks: Array[String] = _landmark_ids(r1)
	await _free_ctrl(r1)
	var r2: Node = _make_ctrl(after_surface_save)
	_assert_eq("14E_surface_save_villagers", r2.villagers.size(), surface_villagers)
	_assert_eq("14E_surface_save_landmarks", _landmark_ids(r2), surface_landmarks)
	_assert_eq("14E_surface_save_oil", int((r2.cave_state["active_run"] as Dictionary).get("oil", -1)), 4)
	r2.open_cave_modal()
	await get_tree().process_frame
	for step_id in ["shallow_mine", "entrance"]:
		(r2.cave_modal.node_btns[step_id] as Button).pressed.emit()
		await get_tree().process_frame
	var pc: Dictionary = r2.cave_state.get("pending_claim", {})
	_assert_eq("14E_safe_return", str(pc.get("exit_mode", "")), "safe_return")
	_assert_eq("14E_pending_ore_3", int((pc.get("resources", {}) as Dictionary).get("ore", 0)), 3)
	_assert_eq("14E_pending_cluster_1", int((pc.get("collectibles", {}) as Dictionary).get("cluster", 0)), 1)
	var ore_before_claim: int = int(r2.resources["ore"])
	var bag_before_claim: int = int((r2.collection_state.get("bag", {}) as Dictionary).get("cluster", 0))
	(r2.cave_modal.claim_btn as Button).pressed.emit()
	await get_tree().process_frame
	_assert_eq("14E_actual_ore_plus_3", int(r2.resources["ore"]), ore_before_claim + 3)
	_assert_eq("14E_actual_cluster_plus_1", int((r2.collection_state.get("bag", {}) as Dictionary).get("cluster", 0)), bag_before_claim + 1)
	_assert_eq("14E_pending_cleared", (r2.cave_state.get("pending_claim", {}) as Dictionary).is_empty(), true)
	_assert_eq("14E_claim_reload_same_villagers", r2.villagers.size(), surface_villagers)
	_assert_eq("14E_claim_reload_same_landmarks", _landmark_ids(r2), surface_landmarks)
	r2.cave_modal.close()

	# Fogged entrance: the HUD resume button stays visible, and expedition is independent.
	r2.total_days_survived = 6
	_assert_eq("14E_second_run_ok", bool(r2.start_cave_run("audit_mine_e1").get("ok", false)), true)
	if r2.buildings.has(bcn1):
		r2.damage_building(bcn1, 9999.0)
	r2._refresh_hud()
	_assert_eq("14E_fogged_resume_button", bool(r2.cave_resume_btn.visible), true)
	r2._open_expedition_modal()
	_assert_eq("14E_expedition_independent", bool(r2.expedition_modal.visible), true)
	r2.expedition_modal.visible = false
	r2.open_cave_modal()
	await get_tree().process_frame
	r2._trigger_game_over()
	_assert_eq("14E_gameover_closes_cave", bool(r2.cave_modal.is_open()), false)
	await _free_ctrl(r2)


func _landmark_ids(ctrl: Node) -> Array[String]:
	var ids: Array[String] = []
	for k in ctrl.landmarks_by_id.keys():
		var lm: Dictionary = ctrl.landmarks_by_id[k]
		# Unseen far landmarks are regenerated from the seed, so compare only persisted map state.
		if bool(lm.get("discovered", false)) or not str(lm.get("outcome", "")).is_empty() or bool(lm.get("is_first_village", false)):
			ids.append(str(k))
	ids.sort()
	return ids


# ============================================================================
# 15-E/F · 接回亲属/记忆/送礼，分镇第4天在途 & 第7天满仓双存读与逐货物守恒
# ============================================================================

func _prep_eligible_ctrl(rank_idx: int = 2) -> Node:
	var ctrl: Node = _make_ctrl()
	ctrl.noble_rank_index = rank_idx
	Diplomacy.mark_met(ctrl.diplomacy_state, "ridge", 1, false)
	ctrl.resources["wood"] = 50
	ctrl.resources["stone"] = 30
	ctrl.resources["food"] = 30
	ctrl.resources["water"] = 30
	ctrl.resources["ore"] = 0
	return ctrl


func _run_outpost_15() -> void:
	# 15-E: recall preserves family links, memories, XP, trait/talent and gifts; daily reset touches both rosters.
	var ctrl_e: Node = _prep_eligible_ctrl()
	var r1: int = int(ctrl_e.villagers[0].resident_id)
	var r2: int = int(ctrl_e.villagers[1].resident_id)
	var r3: int = int(ctrl_e.villagers[2].resident_id)
	var r3_name: String = str(ctrl_e.villagers[2].villager_name)
	ctrl_e.villagers[0].job_xp["iron_mine"] = 12
	ctrl_e.villagers[0].gifts_today = 1
	ctrl_e.villagers[0].affinity = 345
	ctrl_e.villagers[1].gifts_today = 2
	ctrl_e.family_state["parents"][str(r1)] = [r3]
	ctrl_e.family_state["children"][str(r3)] = [r1]
	ctrl_e.family_state["names"][str(r3)] = r3_name
	ctrl_e.family_state["names"][str(r1)] = str(ctrl_e.villagers[0].villager_name)
	Households.append_memory(ctrl_e.family_state, r1, 2, "friend", r3, r3_name)
	_assert_eq("15E_found_ok", bool(ctrl_e.found_outpost("青禾庄", "farm_outpost", [r1, r2]).get("ok", false)), true)
	var out_snap_r1: Dictionary = {}
	for ores in ctrl_e.outpost_state["residents"]:
		if int((ores as Dictionary).get("resident_id", 0)) == r1:
			out_snap_r1 = ores
	_assert_eq("15E_out_snapshot_gifts_1", int(out_snap_r1.get("gifts_today", -1)), 1)
	_assert_eq("15E_out_snapshot_affinity_345", int(out_snap_r1.get("affinity", -1)), 345)
	_assert_eq("15E_out_snapshot_xp_12", int((out_snap_r1.get("job_xp", {}) as Dictionary).get("iron_mine", 0)), 12)
	_assert_eq("15E_recall_ok", bool(ctrl_e.recall_villager_from_outpost(r1).get("ok", false)), true)
	var restored: Node2D = ctrl_e.get_villager_by_resident_id(r1)
	_assert_true("15E_restored_villager", restored != null)
	_assert_eq("15E_restored_xp_12", int(restored.job_xp.get("iron_mine", 0)), 12)
	_assert_eq("15E_restored_gifts_1", int(restored.gifts_today), 1)
	_assert_eq("15E_restored_affinity_345", int(restored.affinity), 345)
	_assert_eq("15E_family_parent_kept", ctrl_e.family_state["parents"].get(str(r1), []), [r3])
	_assert_eq("15E_family_child_kept", ctrl_e.family_state["children"].get(str(r3), []), [r1])
	var mems: Array = (ctrl_e.family_state.get("memories", {}) as Dictionary).get(str(r1), [])
	_assert_true("15E_memory_kept", mems.size() >= 1 and str((mems[0] as Dictionary).get("type", "")) == "friend", str(mems))
	ctrl_e.pastoral_modal.open(0, restored)
	await get_tree().process_frame
	_assert_true("15E_pastoral_memory_visible", ctrl_e.pastoral_modal.detail_memories_lbl.text.contains("成为好友"), ctrl_e.pastoral_modal.detail_memories_lbl.text)
	_assert_true("15E_pastoral_family_visible", _has_label_text(ctrl_e.pastoral_modal.detail_family_links_flow, "#%d" % r3), "rid=%d" % r3)
	ctrl_e.pastoral_modal.close()

	var recall_save: Dictionary = ctrl_e._build_save_dict()
	await _free_ctrl(ctrl_e)
	var ctrl_e2: Node = _make_ctrl(recall_save)
	var restored2: Node2D = ctrl_e2.get_villager_by_resident_id(r1)
	_assert_true("15E_reload_restored", restored2 != null)
	_assert_eq("15E_reload_xp_12", int(restored2.job_xp.get("iron_mine", 0)), 12)
	_assert_eq("15E_reload_family", ctrl_e2.family_state["parents"].get(str(r1), []), [r3])
	_assert_eq("15E_reload_memory_type", str((((ctrl_e2.family_state.get("memories", {}) as Dictionary).get(str(r1), []) as Array)[0] as Dictionary).get("type", "")), "friend")
	# Daily reset is symmetric: main restored and outpost resident both go to 0.
	_advance_real_day(ctrl_e2)
	_assert_eq("15E_daily_main_gift_reset", int(restored2.gifts_today), 0)
	var out_gifts_after: int = -1
	for ores in ctrl_e2.outpost_state["residents"]:
		if int((ores as Dictionary).get("resident_id", 0)) == r2:
			out_gifts_after = int((ores as Dictionary).get("gifts_today", -1))
	_assert_eq("15E_daily_outpost_gift_reset", out_gifts_after, 0)
	await _free_ctrl(ctrl_e2)

	await _run_outpost_conservation_15f()


func _shipment_by_id(ctrl: Node, batch_id: int) -> Dictionary:
	for b in ctrl.outpost_state.get("shipments", []):
		if b is Dictionary and int((b as Dictionary).get("id", -1)) == batch_id:
			return (b as Dictionary).duplicate(true)
	return {}


func _outpost_totals(ctrl: Node) -> Dictionary:
	var out: Dictionary = {}
	for item in ["wood", "stone", "food", "water", "ore"]:
		out[item] = int(ctrl.resources.get(item, 0)) + int((ctrl.outpost_state.get("stock", {}) as Dictionary).get(item, 0)) + ShipmentRules.get_total_in_transit(ctrl.outpost_state, item)
	return out


func _daily_outpost_deltas(ctrl: Node, day_num: int) -> Dictionary:
	var ledger: Array = ctrl.outpost_state.get("ledger", [])
	for i in range(ledger.size() - 1, -1, -1):
		var e: Variant = ledger[i]
		if e is Dictionary and int((e as Dictionary).get("day", -1)) == day_num and str((e as Dictionary).get("kind", "")) == "daily":
			var d: Dictionary = (e as Dictionary).get("deltas", {})
			var out: Dictionary = {}
			for k in d.keys():
				out[str(k)] = int(d[k])
			return out
	return {}


func _run_outpost_conservation_15f() -> void:
	var ctrl: Node = _prep_eligible_ctrl()
	ctrl.world_seed = 771223
	for v in ctrl.villagers:
		if is_instance_valid(v):
			v.affinity = 0
	var r1: int = int(ctrl.villagers[0].resident_id)
	var r2: int = int(ctrl.villagers[1].resident_id)
	ctrl.villagers[0].job_xp["iron_mine"] = 7
	_assert_eq("15F_found_ok", bool(ctrl.found_outpost("南岭矿镇", "mine_outpost", [r1, r2]).get("ok", false)), true)
	var max_bytes: int = 0
	var save_d4: Dictionary = {}
	var save_d7: Dictionary = {}
	var batch_main_id: int = -1
	var batch_out_id: int = -1
	var external_in: Dictionary = {"wood": 0, "stone": 0, "food": 0, "water": 0, "ore": 0}
	var external_out: Dictionary = {"wood": 0, "stone": 0, "food": 0, "water": 0, "ore": 0}
	var prev_totals: Dictionary = _outpost_totals(ctrl)
	var d7_checks: Dictionary = {}

	for d in range(2, 11):
		var inp: int = 0
		if d == 5:
			inp = 20
			ctrl.resources["ore"] = int(ctrl.resources["ore"]) + inp
			external_in["ore"] = int(external_in["ore"]) + inp
			var send_out: Dictionary = ctrl.dispatch_outpost_shipment("to_outpost", "ore", 20)
			_assert_eq("15F_day5_send_out_ok", bool(send_out.get("ok", false)), true)
			batch_out_id = int((send_out.get("batch", {}) as Dictionary).get("id", -1))
		if d == 6:
			var cur_ore: int = int((ctrl.outpost_state.get("stock", {}) as Dictionary).get("ore", 0))
			var fill: int = 100 - cur_ore
			ctrl.outpost_state["stock"]["ore"] = 100
			external_in["ore"] = int(external_in["ore"]) + fill
		if d == 8:
			var cur_ore2: int = int((ctrl.outpost_state.get("stock", {}) as Dictionary).get("ore", 0))
			var cut: int = cur_ore2 - 80
			ctrl.outpost_state["stock"]["ore"] = 80
			external_out["ore"] = int(external_out["ore"]) + cut

		_advance_settle_day(ctrl, d)
		var deltas: Dictionary = _daily_outpost_deltas(ctrl, d)
		var cur_totals: Dictionary = _outpost_totals(ctrl)
		for item in ["wood", "stone", "food", "water", "ore"]:
			var expected: int = int(prev_totals[item]) + int(deltas.get(item, 0)) + int(external_in.get(item, 0)) - int(external_out.get(item, 0))
			_assert_eq("15F_conservation_%s_d%d" % [item, d], int(cur_totals[item]), expected)
			external_in[item] = 0
			external_out[item] = 0
		prev_totals = cur_totals
		max_bytes = maxi(max_bytes, JSON.stringify(ctrl._build_save_dict()).to_utf8_buffer().size())

		if d == 3:
			var send_main: Dictionary = ctrl.dispatch_outpost_shipment("to_main", "ore", 4)
			_assert_eq("15F_day3_send_main_ok", bool(send_main.get("ok", false)), true)
			batch_main_id = int((send_main.get("batch", {}) as Dictionary).get("id", -1))
			_assert_eq("15F_day3_outpost_ore_minus_4", int((ctrl.outpost_state.get("stock", {}) as Dictionary).get("ore", 0)), int(cur_totals["ore"]) - int(ctrl.resources["ore"]) - ShipmentRules.get_total_in_transit(ctrl.outpost_state, "ore"))
		if d == 4:
			save_d4 = ctrl._build_save_dict()
			_assert_eq("15F_day4_in_transit_batch", str(_shipment_by_id(ctrl, batch_main_id).get("status", "")), "in_transit")
			var r4a: Node = _make_ctrl(save_d4)
			var r4b: Node = _make_ctrl(save_d4)
			_assert_eq("15F_day4_reload1_batch", int(_shipment_by_id(r4a, batch_main_id).get("qty", -1)), 4)
			_assert_eq("15F_day4_reload2_batch", int(_shipment_by_id(r4b, batch_main_id).get("arrive_day", -1)), int(_shipment_by_id(ctrl, batch_main_id).get("arrive_day", -2)))
			_assert_eq("15F_day4_reload_next_id", int(r4a.outpost_state.get("next_shipment_id", -1)), int(ctrl.outpost_state.get("next_shipment_id", -2)))
			await _free_ctrl(r4a)
			await _free_ctrl(r4b)
		if d == 7:
			save_d7 = ctrl._build_save_dict()
			var b7: Dictionary = _shipment_by_id(ctrl, batch_out_id)
			d7_checks = {"status": str(b7.get("status", "")), "qty": int(b7.get("qty", -1)), "stock": int((ctrl.outpost_state.get("stock", {}) as Dictionary).get("ore", -1)), "arrive": int(b7.get("arrive_day", -1))}
			var r7a: Node = _make_ctrl(save_d7)
			var r7b: Node = _make_ctrl(save_d7)
			for reload_ctrl in [r7a, r7b]:
				var b_r: Dictionary = _shipment_by_id(reload_ctrl, batch_out_id)
				_assert_eq("15F_day7_reload_status", str(b_r.get("status", "")), "waiting_unload")
				_assert_eq("15F_day7_reload_qty", int(b_r.get("qty", -1)), 20)
				_assert_eq("15F_day7_reload_stock", int((reload_ctrl.outpost_state.get("stock", {}) as Dictionary).get("ore", -1)), 100)
			await _free_ctrl(r7a)
			await _free_ctrl(r7b)
		# Keep the original delivery trace comparable after either reload point.
		if not save_d4.is_empty() and d == 4:
			pass

	_assert_eq("15F_day7_was_waiting", str(d7_checks.get("status", "")), "waiting_unload")
	_assert_eq("15F_day7_full_100", int(d7_checks.get("stock", -1)), 100)
	var b_after: Dictionary = _shipment_by_id(ctrl, batch_out_id)
	_assert_eq("15F_day8_waiting_cleared", b_after.is_empty(), true)
	_assert_eq("15F_day8_outpost_ore_100", int((ctrl.outpost_state.get("stock", {}) as Dictionary).get("ore", -1)), 100)
	_assert_eq("15F_11_days_no_duplicate_batch", int(ctrl.outpost_state.get("shipments", [] ).size()), 0)
	_assert_eq("15F_day10_recall_ok", bool(ctrl.recall_villager_from_outpost(r1).get("ok", false)), true)
	var restored: Node2D = ctrl.get_villager_by_resident_id(r1)
	_assert_eq("15F_recall_xp_7", int(restored.job_xp.get("iron_mine", 0)), 7)
	print("OUTPOST_15F | max_save_bytes=%d | day4_saved=%s | day7_saved=%s" % [max_bytes, str(not save_d4.is_empty()), str(not save_d7.is_empty())])
	_assert_true("15F_save_bytes_reasonable", max_bytes < 200000, "bytes=%d" % max_bytes)
	await _free_ctrl(ctrl)


# ============================================================================
# 16 · 围死目标/紧贴起步/可通行目标 + 扑灭后修缮
# ============================================================================

func _run_resident_paths_and_repair_16() -> void:
	await _run_haul_goal_edges_16()
	await _run_repair_after_extinguish_16()


func _run_haul_goal_edges_16() -> void:
	var ctrl: Node = _make_ctrl()
	_clear_area_for_surface_test(ctrl)
	var start := Vector2i(10, 6)

	# Enclosed goal: all four neighbours are occupied, so no step can enter it.
	var enclosed_goal := Vector2i(6, 6)
	ctrl.occupancy[enclosed_goal] = 900
	for nb in [Vector2i(7, 6), Vector2i(5, 6), Vector2i(6, 5), Vector2i(6, 7)]:
		ctrl.occupancy[nb] = 901
	var enclosed: Array = HaulRoute.find_route(ctrl, start, enclosed_goal)
	_assert_eq("16A_enclosed_goal_empty", enclosed.is_empty(), true)

	# Start touching the goal: it may step in from an occupied start cell, as before.
	var adjacent_start := Vector2i(7, 6)
	var adjacent: Array = HaulRoute.find_route(ctrl, adjacent_start, enclosed_goal)
	var adjacent_ok: bool = adjacent.size() == 2 and adjacent[0] == adjacent_start and adjacent[1] == enclosed_goal
	_assert_true("16A_adjacent_start_two_cells", adjacent_ok, str(adjacent))

	# Occupied goal with one free neighbour (a warehouse/campfire-like cell) stays reachable.
	var open_goal := Vector2i(6, 10)
	ctrl.occupancy[open_goal] = 910
	for nb in [Vector2i(5, 10), Vector2i(6, 9), Vector2i(6, 11)]:
		ctrl.occupancy[nb] = 911
	var open_route: Array = HaulRoute.find_route(ctrl, start, open_goal)
	var open_ok: bool = not open_route.is_empty() and open_route[0] == start and open_route[-1] == open_goal
	_assert_true("16A_open_goal_route", open_ok, "len=%d" % open_route.size())

	# Plain passable goal: the new precheck must not reject a normal route.
	var free_goal := Vector2i(8, 2)
	var free_route: Array = HaulRoute.find_route(ctrl, start, free_goal)
	var free_ok: bool = not free_route.is_empty() and free_route[0] == start and free_route[-1] == free_goal
	_assert_true("16A_passable_goal_route", free_ok, "len=%d" % free_route.size())
	await _free_ctrl(ctrl)


func _run_repair_after_extinguish_16() -> void:
	var ctrl: Node = _make_ctrl()
	ctrl.morale = 80.0
	ctrl.resources["wood"] = 50
	ctrl.resources["water"] = 0
	ctrl.enemies.clear()
	ctrl.active_spawn_queue.clear()
	ctrl.raid_warning_timer = 0.0
	for bid_v in ctrl.buildings:
		var b_norm: Dictionary = ctrl.buildings[bid_v]
		b_norm["hp"] = float(b_norm["max_hp"])
		b_norm["on_fire"] = false
	var free_cells: Array[Vector2i] = []
	for gy in range(-8, 9):
		for gx in range(-8, 9):
			var c := Vector2i(gx, gy)
			if ctrl.can_place_building("house", c):
				free_cells.append(c)
				if free_cells.size() >= 2:
					break
		if free_cells.size() >= 2:
			break
	_assert_true("16B_found_house_cells", free_cells.size() >= 2, "cells=%d" % free_cells.size())
	if free_cells.size() < 2:
		await _free_ctrl(ctrl)
		return
	var bid: int = ctrl._spawn_building("house", free_cells[0], true)
	var other_bid: int = ctrl._spawn_building("house", free_cells[1], true)
	_assert_true("16B_houses_spawned", bid != -1 and other_bid != -1, "bid=%d other=%d" % [bid, other_bid])
	if bid == -1 or other_bid == -1:
		await _free_ctrl(ctrl)
		return
	var bpos: Vector2 = ctrl.buildings[bid]["world_pos"]
	var b: Dictionary = ctrl.buildings[bid]
	b["hp"] = float(b["max_hp"]) * 0.4
	b["on_fire"] = true
	# Keep a second fire burning: this prevents the campfire celebration from
	# overriding every villager state, and matches a multi-fire frame.
	var other_b: Dictionary = ctrl.buildings[other_bid]
	other_b["hp"] = float(other_b["max_hp"])
	other_b["on_fire"] = true

	# Need an extinguisher earlier in the list than the repairer.
	var adults: Array[Node2D] = []
	for v in ctrl.villagers:
		if is_instance_valid(v) and not v.is_child():
			adults.append(v)
	_assert_true("16B_two_adults", adults.size() >= 2, "adults=%d" % adults.size())
	if adults.size() < 2:
		await _free_ctrl(ctrl)
		return
	var v_ext: Node2D = adults[0]
	var v_repair: Node2D = adults[1]
	ctrl.villagers.erase(v_ext)
	ctrl.villagers.erase(v_repair)
	ctrl.villagers.insert(0, v_ext)
	ctrl.villagers.insert(1, v_repair)
	for v in ctrl.villagers:
		v.state = v.State.IDLE
		v.idle_timer = 999.0
		v.target_building_id = -1
		v.is_dead = false
		v.is_sick = false
		v.is_hiding = false
		v.hunger = 100.0
		v.thirst = 100.0
		v.energy = 100.0
		v.hp = v.max_hp
		v.clothing_need = 100.0
	v_ext.position = bpos + Vector2(-12.0, 0.0)
	v_ext.state = v_ext.State.EXTINGUISHING
	v_ext.target_building_id = bid
	v_ext.work_timer = 0.9
	v_repair.position = bpos + Vector2(12.0, 0.0)
	v_repair.idle_timer = 0.0

	_assert_eq("16B_burning_before", bool(ctrl.buildings[bid]["on_fire"]), true)
	_assert_eq("16B_other_fire_before", bool(ctrl.buildings[other_bid]["on_fire"]), true)
	_assert_eq("16B_scan_hides_burning_damage", ctrl.find_damaged_building_id(bpos), -1)
	ctrl._tick_residents(0.5)
	_assert_eq("16B_fire_out", bool(ctrl.buildings[bid]["on_fire"]), false)
	_assert_eq("16B_other_fire_still_burning", bool(ctrl.buildings[other_bid]["on_fire"]), true)
	var hp_after: float = float(ctrl.buildings[bid]["hp"])
	var max_hp: float = float(ctrl.buildings[bid]["max_hp"])
	_assert_true("16B_still_damaged_after_extinguish", hp_after < max_hp * 0.9, "hp=%.1f max=%.1f" % [hp_after, max_hp])
	_assert_eq("16B_damage_scan_now_finds_it", ctrl.find_damaged_building_id(bpos), bid)
	_assert_eq("16B_repair_state", int(v_repair.state), int(v_repair.State.REPAIRING))
	_assert_eq("16B_repair_target", int(v_repair.target_building_id), bid)
	await _free_ctrl(ctrl)
