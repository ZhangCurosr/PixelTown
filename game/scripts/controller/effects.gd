## Godot 4.5+ · res://scenes/main.tscn
## Scene-local effects, with a reusable pool of floating labels.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const LABEL_LIMIT := 48


static func _spawn_floating_text(scene: TownScene, txt: String, wpos: Vector2, col: Color) -> void:
	var idx := scene._float_cursor
	scene._float_cursor = (idx + 1) % LABEL_LIMIT
	if idx == scene._float_labels.size():
		var label := Label.new()
		label.z_index = 4000
		label.add_theme_font_size_override("font_size", 14)
		label.add_theme_constant_override("outline_size", 3)
		label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		scene.fx_root.add_child(label)
		scene._float_labels.append(label)
		scene._float_ages.append(0.0)
	var lbl := scene._float_labels[idx]
	scene._float_ages[idx] = 0.0
	lbl.visible = true
	lbl.modulate = Color.WHITE
	lbl.text = txt
	lbl.position = wpos + Vector2(-28, 0)
	lbl.add_theme_color_override("font_color", col)


static func _tick_vfx(scene: TownScene, dt: float) -> void:
	for i in range(scene._float_labels.size()):
		var label := scene._float_labels[i]
		if not label.visible:
			continue
		scene._float_ages[i] += dt
		label.position.y -= 31.0 * dt
		label.modulate.a = clampf((1.3 - scene._float_ages[i]) / 1.1, 0.0, 1.0)
		label.visible = scene._float_ages[i] < 1.3
	var bi := scene.active_repair_beams.size() - 1
	while bi >= 0:
		scene.active_repair_beams[bi]["ttl"] = float(scene.active_repair_beams[bi]["ttl"]) - dt
		if float(scene.active_repair_beams[bi]["ttl"]) <= 0.0:
			scene.active_repair_beams.remove_at(bi)
		bi -= 1

	var ri := scene.active_radiant_beams.size() - 1
	while ri >= 0:
		scene.active_radiant_beams[ri]["ttl"] = float(scene.active_radiant_beams[ri]["ttl"]) - dt
		if float(scene.active_radiant_beams[ri]["ttl"]) <= 0.0:
			scene.active_radiant_beams.remove_at(ri)
		ri -= 1

	var fi := scene.blast_effects.size() - 1
	while fi >= 0:
		scene.blast_effects[fi]["ttl"] = float(scene.blast_effects[fi]["ttl"]) - dt
		if float(scene.blast_effects[fi]["ttl"]) <= 0.0:
			scene.blast_effects.remove_at(fi)
		fi -= 1

	var hi := scene.heart_particles.size() - 1
	while hi >= 0:
		var hp: Dictionary = scene.heart_particles[hi]
		hp["ttl"] = float(hp["ttl"]) - dt
		var vel: Vector2 = hp["vel"]
		hp["pos"] = (hp["pos"] as Vector2) + vel * dt
		if float(hp["ttl"]) <= 0.0:
			scene.heart_particles.remove_at(hi)
		hi -= 1


static func _spawn_blast_fx(scene: TownScene, pos: Vector2, radius: float, col: Color, duration: float = 0.36) -> void:
	scene.blast_effects.append({
		"pos": pos,
		"radius": radius,
		"col": col,
		"ttl": duration,
		"max_ttl": duration,
	})


static func _spawn_heart_particles(scene: TownScene, pos: Vector2, count: int = 5, col: Color = Color(1.0, 0.42, 0.62, 1.0)) -> void:
	for i in range(count):
		var ox := randf_range(-16.0, 16.0)
		var oy := randf_range(-34.0, -18.0)
		var dur := randf_range(0.95, 1.45)
		scene.heart_particles.append({
			"pos": pos + Vector2(ox, oy),
			"vel": Vector2(randf_range(-10.0, 10.0), randf_range(-28.0, -18.0)),
			"col": col,
			"size": randf_range(1.8, 2.5),
			"ttl": dur,
			"max_ttl": dur,
		})
