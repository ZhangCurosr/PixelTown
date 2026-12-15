## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: hud panels. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- HUD & Modals Construction ---

static func _build_alerts(scene: TownScene, root: Control) -> void:
	# --- 2A. TOP-CENTER FLOATING ALERT BANNER (Always visible even over CaveModal!) ---
	var alert_layer := CanvasLayer.new()
	alert_layer.layer = 30
	alert_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	scene.add_child(alert_layer)

	scene.alert_panel = PanelContainer.new()
	scene.alert_panel.visible = false
	scene.alert_panel.anchor_left = 0.5
	scene.alert_panel.anchor_right = 0.5
	scene.alert_panel.anchor_top = 0.0
	scene.alert_panel.anchor_bottom = 0.0
	scene.alert_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	scene.alert_panel.offset_top = 56
	scene.alert_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(scene.alert_panel, "hud_alert")
	scene.alert_label = Label.new()
	scene.alert_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scene.alert_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.alert_label.custom_minimum_size = Vector2(460, 0)
	scene.alert_label.add_theme_font_size_override("font_size", 13)
	scene.alert_label.add_theme_constant_override("outline_size", 2)
	scene.alert_label.add_theme_color_override("font_outline_color", Color(0.08, 0.03, 0.02, 0.92))
	scene.alert_panel.add_child(scene.alert_label)
	alert_layer.add_child(scene.alert_panel)

	# --- 2B. TOP-LEFT ACTIVE PROGRESS CHIPS (Expedition & Research, hidden when idle) ---
	var mid_left := VBoxContainer.new()
	mid_left.anchor_left = 0.0
	mid_left.anchor_top = 0.0
	mid_left.offset_left = 12
	mid_left.offset_top = 54
	mid_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid_left.add_theme_constant_override("separation", 5)
	root.add_child(mid_left)

	scene.expedition_status_bar = PanelContainer.new()
	scene.expedition_status_bar.visible = false
	scene.expedition_status_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UITheme.style_panel(scene.expedition_status_bar, "hud_island")
	var exp_vb := VBoxContainer.new()
	exp_vb.add_theme_constant_override("separation", 3)
	scene.expedition_status_label = Label.new()
	scene.expedition_status_label.text = "探险中..."
	scene.expedition_status_label.add_theme_color_override("font_color", Color(0.65, 0.95, 1.0))
	scene.expedition_status_label.add_theme_font_size_override("font_size", 12)
	scene.expedition_progress = ProgressBar.new()
	scene.expedition_progress.custom_minimum_size = Vector2(210, 10)
	scene.expedition_progress.show_percentage = false
	exp_vb.add_child(scene.expedition_status_label)
	exp_vb.add_child(scene.expedition_progress)
	scene.expedition_status_bar.add_child(exp_vb)
	mid_left.add_child(scene.expedition_status_bar)

	scene.research_status_bar = PanelContainer.new()
	scene.research_status_bar.visible = false
	scene.research_status_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	UITheme.style_panel(scene.research_status_bar, "hud_island")
	var res_vb := VBoxContainer.new()
	res_vb.add_theme_constant_override("separation", 3)
	var res_hdr := HBoxContainer.new()
	res_hdr.add_theme_constant_override("separation", 6)
	scene.research_status_label = Label.new()
	scene.research_status_label.text = "研发中..."
	scene.research_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.research_status_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.52))
	scene.research_status_label.add_theme_font_size_override("font_size", 12)
	var res_open_btn := Button.new()
	res_open_btn.text = "查看"
	res_open_btn.focus_mode = Control.FOCUS_NONE
	res_open_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(res_open_btn, "hud_ghost")
	res_open_btn.pressed.connect(func() -> void: scene._toggle_tech_tree_modal())
	res_hdr.add_child(scene.research_status_label)
	res_hdr.add_child(res_open_btn)
	scene.research_progress = ProgressBar.new()
	scene.research_progress.custom_minimum_size = Vector2(210, 10)
	scene.research_progress.show_percentage = false
	res_vb.add_child(res_hdr)
	res_vb.add_child(scene.research_progress)
	scene.research_status_bar.add_child(res_vb)
	mid_left.add_child(scene.research_status_bar)


static func _build_happiness(scene: TownScene, root: Control) -> void:
	# --- 3. HAPPINESS POPOVER (Anchored below top-left island) ---
	scene.happiness_panel = PanelContainer.new()
	scene.happiness_panel.visible = false
	scene.happiness_panel.z_index = 25
	scene.happiness_panel.anchor_left = 0.0
	scene.happiness_panel.anchor_top = 0.0
	scene.happiness_panel.offset_left = 180
	scene.happiness_panel.offset_top = 50
	scene.happiness_panel.custom_minimum_size = Vector2(292, 0)
	scene.happiness_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(scene.happiness_panel, "hud_drawer")
	root.add_child(scene.happiness_panel)

	var hvb := VBoxContainer.new()
	hvb.add_theme_constant_override("separation", 6)
	scene.happiness_panel.add_child(hvb)

	var h_hdr := HBoxContainer.new()
	h_hdr.add_theme_constant_override("separation", 6)
	scene.hap_overall_label = Label.new()
	scene.hap_overall_label.text = "镇民幸福度：80%"
	scene.hap_overall_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.hap_overall_label.add_theme_font_size_override("font_size", 14)
	scene.hap_overall_label.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
	var h_close := Button.new()
	h_close.text = "×"
	h_close.custom_minimum_size = Vector2(24, 24)
	h_close.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(h_close, "hud_ghost")
	h_close.pressed.connect(func() -> void: scene.happiness_panel.visible = false)
	h_hdr.add_child(scene.hap_overall_label)
	h_hdr.add_child(h_close)
	hvb.add_child(h_hdr)

	scene.hap_effect_label = Label.new()
	scene.hap_effect_label.text = "工作效率 +15% · 税收 +14%"
	scene.hap_effect_label.add_theme_font_size_override("font_size", 12)
	scene.hap_effect_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.56))
	hvb.add_child(scene.hap_effect_label)

	var need_defs := [
		["food_water", "饮食饮水", "麦田·水井·面包房"],
		["clothing", "御寒衣物", "牧羊场→织布坊→裁缝铺"],
		["entertainment", "酒馆娱乐", "果园→酿酒坊→边境酒馆"],
		["faith", "祈祷信仰", "圣钟教堂 (每级庇佑6人)"],
	]
	for nd in need_defs:
		var nid: String = str(nd[0])
		var nbox := VBoxContainer.new()
		nbox.add_theme_constant_override("separation", 2)
		var nrow := HBoxContainer.new()
		var nlbl := Label.new()
		nlbl.text = "%s (%s)" % [str(nd[1]), str(nd[2])]
		nlbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nlbl.add_theme_font_size_override("font_size", 12)
		nlbl.add_theme_color_override("font_color", Color(0.94, 0.92, 0.85))
		var vlbl := Label.new()
		vlbl.text = "80%"
		vlbl.add_theme_font_size_override("font_size", 12)
		vlbl.add_theme_color_override("font_color", Color(0.62, 0.96, 0.72))
		nrow.add_child(nlbl)
		nrow.add_child(vlbl)
		var bar := ProgressBar.new()
		bar.custom_minimum_size = Vector2(260, 9)
		bar.max_value = 100.0
		bar.value = 80.0
		bar.show_percentage = false
		nbox.add_child(nrow)
		nbox.add_child(bar)
		hvb.add_child(nbox)
		scene.hap_bars[nid] = bar
		scene.hap_val_labels[nid] = vlbl

	var htip_pill := PanelContainer.new()
	UITheme.style_panel(htip_pill, "hud_chip")
	scene.hap_tip_label = Label.new()
	scene.hap_tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.hap_tip_label.custom_minimum_size = Vector2(256, 0)
	scene.hap_tip_label.add_theme_font_size_override("font_size", 12)
	scene.hap_tip_label.add_theme_color_override("font_color", Color(0.75, 0.94, 1.0))
	htip_pill.add_child(scene.hap_tip_label)
	hvb.add_child(htip_pill)


static func _build_inspector(scene: TownScene, right_col: VBoxContainer) -> void:
	# --- 4. BUILDING INSPECTOR (Docked inside right_col under wave bar, hidden until click) ---
	scene.inspector_panel = PanelContainer.new()
	scene.inspector_panel.visible = false
	scene.inspector_panel.custom_minimum_size = Vector2(268, 0)
	scene.inspector_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(scene.inspector_panel, "hud_drawer")
	var ivb := VBoxContainer.new()
	ivb.add_theme_constant_override("separation", 6)

	var ihdr := HBoxContainer.new()
	ihdr.add_theme_constant_override("separation", 6)
	var icon_slot := PanelContainer.new()
	UITheme.style_panel(icon_slot, "hud_chip")
	scene.insp_icon = TextureRect.new()
	scene.insp_icon.custom_minimum_size = Vector2(26, 26)
	scene.insp_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scene.insp_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	scene.insp_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon_slot.add_child(scene.insp_icon)
	ihdr.add_child(icon_slot)

	scene.insp_title = Label.new()
	scene.insp_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.insp_title.add_theme_font_size_override("font_size", 14)
	scene.insp_title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
	ihdr.add_child(scene.insp_title)

	var iclose := Button.new()
	iclose.text = "×"
	iclose.custom_minimum_size = Vector2(24, 24)
	iclose.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(iclose, "hud_ghost")
	iclose.pressed.connect(scene._close_inspector)
	ihdr.add_child(iclose)
	ivb.add_child(ihdr)

	scene.insp_hp_bar = ProgressBar.new()
	scene.insp_hp_bar.custom_minimum_size = Vector2(0, 9)
	scene.insp_hp_bar.show_percentage = false
	ivb.add_child(scene.insp_hp_bar)

	scene.insp_stats = Label.new()
	scene.insp_stats.custom_minimum_size = Vector2(240, 0)
	scene.insp_stats.add_theme_font_size_override("font_size", 12)
	scene.insp_stats.add_theme_color_override("font_color", Color(0.75, 0.94, 1.0))
	scene.insp_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ivb.add_child(scene.insp_stats)

	var desc_pill := PanelContainer.new()
	UITheme.style_panel(desc_pill, "hud_chip")
	scene.insp_desc = Label.new()
	scene.insp_desc.custom_minimum_size = Vector2(232, 0)
	scene.insp_desc.add_theme_font_size_override("font_size", 12)
	scene.insp_desc.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
	scene.insp_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_pill.add_child(scene.insp_desc)
	ivb.add_child(desc_pill)

	scene.insp_crop_box = VBoxContainer.new()
	scene.insp_crop_box.visible = false
	scene.insp_crop_box.add_theme_constant_override("separation", 4)
	var crop_hdr_row := HBoxContainer.new()
	crop_hdr_row.add_theme_constant_override("separation", 4)
	scene.insp_crop_header = Label.new()
	scene.insp_crop_header.text = "种植作物："
	scene.insp_crop_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.insp_crop_header.add_theme_font_size_override("font_size", 12)
	scene.insp_crop_header.add_theme_color_override("font_color", Color(0.68, 0.98, 0.74))
	crop_hdr_row.add_child(scene.insp_crop_header)
	scene.insp_auto_crop_btn = Button.new()
	scene.insp_auto_crop_btn.text = "自动应季:开"
	scene.insp_auto_crop_btn.focus_mode = Control.FOCUS_NONE
	scene.insp_auto_crop_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(scene.insp_auto_crop_btn, "hud_btn_active")
	scene.insp_auto_crop_btn.pressed.connect(func() -> void:
		if scene.selected_building_id != -1:
			scene.toggle_farm_auto_crop(scene.selected_building_id)
	)
	crop_hdr_row.add_child(scene.insp_auto_crop_btn)
	scene.insp_crop_box.add_child(crop_hdr_row)

	var crop_grid := GridContainer.new()
	crop_grid.columns = 2
	crop_grid.add_theme_constant_override("h_separation", 4)
	crop_grid.add_theme_constant_override("v_separation", 4)
	for cid in GameData.SEASONAL_CROP_ORDER:
		var cdef: Dictionary = GameData.SEASONAL_CROPS[cid]
		var cbtn := Button.new()
		cbtn.text = "%s(%s)" % [str(cdef["name"]), str(cdef["season_label"]).left(1)]
		cbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cbtn.focus_mode = Control.FOCUS_NONE
		cbtn.add_theme_font_size_override("font_size", 11)
		UITheme.style_button(cbtn, "hud_btn")
		var crop_key := cid
		cbtn.pressed.connect(func() -> void:
			if scene.selected_building_id != -1:
				scene.set_farm_crop(scene.selected_building_id, crop_key, true)
		)
		crop_grid.add_child(cbtn)
		scene.insp_crop_buttons[cid] = cbtn
	scene.insp_crop_box.add_child(crop_grid)
	ivb.add_child(scene.insp_crop_box)

	scene.insp_action_btn = Button.new()
	scene.insp_action_btn.visible = false
	scene.insp_action_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(scene.insp_action_btn, "hud_btn_active")
	scene.insp_action_btn.pressed.connect(scene._on_inspector_action)
	ivb.add_child(scene.insp_action_btn)

	scene.insp_target_btn = Button.new()
	scene.insp_target_btn.visible = false
	scene.insp_target_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(scene.insp_target_btn, "hud_btn")
	scene.insp_target_btn.pressed.connect(scene._cycle_selected_turret_target)
	ivb.add_child(scene.insp_target_btn)

	scene.insp_assign_box = VBoxContainer.new()
	scene.insp_assign_box.visible = false
	scene.insp_assign_box.add_theme_constant_override("separation", 4)
	var worker_pill := PanelContainer.new()
	UITheme.style_panel(worker_pill, "hud_chip")
	var worker_vb := VBoxContainer.new()
	worker_vb.add_theme_constant_override("separation", 2)
	scene.insp_worker_line1 = Label.new()
	scene.insp_worker_line1.custom_minimum_size = Vector2(232, 0)
	scene.insp_worker_line1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.insp_worker_line1.add_theme_font_size_override("font_size", 11)
	scene.insp_worker_line1.add_theme_color_override("font_color", Color(0.95, 0.92, 0.80))
	scene.insp_worker_line2 = Label.new()
	scene.insp_worker_line2.custom_minimum_size = Vector2(232, 0)
	scene.insp_worker_line2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.insp_worker_line2.add_theme_font_size_override("font_size", 11)
	scene.insp_worker_line2.add_theme_color_override("font_color", Color(0.62, 0.96, 0.76))
	worker_vb.add_child(scene.insp_worker_line1)
	worker_vb.add_child(scene.insp_worker_line2)
	worker_pill.add_child(worker_vb)
	scene.insp_assign_box.add_child(worker_pill)

	var assign_btn_row := HBoxContainer.new()
	assign_btn_row.add_theme_constant_override("separation", 4)
	scene.insp_assign_btn = Button.new()
	scene.insp_assign_btn.text = "指定镇民"
	scene.insp_assign_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.insp_assign_btn.focus_mode = Control.FOCUS_NONE
	scene.insp_assign_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(scene.insp_assign_btn, "hud_btn")
	scene.insp_assign_btn.pressed.connect(scene._on_toggle_assign_picker)
	scene.insp_auto_assign_btn = Button.new()
	scene.insp_auto_assign_btn.text = "恢复自动"
	scene.insp_auto_assign_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.insp_auto_assign_btn.focus_mode = Control.FOCUS_NONE
	scene.insp_auto_assign_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(scene.insp_auto_assign_btn, "hud_btn")
	scene.insp_auto_assign_btn.pressed.connect(func() -> void:
		if scene.selected_building_id != -1:
			scene.clear_building_assignment(scene.selected_building_id)
	)
	assign_btn_row.add_child(scene.insp_assign_btn)
	assign_btn_row.add_child(scene.insp_auto_assign_btn)
	scene.insp_assign_box.add_child(assign_btn_row)

	scene.insp_assign_picker_vb = VBoxContainer.new()
	scene.insp_assign_picker_vb.visible = false
	scene.insp_assign_picker_vb.add_theme_constant_override("separation", 3)
	scene.insp_assign_box.add_child(scene.insp_assign_picker_vb)

	scene.insp_assign_confirm_box = VBoxContainer.new()
	scene.insp_assign_confirm_box.visible = false
	scene.insp_assign_confirm_box.add_theme_constant_override("separation", 3)
	scene.insp_assign_confirm_lbl = Label.new()
	scene.insp_assign_confirm_lbl.custom_minimum_size = Vector2(232, 0)
	scene.insp_assign_confirm_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.insp_assign_confirm_lbl.add_theme_font_size_override("font_size", 11)
	scene.insp_assign_confirm_lbl.add_theme_color_override("font_color", Color(1.0, 0.78, 0.42))
	scene.insp_assign_confirm_box.add_child(scene.insp_assign_confirm_lbl)
	var conf_row := HBoxContainer.new()
	conf_row.add_theme_constant_override("separation", 4)
	var conf_ok := Button.new()
	conf_ok.text = "确认替换"
	conf_ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	conf_ok.focus_mode = Control.FOCUS_NONE
	conf_ok.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(conf_ok, "hud_btn_primary")
	conf_ok.pressed.connect(func() -> void:
		if scene.selected_building_id != -1 and scene._pending_assign_rid > 0:
			scene.assign_villager_to_building(scene._pending_assign_rid, scene.selected_building_id, true)
	)
	var conf_cancel := Button.new()
	conf_cancel.text = "取消"
	conf_cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	conf_cancel.focus_mode = Control.FOCUS_NONE
	conf_cancel.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(conf_cancel, "hud_btn")
	conf_cancel.pressed.connect(func() -> void:
		scene._pending_assign_rid = -1
		if scene.insp_assign_confirm_box != null:
			scene.insp_assign_confirm_box.visible = false
	)
	conf_row.add_child(conf_ok)
	conf_row.add_child(conf_cancel)
	scene.insp_assign_confirm_box.add_child(conf_row)
	scene.insp_assign_box.add_child(scene.insp_assign_confirm_box)

	ivb.add_child(scene.insp_assign_box)

	scene.insp_upgrade_btn = Button.new()
	scene.insp_upgrade_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(scene.insp_upgrade_btn, "hud_btn_primary")
	scene.insp_upgrade_btn.pressed.connect(scene._upgrade_selected_building)
	ivb.add_child(scene.insp_upgrade_btn)

	var ibtn_row := HBoxContainer.new()
	ibtn_row.add_theme_constant_override("separation", 6)
	scene.insp_repair_btn = Button.new()
	scene.insp_repair_btn.text = "修缮"
	scene.insp_repair_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.insp_repair_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(scene.insp_repair_btn, "hud_btn")
	scene.insp_repair_btn.pressed.connect(scene._repair_selected_building)
	scene.insp_demolish_btn = Button.new()
	scene.insp_demolish_btn.text = "拆除"
	scene.insp_demolish_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene.insp_demolish_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(scene.insp_demolish_btn, "hud_btn_danger")
	scene.insp_demolish_btn.pressed.connect(func() -> void:
		if scene.selected_building_id != -1:
			scene._demolish_building(scene.selected_building_id)
	)
	ibtn_row.add_child(scene.insp_repair_btn)
	ibtn_row.add_child(scene.insp_demolish_btn)
	ivb.add_child(ibtn_row)

	scene.inspector_panel.add_child(ivb)
	right_col.add_child(scene.inspector_panel)


static func _build_tooltips(scene: TownScene, root: Control) -> void:
	# --- 5. FLOATING TOOLTIP & ACTIVE BUILD STATUS CHIP ---
	scene.tooltip_panel = PanelContainer.new()
	scene.tooltip_panel.visible = false
	scene.tooltip_panel.anchor_left = 0.5
	scene.tooltip_panel.anchor_right = 0.5
	scene.tooltip_panel.anchor_top = 1.0
	scene.tooltip_panel.anchor_bottom = 1.0
	scene.tooltip_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	scene.tooltip_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	scene.tooltip_panel.offset_bottom = -96
	scene.tooltip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(scene.tooltip_panel, "hud_drawer")
	var tt_hb := HBoxContainer.new()
	tt_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tt_hb.add_theme_constant_override("separation", 10)
	var tt_icon_slot := PanelContainer.new()
	tt_icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(tt_icon_slot, "hud_chip")
	scene.tooltip_icon = TextureRect.new()
	scene.tooltip_icon.custom_minimum_size = Vector2(32, 32)
	scene.tooltip_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scene.tooltip_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	scene.tooltip_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	scene.tooltip_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tt_icon_slot.add_child(scene.tooltip_icon)
	tt_hb.add_child(tt_icon_slot)

	var tt_vb := VBoxContainer.new()
	tt_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tt_vb.add_theme_constant_override("separation", 2)
	scene.tooltip_title = Label.new()
	scene.tooltip_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scene.tooltip_title.add_theme_font_size_override("font_size", 14)
	scene.tooltip_title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
	scene.tooltip_cost = Label.new()
	scene.tooltip_cost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scene.tooltip_cost.add_theme_color_override("font_color", Color(0.68, 0.95, 1.0))
	scene.tooltip_cost.add_theme_font_size_override("font_size", 12)
	scene.tooltip_desc = Label.new()
	scene.tooltip_desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scene.tooltip_desc.add_theme_font_size_override("font_size", 12)
	scene.tooltip_desc.add_theme_color_override("font_color", Color(0.95, 0.92, 0.85))
	tt_vb.add_child(scene.tooltip_title)
	tt_vb.add_child(scene.tooltip_cost)
	tt_vb.add_child(scene.tooltip_desc)
	tt_hb.add_child(tt_vb)
	scene.tooltip_panel.add_child(tt_hb)
	root.add_child(scene.tooltip_panel)

	scene.build_active_chip = PanelContainer.new()
	scene.build_active_chip.visible = false
	scene.build_active_chip.anchor_left = 0.5
	scene.build_active_chip.anchor_right = 0.5
	scene.build_active_chip.anchor_top = 1.0
	scene.build_active_chip.anchor_bottom = 1.0
	scene.build_active_chip.grow_horizontal = Control.GROW_DIRECTION_BOTH
	scene.build_active_chip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	scene.build_active_chip.offset_bottom = -64
	scene.build_active_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(scene.build_active_chip, "hud_island")
	scene.build_active_label = Label.new()
	scene.build_active_label.add_theme_font_size_override("font_size", 12)
	scene.build_active_chip.add_child(scene.build_active_label)
	root.add_child(scene.build_active_chip)

	scene.surface_confirm_panel = PanelContainer.new()
	scene.surface_confirm_panel.visible = false
	scene.surface_confirm_panel.anchor_left = 0.5
	scene.surface_confirm_panel.anchor_right = 0.5
	scene.surface_confirm_panel.anchor_top = 1.0
	scene.surface_confirm_panel.anchor_bottom = 1.0
	scene.surface_confirm_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	scene.surface_confirm_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	scene.surface_confirm_panel.offset_bottom = -96
	scene.surface_confirm_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(scene.surface_confirm_panel, "hud_drawer")
	var sc_hb := HBoxContainer.new()
	sc_hb.add_theme_constant_override("separation", 8)
	scene.surface_confirm_label = Label.new()
	scene.surface_confirm_label.text = "确认拆除该地表？（不退还材料）"
	scene.surface_confirm_label.add_theme_font_size_override("font_size", 12)
	scene.surface_confirm_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.52))
	sc_hb.add_child(scene.surface_confirm_label)
	var sc_ok := Button.new()
	sc_ok.text = "确认拆除"
	sc_ok.focus_mode = Control.FOCUS_NONE
	sc_ok.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(sc_ok, "hud_btn_danger")
	sc_ok.pressed.connect(func() -> void:
		if scene.pending_demolish_surface_cell.x < 900000:
			var r: Dictionary = scene.remove_surface_at(scene.pending_demolish_surface_cell, true)
			if not bool(r.get("ok", false)) and not str(r.get("reason", "")).is_empty():
				scene.show_alert(str(r["reason"]), Color(1.0, 0.52, 0.38), 3.0)
	)
	var sc_cancel := Button.new()
	sc_cancel.text = "取消"
	sc_cancel.focus_mode = Control.FOCUS_NONE
	sc_cancel.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(sc_cancel, "hud_btn")
	sc_cancel.pressed.connect(func() -> void:
		scene.pending_demolish_surface_cell = Vector2i(999999, 999999)
		if scene.surface_confirm_panel != null:
			scene.surface_confirm_panel.visible = false
	)
	sc_hb.add_child(sc_ok)
	sc_hb.add_child(sc_cancel)
	scene.surface_confirm_panel.add_child(sc_hb)
	root.add_child(scene.surface_confirm_panel)
