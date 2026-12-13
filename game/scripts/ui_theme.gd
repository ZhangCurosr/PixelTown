class_name UITheme
extends RefCounted

const TEX_PANEL_WOOD := "res://assets/ui/panel_wood_frame.png"
const TEX_PANEL_STONE := "res://assets/ui/panel_stone_frame.png"
const TEX_PANEL_CARD := "res://assets/ui/panel_card_inner.png"
const TEX_PANEL_ALERT := "res://assets/ui/panel_alert_frame.png"
const TEX_PANEL_PILL := "res://assets/ui/panel_pill_dark.png"
const TEX_RIBBON := "res://assets/ui/title_ribbon.png"
const TEX_DIVIDER := "res://assets/ui/divider_ornate.png"
const TEX_PB_BG := "res://assets/ui/progress_bg.png"
const TEX_PB_FILL := "res://assets/ui/progress_fill.png"

static var _tex_cache: Dictionary = {}
static var _sb_cache: Dictionary = {}
static var _empty_sb: StyleBoxEmpty = null


static func _load_tex(path: String) -> Texture2D:
	if _tex_cache.has(path):
		return _tex_cache[path]
	var tex: Texture2D = load(path)
	_tex_cache[path] = tex
	return tex


static func _get_empty_sb() -> StyleBoxEmpty:
	if _empty_sb == null:
		_empty_sb = StyleBoxEmpty.new()
	return _empty_sb


static func _make_tex_sb(
	path: String,
	margin_h: float,
	margin_v: float,
	pad_l: float,
	pad_t: float,
	pad_r: float,
	pad_b: float
) -> StyleBoxTexture:
	var key := "%s|%.1f|%.1f|%.1f|%.1f|%.1f|%.1f" % [path, margin_h, margin_v, pad_l, pad_t, pad_r, pad_b]
	if _sb_cache.has(key):
		return _sb_cache[key]
	var sb := StyleBoxTexture.new()
	sb.texture = _load_tex(path)
	sb.texture_margin_left = margin_h
	sb.texture_margin_right = margin_h
	sb.texture_margin_top = margin_v
	sb.texture_margin_bottom = margin_v
	sb.content_margin_left = pad_l
	sb.content_margin_right = pad_r
	sb.content_margin_top = pad_t
	sb.content_margin_bottom = pad_b
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	_sb_cache[key] = sb
	return sb


static func build_theme() -> Theme:
	var theme := Theme.new()
	var font: Font = load("res://assets/fonts/default_font.tres")
	theme.default_font = font
	var is_touch := DisplayServer.is_touchscreen_available()
	theme.default_font_size = 17 if is_touch else 14

	# Default PanelContainer: carved dark oak & brass riveted frame
	var panel_sb := _make_tex_sb(TEX_PANEL_WOOD, 14, 14, 14, 12, 14, 12)
	theme.set_stylebox("panel", "PanelContainer", panel_sb)

	# Default Button: tactile beveled wood & brass button
	var btn_normal := _make_tex_sb("res://assets/ui/btn_wood_normal.png", 10, 10, 12, 6, 12, 8)
	var btn_hover := _make_tex_sb("res://assets/ui/btn_wood_hover.png", 10, 10, 12, 6, 12, 8)
	var btn_pressed := _make_tex_sb("res://assets/ui/btn_wood_pressed.png", 10, 10, 12, 8, 12, 6)
	var btn_disabled := _make_tex_sb("res://assets/ui/btn_wood_disabled.png", 10, 10, 12, 6, 12, 8)

	theme.set_stylebox("normal", "Button", btn_normal)
	theme.set_stylebox("hover", "Button", btn_hover)
	theme.set_stylebox("pressed", "Button", btn_pressed)
	theme.set_stylebox("disabled", "Button", btn_disabled)
	theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())

	theme.set_color("font_color", "Button", Color(0.98, 0.94, 0.85, 1.0))
	theme.set_color("font_hover_color", "Button", Color(1.0, 0.97, 0.78, 1.0))
	theme.set_color("font_pressed_color", "Button", Color(0.92, 0.88, 0.76, 1.0))
	theme.set_color("font_disabled_color", "Button", Color(0.56, 0.52, 0.48, 0.85))
	theme.set_color("font_outline_color", "Button", Color(0.09, 0.05, 0.02, 0.92))
	theme.set_constant("outline_size", "Button", 2)

	# Label defaults with subtle drop shadow for crisp legibility over textured panels
	theme.set_color("font_color", "Label", Color(0.97, 0.94, 0.86, 1.0))
	theme.set_color("font_shadow_color", "Label", Color(0.05, 0.03, 0.02, 0.82))
	theme.set_constant("shadow_offset_x", "Label", 1)
	theme.set_constant("shadow_offset_y", "Label", 2)

	# ProgressBar
	var pb_bg := _make_tex_sb(TEX_PB_BG, 4, 4, 2, 2, 2, 2)
	var pb_fill := _make_tex_sb(TEX_PB_FILL, 4, 4, 2, 2, 2, 2)
	theme.set_stylebox("background", "ProgressBar", pb_bg)
	theme.set_stylebox("fill", "ProgressBar", pb_fill)

	# Sleek medieval scrollbars for horizontal build dock & lists
	var sb_track := StyleBoxFlat.new()
	sb_track.bg_color = Color(0.11, 0.08, 0.06, 0.85)
	sb_track.set_corner_radius_all(3)
	sb_track.content_margin_top = 3
	sb_track.content_margin_bottom = 3
	var sb_grab := StyleBoxFlat.new()
	sb_grab.bg_color = Color(0.58, 0.43, 0.24, 0.95)
	sb_grab.border_color = Color(0.86, 0.68, 0.36, 0.9)
	sb_grab.set_border_width_all(1)
	sb_grab.set_corner_radius_all(3)
	var sb_grab_hl := sb_grab.duplicate()
	sb_grab_hl.bg_color = Color(0.76, 0.58, 0.32, 1.0)
	theme.set_stylebox("scroll", "HScrollBar", sb_track)
	theme.set_stylebox("grabber", "HScrollBar", sb_grab)
	theme.set_stylebox("grabber_highlight", "HScrollBar", sb_grab_hl)
	theme.set_stylebox("grabber_pressed", "HScrollBar", sb_grab_hl)
	theme.set_stylebox("scroll", "VScrollBar", sb_track)
	theme.set_stylebox("grabber", "VScrollBar", sb_grab)
	theme.set_stylebox("grabber_highlight", "VScrollBar", sb_grab_hl)
	theme.set_stylebox("grabber_pressed", "VScrollBar", sb_grab_hl)

	return theme


static func _make_flat_sb(
	bg: Color,
	border: Color,
	border_w: int,
	radius: int,
	pad_l: float,
	pad_t: float,
	pad_r: float,
	pad_b: float,
	shadow_sz: int = 0
) -> StyleBoxFlat:
	var key := "flat|%s|%s|%d|%d|%.0f|%.0f|%.0f|%.0f|%d" % [bg.to_html(), border.to_html(), border_w, radius, pad_l, pad_t, pad_r, pad_b, shadow_sz]
	if _sb_cache.has(key):
		return _sb_cache[key]
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_l
	sb.content_margin_right = pad_r
	sb.content_margin_top = pad_t
	sb.content_margin_bottom = pad_b
	if shadow_sz > 0:
		sb.shadow_color = Color(0.0, 0.0, 0.0, 0.42)
		sb.shadow_size = shadow_sz
		sb.shadow_offset = Vector2(0, 2)
	_sb_cache[key] = sb
	return sb


static func style_panel(panel: PanelContainer, variant: String) -> void:
	if panel == null:
		return
	if panel.get_meta("_ui_variant", "") == variant:
		return
	panel.set_meta("_ui_variant", variant)
	var sb: StyleBox
	match variant:
		"hud_island":
			sb = _make_flat_sb(Color(0.11, 0.09, 0.07, 0.80), Color(0.56, 0.43, 0.25, 0.85), 2, 5, 10, 5, 10, 5, 4)
		"hud_drawer":
			sb = _make_flat_sb(Color(0.10, 0.08, 0.06, 0.90), Color(0.68, 0.52, 0.30, 0.92), 2, 6, 10, 8, 10, 8, 6)
		"hud_alert":
			sb = _make_flat_sb(Color(0.18, 0.08, 0.06, 0.88), Color(0.88, 0.46, 0.26, 0.92), 2, 6, 14, 7, 14, 7, 4)
		"hud_chip":
			sb = _make_flat_sb(Color(0.06, 0.05, 0.04, 0.50), Color(0.46, 0.36, 0.23, 0.48), 1, 4, 6, 3, 6, 3, 0)
		"title":
			sb = _make_tex_sb(TEX_PANEL_WOOD, 14, 14, 30, 24, 30, 22)
		"topbar":
			sb = _make_tex_sb(TEX_PANEL_WOOD, 14, 14, 12, 8, 12, 8)
		"dock":
			sb = _make_tex_sb(TEX_PANEL_WOOD, 14, 14, 12, 8, 12, 10)
		"modal":
			sb = _make_tex_sb(TEX_PANEL_WOOD, 14, 14, 22, 18, 22, 18)
		"stone":
			sb = _make_tex_sb(TEX_PANEL_STONE, 14, 14, 14, 12, 14, 12)
		"tooltip":
			sb = _make_tex_sb(TEX_PANEL_STONE, 14, 14, 16, 12, 16, 12)
		"card":
			sb = _make_tex_sb(TEX_PANEL_CARD, 12, 12, 12, 9, 12, 9)
		"pill":
			sb = _make_tex_sb(TEX_PANEL_PILL, 6, 6, 8, 3, 8, 4)
		"alert":
			sb = _make_tex_sb(TEX_PANEL_ALERT, 14, 14, 16, 10, 16, 10)
		"ribbon":
			sb = _make_tex_sb(TEX_RIBBON, 24, 8, 26, 6, 26, 6)
		_:
			sb = _make_tex_sb(TEX_PANEL_WOOD, 14, 14, 14, 12, 14, 12)
	panel.add_theme_stylebox_override("panel", sb)


static func style_button(btn: Button, variant: String) -> void:
	if btn == null:
		return
	if btn.get_meta("_ui_variant", "") == variant:
		return
	btn.set_meta("_ui_variant", variant)
	btn.modulate = Color.WHITE
	var pad_h := 12.0
	var pad_t := 6.0
	var pad_b := 8.0
	var prefix := "btn_wood"
	var outline_col := Color(0.09, 0.05, 0.02, 0.92)
	var outline_sz := 2
	var font_col := Color(0.98, 0.94, 0.85, 1.0)
	var hover_col := Color(1.0, 0.98, 0.80, 1.0)

	match variant:
		"hud_btn":
			btn.add_theme_stylebox_override("normal", _make_flat_sb(Color(0.17, 0.14, 0.10, 0.86), Color(0.48, 0.37, 0.23, 0.78), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("hover", _make_flat_sb(Color(0.26, 0.21, 0.15, 0.94), Color(0.76, 0.60, 0.34, 0.92), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("pressed", _make_flat_sb(Color(0.12, 0.10, 0.07, 0.96), Color(0.62, 0.48, 0.28, 0.90), 1, 4, 9, 5, 9, 4))
			btn.add_theme_stylebox_override("disabled", _make_flat_sb(Color(0.12, 0.10, 0.09, 0.55), Color(0.32, 0.28, 0.24, 0.45), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			btn.add_theme_color_override("font_color", Color(0.95, 0.92, 0.84, 1.0))
			btn.add_theme_color_override("font_hover_color", Color(1.0, 0.97, 0.82, 1.0))
			btn.add_theme_color_override("font_outline_color", Color(0.06, 0.04, 0.02, 0.88))
			btn.add_theme_constant_override("outline_size", 1)
			return
		"hud_btn_active":
			btn.add_theme_stylebox_override("normal", _make_flat_sb(Color(0.52, 0.38, 0.14, 0.92), Color(0.94, 0.76, 0.36, 0.96), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("hover", _make_flat_sb(Color(0.62, 0.46, 0.18, 0.96), Color(1.0, 0.86, 0.48, 1.0), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("pressed", _make_flat_sb(Color(0.42, 0.30, 0.11, 0.96), Color(0.86, 0.68, 0.30, 0.95), 1, 4, 9, 5, 9, 4))
			btn.add_theme_stylebox_override("disabled", _make_flat_sb(Color(0.24, 0.20, 0.15, 0.55), Color(0.42, 0.36, 0.26, 0.45), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			btn.add_theme_color_override("font_color", Color(1.0, 0.98, 0.90, 1.0))
			btn.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 0.96, 1.0))
			btn.add_theme_color_override("font_outline_color", Color(0.14, 0.08, 0.02, 0.92))
			btn.add_theme_constant_override("outline_size", 2)
			return
		"hud_btn_primary":
			btn.add_theme_stylebox_override("normal", _make_flat_sb(Color(0.15, 0.42, 0.25, 0.92), Color(0.46, 0.86, 0.58, 0.90), 1, 4, 10, 4, 10, 5))
			btn.add_theme_stylebox_override("hover", _make_flat_sb(Color(0.20, 0.52, 0.31, 0.96), Color(0.60, 0.96, 0.70, 0.98), 1, 4, 10, 4, 10, 5))
			btn.add_theme_stylebox_override("pressed", _make_flat_sb(Color(0.12, 0.34, 0.20, 0.96), Color(0.38, 0.76, 0.50, 0.90), 1, 4, 10, 5, 10, 4))
			btn.add_theme_stylebox_override("disabled", _make_flat_sb(Color(0.14, 0.18, 0.15, 0.55), Color(0.28, 0.36, 0.30, 0.45), 1, 4, 10, 4, 10, 5))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			btn.add_theme_color_override("font_color", Color(0.96, 1.0, 0.95, 1.0))
			btn.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 0.92, 1.0))
			btn.add_theme_color_override("font_outline_color", Color(0.04, 0.14, 0.06, 0.92))
			btn.add_theme_constant_override("outline_size", 2)
			return
		"hud_btn_danger":
			btn.add_theme_stylebox_override("normal", _make_flat_sb(Color(0.48, 0.15, 0.13, 0.92), Color(0.92, 0.44, 0.38, 0.90), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("hover", _make_flat_sb(Color(0.58, 0.20, 0.16, 0.96), Color(1.0, 0.54, 0.46, 0.96), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("pressed", _make_flat_sb(Color(0.38, 0.11, 0.10, 0.96), Color(0.82, 0.36, 0.30, 0.90), 1, 4, 9, 5, 9, 4))
			btn.add_theme_stylebox_override("disabled", _make_flat_sb(Color(0.22, 0.14, 0.14, 0.55), Color(0.42, 0.28, 0.28, 0.45), 1, 4, 9, 4, 9, 5))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			btn.add_theme_color_override("font_color", Color(1.0, 0.95, 0.92, 1.0))
			btn.add_theme_color_override("font_hover_color", Color(1.0, 0.98, 0.94, 1.0))
			btn.add_theme_color_override("font_outline_color", Color(0.18, 0.03, 0.03, 0.92))
			btn.add_theme_constant_override("outline_size", 2)
			return
		"hud_ghost":
			btn.add_theme_stylebox_override("normal", _make_flat_sb(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 0, 4, 6, 3, 6, 3))
			btn.add_theme_stylebox_override("hover", _make_flat_sb(Color(0.28, 0.22, 0.16, 0.65), Color(0.68, 0.54, 0.32, 0.72), 1, 4, 6, 3, 6, 3))
			btn.add_theme_stylebox_override("pressed", _make_flat_sb(Color(0.18, 0.14, 0.10, 0.80), Color(0.58, 0.44, 0.26, 0.80), 1, 4, 6, 3, 6, 3))
			btn.add_theme_stylebox_override("disabled", _make_flat_sb(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), 0, 4, 6, 3, 6, 3))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			btn.add_theme_color_override("font_color", Color(0.95, 0.92, 0.84, 1.0))
			btn.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.78, 1.0))
			btn.add_theme_color_override("font_outline_color", Color(0.06, 0.04, 0.02, 0.85))
			btn.add_theme_constant_override("outline_size", 1)
			return
		"hud_card":
			btn.add_theme_stylebox_override("normal", _make_flat_sb(Color(0.14, 0.11, 0.08, 0.88), Color(0.46, 0.36, 0.22, 0.72), 1, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("hover", _make_flat_sb(Color(0.22, 0.18, 0.13, 0.95), Color(0.84, 0.68, 0.36, 0.95), 1, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("pressed", _make_flat_sb(Color(0.28, 0.22, 0.14, 0.98), Color(1.0, 0.84, 0.42, 1.0), 2, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("disabled", _make_flat_sb(Color(0.11, 0.09, 0.08, 0.60), Color(0.30, 0.26, 0.22, 0.45), 1, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			return
		"hud_card_selected":
			btn.add_theme_stylebox_override("normal", _make_flat_sb(Color(0.28, 0.22, 0.12, 0.96), Color(1.0, 0.84, 0.38, 1.0), 2, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("hover", _make_flat_sb(Color(0.32, 0.25, 0.14, 0.98), Color(1.0, 0.90, 0.50, 1.0), 2, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("pressed", _make_flat_sb(Color(0.26, 0.20, 0.11, 0.98), Color(1.0, 0.84, 0.38, 1.0), 2, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("disabled", _make_flat_sb(Color(0.14, 0.12, 0.10, 0.60), Color(0.40, 0.36, 0.28, 0.45), 1, 5, 6, 4, 6, 4))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			return
		"primary":
			prefix = "btn_primary"
			pad_h = 16.0
			pad_t = 8.0
			pad_b = 10.0
			outline_col = Color(0.05, 0.16, 0.08, 0.95)
			outline_sz = 3
			font_col = Color(0.98, 1.0, 0.94, 1.0)
			hover_col = Color(1.0, 1.0, 0.86, 1.0)
		"gold":
			prefix = "btn_gold"
			pad_h = 14.0
			pad_t = 7.0
			pad_b = 9.0
			outline_col = Color(0.20, 0.10, 0.02, 0.95)
			outline_sz = 3
			font_col = Color(1.0, 0.98, 0.90, 1.0)
			hover_col = Color(1.0, 1.0, 0.95, 1.0)
		"danger":
			prefix = "btn_danger"
			pad_h = 12.0
			pad_t = 6.0
			pad_b = 8.0
			outline_col = Color(0.22, 0.04, 0.04, 0.95)
			outline_sz = 3
			font_col = Color(1.0, 0.95, 0.90, 1.0)
			hover_col = Color(1.0, 0.98, 0.88, 1.0)
		"pill_active":
			prefix = "btn_primary"
			pad_h = 14.0
			pad_t = 6.0
			pad_b = 8.0
			outline_col = Color(0.05, 0.16, 0.08, 0.95)
			outline_sz = 2
			font_col = Color(0.98, 1.0, 0.94, 1.0)
		"pill_inactive":
			prefix = "btn_wood"
			pad_h = 14.0
			pad_t = 6.0
			pad_b = 8.0
			font_col = Color(0.86, 0.82, 0.74, 0.95)
		"tab_active":
			prefix = "btn_gold"
			pad_h = 14.0
			pad_t = 5.0
			pad_b = 7.0
			outline_col = Color(0.20, 0.10, 0.02, 0.95)
			outline_sz = 3
			font_col = Color(1.0, 0.98, 0.90, 1.0)
		"tab_inactive":
			prefix = "btn_wood"
			pad_h = 14.0
			pad_t = 5.0
			pad_b = 7.0
			font_col = Color(0.90, 0.86, 0.78, 0.95)
		"compact":
			prefix = "btn_wood"
			pad_h = 9.0
			pad_t = 4.0
			pad_b = 6.0
		"compact_active":
			prefix = "btn_gold"
			pad_h = 9.0
			pad_t = 4.0
			pad_b = 6.0
			outline_col = Color(0.20, 0.10, 0.02, 0.95)
			outline_sz = 2
		"compact_danger":
			prefix = "btn_danger"
			pad_h = 10.0
			pad_t = 4.0
			pad_b = 6.0
			outline_col = Color(0.22, 0.04, 0.04, 0.95)
			outline_sz = 2
		"close":
			prefix = "btn_danger"
			pad_h = 6.0
			pad_t = 3.0
			pad_b = 4.0
			outline_col = Color(0.22, 0.04, 0.04, 0.95)
			outline_sz = 2
		"card":
			btn.add_theme_stylebox_override("normal", _make_tex_sb("res://assets/ui/btn_card_normal.png", 10, 10, 6, 4, 6, 6))
			btn.add_theme_stylebox_override("hover", _make_tex_sb("res://assets/ui/btn_card_hover.png", 10, 10, 6, 4, 6, 6))
			btn.add_theme_stylebox_override("pressed", _make_tex_sb("res://assets/ui/btn_card_selected.png", 10, 10, 6, 5, 6, 5))
			btn.add_theme_stylebox_override("disabled", _make_tex_sb("res://assets/ui/btn_wood_disabled.png", 10, 10, 6, 4, 6, 6))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			return
		"card_selected":
			btn.add_theme_stylebox_override("normal", _make_tex_sb("res://assets/ui/btn_card_selected.png", 10, 10, 6, 4, 6, 6))
			btn.add_theme_stylebox_override("hover", _make_tex_sb("res://assets/ui/btn_card_selected.png", 10, 10, 6, 4, 6, 6))
			btn.add_theme_stylebox_override("pressed", _make_tex_sb("res://assets/ui/btn_card_selected.png", 10, 10, 6, 5, 6, 5))
			btn.add_theme_stylebox_override("disabled", _make_tex_sb("res://assets/ui/btn_wood_disabled.png", 10, 10, 6, 4, 6, 6))
			btn.add_theme_stylebox_override("focus", _get_empty_sb())
			return
		_:
			prefix = "btn_wood"

	var base_path := "res://assets/ui/" + prefix
	btn.add_theme_stylebox_override("normal", _make_tex_sb(base_path + "_normal.png", 10, 10, pad_h, pad_t, pad_h, pad_b))
	btn.add_theme_stylebox_override("hover", _make_tex_sb(base_path + "_hover.png", 10, 10, pad_h, pad_t, pad_h, pad_b))
	btn.add_theme_stylebox_override("pressed", _make_tex_sb(base_path + "_pressed.png", 10, 10, pad_h, pad_b, pad_h, pad_t))
	btn.add_theme_stylebox_override("disabled", _make_tex_sb("res://assets/ui/btn_wood_disabled.png", 10, 10, pad_h, pad_t, pad_h, pad_b))
	btn.add_theme_stylebox_override("focus", _get_empty_sb())
	btn.add_theme_color_override("font_color", font_col)
	btn.add_theme_color_override("font_hover_color", hover_col)
	btn.add_theme_color_override("font_outline_color", outline_col)
	btn.add_theme_constant_override("outline_size", outline_sz)


static func make_divider() -> TextureRect:
	var div := TextureRect.new()
	div.texture = load(TEX_DIVIDER)
	div.custom_minimum_size = Vector2(0, 14)
	div.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	div.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	div.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	div.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return div


static func style_title_label(lbl: Label, size: int, color: Color, outline: int = 4) -> void:
	if lbl == null:
		return
	lbl.add_theme_font_size_override("font_size", size)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0.10, 0.05, 0.02, 0.96))
	lbl.add_theme_constant_override("outline_size", outline)
	lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.65))
	lbl.add_theme_constant_override("shadow_offset_x", 2)
	lbl.add_theme_constant_override("shadow_offset_y", 3)
