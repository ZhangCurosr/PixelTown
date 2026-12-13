extends Node2D

var controller: Node = null
var anim_time: float = 0.0

const SMOKE_BUILDINGS := {
	"house": true,
	"bakery": true,
	"smelter": true,
	"blacksmith": true,
	"tavern": true,
	"brewery": true,
	"campfire": true,
}

const LIGHT_BUILDINGS := {
	"campfire": 110.0,
	"house": 66.0,
	"tavern": 82.0,
	"blacksmith": 78.0,
	"smelter": 86.0,
	"watchtower": 74.0,
	"radiant_tower": 94.0,
	"church": 88.0,
	"barracks": 76.0,
}


var _redraw_accum: float = 0.0


func _process(delta: float) -> void:
	anim_time += delta
	if controller == null:
		return
	var has_fast_fx: bool = (not controller.projectiles.is_empty()) or (not controller.active_repair_beams.is_empty()) or (not controller.active_radiant_beams.is_empty()) or (not controller.blast_effects.is_empty())
	if has_fast_fx:
		_redraw_accum = 0.0
		queue_redraw()
		return
	_redraw_accum += delta
	if _redraw_accum >= 0.033:
		_redraw_accum = 0.0
		queue_redraw()


func _draw() -> void:
	if controller == null or controller.camera == null:
		return

	var cam: Camera2D = controller.camera
	var vp_size := get_viewport_rect().size
	var half_w := (vp_size.x * 0.5) / maxf(0.25, cam.zoom.x)
	var half_h := (vp_size.y * 0.5) / maxf(0.25, cam.zoom.y)
	var cam_pos := cam.position

	# 0. Ambient Chimney Smoke & Warm Dusk/Night Torchlight Glow (type-bucketed)
	var dusk_glow := 0.0
	if float(controller.day_progress) > 0.62:
		dusk_glow = sin(((float(controller.day_progress) - 0.62) / 0.38) * PI)

	for btype in LIGHT_BUILDINGS.keys():
		var alpha_scale := maxf(dusk_glow, 0.35 if btype == "campfire" else 0.0)
		if alpha_scale <= 0.04:
			continue
		var base_r: float = float(LIGHT_BUILDINGS[btype])
		for bid in controller.get_buildings_of_type(btype):
			if not controller.buildings.has(bid):
				continue
			var b: Dictionary = controller.buildings[bid]
			var wpos: Vector2 = b["world_pos"]
			if absf(wpos.x - cam_pos.x) > half_w + 140.0 or absf(wpos.y - cam_pos.y) > half_h + 140.0:
				continue
			var flicker := 1.0 + sin(anim_time * 7.5 + float(bid) * 1.9) * 0.08
			var r := base_r * flicker
			draw_circle(wpos + Vector2(0, -6), r, Color(1.0, 0.72, 0.24, 0.11 * alpha_scale))
			draw_circle(wpos + Vector2(0, -6), r * 0.55, Color(1.0, 0.84, 0.36, 0.16 * alpha_scale))

	for btype in SMOKE_BUILDINGS.keys():
		for bid in controller.get_buildings_of_type(btype):
			if not controller.buildings.has(bid):
				continue
			var b: Dictionary = controller.buildings[bid]
			if bool(b.get("on_fire", false)):
				continue
			var wpos: Vector2 = b["world_pos"]
			if absf(wpos.x - cam_pos.x) > half_w + 140.0 or absf(wpos.y - cam_pos.y) > half_h + 140.0:
				continue
			var base_smoke_pos := wpos + Vector2(6.0 if btype != "campfire" else 0.0, -24.0)
			for p_idx in range(3):
				var cycle := fmod(anim_time * 0.52 + float(bid) * 0.37 + float(p_idx) * 0.33, 1.0)
				var sx := base_smoke_pos.x + sin(cycle * 5.0 + float(bid)) * 5.0 + cycle * 9.0
				var sy := base_smoke_pos.y - cycle * 26.0
				var sz := 3.5 + cycle * 4.5
				var sa := sin(cycle * PI) * (0.42 if btype == "smelter" or btype == "blacksmith" else 0.30)
				var scol := Color(0.84, 0.82, 0.80, sa) if btype != "smelter" else Color(0.55, 0.50, 0.48, sa)
				draw_rect(Rect2(sx - sz * 0.5, sy - sz * 0.5, sz, sz), scol)

	for bid in controller.get_buildings_of_type("sprinkler"):
		if not controller.buildings.has(bid):
			continue
		var b: Dictionary = controller.buildings[bid]
		if bool(b.get("on_fire", false)):
			continue
		var wpos: Vector2 = b["world_pos"]
		if absf(wpos.x - cam_pos.x) > half_w + 140.0 or absf(wpos.y - cam_pos.y) > half_h + 140.0:
			continue
		var nozzle_pos := wpos + Vector2(0.0, -18.0)
		var base_ang := anim_time * 2.6 + float(bid) * 0.7
		var max_spray := 42.0 + float(int(b.get("level", 1)) - 1) * 12.0
		for arm in range(4):
			var ang := base_ang + float(arm) * (PI * 0.5)
			var dir := Vector2(cos(ang), sin(ang))
			for drop_i in range(4):
				var prog := fmod(anim_time * 2.2 + float(drop_i) * 0.25 + float(arm) * 0.12, 1.0)
				var dist := 8.0 + prog * max_spray
				var arc_y := -sin(prog * PI) * 14.0
				var dp := nozzle_pos + dir * dist + Vector2(0.0, arc_y)
				var d_alpha := sin(prog * PI) * 0.90
				var d_sz := 3.5 if drop_i % 2 == 0 else 2.5
				draw_rect(Rect2(dp.x - d_sz * 0.5, dp.y - d_sz * 0.5, d_sz, d_sz), Color(0.45, 0.90, 1.0, d_alpha))
				if prog > 0.72:
					draw_rect(Rect2(dp.x - 1.5, dp.y - 1.5, 3.0, 3.0), Color(0.92, 0.98, 1.0, d_alpha * 0.9))

	# 0B. Floating pixel heart particles (from villager gifting & commissions)
	for hp in controller.heart_particles:
		var hpos: Vector2 = hp["pos"]
		var ttl: float = float(hp.get("ttl", 0.5))
		var max_ttl: float = maxf(0.1, float(hp.get("max_ttl", 1.2)))
		var a := clampf(ttl / max_ttl, 0.0, 1.0)
		var col: Color = hp.get("col", Color(1.0, 0.42, 0.62, 1.0))
		col.a = a
		var s: float = float(hp.get("size", 2.0))
		# Crisp 5x4 pixel-art heart shape
		draw_rect(Rect2(hpos.x - 2.0 * s, hpos.y - s, s, s), col)
		draw_rect(Rect2(hpos.x - s, hpos.y - 2.0 * s, s, 2.0 * s), col)
		draw_rect(Rect2(hpos.x, hpos.y - s, s, 2.0 * s), col)
		draw_rect(Rect2(hpos.x + s, hpos.y - 2.0 * s, s, 2.0 * s), col)
		draw_rect(Rect2(hpos.x + 2.0 * s, hpos.y - s, s, s), col)
		draw_rect(Rect2(hpos.x - s, hpos.y, 3.0 * s, s), col)
		draw_rect(Rect2(hpos.x, hpos.y + s, s, s), col)

	# 0C. Wandering Caravan golden arrival ring & lantern glow
	if bool(controller.caravan_active):
		var cpos: Vector2 = controller.caravan_world_pos
		var c_pulse := 1.0 + sin(anim_time * 4.5) * 0.12
		draw_circle(cpos + Vector2(0, -6), 44.0 * c_pulse, Color(1.0, 0.84, 0.30, 0.12))
		draw_arc(cpos + Vector2(0, 6), 34.0 * c_pulse, 0.0, TAU, 28, Color(1.0, 0.88, 0.36, 0.72), 2.2)

	# 1. Incoming raid marker beacon(s) + screen-edge directional arrow(s)
	var threat_points: Array[Dictionary] = []
	if controller.raid_warning_timer > 0.0:
		threat_points.append({"pos": controller.pending_raid_pos, "col": Color(1.0, 0.24, 0.18, 0.92)})
		var pulse_r := 28.0 + sin(anim_time * 8.0) * 11.0
		draw_arc(controller.pending_raid_pos, pulse_r, 0.0, TAU, 32, Color(1.0, 0.25, 0.2, 0.9), 3.0)
		draw_circle(controller.pending_raid_pos, 9.0, Color(1.0, 0.35, 0.2, 0.8))
		if controller.pending_has_flank:
			threat_points.append({"pos": controller.pending_flank_pos, "col": Color(1.0, 0.52, 0.16, 0.92)})
			var flank_r := 24.0 + sin(anim_time * 8.0 + 1.4) * 9.0
			draw_arc(controller.pending_flank_pos, flank_r, 0.0, TAU, 28, Color(1.0, 0.55, 0.18, 0.9), 2.8)
			draw_circle(controller.pending_flank_pos, 7.5, Color(1.0, 0.62, 0.22, 0.8))
	elif not controller.enemies.is_empty():
		var first_e: Node2D = controller.enemies[0]
		if is_instance_valid(first_e):
			threat_points.append({"pos": first_e.position, "col": Color(1.0, 0.24, 0.18, 0.92)})

	for tp in threat_points:
		var threat_pos: Vector2 = tp["pos"]
		var arrow_col: Color = tp["col"]
		var rel := threat_pos - cam_pos
		if absf(rel.x) > half_w * 0.82 or absf(rel.y) > half_h * 0.78:
			var dir := rel.normalized()
			var edge_x := clampf(dir.x * half_w * 0.84, -half_w * 0.84, half_w * 0.84)
			var edge_y := clampf(dir.y * half_h * 0.72, -half_h * 0.72, half_h * 0.72)
			var ind_pos := cam_pos + Vector2(edge_x, edge_y)
			var perp := Vector2(-dir.y, dir.x)
			var pulse := 1.0 + sin(anim_time * 9.0) * 0.16
			var pts := PackedVector2Array([
				ind_pos + dir * 18.0 * pulse,
				ind_pos - dir * 10.0 * pulse + perp * 12.0 * pulse,
				ind_pos - dir * 10.0 * pulse - perp * 12.0 * pulse,
			])
			draw_colored_polygon(pts, arrow_col)
			draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[0]]), Color(1.0, 0.92, 0.55, 0.95), 2.0)

	# 2. Active Repair Pylon beams & Radiant Tower prism beams
	for beam in controller.active_repair_beams:
		var b_from: Vector2 = beam["from"]
		var b_to: Vector2 = beam["to"]
		var b_alpha := clampf(float(beam.get("ttl", 0.4)) * 2.2, 0.0, 0.92)
		draw_line(b_from, b_to, Color(0.22, 0.98, 0.58, b_alpha * 0.45), 7.0)
		draw_line(b_from, b_to, Color(0.68, 1.0, 0.84, b_alpha), 2.5)
		draw_arc(b_to, 16.0 + sin(anim_time * 12.0) * 3.0, 0.0, TAU, 20, Color(0.32, 0.98, 0.62, b_alpha), 2.0)

	for rbeam in controller.active_radiant_beams:
		var r_from: Vector2 = rbeam["from"]
		var r_to: Vector2 = rbeam["to"]
		var r_alpha := clampf(float(rbeam.get("ttl", 0.25)) * 3.8, 0.0, 0.98)
		draw_line(r_from, r_to, Color(1.0, 0.78, 0.22, r_alpha * 0.42), 9.0)
		draw_line(r_from, r_to, Color(1.0, 0.96, 0.65, r_alpha), 3.2)
		draw_circle(r_to, 9.0 * r_alpha, Color(1.0, 0.94, 0.55, r_alpha * 0.85))
		draw_arc(r_to, 15.0 * (1.2 - r_alpha * 0.3), 0.0, TAU, 18, Color(1.0, 0.85, 0.32, r_alpha), 2.0)

	# 3. Blast & Frost AoE shockwave rings
	for fx in controller.blast_effects:
		var fx_pos: Vector2 = fx["pos"]
		var fx_max_r: float = float(fx["radius"])
		var t: float = clampf(1.0 - float(fx["ttl"]) / maxf(0.05, float(fx["max_ttl"])), 0.0, 1.0)
		var cur_r := fx_max_r * (0.25 + 0.75 * t)
		var col: Color = fx["col"]
		col.a = (1.0 - t) * 0.85
		draw_arc(fx_pos, cur_r, 0.0, TAU, 28, col, 3.5 * (1.0 - t * 0.5))
		var fill_c := col
		fill_c.a = (1.0 - t) * 0.24
		draw_circle(fx_pos, cur_r, fill_c)

	# 4. Active projectiles (arrows, mortar shells, frost bolts, enemy siege bombs)
	for proj in controller.projectiles:
		var p_pos: Vector2 = proj["pos"]
		var p_vel: Vector2 = proj["vel"]
		var p_kind: String = str(proj.get("kind", "arrow"))
		if p_kind == "boulder":
			draw_circle(p_pos, 8.0, Color(0.38, 0.34, 0.30, 1.0))
			draw_circle(p_pos + Vector2(-2, -2), 4.0, Color(1.0, 0.68, 0.22, 0.95))
		elif p_kind == "frost":
			draw_circle(p_pos, 6.5, Color(0.35, 0.88, 1.0, 0.88))
			draw_circle(p_pos, 3.2, Color(0.88, 0.98, 1.0, 1.0))
		elif p_kind == "siege_bomb":
			draw_circle(p_pos, 7.5, Color(0.22, 0.14, 0.14, 1.0))
			draw_circle(p_pos + Vector2(2, -4), 3.8, Color(1.0, 0.42, 0.14, 0.95))
		else:
			var dir := p_vel.normalized()
			draw_line(p_pos - dir * 8.0, p_pos + dir * 6.0, Color(1.0, 0.92, 0.55, 1.0), 3.0)
			draw_circle(p_pos + dir * 6.0, 2.5, Color(1.0, 1.0, 1.0, 1.0))

	# 5. Dynamic Seasonal Weather VFX (Summer Breeze/Fireflies, Autumn Falling Leaves, Winter Pixel Snowflakes, Spring Petals)
	var wtype: String = str(GameData.SEASONS[controller.season_index]["weather"])
	var fade: float = clampf(float(controller.weather_fade_alpha), 0.0, 1.0)
	var is_dusk_night: bool = float(controller.day_progress) > 0.60

	# Summer gentle warm breeze streaks
	if wtype == "sunmotes" and controller.drought_timer <= 0.0:
		for s_idx in range(6):
			var prog := fmod(anim_time * 0.26 + float(s_idx) * 0.17, 1.0)
			var sx := cam_pos.x - half_w + prog * (half_w * 2.2)
			var sy := cam_pos.y - half_h * 0.72 + float(s_idx) * (half_h * 0.28) + sin(anim_time * 1.8 + float(s_idx)) * 18.0
			var sa := sin(prog * PI) * 0.22 * fade
			var pts := PackedVector2Array([
				Vector2(sx - 44.0, sy + 3.0),
				Vector2(sx - 18.0, sy - 4.0),
				Vector2(sx + 12.0, sy + 2.0),
				Vector2(sx + 40.0, sy - 3.0),
			])
			draw_polyline(pts, Color(1.0, 0.96, 0.74, sa), 2.0)

	for wp in controller.weather_particles:
		var pos: Vector2 = wp["pos"]
		var col: Color = wp["col"]
		col.a *= fade
		var sz: float = float(wp["size"])
		var phase: float = float(wp.get("phase", 0.0))
		var depth: float = float(wp.get("depth", 1.0))

		if controller.drought_timer > 0.0:
			# Rising ember/heat motes during drought
			draw_rect(Rect2(pos.x, pos.y, sz, sz), col)
			draw_rect(Rect2(pos.x + 1, pos.y + 1, maxf(1.5, sz * 0.5), maxf(1.5, sz * 0.5)), Color(1.0, 0.92, 0.45, col.a))
		elif wtype == "sunmotes":
			# Summer: glowing fireflies at dusk/night, sunlit golden pollen during day
			if is_dusk_night:
				var glow_pulse := 0.45 + 0.55 * absf(sin(anim_time * 3.4 + phase))
				draw_circle(pos, sz * 2.6, Color(0.84, 1.0, 0.42, 0.18 * glow_pulse * fade))
				draw_rect(Rect2(pos.x - sz * 0.5, pos.y - sz * 0.5, sz, sz), Color(0.95, 1.0, 0.58, 0.92 * glow_pulse * fade))
			else:
				var shimmer := 0.55 + 0.45 * sin(anim_time * 2.6 + phase)
				draw_circle(pos, sz * 1.4, Color(1.0, 0.96, 0.68, 0.16 * shimmer * fade))
				draw_rect(Rect2(pos.x - sz * 0.5, pos.y - sz * 0.5, sz, sz), Color(1.0, 0.98, 0.78, 0.68 * shimmer * fade))
		elif wtype == "leaves":
			# Autumn: crisp tumbling 2-tone pixel autumn leaves
			var flip := sin(anim_time * 4.2 + phase)
			var lw := maxf(2.5, sz * 1.45 * (0.55 + 0.45 * absf(flip)))
			var lh := maxf(2.5, sz * 1.1)
			draw_rect(Rect2(pos.x - lw * 0.5 - 1.0, pos.y - lh * 0.5 - 1.0, lw + 2.0, lh + 2.0), Color(0.24, 0.08, 0.04, col.a * 0.55))
			draw_rect(Rect2(pos.x - lw * 0.5, pos.y - lh * 0.5, lw, lh), col)
			draw_rect(Rect2(pos.x - lw * 0.2, pos.y - lh * 0.5, maxf(1.5, lw * 0.45), maxf(1.5, lh * 0.45)), Color(1.0, 0.88, 0.42, col.a * 0.75))
		elif wtype == "snow":
			# Winter: crisp multi-depth pixel snowflakes (cross-star for foreground, crisp dots for distant)
			if depth >= 1.05:
				var s := maxf(2.0, sz * 0.45)
				draw_rect(Rect2(pos.x - s * 1.5, pos.y - s * 0.5, s * 3.0, s), col)
				draw_rect(Rect2(pos.x - s * 0.5, pos.y - s * 1.5, s, s * 3.0), col)
				draw_rect(Rect2(pos.x - s * 0.5, pos.y - s * 0.5, s, s), Color(1.0, 1.0, 1.0, col.a))
			else:
				draw_rect(Rect2(pos.x - sz * 0.5, pos.y - sz * 0.5, sz, sz), col)
		else:
			# Spring: delicate drifting pixel blossom petals
			var pw := maxf(2.5, sz * 1.2)
			var ph := maxf(2.0, sz * 0.85)
			draw_rect(Rect2(pos.x - pw * 0.5, pos.y - ph * 0.5, pw, ph), col)
			draw_rect(Rect2(pos.x, pos.y - ph * 0.5, pw * 0.45, ph * 0.5), Color(1.0, 0.96, 0.98, col.a * 0.8))

	# Winter subtle chilly atmosphere rim tint
	if wtype == "snow":
		var frost_a := (0.14 if controller.blizzard_timer > 0.0 else 0.07) * fade
		draw_rect(Rect2(cam_pos.x - half_w, cam_pos.y - half_h, half_w * 2.0, 36.0), Color(0.75, 0.90, 1.0, frost_a))
		draw_rect(Rect2(cam_pos.x - half_w, cam_pos.y + half_h - 36.0, half_w * 2.0, 36.0), Color(0.75, 0.90, 1.0, frost_a))
