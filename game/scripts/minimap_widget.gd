# Godot 4.8 GDScript UI widget (no external dependencies)
# Purpose: Interactive pixel minimap in the bottom-right HUD showing terrain, roads,
# territory, buildings, units, raids, and a toggleable resource-vein radar layer.
# Reads world state from GameController; mutates camera.position on click/drag.
class_name MinimapWidget
extends PanelContainer

const MAP_TILES: int = 76
const DISPLAY_PX: int = 152
const REFRESH_INTERVAL_SEC: float = 0.25

var controller: Node = null
var layer_mode: int = 0 # 0 = terrain/town, 1 = resource radar
var is_collapsed: bool = false

var _img: Image = null
var _tex: ImageTexture = null
var _map_rect: TextureRect = null
var _mode_btn: Button = null
var _collapse_btn: Button = null
var _body_vb: VBoxContainer = null
var _legend_lbl: Label = null
var _center_cell: Vector2i = Vector2i.ZERO
var _refresh_accum: float = 0.0
var _is_dragging_map: bool = false


func setup(p_controller: Node) -> void:
	controller = p_controller
	_build_ui()
	_refresh_accum = REFRESH_INTERVAL_SEC


func force_refresh() -> void:
	_refresh_accum = 0.0
	_refresh_map()


func _build_ui() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	offset_right = -12
	offset_bottom = -12
	UITheme.style_panel(self, "hud_island")

	var root_vb := VBoxContainer.new()
	root_vb.add_theme_constant_override("separation", 4)
	add_child(root_vb)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 4)
	root_vb.add_child(hdr)

	var title := Label.new()
	title.text = "小地图"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 11)
	title.add_theme_color_override("font_color", Color(0.96, 0.88, 0.64))
	hdr.add_child(title)

	_mode_btn = Button.new()
	_mode_btn.text = "地貌"
	_mode_btn.custom_minimum_size = Vector2(44, 20)
	_mode_btn.focus_mode = Control.FOCUS_NONE
	_mode_btn.add_theme_font_size_override("font_size", 10)
	UITheme.style_button(_mode_btn, "hud_btn")
	_mode_btn.pressed.connect(_on_toggle_mode)
	hdr.add_child(_mode_btn)

	_collapse_btn = Button.new()
	_collapse_btn.text = "−"
	_collapse_btn.custom_minimum_size = Vector2(22, 20)
	_collapse_btn.focus_mode = Control.FOCUS_NONE
	_collapse_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(_collapse_btn, "hud_ghost")
	_collapse_btn.pressed.connect(_on_toggle_collapse)
	hdr.add_child(_collapse_btn)

	_body_vb = VBoxContainer.new()
	_body_vb.add_theme_constant_override("separation", 3)
	root_vb.add_child(_body_vb)

	_img = Image.create(MAP_TILES, MAP_TILES, false, Image.FORMAT_RGBA8)
	_img.fill(Color(0.10, 0.14, 0.10, 1.0))
	_tex = ImageTexture.create_from_image(_img)

	var frame := PanelContainer.new()
	UITheme.style_panel(frame, "hud_chip")
	_body_vb.add_child(frame)

	_map_rect = TextureRect.new()
	_map_rect.texture = _tex
	_map_rect.custom_minimum_size = Vector2(DISPLAY_PX, DISPLAY_PX)
	_map_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_map_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_map_rect.mouse_filter = Control.MOUSE_FILTER_STOP
	_map_rect.gui_input.connect(_on_map_gui_input)
	frame.add_child(_map_rect)

	_legend_lbl = Label.new()
	_legend_lbl.text = "绿林 · 灰石 · 蓝铁 · 金矿 · 青晶"
	_legend_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_legend_lbl.add_theme_font_size_override("font_size", 9)
	_legend_lbl.add_theme_color_override("font_color", Color(0.84, 0.80, 0.68))
	_legend_lbl.visible = false
	_body_vb.add_child(_legend_lbl)


func _on_toggle_mode() -> void:
	layer_mode = 1 - layer_mode
	_mode_btn.text = "资源" if layer_mode == 1 else "地貌"
	UITheme.style_button(_mode_btn, "hud_btn_active" if layer_mode == 1 else "hud_btn")
	_legend_lbl.visible = (layer_mode == 1)
	SfxManager.play_sfx("click", 0.04, -4.0)
	_refresh_map()


func _on_toggle_collapse() -> void:
	is_collapsed = not is_collapsed
	_body_vb.visible = not is_collapsed
	_mode_btn.visible = not is_collapsed
	_collapse_btn.text = "+" if is_collapsed else "−"
	SfxManager.play_sfx("click", 0.04, -4.0)
	if not is_collapsed:
		_refresh_map()


func _on_map_gui_input(event: InputEvent) -> void:
	if controller == null or controller.camera == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_is_dragging_map = event.pressed
		if event.pressed:
			_pan_camera_to_local(event.position)
		_map_rect.accept_event()
	elif event is InputEventMouseMotion and _is_dragging_map:
		_pan_camera_to_local(event.position)
		_map_rect.accept_event()


func _pan_camera_to_local(local_pos: Vector2) -> void:
	var rect_sz := _map_rect.size
	if rect_sz.x <= 1.0 or rect_sz.y <= 1.0:
		return
	var nx := clampf(local_pos.x / rect_sz.x, 0.0, 1.0)
	var ny := clampf(local_pos.y / rect_sz.y, 0.0, 1.0)
	var half := float(MAP_TILES) * 0.5
	var target_cx := float(_center_cell.x) - half + nx * float(MAP_TILES)
	var target_cy := float(_center_cell.y) - half + ny * float(MAP_TILES)
	var ts := float(GameData.TILE_SIZE)
	controller.camera.position = Vector2(target_cx * ts, target_cy * ts)
	_refresh_map()


func _process(delta: float) -> void:
	if is_collapsed or controller == null or controller.camera == null:
		return
	_refresh_accum += delta
	if _refresh_accum >= REFRESH_INTERVAL_SEC:
		_refresh_accum = 0.0
		_refresh_map()


func _set_px_safe(x: int, y: int, col: Color) -> void:
	if x >= 0 and x < MAP_TILES and y >= 0 and y < MAP_TILES:
		_img.set_pixel(x, y, col)


func _terrain_color(btype: int, unlocked: bool) -> Color:
	var col: Color
	if layer_mode == 1:
		match btype:
			1: col = Color(0.18, 0.54, 0.76)
			2: col = Color(0.32, 0.31, 0.29)
			3: col = Color(0.42, 0.36, 0.26)
			4: col = Color(0.22, 0.28, 0.42)
			5: col = Color(0.38, 0.24, 0.20)
			_: col = Color(0.24, 0.34, 0.18)
	else:
		match btype:
			1: col = Color(0.16, 0.56, 0.76)
			2: col = Color(0.50, 0.48, 0.44)
			3: col = Color(0.72, 0.61, 0.41)
			4: col = Color(0.26, 0.37, 0.54)
			5: col = Color(0.49, 0.30, 0.22)
			_: col = Color(0.38, 0.56, 0.24)
	if not unlocked:
		return col.darkened(0.46)
	return col


func _resource_color(rtype: String) -> Color:
	match rtype:
		"wood": return Color(0.20, 0.80, 0.34)
		"berry": return Color(0.94, 0.28, 0.38)
		"stone": return Color(0.74, 0.72, 0.68)
		"ore": return Color(0.48, 0.70, 0.94)
		"gold_ore": return Color(1.0, 0.84, 0.24)
		"crystal": return Color(0.24, 0.96, 1.0)
		_: return Color(0.85, 0.85, 0.85)


func _refresh_map() -> void:
	if controller == null or controller.camera == null or controller.noise_elev == null or _img == null:
		return
	var ts := float(GameData.TILE_SIZE)
	var cam_pos: Vector2 = controller.camera.position
	_center_cell = Vector2i(int(floor(cam_pos.x / ts)), int(floor(cam_pos.y / ts)))
	var half := MAP_TILES / 2
	var min_c := _center_cell.x - half
	var min_r := _center_cell.y - half
	var unlocked_mask := PackedByteArray()
	unlocked_mask.resize(MAP_TILES * MAP_TILES)

	# 1. Base terrain + territory fog + roads
	for my in range(MAP_TILES):
		var r := min_r + my
		for mx in range(MAP_TILES):
			var c := min_c + mx
			var cell := Vector2i(c, r)
			var is_un: bool = bool(controller.is_cell_unlocked(cell))
			unlocked_mask[my * MAP_TILES + mx] = 1 if is_un else 0
			var btype: int = int(controller.get_terrain_at(cell))
			var col := _terrain_color(btype, is_un)
			if layer_mode == 0 and btype != 1:
				var rtier: int = int(controller.get_road_at(cell))
				if rtier == 1:
					col = Color(0.82, 0.67, 0.43)
				elif rtier >= 2:
					col = Color(0.84, 0.82, 0.78)
			_img.set_pixel(mx, my, col)

	# 2. Crisp territory frontier border
	var border_col := Color(0.38, 0.90, 0.74, 1.0)
	for my in range(1, MAP_TILES - 1):
		for mx in range(1, MAP_TILES - 1):
			if unlocked_mask[my * MAP_TILES + mx] == 0:
				continue
			var edge := (
				unlocked_mask[my * MAP_TILES + (mx - 1)] == 0
				or unlocked_mask[my * MAP_TILES + (mx + 1)] == 0
				or unlocked_mask[(my - 1) * MAP_TILES + mx] == 0
				or unlocked_mask[(my + 1) * MAP_TILES + mx] == 0
			)
			if edge:
				_img.set_pixel(mx, my, border_col)

	# 3. Resource radar layer (or subtle forest dots in terrain mode)
	for rn in controller.resource_nodes.values():
		var rcell: Vector2i = rn["cell"]
		var rx := rcell.x - min_c
		var ry := rcell.y - min_r
		if rx < 0 or rx >= MAP_TILES or ry < 0 or ry >= MAP_TILES:
			continue
		var rtype := str(rn["type"])
		if layer_mode == 1:
			_img.set_pixel(rx, ry, _resource_color(rtype))
		elif rtype == "wood":
			var is_un := unlocked_mask[ry * MAP_TILES + rx] == 1
			_img.set_pixel(rx, ry, Color(0.22, 0.44, 0.16) if is_un else Color(0.12, 0.24, 0.10))

	# 4. Buildings, Hero, Villagers & Raid Enemies
	for b in controller.buildings.values():
		var bcell: Vector2i = b["cell"]
		var bx := bcell.x - min_c
		var by := bcell.y - min_r
		if bx < 0 or bx >= MAP_TILES or by < 0 or by >= MAP_TILES:
			continue
		var btype := str(b["type"])
		if btype == "campfire":
			_set_px_safe(bx, by, Color(1.0, 0.62, 0.18))
			_set_px_safe(bx + 1, by, Color(1.0, 0.78, 0.30))
		elif btype == "wall":
			_img.set_pixel(bx, by, Color(0.76, 0.72, 0.64))
		else:
			_img.set_pixel(bx, by, Color(0.96, 0.84, 0.36))

	if layer_mode == 0:
		for v in controller.villagers:
			if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
				continue
			var vx := int(floor(v.position.x / ts)) - min_c
			var vy := int(floor(v.position.y / ts)) - min_r
			_set_px_safe(vx, vy, Color(0.98, 0.96, 0.88))

		if controller.hero != null and is_instance_valid(controller.hero) and not bool(controller.hero.is_downed):
			var hx := int(floor(controller.hero.position.x / ts)) - min_c
			var hy := int(floor(controller.hero.position.y / ts)) - min_r
			_set_px_safe(hx, hy, Color(0.45, 0.96, 1.0))

	for e in controller.enemies:
		if not is_instance_valid(e) or e.is_queued_for_deletion():
			continue
		var ex := int(floor(e.position.x / ts)) - min_c
		var ey := int(floor(e.position.y / ts)) - min_r
		var red := Color(1.0, 0.24, 0.24)
		_set_px_safe(ex, ey, red)
		_set_px_safe(ex + 1, ey, red)
		_set_px_safe(ex, ey + 1, red)

	# 5. Camera viewport box
	var vp := get_viewport_rect().size
	var cam_zoom: float = maxf(0.25, controller.camera.zoom.x)
	var half_w_tiles := int(round((vp.x * 0.5) / (ts * cam_zoom)))
	var half_h_tiles := int(round((vp.y * 0.5) / (ts * cam_zoom)))
	var x0 := clampi(half - half_w_tiles, 0, MAP_TILES - 1)
	var x1 := clampi(half + half_w_tiles, 0, MAP_TILES - 1)
	var y0 := clampi(half - half_h_tiles, 0, MAP_TILES - 1)
	var y1 := clampi(half + half_h_tiles, 0, MAP_TILES - 1)
	var box_col := Color(1.0, 0.96, 0.82, 0.92)
	for x in range(x0, x1 + 1):
		_set_px_safe(x, y0, box_col)
		_set_px_safe(x, y1, box_col)
	for y in range(y0, y1 + 1):
		_set_px_safe(x0, y, box_col)
		_set_px_safe(x1, y, box_col)

	_tex.update(_img)
