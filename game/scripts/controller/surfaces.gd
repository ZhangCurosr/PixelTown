## Godot 4.5+ · res://scenes/main.tscn
## Scene surfaces and import of legacy main-branch road triples from JSON saves.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- Roads, Bridges & Flowerbed Surfaces (03-A..03-F) ---

static func surface_at(scene: TownScene, cell: Vector2i) -> String:
	if scene.surfaces.has(cell):
		return str(scene.surfaces[cell].get("type", ""))
	return ""


static func get_flowerbeds_near(scene: TownScene, center_cell: Vector2i, radius_cells: int = 2) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell_v in scene.surfaces.keys():
		var c: Vector2i = cell_v
		if str(scene.surfaces[c].get("type", "")) == "flowerbed":
			if maxi(absi(c.x - center_cell.x), absi(c.y - center_cell.y)) <= radius_cells:
				out.append(c)
	return out


static func _populate_surface_build_bar(scene: TownScene) -> void:
	for sid in SurfaceRules.SURFACE_ORDER:
		var sdef: Dictionary = SurfaceRules.get_surface_def(sid)
		var captured_id := sid
		var is_sel := (scene.selected_surface_id == captured_id)
		var can_afford := scene.has_enough_resources(sdef.get("cost", {}))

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
		ic.texture = scene._get_cached_tex(scene._bld_tex_cache, str(sdef["icon"]))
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
		cl.text = scene._format_cost_short(sdef["cost"])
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
			scene.demolish_mode = false
			scene._close_inspector()
			scene.selected_build_id = ""
			scene.selected_surface_id = "" if scene.selected_surface_id == captured_id else captured_id
			if not scene.selected_surface_id.is_empty():
				scene._set_build_drawer_open(false)
			scene._update_tooltip(scene.selected_surface_id)
			scene._refresh_build_bar()
			scene._update_build_active_chip()
		)
		btn.mouse_entered.connect(func() -> void: scene._update_tooltip(captured_id))
		btn.mouse_exited.connect(func() -> void:
			if scene.selected_build_id.is_empty() and scene.selected_surface_id.is_empty():
				scene.tooltip_panel.visible = false
			else:
				scene._update_tooltip(scene.selected_build_id if not scene.selected_build_id.is_empty() else scene.selected_surface_id)
		)

		scene.build_grid.add_child(btn)
		scene.build_buttons[captured_id] = btn


static func _cancel_surface_drag(scene: TownScene) -> void:
	scene.is_dragging_surface = false
	scene.surface_preview_cells.clear()
	if not scene.selected_surface_id.is_empty():
		scene._update_tooltip(scene.selected_surface_id)


static func _refresh_surface_preview_cells(scene: TownScene) -> void:
	if scene.selected_surface_id == "bridge":
		var span: Dictionary = validate_bridge_span(scene, scene.surface_drag_start, scene.surface_drag_end)
		if bool(span["ok"]):
			scene.surface_preview_cells = span["all_cells"]
		else:
			scene.surface_preview_cells = _raw_bridge_preview_cells(scene.surface_drag_start, scene.surface_drag_end)
	else:
		scene.surface_preview_cells = SurfaceRules.compute_axis_line(scene.surface_drag_start, scene.surface_drag_end, SurfaceRules.MAX_DRAG_CELLS)


static func _raw_bridge_preview_cells(start_cell: Vector2i, end_cell: Vector2i) -> Array[Vector2i]:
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


static func validate_bridge_span(scene: TownScene, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	if start_cell == end_cell:
		return {"ok": false, "reason": "桥必须横跨到对岸，不能只点单岸", "water_cells": [], "all_cells": [start_cell], "cost": {}}
	if start_cell.x != end_cell.x and start_cell.y != end_cell.y:
		return {"ok": false, "reason": "木桥只能沿横向或纵向拉直，不能斜建", "water_cells": [], "all_cells": [], "cost": {}}
	for endp in [start_cell, end_cell]:
		if not scene.is_cell_unlocked(endp):
			return {"ok": false, "reason": "桥头两岸必须在已解锁领地内", "water_cells": [], "all_cells": [], "cost": {}}
		if scene.get_terrain_at(endp) == SurfaceRules.TERRAIN_WATER:
			return {"ok": false, "reason": "桥头两端必须落在陆地岸边（不能悬在水中）", "water_cells": [], "all_cells": [], "cost": {}}
		if scene.occupancy.has(endp) or scene.landmark_cell_index.has(endp):
			return {"ok": false, "reason": "桥头岸格已有建筑或资源占用", "water_cells": [], "all_cells": [], "cost": {}}
		var esurf: String = surface_at(scene, endp)
		if not esurf.is_empty() and esurf != "dirt_road" and esurf != "stone_road":
			return {"ok": false, "reason": "桥头只能接空陆格或道路格", "water_cells": [], "all_cells": [], "cost": {}}

	var step := Vector2i(signi(end_cell.x - start_cell.x), signi(end_cell.y - start_cell.y))
	var water_cells: Array[Vector2i] = []
	var cur: Vector2i = start_cell + step
	while cur != end_cell:
		if not scene.is_cell_unlocked(cur):
			return {"ok": false, "reason": "桥面水域必须在已解锁领地内", "water_cells": [], "all_cells": [], "cost": {}}
		if scene.get_terrain_at(cur) != SurfaceRules.TERRAIN_WATER:
			return {"ok": false, "reason": "桥梁中间不能夹杂陆地格", "water_cells": [], "all_cells": [], "cost": {}}
		if scene.occupancy.has(cur) or scene.landmark_cell_index.has(cur) or not surface_at(scene, cur).is_empty():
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


static func get_surface_batch_preview_info(scene: TownScene, surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	if surface_id == "bridge":
		var span: Dictionary = validate_bridge_span(scene, start_cell, end_cell)
		var ok_span: bool = bool(span["ok"])
		var cost_b: Dictionary = span["cost"]
		var affordable_b: bool = ok_span and scene.has_enough_resources(cost_b)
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
		var chk: Dictionary = SurfaceRules.validate_place(surface_id, scene.get_terrain_at(c), scene.is_cell_unlocked(c), scene.occupancy.has(c) or scene.landmark_cell_index.has(c), surface_at(scene, c))
		if not bool(chk["ok"]):
			all_ok = false
			fail_reason = str(chk["reason"])
			break
	var total_cost: Dictionary = SurfaceRules.quote_cells(surface_id, cells.size())
	var affordable: bool = all_ok and scene.has_enough_resources(total_cost)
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


static func _update_surface_drag_tooltip(scene: TownScene) -> void:
	if not scene.is_dragging_surface or scene.selected_surface_id.is_empty() or scene.tooltip_panel == null:
		return
	var info: Dictionary = get_surface_batch_preview_info(scene, scene.selected_surface_id, scene.surface_drag_start, scene.surface_drag_end)
	var sdef: Dictionary = SurfaceRules.get_surface_def(scene.selected_surface_id)
	scene.tooltip_panel.visible = true
	scene.tooltip_title.text = "%s ×%d" % [str(sdef["name"]), int(info["charge_count"])]
	if bool(info["ok"]):
		scene.tooltip_cost.text = scene._format_cost_full(info["cost"])
		scene.tooltip_cost.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
	else:
		scene.tooltip_cost.text = "%s（%s）" % [str(info["reason"]), scene._format_cost_full(info["cost"])] if not (info["cost"] as Dictionary).is_empty() else str(info["reason"])
		scene.tooltip_cost.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
	scene.tooltip_desc.text = str(sdef["desc"])


static func place_surface_line(scene: TownScene, surface_id: String, start_cell: Vector2i, end_cell: Vector2i) -> Dictionary:
	if not SurfaceRules.is_valid_surface(surface_id):
		return {"ok": false, "reason": "未知地表类型"}
	if surface_id == "bridge":
		var span: Dictionary = validate_bridge_span(scene, start_cell, end_cell)
		if not bool(span["ok"]):
			return {"ok": false, "reason": str(span["reason"])}
		var bcost: Dictionary = span["cost"]
		if not scene.has_enough_resources(bcost):
			return {"ok": false, "reason": "木材不足，无法建桥"}
		if not scene._consume_resources(bcost):
			return {"ok": false, "reason": "木材扣除失败"}
		var bid: int = scene.next_bridge_id
		scene.next_bridge_id += 1
		var wcells: Array[Vector2i] = []
		for wc in span["water_cells"]:
			wcells.append(wc)
			scene.surfaces[wc] = {"type": "bridge", "bridge_id": bid}
		scene.bridges[bid] = {"id": bid, "start": start_cell, "end": end_cell, "water_cells": wcells}
		scene.surface_version += 1
		scene._sync_town_animals()
		SfxManager.play_sfx("build", 0.05, -2.0)
		scene._refresh_hud()
		scene._refresh_build_bar()
		scene._save_checkpoint()
		return {"ok": true, "bridge_id": bid, "cells": wcells, "cost": bcost}

	var cells: Array[Vector2i] = SurfaceRules.compute_axis_line(start_cell, end_cell, SurfaceRules.MAX_DRAG_CELLS)
	for c in cells:
		var chk: Dictionary = SurfaceRules.validate_place(surface_id, scene.get_terrain_at(c), scene.is_cell_unlocked(c), scene.occupancy.has(c) or scene.landmark_cell_index.has(c), surface_at(scene, c))
		if not bool(chk["ok"]):
			return {"ok": false, "reason": str(chk["reason"])}
	var total_cost: Dictionary = SurfaceRules.quote_cells(surface_id, cells.size())
	if not scene.has_enough_resources(total_cost):
		return {"ok": false, "reason": "资源不足，整段未扣除"}
	if not scene._consume_resources(total_cost):
		return {"ok": false, "reason": "资源扣除失败"}
	for c in cells:
		scene.surfaces[c] = {"type": surface_id, "bridge_id": 0}
	scene.surface_version += 1
	if surface_id == "flowerbed":
		for c in cells:
			scene._invalidate_neighborhood_near(c, 3)
	SfxManager.play_sfx("build", 0.05, -2.0)
	scene._refresh_hud()
	scene._refresh_build_bar()
	scene._save_checkpoint()
	return {"ok": true, "cells": cells, "cost": total_cost}


static func request_remove_surface_at(scene: TownScene, cell: Vector2i) -> Dictionary:
	return remove_surface_at(scene, cell, false)


static func remove_surface_at(scene: TownScene, cell: Vector2i, confirm: bool = false) -> Dictionary:
	var stype: String = surface_at(scene, cell)
	if stype.is_empty():
		return {"ok": false, "needs_confirm": false, "reason": "此处没有地表可拆"}
	if not confirm:
		scene.pending_demolish_surface_cell = cell
		if scene.surface_confirm_panel != null and scene.surface_confirm_label != null:
			var sname: String = str(SurfaceRules.SURFACES.get(stype, {}).get("name", stype))
			scene.surface_confirm_label.text = "确认拆除【%s】？（不退还材料）" % sname
			scene.surface_confirm_panel.visible = true
		return {"ok": false, "needs_confirm": true, "reason": "请确认是否拆除（不退还材料）"}

	var sdata: Dictionary = scene.surfaces[cell]
	var bid: int = int(sdata.get("bridge_id", 0))
	if stype == "bridge" and bid > 0 and scene.bridges.has(bid):
		var br: Dictionary = scene.bridges[bid]
		var wcells: Array = br.get("water_cells", [])
		for v in scene.villagers:
			if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and int(v.state) != int(v.State.ON_EXPEDITION):
				var vcell: Vector2i = scene._world_to_cell(v.position)
				if wcells.has(vcell):
					scene.show_alert("有镇民正在桥上，请稍后再拆！", Color(1.0, 0.56, 0.36), 3.0)
					return {"ok": false, "needs_confirm": false, "reason": "有镇民正在桥上，请稍后再拆"}
		for wc in wcells:
			scene.surfaces.erase(wc)
		scene.bridges.erase(bid)
	else:
		scene.surfaces.erase(cell)
		if stype == "flowerbed":
			scene._invalidate_neighborhood_near(cell, 3)

	scene.pending_demolish_surface_cell = Vector2i(999999, 999999)
	if scene.surface_confirm_panel != null:
		scene.surface_confirm_panel.visible = false
	scene.surface_version += 1
	SfxManager.play_sfx("demolish", 0.05, -3.0)
	scene._refresh_hud()
	scene._save_checkpoint()
	return {"ok": true, "needs_confirm": false, "reason": ""}


static func _build_surfaces_save_dict(scene: TownScene) -> Dictionary:
	var items_arr: Array = []
	for cell_v in scene.surfaces.keys():
		var c: Vector2i = cell_v
		var sinfo: Dictionary = scene.surfaces[c]
		var stype: String = str(sinfo.get("type", ""))
		if stype == "bridge" or stype.is_empty():
			continue
		items_arr.append({"cx": c.x, "cy": c.y, "type": stype})

	var bridges_arr: Array = []
	for bid in scene.bridges.keys():
		var br: Dictionary = scene.bridges[bid]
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
		"next_bridge_id": scene.next_bridge_id,
		"items": items_arr,
		"bridges": bridges_arr,
	}


static func _hydrate_surfaces_from_data(scene: TownScene, data: Dictionary) -> void:
	scene.surfaces.clear()
	scene.bridges.clear()
	scene.next_bridge_id = 1
	var had_conflict: bool = false
	# Main saves predate the surface layer and store [x, y, tier] triples.
	if data.get("roads") is Array and not (data.get("extensions", {}) is Dictionary and data.get("extensions", {}).has("surfaces")):
		for road in data["roads"]:
			if not (road is Array) or road.size() != 3:
				continue
			# JSON numbers are floats. Array membership requires matching Variant types.
			if not (road[2] is int or road[2] is float) or (road[2] != 1 and road[2] != 2):
				continue
			if not (road[0] is int or road[0] is float) or not (road[1] is int or road[1] is float):
				continue
			var cell := Vector2i(int(road[0]), int(road[1]))
			if not scene.occupancy.has(cell) and scene.get_terrain_at(cell) != 1:
				scene.surfaces[cell] = {"type": "stone_road" if road[2] == 2 else "dirt_road", "bridge_id": 0}
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("surfaces") is Dictionary:
			var raw_s: Dictionary = exts["surfaces"]
			scene.next_bridge_id = maxi(1, int(raw_s.get("next_bridge_id", 1)))
			if raw_s.get("items") is Array:
				for item in raw_s["items"]:
					if not (item is Dictionary):
						continue
					var stype: String = str(item.get("type", ""))
					if not SurfaceRules.is_valid_surface(stype) or stype == "bridge":
						continue
					var c := Vector2i(int(item.get("cx", 0)), int(item.get("cy", 0)))
					if int(scene.occupancy.get(c, 0)) > 0:
						had_conflict = true
						continue
					scene.surfaces[c] = {"type": stype, "bridge_id": 0}
			if raw_s.get("bridges") is Array:
				for br in raw_s["bridges"]:
					if not (br is Dictionary):
						continue
					var bid: int = int(br.get("id", 0))
					if bid <= 0:
						bid = scene.next_bridge_id
						scene.next_bridge_id += 1
					scene.next_bridge_id = maxi(scene.next_bridge_id, bid + 1)
					var s := Vector2i(int(br.get("ax", 0)), int(br.get("ay", 0)))
					var e := Vector2i(int(br.get("bx", 0)), int(br.get("by", 0)))
					var wcells: Array[Vector2i] = []
					var conflict_br: bool = false
					if br.get("cells") is Array:
						for wc in br["cells"]:
							if wc is Array and (wc as Array).size() == 2:
								var wcv := Vector2i(int(wc[0]), int(wc[1]))
								if int(scene.occupancy.get(wcv, 0)) > 0:
									conflict_br = true
								else:
									wcells.append(wcv)
					if conflict_br:
						had_conflict = true
					if not wcells.is_empty():
						scene.bridges[bid] = {"id": bid, "start": s, "end": e, "water_cells": wcells}
						for wcv in wcells:
							scene.surfaces[wcv] = {"type": "bridge", "bridge_id": bid}
	scene.surface_version += 1
	if had_conflict:
		push_warning("PixelTown: 读档发现地表与建筑格冲突，已保留建筑并跳过冲突地表格。")
		scene.show_alert("读档发现地表与建筑位置冲突，已保留建筑。", Color(1.0, 0.78, 0.36), 4.0)
