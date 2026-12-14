## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: terrain. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func get_town_center_pos() -> Vector2:
	var ts := float(GameData.TILE_SIZE)
	return Vector2(0.5 * ts, 0.5 * ts)


static func _cell_to_world(cell: Vector2i) -> Vector2:
	var ts := float(GameData.TILE_SIZE)
	return Vector2((cell.x + 0.5) * ts, (cell.y + 0.5) * ts)


static func _world_to_cell(wpos: Vector2) -> Vector2i:
	var ts := float(GameData.TILE_SIZE)
	return Vector2i(int(floor(wpos.x / ts)), int(floor(wpos.y / ts)))


static func _cell_to_chunk(cell: Vector2i) -> Vector2i:
	var cs := float(GameData.CHUNK_SIZE)
	return Vector2i(int(floor(float(cell.x) / cs)), int(floor(float(cell.y) / cs)))


static func _init_noise(scene: TownScene, seed_val: int) -> void:
	scene.world_seed = seed_val
	scene.noise_elev = FastNoiseLite.new()
	scene.noise_elev.seed = scene.world_seed
	scene.noise_elev.noise_type = FastNoiseLite.TYPE_SIMPLEX
	scene.noise_elev.frequency = 0.026
	scene.noise_elev.fractal_octaves = 3

	scene.noise_moist = FastNoiseLite.new()
	scene.noise_moist.seed = scene.world_seed + 1337
	scene.noise_moist.noise_type = FastNoiseLite.TYPE_SIMPLEX
	scene.noise_moist.frequency = 0.024
	scene.noise_moist.fractal_octaves = 3

	scene.noise_river = FastNoiseLite.new()
	scene.noise_river.seed = scene.world_seed + 4242
	scene.noise_river.noise_type = FastNoiseLite.TYPE_SIMPLEX
	scene.noise_river.frequency = 0.042
	scene.noise_river.fractal_octaves = 2

	scene.noise_magic = FastNoiseLite.new()
	scene.noise_magic.seed = scene.world_seed + 9001
	scene.noise_magic.noise_type = FastNoiseLite.TYPE_SIMPLEX
	scene.noise_magic.frequency = 0.032
	scene.noise_magic.fractal_octaves = 2

	scene.noise_forest = FastNoiseLite.new()
	scene.noise_forest.seed = scene.world_seed + 5511
	scene.noise_forest.noise_type = FastNoiseLite.TYPE_SIMPLEX
	scene.noise_forest.frequency = 0.105
	scene.noise_forest.fractal_octaves = 2

	scene.noise_ore = FastNoiseLite.new()
	scene.noise_ore.seed = scene.world_seed + 7733
	scene.noise_ore.noise_type = FastNoiseLite.TYPE_SIMPLEX
	scene.noise_ore.frequency = 0.155
	scene.noise_ore.fractal_octaves = 2

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(scene.world_seed, 314159))
	# Choose a scenic diagonal or flowing river angle so it sweeps visibly across the 16:9 viewport
	var angle := rng.randf_range(0.45, 1.25) if rng.randf() < 0.65 else rng.randf_range(-1.25, -0.45)
	scene._river_dir = Vector2(cos(angle), sin(angle))
	scene._river_perp = Vector2(-sin(angle), cos(angle))
	var abs_y := absf(scene._river_perp.y)
	var base_dist := rng.randf_range(5.8, 6.6) if abs_y > 0.72 else rng.randf_range(6.4, 7.6)
	scene._river_offset = base_dist * (1.0 if rng.randf() < 0.5 else -1.0)
	scene._river_phase1 = rng.randf_range(0.0, TAU)
	scene._river_phase2 = rng.randf_range(0.0, TAU)
	scene._river_m0 = _river_meander_raw(scene, 0.0, 0)


static func _river_meander_raw(scene: TownScene, u: float, band_idx: int) -> float:
	var p1 := scene._river_phase1 + float(band_idx) * 2.13
	var p2 := scene._river_phase2 + float(band_idx) * 1.47
	return (
		4.0 * sin(u * 0.082 + p1)
		+ 2.1 * sin(u * 0.175 + p2)
		+ 2.4 * scene.noise_river.get_noise_2d(u * 0.55, float(band_idx) * 37.0 + 11.3)
	)


static func _is_river_cell(scene: TownScene, cell: Vector2i) -> bool:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var u := fx * scene._river_dir.x + fy * scene._river_dir.y
	var v := fx * scene._river_perp.x + fy * scene._river_perp.y

	# Primary & parallel repeating frontier rivers (spacing 42 tiles, always 2-3 tiles wide)
	var spacing := 42.0
	var band_idx := int(round((v - scene._river_offset) / spacing))
	var base_v := scene._river_offset + float(band_idx) * spacing
	var offset_m := _river_meander_raw(scene, u, band_idx) - (scene._river_m0 if band_idx == 0 else 0.0)
	var center_v := base_v + offset_m
	# Keep main river gracefully outside the starting plaza without ever pinching it
	if band_idx == 0 and absf(u) < 9.0:
		var sgn := 1.0 if scene._river_offset >= 0.0 else -1.0
		if center_v * sgn < 5.9:
			center_v = 5.9 * sgn
	var half_w := clampf(
		1.28 + 0.28 * sin(u * 0.12 + scene._river_phase2 + float(band_idx))
		+ 0.22 * scene.noise_river.get_noise_2d(u * 0.85, -23.1 + float(band_idx) * 17.0),
		1.12,
		1.78
	)
	if absf(v - center_v) <= half_w:
		return true

	# Secondary outer tributaries flowing across outer frontier bands (outside starter valley)
	var trib_spacing := 54.0
	var t_idx := int(round(u / trib_spacing))
	if t_idx != 0:
		var t_center_u := float(t_idx) * trib_spacing + 3.6 * sin(v * 0.095 + float(t_idx) * 1.9 + scene._river_phase1)
		var t_half_w := clampf(1.16 + 0.18 * sin(v * 0.15 + float(t_idx)), 1.08, 1.42)
		if absf(u - t_center_u) <= t_half_w:
			return true
	return false


static func _is_pond_cell(scene: TownScene, cell: Vector2i) -> bool:
	var fx := float(cell.x)
	var fy := float(cell.y)
	if fx * fx + fy * fy < 88.0:
		return false
	var macro := 24
	var mx := int(floor(fx / float(macro)))
	var my := int(floor(fy / float(macro)))
	if mx == 0 and my == 0:
		return false
	var h := absi(hash(Vector3i(scene.world_seed + 601, mx, my)))
	if (h % 100) >= 48:
		return false
	var cx := float(mx * macro) + 6.0 + float((h / 100) % (macro - 12))
	var cy := float(my * macro) + 6.0 + float((h / 2300) % (macro - 12))
	if cx * cx + cy * cy < 110.0:
		return false
	# Ponds only sit in low/moderate terrain valleys, never on high rocky peaks
	if scene.noise_elev.get_noise_2d(cx, cy) > 0.16:
		return false
	var rx := 2.1 + float((h / 51000) % 12) * 0.11
	var ry := 1.9 + float((h / 730000) % 11) * 0.11
	var dx := (fx - cx) / rx
	var dy := (fy - cy) / ry
	var wobble := 0.18 * scene.noise_river.get_noise_2d(fx * 2.4, fy * 2.4)
	return (dx * dx + dy * dy) <= (1.0 + wobble)


static func _compute_terrain_type(scene: TownScene, cell: Vector2i) -> int:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var dist_center := Vector2(fx, fy).length()
	var plaza_edge := 3.55 + 0.32 * scene.noise_moist.get_noise_2d(fx * 4.0, fy * 4.0)
	if dist_center < plaza_edge:
		return 3 # Town dirt & cobblestone plaza
	if _is_river_cell(scene, cell) or _is_pond_cell(scene, cell):
		return 1 # Continuous river or natural valley pond
	var elev := scene.noise_elev.get_noise_2d(fx, fy)
	var moist := scene.noise_moist.get_noise_2d(fx, fy)
	var magic := scene.noise_magic.get_noise_2d(fx, fy)
	if magic > 0.34 and dist_center > 10.5:
		return 4 # Crystal Ruins (distinct mid/outer zone)
	if elev > 0.24 and moist < -0.14 and dist_center > 12.5:
		return 5 # Volcanic / Arid Frontier (outer rich ore zone)
	if elev > 0.20 and dist_center > 7.2:
		return 2 # Rocky Highlands (clustered stone/iron hills)
	return 0 # Lush Meadow / Forest Valley


static func _is_adjacent_to_water_raw(scene: TownScene, cell: Vector2i) -> bool:
	for dr in range(-1, 2):
		for dc in range(-1, 2):
			if dc == 0 and dr == 0:
				continue
			if _compute_terrain_type(scene, Vector2i(cell.x + dc, cell.y + dr)) == 1:
				return true
	return false


static func _pick_clustered_resource(scene: TownScene, cell: Vector2i, btype: int, dist_center: float, rng: RandomNumberGenerator) -> Dictionary:
	var fx := float(cell.x)
	var fy := float(cell.y)
	var forest_n := scene.noise_forest.get_noise_2d(fx, fy)
	var ore_n := scene.noise_ore.get_noise_2d(fx, fy)
	var roll := rng.randf()
	var dist_mult := 1.0 + clampf((dist_center - 8.0) / 36.0, 0.0, 0.65)
	var rtype := ""
	var base_min := 20
	var base_max := 32

	match btype:
		0: # Lush Meadow: clustered oak forests, forest-edge berry groves, clear farmland plains & riverbanks
			if _is_adjacent_to_water_raw(scene, cell):
				if roll < 0.06:
					rtype = "berry"
					base_min = 18
					base_max = 28
				elif roll < 0.085 and forest_n > 0.30:
					rtype = "wood"
					base_min = 24
					base_max = 34
			elif forest_n > 0.22:
				# Dense oak forest cluster (great Lumber Camp spot)
				if roll < 0.48:
					rtype = "wood"
					base_min = 26
					base_max = 38
				elif roll < 0.54:
					rtype = "berry"
					base_min = 18
					base_max = 28
			elif forest_n > 0.04:
				# Forest fringe: wild berry bushes & sparse boundary trees
				if roll < 0.11:
					rtype = "berry"
					base_min = 18
					base_max = 28
				elif roll < 0.18:
					rtype = "wood"
					base_min = 24
					base_max = 34
			elif ore_n > 0.54 and dist_center > 6.5:
				# Occasional compact limestone boulder outcrop on plains
				if roll < 0.42:
					rtype = "stone"
					base_min = 22
					base_max = 32
			else:
				# Open sunlit meadow kept spacious for farms & town building
				if roll < 0.022:
					rtype = "wood"
					base_min = 22
					base_max = 32
				elif roll < 0.036:
					rtype = "berry"
					base_min = 16
					base_max = 24
		2: # Rocky Highlands: distinct iron veins, gold seams, stone clusters + open quarry ground
			if ore_n > 0.34:
				if roll < 0.46:
					rtype = "ore"
					base_min = 26
					base_max = 38
				elif roll < 0.62:
					rtype = "stone"
					base_min = 26
					base_max = 38
			elif ore_n < -0.42:
				if roll < 0.40:
					rtype = "gold_ore"
					base_min = 24
					base_max = 36
				elif roll < 0.54:
					rtype = "ore"
					base_min = 24
					base_max = 34
			elif ore_n > 0.08:
				if roll < 0.32:
					rtype = "stone"
					base_min = 24
					base_max = 36
				elif roll < 0.40:
					rtype = "ore"
					base_min = 22
					base_max = 32
			elif roll < 0.04:
				rtype = "stone"
				base_min = 20
				base_max = 30
		4: # Crystal Ruins: concentrated crystal spires & ancient gold seams
			if ore_n > 0.24:
				if roll < 0.50:
					rtype = "crystal"
					base_min = 26
					base_max = 40
				elif roll < 0.62:
					rtype = "gold_ore"
					base_min = 24
					base_max = 36
			elif ore_n < -0.34:
				if roll < 0.38:
					rtype = "gold_ore"
					base_min = 26
					base_max = 38
				elif roll < 0.52:
					rtype = "ore"
					base_min = 24
					base_max = 34
			elif roll < 0.06:
				rtype = "crystal"
				base_min = 22
				base_max = 32
		5: # Volcanic Frontier: high-yield metal veins
			if ore_n > 0.22:
				if roll < 0.46:
					rtype = "ore"
					base_min = 30
					base_max = 44
				elif roll < 0.68:
					rtype = "gold_ore"
					base_min = 26
					base_max = 40
			elif ore_n < -0.30:
				if roll < 0.34:
					rtype = "stone"
					base_min = 26
					base_max = 38
				elif roll < 0.50:
					rtype = "gold_ore"
					base_min = 24
					base_max = 36
			elif roll < 0.05:
				rtype = "ore"
				base_min = 26
				base_max = 36

	if rtype.is_empty():
		return {}
	var amt := int(round(float(rng.randi_range(base_min, base_max)) * dist_mult))
	return {"type": rtype, "amount": amt}


static func get_terrain_at(scene: TownScene, cell: Vector2i) -> int:
	var cpos := _cell_to_chunk(cell)
	if not scene.chunks.has(cpos):
		return _compute_terrain_type(scene, cell)
	var cs := GameData.CHUNK_SIZE
	var lx := posmod(cell.x, cs)
	var ly := posmod(cell.y, cs)
	var arr: PackedInt32Array = scene.chunks[cpos]
	return arr[ly * cs + lx]
