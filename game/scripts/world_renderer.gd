extends Node2D

var controller: Node = null
var grass_tex: Texture2D = null
var anim_time: float = 0.0
var _smooth_ground_mod: Color = Color(0.94, 1.08, 0.90, 1.0)


func _ready() -> void:
	grass_tex = load("res://assets/backgrounds/tile_grass.png")


func _process(delta: float) -> void:
	anim_time += delta
	if controller != null:
		var season: Dictionary = GameData.SEASONS[controller.season_index]
		var target_mod: Color = season["ground_mod"]
		if controller.drought_timer > 0.0:
			target_mod = target_mod.lerp(Color(1.16, 0.94, 0.66, 1.0), 0.45)
		_smooth_ground_mod = _smooth_ground_mod.lerp(target_mod, minf(1.0, delta * 2.2))
	queue_redraw()


func _tile_hash(c: int, r: int) -> int:
	var h := (c * 374761393 + r * 668265263) ^ ((c * 127) + (r * 311))
	h = (h ^ (h >> 13)) * 1274126177
	return absi(h ^ (h >> 16))


func _draw() -> void:
	if controller == null or controller.camera == null:
		return

	var ts: int = GameData.TILE_SIZE
	var cam: Camera2D = controller.camera
	var vp_size := get_viewport_rect().size
	var half_w := (vp_size.x * 0.5) / maxf(0.25, cam.zoom.x)
	var half_h := (vp_size.y * 0.5) / maxf(0.25, cam.zoom.y)
	var cam_pos := cam.position

	var min_c := int(floor((cam_pos.x - half_w) / float(ts))) - 2
	var max_c := int(ceil((cam_pos.x + half_w) / float(ts))) + 2
	var min_r := int(floor((cam_pos.y - half_h) / float(ts))) - 2
	var max_r := int(ceil((cam_pos.y + half_h) / float(ts))) + 2

	var ground_mod: Color = _smooth_ground_mod
	var s_idx: int = int(controller.season_index)

	# 1. Tiled pixel grass background across visible camera rect
	var tile_draw_size: float = 256.0
	var start_x: float = floorf((cam_pos.x - half_w - tile_draw_size) / tile_draw_size) * tile_draw_size
	var end_x: float = cam_pos.x + half_w + tile_draw_size
	var start_y: float = floorf((cam_pos.y - half_h - tile_draw_size) / tile_draw_size) * tile_draw_size
	var end_y: float = cam_pos.y + half_h + tile_draw_size

	if grass_tex != null:
		var x: float = start_x
		while x < end_x:
			var y: float = start_y
			while y < end_y:
				draw_texture_rect(grass_tex, Rect2(x, y, tile_draw_size, tile_draw_size), false, ground_mod)
				y += tile_draw_size
			x += tile_draw_size
	else:
		draw_rect(Rect2(start_x, start_y, end_x - start_x, end_y - start_y), Color(0.28, 0.56, 0.28) * ground_mod)

	# 2. Biome tiles & vibrant 16-bit pixel ambient details
	for r in range(min_r, max_r + 1):
		for c in range(min_c, max_c + 1):
			var btype: int = controller.get_terrain_at(Vector2i(c, r))
			var rect := Rect2(c * ts, r * ts, ts, ts)
			var th := _tile_hash(c, r)

			if btype == 0:
				# Grass ambient pixel details: wildflowers, clover, pebbles, seasonal fallen leaves / snowdrifts
				if s_idx == 3:
					# Winter frost patches & soft snowdrifts
					if th % 5 == 0:
						var sx := rect.position.x + float(6 + (th % 20))
						var sy := rect.position.y + float(8 + ((th / 7) % 22))
						draw_rect(Rect2(sx, sy, 14, 5), Color(0.90, 0.96, 1.0, 0.55))
						draw_rect(Rect2(sx + 2, sy - 2, 10, 3), Color(0.97, 0.99, 1.0, 0.65))
					elif th % 9 == 1:
						draw_rect(Rect2(rect.position.x + 14, rect.position.y + 26, 8, 4), Color(0.74, 0.86, 0.98, 0.42))
				elif s_idx == 2:
					# Autumn fallen golden & crimson pixel leaves on grass
					if th % 4 == 0:
						var lx := rect.position.x + float(8 + (th % 28))
						var ly := rect.position.y + float(8 + ((th / 5) % 28))
						var lcol := Color(0.94, 0.58, 0.16, 0.85) if (th % 2 == 0) else Color(0.86, 0.28, 0.16, 0.85)
						draw_rect(Rect2(lx, ly, 4, 3), lcol)
						draw_rect(Rect2(lx + 2, ly + 2, 3, 2), Color(0.98, 0.78, 0.24, 0.75))
				else:
					# Spring & Summer vibrant wildflowers, moss tufts, pebbles
					var mod_v := th % 13
					if mod_v == 0 or mod_v == 1:
						var fx := rect.position.x + float(10 + (th % 24))
						var fy := rect.position.y + float(10 + ((th / 7) % 24))
						var petal_col := Color(1.0, 0.92, 0.34, 0.95)
						if th % 4 == 1:
							petal_col = Color(1.0, 0.76, 0.86, 0.95) if s_idx == 0 else Color(1.0, 0.60, 0.28, 0.95)
						elif th % 4 == 2:
							petal_col = Color(0.96, 0.98, 1.0, 0.95)
						elif th % 4 == 3:
							petal_col = Color(0.56, 0.86, 1.0, 0.92)
						draw_rect(Rect2(fx - 1, fy + 2, 4, 3), Color(0.14, 0.38, 0.14, 0.85))
						draw_rect(Rect2(fx, fy, 3, 3), petal_col)
						draw_rect(Rect2(fx + 5, fy + 4, 3, 3), petal_col)
					elif mod_v == 2:
						# Small pixel pebbles
						var px := rect.position.x + float(8 + (th % 26))
						var py := rect.position.y + float(12 + ((th / 3) % 22))
						draw_rect(Rect2(px, py + 1, 5, 3), Color(0.24, 0.28, 0.24, 0.55))
						draw_rect(Rect2(px, py, 4, 2), Color(0.66, 0.68, 0.64, 0.75))
				continue

			if btype == 1:
				# Vibrant stepped 16-bit river with shoreline outline, sandy bank, turquoise shallow foam, and ripples
				var wave := sin(anim_time * 3.2 + float(c) * 0.7 + float(r) * 0.5) * 0.05
				var water_col := Color(0.14 + wave, 0.52 + wave, 0.82 + wave, 1.0)
				var shallow_col := Color(0.32 + wave, 0.74 + wave, 0.92, 0.85)
				var bank_col := Color(0.76, 0.66, 0.44, 0.94)
				var bank_edge := Color(0.36, 0.28, 0.18, 0.85)
				if s_idx == 3:
					water_col = Color(0.46 + wave * 0.5, 0.74 + wave * 0.5, 0.94, 1.0)
					shallow_col = Color(0.78, 0.92, 1.0, 0.88)
					bank_col = Color(0.84, 0.90, 0.96, 0.92)
				elif controller.drought_timer > 0.0:
					water_col = Color(0.24 + wave, 0.48 + wave, 0.62, 1.0)
					shallow_col = Color(0.42, 0.62, 0.70, 0.75)

				draw_rect(rect, water_col)
				if controller.get_terrain_at(Vector2i(c - 1, r)) != 1:
					draw_rect(Rect2(rect.position.x, rect.position.y, 7.0, ts), shallow_col)
					draw_rect(Rect2(rect.position.x, rect.position.y, 4.0, ts), bank_col)
					draw_rect(Rect2(rect.position.x, rect.position.y, 1.5, ts), bank_edge)
				if controller.get_terrain_at(Vector2i(c + 1, r)) != 1:
					draw_rect(Rect2(rect.position.x + ts - 7.0, rect.position.y, 7.0, ts), shallow_col)
					draw_rect(Rect2(rect.position.x + ts - 4.0, rect.position.y, 4.0, ts), bank_col)
					draw_rect(Rect2(rect.position.x + ts - 1.5, rect.position.y, 1.5, ts), bank_edge)
				if controller.get_terrain_at(Vector2i(c, r - 1)) != 1:
					draw_rect(Rect2(rect.position.x, rect.position.y, ts, 7.0), shallow_col)
					draw_rect(Rect2(rect.position.x, rect.position.y, ts, 4.0), bank_col)
					draw_rect(Rect2(rect.position.x, rect.position.y, ts, 1.5), bank_edge)
				if controller.get_terrain_at(Vector2i(c, r + 1)) != 1:
					draw_rect(Rect2(rect.position.x, rect.position.y + ts - 7.0, ts, 7.0), shallow_col)
					draw_rect(Rect2(rect.position.x, rect.position.y + ts - 4.0, ts, 4.0), bank_col)
					draw_rect(Rect2(rect.position.x, rect.position.y + ts - 1.5, ts, 1.5), bank_edge)

				var shimmer_x := rect.position.x + 8.0 + fmod(anim_time * 16.0 + float(absi(r * 13 + c * 7)), 24.0)
				draw_rect(Rect2(shimmer_x, rect.position.y + 13.0, 11.0, 3.0), Color(0.84, 0.97, 1.0, 0.72))
				draw_rect(Rect2(rect.position.x + 12.0, rect.position.y + 32.0, 9.0, 2.0), Color(0.75, 0.94, 1.0, 0.52))
			elif btype == 2:
				# Rocky highlands with crisp stone facet highlights & moss tufts
				var rock_col := Color(0.38, 0.37, 0.44, 0.78) * ground_mod
				draw_rect(rect, rock_col)
				draw_rect(Rect2(rect.position.x + 2, rect.position.y + 2, ts - 4, 2), Color(0.56, 0.55, 0.62, 0.35))
				if th % 3 == 0:
					draw_rect(Rect2(rect.position.x + 10, rect.position.y + 14, 12, 6), Color(0.54, 0.52, 0.60, 0.48))
					draw_rect(Rect2(rect.position.x + 10, rect.position.y + 20, 12, 2), Color(0.20, 0.19, 0.25, 0.45))
				if s_idx != 3 and th % 5 == 2:
					draw_rect(Rect2(rect.position.x + 28, rect.position.y + 28, 8, 5), Color(0.28, 0.58, 0.28, 0.62))
			elif btype == 3:
				# Cozy central town cobblestone & packed earth plaza
				draw_rect(rect, Color(0.64, 0.52, 0.35, 0.64) * ground_mod)
				var stone_a := Color(0.74, 0.64, 0.48, 0.42) * ground_mod
				var stone_b := Color(0.46, 0.36, 0.24, 0.36) * ground_mod
				draw_rect(Rect2(rect.position.x + 4, rect.position.y + 5, 16, 12), stone_a)
				draw_rect(Rect2(rect.position.x + 24, rect.position.y + 8, 18, 12), stone_a)
				draw_rect(Rect2(rect.position.x + 8, rect.position.y + 26, 18, 14), stone_a)
				draw_rect(Rect2(rect.position.x + 30, rect.position.y + 28, 12, 12), stone_b)
				if s_idx == 2 and th % 3 == 0:
					draw_rect(Rect2(rect.position.x + 18, rect.position.y + 18, 4, 3), Color(0.95, 0.55, 0.18, 0.78))
				elif s_idx == 3 and th % 3 == 0:
					draw_rect(Rect2(rect.position.x + 14, rect.position.y + 12, 12, 4), Color(0.92, 0.96, 1.0, 0.48))
			elif btype == 4:
				# Crystal cavern ruins with pulsing cyan shards
				var crys_col := Color(0.22, 0.20, 0.38, 0.82) * ground_mod
				draw_rect(rect, crys_col)
				var pulse := 0.28 + 0.18 * sin(anim_time * 2.8 + float(c + r))
				if th % 3 == 0:
					draw_rect(Rect2(rect.position.x + 14, rect.position.y + 12, 8, 8), Color(0.28, 0.88, 1.0, pulse))
					draw_rect(Rect2(rect.position.x + 16, rect.position.y + 14, 4, 4), Color(0.78, 0.98, 1.0, pulse * 1.2))
			elif btype == 5:
				# Arid / Volcanic frontier with glowing ember cracks
				var volc_col := Color(0.42, 0.23, 0.17, 0.78) * ground_mod
				draw_rect(rect, volc_col)
				if th % 4 == 0:
					var glow := 0.32 + 0.18 * sin(anim_time * 3.4 + float(c * 2 - r))
					draw_rect(Rect2(rect.position.x + 8, rect.position.y + 24, 16, 4), Color(1.0, 0.44, 0.14, glow))
					draw_rect(Rect2(rect.position.x + 12, rect.position.y + 25, 8, 2), Color(1.0, 0.82, 0.28, glow))

	# 2B. Irrigated moist soil tint & seasonal crop furrow cues under farms/orchards/sprinklers
	for bid in controller.buildings.keys():
		var b: Dictionary = controller.buildings[bid]
		var btype: String = str(b["type"])
		var bcell: Vector2i = b["cell"]
		if bcell.x < min_c - 2 or bcell.x > max_c + 2 or bcell.y < min_r - 2 or bcell.y > max_r + 2:
			continue
		var brect := Rect2(bcell.x * ts, bcell.y * ts, ts, ts)
		if btype == "sprinkler" and not bool(b.get("on_fire", false)):
			var srad := 165.0 + float(int(b.get("level", 1)) - 1) * 45.0
			draw_circle(b["world_pos"], srad, Color(0.18, 0.56, 0.78, 0.08))
			draw_arc(b["world_pos"], srad, 0.0, TAU, 36, Color(0.40, 0.86, 1.0, 0.22), 1.5)
		elif btype == "farm" or btype == "orchard":
			var irrigated: bool = bool(b.get("is_irrigated", false))
			if irrigated:
				# Rich dark-moist fertile soil tint + crisp cyan moisture rim
				draw_rect(Rect2(brect.position.x - 3, brect.position.y - 3, ts + 6, ts + 6), Color(0.10, 0.26, 0.32, 0.42))
				draw_rect(Rect2(brect.position.x - 1, brect.position.y - 1, ts + 2, ts + 2), Color(0.28, 0.78, 0.96, 0.45), false, 1.5)
			if btype == "farm":
				var cid: String = str(b.get("crop_id", "golden_wheat"))
				var suited: bool = GameData.is_crop_suited_for_season(cid, s_idx)
				var cdef: Dictionary = GameData.SEASONAL_CROPS.get(cid, {})
				var crop_col: Color = cdef.get("color", Color(0.95, 0.82, 0.30))
				if not suited:
					crop_col = Color(0.55, 0.45, 0.34, 0.65)
				else:
					crop_col.a = 0.48
				for row_i in range(3):
					var fy := brect.position.y + 8.0 + float(row_i) * 13.0
					draw_rect(Rect2(brect.position.x + 6.0, fy, ts - 12.0, 5.0), crop_col)

	# 3. Uncharted frontier fog overlay outside unlocked territory + glowing border
	var border_col := Color(0.44, 0.96, 0.82, 0.68)
	for r in range(min_r, max_r + 1):
		for c in range(min_c, max_c + 1):
			var cell := Vector2i(c, r)
			if not controller.is_cell_unlocked(cell):
				var rect := Rect2(c * ts, r * ts, ts, ts)
				draw_rect(rect, Color(0.05, 0.07, 0.12, 0.52))
				if controller.is_cell_unlocked(Vector2i(c - 1, r)):
					draw_line(rect.position, Vector2(rect.position.x, rect.end.y), border_col, 2.5)
				if controller.is_cell_unlocked(Vector2i(c + 1, r)):
					draw_line(Vector2(rect.end.x, rect.position.y), rect.end, border_col, 2.5)
				if controller.is_cell_unlocked(Vector2i(c, r - 1)):
					draw_line(rect.position, Vector2(rect.end.x, rect.position.y), border_col, 2.5)
				if controller.is_cell_unlocked(Vector2i(c, r + 1)):
					draw_line(Vector2(rect.position.x, rect.end.y), rect.end, border_col, 2.5)

	# 4. Highlight currently selected building
	if controller.selected_building_id != -1 and controller.buildings.has(controller.selected_building_id):
		var sb: Dictionary = controller.buildings[controller.selected_building_id]
		var scell: Vector2i = sb["cell"]
		var srect := Rect2(scell.x * ts, scell.y * ts, ts, ts)
		draw_rect(srect, Color(1.0, 0.9, 0.35, 0.24))
		draw_rect(srect, Color(1.0, 0.92, 0.42, 0.96), false, 2.5)
		var bdef: Dictionary = GameData.BUILDINGS.get(sb["type"], {})
		var rad := float(bdef.get("radius", 0.0))
		if sb["type"] == "beacon":
			rad += float(int(sb.get("level", 1)) - 1) * 110.0
		elif sb["type"] == "sprinkler":
			rad += float(int(sb.get("level", 1)) - 1) * 45.0
		elif bool(bdef.get("is_turret", false)):
			rad += float(int(sb.get("level", 1)) - 1) * 35.0
			if controller.has_tech("tech_siege_artillery"):
				rad *= 1.18
		if rad > 0.0:
			var arc_col := Color(0.42, 0.92, 1.0, 0.72) if sb["type"] == "sprinkler" else Color(1.0, 0.92, 0.45, 0.55)
			draw_arc(sb["world_pos"], rad, 0.0, TAU, 48, arc_col, 2.0)

	# 5. Subtle build grid + ghost preview when placing a building or demolishing
	if not controller.selected_build_id.is_empty() or controller.demolish_mode:
		var grid_col := Color(1.0, 1.0, 1.0, 0.14)
		for c in range(min_c, max_c + 2):
			draw_line(Vector2(c * ts, min_r * ts), Vector2(c * ts, (max_r + 1) * ts), grid_col, 1.0)
		for r in range(min_r, max_r + 2):
			draw_line(Vector2(min_c * ts, r * ts), Vector2((max_c + 1) * ts, r * ts), grid_col, 1.0)

		var hover_cell: Vector2i = controller.hover_cell
		var hrect := Rect2(hover_cell.x * ts, hover_cell.y * ts, ts, ts)
		if controller.demolish_mode:
			draw_rect(hrect, Color(0.95, 0.25, 0.2, 0.45))
			draw_rect(hrect, Color(1.0, 0.4, 0.3, 0.95), false, 2.0)
		elif controller.selected_build_id == "wall" and controller.is_dragging_wall and not controller.wall_preview_cells.is_empty():
			_draw_wall_batch_preview(ts)
		else:
			var can_place: bool = controller.can_place_building(controller.selected_build_id, hover_cell)
			var fill_c := Color(0.25, 0.92, 0.4, 0.38) if can_place else Color(0.95, 0.22, 0.22, 0.42)
			var border_c := Color(0.35, 1.0, 0.5, 0.95) if can_place else Color(1.0, 0.35, 0.35, 0.95)
			draw_rect(hrect, fill_c)
			draw_rect(hrect, border_c, false, 2.0)

			var bdef: Dictionary = GameData.BUILDINGS.get(controller.selected_build_id, {})
			var radius: float = float(bdef.get("radius", 0.0))
			if bool(bdef.get("is_turret", false)) and controller.has_tech("tech_siege_artillery"):
				radius *= 1.18
			if radius > 0.0:
				draw_arc(hrect.get_center(), radius, 0.0, TAU, 48, Color(0.45, 0.95, 1.0, 0.65), 2.0)

			if controller.selected_build_id == "wall":
				_draw_wall_preview_cell_connectors(hover_cell, {}, ts, can_place)
			else:
				var spr_path: String = str(bdef.get("sprite", ""))
				if not spr_path.is_empty():
					var btex: Texture2D = load(spr_path)
					if btex != null:
						var s_rect := Rect2(hrect.position.x - 4, hrect.position.y - 12, ts + 8, ts + 8)
						var gcol := Color(0.75, 1.0, 0.8, 0.72) if can_place else Color(1.0, 0.55, 0.55, 0.72)
						draw_texture_rect(btex, s_rect, false, gcol)


func _draw_wall_batch_preview(ts: int) -> void:
	var info: Dictionary = controller.get_wall_batch_preview_info(controller.wall_preview_cells)
	var statuses: Dictionary = info["statuses"]
	var valid_set: Dictionary = {}
	for c in info["valid_cells"]:
		valid_set[c] = true

	for cell in controller.wall_preview_cells:
		var st: String = str(statuses.get(cell, "blocked"))
		var rect := Rect2(cell.x * ts, cell.y * ts, ts, ts)
		if st == "valid":
			draw_rect(rect, Color(0.24, 0.90, 0.42, 0.38))
			draw_rect(rect, Color(0.42, 1.0, 0.56, 0.95), false, 2.0)
			_draw_wall_preview_cell_connectors(cell, valid_set, ts, true)
		elif st == "no_res":
			draw_rect(rect, Color(0.96, 0.58, 0.16, 0.40))
			draw_rect(rect, Color(1.0, 0.72, 0.28, 0.95), false, 2.0)
		else:
			draw_rect(rect, Color(0.92, 0.22, 0.22, 0.42))
			draw_rect(rect, Color(1.0, 0.36, 0.34, 0.95), false, 2.0)
			draw_line(rect.position + Vector2(10, 10), rect.end - Vector2(10, 10), Color(1.0, 0.45, 0.42, 0.85), 2.0)
			draw_line(Vector2(rect.end.x - 10, rect.position.y + 10), Vector2(rect.position.x + 10, rect.end.y - 10), Color(1.0, 0.45, 0.42, 0.85), 2.0)

	# Draw compact world-space summary badge near the drag end cell
	var end_cell: Vector2i = controller.wall_preview_cells[controller.wall_preview_cells.size() - 1]
	var anchor := Vector2((end_cell.x + 0.5) * ts, end_cell.y * ts - 12.0)
	var valid_cnt: int = int(info["valid_count"])
	var short_cnt: int = int(info["short_count"])
	var total_cost: Dictionary = info["total_cost"]
	var cost_txt := ""
	if valid_cnt > 0:
		cost_txt = "石墙 ×%d (%s)" % [valid_cnt, controller._format_cost_short(total_cost)]
		if short_cnt > 0:
			cost_txt += " 缺料×%d" % short_cnt
	elif short_cnt > 0:
		cost_txt = "资源不足 (需 %s)" % controller._format_cost_short(GameData.BUILDINGS["wall"]["cost"])
	else:
		cost_txt = "无法建造"

	var font: Font = ThemeDB.fallback_font
	if font != null:
		var fsize := 13
		var tsize := font.get_string_size(cost_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
		var pad := Vector2(8.0, 4.0)
		var bg_rect := Rect2(anchor.x - tsize.x * 0.5 - pad.x, anchor.y - tsize.y - pad.y * 2.0, tsize.x + pad.x * 2.0, tsize.y + pad.y * 2.0)
		draw_rect(bg_rect, Color(0.08, 0.07, 0.06, 0.88))
		var b_col := Color(0.45, 1.0, 0.62, 0.95) if (valid_cnt > 0 and short_cnt == 0) else (Color(1.0, 0.72, 0.30, 0.95) if valid_cnt > 0 else Color(1.0, 0.42, 0.36, 0.95))
		draw_rect(bg_rect, b_col, false, 1.5)
		draw_string(font, Vector2(bg_rect.position.x + pad.x, bg_rect.end.y - pad.y - 2.0), cost_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, b_col)


func _draw_wall_preview_cell_connectors(cell: Vector2i, valid_preview_set: Dictionary, ts: int, is_valid: bool) -> void:
	var center := Vector2((cell.x + 0.5) * ts, (cell.y + 0.5) * ts)
	var half := float(ts) * 0.5
	var bar_col := Color(0.75, 1.0, 0.82, 0.75) if is_valid else Color(1.0, 0.48, 0.45, 0.65)
	var core_col := Color(0.62, 0.96, 0.72, 0.85) if is_valid else Color(1.0, 0.42, 0.40, 0.75)
	draw_rect(Rect2(center.x - 10.0, center.y - 10.0, 20.0, 20.0), core_col)
	var dirs: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]
	for d in dirs:
		var nb := cell + d
		if valid_preview_set.has(nb) or controller.is_wall_at(nb):
			if d.x == 1:
				draw_rect(Rect2(center.x + 6.0, center.y - 7.0, half - 6.0, 14.0), bar_col)
			elif d.x == -1:
				draw_rect(Rect2(center.x - half, center.y - 7.0, half - 6.0, 14.0), bar_col)
			elif d.y == 1:
				draw_rect(Rect2(center.x - 7.0, center.y + 6.0, 14.0, half - 6.0), bar_col)
			elif d.y == -1:
				draw_rect(Rect2(center.x - 7.0, center.y - half, 14.0, half - 6.0), bar_col)
