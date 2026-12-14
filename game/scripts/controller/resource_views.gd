## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: resource views. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func _get_res_visual_meta(rtype: String) -> Array:
	match rtype:
		"wood": return ["res://assets/sprites/tree_oak.png", 56.0]
		"stone": return ["res://assets/sprites/rock_ore.png", 42.0]
		"ore": return ["res://assets/sprites/node_iron_ore.png", 44.0]
		"gold_ore": return ["res://assets/sprites/node_gold_ore.png", 44.0]
		"crystal": return ["res://assets/sprites/node_crystal.png", 48.0]
		"berry": return ["res://assets/sprites/node_berry.png", 38.0]
	return ["res://assets/sprites/tree_oak.png", 54.0]


static func _build_resource_atlas(scene: TownScene) -> void:
	if scene._res_atlas_tex != null:
		return
	var types: Array[String] = ["wood", "stone", "ore", "gold_ore", "crystal", "berry"]
	var imgs: Dictionary = {}
	var pad := 4
	var total_w := pad
	var max_h := 0
	for rt in types:
		var meta := _get_res_visual_meta(rt)
		var tex: Texture2D = scene._get_cached_tex(scene._res_tex_cache, str(meta[0]))
		if tex == null:
			continue
		var im := tex.get_image()
		if im == null:
			continue
		if im.is_compressed():
			im.decompress()
		if im.get_format() != Image.FORMAT_RGBA8:
			im.convert(Image.FORMAT_RGBA8)
		imgs[rt] = im
		total_w += im.get_width() + pad
		max_h = maxi(max_h, im.get_height())
	if imgs.is_empty() or max_h <= 0:
		return
	var atlas_img := Image.create(total_w, max_h + pad * 2, false, Image.FORMAT_RGBA8)
	atlas_img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var rects: Dictionary = {}
	var cursor_x := pad
	for rt in types:
		if not imgs.has(rt):
			continue
		var im: Image = imgs[rt]
		var w := im.get_width()
		var h := im.get_height()
		atlas_img.blit_rect(im, Rect2i(0, 0, w, h), Vector2i(cursor_x, pad))
		rects[rt] = Rect2(cursor_x, pad, w, h)
		cursor_x += w + pad
	scene._res_atlas_tex = ImageTexture.create_from_image(atlas_img)
	for rt in rects.keys():
		var at := AtlasTexture.new()
		at.atlas = scene._res_atlas_tex
		at.region = rects[rt]
		scene._res_atlas_regions[rt] = at


static func _mount_resource_node_visual(scene: TownScene, rn: Dictionary) -> void:
	if rn.get("node") != null and is_instance_valid(rn["node"]):
		return
	if scene._res_atlas_tex == null:
		_build_resource_atlas(scene)

	var rtype := str(rn["type"])
	var meta := _get_res_visual_meta(rtype)
	var tex: Texture2D = scene._res_atlas_regions.get(rtype, scene._get_cached_tex(scene._res_tex_cache, str(meta[0])))
	var target_h: float = float(meta[1])
	var spr := Sprite2D.new()
	spr.position = rn["world_pos"]
	spr.texture = tex
	if tex != null:
		var s := target_h / maxf(1.0, float(tex.get_height()))
		spr.scale = Vector2(s, s)
		spr.offset = Vector2(0, -tex.get_height() * 0.20)
	scene.entities_root.add_child(spr)

	rn["node"] = spr
	rn["sprite"] = spr
	rn["prio_label"] = null
	if bool(rn.get("priority", false)):
		_set_resource_priority_visual(rn, true)


static func _unmount_resource_node_visual(rn: Dictionary) -> void:
	var n: Variant = rn.get("node")
	if n != null and is_instance_valid(n):
		(n as Node).queue_free()
	rn["node"] = null
	rn["sprite"] = null
	rn["prio_label"] = null


static func _set_resource_priority_visual(rn: Dictionary, is_prio: bool) -> void:
	var lbl: Variant = rn.get("prio_label")
	if not is_prio:
		if lbl != null and is_instance_valid(lbl):
			(lbl as Label).visible = false
		return
	var root: Variant = rn.get("node")
	if root == null or not is_instance_valid(root):
		return
	if lbl == null or not is_instance_valid(lbl):
		var spr_root := root as Node2D
		var inv_x := 1.0 / maxf(0.05, spr_root.scale.x)
		var inv_y := 1.0 / maxf(0.05, spr_root.scale.y)
		var prio_label := Label.new()
		prio_label.text = "★优先"
		prio_label.position = Vector2(-22.0 * inv_x, -46.0 * inv_y)
		prio_label.scale = Vector2(inv_x, inv_y)
		prio_label.add_theme_font_size_override("font_size", 12)
		prio_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.3))
		prio_label.add_theme_constant_override("outline_size", 3)
		prio_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		prio_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		spr_root.add_child(prio_label)
		rn["prio_label"] = prio_label
		lbl = prio_label
	(lbl as Label).visible = true


static func _sync_visible_resource_chunks(scene: TownScene, force: bool = false) -> void:
	if scene.camera == null:
		return
	var ts := float(GameData.TILE_SIZE)
	var cs := float(GameData.CHUNK_SIZE)
	var chunk_px := ts * cs
	var vp_size := scene.get_viewport_rect().size
	var half_w := (vp_size.x * 0.5) / maxf(0.25, scene.camera.zoom.x)
	var half_h := (vp_size.y * 0.5) / maxf(0.25, scene.camera.zoom.y)
	var cam_pos := scene.camera.position

	var pad_px := 96.0
	var min_cx := int(floor((cam_pos.x - half_w - pad_px) / chunk_px))
	var max_cx := int(floor((cam_pos.x + half_w + pad_px) / chunk_px))
	var min_cy := int(floor((cam_pos.y - half_h - pad_px) / chunk_px))
	var max_cy := int(floor((cam_pos.y + half_h + pad_px) / chunk_px))
	var vis_rect := Rect2i(min_cx, min_cy, max_cx - min_cx + 1, max_cy - min_cy + 1)

	if not force and vis_rect == scene._last_vis_chunk_rect:
		return
	scene._last_vis_chunk_rect = vis_rect

	# Mount chunks inside visible rect + 1 margin
	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var cpos := Vector2i(cx, cy)
			if not scene.chunk_resource_ids.has(cpos) and not scene.chunk_landmark_ids.has(cpos):
				continue
			scene._active_res_chunks[cpos] = true
			if scene.chunk_resource_ids.has(cpos):
				for rid in scene.chunk_resource_ids[cpos]:
					if scene.resource_nodes.has(rid):
						_mount_resource_node_visual(scene, scene.resource_nodes[rid])
			if scene.chunk_landmark_ids.has(cpos):
				for lmid in scene.chunk_landmark_ids[cpos]:
					if scene.landmarks_by_id.has(lmid):
						var lm: Dictionary = scene.landmarks_by_id[lmid]
						if scene.is_cell_unlocked(lm["cell"]):
							scene._mount_landmark_visual(lm)
						else:
							scene._unmount_landmark_visual(lm)

	# Unmount chunks outside visible rect + 2 hysteresis margin
	var to_remove: Array[Vector2i] = []
	for cpos in scene._active_res_chunks.keys():
		var cp: Vector2i = cpos
		if cp.x < min_cx - 1 or cp.x > max_cx + 1 or cp.y < min_cy - 1 or cp.y > max_cy + 1:
			to_remove.append(cp)
	for cp in to_remove:
		scene._active_res_chunks.erase(cp)
		if scene.chunk_resource_ids.has(cp):
			for rid in scene.chunk_resource_ids[cp]:
				if scene.resource_nodes.has(rid):
					_unmount_resource_node_visual(scene.resource_nodes[rid])
		if scene.chunk_landmark_ids.has(cp):
			for lmid in scene.chunk_landmark_ids[cp]:
				if scene.landmarks_by_id.has(lmid):
					scene._unmount_landmark_visual(scene.landmarks_by_id[lmid])
	if scene._settlement_ready:
		scene._sync_town_animals()
