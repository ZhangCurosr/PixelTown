extends Node2D

# 4-bit cardinal connection bitmask: N=1, E=2, S=4, W=8
const MASK_N: int = 1
const MASK_E: int = 2
const MASK_S: int = 4
const MASK_W: int = 8

var neighbor_mask: int = 0
var wall_level: int = 1


func update_wall(p_mask: int, p_level: int = 1) -> void:
	neighbor_mask = p_mask
	wall_level = clampi(p_level, 1, 3)
	queue_redraw()


func _draw() -> void:
	var half: float = float(GameData.TILE_SIZE) * 0.5 # 24.0
	var has_n: bool = (neighbor_mask & MASK_N) != 0
	var has_e: bool = (neighbor_mask & MASK_E) != 0
	var has_s: bool = (neighbor_mask & MASK_S) != 0
	var has_w: bool = (neighbor_mask & MASK_W) != 0

	# Pixel-art palette matched to bld_wall.png (mossy stone foundation + wooden palisade / reinforced battlements)
	var col_outline := Color(0.14, 0.10, 0.08, 1.0)
	var col_shadow := Color(0.0, 0.0, 0.0, 0.30)
	var col_stone_dark := Color(0.32, 0.30, 0.28, 1.0)
	var col_stone_mid := Color(0.50, 0.47, 0.40, 1.0)
	var col_stone_top := Color(0.69, 0.65, 0.54, 1.0)
	var col_moss := Color(0.36, 0.49, 0.28, 1.0)
	var col_wood_dark := Color(0.38, 0.19, 0.09, 1.0)
	var col_wood_mid := Color(0.56, 0.31, 0.14, 1.0)
	var col_wood_light := Color(0.70, 0.42, 0.20, 1.0)
	var col_iron := Color(0.42, 0.48, 0.56, 1.0)
	var col_gold := Color(0.92, 0.76, 0.32, 1.0)

	if wall_level == 2:
		col_stone_dark = Color(0.28, 0.30, 0.34, 1.0)
		col_stone_mid = Color(0.48, 0.51, 0.55, 1.0)
		col_stone_top = Color(0.70, 0.73, 0.76, 1.0)
	elif wall_level >= 3:
		col_stone_dark = Color(0.22, 0.25, 0.32, 1.0)
		col_stone_mid = Color(0.42, 0.47, 0.56, 1.0)
		col_stone_top = Color(0.72, 0.76, 0.84, 1.0)

	# Ground drop shadow
	draw_rect(Rect2(-15, 6, 30, 12), col_shadow)
	if has_w:
		draw_rect(Rect2(-half, 6, half - 10, 11), col_shadow)
	if has_e:
		draw_rect(Rect2(10, 6, half - 10, 11), col_shadow)
	if has_s:
		draw_rect(Rect2(-11, 10, 22, half - 10), col_shadow)

	# --- 1. NORTH ARM (drawn behind center so Y-depth reads cleanly) ---
	if has_n:
		_draw_vertical_segment(
			-half, -4.0,
			col_outline, col_stone_dark, col_stone_mid, col_stone_top, col_moss,
			col_wood_dark, col_wood_mid, col_wood_light, col_iron, col_gold
		)

	# --- 2. WEST & EAST ARMS ---
	if has_w:
		_draw_horizontal_segment(
			-half, -6.0,
			col_outline, col_stone_dark, col_stone_mid, col_stone_top, col_moss,
			col_wood_dark, col_wood_mid, col_wood_light, col_iron, col_gold
		)
	if has_e:
		_draw_horizontal_segment(
			6.0, half,
			col_outline, col_stone_dark, col_stone_mid, col_stone_top, col_moss,
			col_wood_dark, col_wood_mid, col_wood_light, col_iron, col_gold
		)

	# --- 3. CENTER HUB / PILLAR ---
	var is_straight_h := has_w and has_e and not has_n and not has_s
	var is_straight_v := has_n and has_s and not has_w and not has_e
	if is_straight_h:
		_draw_horizontal_segment(
			-8.0, 8.0,
			col_outline, col_stone_dark, col_stone_mid, col_stone_top, col_moss,
			col_wood_dark, col_wood_mid, col_wood_light, col_iron, col_gold
		)
	elif is_straight_v:
		_draw_vertical_segment(
			-8.0, 10.0,
			col_outline, col_stone_dark, col_stone_mid, col_stone_top, col_moss,
			col_wood_dark, col_wood_mid, col_wood_light, col_iron, col_gold
		)
	else:
		# Corner, T-junction, 4-way, endpoint, or isolated wall -> sturdy stone bastion post
		_draw_bastion_hub(
			col_outline, col_stone_dark, col_stone_mid, col_stone_top, col_moss,
			col_wood_dark, col_wood_mid, col_wood_light, col_iron, col_gold
		)

	# --- 4. SOUTH ARM (drawn in front of center hub) ---
	if has_s:
		_draw_vertical_segment(
			4.0, half,
			col_outline, col_stone_dark, col_stone_mid, col_stone_top, col_moss,
			col_wood_dark, col_wood_mid, col_wood_light, col_iron, col_gold
		)


func _draw_horizontal_segment(
	x0: float, x1: float,
	col_outline: Color, col_stone_dark: Color, col_stone_mid: Color, col_stone_top: Color, col_moss: Color,
	col_wood_dark: Color, col_wood_mid: Color, col_wood_light: Color, col_iron: Color, col_gold: Color
) -> void:
	var w := x1 - x0
	if w <= 0.5:
		return
	# Stone wall body (y = -8..12)
	draw_rect(Rect2(x0, -10.0, w, 24.0), col_outline)
	draw_rect(Rect2(x0, -8.0, w, 5.0), col_stone_top)
	draw_rect(Rect2(x0, -3.0, w, 10.0), col_stone_mid)
	draw_rect(Rect2(x0, 7.0, w, 5.0), col_stone_dark)

	# Mortar lines & moss accents
	var bx := x0 + 4.0
	var idx := 0
	while bx < x1 - 3.0:
		draw_rect(Rect2(bx, -2.0, 1.5, 4.0), col_stone_dark)
		draw_rect(Rect2(bx + 4.0, 3.0, 1.5, 4.0), col_stone_dark)
		if idx % 2 == 0 and wall_level == 1:
			draw_rect(Rect2(bx + 1.0, 2.0, 3.0, 3.0), col_moss)
		bx += 10.0
		idx += 1

	# Top fortification: Lv1 wooden palisade stakes; Lv2/3 stone crenellations
	if wall_level == 1:
		var sx := x0 + 2.0
		while sx < x1 - 3.0:
			draw_rect(Rect2(sx - 1.0, -20.0, 6.0, 13.0), col_outline)
			draw_rect(Rect2(sx, -18.0, 4.0, 11.0), col_wood_mid)
			draw_rect(Rect2(sx, -19.0, 2.0, 10.0), col_wood_light)
			sx += 6.0
		# Horizontal timber crossbeam
		draw_rect(Rect2(x0, -14.0, w, 4.0), col_outline)
		draw_rect(Rect2(x0, -13.0, w, 2.0), col_wood_dark)
	else:
		var mx := x0 + 1.0
		while mx < x1 - 4.0:
			draw_rect(Rect2(mx, -18.0, 8.0, 10.0), col_outline)
			draw_rect(Rect2(mx + 1.0, -17.0, 6.0, 8.0), col_stone_top)
			if wall_level >= 3:
				draw_rect(Rect2(mx + 2.0, -16.0, 4.0, 2.0), col_gold)
			else:
				draw_rect(Rect2(mx + 1.0, -12.0, 6.0, 2.0), col_iron)
			mx += 11.0


func _draw_vertical_segment(
	y0: float, y1: float,
	col_outline: Color, col_stone_dark: Color, col_stone_mid: Color, col_stone_top: Color, col_moss: Color,
	col_wood_dark: Color, col_wood_mid: Color, col_wood_light: Color, col_iron: Color, col_gold: Color
) -> void:
	var h := y1 - y0
	if h <= 0.5:
		return
	# Vertical stone wall (x = -11..11)
	draw_rect(Rect2(-12.0, y0, 24.0, h), col_outline)
	draw_rect(Rect2(-10.0, y0, 4.0, h), col_stone_dark)
	draw_rect(Rect2(-6.0, y0, 12.0, h), col_stone_top)
	draw_rect(Rect2(6.0, y0, 4.0, h), col_stone_mid)

	# Horizontal stone courses & wooden/iron spine
	var by := y0 + 3.0
	var idx := 0
	while by < y1 - 3.0:
		draw_rect(Rect2(-10.0, by, 20.0, 1.5), col_stone_dark)
		if wall_level == 1:
			draw_rect(Rect2(-4.0, by - 2.0, 8.0, 4.0), col_outline)
			draw_rect(Rect2(-3.0, by - 1.0, 6.0, 2.5), col_wood_mid)
			draw_rect(Rect2(-2.0, by - 1.0, 2.0, 2.0), col_wood_light)
			if idx % 2 == 1:
				draw_rect(Rect2(6.0, by + 1.0, 3.0, 3.0), col_moss)
		else:
			var accent := col_gold if wall_level >= 3 else col_iron
			draw_rect(Rect2(-5.0, by - 1.0, 10.0, 3.0), accent)
		by += 7.0
		idx += 1


func _draw_bastion_hub(
	col_outline: Color, col_stone_dark: Color, col_stone_mid: Color, col_stone_top: Color, col_moss: Color,
	col_wood_dark: Color, col_wood_mid: Color, col_wood_light: Color, col_iron: Color, col_gold: Color
) -> void:
	# Sturdy square stone pillar / corner bastion
	draw_rect(Rect2(-15.0, -13.0, 30.0, 28.0), col_outline)
	draw_rect(Rect2(-13.0, -11.0, 26.0, 7.0), col_stone_top)
	draw_rect(Rect2(-13.0, -4.0, 26.0, 11.0), col_stone_mid)
	draw_rect(Rect2(-13.0, 7.0, 26.0, 6.0), col_stone_dark)

	# Brick joints & moss
	draw_rect(Rect2(-5.0, -3.0, 1.5, 5.0), col_stone_dark)
	draw_rect(Rect2(5.0, -3.0, 1.5, 5.0), col_stone_dark)
	draw_rect(Rect2(0.0, 2.0, 1.5, 5.0), col_stone_dark)
	if wall_level == 1:
		draw_rect(Rect2(-10.0, 2.0, 4.0, 3.0), col_moss)
		draw_rect(Rect2(6.0, 3.0, 4.0, 3.0), col_moss)
		# Corner wooden palisade posts
		for px in [-10.0, -4.0, 2.0, 8.0]:
			draw_rect(Rect2(px - 1.0, -23.0, 6.0, 13.0), col_outline)
			draw_rect(Rect2(px, -21.0, 4.0, 11.0), col_wood_mid)
			draw_rect(Rect2(px, -22.0, 2.0, 9.0), col_wood_light)
		draw_rect(Rect2(-13.0, -15.0, 26.0, 4.0), col_outline)
		draw_rect(Rect2(-12.0, -14.0, 24.0, 2.0), col_wood_dark)
	else:
		# Reinforced stone tower cap / battlements
		draw_rect(Rect2(-14.0, -22.0, 28.0, 12.0), col_outline)
		draw_rect(Rect2(-12.0, -20.0, 24.0, 8.0), col_stone_top)
		# Crenellation notches
		draw_rect(Rect2(-5.0, -22.0, 4.0, 5.0), col_outline)
		draw_rect(Rect2(3.0, -22.0, 4.0, 5.0), col_outline)
		var trim := col_gold if wall_level >= 3 else col_iron
		draw_rect(Rect2(-12.0, -14.0, 24.0, 3.0), trim)
		if wall_level >= 3:
			draw_rect(Rect2(-3.0, -10.0, 6.0, 6.0), col_gold)
