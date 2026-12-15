## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: construction. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const BuildingsCatalog = preload("res://content/buildings.gd")


static func _get_building_def(btype: String) -> Dictionary:
	var bdef: Dictionary = BuildingsCatalog.BUILDINGS.get(btype, {})
	return bdef


static func _apply_building_sprite(scene: TownScene, spr: Sprite2D, btype: String, init_level: int) -> void:
	BuildingVisuals.apply_sprite_to_node(spr, btype, init_level, scene._bld_tex_cache)


static func _spawn_resource_node(scene: TownScene, rtype: String, cell: Vector2i, amount: int) -> int:
	if scene.occupancy.has(cell) or scene.landmark_cell_index.has(cell) or scene.get_terrain_at(cell) == 1 or not scene.surface_at(cell).is_empty():
		return -1

	var id := scene.next_entity_id
	scene.next_entity_id += 1
	var wpos := scene._cell_to_world(cell)
	var cpos := scene._cell_to_chunk(cell)

	scene.occupancy[cell] = -id
	var rn: Dictionary = {
		"id": id,
		"type": rtype,
		"cell": cell,
		"chunk": cpos,
		"world_pos": wpos,
		"amount": amount,
		"max_amount": amount,
		"priority": false,
		"node": null,
		"sprite": null,
		"prio_label": null,
	}
	scene.resource_nodes[id] = rn
	if not scene.chunk_resource_ids.has(cpos):
		scene.chunk_resource_ids[cpos] = []
	(scene.chunk_resource_ids[cpos] as Array).append(id)
	if not scene._unlocked_res_dirty and is_cell_unlocked(scene, cell):
		scene._unlocked_res_ids.append(id)
	if scene._active_res_chunks.has(cpos):
		scene._mount_resource_node_visual(rn)
	return id


static func _spawn_building(scene: TownScene, btype: String, cell: Vector2i, free_placement: bool = false, init_level: int = 1, batch_mode: bool = false) -> int:
	var bdef: Dictionary = _get_building_def(btype)
	if bdef.is_empty():
		return -1
	if not free_placement:
		if not scene.can_place_building(btype, cell):
			return -1
		var cost: Dictionary = bdef.get("cost", {})
		if not scene._consume_resources(cost):
			return -1

	var id := scene.next_entity_id
	scene.next_entity_id += 1
	var wpos := scene._cell_to_world(cell)

	var root := Node2D.new()
	root.position = wpos
	scene.entities_root.add_child(root)

	var spr := Sprite2D.new()
	var wall_vis: Node2D = null
	if btype == "wall":
		spr.visible = false
		wall_vis = Node2D.new()
		wall_vis.set_script(scene.WALL_VISUAL_SCRIPT)
		root.add_child(wall_vis)
	else:
		_apply_building_sprite(scene, spr, btype, init_level)
	root.add_child(spr)

	# Tiny crisp crop badge on farms so player sees planted specialty crop at a glance
	var crop_badge: Sprite2D = null
	var init_crop_id := GameData.get_default_crop_for_season(scene.season_index)
	if btype == "farm":
		crop_badge = Sprite2D.new()
		var ctex: Texture2D = GameData.get_item_icon(init_crop_id)
		crop_badge.texture = ctex
		if ctex != null:
			var cs := 18.0 / maxf(1.0, float(ctex.get_height()))
			crop_badge.scale = Vector2(cs, cs)
		crop_badge.position = Vector2(-14, -14)
		crop_badge.z_index = 2
		root.add_child(crop_badge)

	if not free_placement:
		root.scale = Vector2(0.4, 1.35)
		var tw := scene.create_tween()
		tw.tween_property(root, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		if not batch_mode:
			SfxManager.play_sfx("build")
			scene._spawn_floating_text("建造 " + str(bdef["name"]), wpos + Vector2(0, -28), Color(0.65, 1.0, 0.65))

	# Level badge
	var lv_label := Label.new()
	lv_label.text = ""
	lv_label.position = Vector2(12, -36)
	lv_label.add_theme_font_size_override("font_size", 11)
	lv_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.35))
	lv_label.add_theme_constant_override("outline_size", 3)
	lv_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
	lv_label.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.add_child(lv_label)

	# Fire flame overlay
	var flame := Sprite2D.new()
	var ftex: Texture2D = scene._get_cached_tex(scene._bld_tex_cache, "res://assets/sprites/fire_flame.png")
	flame.texture = ftex
	if ftex != null:
		var fs := 44.0 / maxf(1.0, float(ftex.get_height()))
		flame.scale = Vector2(fs, fs)
	flame.position = Vector2(0, -14)
	flame.visible = false
	root.add_child(flame)

	# HP bar
	var hp_bg := ColorRect.new()
	hp_bg.color = Color(0.12, 0.08, 0.08, 0.85)
	hp_bg.size = Vector2(40, 5)
	hp_bg.position = Vector2(-20, -38)
	hp_bg.visible = false
	root.add_child(hp_bg)

	var hp_fill := ColorRect.new()
	hp_fill.color = Color(0.32, 0.9, 0.38, 1.0)
	hp_fill.size = Vector2(40, 5)
	hp_bg.add_child(hp_fill)

	scene.occupancy[cell] = id
	var lv := clampi(init_level, 1, 3)
	var hp_tech_mult := 1.30 if scene.has_tech("tech_masonry") else 1.0
	var max_hp := float(bdef.get("max_hp", 100)) * (1.0 + float(lv - 1) * 0.55) * hp_tech_mult
	scene.buildings[id] = {
		"id": id,
		"type": btype,
		"level": lv,
		"cell": cell,
		"world_pos": wpos,
		"hp": max_hp,
		"max_hp": max_hp,
		"on_fire": false,
		"prod_timer": 0.0,
		"fire_timer": 0.0,
		"target_mode": 0, # 0=最近, 1=重甲/高血, 2=攻城/最快
		"crop_id": init_crop_id,
		"auto_crop": true,
		"is_irrigated": false,
		"status_note": "运转正常",
		"node": root,
		"sprite": spr,
		"crop_badge": crop_badge,
		"wall_visual": wall_vis,
		"lv_label": lv_label,
		"flame": flame,
		"hp_bg": hp_bg,
		"hp_fill": hp_fill,
	}
	if lv > 1:
		lv_label.text = "Lv.%d" % lv
	scene._index_building_add(id, btype)
	if btype == "wall" and not batch_mode and not scene.is_loading_save:
		scene._refresh_wall_connections_around(cell)

	# Special building effects
	if btype == "beacon":
		var rad := float(bdef.get("radius", 320.0)) + float(lv - 1) * 110.0
		scene.territory_zones.append({"pos": wpos, "radius": rad, "bid": id})
		scene._mark_territory_dirty()
		scene._ensure_chunks_around(wpos, 2, 2)
		if not free_placement:
			scene.show_alert("拓荒界碑已激活！领地向无尽荒野大幅扩张，新金矿与遗迹已显现！", Color(0.3, 0.92, 0.85), 4.5)
	elif btype == "sprinkler" and not free_placement:
		scene.show_alert("自动洒水器启动！范围内麦田与果园自动灌溉，生长速度与产量 +35%% 并抗旱！", Color(0.45, 0.92, 1.0), 4.8)
	elif btype == "notice_board" and not free_placement:
		scene.show_alert("镇民告示牌落成！点击告示牌或右侧【镇民委托】即可查看并交付镇民请求！", Color(1.0, 0.90, 0.48), 4.5)
	elif btype == "farm" and not free_placement:
		var cname := GameData.get_item_name(init_crop_id)
		scene.show_alert("麦田开垦完成！已自动播下本季良种【%s】，点击麦田可随时切换作物！" % cname, Color(0.65, 0.98, 0.68), 4.5)
	elif btype == "workshop":
		for _c in range(lv):
			_spawn_pushcart(scene, wpos)
		if not free_placement:
			scene.show_alert("自动工坊已运转！自动推车开始巡回搬运物资！", Color(0.95, 0.8, 0.35), 4.5)
	elif btype == "barracks":
		for _g in range(lv):
			scene._spawn_guard(id, wpos, lv)
		if not free_placement:
			scene.show_alert("边境兵营落成！武装卫兵已出列巡逻，优先拦截攻城爆破兵！", Color(0.45, 0.85, 1.0), 4.5)
	elif btype == "academy" and not free_placement:
		scene.show_alert("研究院落成！点击研究院或顶部【科技树】按钮（快捷键 T）开启科技研发！", Color(0.62, 0.94, 1.0), 5.5)
	elif btype == "radiant_tower" and not free_placement:
		scene.show_alert("圣光哨塔建成！双目标穿透圣光束将无情净化来犯兽潮！", Color(1.0, 0.92, 0.42), 5.0)
	elif btype == "market" and not free_placement:
		scene.show_alert("边境集市开张！持续收取商队金币，点击即可进行金币贸易！", Color(1.0, 0.85, 0.42), 4.5)
	elif btype == "windmill" and not free_placement:
		scene.show_alert("风车磨坊转动！自动将小麦磨成面粉，并使周边麦田增产 +25%！", Color(1.0, 0.92, 0.58), 4.5)
	elif btype == "blacksmith" and not free_placement:
		scene.show_alert("铁匠铺开炉！锻造精良武器，大幅增强全镇采集、防御塔与卫兵战力！", Color(0.85, 0.92, 1.0), 4.5)
	elif btype == "frost_tower" and not free_placement:
		scene.show_alert("冰霜塔就绪！范围寒霜大幅减速敌群，配合迫击炮塔威力倍增！", Color(0.45, 0.92, 1.0), 4.5)
	elif btype == "repair_pylon" and not free_placement:
		scene.show_alert("修理站上线！战时自动发射翡翠光束修复周边石墙与防御塔！", Color(0.35, 1.0, 0.65), 4.5)
	elif btype == "smelter" and not free_placement:
		scene.show_alert("炼铁炉点火！自动将【铁矿+木材】熔炼为精铁锭！", Color(1.0, 0.72, 0.35), 4.5)
	elif btype == "bakery" and not free_placement:
		scene.show_alert("面包房飘香！将【面粉+水源】烘焙为高营养精制面包！", Color(1.0, 0.84, 0.48), 4.5)
	elif btype == "clinic" and not free_placement:
		scene.show_alert("草药医馆落成！受伤或生病的村民将自动前往救治！", Color(0.45, 0.96, 0.65), 4.5)
	elif btype == "sheep_farm" and not free_placement:
		scene.show_alert("牧羊场开牧！持续产出【羊毛】，搭配织布坊与裁缝铺可缝制御寒衣物！", Color(0.95, 0.95, 0.88), 4.5)
	elif btype == "weaving_mill" and not free_placement:
		scene.show_alert("织布坊织机运转！自动将【羊毛】织成【布匹】供应裁缝铺！", Color(0.75, 0.90, 1.0), 4.5)
	elif btype == "tailor" and not free_placement:
		scene.show_alert("裁缝铺开张！缝制【御寒衣物】满足镇民衣物需求，大幅降低严冬冻伤！", Color(1.0, 0.76, 0.72), 4.8)
	elif btype == "orchard" and not free_placement:
		scene.show_alert("果园栽种完成！葡萄与浆果产出【鲜果】，可送往酿酒坊酿制美酒！", Color(0.88, 0.68, 1.0), 4.5)
	elif btype == "brewery" and not free_placement:
		scene.show_alert("酿酒坊开酿！将【鲜果+水源】酿造成【麦酒】，为酒馆提供高额娱乐与金币！", Color(1.0, 0.84, 0.44), 4.8)
	elif btype == "church" and not free_placement:
		scene.show_alert("圣钟教堂落成！悠扬钟声满足镇民【祈祷/信仰】需求，全镇幸福度稳步攀升！", Color(1.0, 0.95, 0.68), 5.0)

	if btype == "house" and scene._settlement_ready:
		scene._ensure_cat_near_house(id, cell)

	if not batch_mode and not scene.is_loading_save:
		_recalc_caps(scene)
		scene._check_milestones()
		scene._refresh_hud()
	return id


static func upgrade_building(scene: TownScene, bid: int) -> Dictionary:
	if not scene.buildings.has(bid):
		return {"ok": false, "reason": "missing"}
	var b: Dictionary = scene.buildings[bid]
	var lv: int = int(b.get("level", 1))
	if lv >= 3:
		return {"ok": false, "reason": "max_level"}
	var cost: Dictionary = BuildingsCatalog.get_upgrade_cost(str(b["type"]), lv)
	if not scene._consume_resources(cost):
		return {"ok": false, "reason": "insufficient_resources"}
	var new_lv := lv + 1
	b["level"] = new_lv
	var bdef: Dictionary = _get_building_def(str(b["type"]))
	var hp_tech_mult := 1.30 if scene.has_tech("tech_masonry") else 1.0
	b["max_hp"] = float(bdef.get("max_hp", 100)) * (1.0 + float(new_lv - 1) * 0.55) * hp_tech_mult
	b["hp"] = float(b["max_hp"])
	(b["lv_label"] as Label).text = "Lv.%d" % new_lv
	scene._update_building_hp_visual(b)
	if str(b["type"]) != "wall":
		_apply_building_sprite(scene, b["sprite"] as Sprite2D, str(b["type"]), new_lv)
	if b["type"] == "wall":
		scene._refresh_wall_visual_at(b["cell"])
	elif b["type"] == "beacon":
		for z in scene.territory_zones:
			if int(z.get("bid", -999)) == bid:
				z["radius"] = float(bdef.get("radius", 320.0)) + float(new_lv - 1) * 110.0
		scene._mark_territory_dirty()
		scene._ensure_chunks_around(b["world_pos"], 3, 2)
	elif b["type"] == "sprinkler":
		scene._irrigation_dirty = true
	elif b["type"] == "workshop":
		scene._spawn_pushcart(b["world_pos"])
	elif b["type"] == "barracks":
		scene._spawn_guard(bid, b["world_pos"], new_lv)
	scene._recalc_caps()
	return {"ok": true, "level": new_lv}


static func repair_building(scene: TownScene, bid: int) -> Dictionary:
	if not scene.buildings.has(bid):
		return {"ok": false, "reason": "missing"}
	var b: Dictionary = scene.buildings[bid]
	if float(b["hp"]) >= float(b["max_hp"]) * 0.99:
		return {"ok": false, "reason": "full_hp"}
	if not scene._consume_resources({"wood": 6, "stone": 4}):
		return {"ok": false, "reason": "insufficient_resources"}
	b["hp"] = float(b["max_hp"])
	scene._update_building_hp_visual(b)
	return {"ok": true}


static func villager_repair_building(scene: TownScene, bid: int) -> bool:
	if not scene.buildings.has(bid):
		return false
	var b: Dictionary = scene.buildings[bid]
	if float(b["hp"]) >= float(b["max_hp"]) * 0.99:
		return false
	if not scene._consume_resources({"wood": 2}):
		return false
	b["hp"] = minf(float(b["max_hp"]), float(b["hp"]) + 28.0)
	scene._update_building_hp_visual(b)
	scene._spawn_floating_text("+28 耐久", (b["world_pos"] as Vector2) + Vector2(0, -24), Color(0.65, 1.0, 0.65))
	return float(b["hp"]) < float(b["max_hp"]) * 0.99


static func demolish_building(scene: TownScene, bid: int) -> Dictionary:
	if not scene.buildings.has(bid):
		return {"ok": false, "reason": "missing"}
	var b: Dictionary = scene.buildings[bid]
	var was_wall := str(b["type"]) == "wall"
	var bdef: Dictionary = _get_building_def(str(b["type"]))
	var cost: Dictionary = bdef.get("cost", {})
	for k in cost.keys():
		var refund := int(floor(float(cost[k]) * 0.5))
		if refund > 0:
			scene.add_resource(k, refund, b["world_pos"])
	var cell: Vector2i = b["cell"]
	scene.occupancy.erase(cell)
	if b["type"] == "beacon":
		for i in range(scene.territory_zones.size() - 1, -1, -1):
			if int(scene.territory_zones[i].get("bid", -999)) == bid:
				scene.territory_zones.remove_at(i)
		scene._mark_territory_dirty()
	if is_instance_valid(b["node"]):
		(b["node"] as Node).queue_free()
	var btype_rm := str(b["type"])
	scene.buildings.erase(bid)
	scene._index_building_remove(bid, btype_rm)
	scene._clear_assignment_for_building(cell, btype_rm)
	if bool(scene.pet_state.get("exists", false)) and int(scene.pet_state.get("home_bid", -1)) == bid:
		scene._redirect_pet_home_to_campfire()
	if was_wall:
		scene._refresh_wall_connections_around(cell)
	scene._recalc_caps()
	return {"ok": true}


static func cycle_selected_turret_target(scene: TownScene) -> bool:
	if scene.selected_building_id == -1 or not scene.buildings.has(scene.selected_building_id):
		return false
	var b: Dictionary = scene.buildings[scene.selected_building_id]
	b["target_mode"] = (int(b.get("target_mode", 0)) + 1) % 3
	return true


static func _spawn_pushcart(scene: TownScene, workshop_pos: Vector2) -> void:
	var cart: Node2D = scene.PUSHCART_SCENE.instantiate()
	scene.entities_root.add_child(cart)
	cart.setup(scene, workshop_pos)
	scene.pushcarts.append(cart)


static func _recalc_caps(scene: TownScene) -> void:
	var rank_def: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	var cap := 250 + int(rank_def.get("storage_bonus", 0))
	var wh_mult := 1.40 if scene.has_tech("tech_automation") else 1.0
	for bid in scene.get_buildings_of_type("warehouse"):
		if scene.buildings.has(bid):
			cap += int(round(150.0 * float(int(scene.buildings[bid].get("level", 1))) * wh_mult))
	scene.resource_cap = cap


static func get_pop_cap(scene: TownScene) -> int:
	var rank_def: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	var cap := 4 + int(rank_def.get("pop_cap_bonus", 0))
	var house_bonus := 1 if scene.has_tech("tech_frontier_prosperity") else 0
	for bid in scene.get_buildings_of_type("house"):
		if scene.buildings.has(bid):
			cap += 2 * int(scene.buildings[bid].get("level", 1)) + house_bonus
	return cap


static func is_cell_unlocked(scene: TownScene, cell: Vector2i) -> bool:
	var wpos := scene._cell_to_world(cell)
	for z in scene.territory_zones:
		var r := float(z["radius"])
		if wpos.distance_squared_to(z["pos"]) <= r * r:
			return true
	return false
