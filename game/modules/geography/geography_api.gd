## Godot 4.5+ · res://tests/test_landmarks_e2e.tscn
## Pure map coordinate math, chunk bounds, and deterministic terrain generation.
## Preserves exact original seed/noise/river formulas without holding SceneTree nodes.
extends RefCounted


static func get_town_center_pos(tile_size: float) -> Vector2:
	return Vector2(0.5 * tile_size, 0.5 * tile_size)


static func cell_to_world(cell: Vector2i, tile_size: float) -> Vector2:
	return Vector2((float(cell.x) + 0.5) * tile_size, (float(cell.y) + 0.5) * tile_size)


static func world_to_cell(wpos: Vector2, tile_size: float) -> Vector2i:
	return Vector2i(int(floor(wpos.x / tile_size)), int(floor(wpos.y / tile_size)))


static func cell_to_chunk(cell: Vector2i, chunk_size: int) -> Vector2i:
	var cs := float(chunk_size)
	return Vector2i(int(floor(float(cell.x) / cs)), int(floor(float(cell.y) / cs)))


static func local_in_chunk(cell: Vector2i, chunk_size: int) -> Vector2i:
	var cpos := cell_to_chunk(cell, chunk_size)
	return Vector2i(cell.x - cpos.x * chunk_size, cell.y - cpos.y * chunk_size)


static func compute_visible_chunk_rect(
	cam_pos: Vector2,
	vp_size: Vector2,
	cam_zoom: Vector2,
	tile_size: float,
	chunk_size: int,
	pad_px: float = 96.0
) -> Rect2i:
	var chunk_px := tile_size * float(chunk_size)
	var half_w := (vp_size.x * 0.5) / maxf(0.25, cam_zoom.x)
	var half_h := (vp_size.y * 0.5) / maxf(0.25, cam_zoom.y)
	var min_cx := int(floor((cam_pos.x - half_w - pad_px) / chunk_px))
	var max_cx := int(floor((cam_pos.x + half_w + pad_px) / chunk_px))
	var min_cy := int(floor((cam_pos.y - half_h - pad_px) / chunk_px))
	var max_cy := int(floor((cam_pos.y + half_h + pad_px) / chunk_px))
	return Rect2i(min_cx, min_cy, max_cx - min_cx + 1, max_cy - min_cy + 1)


## Builds deterministic noise and river parameters matching the original settlement world formula.
static func create_terrain_context(seed_val: int) -> Dictionary:
	var n_elev := FastNoiseLite.new()
	n_elev.seed = seed_val
	n_elev.noise_type = FastNoiseLite.TYPE_SIMPLEX
	n_elev.frequency = 0.026
	n_elev.fractal_octaves = 3

	var n_moist := FastNoiseLite.new()
	n_moist.seed = seed_val + 1337
	n_moist.noise_type = FastNoiseLite.TYPE_SIMPLEX
	n_moist.frequency = 0.024
	n_moist.fractal_octaves = 3

	var n_river := FastNoiseLite.new()
	n_river.seed = seed_val + 4242
	n_river.noise_type = FastNoiseLite.TYPE_SIMPLEX
	n_river.frequency = 0.042
	n_river.fractal_octaves = 2

	var n_magic := FastNoiseLite.new()
	n_magic.seed = seed_val + 9001
	n_magic.noise_type = FastNoiseLite.TYPE_SIMPLEX
	n_magic.frequency = 0.032
	n_magic.fractal_octaves = 2

	var n_forest := FastNoiseLite.new()
	n_forest.seed = seed_val + 5511
	n_forest.noise_type = FastNoiseLite.TYPE_SIMPLEX
	n_forest.frequency = 0.105
	n_forest.fractal_octaves = 2

	var n_ore := FastNoiseLite.new()
	n_ore.seed = seed_val + 7733
	n_ore.noise_type = FastNoiseLite.TYPE_SIMPLEX
	n_ore.frequency = 0.155
	n_ore.fractal_octaves = 2

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(seed_val, 314159))
	var angle := rng.randf_range(0.45, 1.25) if rng.randf() < 0.65 else rng.randf_range(-1.25, -0.45)
	var rdir := Vector2(cos(angle), sin(angle))
	var rperp := Vector2(-sin(angle), cos(angle))
	var abs_y := absf(rperp.y)
	var base_dist := rng.randf_range(5.8, 6.6) if abs_y > 0.72 else rng.randf_range(6.4, 7.6)
	var roffset := base_dist * (1.0 if rng.randf() < 0.5 else -1.0)
	var p1 := rng.randf_range(0.0, TAU)
	var p2 := rng.randf_range(0.0, TAU)
	var ctx := {
		"world_seed": seed_val,
		"noise_elev": n_elev,
		"noise_moist": n_moist,
		"noise_river": n_river,
		"noise_magic": n_magic,
		"noise_forest": n_forest,
		"noise_ore": n_ore,
		"river_dir": rdir,
		"river_perp": rperp,
		"river_offset": roffset,
		"river_phase1": p1,
		"river_phase2": p2,
		"river_m0": 0.0,
	}
	ctx["river_m0"] = _river_meander_raw(ctx, 0.0, 0)
	return ctx


static func _river_meander_raw(ctx: Dictionary, u: float, band_idx: int) -> float:
	var p1: float = float(ctx["river_phase1"]) + float(band_idx) * 2.13
	var p2: float = float(ctx["river_phase2"]) + float(band_idx) * 1.47
	var n_river: FastNoiseLite = ctx["noise_river"]
	return (
		4.0 * sin(u * 0.082 + p1)
		+ 2.1 * sin(u * 0.175 + p2)
		+ 2.4 * n_river.get_noise_2d(u * 0.55, float(band_idx) * 37.0 + 11.3)
	)


static func _is_river_cell(ctx: Dictionary, cell: Vector2i) -> bool:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var rdir: Vector2 = ctx["river_dir"]
	var rperp: Vector2 = ctx["river_perp"]
	var roffset: float = float(ctx["river_offset"])
	var rp1: float = float(ctx["river_phase1"])
	var rp2: float = float(ctx["river_phase2"])
	var rm0: float = float(ctx["river_m0"])
	var n_river: FastNoiseLite = ctx["noise_river"]

	var u := fx * rdir.x + fy * rdir.y
	var v := fx * rperp.x + fy * rperp.y
	var spacing := 42.0
	var band_idx := int(round((v - roffset) / spacing))
	var base_v := roffset + float(band_idx) * spacing
	var offset_m := _river_meander_raw(ctx, u, band_idx) - (rm0 if band_idx == 0 else 0.0)
	var center_v := base_v + offset_m
	if band_idx == 0 and absf(u) < 9.0:
		var sgn := 1.0 if roffset >= 0.0 else -1.0
		if center_v * sgn < 5.9:
			center_v = 5.9 * sgn
	var half_w := clampf(
		1.28 + 0.28 * sin(u * 0.12 + rp2 + float(band_idx))
		+ 0.22 * n_river.get_noise_2d(u * 0.85, -23.1 + float(band_idx) * 17.0),
		1.12,
		1.78
	)
	if absf(v - center_v) <= half_w:
		return true

	var trib_spacing := 54.0
	var t_idx := int(round(u / trib_spacing))
	if t_idx != 0:
		var t_center_u := float(t_idx) * trib_spacing + 3.6 * sin(v * 0.095 + float(t_idx) * 1.9 + rp1)
		var t_half_w := clampf(1.16 + 0.18 * sin(v * 0.15 + float(t_idx)), 1.08, 1.42)
		if absf(u - t_center_u) <= t_half_w:
			return true
	return false


static func _is_pond_cell(ctx: Dictionary, cell: Vector2i) -> bool:
	var fx := float(cell.x)
	var fy := float(cell.y)
	if fx * fx + fy * fy < 88.0:
		return false
	var macro := 24
	var mx := int(floor(fx / float(macro)))
	var my := int(floor(fy / float(macro)))
	if mx == 0 and my == 0:
		return false
	var wseed: int = int(ctx["world_seed"])
	var h := absi(hash(Vector3i(wseed + 601, mx, my)))
	if (h % 100) >= 48:
		return false
	var cx := float(mx * macro) + 6.0 + float((h / 100) % (macro - 12))
	var cy := float(my * macro) + 6.0 + float((h / 2300) % (macro - 12))
	if cx * cx + cy * cy < 110.0:
		return false
	var n_elev: FastNoiseLite = ctx["noise_elev"]
	var n_river: FastNoiseLite = ctx["noise_river"]
	if n_elev.get_noise_2d(cx, cy) > 0.16:
		return false
	var rx := 2.1 + float((h / 51000) % 12) * 0.11
	var ry := 1.9 + float((h / 730000) % 11) * 0.11
	var dx := (fx - cx) / rx
	var dy := (fy - cy) / ry
	var wobble := 0.18 * n_river.get_noise_2d(fx * 2.4, fy * 2.4)
	return (dx * dx + dy * dy) <= (1.0 + wobble)


## Computes pure deterministic terrain type (0..5) for any world cell including negative & seam coordinates.
static func compute_terrain_type(ctx: Dictionary, cell: Vector2i) -> int:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var dist_center := Vector2(fx, fy).length()
	var n_moist: FastNoiseLite = ctx["noise_moist"]
	var plaza_edge := 3.55 + 0.32 * n_moist.get_noise_2d(fx * 4.0, fy * 4.0)
	if dist_center < plaza_edge:
		return 3
	if _is_river_cell(ctx, cell) or _is_pond_cell(ctx, cell):
		return 1
	var n_elev: FastNoiseLite = ctx["noise_elev"]
	var n_magic: FastNoiseLite = ctx["noise_magic"]
	var elev := n_elev.get_noise_2d(fx, fy)
	var moist := n_moist.get_noise_2d(fx, fy)
	var magic := n_magic.get_noise_2d(fx, fy)
	if magic > 0.34 and dist_center > 10.5:
		return 4
	if elev > 0.24 and moist < -0.14 and dist_center > 12.5:
		return 5
	if elev > 0.20 and dist_center > 7.2:
		return 2
	return 0


## Computes chunk terrain tile IDs without mutating resource nodes or visual caches.
static func generate_chunk_tiles(ctx: Dictionary, cpos: Vector2i, chunk_size: int) -> PackedInt32Array:
	var arr := PackedInt32Array()
	arr.resize(chunk_size * chunk_size)
	for ly in range(chunk_size):
		for lx in range(chunk_size):
			var cell := Vector2i(cpos.x * chunk_size + lx, cpos.y * chunk_size + ly)
			arr[ly * chunk_size + lx] = compute_terrain_type(ctx, cell)
	return arr
