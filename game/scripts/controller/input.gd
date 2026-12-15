## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: input. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func _handle_camera_keyboard(scene: TownScene, delta: float) -> void:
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
		scene.camera.position += move.normalized() * (480.0 / scene.camera.zoom.x) * delta


static func _unhandled_input(scene: TownScene, event: InputEvent) -> void:
	if scene.is_game_over:
		return
	if _is_journal_open(scene):
		if event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_ESCAPE or event.keycode == KEY_J):
			_close_journal(scene)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE:
				if scene.is_dragging_wall:
					scene._cancel_wall_drag()
				elif scene.is_dragging_surface:
					scene._cancel_surface_drag()
				elif scene.ai_settings_modal != null and scene.ai_settings_modal.is_open():
					scene.ai_settings_modal.close()
				elif scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
					scene.event_inbox_modal.close()
				elif scene.landmark_modal != null and scene.landmark_modal.is_open():
					scene.landmark_modal.close()
				elif scene.pet_modal != null and scene.pet_modal.is_open():
					scene.pet_modal.close()
				elif scene.museum_modal != null and scene.museum_modal.is_open():
					scene.museum_modal.close()
				elif scene.cave_modal != null and scene.cave_modal.is_open():
					scene.cave_modal.close()
				elif scene.outpost_modal != null and scene.outpost_modal.is_open():
					scene.outpost_modal.close()
				elif scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
					scene.noble_rank_modal.close()
				elif scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
					scene.caravan_market_modal.close()
				elif scene.pastoral_modal != null and scene.pastoral_modal.is_open():
					scene.pastoral_modal.close()
				elif scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open():
					scene.hero_garrison_modal.close()
				elif scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
					scene.tech_tree_modal.close()
				elif scene.inventory_popover != null and scene.inventory_popover.visible:
					scene.inventory_popover.visible = false
				elif scene.quick_menu_popover != null and scene.quick_menu_popover.visible:
					scene.quick_menu_popover.visible = false
				elif scene._build_drawer_open:
					scene._set_build_drawer_open(false)
				elif not scene.selected_build_id.is_empty() or not scene.selected_surface_id.is_empty() or scene.demolish_mode:
					scene._clear_build_selection()
				elif scene.selected_building_id != -1:
					scene._close_inspector()
				else:
					scene._toggle_pause_modal()
			KEY_B:
				SfxManager.play_sfx("click", 0.04, -3.0)
				scene._set_build_drawer_open(not scene._build_drawer_open)
			KEY_R:
				scene._toggle_noble_rank_modal()
			KEY_M:
				scene._open_caravan_market_modal()
			KEY_T:
				scene._toggle_tech_tree_modal()
			KEY_G:
				scene._toggle_hero_garrison_modal()
			KEY_V:
				scene._open_pastoral_modal(0)
			KEY_N:
				scene._open_pastoral_modal(1)
			KEY_Q:
				scene.cast_hero_whirlwind()
			KEY_E:
				scene.cast_hero_warcry()
			KEY_SPACE:
				scene._set_time_scale(0.0 if scene.time_scale > 0.0 else 1.0)
			KEY_1: scene._set_time_scale(1.0)
			KEY_2: scene._set_time_scale(2.0)
			KEY_3: scene._set_time_scale(3.0)
			KEY_H:
				scene.camera.position = scene.get_town_center_pos()
			KEY_J:
				_open_journal(scene)

	elif event is InputEventMouseMotion:
		var wpos := scene.get_global_mouse_position()
		var prev_hc := scene.hover_cell
		scene.hover_cell = scene._world_to_cell(wpos)
		if scene.hover_cell != prev_hc and (not scene.selected_build_id.is_empty() or not scene.selected_surface_id.is_empty()):
			var active_id: String = scene.selected_build_id if not scene.selected_build_id.is_empty() else scene.selected_surface_id
			scene._update_tooltip(active_id)
			if scene.world_renderer != null:
				scene.world_renderer.queue_redraw()
		if scene.is_dragging_surface:
			if scene.hover_cell != scene.surface_drag_end:
				scene.surface_drag_end = scene.hover_cell
				scene._refresh_surface_preview_cells()
				scene._update_surface_drag_tooltip()
		if scene.is_dragging_wall:
			if scene.hover_cell != scene.wall_drag_end:
				if scene.wall_drag_end == scene.wall_drag_start:
					scene.wall_drag_horiz_first = absi(scene.hover_cell.x - scene.wall_drag_start.x) >= absi(scene.hover_cell.y - scene.wall_drag_start.y)
				scene.wall_drag_end = scene.hover_cell
				scene.wall_preview_cells = scene._compute_wall_drag_cells(scene.wall_drag_start, scene.wall_drag_end, scene.wall_drag_horiz_first)
				scene._update_wall_drag_tooltip()
		if scene.is_dragging_cam:
			var diff: Vector2 = (scene.last_drag_pos - event.position) / scene.camera.zoom.x
			scene.camera.position += diff
			scene.last_drag_pos = event.position

	elif event is InputEventMouseButton:
		if scene._is_any_blocking_modal_open() or Engine.get_process_frames() == scene._modal_closed_frame:
			scene.is_dragging_cam = false
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			var z := clampf(scene.camera.zoom.x * 1.12, 0.50, 1.65)
			scene.camera.zoom = Vector2(z, z)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			var z := clampf(scene.camera.zoom.x * 0.89, 0.50, 1.65)
			scene.camera.zoom = Vector2(z, z)
		elif event.button_index == MOUSE_BUTTON_MIDDLE or event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				if event.button_index == MOUSE_BUTTON_RIGHT and scene.is_dragging_wall:
					scene._cancel_wall_drag()
				elif event.button_index == MOUSE_BUTTON_RIGHT and scene.is_dragging_surface:
					scene._cancel_surface_drag()
				elif event.button_index == MOUSE_BUTTON_RIGHT and (not scene.selected_build_id.is_empty() or not scene.selected_surface_id.is_empty() or scene.demolish_mode):
					scene._clear_build_selection()
				else:
					scene.is_dragging_cam = true
					scene.last_drag_pos = event.position
			else:
				scene.is_dragging_cam = false
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				var wpos := scene.get_global_mouse_position()
				if scene.selected_build_id == "wall" and not scene.demolish_mode:
					var scell := scene._world_to_cell(wpos)
					scene.is_dragging_wall = true
					scene.wall_drag_start = scell
					scene.wall_drag_end = scell
					scene.wall_drag_horiz_first = true
					scene.wall_preview_cells = [scell]
					scene._update_wall_drag_tooltip()
				elif not scene.selected_surface_id.is_empty() and not scene.demolish_mode:
					var scell := scene._world_to_cell(wpos)
					scene.is_dragging_surface = true
					scene.surface_drag_start = scell
					scene.surface_drag_end = scell
					scene._refresh_surface_preview_cells()
					scene._update_surface_drag_tooltip()
				else:
					_handle_world_click(scene, wpos)
			elif scene.is_dragging_wall:
				var cells_to_build := scene.wall_preview_cells.duplicate()
				scene.is_dragging_wall = false
				scene.wall_preview_cells.clear()
				scene._commit_wall_batch(cells_to_build)
				if not scene.selected_build_id.is_empty():
					scene._update_tooltip(scene.selected_build_id)
			elif scene.is_dragging_surface:
				var s_start := scene.surface_drag_start
				var s_end := scene.surface_drag_end
				var s_id := scene.selected_surface_id
				scene.is_dragging_surface = false
				scene.surface_preview_cells.clear()
				if not s_id.is_empty():
					var sres: Dictionary = scene.place_surface_line(s_id, s_start, s_end)
					if not bool(sres.get("ok", false)):
						scene.show_alert(str(sres.get("reason", "无法铺设地表")), Color(0.95, 0.45, 0.35), 2.8)
					scene._update_tooltip(s_id)

	elif event is InputEventScreenTouch:
		if scene._is_any_blocking_modal_open() or Engine.get_process_frames() == scene._modal_closed_frame:
			scene.is_dragging_cam = false
			return
		if event.pressed:
			if scene.selected_build_id == "wall" and not scene.demolish_mode:
				var wpos: Vector2 = scene.get_canvas_transform().affine_inverse() * event.position
				var scell := scene._world_to_cell(wpos)
				scene.is_dragging_wall = true
				scene.is_dragging_cam = false
				scene.wall_drag_start = scell
				scene.wall_drag_end = scell
				scene.wall_drag_horiz_first = true
				scene.wall_preview_cells = [scell]
				scene._update_wall_drag_tooltip()
			else:
				scene.is_dragging_cam = true
				scene.touch_drag_moved = false
				scene.last_drag_pos = event.position
		else:
			if scene.is_dragging_wall:
				var cells_to_build := scene.wall_preview_cells.duplicate()
				scene.is_dragging_wall = false
				scene.wall_preview_cells.clear()
				scene._commit_wall_batch(cells_to_build)
				if not scene.selected_build_id.is_empty():
					scene._update_tooltip(scene.selected_build_id)
			else:
				scene.is_dragging_cam = false
				if not scene.touch_drag_moved:
					var wpos: Vector2 = scene.get_canvas_transform().affine_inverse() * event.position
					_handle_world_click(scene, wpos)

	elif event is InputEventScreenDrag:
		if scene.is_dragging_wall:
			var wpos: Vector2 = scene.get_canvas_transform().affine_inverse() * event.position
			var cur_cell := scene._world_to_cell(wpos)
			scene.hover_cell = cur_cell
			if cur_cell != scene.wall_drag_end:
				if scene.wall_drag_end == scene.wall_drag_start:
					scene.wall_drag_horiz_first = absi(cur_cell.x - scene.wall_drag_start.x) >= absi(cur_cell.y - scene.wall_drag_start.y)
				scene.wall_drag_end = cur_cell
				scene.wall_preview_cells = scene._compute_wall_drag_cells(scene.wall_drag_start, scene.wall_drag_end, scene.wall_drag_horiz_first)
				scene._update_wall_drag_tooltip()
		else:
			var diff: Vector2 = (scene.last_drag_pos - event.position) / scene.camera.zoom.x
			if diff.length() > 3.0:
				scene.touch_drag_moved = true
			scene.camera.position += diff
			scene.last_drag_pos = event.position


static func _handle_world_click(scene: TownScene, wpos: Vector2) -> void:
	if _is_journal_open(scene) or scene._is_any_blocking_modal_open() or Engine.get_process_frames() == scene._modal_closed_frame:
		return
	var cell := scene._world_to_cell(wpos)

	# 1. Demolish mode
	if scene.demolish_mode:
		var occ: int = int(scene.occupancy.get(cell, 0))
		if occ > 0 and scene.buildings.has(occ):
			scene._demolish_building(occ)
		elif not scene.surface_at(cell).is_empty():
			scene.request_remove_surface_at(cell)
		elif scene.landmark_cell_index.has(cell) and scene.is_cell_unlocked(cell):
			scene.show_alert("野外地标无法拆除。", Color(0.95, 0.65, 0.35), 2.5)
		return

	# 2. Build / surface placement mode
	if not scene.selected_build_id.is_empty():
		if scene.can_place_building(scene.selected_build_id, cell):
			scene._spawn_building(scene.selected_build_id, cell, false)
			if scene.selected_build_id != "wall" and not Input.is_key_pressed(KEY_SHIFT):
				scene._clear_build_selection()
		else:
			SfxManager.play_sfx("click", 0.05, -2.0)
			if not scene.is_cell_unlocked(cell):
				scene.show_alert("该区域尚在边境迷雾中！建造【拓荒界碑】即可向无尽地图扩张领地。", Color(0.95, 0.65, 0.35), 3.0)
			elif scene.landmark_cell_index.has(cell):
				scene.show_alert("该格为野外地标，无法在此建造！", Color(0.95, 0.45, 0.35), 2.5)
			else:
				scene.show_alert("此处无法建造或资源不足！", Color(0.95, 0.4, 0.35), 2.5)
		return
	if not scene.selected_surface_id.is_empty():
		if scene.landmark_cell_index.has(cell) and scene.is_cell_unlocked(cell):
			SfxManager.play_sfx("click", 0.05, -2.0)
			scene.show_alert("该格为野外地标，无法铺设地表！", Color(0.95, 0.45, 0.35), 2.5)
		return

	# 3. Direct interaction with Pet Cat (prioritized over nearby building), Caravan, Hero, Villager, building, or resource node
	for cnode in scene.town_cats:
		if is_instance_valid(cnode) and not cnode.is_queued_for_deletion() and cnode.has_method("contains_world_point") and cnode.contains_world_point(wpos):
			scene._close_inspector()
			scene.open_pet_modal()
			return

	if scene.caravan_active and wpos.distance_to(scene.caravan_world_pos) <= 46.0:
		scene._close_inspector()
		scene._open_caravan_market_modal(0)
		return

	if scene.hero != null and is_instance_valid(scene.hero) and scene.hero.has_method("contains_world_point") and scene.hero.contains_world_point(wpos):
		scene._close_inspector()
		scene._toggle_hero_garrison_modal()
		return

	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and v.has_method("contains_world_point") and v.contains_world_point(wpos):
			scene._close_inspector()
			scene._open_pastoral_modal(0, v)
			return

	var occ_id: int = int(scene.occupancy.get(cell, 0))
	if occ_id > 0 and scene.buildings.has(occ_id):
		var b: Dictionary = scene.buildings[occ_id]
		if bool(b["on_fire"]):
			if scene._consume_resources({"water": 5}):
				scene.extinguish_building(occ_id, false)
			else:
				scene.show_alert("水源不足（需要 5 水源）！快建水井或通过集市换水！", Color(1.0, 0.45, 0.3), 3.0)
			return
		scene._select_building(occ_id)
		return

	elif occ_id < 0:
		scene._close_inspector()
		var rnode_id := -occ_id
		if scene.resource_nodes.has(rnode_id):
			var rn: Dictionary = scene.resource_nodes[rnode_id]
			rn["priority"] = not bool(rn["priority"])
			scene._unlocked_res_dirty = true
			scene._set_resource_priority_visual(rn, bool(rn["priority"]))
			var h := scene.harvest_resource_node(rnode_id, 2)
			if not h.is_empty():
				scene.add_resource(str(h["type"]), int(h["amount"]), rn["world_pos"])
			SfxManager.play_sfx("chop" if (rn["type"] == "wood" or rn["type"] == "berry") else "mine")
			return
	else:
		scene._close_inspector()
		if scene.landmark_cell_index.has(cell) and scene.is_cell_unlocked(cell):
			scene.open_landmark_modal(str(scene.landmark_cell_index[cell]))
			return


static func _journal(scene: TownScene) -> Variant:
	return scene.get_meta("town_journal_modal", null)


static func _is_journal_open(scene: TownScene) -> bool:
	var journal: Variant = _journal(scene)
	return journal != null and journal.is_open()


static func _open_journal(scene: TownScene) -> void:
	var journal: Variant = _journal(scene)
	if journal == null or not _can_open_journal(scene):
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if not journal.is_open():
		journal.open(0)


static func _can_open_journal(scene: TownScene) -> bool:
	if scene.is_game_over:
		return false
	if scene._is_any_blocking_modal_open():
		return false
	var tree: SceneTree = scene.get_tree()
	return tree == null or not tree.paused


static func _close_journal(scene: TownScene) -> void:
	var journal: Variant = _journal(scene)
	if journal != null and journal.is_open():
		journal.close()
