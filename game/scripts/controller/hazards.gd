## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: hazards. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func _try_spread_fire(scene: TownScene, origin: Vector2) -> void:
	for bid in scene.buildings.keys():
		var b: Dictionary = scene.buildings[bid]
		if not bool(b["on_fire"]) and b["type"] != "well" and b["type"] != "campfire":
			if origin.distance_to(b["world_pos"]) <= 72.0:
				scene.ignite_building(int(bid))
				return


static func _fire_radiant_beams(scene: TownScene, start_pos: Vector2, max_range: float, target_mode: int, base_dmg: float, max_targets: int = 2) -> void:
	var targets: Array[Node2D] = []
	var primary := scene.find_priority_enemy(start_pos, max_range, target_mode)
	if primary != null:
		targets.append(primary)
	if targets.size() < max_targets:
		var second := _find_secondary_enemy(scene, start_pos, max_range, primary)
		if second != null:
			targets.append(second)
	if targets.is_empty():
		return
	SfxManager.play_sfx("arrow", 0.06, -1.0)
	for tgt in targets:
		if not is_instance_valid(tgt) or tgt.is_queued_for_deletion():
			continue
		var dmg := base_dmg
		if tgt.species == "beetle" or tgt.species == "siege_bomber":
			dmg *= 1.35
		scene.active_radiant_beams.append({
			"from": start_pos,
			"to": tgt.position + Vector2(0, -10),
			"ttl": 0.28,
		})
		tgt.take_damage(dmg, "radiant")


static func _find_secondary_enemy(scene: TownScene, from_pos: Vector2, max_range: float, exclude: Node2D) -> Node2D:
	var best: Node2D = null
	var best_d := max_range
	for e in scene.enemies:
		if e == exclude or not is_instance_valid(e) or e.is_queued_for_deletion():
			continue
		var d := from_pos.distance_to(e.position)
		if d < best_d:
			best_d = d
			best = e
	return best


static func _fire_projectile(scene: TownScene, start_pos: Vector2, target: Node2D, dmg: float, kind: String, splash: float) -> void:
	var speed := 440.0
	if kind == "boulder":
		speed = 310.0
	elif kind == "frost":
		speed = 370.0
	var dir := (target.position - start_pos).normalized()
	scene.projectiles.append({
		"pos": start_pos,
		"vel": dir * speed,
		"speed": speed,
		"target": target,
		"target_bid": -1,
		"damage": dmg,
		"kind": kind,
		"splash": splash,
		"ignite": 0.0,
		"life": 1.8,
	})
	SfxManager.play_sfx("arrow", 0.12, -3.0)


static func fire_enemy_siege_bomb(scene: TownScene, start_pos: Vector2, target_bid: int, dmg: float, ignite_chance: float) -> void:
	if not scene.buildings.has(target_bid):
		return
	var dest: Vector2 = scene.buildings[target_bid]["world_pos"]
	var speed := 215.0
	var dir := (dest - start_pos).normalized()
	scene.projectiles.append({
		"pos": start_pos,
		"vel": dir * speed,
		"speed": speed,
		"target": null,
		"target_bid": target_bid,
		"dest_pos": dest,
		"damage": dmg,
		"kind": "siege_bomb",
		"splash": 48.0,
		"ignite": ignite_chance,
		"life": 2.4,
	})
	SfxManager.play_sfx("demolish", 0.12, -8.0)


static func _tick_projectiles(scene: TownScene, dt: float) -> void:
	var i := scene.projectiles.size() - 1
	while i >= 0:
		var p: Dictionary = scene.projectiles[i]
		p["life"] = float(p["life"]) - dt
		var kind: String = str(p.get("kind", "arrow"))
		var spd := float(p.get("speed", 420.0))

		if kind == "siege_bomb":
			var dest: Vector2 = p.get("dest_pos", Vector2.ZERO)
			var tbid := int(p.get("target_bid", -1))
			if tbid != -1 and scene.buildings.has(tbid):
				dest = scene.buildings[tbid]["world_pos"]
				p["dest_pos"] = dest
			var dir := (dest - (p["pos"] as Vector2)).normalized()
			p["vel"] = dir * spd
			p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * dt
			if (p["pos"] as Vector2).distance_to(dest) < 22.0 or float(p["life"]) <= 0.0:
				scene._spawn_blast_fx(dest, 52.0, Color(1.0, 0.42, 0.16), 0.35)
				if tbid != -1 and scene.buildings.has(tbid):
					scene.damage_building(tbid, float(p["damage"]))
					if float(p.get("ignite", 0.0)) > 0.0 and randf() < float(p["ignite"]):
						scene.ignite_building(tbid)
				scene.projectiles.remove_at(i)
			i -= 1
			continue

		var tgt: Variant = p["target"]
		if tgt != null and is_instance_valid(tgt) and not (tgt as Node).is_queued_for_deletion():
			var dir := ((tgt as Node2D).position - (p["pos"] as Vector2)).normalized()
			p["vel"] = dir * spd
		p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * dt

		var hit := false
		if tgt != null and is_instance_valid(tgt) and not (tgt as Node).is_queued_for_deletion():
			if (p["pos"] as Vector2).distance_to((tgt as Node2D).position) < 24.0:
				var splash := float(p.get("splash", 0.0))
				if kind == "boulder":
					scene._spawn_blast_fx(p["pos"], splash, Color(1.0, 0.58, 0.18), 0.38)
					for e in scene.enemies.duplicate():
						if is_instance_valid(e) and not e.is_queued_for_deletion():
							if e.position.distance_to(p["pos"]) <= splash:
								e.take_damage(float(p["damage"]), "explosive")
					scene._spawn_floating_text("炮击!", p["pos"], Color(1.0, 0.65, 0.3))
				elif kind == "frost":
					scene._spawn_blast_fx(p["pos"], splash, Color(0.38, 0.88, 1.0), 0.34)
					var slow_dur := 5.0 if scene.has_tech("tech_frost_spread") else 3.2
					for e in scene.enemies.duplicate():
						if is_instance_valid(e) and not e.is_queued_for_deletion():
							if e.position.distance_to(p["pos"]) <= splash:
								if e.has_method("apply_slow"):
									e.apply_slow(slow_dur, 0.48)
								e.take_damage(float(p["damage"]), "frost")
				else:
					(tgt as Node2D).take_damage(float(p["damage"]), "arrow")
				hit = true
		if hit or float(p["life"]) <= 0.0:
			scene.projectiles.remove_at(i)
		i -= 1
