## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: hud status. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- HUD & Modals Construction ---

static func _build_milestones(scene: TownScene, root: Control) -> void:
	if scene.is_headless_sim:
		return
	# --- 6C. BOTTOM-LEFT COMPACT MILESTONE CHIP + MINI HERO SKILL POD ---
	var bl_col := VBoxContainer.new()
	bl_col.anchor_left = 0.0
	bl_col.anchor_right = 0.0
	bl_col.anchor_top = 1.0
	bl_col.anchor_bottom = 1.0
	bl_col.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bl_col.offset_left = 12
	bl_col.offset_bottom = -12
	bl_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bl_col.add_theme_constant_override("separation", 6)
	root.add_child(bl_col)

	var m_panel := PanelContainer.new()
	m_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	m_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(m_panel, "hud_island")
	var m_vb := VBoxContainer.new()
	m_vb.add_theme_constant_override("separation", 4)

	scene.milestone_toggle_btn = Button.new()
	scene.milestone_toggle_btn.text = "★ 绝境立足 ▾"
	scene.milestone_toggle_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	scene.milestone_toggle_btn.focus_mode = Control.FOCUS_NONE
	scene.milestone_toggle_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.milestone_toggle_btn, "hud_ghost")
	scene.milestone_toggle_btn.add_theme_color_override("font_color", Color(1.0, 0.90, 0.46))
	scene.milestone_toggle_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		scene._milestone_expanded = not scene._milestone_expanded
		if scene.milestone_body_box != null:
			scene.milestone_body_box.visible = scene._milestone_expanded
		scene._update_milestone_ui()
	)
	m_vb.add_child(scene.milestone_toggle_btn)

	scene.milestone_body_box = VBoxContainer.new()
	scene.milestone_body_box.visible = false
	scene.milestone_body_box.add_theme_constant_override("separation", 3)
	scene.milestone_title = Label.new()
	scene.milestone_title.visible = false
	scene.milestone_desc = Label.new()
	scene.milestone_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.milestone_desc.custom_minimum_size = Vector2(228, 0)
	scene.milestone_desc.add_theme_font_size_override("font_size", 12)
	scene.milestone_desc.add_theme_color_override("font_color", Color(0.95, 0.92, 0.85))
	var m_rew_pill := PanelContainer.new()
	m_rew_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.style_panel(m_rew_pill, "hud_chip")
	scene.milestone_reward = Label.new()
	scene.milestone_reward.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.milestone_reward.custom_minimum_size = Vector2(216, 0)
	scene.milestone_reward.add_theme_font_size_override("font_size", 11)
	scene.milestone_reward.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
	m_rew_pill.add_child(scene.milestone_reward)
	scene.milestone_body_box.add_child(scene.milestone_title)
	scene.milestone_body_box.add_child(scene.milestone_desc)
	scene.milestone_body_box.add_child(m_rew_pill)
	m_vb.add_child(scene.milestone_body_box)
	m_panel.add_child(m_vb)
	bl_col.add_child(m_panel)

	scene.hero_skill_bar = PanelContainer.new()
	scene.hero_skill_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	scene.hero_skill_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(scene.hero_skill_bar, "hud_island")
	bl_col.add_child(scene.hero_skill_bar)

	var hsb := HBoxContainer.new()
	hsb.add_theme_constant_override("separation", 5)
	scene.hero_skill_bar.add_child(hsb)

	var hero_prof_btn := Button.new()
	hero_prof_btn.focus_mode = Control.FOCUS_NONE
	hero_prof_btn.custom_minimum_size = Vector2(92, 36)
	hero_prof_btn.tooltip_text = "打开英雄与驻防面板 [G]"
	UITheme.style_button(hero_prof_btn, "hud_ghost")
	hero_prof_btn.pressed.connect(func() -> void: scene._toggle_hero_garrison_modal())
	var hpb_hb := HBoxContainer.new()
	hpb_hb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hpb_hb.add_theme_constant_override("separation", 5)
	hpb_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hpb_icon := TextureRect.new()
	hpb_icon.texture = load("res://assets/sprites/portrait_hero.png")
	hpb_icon.custom_minimum_size = Vector2(26, 28)
	hpb_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hpb_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hpb_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	hpb_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hpb_hb.add_child(hpb_icon)
	var hpb_vb := VBoxContainer.new()
	hpb_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hpb_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	hpb_vb.add_theme_constant_override("separation", 2)
	hpb_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scene.hero_hud_lv_label = Label.new()
	scene.hero_hud_lv_label.text = "艾伦1"
	scene.hero_hud_lv_label.add_theme_font_size_override("font_size", 11)
	scene.hero_hud_lv_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
	scene.hero_hud_lv_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scene.hero_hud_hp_bar = ProgressBar.new()
	scene.hero_hud_hp_bar.custom_minimum_size = Vector2(56, 6)
	scene.hero_hud_hp_bar.show_percentage = false
	scene.hero_hud_hp_bar.value = 100.0
	scene.hero_hud_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hpb_vb.add_child(scene.hero_hud_lv_label)
	hpb_vb.add_child(scene.hero_hud_hp_bar)
	hpb_hb.add_child(hpb_vb)
	hero_prof_btn.add_child(hpb_hb)
	hsb.add_child(hero_prof_btn)
	scene.hero_btn = null

	scene.hero_ww_btn = Button.new()
	scene.hero_ww_btn.text = "Q"
	scene.hero_ww_btn.tooltip_text = "[Q] 旋风斩 · 范围斩击并击退附近敌人"
	scene.hero_ww_btn.icon = load("res://assets/sprites/icon_skill_whirlwind.png")
	scene.hero_ww_btn.expand_icon = true
	scene.hero_ww_btn.custom_minimum_size = Vector2(54, 36)
	scene.hero_ww_btn.focus_mode = Control.FOCUS_NONE
	scene.hero_ww_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.hero_ww_btn, "hud_btn_primary")
	scene.hero_ww_btn.pressed.connect(func() -> void: scene.cast_hero_whirlwind())
	hsb.add_child(scene.hero_ww_btn)

	scene.hero_wc_btn = Button.new()
	scene.hero_wc_btn.text = "E"
	scene.hero_wc_btn.tooltip_text = "[E] 战吼 · 鼓舞全镇卫兵与英雄提升攻速伤害"
	scene.hero_wc_btn.icon = load("res://assets/sprites/icon_skill_warcry.png")
	scene.hero_wc_btn.expand_icon = true
	scene.hero_wc_btn.custom_minimum_size = Vector2(54, 36)
	scene.hero_wc_btn.focus_mode = Control.FOCUS_NONE
	scene.hero_wc_btn.add_theme_font_size_override("font_size", 12)
	UITheme.style_button(scene.hero_wc_btn, "hud_btn_active")
	scene.hero_wc_btn.pressed.connect(func() -> void: scene.cast_hero_warcry())
	hsb.add_child(scene.hero_wc_btn)


static func _build_modals(scene: TownScene, ui_theme: Theme) -> void:
	if scene.is_headless_sim:
		return
	# --- MODAL LAYER ---
	scene.modal_layer = CanvasLayer.new()
	scene.modal_layer.layer = 20
	scene.modal_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	scene.add_child(scene.modal_layer)

	scene.tech_tree_modal = TechTreeModal.new()
	scene.tech_tree_modal.build(scene, scene.modal_layer, ui_theme)
	scene.hero_garrison_modal = HeroGarrisonModal.new()
	scene.hero_garrison_modal.build(scene, scene.modal_layer, ui_theme)
	scene.pastoral_modal = PastoralModal.new()
	scene.pastoral_modal.build(scene, scene.modal_layer, ui_theme)
	scene.noble_rank_modal = NobleRankModal.new()
	scene.noble_rank_modal.build(scene, scene.modal_layer, ui_theme)
	scene.caravan_market_modal = CaravanMarketModal.new()
	scene.caravan_market_modal.build(scene, scene.modal_layer, ui_theme)
	scene.event_inbox_modal = EventInboxModal.new()
	scene.event_inbox_modal.build(scene, scene.modal_layer, ui_theme)
	scene.landmark_modal = LandmarkModal.new()
	scene.landmark_modal.build(scene, scene.modal_layer, ui_theme)
	scene.pet_modal = PetModal.new()
	scene.pet_modal.build(scene, scene.modal_layer, ui_theme)
	scene.museum_modal = MuseumModal.new()
	scene.museum_modal.build(scene, scene.modal_layer, ui_theme)
	scene.cave_modal = CaveModal.new()
	scene.cave_modal.build(scene, scene.modal_layer, ui_theme)
	scene.outpost_modal = OutpostModal.new()
	scene.outpost_modal.build(scene, scene.modal_layer, ui_theme)
	scene._build_expedition_modal(ui_theme)
	scene._build_pause_modal(ui_theme)
	scene._build_help_modal(ui_theme)
	scene._build_game_over_modal(ui_theme)
