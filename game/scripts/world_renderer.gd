extends Node2D

const _BAKE_TILE_PX := 24
const _SHIMMER_REDRAW_INTERVAL := 0.085
const _MAX_BAKES_PER_FRAME := 4

var controller: Node = null
var grass_tex: Texture2D = null
var anim_time: float = 0.0
var _smooth_ground_mod: Color = Color(0.94, 1.08, 0.90, 1.0)

var _terrain_chunk_cache: Dictionary = {}
var _terrain_cache_season: int = -1
var _terrain_cache_drought: bool = false

var _fog_chunk_cache: Dictionary = {}
var _fog_cache_version: int = -1

var _preview_tex_cache: Dictionary = {}
var _shimmer_accum: float = 0.0
var _last_cam_pos: Vector2 = Vector2(INF, INF)
var _last_cam_zoom: Vector2 = Vector2.ZERO
var _last_hover_cell: Vector2i = Vector2i(999999, 999999)
var _last_build_id: String = ""
var _last_demolish: bool = false
var _last_selected_bid: int = -2
var _last_dragging_wall: bool = false
var _last_wall_preview_count: int = -1
var _last_surface_id: String = ""
var _last_dragging_surface: bool = false
var _last_surface_preview_count: int = -1
var _last_surface_version: int = -1
var _last_ground_mod: Color = Color.TRANSPARENT


func invalidate_render_caches() -> void:
	_terrain_chunk_cache.clear()
	_fog_chunk_cache.clear()
	_terrain_cache_season = -1
	_fog_cache_version = -1
	_last_cam_pos = Vector2(INF, INF)
	queue_redraw()


func _ready() -> void:
	grass_tex = load("res://assets/backgrounds/tile_grass.png")


func _process(delta: float) -> void:
	anim_time += delta
	if controller == null or controller.camera == null:
		return
	var perf_on: bool = bool(controller.get("perf_log_enabled"))
	var t0: int = Time.get_ticks_usec() if perf_on else 0

	var season: Dictionary = GameData.SEASONS[controller.season_index]
	var target_mod: Color = season["ground_mod"]
	if controller.drought_timer > 0.0:
		target_mod = target_mod.lerp(Color(1.16, 0.94, 0.66, 1.0), 0.45)
	_smooth_ground_mod = _smooth_ground_mod.lerp(target_mod, minf(1.0, delta * 2.2))

	var needs_redraw := false
	var cam: Camera2D = controller.camera
	if cam.position.distance_squared_to(_last_cam_pos) > 0.25 or cam.zoom != _last_cam_zoom:
		needs_redraw = true
	elif controller.hover_cell != _last_hover_cell:
		needs_redraw = true
	elif controller.selected_build_id != _last_build_id or controller.selected_surface_id != _last_surface_id or controller.demolish_mode != _last_demolish:
		needs_redraw = true
	elif controller.selected_building_id != _last_selected_bid:
		needs_redraw = true
	elif controller.is_dragging_wall != _last_dragging_wall or controller.wall_preview_cells.size() != _last_wall_preview_count:
		needs_redraw = true
	elif controller.is_dragging_surface != _last_dragging_surface or controller.surface_preview_cells.size() != _last_surface_preview_count or controller.surface_version != _last_surface_version:
		needs_redraw = true
	elif not controller.ai_plan_preview_cells.is_empty():
		needs_redraw = true
	elif controller.territory_version != _fog_cache_version:
		needs_redraw = true
	elif int(controller.season_index) != _terrain_cache_season or (controller.drought_timer > 0.0) != _terrain_cache_drought:
		needs_redraw = true
	elif not _smooth_ground_mod.is_equal_approx(_last_ground_mod):
		needs_redraw = true

	_shimmer_accum += delta
	if _shimmer_accum >= _SHIMMER_REDRAW_INTERVAL:
		_shimmer_accum = 0.0
		needs_redraw = true

	if needs_redraw:
		_last_cam_pos = cam.position
		_last_cam_zoom = cam.zoom
		_last_hover_cell = controller.hover_cell
		_last_build_id = controller.selected_build_id
		_last_surface_id = controller.selected_surface_id
		_last_demolish = controller.demolish_mode
		_last_selected_bid = controller.selected_building_id
		_last_dragging_wall = controller.is_dragging_wall
		_last_wall_preview_count = controller.wall_preview_cells.size()
		_last_dragging_surface = controller.is_dragging_surface
		_last_surface_preview_count = controller.surface_preview_cells.size()
		_last_surface_version = controller.surface_version
		_last_ground_mod = _smooth_ground_mod
		queue_redraw()
	if perf_on:
		controller.perf_frame_stats["render_process_us"] = Time.get_ticks_usec() - t0
		controller.perf_frame_stats["render_redraw"] = needs_redraw


func _tile_hash(c: int, r: int) -> int:
	var h := (c * 374761393 + r * 668265263) ^ ((c * 127) + (r * 311))
	h = (h ^ (h >> 13)) * 1274126177
	return absi(h ^ (h >> 16))


func _get_preview_tex(path: String) -> Texture2D:
	if _preview_tex_cache.has(path):
		return _preview_tex_cache[path]
	var tex: Texture2D = load(path)
	_preview_tex_cache[path] = tex
	return tex


func _fill_px(img: Image, x0: int, y0: int, w: int, h: int, col: Color) -> void:
	var iw := img.get_width()
	var ih := img.get_height()
	var rx0 := maxi(0, x0)
	var ry0 := maxi(0, y0)
	var rx1 := mini(iw, x0 + w)
	var ry1 := mini(ih, y0 + h)
	if rx1 <= rx0 or ry1 <= ry0:
		return
	img.fill_rect(Rect2i(rx0, ry0, rx1 - rx0, ry1 - ry0), col)


func _feather_biome_edges(img: Image, px: int, py: int, btype: int, c: int, r: int) -> void:
	var clear := Color(0.0, 0.0, 0.0, 0.0)
	var same_l: bool = int(controller.get_terrain_at(Vector2i(c - 1, r))) == btype
	var same_r: bool = int(controller.get_terrain_at(Vector2i(c + 1, r))) == btype
	var same_u: bool = int(controller.get_terrain_at(Vector2i(c, r - 1))) == btype
	var same_d: bool = int(controller.get_terrain_at(Vector2i(c, r + 1))) == btype
	var s := _BAKE_TILE_PX
	for ly in range(s):
		var wy := r * s + ly
		for lx in range(s):
			var wx := c * s + lx
			var dist := 99.0
			if not same_l:
				dist = minf(dist, float(lx))
			if not same_r:
				dist = minf(dist, float(s - 1 - lx))
			if not same_u:
				dist = minf(dist, float(ly))
			if not same_d:
				dist = minf(dist, float(s - 1 - ly))
			if not same_l and not same_u:
				dist = minf(dist, Vector2(float(lx) - 3.5, float(ly) - 3.5).length() - 1.5 if lx < 4 and ly < 4 else dist)
			if not same_r and not same_u:
				dist = minf(dist, Vector2(float(s - 1 - lx) - 3.5, float(ly) - 3.5).length() - 1.5 if lx >= s - 4 and ly < 4 else dist)
			if not same_l and not same_d:
				dist = minf(dist, Vector2(float(lx) - 3.5, float(s - 1 - ly) - 3.5).length() - 1.5 if lx < 4 and ly >= s - 4 else dist)
			if not same_r and not same_d:
				dist = minf(dist, Vector2(float(s - 1 - lx) - 3.5, float(s - 1 - ly) - 3.5).length() - 1.5 if lx >= s - 4 and ly >= s - 4 else dist)
			if dist >= 3.5:
				continue
			var h := _tile_hash(wx, wy)
			if dist < 0.8 or (dist < 1.8 and (h % 3) != 0) or (dist < 2.9 and (h % 4) == 0):
				img.set_pixel(px + lx, py + ly, clear)
			elif dist < 3.4:
				var cur := img.get_pixel(px + lx, py + ly)
				cur.a *= 0.62
				img.set_pixel(px + lx, py + ly, cur)


func _water_edge_dist(lx: int, ly: int, s: int, nb: Dictionary) -> float:
	var d := 99.0
	var fx := float(lx) + 0.5
	var fy := float(ly) + 0.5
	var fs := float(s)
	if not bool(nb["l"]):
		d = minf(d, fx)
	if not bool(nb["r"]):
		d = minf(d, fs - fx)
	if not bool(nb["u"]):
		d = minf(d, fy)
	if not bool(nb["d"]):
		d = minf(d, fs - fy)
	# Rounded convex corners where two orthogonal sides are land
	var cr := 6.5
	if not bool(nb["l"]) and not bool(nb["u"]) and fx < cr and fy < cr:
		d = minf(d, cr - Vector2(cr - fx, cr - fy).length())
	if not bool(nb["r"]) and not bool(nb["u"]) and fx > fs - cr and fy < cr:
		d = minf(d, cr - Vector2(fx - (fs - cr), cr - fy).length())
	if not bool(nb["l"]) and not bool(nb["d"]) and fx < cr and fy > fs - cr:
		d = minf(d, cr - Vector2(cr - fx, fy - (fs - cr)).length())
	if not bool(nb["r"]) and not bool(nb["d"]) and fx > fs - cr and fy > fs - cr:
		d = minf(d, cr - Vector2(fx - (fs - cr), fy - (fs - cr)).length())
	# Concave inner corners where two orthogonal sides are water but diagonal is land
	if bool(nb["l"]) and bool(nb["u"]) and not bool(nb["ul"]):
		d = minf(d, Vector2(fx, fy).length())
	if bool(nb["r"]) and bool(nb["u"]) and not bool(nb["ur"]):
		d = minf(d, Vector2(fs - fx, fy).length())
	if bool(nb["l"]) and bool(nb["d"]) and not bool(nb["dl"]):
		d = minf(d, Vector2(fx, fs - fy).length())
	if bool(nb["r"]) and bool(nb["d"]) and not bool(nb["dr"]):
		d = minf(d, Vector2(fs - fx, fs - fy).length())
	return d


func _bake_water_tile(img: Image, px: int, py: int, c: int, r: int, s_idx: int, is_drought: bool) -> void:
	var nb := {
		"l": int(controller.get_terrain_at(Vector2i(c - 1, r))) == 1,
		"r": int(controller.get_terrain_at(Vector2i(c + 1, r))) == 1,
		"u": int(controller.get_terrain_at(Vector2i(c, r - 1))) == 1,
		"d": int(controller.get_terrain_at(Vector2i(c, r + 1))) == 1,
		"ul": int(controller.get_terrain_at(Vector2i(c - 1, r - 1))) == 1,
		"ur": int(controller.get_terrain_at(Vector2i(c + 1, r - 1))) == 1,
		"dl": int(controller.get_terrain_at(Vector2i(c - 1, r + 1))) == 1,
		"dr": int(controller.get_terrain_at(Vector2i(c + 1, r + 1))) == 1,
	}
	var deep_col := Color(0.12, 0.43, 0.62, 1.0)
	var mid_col := Color(0.18, 0.56, 0.74, 1.0)
	var shallow_col := Color(0.36, 0.76, 0.86, 0.96)
	var foam_col := Color(0.74, 0.94, 0.96, 0.90)
	var ripple_col := Color(0.24, 0.64, 0.80, 1.0)
	var bank_light := Color(0.76, 0.66, 0.46, 0.96)
	var bank_dark := Color(0.56, 0.46, 0.30, 0.95)
	var rim_col := Color(0.30, 0.24, 0.16, 0.88)
	if s_idx == 3:
		deep_col = Color(0.42, 0.70, 0.90, 1.0)
		mid_col = Color(0.56, 0.80, 0.95, 1.0)
		shallow_col = Color(0.76, 0.92, 0.99, 0.96)
		foam_col = Color(0.95, 0.99, 1.0, 0.94)
		ripple_col = Color(0.68, 0.88, 0.98, 1.0)
		bank_light = Color(0.86, 0.92, 0.97, 0.96)
		bank_dark = Color(0.66, 0.76, 0.86, 0.94)
		rim_col = Color(0.42, 0.52, 0.64, 0.82)
	elif is_drought:
		deep_col = Color(0.20, 0.44, 0.54, 1.0)
		mid_col = Color(0.28, 0.52, 0.60, 1.0)
		shallow_col = Color(0.46, 0.64, 0.66, 0.92)
		foam_col = Color(0.68, 0.78, 0.74, 0.84)
		ripple_col = Color(0.34, 0.58, 0.64, 1.0)
		bank_light = Color(0.72, 0.58, 0.36, 0.96)
		bank_dark = Color(0.50, 0.38, 0.22, 0.95)

	var s := _BAKE_TILE_PX
	for ly in range(s):
		var wy := r * s + ly
		for lx in range(s):
			var wx := c * s + lx
			var d := _water_edge_dist(lx, ly, s, nb)
			var ph := _tile_hash(wx, wy)
			var wobble := float((_tile_hash(wx / 2, wy / 2) % 3) - 1) * 0.45
			var dw := d + wobble
			if dw < 0.7:
				continue
			if dw < 1.6:
				img.set_pixel(px + lx, py + ly, rim_col)
			elif dw < 3.3:
				# Top-left lit shoreline: upper/left banks cast slight undercut shadow
				var is_shadow := (not bool(nb["u"]) and ly < 5) or (not bool(nb["l"]) and lx < 5)
				var bcol := bank_dark if (is_shadow or (ph % 5 == 0)) else bank_light
				img.set_pixel(px + lx, py + ly, bcol)
			elif dw < 4.2 and (ph % 3 != 0):
				img.set_pixel(px + lx, py + ly, foam_col if (ph % 4 == 0) else shallow_col)
			elif dw < 6.4:
				img.set_pixel(px + lx, py + ly, shallow_col)
			elif dw < 9.2:
				var mh := _tile_hash(wx / 4, wy / 3)
				var is_rip := (wy % 4 == 1) and (mh % 7 == 0)
				img.set_pixel(px + lx, py + ly, shallow_col.lerp(mid_col, 0.50) if is_rip else mid_col)
			else:
				var wh := _tile_hash(wx / 5, wy / 4)
				var is_wave := (wy % 5 == (wh % 3)) and (wh % 6 == 0) and ((wx % 5) < 3)
				img.set_pixel(px + lx, py + ly, ripple_col if is_wave else deep_col)


func _bake_plaza_tile(img: Image, px: int, py: int, c: int, r: int, th: int, s_idx: int) -> void:
	var base_col := Color(0.65, 0.56, 0.40, 0.56)
	_fill_px(img, px, py, _BAKE_TILE_PX, _BAKE_TILE_PX, base_col)
	var stone_hi := Color(0.79, 0.71, 0.56, 0.42)
	var stone_mid := Color(0.71, 0.62, 0.47, 0.34)
	var stone_sh := Color(0.48, 0.39, 0.27, 0.30)
	var variant := th % 4
	var ox := (th / 5) % 3
	var oy := (th / 11) % 3
	# Hand-placed varied flagstones (low contrast so buildings & villagers stay crisp)
	var stones: Array = []
	if variant == 0:
		stones = [Rect2i(2 + ox, 2 + oy, 8, 5), Rect2i(13, 3, 7, 6), Rect2i(3, 12, 7, 7), Rect2i(12, 13 + (oy % 2), 9, 6)]
	elif variant == 1:
		stones = [Rect2i(2, 3 + oy, 6, 7), Rect2i(10 + ox, 2, 10, 5), Rect2i(11, 10, 8, 6), Rect2i(3 + ox, 14, 7, 5)]
	elif variant == 2:
		stones = [Rect2i(3, 2, 9, 6), Rect2i(14, 4 + oy, 6, 7), Rect2i(2 + ox, 11, 8, 6), Rect2i(12, 14, 7, 6)]
	else:
		stones = [Rect2i(4, 3, 7, 5), Rect2i(13, 2 + oy, 7, 5), Rect2i(2, 11 + (ox % 2), 6, 7), Rect2i(10, 11, 9, 7)]
	for i in range(stones.size()):
		var sr: Rect2i = stones[i]
		var col := stone_hi if ((th + i) % 3 != 0) else stone_mid
		_fill_px(img, px + sr.position.x, py + sr.position.y, sr.size.x, sr.size.y, col)
		_fill_px(img, px + sr.position.x, py + sr.position.y + sr.size.y, sr.size.x, 1, stone_sh)
	# Subtle seasonal accent
	if s_idx == 2 and th % 4 == 0:
		_fill_px(img, px + 8 + ox, py + 9 + oy, 2, 2, Color(0.92, 0.54, 0.16, 0.72))
	elif s_idx == 3 and th % 3 == 0:
		_fill_px(img, px + 6 + ox, py + 6 + oy, 6, 2, Color(0.92, 0.96, 1.0, 0.44))
	_feather_biome_edges(img, px, py, 3, c, r)


func _bake_riverbank_detail(img: Image, px: int, py: int, c: int, r: int, th: int, s_idx: int) -> bool:
	var wl: bool = int(controller.get_terrain_at(Vector2i(c - 1, r))) == 1
	var wr: bool = int(controller.get_terrain_at(Vector2i(c + 1, r))) == 1
	var wu: bool = int(controller.get_terrain_at(Vector2i(c, r - 1))) == 1
	var wd: bool = int(controller.get_terrain_at(Vector2i(c, r + 1))) == 1
	if not (wl or wr or wu or wd):
		return false
	# Soft lush alluvial meadow glow near riverbanks (signals fertile farm/well zone)
	var lush_col := Color(0.24, 0.56, 0.22, 0.20) if s_idx != 3 else Color(0.76, 0.88, 0.96, 0.22)
	var s := _BAKE_TILE_PX
	if wl:
		_fill_px(img, px, py, 9, s, lush_col)
	if wr:
		_fill_px(img, px + s - 9, py, 9, s, lush_col)
	if wu:
		_fill_px(img, px, py, s, 9, lush_col)
	if wd:
		_fill_px(img, px, py + s - 9, s, 9, lush_col)
	# Occasional tiny riverbank reeds/cattails or smooth river pebbles
	if s_idx != 3 and th % 3 == 0:
		var rx := px + (3 if wl else (s - 6 if wr else 5 + (th % 12)))
		var ry := py + (3 if wu else (s - 6 if wd else 5 + ((th / 5) % 12)))
		_fill_px(img, rx, ry, 1, 4, Color(0.18, 0.44, 0.16, 0.86))
		_fill_px(img, rx + 2, ry + 1, 1, 3, Color(0.28, 0.56, 0.20, 0.86))
		if th % 6 == 0:
			_fill_px(img, rx, ry - 1, 1, 2, Color(0.54, 0.34, 0.16, 0.90))
	elif th % 5 == 1:
		var sx := px + (4 if wl else (s - 7 if wr else 6 + (th % 10)))
		var sy := py + (4 if wu else (s - 6 if wd else 6 + ((th / 3) % 10)))
		_fill_px(img, sx, sy, 3, 2, Color(0.68, 0.64, 0.54, 0.72))
	return true


func _bake_terrain_chunk(cpos: Vector2i, s_idx: int, is_drought: bool) -> Dictionary:
	var cs: int = GameData.CHUNK_SIZE
	var px_size := cs * _BAKE_TILE_PX
	var img := Image.create(px_size, px_size, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	var anim_cells: Array = []
	var has_content := false
	var base_c := cpos.x * cs
	var base_r := cpos.y * cs

	for ly in range(cs):
		var r := base_r + ly
		var py := ly * _BAKE_TILE_PX
		for lx in range(cs):
			var c := base_c + lx
			var px := lx * _BAKE_TILE_PX
			var btype: int = controller.get_terrain_at(Vector2i(c, r))
			var th := _tile_hash(c, r)

			if btype == 0:
				if _bake_riverbank_detail(img, px, py, c, r, th, s_idx):
					has_content = true
				if s_idx == 3:
					if th % 6 == 0:
						has_content = true
						var sx := px + 3 + (th % 10)
						var sy := py + 4 + ((th / 7) % 12)
						_fill_px(img, sx, sy, 7, 3, Color(0.90, 0.96, 1.0, 0.52))
						_fill_px(img, sx + 1, sy - 1, 5, 2, Color(0.97, 0.99, 1.0, 0.64))
					elif th % 11 == 1:
						has_content = true
						_fill_px(img, px + 7, py + 13, 4, 2, Color(0.74, 0.86, 0.98, 0.38))
				elif s_idx == 2:
					if th % 5 == 0:
						has_content = true
						var lx0 := px + 4 + (th % 14)
						var ly0 := py + 4 + ((th / 5) % 14)
						var lcol := Color(0.94, 0.58, 0.16, 0.84) if (th % 2 == 0) else Color(0.86, 0.28, 0.16, 0.84)
						_fill_px(img, lx0, ly0, 2, 2, lcol)
						_fill_px(img, lx0 + 2, ly0 + 1, 2, 1, Color(0.98, 0.78, 0.24, 0.74))
				else:
					var mod_v := th % 16
					if mod_v == 0 or mod_v == 1:
						has_content = true
						var fx := px + 5 + (th % 12)
						var fy := py + 5 + ((th / 7) % 12)
						var petal_col := Color(1.0, 0.92, 0.38, 0.92)
						if th % 4 == 1:
							petal_col = Color(1.0, 0.76, 0.86, 0.92) if s_idx == 0 else Color(1.0, 0.62, 0.30, 0.92)
						elif th % 4 == 2:
							petal_col = Color(0.96, 0.98, 0.94, 0.90)
						elif th % 4 == 3:
							petal_col = Color(0.62, 0.86, 1.0, 0.88)
						_fill_px(img, fx - 1, fy + 1, 2, 2, Color(0.18, 0.42, 0.16, 0.78))
						_fill_px(img, fx, fy, 2, 2, petal_col)
						_fill_px(img, fx + 3, fy + 2, 1, 1, petal_col)
					elif mod_v == 2:
						has_content = true
						var pbx := px + 4 + (th % 14)
						var pby := py + 6 + ((th / 3) % 12)
						_fill_px(img, pbx, pby + 1, 3, 1, Color(0.24, 0.28, 0.22, 0.45))
						_fill_px(img, pbx, pby, 2, 1, Color(0.66, 0.68, 0.62, 0.70))
				continue

			has_content = true
			if btype == 1:
				_bake_water_tile(img, px, py, c, r, s_idx, is_drought)
				if (c + r) % 2 == 0:
					anim_cells.append(Vector3i(c, r, 1))
			elif btype == 2:
				_fill_px(img, px, py, _BAKE_TILE_PX, _BAKE_TILE_PX, Color(0.48, 0.46, 0.43, 0.52))
				var rox := (th % 4)
				var roy := ((th / 4) % 4)
				if th % 2 == 0:
					_fill_px(img, px + 3 + rox, py + 4 + roy, 6, 3, Color(0.62, 0.60, 0.56, 0.44))
					_fill_px(img, px + 3 + rox, py + 7 + roy, 6, 1, Color(0.28, 0.26, 0.25, 0.36))
				if s_idx != 3 and th % 5 == 2:
					_fill_px(img, px + 14, py + 14, 4, 3, Color(0.38, 0.58, 0.30, 0.48))
				_feather_biome_edges(img, px, py, 2, c, r)
			elif btype == 3:
				_bake_plaza_tile(img, px, py, c, r, th, s_idx)
			elif btype == 4:
				_fill_px(img, px, py, _BAKE_TILE_PX, _BAKE_TILE_PX, Color(0.26, 0.30, 0.42, 0.58))
				if th % 3 == 0:
					_fill_px(img, px + 6, py + 8, 5, 3, Color(0.38, 0.48, 0.60, 0.48))
					anim_cells.append(Vector3i(c, r, 4))
				_feather_biome_edges(img, px, py, 4, c, r)
			elif btype == 5:
				_fill_px(img, px, py, _BAKE_TILE_PX, _BAKE_TILE_PX, Color(0.45, 0.30, 0.23, 0.58))
				if th % 4 == 0:
					anim_cells.append(Vector3i(c, r, 5))
				_feather_biome_edges(img, px, py, 5, c, r)

	var tex: ImageTexture = ImageTexture.create_from_image(img) if has_content else null
	return {
		"tex": tex,
		"anim_cells": anim_cells,
	}


func _bake_fog_chunk(cpos: Vector2i, t_ver: int) -> Dictionary:
	var cs: int = GameData.CHUNK_SIZE
	var ts: float = float(GameData.TILE_SIZE)
	var base_c := cpos.x * cs
	var base_r := cpos.y * cs
	var unlocked_cnt := 0
	var total := cs * cs
	var mask := PackedByteArray()
	mask.resize(total)

	for ly in range(cs):
		var r := base_r + ly
		for lx in range(cs):
			var c := base_c + lx
			var is_un: bool = bool(controller.is_cell_unlocked(Vector2i(c, r)))
			if is_un:
				unlocked_cnt += 1
				mask[ly * cs + lx] = 1
			else:
				mask[ly * cs + lx] = 0

	if unlocked_cnt == total:
		return {"version": t_ver, "mode": 0}
	if unlocked_cnt == 0:
		# Check if any adjacent border cell is unlocked
		var borders := PackedVector2Array()
		for lx in range(cs):
			var c := base_c + lx
			if controller.is_cell_unlocked(Vector2i(c, base_r - 1)):
				borders.append(Vector2(c * ts, base_r * ts))
				borders.append(Vector2((c + 1) * ts, base_r * ts))
			if controller.is_cell_unlocked(Vector2i(c, base_r + cs)):
				borders.append(Vector2(c * ts, (base_r + cs) * ts))
				borders.append(Vector2((c + 1) * ts, (base_r + cs) * ts))
		for ly in range(cs):
			var r := base_r + ly
			if controller.is_cell_unlocked(Vector2i(base_c - 1, r)):
				borders.append(Vector2(base_c * ts, r * ts))
				borders.append(Vector2(base_c * ts, (r + 1) * ts))
			if controller.is_cell_unlocked(Vector2i(base_c + cs, r)):
				borders.append(Vector2((base_c + cs) * ts, r * ts))
				borders.append(Vector2((base_c + cs) * ts, (r + 1) * ts))
		return {"version": t_ver, "mode": 1, "borders": borders}

	var img := Image.create(cs, cs, false, Image.FORMAT_RGBA8)
	var fog_col := Color(0.05, 0.07, 0.12, 0.52)
	var clear_col := Color(0.0, 0.0, 0.0, 0.0)
	var borders := PackedVector2Array()

	for ly in range(cs):
		var r := base_r + ly
		for lx in range(cs):
			var c := base_c + lx
			if mask[ly * cs + lx] == 1:
				img.set_pixel(lx, ly, clear_col)
				continue
			img.set_pixel(lx, ly, fog_col)
			var left_un: bool = (mask[ly * cs + (lx - 1)] == 1) if lx > 0 else bool(controller.is_cell_unlocked(Vector2i(c - 1, r)))
			var right_un: bool = (mask[ly * cs + (lx + 1)] == 1) if lx < cs - 1 else bool(controller.is_cell_unlocked(Vector2i(c + 1, r)))
			var up_un: bool = (mask[(ly - 1) * cs + lx] == 1) if ly > 0 else bool(controller.is_cell_unlocked(Vector2i(c, r - 1)))
			var down_un: bool = (mask[(ly + 1) * cs + lx] == 1) if ly < cs - 1 else bool(controller.is_cell_unlocked(Vector2i(c, r + 1)))
			var x0 := c * ts
			var y0 := r * ts
			if left_un:
				borders.append(Vector2(x0, y0))
				borders.append(Vector2(x0, y0 + ts))
			if right_un:
				borders.append(Vector2(x0 + ts, y0))
				borders.append(Vector2(x0 + ts, y0 + ts))
			if up_un:
				borders.append(Vector2(x0, y0))
				borders.append(Vector2(x0 + ts, y0))
			if down_un:
				borders.append(Vector2(x0, y0 + ts))
				borders.append(Vector2(x0 + ts, y0 + ts))

	return {
		"version": t_ver,
		"mode": 2,
		"tex": ImageTexture.create_from_image(img),
		"borders": borders,
	}


func _draw() -> void:
	if controller == null or controller.camera == null:
		return

	var ts: int = GameData.TILE_SIZE
	var cs: int = GameData.CHUNK_SIZE
	var chunk_world_size := float(cs * ts)
	var cam: Camera2D = controller.camera
	var vp_size := get_viewport_rect().size
	var half_w := (vp_size.x * 0.5) / maxf(0.25, cam.zoom.x)
	var half_h := (vp_size.y * 0.5) / maxf(0.25, cam.zoom.y)
	var cam_pos := cam.position

	var min_c := int(floor((cam_pos.x - half_w) / float(ts))) - 2
	var max_c := int(ceil((cam_pos.x + half_w) / float(ts))) + 2
	var min_r := int(floor((cam_pos.y - half_h) / float(ts))) - 2
	var max_r := int(ceil((cam_pos.y + half_h) / float(ts))) + 2

	var min_cx := int(floor(float(min_c) / float(cs)))
	var max_cx := int(floor(float(max_c) / float(cs)))
	var min_cy := int(floor(float(min_r) / float(cs)))
	var max_cy := int(floor(float(max_r) / float(cs)))

	var ground_mod: Color = _smooth_ground_mod
	var s_idx: int = int(controller.season_index)
	var is_drought: bool = controller.drought_timer > 0.0

	if s_idx != _terrain_cache_season or is_drought != _terrain_cache_drought:
		_terrain_chunk_cache.clear()
		_terrain_cache_season = s_idx
		_terrain_cache_drought = is_drought

	var t_ver: int = int(controller.territory_version)
	if t_ver != _fog_cache_version:
		_fog_chunk_cache.clear()
		_fog_cache_version = t_ver

	# 1. Single-call tiled pixel grass background across visible camera rect
	var tile_draw_size: float = float(grass_tex.get_width()) if grass_tex != null else 192.0
	var start_x: float = floorf((cam_pos.x - half_w - tile_draw_size) / tile_draw_size) * tile_draw_size
	var end_x: float = cam_pos.x + half_w + tile_draw_size
	var start_y: float = floorf((cam_pos.y - half_h - tile_draw_size) / tile_draw_size) * tile_draw_size
	var end_y: float = cam_pos.y + half_h + tile_draw_size
	var bg_rect := Rect2(start_x, start_y, end_x - start_x, end_y - start_y)
	if grass_tex != null:
		draw_texture_rect(grass_tex, bg_rect, true, ground_mod)
	else:
		draw_rect(bg_rect, Color(0.28, 0.56, 0.28) * ground_mod)

	# 2. Chunk-baked biome tiles & ambient details + sparse animated shimmer
	var baked_this_frame := 0
	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var cpos := Vector2i(cx, cy)
			if not _terrain_chunk_cache.has(cpos):
				if baked_this_frame < _MAX_BAKES_PER_FRAME or _terrain_chunk_cache.size() < 25:
					_terrain_chunk_cache[cpos] = _bake_terrain_chunk(cpos, s_idx, is_drought)
					baked_this_frame += 1
				else:
					continue
			var entry: Dictionary = _terrain_chunk_cache[cpos]
			var ctex: ImageTexture = entry["tex"]
			if ctex != null:
				var crect := Rect2(cx * chunk_world_size, cy * chunk_world_size, chunk_world_size, chunk_world_size)
				draw_texture_rect(ctex, crect, false, ground_mod)
			var anim_cells: Array = entry["anim_cells"]
			for ac in anim_cells:
				var v: Vector3i = ac
				var ac_x := float(v.x * ts)
				var ac_y := float(v.y * ts)
				if v.z == 1:
					var shimmer_x := ac_x + 10.0 + fmod(anim_time * 12.0 + float(absi(v.y * 13 + v.x * 7)), 20.0)
					draw_rect(Rect2(shimmer_x, ac_y + 18.0, 9.0, 2.0), Color(0.84, 0.97, 1.0, 0.48))
				elif v.z == 4:
					var pulse := 0.28 + 0.18 * sin(anim_time * 2.8 + float(v.x + v.y))
					draw_rect(Rect2(ac_x + 14, ac_y + 12, 8, 8), Color(0.28, 0.88, 1.0, pulse))
				elif v.z == 5:
					var glow := 0.32 + 0.18 * sin(anim_time * 3.4 + float(v.x * 2 - v.y))
					draw_rect(Rect2(ac_x + 8, ac_y + 24, 16, 4), Color(1.0, 0.44, 0.14, glow))

	# 2B. Irrigated moist soil tint & seasonal crop furrow cues (type-bucketed)
	for bid in controller.get_buildings_of_type("sprinkler"):
		if not controller.buildings.has(bid):
			continue
		var b: Dictionary = controller.buildings[bid]
		if bool(b.get("on_fire", false)):
			continue
		var bcell: Vector2i = b["cell"]
		if bcell.x < min_c - 5 or bcell.x > max_c + 5 or bcell.y < min_r - 5 or bcell.y > max_r + 5:
			continue
		var srad := 165.0 + float(int(b.get("level", 1)) - 1) * 45.0
		draw_circle(b["world_pos"], srad, Color(0.18, 0.56, 0.78, 0.08))
		draw_arc(b["world_pos"], srad, 0.0, TAU, 36, Color(0.40, 0.86, 1.0, 0.22), 1.5)

	for ftype in ["farm", "orchard"]:
		for bid in controller.get_buildings_of_type(ftype):
			if not controller.buildings.has(bid):
				continue
			var b: Dictionary = controller.buildings[bid]
			var bcell: Vector2i = b["cell"]
			if bcell.x < min_c - 2 or bcell.x > max_c + 2 or bcell.y < min_r - 2 or bcell.y > max_r + 2:
				continue
			var brect := Rect2(bcell.x * ts, bcell.y * ts, ts, ts)
			if bool(b.get("is_irrigated", false)):
				draw_rect(Rect2(brect.position.x - 3, brect.position.y - 3, ts + 6, ts + 6), Color(0.10, 0.26, 0.32, 0.42))
				draw_rect(Rect2(brect.position.x - 1, brect.position.y - 1, ts + 2, ts + 2), Color(0.28, 0.78, 0.96, 0.45), false, 1.5)
			if ftype == "farm":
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

	# 2C. Player-built roads, bridges & flowerbeds (above terrain, under fog)
	_draw_surfaces(ts, min_c, max_c, min_r, max_r, ground_mod)

	# 2D. Discovered & unlocked frontier landmarks (distinct outlines before/after investigation)
	_draw_landmarks(ts, min_c, max_c, min_r, max_r, ground_mod)

	# 3. Chunk-baked uncharted frontier fog overlay + glowing border
	var border_col := Color(0.44, 0.96, 0.82, 0.68)
	var fog_fill := Color(0.05, 0.07, 0.12, 0.52)
	var fog_baked := 0
	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var cpos := Vector2i(cx, cy)
			var crect := Rect2(cx * chunk_world_size, cy * chunk_world_size, chunk_world_size, chunk_world_size)
			if not _fog_chunk_cache.has(cpos):
				if fog_baked >= 2:
					draw_rect(crect, fog_fill)
					continue
				_fog_chunk_cache[cpos] = _bake_fog_chunk(cpos, t_ver)
				fog_baked += 1
			var fentry: Dictionary = _fog_chunk_cache[cpos]
			var mode: int = int(fentry["mode"])
			if mode == 0:
				continue
			if mode == 1:
				draw_rect(crect, fog_fill)
			else:
				var ftex: ImageTexture = fentry["tex"]
				if ftex != null:
					draw_texture_rect(ftex, crect, false)
			var borders: PackedVector2Array = fentry.get("borders", PackedVector2Array())
			if borders.size() >= 2:
				draw_multiline(borders, border_col, 2.5)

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
		var nb_sel: Dictionary = controller.get_building_neighborhood_info(controller.selected_building_id)
		for src in nb_sel.get("sources", []):
			var sc: Vector2i = src["cell"]
			var s_pos := Vector2(sc.x * ts + ts * 0.5, sc.y * ts + ts * 0.5)
			var b_pos := Vector2(scell.x * ts + ts * 0.5, scell.y * ts + ts * 0.5)
			var scol := Color(0.96, 0.42, 0.34, 0.85) if str(src["source_type"]) == "smelter" else Color(0.42, 0.96, 0.64, 0.85)
			draw_rect(Rect2(sc.x * ts + 2, sc.y * ts + 2, ts - 4, ts - 4), scol, false, 2.0)
			draw_line(b_pos, s_pos, scol, 2.0)

	# 5. Subtle build grid + ghost preview when placing a building, surface, or demolishing
	if not controller.selected_build_id.is_empty() or not controller.selected_surface_id.is_empty() or controller.demolish_mode:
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
		elif not controller.selected_surface_id.is_empty():
			_draw_surface_preview(ts, hover_cell)
		elif controller.selected_build_id == "wall" and controller.is_dragging_wall and not controller.wall_preview_cells.is_empty():
			_draw_wall_batch_preview(ts)
		else:
			var can_place: bool = controller.can_place_building(controller.selected_build_id, hover_cell)
			var fill_c := Color(0.25, 0.92, 0.4, 0.38) if can_place else Color(0.95, 0.22, 0.22, 0.42)
			var border_c := Color(0.35, 1.0, 0.5, 0.95) if can_place else Color(1.0, 0.35, 0.35, 0.95)
			draw_rect(hrect, fill_c)
			draw_rect(hrect, border_c, false, 2.0)
			_draw_neighborhood_hover_highlights(ts, controller.selected_build_id, hover_cell)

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
					var btex: Texture2D = _get_preview_tex(spr_path)
					if btex != null:
						var s_rect := Rect2(hrect.position.x - 4, hrect.position.y - 12, ts + 8, ts + 8)
						var gcol := Color(0.75, 1.0, 0.8, 0.72) if can_place else Color(1.0, 0.55, 0.55, 0.72)
						draw_texture_rect(btex, s_rect, false, gcol)

	# 5B. AI natural-language build plan blueprint preview (before player confirmation)
	if not controller.ai_plan_preview_cells.is_empty():
		var pbtype: String = str(controller.active_ai_build_plan.get("building_type", "house"))
		var pbdef: Dictionary = GameData.BUILDINGS.get(pbtype, {})
		var pspr: String = str(pbdef.get("sprite", ""))
		var ptex: Texture2D = _get_preview_tex(pspr) if not pspr.is_empty() else null
		var pulse: float = 0.78 + 0.18 * sin(anim_time * 3.6)
		for pc in controller.ai_plan_preview_cells:
			var prect := Rect2(pc.x * ts, pc.y * ts, ts, ts)
			draw_rect(prect, Color(0.18, 0.86, 0.96, 0.34))
			draw_rect(prect, Color(0.38, 0.98, 1.0, pulse), false, 2.5)
			if ptex != null:
				draw_texture_rect(ptex, Rect2(prect.position.x - 4, prect.position.y - 12, ts + 8, ts + 8), false, Color(0.72, 0.98, 1.0, 0.72))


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


func _draw_surfaces(ts: int, min_c: int, max_c: int, min_r: int, max_r: int, ground_mod: Color) -> void:
	if controller.surfaces.is_empty():
		return
	var fts := float(ts)
	var half := fts * 0.5

	for cell_v in controller.surfaces.keys():
		var cell: Vector2i = cell_v
		if cell.x < min_c - 1 or cell.x > max_c + 1 or cell.y < min_r - 1 or cell.y > max_r + 1:
			continue
		var sinfo: Dictionary = controller.surfaces[cell]
		var stype: String = str(sinfo.get("type", ""))
		var x0 := float(cell.x * ts)
		var y0 := float(cell.y * ts)

		if stype == "dirt_road" or stype == "stone_road":
			_draw_road_cell(cell, stype, x0, y0, fts, half, ground_mod)
		elif stype == "flowerbed":
			_draw_flowerbed_cell(cell, x0, y0, fts, ground_mod)
		elif stype == "bridge":
			var bid: int = int(sinfo.get("bridge_id", 0))
			_draw_bridge_cell(cell, bid, x0, y0, fts, ground_mod)


func _draw_road_cell(cell: Vector2i, stype: String, x0: float, y0: float, fts: float, half: float, ground_mod: Color) -> void:
	var n_l := SurfaceRules.is_road_like(controller.surface_at(cell + Vector2i(-1, 0)))
	var n_r := SurfaceRules.is_road_like(controller.surface_at(cell + Vector2i(1, 0)))
	var n_u := SurfaceRules.is_road_like(controller.surface_at(cell + Vector2i(0, -1)))
	var n_d := SurfaceRules.is_road_like(controller.surface_at(cell + Vector2i(0, 1)))

	var outline_c := Color(0.17, 0.11, 0.08, 0.92) * ground_mod
	var base_c := (Color(0.62, 0.45, 0.27, 1.0) if stype == "dirt_road" else Color(0.57, 0.54, 0.49, 1.0)) * ground_mod
	var hi_c := (Color(0.75, 0.56, 0.35, 1.0) if stype == "dirt_road" else Color(0.71, 0.69, 0.64, 1.0)) * ground_mod
	var sh_c := (Color(0.45, 0.31, 0.18, 1.0) if stype == "dirt_road" else Color(0.36, 0.35, 0.32, 1.0)) * ground_mod

	var arm_w := 24.0
	var pad := (fts - arm_w) * 0.5
	var cx := x0 + half
	var cy := y0 + half

	# Dark warm outline backing
	draw_rect(Rect2(x0 + pad - 2.0, y0 + pad - 2.0, arm_w + 4.0, arm_w + 4.0), outline_c)
	if n_l:
		draw_rect(Rect2(x0, cy - arm_w * 0.5 - 2.0, half + 2.0, arm_w + 4.0), outline_c)
	if n_r:
		draw_rect(Rect2(cx - 2.0, cy - arm_w * 0.5 - 2.0, half + 2.0, arm_w + 4.0), outline_c)
	if n_u:
		draw_rect(Rect2(cx - arm_w * 0.5 - 2.0, y0, arm_w + 4.0, half + 2.0), outline_c)
	if n_d:
		draw_rect(Rect2(cx - arm_w * 0.5 - 2.0, cy - 2.0, arm_w + 4.0, half + 2.0), outline_c)

	# Road body fill
	draw_rect(Rect2(x0 + pad, y0 + pad, arm_w, arm_w), base_c)
	if n_l:
		draw_rect(Rect2(x0, cy - arm_w * 0.5, half, arm_w), base_c)
	if n_r:
		draw_rect(Rect2(cx, cy - arm_w * 0.5, half, arm_w), base_c)
	if n_u:
		draw_rect(Rect2(cx - arm_w * 0.5, y0, arm_w, half), base_c)
	if n_d:
		draw_rect(Rect2(cx - arm_w * 0.5, cy, arm_w, half), base_c)

	# Pixel stones / pebbles detail
	if stype == "stone_road":
		draw_rect(Rect2(cx - 8.0, cy - 8.0, 7.0, 6.0), hi_c)
		draw_rect(Rect2(cx + 2.0, cy - 7.0, 6.0, 5.0), sh_c)
		draw_rect(Rect2(cx - 7.0, cy + 2.0, 6.0, 6.0), sh_c)
		draw_rect(Rect2(cx + 1.0, cy + 1.0, 8.0, 7.0), hi_c)
	else:
		draw_rect(Rect2(cx - 6.0, cy - 5.0, 4.0, 3.0), hi_c)
		draw_rect(Rect2(cx + 3.0, cy + 3.0, 5.0, 3.0), sh_c)


func _draw_bridge_cell(cell: Vector2i, bid: int, x0: float, y0: float, fts: float, ground_mod: Color) -> void:
	var br: Dictionary = controller.bridges.get(bid, {})
	var horiz: bool = true
	if not br.is_empty():
		var s: Vector2i = br["start"]
		var e: Vector2i = br["end"]
		horiz = (s.y == e.y)

	var out_c := Color(0.17, 0.11, 0.08, 1.0) * ground_mod
	var wood_base := Color(0.55, 0.32, 0.17, 1.0) * ground_mod
	var wood_hi := Color(0.70, 0.45, 0.26, 1.0) * ground_mod
	var wood_sh := Color(0.34, 0.19, 0.11, 1.0) * ground_mod
	var wcells: Array = br.get("water_cells", [])
	var is_first: bool = (not wcells.is_empty() and wcells[0] == cell)
	var is_last: bool = (not wcells.is_empty() and wcells[wcells.size() - 1] == cell)

	if horiz:
		draw_rect(Rect2(x0, y0 + 6.0, fts, fts - 12.0), out_c)
		draw_rect(Rect2(x0, y0 + 8.0, fts, fts - 16.0), wood_base)
		# Top & bottom wooden railings
		draw_rect(Rect2(x0, y0 + 7.0, fts, 4.0), wood_hi)
		draw_rect(Rect2(x0, y0 + fts - 11.0, fts, 4.0), wood_sh)
		for px in range(4, int(fts), 10):
			draw_rect(Rect2(x0 + float(px), y0 + 11.0, 6.0, fts - 22.0), wood_hi if (px % 20) == 4 else wood_base)
			draw_rect(Rect2(x0 + float(px) + 6.0, y0 + 11.0, 2.0, fts - 22.0), wood_sh)
		# End-of-bridge bank apron seams
		if is_first:
			draw_rect(Rect2(x0 - 5.0, y0 + 8.0, 7.0, fts - 16.0), out_c)
			draw_rect(Rect2(x0 - 4.0, y0 + 10.0, 5.0, fts - 20.0), wood_hi)
		if is_last:
			draw_rect(Rect2(x0 + fts - 2.0, y0 + 8.0, 7.0, fts - 16.0), out_c)
			draw_rect(Rect2(x0 + fts - 1.0, y0 + 10.0, 5.0, fts - 20.0), wood_hi)
	else:
		draw_rect(Rect2(x0 + 6.0, y0, fts - 12.0, fts), out_c)
		draw_rect(Rect2(x0 + 8.0, y0, fts - 16.0, fts), wood_base)
		draw_rect(Rect2(x0 + 7.0, y0, 4.0, fts), wood_hi)
		draw_rect(Rect2(x0 + fts - 11.0, y0, 4.0, fts), wood_sh)
		for py in range(4, int(fts), 10):
			draw_rect(Rect2(x0 + 11.0, y0 + float(py), fts - 22.0, 6.0), wood_hi if (py % 20) == 4 else wood_base)
			draw_rect(Rect2(x0 + 11.0, y0 + float(py) + 6.0, fts - 22.0, 2.0), wood_sh)
		if is_first:
			draw_rect(Rect2(x0 + 8.0, y0 - 5.0, fts - 16.0, 7.0), out_c)
			draw_rect(Rect2(x0 + 10.0, y0 - 4.0, fts - 20.0, 5.0), wood_hi)
		if is_last:
			draw_rect(Rect2(x0 + 8.0, y0 + fts - 2.0, fts - 16.0, 7.0), out_c)
			draw_rect(Rect2(x0 + 10.0, y0 + fts - 1.0, fts - 20.0, 5.0), wood_hi)


func _draw_flowerbed_cell(cell: Vector2i, x0: float, y0: float, fts: float, ground_mod: Color) -> void:
	var out_c := Color(0.17, 0.11, 0.08, 1.0) * ground_mod
	var frame_c := Color(0.55, 0.32, 0.17, 1.0) * ground_mod
	var frame_hi := Color(0.70, 0.45, 0.26, 1.0) * ground_mod
	var soil_c := Color(0.30, 0.20, 0.13, 1.0) * ground_mod
	var leaf_c := Color(0.32, 0.62, 0.25, 1.0) * ground_mod
	var leaf_hi := Color(0.49, 0.78, 0.32, 1.0) * ground_mod

	# Wooden planter border + soil
	draw_rect(Rect2(x0 + 4.0, y0 + 5.0, fts - 8.0, fts - 10.0), out_c)
	draw_rect(Rect2(x0 + 6.0, y0 + 7.0, fts - 12.0, fts - 14.0), frame_c)
	draw_rect(Rect2(x0 + 6.0, y0 + 7.0, fts - 12.0, 3.0), frame_hi)
	draw_rect(Rect2(x0 + 9.0, y0 + 10.0, fts - 18.0, fts - 20.0), soil_c)

	# Foliage tufts
	draw_rect(Rect2(x0 + 11.0, y0 + 13.0, 9.0, 8.0), leaf_c)
	draw_rect(Rect2(x0 + 24.0, y0 + 14.0, 10.0, 8.0), leaf_hi)
	draw_rect(Rect2(x0 + 14.0, y0 + 23.0, 12.0, 9.0), leaf_c)
	draw_rect(Rect2(x0 + 27.0, y0 + 24.0, 8.0, 8.0), leaf_hi)

	# Blossoms (deterministic color variation by cell hash)
	var h := _tile_hash(cell.x, cell.y)
	var b1 := (Color(0.98, 0.84, 0.30) if (h % 2) == 0 else Color(0.96, 0.45, 0.56)) * ground_mod
	var b2 := (Color(0.98, 0.52, 0.36) if (h % 3) == 0 else Color(0.96, 0.92, 0.72)) * ground_mod
	draw_rect(Rect2(x0 + 13.0, y0 + 14.0, 4.0, 4.0), b1)
	draw_rect(Rect2(x0 + 26.0, y0 + 15.0, 4.0, 4.0), b2)
	draw_rect(Rect2(x0 + 18.0, y0 + 25.0, 4.0, 4.0), b2)
	draw_rect(Rect2(x0 + 29.0, y0 + 26.0, 4.0, 4.0), b1)


func _draw_surface_preview(ts: int, hover_cell: Vector2i) -> void:
	var sid: String = controller.selected_surface_id
	var start_c: Vector2i = controller.surface_drag_start if controller.is_dragging_surface else hover_cell
	var end_c: Vector2i = controller.surface_drag_end if controller.is_dragging_surface else hover_cell
	var info: Dictionary = controller.get_surface_batch_preview_info(sid, start_c, end_c)
	var ok: bool = bool(info.get("ok", false))
	var cells: Array = info.get("cells", [])
	var fill_c := Color(0.24, 0.90, 0.42, 0.38) if ok else Color(0.95, 0.25, 0.25, 0.42)
	var border_c := Color(0.38, 1.0, 0.52, 0.95) if ok else Color(1.0, 0.36, 0.36, 0.95)
	for c_v in cells:
		var c: Vector2i = c_v
		var rect := Rect2(c.x * ts, c.y * ts, ts, ts)
		draw_rect(rect, fill_c)
		draw_rect(rect, border_c, false, 2.0)
	if sid == "flowerbed":
		_draw_neighborhood_hover_highlights(ts, "flowerbed", hover_cell)


func _draw_neighborhood_hover_highlights(ts: int, cand_id: String, hover_cell: Vector2i) -> void:
	if not cand_id in ["house", "bakery", "warehouse", "smelter", "flowerbed"]:
		return
	var prev: Dictionary = controller.get_neighborhood_preview_at(cand_id, hover_cell)
	for aff in prev.get("affected", []):
		var ac: Vector2i = aff["cell"]
		var pos_ok: bool = bool(aff.get("is_positive", true))
		var hcol := Color(0.36, 0.98, 0.60, 0.42) if pos_ok else Color(1.0, 0.34, 0.28, 0.42)
		var bcol := Color(0.45, 1.0, 0.72, 0.95) if pos_ok else Color(1.0, 0.42, 0.36, 0.95)
		var r := Rect2(ac.x * ts + 2, ac.y * ts + 2, ts - 4, ts - 4)
		draw_rect(r, hcol)
		draw_rect(r, bcol, false, 2.5)
		var c0 := Vector2(hover_cell.x * ts + ts * 0.5, hover_cell.y * ts + ts * 0.5)
		var c1 := Vector2(ac.x * ts + ts * 0.5, ac.y * ts + ts * 0.5)
		draw_line(c0, c1, bcol, 2.0)


func _draw_landmarks(ts: int, min_c: int, max_c: int, min_r: int, max_r: int, ground_mod: Color) -> void:
	if controller.landmarks_by_id.is_empty():
		return
	var fts := float(ts)
	for lm_id in controller.landmarks_by_id.keys():
		var lm: Dictionary = controller.landmarks_by_id[lm_id]
		var cell: Vector2i = lm["cell"]
		if cell.x < min_c - 1 or cell.x > max_c + 1 or cell.y < min_r - 1 or cell.y > max_r + 1:
			continue
		if not controller.is_cell_unlocked(cell):
			continue

		var x0 := float(cell.x * ts)
		var y0 := float(cell.y * ts)
		var outcome: String = str(lm.get("outcome", ""))
		var pad_rect := Rect2(x0 + 3.0, y0 + 3.0, fts - 6.0, fts - 6.0)
		var pad_col := Color(0.36, 0.31, 0.25, 0.65) if outcome.is_empty() else Color(0.26, 0.28, 0.30, 0.70)
		if outcome == "outpost":
			pad_col = Color(0.45, 0.38, 0.26, 0.72)
		draw_rect(pad_rect, pad_col * ground_mod)

		if outcome.is_empty():
			var pulse: float = 0.72 + 0.24 * sin(anim_time * 3.2)
			var ucol := Color(1.0, 0.82, 0.28, pulse)
			draw_rect(Rect2(x0 + 1.0, y0 + 1.0, fts - 2.0, fts - 2.0), ucol, false, 2.5)
			# Corner markers highlight unresolved landmark
			draw_rect(Rect2(x0 + 2.0, y0 + 2.0, 6.0, 6.0), ucol)
			draw_rect(Rect2(x0 + fts - 8.0, y0 + 2.0, 6.0, 6.0), ucol)
		else:
			var rcol := Color(0.42, 0.86, 0.74, 0.90)
			if outcome == "ruins":
				rcol = Color(0.62, 0.65, 0.72, 0.85)
			draw_rect(Rect2(x0 + 2.0, y0 + 2.0, fts - 4.0, fts - 4.0), rcol, false, 2.0)
			draw_circle(Vector2(x0 + fts - 8.0, y0 + 8.0), 3.5, rcol)
