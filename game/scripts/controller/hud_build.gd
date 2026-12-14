## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: hud build. State belongs to the active scene only.
extends RefCounted
const HudStatus = preload("res://scripts/controller/hud_status.gd")
const HudPanels = preload("res://scripts/controller/hud_panels.gd")
const TownJournalModal = preload("res://scripts/town_journal_modal.gd")

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- HUD & Modals Construction ---

static func _make_hud_vsep() -> ColorRect:
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(1, 18)
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep.color = Color(0.56, 0.43, 0.25, 0.42)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sep


static func _make_res_inline(scene: TownScene, rkey: String, is_touch: bool, with_name: bool = false) -> HBoxContainer:
	var rbox := HBoxContainer.new()
	rbox.add_theme_constant_override("separation", 4)
	rbox.tooltip_text = GameData.get_resource_name(rkey)
	var icon := TextureRect.new()
	icon.texture = GameData.get_resource_icon(rkey)
	icon.custom_minimum_size = Vector2(17, 17)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	rbox.add_child(icon)
	if with_name:
		var nlbl := Label.new()
		nlbl.text = GameData.get_resource_name(rkey)
		nlbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nlbl.add_theme_font_size_override("font_size", 12)
		nlbl.add_theme_color_override("font_color", Color(0.84, 0.80, 0.72))
		rbox.add_child(nlbl)
	var lbl := Label.new()
	lbl.text = "0"
	lbl.custom_minimum_size = Vector2(22, 0)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if with_name else HORIZONTAL_ALIGNMENT_LEFT
	lbl.add_theme_font_size_override("font_size", 14 if is_touch else 13)
	rbox.add_child(lbl)
	scene.res_labels[rkey] = lbl
	return rbox


static func _set_build_drawer_open(scene: TownScene, is_open: bool) -> void:
	scene._build_drawer_open = is_open
	if scene.build_drawer != null:
		scene.build_drawer.visible = is_open
	if scene.build_toggle_btn != null:
		UITheme.style_button(scene.build_toggle_btn, "hud_btn_primary" if is_open else "hud_btn")
	if scene.tooltip_panel != null:
		scene.tooltip_panel.offset_bottom = -176 if is_open else -96
		if not is_open and scene.selected_build_id.is_empty() and scene.selected_surface_id.is_empty():
			scene.tooltip_panel.visible = false
	_update_build_active_chip(scene)


static func _update_build_active_chip(scene: TownScene) -> void:
	if scene.build_active_chip == null or scene.build_active_label == null:
		return
	if scene._build_drawer_open:
		scene.build_active_chip.visible = false
		return
	if scene.demolish_mode:
		scene.build_active_label.text = "拆除模式 · 左键拆建筑(退50%)或地表(需确认且不退料) · 右键/Esc退出"
		scene.build_active_label.add_theme_color_override("font_color", Color(1.0, 0.56, 0.48))
		scene.build_active_chip.visible = true
	elif not scene.selected_surface_id.is_empty() and SurfaceRules.is_valid_surface(scene.selected_surface_id):
		var sname := str(SurfaceRules.SURFACES[scene.selected_surface_id]["name"])
		scene.build_active_label.text = "铺设中：【%s】 · 拖拽拉线(最多20格) · 右键/Esc取消" % sname
		scene.build_active_label.add_theme_color_override("font_color", Color(0.68, 0.98, 0.72))
		scene.build_active_chip.visible = true
	elif not scene.selected_build_id.is_empty() and GameData.BUILDINGS.has(scene.selected_build_id):
		var bname := str(GameData.BUILDINGS[scene.selected_build_id]["name"])
		scene.build_active_label.text = "建造中：【%s】 · 左键放置 · [B]换建筑 · 右键/Esc取消" % bname
		scene.build_active_label.add_theme_color_override("font_color", Color(0.68, 0.98, 0.72))
		scene.build_active_chip.visible = true
	else:
		scene.build_active_chip.visible = false


static func _build_hud(scene: TownScene) -> void:
	var ui_theme := GameData.create_ui_theme()
	var is_touch := DisplayServer.is_touchscreen_available()

	scene.hud_layer = CanvasLayer.new()
	scene.hud_layer.layer = 10
	scene.add_child(scene.hud_layer)

	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.theme = ui_theme
	scene.hud_layer.add_child(root)

	_build_resources(scene, root, is_touch)
	var right_col := _build_time_controls(scene, root)
	HudPanels._build_alerts(scene, root)
	HudPanels._build_happiness(scene, root)
	HudPanels._build_inspector(scene, right_col)
	HudPanels._build_tooltips(scene, root)
	_build_drawer(scene, root)
	_build_dock(scene, root)
	HudStatus._build_milestones(scene, root)
	HudStatus._build_modals(scene, ui_theme)
	_build_town_journal(scene, ui_theme)


static func _build_town_journal(scene: TownScene, ui_theme: Theme) -> void:
	if scene.modal_layer == null:
		return
	var journal := TownJournalModal.new()
	journal.build(scene, scene.modal_layer, ui_theme)
	scene.set_meta("town_journal_modal", journal)


static func _toggle_town_journal(scene: TownScene) -> void:
	var journal: Variant = scene.get_meta("town_journal_modal", null)
	if journal == null:
		return
	if journal.is_open():
		SfxManager.play_sfx("click", 0.04, -3.0)
		journal.close()
		return
	if scene.is_game_over or scene._is_any_blocking_modal_open():
		return
	var tree: SceneTree = scene.get_tree()
	if tree != null and tree.paused:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	journal.open(0)


static func _build_resources(scene: TownScene, root: Control, is_touch: bool) -> void:
	# --- 1A. TOP-LEFT FLOATING RESOURCE ISLAND (Single slim translucent bar) ---
	var top_left_island := PanelContainer.new()
	top_left_island.anchor_left = 0.0
	top_left_island.anchor_right = 0.0
	top_left_island.anchor_top = 0.0
	top_left_island.anchor_bottom = 0.0
	top_left_island.offset_left = 12
	top_left_island.offset_top = 10
	top_left_island.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(top_left_island, "hud_island")
	root.add_child(top_left_island)

	var tl_hb := HBoxContainer.new()
	tl_hb.add_theme_constant_override("separation", 9)
	top_left_island.add_child(tl_hb)

	var primary_res := ["gold", "wood", "stone", "food", "water", "blueprint"]
	for rkey in primary_res:
		tl_hb.add_child(_make_res_inline(scene, rkey, is_touch, false))

	tl_hb.add_child(_make_hud_vsep())

	scene.pop_label = Label.new()
	scene.pop_label.text = "人 4/4"
	scene.pop_label.add_theme_font_size_override("font_size", 13)
	tl_hb.add_child(scene.pop_label)

	scene.happiness_btn = Button.new()
	scene.happiness_btn.text = "幸 80% ▾"
	scene.happiness_btn.focus_mode = Control.FOCUS_NONE
	scene.happiness_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.happiness_btn, "hud_ghost")
	scene.happiness_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		if scene.inventory_popover != null:
			scene.inventory_popover.visible = false
		if scene.happiness_panel != null:
			scene.happiness_panel.visible = not scene.happiness_panel.visible
			scene._refresh_happiness_panel()
	)
	tl_hb.add_child(scene.happiness_btn)
	scene.morale_label = null

	var inv_btn := Button.new()
	inv_btn.text = "仓库 ▾"
	inv_btn.focus_mode = Control.FOCUS_NONE
	inv_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(inv_btn, "hud_btn")
	inv_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		if scene.happiness_panel != null:
			scene.happiness_panel.visible = false
		if scene.quick_menu_popover != null:
			scene.quick_menu_popover.visible = false
		if scene.inventory_popover != null:
			scene.inventory_popover.visible = not scene.inventory_popover.visible
	)
	tl_hb.add_child(inv_btn)

	# --- 1B. SECONDARY INVENTORY POPOVER (10 processed/lifestyle resources) ---
	scene.inventory_popover = PanelContainer.new()
	scene.inventory_popover.visible = false
	scene.inventory_popover.z_index = 25
	scene.inventory_popover.anchor_left = 0.0
	scene.inventory_popover.anchor_top = 0.0
	scene.inventory_popover.offset_left = 12
	scene.inventory_popover.offset_top = 50
	scene.inventory_popover.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(scene.inventory_popover, "hud_drawer")
	root.add_child(scene.inventory_popover)

	var inv_vb := VBoxContainer.new()
	inv_vb.add_theme_constant_override("separation", 6)
	scene.inventory_popover.add_child(inv_vb)

	var inv_hdr := HBoxContainer.new()
	var inv_title := Label.new()
	inv_title.text = "加工与生活库存"
	inv_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inv_title.add_theme_font_size_override("font_size", 13)
	inv_title.add_theme_color_override("font_color", Color(1.0, 0.90, 0.54))
	var inv_close := Button.new()
	inv_close.text = "×"
	inv_close.custom_minimum_size = Vector2(22, 22)
	inv_close.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(inv_close, "hud_ghost")
	inv_close.pressed.connect(func() -> void: scene.inventory_popover.visible = false)
	inv_hdr.add_child(inv_title)
	inv_hdr.add_child(inv_close)
	inv_vb.add_child(inv_hdr)

	var inv_grid := GridContainer.new()
	inv_grid.columns = 2
	inv_grid.add_theme_constant_override("h_separation", 18)
	inv_grid.add_theme_constant_override("v_separation", 6)
	var extra_res := ["ore", "iron", "tools", "flour", "ration", "wool", "cloth", "clothes", "fruit", "ale"]
	for ekey in extra_res:
		var cell_row := _make_res_inline(scene, ekey, is_touch, true)
		cell_row.custom_minimum_size = Vector2(118, 0)
		inv_grid.add_child(cell_row)
	inv_vb.add_child(inv_grid)


static func _build_time_controls(scene: TownScene, root: Control) -> VBoxContainer:
	# --- 1C. TOP-RIGHT FLOATING TIME / SPEED / WAVE ISLAND ---
	var right_col := VBoxContainer.new()
	right_col.anchor_left = 1.0
	right_col.anchor_right = 1.0
	right_col.anchor_top = 0.0
	right_col.anchor_bottom = 0.0
	right_col.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	right_col.offset_right = -12
	right_col.offset_top = 10
	right_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_col.add_theme_constant_override("separation", 6)
	root.add_child(right_col)

	var top_right_island := PanelContainer.new()
	top_right_island.size_flags_horizontal = Control.SIZE_SHRINK_END
	top_right_island.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(top_right_island, "hud_island")
	right_col.add_child(top_right_island)

	var tr_hb := HBoxContainer.new()
	tr_hb.add_theme_constant_override("separation", 6)
	top_right_island.add_child(tr_hb)

	scene.time_label = Label.new()
	scene.time_label.text = "1年春 D1 昼"
	scene.time_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.62))
	scene.time_label.add_theme_font_size_override("font_size", 12)
	tr_hb.add_child(scene.time_label)

	tr_hb.add_child(_make_hud_vsep())

	var speed_box := HBoxContainer.new()
	speed_box.add_theme_constant_override("separation", 2)
	for sp_item in [["⏸", 0.0], ["1x", 1.0], ["2x", 2.0], ["3x", 3.0]]:
		var btn := Button.new()
		btn.text = str(sp_item[0])
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 12)
		UITheme.style_button(btn, "hud_ghost")
		var sp_val: float = float(sp_item[1])
		btn.pressed.connect(func() -> void: scene._set_time_scale(sp_val))
		speed_box.add_child(btn)
		scene.speed_buttons[sp_val] = btn
	tr_hb.add_child(speed_box)

	tr_hb.add_child(_make_hud_vsep())

	var gear_btn := Button.new()
	gear_btn.text = "⚙"
	gear_btn.focus_mode = Control.FOCUS_NONE
	gear_btn.add_theme_font_size_override("font_size", 15)
	UITheme.style_button(gear_btn, "hud_ghost")
	gear_btn.add_theme_color_override("font_color", Color(0.96, 0.90, 0.76, 1.0))
	gear_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		if scene.inventory_popover != null:
			scene.inventory_popover.visible = false
		if scene.happiness_panel != null:
			scene.happiness_panel.visible = false
		if scene.quick_menu_popover != null:
			scene.quick_menu_popover.visible = not scene.quick_menu_popover.visible
	)
	tr_hb.add_child(gear_btn)

	# Wave slim capsule directly under top-right island
	var wave_island := PanelContainer.new()
	wave_island.size_flags_horizontal = Control.SIZE_SHRINK_END
	wave_island.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(wave_island, "hud_island")
	right_col.add_child(wave_island)

	var wave_hb := HBoxContainer.new()
	wave_hb.add_theme_constant_override("separation", 8)
	wave_island.add_child(wave_hb)

	scene.status_badge_label = Label.new()
	scene.status_badge_label.text = "第1波 (52s)"
	scene.status_badge_label.add_theme_font_size_override("font_size", 12)
	scene.status_badge_label.add_theme_color_override("font_color", Color(0.68, 0.95, 0.78))
	wave_hb.add_child(scene.status_badge_label)

	scene.wave_call_btn = Button.new()
	scene.wave_call_btn.text = "迎敌+金"
	scene.wave_call_btn.focus_mode = Control.FOCUS_NONE
	scene.wave_call_btn.add_theme_font_size_override("font_size", 11)
	UITheme.style_button(scene.wave_call_btn, "hud_btn_active")
	scene.wave_call_btn.pressed.connect(scene.call_next_wave_early)
	wave_hb.add_child(scene.wave_call_btn)

	# Quick Menu Popover (Anchored directly beneath gear button, floating over wave bar!)
	scene.quick_menu_popover = PanelContainer.new()
	scene.quick_menu_popover.visible = false
	scene.quick_menu_popover.z_index = 25
	scene.quick_menu_popover.anchor_left = 1.0
	scene.quick_menu_popover.anchor_right = 1.0
	scene.quick_menu_popover.anchor_top = 0.0
	scene.quick_menu_popover.anchor_bottom = 0.0
	scene.quick_menu_popover.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	scene.quick_menu_popover.offset_right = -12
	scene.quick_menu_popover.offset_top = 50
	scene.quick_menu_popover.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(scene.quick_menu_popover, "hud_drawer")
	root.add_child(scene.quick_menu_popover)

	var qm_vb := VBoxContainer.new()
	qm_vb.add_theme_constant_override("separation", 5)
	scene.quick_menu_popover.add_child(qm_vb)

	var qm_row1 := HBoxContainer.new()
	qm_row1.add_theme_constant_override("separation", 5)
	scene.tax_btn = Button.new()
	scene.tax_btn.text = "税:平税"
	scene.tax_btn.focus_mode = Control.FOCUS_NONE
	scene.tax_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.tax_btn, "hud_btn")
	scene.tax_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		scene.tax_rate_index = (scene.tax_rate_index + 1) % GameData.TAX_RATES.size()
		var tcfg: Dictionary = GameData.TAX_RATES[scene.tax_rate_index]
		scene.show_alert("调整税率为【%s】：%s" % [tcfg["name"], tcfg["desc"]], Color(1.0, 0.9, 0.45), 3.0)
		scene._refresh_hud()
	)
	qm_row1.add_child(scene.tax_btn)

	var home_btn := Button.new()
	home_btn.text = "回城 [H]"
	home_btn.focus_mode = Control.FOCUS_NONE
	home_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(home_btn, "hud_btn")
	home_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.05, -4.0)
		scene.camera.position = scene.get_town_center_pos()
	)
	qm_row1.add_child(home_btn)

	scene.mute_btn = Button.new()
	scene.mute_btn.text = "音效"
	scene.mute_btn.focus_mode = Control.FOCUS_NONE
	scene.mute_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.mute_btn, "hud_btn")
	scene.mute_btn.pressed.connect(func() -> void:
		SfxManager.set_muted(not SfxManager.muted)
		scene.mute_btn.text = "静音" if SfxManager.muted else "音效"
		UITheme.style_button(scene.mute_btn, "hud_btn_danger" if SfxManager.muted else "hud_btn")
	)
	qm_row1.add_child(scene.mute_btn)
	qm_vb.add_child(qm_row1)

	var qm_row2 := HBoxContainer.new()
	qm_row2.add_theme_constant_override("separation", 5)
	var zoom_out_btn := Button.new()
	zoom_out_btn.text = "缩小 -"
	zoom_out_btn.focus_mode = Control.FOCUS_NONE
	zoom_out_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(zoom_out_btn, "hud_btn")
	zoom_out_btn.pressed.connect(func() -> void:
		var z := clampf(scene.camera.zoom.x * 0.85, 0.50, 1.65)
		scene.camera.zoom = Vector2(z, z)
	)
	qm_row2.add_child(zoom_out_btn)

	var zoom_in_btn := Button.new()
	zoom_in_btn.text = "放大 +"
	zoom_in_btn.focus_mode = Control.FOCUS_NONE
	zoom_in_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(zoom_in_btn, "hud_btn")
	zoom_in_btn.pressed.connect(func() -> void:
		var z := clampf(scene.camera.zoom.x * 1.18, 0.50, 1.65)
		scene.camera.zoom = Vector2(z, z)
	)
	qm_row2.add_child(zoom_in_btn)

	var help_btn := Button.new()
	help_btn.text = "指南"
	help_btn.focus_mode = Control.FOCUS_NONE
	help_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(help_btn, "hud_btn")
	help_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		scene.quick_menu_popover.visible = false
		scene.help_modal.visible = not scene.help_modal.visible
	)
	qm_row2.add_child(help_btn)

	var menu_btn := Button.new()
	menu_btn.text = "系统"
	menu_btn.focus_mode = Control.FOCUS_NONE
	menu_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(menu_btn, "hud_btn_active")
	menu_btn.pressed.connect(func() -> void:
		scene.quick_menu_popover.visible = false
		scene._toggle_pause_modal()
	)
	qm_row2.add_child(menu_btn)
	qm_vb.add_child(qm_row2)
	return right_col


static func _build_drawer(scene: TownScene, root: Control) -> void:
	# --- 6A. POP-UP BUILD DRAWER (Hidden by default; toggles via Build button or [B]) ---
	scene.build_drawer = PanelContainer.new()
	scene.build_drawer.visible = false
	scene.build_drawer.anchor_left = 0.5
	scene.build_drawer.anchor_right = 0.5
	scene.build_drawer.anchor_top = 1.0
	scene.build_drawer.anchor_bottom = 1.0
	scene.build_drawer.grow_horizontal = Control.GROW_DIRECTION_BOTH
	scene.build_drawer.grow_vertical = Control.GROW_DIRECTION_BEGIN
	scene.build_drawer.offset_bottom = -64
	scene.build_drawer.custom_minimum_size = Vector2(780, 0)
	scene.build_drawer.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(scene.build_drawer, "hud_drawer")
	root.add_child(scene.build_drawer)

	var bot_vb := VBoxContainer.new()
	bot_vb.add_theme_constant_override("separation", 6)
	scene.build_drawer.add_child(bot_vb)

	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 5)
	bot_vb.add_child(tab_row)

	for cat in GameData.CATEGORIES:
		var cid: String = str(cat["id"])
		var btn := Button.new()
		btn.text = str(cat["name"])
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 12)
		UITheme.style_button(btn, "hud_btn")
		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click")
			scene.selected_category = cid
			scene._refresh_build_bar()
		)
		tab_row.add_child(btn)
		scene.cat_buttons[cid] = btn

	var tab_spacer := Control.new()
	tab_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_row.add_child(tab_spacer)

	scene.demolish_btn = Button.new()
	scene.demolish_btn.text = "拆除(退50%)"
	scene.demolish_btn.focus_mode = Control.FOCUS_NONE
	scene.demolish_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.demolish_btn, "hud_btn")
	scene.demolish_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		scene.demolish_mode = not scene.demolish_mode
		if scene.demolish_mode:
			scene.selected_build_id = ""
			scene.tooltip_panel.visible = false
			_set_build_drawer_open(scene, false)
		scene._refresh_build_bar()
		_update_build_active_chip(scene)
	)
	tab_row.add_child(scene.demolish_btn)

	var cancel_btn := Button.new()
	cancel_btn.text = "取消"
	cancel_btn.focus_mode = Control.FOCUS_NONE
	cancel_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(cancel_btn, "hud_ghost")
	cancel_btn.pressed.connect(scene._clear_build_selection)
	tab_row.add_child(cancel_btn)

	var close_drawer_btn := Button.new()
	close_drawer_btn.text = "×"
	close_drawer_btn.custom_minimum_size = Vector2(24, 24)
	close_drawer_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(close_drawer_btn, "hud_ghost")
	close_drawer_btn.pressed.connect(func() -> void: _set_build_drawer_open(scene, false))
	tab_row.add_child(close_drawer_btn)

	var build_scroll := ScrollContainer.new()
	build_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	build_scroll.custom_minimum_size = Vector2(760, 58)
	bot_vb.add_child(build_scroll)

	scene.build_grid = HBoxContainer.new()
	scene.build_grid.add_theme_constant_override("separation", 6)
	build_scroll.add_child(scene.build_grid)


static func _build_dock(scene: TownScene, root: Control) -> void:
	# --- 6B. BOTTOM-CENTER COMPACT FLOATING ACTION DOCK ---
	var center_dock := PanelContainer.new()
	center_dock.anchor_left = 0.5
	center_dock.anchor_right = 0.5
	center_dock.anchor_top = 1.0
	center_dock.anchor_bottom = 1.0
	center_dock.grow_horizontal = Control.GROW_DIRECTION_BOTH
	center_dock.grow_vertical = Control.GROW_DIRECTION_BEGIN
	center_dock.offset_bottom = -12
	center_dock.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(center_dock, "hud_island")
	root.add_child(center_dock)

	var dock_hb := HBoxContainer.new()
	dock_hb.add_theme_constant_override("separation", 6)
	center_dock.add_child(dock_hb)

	scene.build_toggle_btn = Button.new()
	scene.build_toggle_btn.text = "建造 [B]"
	scene.build_toggle_btn.focus_mode = Control.FOCUS_NONE
	scene.build_toggle_btn.custom_minimum_size = Vector2(82, 32)
	scene.build_toggle_btn.add_theme_font_size_override("font_size", 13)
	UITheme.style_button(scene.build_toggle_btn, "hud_btn")
	scene.build_toggle_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		_set_build_drawer_open(scene, not scene._build_drawer_open)
	)
	dock_hb.add_child(scene.build_toggle_btn)

	dock_hb.add_child(_make_hud_vsep())

	scene.research_btn = Button.new()
	scene.research_btn.text = "科技"
	scene.research_btn.focus_mode = Control.FOCUS_NONE
	scene.research_btn.custom_minimum_size = Vector2(76, 32)
	scene.research_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.research_btn, "hud_btn")
	scene.research_btn.pressed.connect(func() -> void: scene._toggle_tech_tree_modal())
	dock_hb.add_child(scene.research_btn)

	scene.noble_rank_btn = Button.new()
	scene.noble_rank_btn.text = "村长·0★"
	scene.noble_rank_btn.icon = load("res://assets/sprites/icon_crown.png")
	scene.noble_rank_btn.expand_icon = true
	scene.noble_rank_btn.custom_minimum_size = Vector2(118, 32)
	scene.noble_rank_btn.focus_mode = Control.FOCUS_NONE
	scene.noble_rank_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.noble_rank_btn, "hud_btn")
	scene.noble_rank_btn.pressed.connect(scene._toggle_noble_rank_modal)
	dock_hb.add_child(scene.noble_rank_btn)

	scene.caravan_market_btn = Button.new()
	scene.caravan_market_btn.text = "集市"
	scene.caravan_market_btn.custom_minimum_size = Vector2(74, 32)
	scene.caravan_market_btn.focus_mode = Control.FOCUS_NONE
	scene.caravan_market_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.caravan_market_btn, "hud_btn")
	scene.caravan_market_btn.pressed.connect(func() -> void: scene._open_caravan_market_modal())
	dock_hb.add_child(scene.caravan_market_btn)

	scene.villagers_btn = Button.new()
	scene.villagers_btn.text = "镇民(4)"
	scene.villagers_btn.custom_minimum_size = Vector2(74, 32)
	scene.villagers_btn.focus_mode = Control.FOCUS_NONE
	scene.villagers_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.villagers_btn, "hud_btn")
	scene.villagers_btn.pressed.connect(func() -> void: scene._open_pastoral_modal(0))
	dock_hb.add_child(scene.villagers_btn)

	scene.commissions_btn = Button.new()
	scene.commissions_btn.text = "委托(3)"
	scene.commissions_btn.tooltip_text = "镇民委托告示 [N]"
	scene.commissions_btn.custom_minimum_size = Vector2(74, 32)
	scene.commissions_btn.focus_mode = Control.FOCUS_NONE
	scene.commissions_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.commissions_btn, "hud_btn")
	scene.commissions_btn.pressed.connect(func() -> void: scene._open_pastoral_modal(1))
	dock_hb.add_child(scene.commissions_btn)

	scene.inbox_btn = Button.new()
	scene.inbox_btn.text = "信箱"
	scene.inbox_btn.tooltip_text = "查看镇长信箱与来信历史"
	scene.inbox_btn.custom_minimum_size = Vector2(74, 32)
	scene.inbox_btn.focus_mode = Control.FOCUS_NONE
	scene.inbox_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.inbox_btn, "hud_btn")
	scene.inbox_btn.pressed.connect(func() -> void: scene._open_event_inbox_modal(0))
	dock_hb.add_child(scene.inbox_btn)

	var town_journal_btn := Button.new()
	town_journal_btn.name = "TownJournalButton"
	town_journal_btn.text = "镇务"
	town_journal_btn.tooltip_text = "晨报、居民记忆、理财课堂与镇务顾问 [J]"
	town_journal_btn.custom_minimum_size = Vector2(68, 32)
	town_journal_btn.focus_mode = Control.FOCUS_NONE
	town_journal_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(town_journal_btn, "hud_btn")
	town_journal_btn.pressed.connect(func() -> void: _toggle_town_journal(scene))
	dock_hb.add_child(town_journal_btn)

	scene.cave_resume_btn = Button.new()
	scene.cave_resume_btn.text = "继续探洞"
	scene.cave_resume_btn.tooltip_text = "打开当前地下矿洞行程或待领战利品"
	scene.cave_resume_btn.custom_minimum_size = Vector2(82, 32)
	scene.cave_resume_btn.focus_mode = Control.FOCUS_NONE
	scene.cave_resume_btn.visible = false
	scene.cave_resume_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.cave_resume_btn, "hud_btn_active")
	scene.cave_resume_btn.pressed.connect(func() -> void: scene.open_cave_modal())
	dock_hb.add_child(scene.cave_resume_btn)

	scene.outpost_btn = Button.new()
	scene.outpost_btn.text = "分镇"
	scene.outpost_btn.tooltip_text = "管理第一座分镇的库存、运输与驻民"
	scene.outpost_btn.custom_minimum_size = Vector2(68, 32)
	scene.outpost_btn.focus_mode = Control.FOCUS_NONE
	scene.outpost_btn.visible = false
	scene.outpost_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.outpost_btn, "hud_btn")
	scene.outpost_btn.pressed.connect(func() -> void: scene.open_outpost_modal())
	dock_hb.add_child(scene.outpost_btn)
