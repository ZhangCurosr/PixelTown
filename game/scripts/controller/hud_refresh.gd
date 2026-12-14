## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: hud refresh. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func _set_time_scale(scene: TownScene, val: float) -> void:
	SfxManager.play_sfx("click", 0.04, -4.0)
	scene.set_time_scale(val)
	_refresh_hud(scene)


static func _clear_build_selection(scene: TownScene) -> void:
	scene.selected_build_id = ""
	scene.selected_surface_id = ""
	scene.demolish_mode = false
	scene.is_dragging_wall = false
	scene.wall_preview_cells.clear()
	scene.is_dragging_surface = false
	scene.surface_preview_cells.clear()
	scene.pending_demolish_surface_cell = Vector2i(999999, 999999)
	if scene.surface_confirm_panel != null:
		scene.surface_confirm_panel.visible = false
	if scene.tooltip_panel != null:
		scene.tooltip_panel.visible = false
	_refresh_build_bar(scene)
	scene._update_build_active_chip()


static func _refresh_build_bar(scene: TownScene) -> void:
	if scene.is_headless_sim or scene.build_grid == null:
		return
	for ch in scene.build_grid.get_children():
		ch.queue_free()
	scene.build_buttons.clear()

	for cid in scene.cat_buttons.keys():
		var cb: Button = scene.cat_buttons[cid]
		UITheme.style_button(cb, "hud_btn_active" if cid == scene.selected_category else "hud_btn")

	if scene.demolish_btn != null:
		UITheme.style_button(scene.demolish_btn, "hud_btn_danger" if scene.demolish_mode else "hud_btn")

	if scene.selected_category == "surface":
		scene._populate_surface_build_bar()
		return

	for bid in GameData.BUILDINGS.keys():
		var bdef: Dictionary = GameData.BUILDINGS[bid]
		if str(bdef["category"]) != scene.selected_category:
			continue
		var captured_id := str(bid)
		var is_sel := (scene.selected_build_id == captured_id)
		var is_unlocked := scene.is_building_unlocked(captured_id)
		var req_tech_id := scene.get_building_required_tech_id(captured_id)
		var can_afford := scene.has_enough_resources(bdef.get("cost", {}))

		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(148, 52)
		UITheme.style_button(btn, "hud_card_selected" if is_sel else "hud_card")
		if not is_unlocked:
			btn.modulate = Color(0.74, 0.72, 0.76, 0.92)

		var hb := HBoxContainer.new()
		hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		hb.add_theme_constant_override("separation", 6)

		var icon_slot := PanelContainer.new()
		icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		UITheme.style_panel(icon_slot, "hud_chip")
		var ic := TextureRect.new()
		ic.texture = scene._get_cached_tex(scene._bld_tex_cache, str(bdef["sprite"]))
		ic.custom_minimum_size = Vector2(28, 28)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if not is_unlocked:
			ic.modulate = Color(0.55, 0.55, 0.62, 0.85)
		icon_slot.add_child(ic)
		hb.add_child(icon_slot)

		var tvb := VBoxContainer.new()
		tvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tvb.alignment = BoxContainer.ALIGNMENT_CENTER
		tvb.add_theme_constant_override("separation", 2)
		var nl := Label.new()
		nl.text = str(bdef["name"]) if is_unlocked else ("🔒 " + str(bdef["name"]))
		nl.add_theme_font_size_override("font_size", 12)
		nl.add_theme_color_override("font_color", Color(1.0, 0.96, 0.78) if is_sel else (Color(0.98, 0.95, 0.88) if is_unlocked else Color(0.78, 0.76, 0.82)))
		nl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var cl := Label.new()
		if is_unlocked:
			cl.text = _format_cost_short(bdef["cost"])
			cl.add_theme_color_override("font_color", Color(0.76, 0.95, 0.72) if can_afford else Color(1.0, 0.52, 0.45))
		else:
			var rtech_name := str(GameData.TECHNOLOGIES.get(req_tech_id, {}).get("name", "科技"))
			cl.text = "需:" + rtech_name
			cl.add_theme_color_override("font_color", Color(0.62, 0.86, 1.0))
		cl.add_theme_font_size_override("font_size", 11)
		cl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tvb.add_child(nl)
		tvb.add_child(cl)
		hb.add_child(tvb)

		var margin := MarginContainer.new()
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		margin.add_theme_constant_override("margin_left", 6)
		margin.add_theme_constant_override("margin_right", 6)
		margin.add_theme_constant_override("margin_top", 3)
		margin.add_theme_constant_override("margin_bottom", 3)
		margin.add_child(hb)
		btn.add_child(margin)

		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click")
			if not scene.is_building_unlocked(captured_id):
				var rtid := scene.get_building_required_tech_id(captured_id)
				var rtname := str(GameData.TECHNOLOGIES.get(rtid, {}).get("name", "科技"))
				show_alert(scene, "【%s】尚未解锁！需先在研究院研发【%s】。" % [str(bdef["name"]), rtname], Color(0.62, 0.90, 1.0), 3.8)
				scene._toggle_tech_tree_modal(rtid)
				return
			scene.demolish_mode = false
			scene._close_inspector()
			scene.selected_surface_id = ""
			scene.selected_build_id = "" if scene.selected_build_id == captured_id else captured_id
			if not scene.selected_build_id.is_empty():
				scene._set_build_drawer_open(false)
			_update_tooltip(scene, scene.selected_build_id)
			_refresh_build_bar(scene)
			scene._update_build_active_chip()
		)
		btn.mouse_entered.connect(func() -> void: _update_tooltip(scene, captured_id))
		btn.mouse_exited.connect(func() -> void:
			if scene.selected_build_id.is_empty() and scene.selected_surface_id.is_empty():
				scene.tooltip_panel.visible = false
			else:
				_update_tooltip(scene, scene.selected_build_id if not scene.selected_build_id.is_empty() else scene.selected_surface_id)
		)

		scene.build_grid.add_child(btn)
		scene.build_buttons[captured_id] = btn


static func _format_cost_short(cost: Dictionary) -> String:
	var parts: Array[String] = []
	for k in cost.keys():
		parts.append("%s%d" % [GameData.get_resource_short(k), int(cost[k])])
	return " ".join(parts)


static func _format_cost_full(cost: Dictionary) -> String:
	var parts: Array[String] = []
	for k in cost.keys():
		parts.append("%s %d" % [GameData.get_resource_name(k), int(cost[k])])
	return "消耗：" + " · ".join(parts)


static func _update_tooltip(scene: TownScene, bid: String) -> void:
	if SurfaceRules.is_valid_surface(bid):
		var sdef: Dictionary = SurfaceRules.get_surface_def(bid)
		if scene.tooltip_icon != null:
			scene.tooltip_icon.texture = load(str(sdef["icon"]))
		scene.tooltip_title.text = str(sdef["name"])
		scene.tooltip_cost.text = _format_cost_full(sdef["cost"]) + " / 格"
		scene.tooltip_cost.add_theme_color_override("font_color", Color(0.68, 0.95, 1.0))
		scene.tooltip_desc.text = str(sdef["desc"])
		if bid == "flowerbed":
			var fprev: Dictionary = scene.get_neighborhood_preview_at("flowerbed", scene.hover_cell)
			if not str(fprev.get("summary", "")).is_empty():
				scene.tooltip_desc.text += "\n邻近预览：" + str(fprev["summary"])
		scene.tooltip_panel.visible = true
		return
	if bid.is_empty() or not GameData.BUILDINGS.has(bid):
		scene.tooltip_panel.visible = false
		return
	var bdef: Dictionary = GameData.BUILDINGS[bid]
	if scene.tooltip_icon != null:
		scene.tooltip_icon.texture = load(str(bdef["sprite"]))
	var is_unlocked := scene.is_building_unlocked(bid)
	if is_unlocked:
		scene.tooltip_title.text = str(bdef["name"])
		scene.tooltip_cost.text = _format_cost_full(bdef["cost"])
		scene.tooltip_cost.add_theme_color_override("font_color", Color(0.68, 0.95, 1.0))
	else:
		var rtid := scene.get_building_required_tech_id(bid)
		var rtname := str(GameData.TECHNOLOGIES.get(rtid, {}).get("name", "科技"))
		scene.tooltip_title.text = "🔒 %s（未解锁）" % str(bdef["name"])
		scene.tooltip_cost.text = "需先在【研究院】研发科技【%s】 · %s" % [rtname, _format_cost_full(bdef["cost"])]
		scene.tooltip_cost.add_theme_color_override("font_color", Color(1.0, 0.72, 0.42))
	scene.tooltip_desc.text = str(bdef["desc"])
	if is_unlocked and bid in ["house", "bakery", "warehouse", "smelter"]:
		var bprev: Dictionary = scene.get_neighborhood_preview_at(bid, scene.hover_cell)
		if not str(bprev.get("summary", "")).is_empty():
			scene.tooltip_desc.text += "\n邻近预览：" + str(bprev["summary"])
	scene.tooltip_panel.visible = true


static func _refresh_happiness_panel(scene: TownScene) -> void:
	if scene.happiness_panel == null or not scene.happiness_panel.visible:
		return
	var h_int := int(round(scene.morale))
	if scene.hap_overall_label != null:
		var mood_tag := "欣欣向荣" if h_int >= 75 else ("平稳安居" if h_int >= 50 else ("心生怨言" if h_int >= 30 else "濒临罢工!"))
		scene.hap_overall_label.text = "镇民幸福度：%d%% (%s)" % [h_int, mood_tag]
		var hcol := Color(0.55, 0.98, 0.68) if h_int >= 75 else (Color(1.0, 0.90, 0.45) if h_int >= 50 else Color(1.0, 0.42, 0.35))
		scene.hap_overall_label.add_theme_color_override("font_color", hcol)
	if scene.hap_effect_label != null:
		var work_pct := int(round((scene.get_happiness_work_mult() - 1.0) * 100.0))
		var tax_pct := int(round((scene.get_happiness_tax_mult() - 1.0) * 100.0))
		var w_sign := "+" if work_pct >= 0 else ""
		var t_sign := "+" if tax_pct >= 0 else ""
		scene.hap_effect_label.text = "当前加成：工作效率 %s%d%% · 税收 %s%d%% · 住宅邻近 %+.1f" % [
			w_sign, work_pct, t_sign, tax_pct, scene.get_average_house_neighborhood_score()
		]

	var lowest_key := "food_water"
	var lowest_val := 999.0
	for nid in ["food_water", "clothing", "entertainment", "faith"]:
		var val := clampf(float(scene.happiness_breakdown.get(nid, 80.0)), 0.0, 100.0)
		if val < lowest_val:
			lowest_val = val
			lowest_key = nid
		if scene.hap_bars.has(nid):
			(scene.hap_bars[nid] as ProgressBar).value = val
		if scene.hap_val_labels.has(nid):
			var vlbl: Label = scene.hap_val_labels[nid]
			vlbl.text = "%d%%" % int(round(val))
			var vcol := Color(0.55, 0.98, 0.68) if val >= 70.0 else (Color(1.0, 0.88, 0.42) if val >= 45.0 else Color(1.0, 0.42, 0.35))
			vlbl.add_theme_color_override("font_color", vcol)

	if scene.hap_tip_label != null:
		var tip := ""
		match lowest_key:
			"food_water":
				tip = "建议：补充【麦田】【清泉水井】与【面包房】，确保粮水充沛！"
			"clothing":
				tip = "建议：搭建【牧羊场→织布坊→裁缝铺】生产御寒衣物，冬季还能大幅减少冻伤！"
			"entertainment":
				tip = "建议：建造【果园→酿酒坊】酿造麦酒，并在【边境酒馆】供应以大增娱乐与金币！"
			"faith":
				tip = "建议：在「民生」栏建造或升级【圣钟教堂】，每级可庇佑 6 名镇民提升信仰！"
		if lowest_val >= 75.0:
			tip = "各项生活需求均已满足！镇民士气高涨，生产与税收均处于高效状态。"
		scene.hap_tip_label.text = tip


static func _refresh_hud(scene: TownScene) -> void:
	if scene.is_headless_sim:
		return
	for rkey in scene.res_labels.keys():
		var lbl: Label = scene.res_labels[rkey]
		var val: int = int(scene.resources.get(rkey, 0))
		lbl.text = "%d" % val
		if (rkey == "food" and val < 8 and int(scene.resources.get("ration", 0)) < 2) or (rkey == "water" and val < 8) or (rkey == "clothes" and val == 0 and scene.season_index == 3):
			lbl.add_theme_color_override("font_color", Color(1.0, 0.35, 0.30))
		elif rkey == "gold":
			lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.32))
		else:
			lbl.add_theme_color_override("font_color", Color(0.97, 0.94, 0.86))

	if scene.pop_label != null:
		var g_txt := ("+%d卫" % scene.guards.size()) if not scene.guards.is_empty() else ""
		scene.pop_label.text = "人 %d/%d%s" % [scene.villagers.size(), scene.get_pop_cap(), g_txt]
		scene.pop_label.add_theme_color_override("font_color", Color(1.0, 0.4, 0.35) if scene.villagers.size() <= 1 else Color(0.97, 0.94, 0.86))
	if scene.happiness_btn != null:
		var buff_txt := "★" if scene.celebration_buff_timer > 0.0 else ("⚠" if scene.morale < 35.0 else "")
		scene.happiness_btn.text = "%s幸 %d%% ▾" % [buff_txt, int(round(scene.morale))]
		var hap_style := "hud_btn_danger" if scene.morale < 40.0 else ("hud_ghost" if scene.morale < 75.0 else "hud_ghost")
		if hap_style != scene._last_hap_btn_style:
			scene._last_hap_btn_style = hap_style
			UITheme.style_button(scene.happiness_btn, hap_style)
		var hcol := Color(0.56, 0.96, 0.68) if scene.morale >= 75.0 else (Color(1.0, 0.90, 0.48) if scene.morale >= 45.0 else Color(1.0, 0.50, 0.44))
		scene.happiness_btn.add_theme_color_override("font_color", hcol)
	if scene.happiness_panel != null and scene.happiness_panel.visible:
		_refresh_happiness_panel(scene)
	if scene.time_label != null:
		var sdict: Dictionary = GameData.SEASONS[scene.season_index]
		var sname: String = str(sdict["name"])
		var tod := "夜" if scene.day_progress > 0.72 else "昼"
		scene.time_label.text = "%d年%s D%d %s" % [scene.year, sname.left(1), scene.day_in_season, tod]
		var s_cols := [
			Color(0.76, 0.98, 0.74),
			Color(1.0, 0.92, 0.54),
			Color(1.0, 0.74, 0.42),
			Color(0.74, 0.92, 1.0),
		]
		scene.time_label.add_theme_color_override("font_color", s_cols[clampi(scene.season_index, 0, 3)])
	if scene.tax_btn != null:
		var tcfg: Dictionary = GameData.TAX_RATES[clampi(scene.tax_rate_index, 0, GameData.TAX_RATES.size() - 1)]
		scene.tax_btn.text = "税:" + str(tcfg["name"])
	if scene.research_btn != null:
		var acad_lv := scene.get_academy_total_levels()
		var desired_rstyle := "hud_btn"
		if not scene.active_research.is_empty():
			var pct := clampf(float(scene.active_research.get("elapsed", 0.0)) / maxf(1.0, float(scene.active_research.get("duration", 1.0))) * 100.0, 0.0, 100.0)
			scene.research_btn.text = "科技 %.0f%%" % pct
			desired_rstyle = "hud_btn_active"
		elif acad_lv > 0:
			scene.research_btn.text = "科技 %d/%d" % [scene.researched_techs.size(), GameData.TECHNOLOGIES.size()]
			desired_rstyle = "hud_btn"
		else:
			scene.research_btn.text = "科技"
			desired_rstyle = "hud_btn"
		if desired_rstyle != scene._last_research_btn_style:
			scene._last_research_btn_style = desired_rstyle
			UITheme.style_button(scene.research_btn, desired_rstyle)
	if scene.status_badge_label != null:
		var prev_title: String = str(scene.upcoming_wave_plan.get("title", "荒野来袭"))
		var prev_sum: String = str(scene.upcoming_wave_plan.get("summary", ""))
		var sum_tag := (" · " + prev_sum) if not prev_sum.is_empty() else ""
		if scene.raid_warning_timer > 0.0:
			var dir_tag := ("%s+%s" % [scene.pending_raid_dir.left(2), scene.pending_flank_dir.left(2)]) if scene.pending_has_flank else scene.pending_raid_dir
			scene.status_badge_label.text = "⚠ 第%d波 (%ds·%s)%s" % [scene.wave_number, int(ceil(scene.raid_warning_timer)), dir_tag, sum_tag]
			scene.status_badge_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.25))
		elif not scene.enemies.is_empty() or not scene.active_spawn_queue.is_empty():
			var rem_total := scene.enemies.size() + scene.active_spawn_queue.size()
			scene.status_badge_label.text = "⚔ 第%d波·%s (剩%d敌)" % [scene.wave_number, scene.current_wave_title, rem_total]
			scene.status_badge_label.add_theme_color_override("font_color", Color(1.0, 0.42, 0.28))
		elif scene.drought_timer > 0.0:
			scene.status_badge_label.text = "☀ 干旱%ds · 第%d波 %ds" % [int(ceil(scene.drought_timer)), scene.wave_number + 1, int(ceil(scene.next_wave_timer))]
			scene.status_badge_label.add_theme_color_override("font_color", Color(1.0, 0.65, 0.25))
		elif scene.blizzard_timer > 0.0:
			scene.status_badge_label.text = "❄ 暴雪%ds · 第%d波 %ds" % [int(ceil(scene.blizzard_timer)), scene.wave_number + 1, int(ceil(scene.next_wave_timer))]
			scene.status_badge_label.add_theme_color_override("font_color", Color(0.6, 0.88, 1.0))
		else:
			scene.status_badge_label.text = "第%d波·%s (%ds)%s" % [scene.wave_number + 1, prev_title, int(ceil(scene.next_wave_timer)), sum_tag]
			scene.status_badge_label.add_theme_color_override("font_color", Color(0.76, 0.94, 0.82))
	if scene.wave_call_btn != null:
		scene.wave_call_btn.disabled = (scene.raid_warning_timer > 0.0 or not scene.enemies.is_empty() or not scene.active_spawn_queue.is_empty())

	if scene.hero_btn != null:
		scene.hero_btn.text = "英雄 Lv.%d" % scene.hero_level
	if scene.hero_hud_lv_label != null and scene.hero_hud_hp_bar != null:
		var hero_alive: bool = scene.hero != null and is_instance_valid(scene.hero) and not bool(scene.hero.is_downed)
		if hero_alive:
			scene.hero_hud_lv_label.text = "%s Lv.%d" % [GameData.HERO_NAME, scene.hero_level]
			scene.hero_hud_hp_bar.max_value = maxf(1.0, float(scene.hero.max_hp))
			scene.hero_hud_hp_bar.value = float(scene.hero.hp)
		else:
			scene.hero_hud_lv_label.text = "休整 %ds" % int(ceil(maxf(0.0, scene.hero_respawn_timer)))
			scene.hero_hud_hp_bar.max_value = 100.0
			scene.hero_hud_hp_bar.value = 0.0
		if scene.hero_ww_btn != null:
			scene.hero_ww_btn.disabled = (not hero_alive) or scene.hero_whirlwind_cd > 0.05
			scene.hero_ww_btn.text = ("%.0fs" % ceil(scene.hero_whirlwind_cd)) if scene.hero_whirlwind_cd > 0.05 else "Q"
		if scene.hero_wc_btn != null:
			scene.hero_wc_btn.disabled = (not hero_alive) or scene.hero_warcry_cd > 0.05
			if scene.hero_warcry_timer > 0.05:
				scene.hero_wc_btn.text = "%.0fs" % ceil(scene.hero_warcry_timer)
			elif scene.hero_warcry_cd > 0.05:
				scene.hero_wc_btn.text = "%.0fs" % ceil(scene.hero_warcry_cd)
			else:
				scene.hero_wc_btn.text = "E"

	if scene.villagers_btn != null:
		scene.villagers_btn.text = "镇民(%d)" % scene.villagers.size()
	if scene.commissions_btn != null:
		var rcnt := scene.count_ready_commissions()
		scene.commissions_btn.text = "可交(%d)" % rcnt if rcnt > 0 else "委托(%d)" % scene.active_commissions.size()
		var cstyle := "hud_btn_active" if rcnt > 0 else "hud_btn"
		if cstyle != scene._last_comm_btn_style:
			scene._last_comm_btn_style = cstyle
			UITheme.style_button(scene.commissions_btn, cstyle)
	if scene.noble_rank_btn != null:
		var rdef: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
		var bd: Dictionary = scene.get_prestige_breakdown()
		var pchk: Dictionary = scene.can_promote_rank()
		var can_prom: bool = bool(pchk.get("ok", false))
		if can_prom:
			scene.noble_rank_btn.text = "★可晋升"
		else:
			scene.noble_rank_btn.text = "%s %d★" % [str(rdef["title"]).right(2), int(bd["total"])]
		var nstyle := "hud_btn_active" if can_prom else "hud_btn"
		if nstyle != scene._last_noble_btn_style:
			scene._last_noble_btn_style = nstyle
			UITheme.style_button(scene.noble_rank_btn, nstyle)
	if scene.caravan_market_btn != null:
		var c_ready := scene.count_ready_caravan_orders()
		var desired_cm_style := "hud_btn"
		if scene.caravan_active:
			if c_ready > 0:
				scene.caravan_market_btn.text = "商队(%d)" % c_ready
			else:
				scene.caravan_market_btn.text = "商队%ds" % int(ceil(maxf(0.0, scene.caravan_timer)))
			desired_cm_style = "hud_btn_active"
		else:
			scene.caravan_market_btn.text = "集市"
			desired_cm_style = "hud_btn"
		if desired_cm_style != scene._last_caravan_btn_style:
			scene._last_caravan_btn_style = desired_cm_style
			UITheme.style_button(scene.caravan_market_btn, desired_cm_style)
	if scene.inbox_btn != null:
		var icounts: Dictionary = scene.get_inbox_counts()
		var p_cnt: int = int(icounts.get("pending", 0))
		var u_cnt: int = int(icounts.get("unread", 0))
		if u_cnt > 0:
			scene.inbox_btn.text = "信箱(%d)" % u_cnt
		elif p_cnt > 0:
			scene.inbox_btn.text = "信箱[%d]" % p_cnt
		else:
			scene.inbox_btn.text = "信箱"
		var desired_in_style := "hud_btn"
		if scene._inbox_flash_timer > 0.0:
			desired_in_style = "hud_btn_active" if (int(Time.get_ticks_msec() / 250) % 2 == 0) else "hud_btn"
		elif u_cnt > 0:
			desired_in_style = "hud_btn_active"
		if desired_in_style != scene._last_inbox_btn_style:
			scene._last_inbox_btn_style = desired_in_style
			UITheme.style_button(scene.inbox_btn, desired_in_style)
	if scene.cave_resume_btn != null:
		var has_cave: bool = scene.has_cave_active_or_pending()
		scene.cave_resume_btn.visible = has_cave
		if has_cave:
			var pc_nonempty: bool = not (scene.cave_state.get("pending_claim", {}) as Dictionary).is_empty()
			scene.cave_resume_btn.text = "待领洞利" if pc_nonempty else "继续探洞"
	if scene.outpost_btn != null:
		var has_outpost: bool = bool(scene.outpost_state.get("exists", false))
		scene.outpost_btn.visible = has_outpost
		if has_outpost:
			var opop: int = (scene.outpost_state.get("residents", []) as Array).size()
			scene.outpost_btn.text = "分镇(%d)" % opop

	if not is_equal_approx(scene._last_speed_scale, scene.time_scale):
		scene._last_speed_scale = scene.time_scale
		for sp_val in scene.speed_buttons.keys():
			var sb: Button = scene.speed_buttons[sp_val]
			UITheme.style_button(sb, "hud_btn_active" if is_equal_approx(float(sp_val), scene.time_scale) else "hud_ghost")


static func show_alert(scene: TownScene, msg: String, col: Color = Color(1.0, 0.92, 0.65), duration: float = 4.0) -> void:
	if scene.alert_panel == null or scene.alert_label == null:
		return
	scene.alert_label.text = msg
	scene.alert_label.add_theme_color_override("font_color", col)
	scene.alert_panel.visible = true
	scene._alert_hide_timer = duration
