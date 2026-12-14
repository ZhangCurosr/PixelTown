## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: inspector. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func _select_building(scene: TownScene, bid: int) -> void:
	if scene.selected_building_id != bid:
		scene._insp_assign_picker_open = false
		scene._pending_assign_rid = -1
	scene.selected_building_id = bid
	SfxManager.play_sfx("click", 0.04, -3.0)
	_refresh_inspector(scene)


static func _close_inspector(scene: TownScene) -> void:
	scene.selected_building_id = -1
	scene._insp_assign_picker_open = false
	scene._pending_assign_rid = -1
	if scene.inspector_panel != null:
		scene.inspector_panel.visible = false


static func _upgrade_selected_building(scene: TownScene) -> void:
	if not scene.buildings.has(scene.selected_building_id):
		return
	var b: Dictionary = scene.buildings[scene.selected_building_id]
	var lv: int = int(b.get("level", 1))
	if lv >= 3:
		return
	var cost: Dictionary = GameData.get_upgrade_cost(str(b["type"]), lv)
	if not scene._consume_resources(cost):
		scene.show_alert("升级资源不足！", Color(1.0, 0.45, 0.35), 2.5)
		return

	var new_lv := lv + 1
	b["level"] = new_lv
	var bdef: Dictionary = GameData.BUILDINGS[b["type"]]
	var hp_tech_mult := 1.30 if scene.has_tech("tech_masonry") else 1.0
	b["max_hp"] = float(bdef.get("max_hp", 100)) * (1.0 + float(new_lv - 1) * 0.55) * hp_tech_mult
	b["hp"] = float(b["max_hp"])
	(b["lv_label"] as Label).text = "Lv.%d" % new_lv
	scene._update_building_hp_visual(b)
	if str(b["type"]) != "wall":
		BuildingVisuals.apply_sprite_to_node(b["sprite"] as Sprite2D, str(b["type"]), new_lv, scene._bld_tex_cache)

	# Upgrade special effects
	if b["type"] == "wall":
		scene._refresh_wall_visual_at(b["cell"])
	elif b["type"] == "beacon":
		for z in scene.territory_zones:
			if int(z.get("bid", -999)) == scene.selected_building_id:
				z["radius"] = float(bdef.get("radius", 320.0)) + float(new_lv - 1) * 110.0
		scene._mark_territory_dirty()
		scene._ensure_chunks_around(b["world_pos"], 3, 2)
	elif b["type"] == "sprinkler":
		scene._irrigation_dirty = true
	elif b["type"] == "workshop":
		scene._spawn_pushcart(b["world_pos"])
	elif b["type"] == "barracks":
		scene._spawn_guard(scene.selected_building_id, b["world_pos"], new_lv)

	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	scene._spawn_floating_text("升级 Lv.%d!" % new_lv, (b["world_pos"] as Vector2) + Vector2(0, -32), Color(1.0, 0.92, 0.38))
	scene._recalc_caps()
	scene._refresh_hud()
	_refresh_inspector(scene)


static func _repair_selected_building(scene: TownScene) -> void:
	if not scene.buildings.has(scene.selected_building_id):
		return
	var b: Dictionary = scene.buildings[scene.selected_building_id]
	if float(b["hp"]) >= float(b["max_hp"]) * 0.99:
		return
	var cost := {"wood": 6, "stone": 4}
	if not scene._consume_resources(cost):
		scene.show_alert("修缮需要 6 木材、4 石料！", Color(1.0, 0.45, 0.35), 2.5)
		return
	b["hp"] = float(b["max_hp"])
	scene._update_building_hp_visual(b)
	SfxManager.play_sfx("build", 0.08, -2.0)
	scene._spawn_floating_text("已修缮完好!", (b["world_pos"] as Vector2) + Vector2(0, -28), Color(0.5, 1.0, 0.65))
	_refresh_inspector(scene)


static func villager_repair_building(scene: TownScene, bid: int) -> bool:
	if not scene.buildings.has(bid):
		return false
	var b: Dictionary = scene.buildings[bid]
	if float(b["hp"]) >= float(b["max_hp"]) * 0.99:
		return false
	if int(scene.resources.get("wood", 0)) < 2:
		return false
	scene.resources["wood"] -= 2
	b["hp"] = minf(float(b["max_hp"]), float(b["hp"]) + 28.0)
	scene._update_building_hp_visual(b)
	scene._spawn_floating_text("+28 耐久", (b["world_pos"] as Vector2) + Vector2(0, -24), Color(0.65, 1.0, 0.65))
	return float(b["hp"]) < float(b["max_hp"]) * 0.99


static func _demolish_building(scene: TownScene, bid: int) -> void:
	if not scene.buildings.has(bid):
		return
	var b: Dictionary = scene.buildings[bid]
	var was_wall := str(b["type"]) == "wall"
	var bdef: Dictionary = GameData.BUILDINGS[b["type"]]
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
	if scene.selected_building_id == bid:
		_close_inspector(scene)
	SfxManager.play_sfx("demolish")
	scene._recalc_caps()
	scene._refresh_hud()


static func _cycle_selected_turret_target(scene: TownScene) -> void:
	if scene.selected_building_id == -1 or not scene.buildings.has(scene.selected_building_id):
		return
	var b: Dictionary = scene.buildings[scene.selected_building_id]
	b["target_mode"] = (int(b.get("target_mode", 0)) + 1) % 3
	SfxManager.play_sfx("click")
	_refresh_inspector(scene)


static func _refresh_inspector(scene: TownScene) -> void:
	if scene.inspector_panel == null:
		return
	if scene.selected_building_id == -1 or not scene.buildings.has(scene.selected_building_id):
		scene.inspector_panel.visible = false
		return
	var b: Dictionary = scene.buildings[scene.selected_building_id]
	var btype: String = str(b["type"])
	var bdef: Dictionary = GameData.BUILDINGS[btype]
	var lv: int = int(b.get("level", 1))

	scene.inspector_panel.visible = true
	if scene.insp_icon != null:
		scene.insp_icon.texture = load(str(bdef["sprite"]))
	scene.insp_title.text = "%s (Lv.%d/3)" % [bdef["name"], lv]
	if scene.insp_hp_bar != null:
		scene.insp_hp_bar.max_value = maxf(1.0, float(b["max_hp"]))
		scene.insp_hp_bar.value = float(b["hp"])
	scene.insp_stats.text = "耐久：%d/%d  ·  %s" % [int(b["hp"]), int(b["max_hp"]), str(b.get("status_note", "运转正常"))]
	var nb_info: Dictionary = scene.get_building_neighborhood_info(scene.selected_building_id)
	var nb_srcs: Array = nb_info.get("sources", [])
	if not nb_srcs.is_empty():
		var nb_parts: Array[String] = []
		for src in nb_srcs:
			var sc: Vector2i = src["cell"]
			nb_parts.append("%s(%d,%d 距%d格): %s" % [str(src["label"]), sc.x, sc.y, int(src["dist"]), str(src["effect"])])
		scene.insp_stats.text += "\n邻近：" + "；".join(nb_parts)
	elif btype == "house":
		scene.insp_stats.text += "\n邻近：暂无加成/减益（住宅分 0）"
	scene.insp_desc.text = str(bdef["desc"])

	# Farm seasonal crop selector & irrigation status
	if scene.insp_crop_box != null:
		if btype == "farm":
			scene.insp_crop_box.visible = true
			var cur_crop: String = str(b.get("crop_id", GameData.get_default_crop_for_season(scene.season_index)))
			var is_auto: bool = bool(b.get("auto_crop", true))
			var irrigated: bool = scene.is_building_irrigated(b["world_pos"])
			b["is_irrigated"] = irrigated
			scene.insp_crop_header.text = "作物：%s (%s)" % [GameData.get_item_name(cur_crop), "已灌溉+35%" if irrigated else "未灌溉"]
			scene.insp_crop_header.add_theme_color_override("font_color", Color(0.48, 0.94, 1.0) if irrigated else Color(0.95, 0.90, 0.70))
			scene.insp_auto_crop_btn.text = "自动应季:开" if is_auto else "自动应季:关"
			UITheme.style_button(scene.insp_auto_crop_btn, "compact_active" if is_auto else "compact")
			for cid in scene.insp_crop_buttons.keys():
				var cbtn: Button = scene.insp_crop_buttons[cid]
				var suited: bool = GameData.is_crop_suited_for_season(str(cid), scene.season_index)
				var is_cur: bool = (str(cid) == cur_crop)
				var cdef: Dictionary = GameData.SEASONAL_CROPS[cid]
				cbtn.text = "%s%s" % [str(cdef["name"]), "★" if suited else "(%s)" % str(cdef["season_label"]).left(1)]
				UITheme.style_button(cbtn, "compact_active" if is_cur else "compact")
		else:
			scene.insp_crop_box.visible = false

	# Turret targeting priority selector
	if bool(bdef.get("is_turret", false)):
		scene.insp_target_btn.visible = true
		var tmode := int(b.get("target_mode", 0))
		var tnames := ["最近目标", "优先重甲", "优先攻城/快敌"]
		scene.insp_target_btn.text = "集火策略：%s" % tnames[clampi(tmode, 0, 2)]
	else:
		scene.insp_target_btn.visible = false

	scene._refresh_inspector_worker_section(scene.selected_building_id, btype)

	# Contextual action button
	scene.insp_action_btn.visible = true
	if bool(b["on_fire"]):
		scene.insp_action_btn.text = "紧急泼水灭火 (5水源)"
		UITheme.style_button(scene.insp_action_btn, "danger")
	elif btype == "notice_board":
		var rcnt := scene.count_ready_commissions()
		scene.insp_action_btn.text = "查看镇民委托 (%d项可交)" % rcnt if rcnt > 0 else "打开镇民委托告示牌"
		UITheme.style_button(scene.insp_action_btn, "primary" if rcnt > 0 else "gold")
	elif btype == "farm":
		scene.insp_action_btn.text = "打开四季作物仓 (出售/查看)"
		UITheme.style_button(scene.insp_action_btn, "gold")
	elif btype == "academy":
		scene.insp_action_btn.text = "打开科技研发树"
		UITheme.style_button(scene.insp_action_btn, "gold")
	elif btype == "blacksmith":
		scene.insp_action_btn.text = "铁匠锻造：英雄与卫兵装备"
		UITheme.style_button(scene.insp_action_btn, "gold")
	elif btype == "barracks":
		scene.insp_action_btn.text = "查看驻军与英雄养成"
		UITheme.style_button(scene.insp_action_btn, "gold")
	elif btype == "market":
		scene.insp_action_btn.text = "开启商队订单与动态市场 [M]" if scene.caravan_active else "打开动态市场与商队 [M]"
		UITheme.style_button(scene.insp_action_btn, "gold")
	elif btype == "expedition_guild":
		scene.insp_action_btn.text = "派遣野外探险队"
		UITheme.style_button(scene.insp_action_btn, "gold")
	elif btype == "campfire":
		scene.insp_action_btn.text = "举办篝火庆典"
		UITheme.style_button(scene.insp_action_btn, "gold")
	else:
		scene.insp_action_btn.visible = false

	# Upgrade button
	if lv >= 3:
		scene.insp_upgrade_btn.text = "已达最高等级 (Lv.3)"
		scene.insp_upgrade_btn.disabled = true
	else:
		var ucost := GameData.get_upgrade_cost(btype, lv)
		scene.insp_upgrade_btn.text = "升级 Lv.%d (%s)" % [lv + 1, scene._format_cost_short(ucost)]
		scene.insp_upgrade_btn.disabled = not scene.has_enough_resources(ucost)

	# Repair button
	var needs_rep := float(b["hp"]) < float(b["max_hp"]) * 0.99
	scene.insp_repair_btn.disabled = not needs_rep
	scene.insp_repair_btn.text = "修缮 (6木4石)" if needs_rep else "完好"


static func _on_inspector_action(scene: TownScene) -> void:
	if scene.selected_building_id == -1 or not scene.buildings.has(scene.selected_building_id):
		return
	var b: Dictionary = scene.buildings[scene.selected_building_id]
	if bool(b["on_fire"]):
		if int(scene.resources["water"]) >= 5:
			scene.resources["water"] -= 5
			scene.extinguish_building(scene.selected_building_id, false)
		else:
			scene.show_alert("水源不足（需要 5 水源）！", Color(1.0, 0.45, 0.3), 2.5)
	elif b["type"] == "notice_board":
		scene._open_pastoral_modal(1)
	elif b["type"] == "farm":
		scene._open_pastoral_modal(2)
	elif b["type"] == "academy":
		scene._toggle_tech_tree_modal()
	elif b["type"] == "blacksmith" or b["type"] == "barracks":
		scene._toggle_hero_garrison_modal()
	elif b["type"] == "market":
		scene._open_caravan_market_modal(0 if scene.caravan_active else 1)
	elif b["type"] == "expedition_guild":
		scene._open_expedition_modal()
	elif b["type"] == "campfire":
		if scene.celebration_buff_timer <= 0.0:
			scene._trigger_campfire_celebration("村民们围着篝火欢聚一堂，士气大振！")
		else:
			scene.show_alert("庆典buff仍在生效中！", Color(1.0, 0.88, 0.45), 2.5)
