## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: placement. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func can_place_building_terrain_only(scene: TownScene, btype: String, cell: Vector2i) -> bool:
	if not scene.is_building_unlocked(btype):
		return false
	if not scene.is_cell_unlocked(cell):
		return false
	if scene.get_terrain_at(cell) == 1:
		return false
	if scene.occupancy.has(cell) or scene.landmark_cell_index.has(cell):
		return false
	if not scene.surface_at(cell).is_empty():
		return false
	return GameData.BUILDINGS.has(btype)


static func can_place_building(scene: TownScene, btype: String, cell: Vector2i) -> bool:
	if not can_place_building_terrain_only(scene, btype, cell):
		return false
	var bdef: Dictionary = GameData.BUILDINGS.get(btype, {})
	return scene.has_enough_resources(bdef.get("cost", {}))


static func is_wall_at(scene: TownScene, cell: Vector2i) -> bool:
	var occ: int = int(scene.occupancy.get(cell, 0))
	if occ > 0 and scene.buildings.has(occ):
		return str(scene.buildings[occ]["type"]) == "wall"
	return false


static func _get_wall_mask(scene: TownScene, cell: Vector2i) -> int:
	var m: int = 0
	if is_wall_at(scene, cell + Vector2i(0, -1)):
		m |= 1
	if is_wall_at(scene, cell + Vector2i(1, 0)):
		m |= 2
	if is_wall_at(scene, cell + Vector2i(0, 1)):
		m |= 4
	if is_wall_at(scene, cell + Vector2i(-1, 0)):
		m |= 8
	return m


static func _refresh_wall_visual_at(scene: TownScene, cell: Vector2i) -> void:
	var occ: int = int(scene.occupancy.get(cell, 0))
	if occ <= 0 or not scene.buildings.has(occ):
		return
	var b: Dictionary = scene.buildings[occ]
	if str(b["type"]) != "wall":
		return
	var wvis: Variant = b.get("wall_visual", null)
	if wvis != null and is_instance_valid(wvis) and wvis.has_method("update_wall"):
		wvis.update_wall(_get_wall_mask(scene, cell), int(b.get("level", 1)))


static func _refresh_wall_connections_around(scene: TownScene, cell: Vector2i) -> void:
	_refresh_wall_visual_at(scene, cell)
	_refresh_wall_visual_at(scene, cell + Vector2i(0, -1))
	_refresh_wall_visual_at(scene, cell + Vector2i(1, 0))
	_refresh_wall_visual_at(scene, cell + Vector2i(0, 1))
	_refresh_wall_visual_at(scene, cell + Vector2i(-1, 0))


static func _refresh_all_wall_connections(scene: TownScene) -> void:
	for b in scene.buildings.values():
		if str(b["type"]) == "wall":
			_refresh_wall_visual_at(scene, b["cell"])


static func _compute_wall_drag_cells(start_cell: Vector2i, end_cell: Vector2i, horiz_first: bool) -> Array[Vector2i]:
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


static func get_wall_batch_preview_info(scene: TownScene, cells: Array[Vector2i]) -> Dictionary:
	var unit_cost: Dictionary = GameData.BUILDINGS["wall"]["cost"]
	var running_cost: Dictionary = {}
	var statuses: Dictionary = {}
	var valid_cells: Array[Vector2i] = []
	var blocked_count: int = 0
	var short_count: int = 0
	var fog_blocked: bool = false

	for cell in cells:
		if not can_place_building_terrain_only(scene, "wall", cell):
			statuses[cell] = "blocked"
			blocked_count += 1
			if not scene.is_cell_unlocked(cell):
				fog_blocked = true
			continue
		var can_afford_next := true
		for k in unit_cost.keys():
			var needed := int(running_cost.get(k, 0)) + int(unit_cost[k])
			if int(scene.resources.get(k, 0)) < needed:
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


static func _cancel_wall_drag(scene: TownScene) -> void:
	scene.is_dragging_wall = false
	scene.wall_preview_cells.clear()
	if not scene.selected_build_id.is_empty():
		scene._update_tooltip(scene.selected_build_id)


static func _update_wall_drag_tooltip(scene: TownScene) -> void:
	if not scene.is_dragging_wall or scene.wall_preview_cells.is_empty():
		return
	var info := get_wall_batch_preview_info(scene, scene.wall_preview_cells)
	var vcnt: int = int(info["valid_count"])
	var scnt: int = int(info["short_count"])
	var bcnt: int = int(info["blocked_count"])
	var total_cost: Dictionary = info["total_cost"]
	if scene.tooltip_panel != null:
		scene.tooltip_panel.visible = true
		scene.tooltip_title.text = "批量建造石墙 · 预计建造 %d 段" % vcnt
		if vcnt > 0:
			var cost_str := scene._format_cost_full(total_cost)
			if scnt > 0:
				cost_str += "（另有 %d 段资源不足）" % scnt
			scene.tooltip_cost.text = cost_str
			scene.tooltip_cost.add_theme_color_override("font_color", Color(0.55, 1.0, 0.72) if scnt == 0 else Color(1.0, 0.76, 0.35))
		else:
			scene.tooltip_cost.text = "当前选区无法建造（资源不足 %d · 不可建 %d）" % [scnt, bcnt]
			scene.tooltip_cost.add_theme_color_override("font_color", Color(1.0, 0.45, 0.38))
		scene.tooltip_desc.text = "松开鼠标左键即可一键建造所有绿色格，相邻石墙将自动连接；右键或 ESC 取消。"


static func _commit_wall_batch(scene: TownScene, cells: Array[Vector2i]) -> void:
	if cells.is_empty():
		return
	var info := get_wall_batch_preview_info(scene, cells)
	var valid_cells: Array = info["valid_cells"]
	if valid_cells.is_empty():
		SfxManager.play_sfx("click", 0.05, -2.0)
		if bool(info["fog_blocked"]):
			scene.show_alert("该区域尚在边境迷雾中！建造【拓荒界碑】即可向无尽地图扩张领地。", Color(0.95, 0.65, 0.35), 3.0)
		else:
			scene.show_alert("此处无法建造或资源不足！", Color(0.95, 0.4, 0.35), 2.5)
		return

	var placed_cells: Array[Vector2i] = []
	for c_raw in valid_cells:
		var cell: Vector2i = c_raw
		var bid := scene._spawn_building("wall", cell, false, 1, true)
		if bid != -1:
			placed_cells.append(cell)

	if placed_cells.is_empty():
		return

	for cell in placed_cells:
		_refresh_wall_connections_around(scene, cell)

	SfxManager.play_sfx("build")
	var mid_cell: Vector2i = placed_cells[int(placed_cells.size() / 2)]
	var txt := "建造石墙" if placed_cells.size() == 1 else "批量建造 %d 段石墙" % placed_cells.size()
	scene._spawn_floating_text(txt, scene._cell_to_world(mid_cell) + Vector2(0, -28), Color(0.65, 1.0, 0.65))
	scene._recalc_caps()
	scene._check_milestones()
	scene._refresh_hud()
	scene._refresh_build_bar()
