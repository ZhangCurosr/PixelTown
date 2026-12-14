class_name HeroGarrisonModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var forge_status_label: Label
var hero_lv_label: Label
var hero_xp_bar: ProgressBar
var hero_xp_label: Label
var hero_hp_bar: ProgressBar
var hero_hp_label: Label
var hero_stats_label: Label
var hero_exp_bonus_label: Label

var skill_ww_status: Label
var skill_ww_btn: Button
var skill_wc_status: Label
var skill_wc_btn: Button

var weapon_cur_label: Label
var weapon_next_label: Label
var weapon_cost_label: Label
var weapon_btn: Button

var armor_cur_label: Label
var armor_next_label: Label
var armor_cost_label: Label
var armor_btn: Button

var garrison_lv_label: Label
var garrison_xp_bar: ProgressBar
var garrison_xp_label: Label
var garrison_count_label: Label
var guard_gear_cur_label: Label
var guard_gear_next_label: Label
var guard_gear_cost_label: Label
var guard_gear_btn: Button


func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller

	modal_root = ColorRect.new()
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.74)
	modal_root.visible = false
	modal_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	modal_root.theme = ui_theme
	modal_layer.add_child(modal_root)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(960, 656)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 5)
	card.add_child(vb)

	# --- HEADER ---
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	var hdr_icon_slot := PanelContainer.new()
	UITheme.style_panel(hdr_icon_slot, "pill")
	var hdr_icon := TextureRect.new()
	hdr_icon.texture = load("res://assets/sprites/portrait_hero.png")
	hdr_icon.custom_minimum_size = Vector2(30, 30)
	hdr_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hdr_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hdr_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	hdr_icon_slot.add_child(hdr_icon)
	hdr.add_child(hdr_icon_slot)

	var title := Label.new()
	title.text = "英雄与卫兵驻军 — 铁匠铺锻造养成"
	UITheme.style_title_label(title, 22, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var forge_pill := PanelContainer.new()
	UITheme.style_panel(forge_pill, "pill")
	forge_status_label = Label.new()
	forge_status_label.text = "铁匠铺未建造"
	forge_status_label.add_theme_font_size_override("font_size", 13)
	forge_status_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.42))
	forge_pill.add_child(forge_status_label)
	hdr.add_child(forge_pill)

	var focus_btn := Button.new()
	focus_btn.text = "定位英雄"
	focus_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(focus_btn, "compact")
	focus_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		controller.focus_camera_on_hero()
		close()
	)
	hdr.add_child(focus_btn)

	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(close_btn, "compact_danger")
	close_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		close()
	)
	hdr.add_child(close_btn)
	vb.add_child(hdr)
	vb.add_child(UITheme.make_divider())

	# --- BODY: 2 COLUMNS INSIDE SCROLL CONTAINER ---
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	var cols := HBoxContainer.new()
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 12)
	scroll.add_child(cols)

	# LEFT COLUMN: HERO PROFILE + STATS + ACTIVE ABILITIES
	var left_panel := PanelContainer.new()
	left_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_panel.custom_minimum_size = Vector2(410, 0)
	UITheme.style_panel(left_panel, "card")
	cols.add_child(left_panel)

	var lvb := VBoxContainer.new()
	lvb.add_theme_constant_override("separation", 8)
	left_panel.add_child(lvb)

	# Hero Portrait & Level Row
	var hero_top := HBoxContainer.new()
	hero_top.add_theme_constant_override("separation", 10)
	var portrait_slot := PanelContainer.new()
	UITheme.style_panel(portrait_slot, "stone")
	var portrait := TextureRect.new()
	portrait.texture = load("res://assets/sprites/portrait_hero.png")
	portrait.custom_minimum_size = Vector2(64, 72)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	portrait_slot.add_child(portrait)
	hero_top.add_child(portrait_slot)

	var hinfo := VBoxContainer.new()
	hinfo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hinfo.add_theme_constant_override("separation", 4)
	hero_lv_label = Label.new()
	hero_lv_label.text = "%s「%s」 · Lv.1/10" % [GameData.HERO_TITLE, GameData.HERO_NAME]
	UITheme.style_title_label(hero_lv_label, 17, Color(1.0, 0.92, 0.48), 2)
	hinfo.add_child(hero_lv_label)

	hero_hp_label = Label.new()
	hero_hp_label.text = "生命：220 / 220"
	hero_hp_label.add_theme_font_size_override("font_size", 12)
	hero_hp_label.add_theme_color_override("font_color", Color(0.58, 0.98, 0.68))
	hinfo.add_child(hero_hp_label)

	hero_hp_bar = ProgressBar.new()
	hero_hp_bar.custom_minimum_size = Vector2(0, 10)
	hero_hp_bar.show_percentage = false
	hinfo.add_child(hero_hp_bar)

	hero_xp_label = Label.new()
	hero_xp_label.text = "经验值：0 / 60"
	hero_xp_label.add_theme_font_size_override("font_size", 12)
	hero_xp_label.add_theme_color_override("font_color", Color(0.65, 0.92, 1.0))
	hinfo.add_child(hero_xp_label)

	hero_xp_bar = ProgressBar.new()
	hero_xp_bar.custom_minimum_size = Vector2(0, 10)
	hero_xp_bar.show_percentage = false
	hinfo.add_child(hero_xp_bar)
	hero_top.add_child(hinfo)
	lvb.add_child(hero_top)

	# Hero Computed Stats Pill
	var stats_pill := PanelContainer.new()
	UITheme.style_panel(stats_pill, "pill")
	hero_stats_label = Label.new()
	hero_stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hero_stats_label.add_theme_font_size_override("font_size", 13)
	hero_stats_label.add_theme_color_override("font_color", Color(0.96, 0.94, 0.86))
	stats_pill.add_child(hero_stats_label)
	lvb.add_child(stats_pill)

	var exp_pill := PanelContainer.new()
	UITheme.style_panel(exp_pill, "pill")
	hero_exp_bonus_label = Label.new()
	hero_exp_bonus_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hero_exp_bonus_label.add_theme_font_size_override("font_size", 12)
	hero_exp_bonus_label.add_theme_color_override("font_color", Color(0.62, 0.95, 1.0))
	exp_pill.add_child(hero_exp_bonus_label)
	lvb.add_child(exp_pill)

	lvb.add_child(UITheme.make_divider())

	var ab_hdr := Label.new()
	ab_hdr.text = "英雄主动战技 (城防与突围)"
	UITheme.style_title_label(ab_hdr, 15, Color(1.0, 0.88, 0.45), 2)
	lvb.add_child(ab_hdr)

	# Ability 1: Whirlwind
	var ww_def: Dictionary = GameData.HERO_ABILITIES["whirlwind"]
	var ww_card := _make_ability_card(ww_def, true)
	lvb.add_child(ww_card)

	# Ability 2: War Cry
	var wc_def: Dictionary = GameData.HERO_ABILITIES["warcry"]
	var wc_card := _make_ability_card(wc_def, false)
	lvb.add_child(wc_card)

	# RIGHT COLUMN: BLACKSMITH FORGE (HERO WEAPON, HERO ARMOR, GARRISON GUARDS)
	var right_vb := VBoxContainer.new()
	right_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vb.add_theme_constant_override("separation", 5)
	cols.add_child(right_vb)

	# Forge Card 1: Hero Weapon
	var w_card := PanelContainer.new()
	UITheme.style_panel(w_card, "card")
	var w_vb := VBoxContainer.new()
	w_vb.add_theme_constant_override("separation", 3)
	w_card.add_child(w_vb)
	var w_hdr := Label.new()
	w_hdr.text = "铁匠铺锻造 · 英雄武器"
	UITheme.style_title_label(w_hdr, 14, Color(0.70, 0.95, 1.0), 2)
	weapon_cur_label = Label.new()
	weapon_cur_label.add_theme_font_size_override("font_size", 12)
	weapon_cur_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.56))
	weapon_next_label = Label.new()
	weapon_next_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	weapon_next_label.add_theme_font_size_override("font_size", 11)
	weapon_next_label.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
	var w_row := HBoxContainer.new()
	w_row.add_theme_constant_override("separation", 8)
	weapon_cost_label = Label.new()
	weapon_cost_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	weapon_cost_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	weapon_cost_label.add_theme_font_size_override("font_size", 11)
	weapon_cost_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.50))
	weapon_btn = Button.new()
	weapon_btn.text = "锻造升级"
	weapon_btn.custom_minimum_size = Vector2(118, 30)
	weapon_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(weapon_btn, "gold")
	weapon_btn.pressed.connect(func() -> void:
		if controller.forge_upgrade("hero_weapon"):
			refresh()
	)
	w_row.add_child(weapon_cost_label)
	w_row.add_child(weapon_btn)
	w_vb.add_child(w_hdr)
	w_vb.add_child(weapon_cur_label)
	w_vb.add_child(weapon_next_label)
	w_vb.add_child(w_row)
	right_vb.add_child(w_card)

	# Forge Card 2: Hero Armor
	var a_card := PanelContainer.new()
	UITheme.style_panel(a_card, "card")
	var a_vb := VBoxContainer.new()
	a_vb.add_theme_constant_override("separation", 3)
	a_card.add_child(a_vb)
	var a_hdr := Label.new()
	a_hdr.text = "铁匠铺锻造 · 英雄护甲"
	UITheme.style_title_label(a_hdr, 14, Color(0.65, 0.98, 0.72), 2)
	armor_cur_label = Label.new()
	armor_cur_label.add_theme_font_size_override("font_size", 12)
	armor_cur_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.56))
	armor_next_label = Label.new()
	armor_next_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	armor_next_label.add_theme_font_size_override("font_size", 11)
	armor_next_label.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
	var a_row := HBoxContainer.new()
	a_row.add_theme_constant_override("separation", 8)
	armor_cost_label = Label.new()
	armor_cost_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	armor_cost_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	armor_cost_label.add_theme_font_size_override("font_size", 11)
	armor_cost_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.50))
	armor_btn = Button.new()
	armor_btn.text = "锻造升级"
	armor_btn.custom_minimum_size = Vector2(118, 30)
	armor_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(armor_btn, "gold")
	armor_btn.pressed.connect(func() -> void:
		if controller.forge_upgrade("hero_armor"):
			refresh()
	)
	a_row.add_child(armor_cost_label)
	a_row.add_child(armor_btn)
	a_vb.add_child(a_hdr)
	a_vb.add_child(armor_cur_label)
	a_vb.add_child(armor_next_label)
	a_vb.add_child(a_row)
	right_vb.add_child(a_card)

	# Forge Card 3: Garrison Guards Progression & Gear
	var g_card := PanelContainer.new()
	UITheme.style_panel(g_card, "card")
	var g_vb := VBoxContainer.new()
	g_vb.add_theme_constant_override("separation", 3)
	g_card.add_child(g_vb)

	var g_top := HBoxContainer.new()
	g_top.add_theme_constant_override("separation", 8)
	var g_icon := TextureRect.new()
	g_icon.texture = load("res://assets/sprites/unit_guard.png")
	g_icon.custom_minimum_size = Vector2(28, 34)
	g_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	g_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	g_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	g_top.add_child(g_icon)

	var g_hdr_vb := VBoxContainer.new()
	g_hdr_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	garrison_lv_label = Label.new()
	garrison_lv_label.text = "边境驻军卫兵 · Lv.1/10"
	UITheme.style_title_label(garrison_lv_label, 14, Color(0.60, 0.88, 1.0), 2)
	garrison_count_label = Label.new()
	garrison_count_label.text = "当前在编卫兵：0 名 (建造边境兵营招募)"
	garrison_count_label.add_theme_font_size_override("font_size", 11)
	garrison_count_label.add_theme_color_override("font_color", Color(0.84, 0.90, 0.96))
	g_hdr_vb.add_child(garrison_lv_label)
	g_hdr_vb.add_child(garrison_count_label)
	g_top.add_child(g_hdr_vb)
	g_vb.add_child(g_top)

	garrison_xp_label = Label.new()
	garrison_xp_label.text = "驻军经验：0 / 50"
	garrison_xp_label.add_theme_font_size_override("font_size", 11)
	garrison_xp_label.add_theme_color_override("font_color", Color(0.65, 0.92, 1.0))
	garrison_xp_bar = ProgressBar.new()
	garrison_xp_bar.custom_minimum_size = Vector2(0, 8)
	garrison_xp_bar.show_percentage = false
	g_vb.add_child(garrison_xp_label)
	g_vb.add_child(garrison_xp_bar)

	guard_gear_cur_label = Label.new()
	guard_gear_cur_label.add_theme_font_size_override("font_size", 12)
	guard_gear_cur_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.56))
	guard_gear_next_label = Label.new()
	guard_gear_next_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	guard_gear_next_label.add_theme_font_size_override("font_size", 11)
	guard_gear_next_label.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
	var g_row := HBoxContainer.new()
	g_row.add_theme_constant_override("separation", 8)
	guard_gear_cost_label = Label.new()
	guard_gear_cost_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	guard_gear_cost_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	guard_gear_cost_label.add_theme_font_size_override("font_size", 11)
	guard_gear_cost_label.add_theme_color_override("font_color", Color(1.0, 0.84, 0.50))
	guard_gear_btn = Button.new()
	guard_gear_btn.text = "升级卫兵装备"
	guard_gear_btn.custom_minimum_size = Vector2(118, 30)
	guard_gear_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(guard_gear_btn, "primary")
	guard_gear_btn.pressed.connect(func() -> void:
		if controller.forge_upgrade("guard_gear"):
			refresh()
	)
	g_row.add_child(guard_gear_cost_label)
	g_row.add_child(guard_gear_btn)

	g_vb.add_child(guard_gear_cur_label)
	g_vb.add_child(guard_gear_next_label)
	g_vb.add_child(g_row)
	right_vb.add_child(g_card)


func _make_ability_card(ab_def: Dictionary, is_whirlwind: bool) -> PanelContainer:
	var p := PanelContainer.new()
	UITheme.style_panel(p, "stone")
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	p.add_child(hb)

	var icon := TextureRect.new()
	icon.texture = load(str(ab_def["icon"]))
	icon.custom_minimum_size = Vector2(40, 40)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	hb.add_child(icon)

	var tvb := VBoxContainer.new()
	tvb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tvb.add_theme_constant_override("separation", 2)
	var t_lbl := Label.new()
	t_lbl.text = "[%s] %s (冷却 %ds)" % [str(ab_def["hotkey"]), str(ab_def["name"]), int(ab_def["cooldown"])]
	t_lbl.add_theme_font_size_override("font_size", 13)
	t_lbl.add_theme_color_override("font_color", Color(1.0, 0.94, 0.58))
	var d_lbl := Label.new()
	d_lbl.text = str(ab_def["desc"])
	d_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d_lbl.add_theme_font_size_override("font_size", 11)
	d_lbl.add_theme_color_override("font_color", Color(0.90, 0.88, 0.82))
	var s_lbl := Label.new()
	s_lbl.add_theme_font_size_override("font_size", 11)
	s_lbl.add_theme_color_override("font_color", Color(0.62, 0.96, 0.72))
	tvb.add_child(t_lbl)
	tvb.add_child(d_lbl)
	tvb.add_child(s_lbl)
	hb.add_child(tvb)

	var btn := Button.new()
	btn.text = "释放"
	btn.custom_minimum_size = Vector2(68, 36)
	btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(btn, "gold" if not is_whirlwind else "primary")
	if is_whirlwind:
		skill_ww_status = s_lbl
		skill_ww_btn = btn
		btn.pressed.connect(func() -> void:
			if controller.cast_hero_whirlwind():
				refresh()
		)
	else:
		skill_wc_status = s_lbl
		skill_wc_btn = btn
		btn.pressed.connect(func() -> void:
			if controller.cast_hero_warcry():
				refresh()
		)
	hb.add_child(btn)
	return p


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open() -> void:
	if modal_root == null:
		return
	modal_root.visible = true
	refresh()


func close() -> void:
	if modal_root != null:
		modal_root.visible = false


func refresh() -> void:
	if modal_root == null or not modal_root.visible or controller == null:
		return

	var has_bs: bool = controller.has_building_type("blacksmith")
	var bs_cnt: int = controller._count_buildings("blacksmith")
	if has_bs:
		forge_status_label.text = "铁匠铺已就绪 (%d 座) · 可锻造升级" % bs_cnt
		forge_status_label.add_theme_color_override("font_color", Color(0.58, 0.98, 0.68))
	else:
		forge_status_label.text = "未建铁匠铺 · 需先建造【铁匠铺】方可锻造"
		forge_status_label.add_theme_color_override("font_color", Color(1.0, 0.62, 0.36))

	# Hero Info
	var hlv: int = int(controller.hero_level)
	var hxp: int = int(controller.hero_xp)
	var hxp_need: int = GameData.get_hero_xp_needed(hlv)
	var st: Dictionary = controller.get_hero_stats()
	hero_lv_label.text = "%s「%s」 · Lv.%d / %d" % [GameData.HERO_TITLE, GameData.HERO_NAME, hlv, GameData.HERO_MAX_LEVEL]

	if controller.hero != null and is_instance_valid(controller.hero) and not controller.hero.is_downed:
		var chp: float = float(controller.hero.hp)
		var mhp: float = float(st["max_hp"])
		hero_hp_label.text = "生命：%d / %d (脱战回血 +%.1f/秒)" % [int(round(chp)), int(round(mhp)), 10.0 + float(st["regen_bonus"])]
		hero_hp_bar.max_value = maxf(1.0, mhp)
		hero_hp_bar.value = chp
	else:
		hero_hp_label.text = "重伤休整中：预计 %d 秒后重返战场" % int(ceil(maxf(0.0, float(controller.hero_respawn_timer))))
		hero_hp_bar.max_value = 100.0
		hero_hp_bar.value = 0.0

	if hxp_need <= 0:
		hero_xp_label.text = "经验值：已达满级 (MAX)"
		hero_xp_bar.max_value = 100.0
		hero_xp_bar.value = 100.0
	else:
		hero_xp_label.text = "经验值：%d / %d (击敌与探险获取)" % [hxp, hxp_need]
		hero_xp_bar.max_value = float(hxp_need)
		hero_xp_bar.value = float(hxp)

	var atk_per_sec := 1.0 / maxf(0.1, float(st["attack_interval"]))
	hero_stats_label.text = "攻击力：%d  ·  攻速：%.2f次/秒  ·  移速：%d\n护甲减伤：%d%%  ·  破甲：%d%%  ·  顺劈：%s" % [
		int(round(float(st["attack_damage"]))),
		atk_per_sec,
		int(round(float(st["move_speed"]))),
		int(round(float(st["damage_reduction"]) * 100.0)),
		int(round(float(st["armor_pen"]) * 100.0)),
		("%dpx" % int(st["cleave_radius"])) if float(st["cleave_radius"]) > 0.0 else "无",
	]

	var exp_b: Dictionary = controller.get_hero_expedition_bonuses()
	hero_exp_bonus_label.text = "探险队长光环：探险速度 +%d%% · 战利品 +%d%% · 成功率 +%d%% · 营救 +%d%%" % [
		int(round((float(exp_b["speed_mult"]) - 1.0) * 100.0)),
		int(round((float(exp_b["loot_mult"]) - 1.0) * 100.0)),
		int(round(float(exp_b["success_bonus"]) * 100.0)),
		int(round(float(exp_b["villager_bonus"]) * 100.0)),
	]

	# Abilities status
	var hero_alive: bool = controller.hero != null and is_instance_valid(controller.hero) and not controller.hero.is_downed
	var ww_cd: float = float(controller.hero_whirlwind_cd)
	if not hero_alive:
		skill_ww_status.text = "英雄休整中"
		skill_ww_btn.disabled = true
	elif ww_cd > 0.05:
		skill_ww_status.text = "冷却中：%.1fs" % ww_cd
		skill_ww_btn.disabled = true
	else:
		skill_ww_status.text = "就绪！(快捷键 Q)"
		skill_ww_btn.disabled = false

	var wc_cd: float = float(controller.hero_warcry_cd)
	var wc_buf: float = float(controller.hero_warcry_timer)
	if not hero_alive:
		skill_wc_status.text = "英雄休整中"
		skill_wc_btn.disabled = true
	elif wc_buf > 0.05:
		skill_wc_status.text = "战吼生效中：%.1fs (冷却 %.1fs)" % [wc_buf, wc_cd]
		skill_wc_btn.disabled = true
	elif wc_cd > 0.05:
		skill_wc_status.text = "冷却中：%.1fs" % wc_cd
		skill_wc_btn.disabled = true
	else:
		skill_wc_status.text = "就绪！(快捷键 E)"
		skill_wc_btn.disabled = false

	# Forge Track 1: Hero Weapon
	var wt: int = int(controller.hero_weapon_tier)
	var cur_w: Dictionary = GameData.get_hero_weapon_def(wt)
	weapon_cur_label.text = "当前武器：【%s】 (T%d/3)" % [str(cur_w["name"]), wt]
	if wt >= GameData.HERO_WEAPONS.size() - 1:
		weapon_next_label.text = "已锻造至最高传奇武器！" + str(cur_w["desc"])
		weapon_cost_label.text = "已满级"
		weapon_btn.text = "已满级"
		weapon_btn.disabled = true
	else:
		var nxt_w: Dictionary = GameData.get_hero_weapon_def(wt + 1)
		weapon_next_label.text = "下一阶：【%s】 — %s" % [str(nxt_w["name"]), str(nxt_w["desc"])]
		var chk_w: Dictionary = controller.can_forge_upgrade("hero_weapon")
		weapon_cost_label.text = "锻造消耗：" + controller._format_cost_full(nxt_w["cost"])
		weapon_btn.text = "锻造升级" if bool(chk_w["ok"]) else str(chk_w["reason"])
		weapon_btn.disabled = not bool(chk_w["ok"])

	# Forge Track 2: Hero Armor
	var at: int = int(controller.hero_armor_tier)
	var cur_a: Dictionary = GameData.get_hero_armor_def(at)
	armor_cur_label.text = "当前护甲：【%s】 (T%d/3)" % [str(cur_a["name"]), at]
	if at >= GameData.HERO_ARMORS.size() - 1:
		armor_next_label.text = "已锻造至最高传奇护甲！" + str(cur_a["desc"])
		armor_cost_label.text = "已满级"
		armor_btn.text = "已满级"
		armor_btn.disabled = true
	else:
		var nxt_a: Dictionary = GameData.get_hero_armor_def(at + 1)
		armor_next_label.text = "下一阶：【%s】 — %s" % [str(nxt_a["name"]), str(nxt_a["desc"])]
		var chk_a: Dictionary = controller.can_forge_upgrade("hero_armor")
		armor_cost_label.text = "锻造消耗：" + controller._format_cost_full(nxt_a["cost"])
		armor_btn.text = "锻造升级" if bool(chk_a["ok"]) else str(chk_a["reason"])
		armor_btn.disabled = not bool(chk_a["ok"])

	# Forge Track 3: Garrison Guards
	var glv: int = int(controller.garrison_level)
	var gxp: int = int(controller.garrison_xp)
	var gxp_need: int = GameData.get_garrison_xp_needed(glv)
	var gst: Dictionary = controller.get_guard_stats(1)
	garrison_lv_label.text = "边境驻军卫兵 · Lv.%d / %d" % [glv, GameData.GARRISON_MAX_LEVEL]
	garrison_count_label.text = "在编卫兵：%d 名 · Lv.1兵营单兵 生命%d / 攻击%d / 减伤%d%%" % [
		controller.guards.size(),
		int(round(float(gst["max_hp"]))),
		int(round(float(gst["attack_damage"]))),
		int(round(float(gst["damage_reduction"]) * 100.0)),
	]
	if gxp_need <= 0:
		garrison_xp_label.text = "驻军经验：已达满级 (MAX)"
		garrison_xp_bar.max_value = 100.0
		garrison_xp_bar.value = 100.0
	else:
		garrison_xp_label.text = "驻军经验：%d / %d (提升全体卫兵生命/攻击/移速)" % [gxp, gxp_need]
		garrison_xp_bar.max_value = float(gxp_need)
		garrison_xp_bar.value = float(gxp)

	var gt: int = int(controller.guard_gear_tier)
	var cur_g: Dictionary = GameData.get_guard_gear_def(gt)
	guard_gear_cur_label.text = "当前卫兵军备：【%s】 (T%d/3)" % [str(cur_g["name"]), gt]
	if gt >= GameData.GUARD_GEAR_TIERS.size() - 1:
		guard_gear_next_label.text = "全体卫兵已装备最高级军备！" + str(cur_g["desc"])
		guard_gear_cost_label.text = "已满级"
		guard_gear_btn.text = "已满级"
		guard_gear_btn.disabled = true
	else:
		var nxt_g: Dictionary = GameData.get_guard_gear_def(gt + 1)
		guard_gear_next_label.text = "下一阶：【%s】 — %s" % [str(nxt_g["name"]), str(nxt_g["desc"])]
		var chk_g: Dictionary = controller.can_forge_upgrade("guard_gear")
		guard_gear_cost_label.text = "锻造消耗：" + controller._format_cost_full(nxt_g["cost"])
		guard_gear_btn.text = "升级卫兵装备" if bool(chk_g["ok"]) else str(chk_g["reason"])
		guard_gear_btn.disabled = not bool(chk_g["ok"])
