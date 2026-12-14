## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: dialogs. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const PersistenceOps = preload("res://scripts/controller/persistence.gd")


static func _build_expedition_modal(scene: TownScene, ui_theme: Theme) -> void:
	scene.expedition_modal = ColorRect.new()
	scene.expedition_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.expedition_modal.color = Color(0.03, 0.02, 0.02, 0.68)
	scene.expedition_modal.visible = false
	scene.expedition_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	scene.expedition_modal.theme = ui_theme
	scene.modal_layer.add_child(scene.expedition_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.expedition_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(590, 0)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var hdr := HBoxContainer.new()
	var title := Label.new()
	title.text = "探险营地 — 派遣野外与洞窟探险队"
	UITheme.style_title_label(title, 22, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(close_btn, "compact_danger")
	close_btn.pressed.connect(func() -> void: scene.expedition_modal.visible = false)
	hdr.add_child(title)
	hdr.add_child(close_btn)
	vb.add_child(hdr)
	vb.add_child(UITheme.make_divider())

	var exp_hero_pill := PanelContainer.new()
	UITheme.style_panel(exp_hero_pill, "pill")
	scene.expedition_hero_bonus_label = Label.new()
	scene.expedition_hero_bonus_label.text = "队长「艾伦」Lv.1 指挥加成：速度 +0% · 战利品 +0% · 成功率 +0%"
	scene.expedition_hero_bonus_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scene.expedition_hero_bonus_label.add_theme_font_size_override("font_size", 12)
	scene.expedition_hero_bonus_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.50))
	exp_hero_pill.add_child(scene.expedition_hero_bonus_label)
	vb.add_child(exp_hero_pill)

	scene.expedition_list_box = VBoxContainer.new()
	scene.expedition_list_box.add_theme_constant_override("separation", 8)
	vb.add_child(scene.expedition_list_box)

	for exp_def in GameData.EXPEDITIONS:
		var row_panel := PanelContainer.new()
		UITheme.style_panel(row_panel, "card")
		var rhb := HBoxContainer.new()
		rhb.add_theme_constant_override("separation", 12)
		row_panel.add_child(rhb)

		var info_vb := VBoxContainer.new()
		info_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vb.add_theme_constant_override("separation", 3)
		var ename := Label.new()
		ename.text = "%s  [%s · %d秒]" % [exp_def["name"], exp_def["risk"], int(exp_def["duration"])]
		ename.add_theme_font_size_override("font_size", 15)
		ename.add_theme_color_override("font_color", Color(0.58, 0.96, 1.0))
		var edesc := Label.new()
		edesc.text = str(exp_def["desc"])
		edesc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		edesc.add_theme_font_size_override("font_size", 13)
		var ecost := Label.new()
		ecost.text = "消耗：%d 小麦, %d 水源" % [int(exp_def["cost_food"]), int(exp_def["cost_water"])]
		ecost.add_theme_font_size_override("font_size", 12)
		ecost.add_theme_color_override("font_color", Color(1.0, 0.84, 0.52))
		info_vb.add_child(ename)
		info_vb.add_child(edesc)
		info_vb.add_child(ecost)
		rhb.add_child(info_vb)

		var go_btn := Button.new()
		go_btn.text = "派遣小队"
		go_btn.focus_mode = Control.FOCUS_NONE
		go_btn.custom_minimum_size = Vector2(104, 44)
		UITheme.style_button(go_btn, "primary")
		var captured_exp: Dictionary = exp_def
		go_btn.pressed.connect(func() -> void: scene._launch_expedition(captured_exp))
		rhb.add_child(go_btn)

		scene.expedition_list_box.add_child(row_panel)


static func _build_pause_modal(scene: TownScene, ui_theme: Theme) -> void:
	scene.pause_modal = ColorRect.new()
	scene.pause_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.pause_modal.color = Color(0.03, 0.02, 0.02, 0.68)
	scene.pause_modal.visible = false
	scene.pause_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	scene.pause_modal.theme = ui_theme
	scene.modal_layer.add_child(scene.pause_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.pause_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(360, 0)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var title := Label.new()
	title.text = "边境营地菜单"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.style_title_label(title, 24, Color(1.0, 0.92, 0.48), 4)
	vb.add_child(title)
	vb.add_child(UITheme.make_divider())

	var resume_btn := Button.new()
	resume_btn.text = "继续游玩"
	resume_btn.custom_minimum_size = Vector2(0, 44)
	resume_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(resume_btn, "primary")
	resume_btn.pressed.connect(scene._toggle_pause_modal)
	vb.add_child(resume_btn)

	var save_btn := Button.new()
	save_btn.text = "立即保存进度"
	save_btn.custom_minimum_size = Vector2(0, 42)
	save_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(save_btn, "gold")
	save_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		var res: Dictionary = await PersistenceOps._save_and_report_failure(scene)
		if bool(res.get("ok", false)):
			scene.show_alert("拓荒进度已安全保存！", Color(0.45, 0.95, 0.65), 3.0)
			_toggle_pause_modal(scene)
		# 保存失败时不关闭菜单，保留本局状态，按钮可再次点击重试。
	)
	vb.add_child(save_btn)

	var ai_set_btn := Button.new()
	ai_set_btn.text = "本机模型与离线设置"
	ai_set_btn.custom_minimum_size = Vector2(0, 42)
	ai_set_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(ai_set_btn, "compact")
	ai_set_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		if scene.ai_settings_modal != null:
			scene.ai_settings_modal.open()
	)
	vb.add_child(ai_set_btn)

	if scene.ai_settings_modal == null:
		scene.ai_settings_modal = AiSettingsModal.new()
		scene.ai_settings_modal.build(scene, scene.modal_layer, ui_theme)

	var restart_btn := Button.new()
	restart_btn.text = "重新开局（新种子）"
	restart_btn.custom_minimum_size = Vector2(0, 42)
	restart_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(restart_btn, "wood")
	restart_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		scene.get_tree().paused = false
		GameData.pending_load_save = false
		scene.get_tree().change_scene_to_file("res://scenes/main.tscn")
	)
	vb.add_child(restart_btn)

	var title_btn := Button.new()
	title_btn.text = "保存并返回主菜单"
	title_btn.custom_minimum_size = Vector2(0, 42)
	title_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(title_btn, "danger")
	title_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		var res: Dictionary = await PersistenceOps._save_and_report_failure(scene)
		if not bool(res.get("ok", false)):
			# 没有写成功就不切场景，避免把上次成功的旧档当成这次的结果。
			return
		scene.get_tree().paused = false
		scene.get_tree().change_scene_to_file("res://scenes/title_screen.tscn")
	)
	vb.add_child(title_btn)


static func _build_help_modal(scene: TownScene, ui_theme: Theme) -> void:
	scene.help_modal = ColorRect.new()
	scene.help_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.help_modal.color = Color(0.03, 0.02, 0.02, 0.68)
	scene.help_modal.visible = false
	scene.help_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	scene.help_modal.theme = ui_theme
	scene.modal_layer.add_child(scene.help_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.help_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(580, 0)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var title := Label.new()
	title.text = "《像素边境小镇》无尽生存指南"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.style_title_label(title, 22, Color(1.0, 0.92, 0.48), 3)
	vb.add_child(title)
	vb.add_child(UITheme.make_divider())

	var body_card := PanelContainer.new()
	UITheme.style_panel(body_card, "card")
	var body := Label.new()
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override("font_size", 14)
	body.text = "1. 无尽程序化地图与四季天象：拖动视角探索无尽森林、河谷、高地与遗迹；春樱、夏风流萤、金秋枫叶与严冬飞雪随季节交替影响产出与城防。\n2. 英雄与驻军养成（快捷键 G）：边境队长「艾伦」与兵营卫兵可通过击敌与探险升级！建造【铁匠铺】可锻造升级英雄武器、护甲与全体卫兵军备，战时可按 [Q] 释放旋风斩、[E] 吹响战吼鼓舞全军与防御塔！\n3. 镇民生活需求与多阶产业链：\n  · 粮食链：麦田 → 风车磨坊 → 面包房  |  纺织链：牧羊场 → 织布坊 → 裁缝铺(御寒)\n  · 酿造链：果园 → 酿酒坊 → 边境酒馆  |  军工链：铁矿井 → 炼铁炉 → 铁匠铺\n4. 城墙与科技：选中【石墙】按住左键拖拽即可批量建造自动连接的城墙；建造【研究院】开启科技研发（快捷键 T）解锁高级防御塔与自动工坊！"
	body_card.add_child(body)
	vb.add_child(body_card)

	var ok_btn := Button.new()
	ok_btn.text = "我知道了！"
	ok_btn.custom_minimum_size = Vector2(180, 44)
	ok_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ok_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(ok_btn, "primary")
	ok_btn.pressed.connect(func() -> void: scene.help_modal.visible = false)
	vb.add_child(ok_btn)


static func _build_game_over_modal(scene: TownScene, ui_theme: Theme) -> void:
	scene.game_over_modal = ColorRect.new()
	scene.game_over_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.game_over_modal.color = Color(0.08, 0.02, 0.02, 0.78)
	scene.game_over_modal.visible = false
	scene.game_over_modal.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	scene.game_over_modal.theme = ui_theme
	scene.modal_layer.add_child(scene.game_over_modal)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.game_over_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(460, 0)
	UITheme.style_panel(card, "alert")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	card.add_child(vb)

	var title := Label.new()
	title.text = "小镇沦陷"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UITheme.style_title_label(title, 30, Color(1.0, 0.42, 0.34), 4)
	vb.add_child(title)
	vb.add_child(UITheme.make_divider())

	var sub := Label.new()
	sub.text = "所有边境拓荒者都已倒下，篝火渐渐熄灭在荒野寒风中……"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(sub)

	var stats_card := PanelContainer.new()
	UITheme.style_panel(stats_card, "card")
	scene.game_over_stats_label = Label.new()
	scene.game_over_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scene.game_over_stats_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.65))
	stats_card.add_child(scene.game_over_stats_label)
	vb.add_child(stats_card)

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_row.add_theme_constant_override("separation", 14)

	var retry_btn := Button.new()
	retry_btn.text = "重新拓荒"
	retry_btn.custom_minimum_size = Vector2(150, 44)
	retry_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(retry_btn, "primary")
	retry_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		GameData.pending_load_save = false
		scene.get_tree().change_scene_to_file("res://scenes/main.tscn")
	)
	btn_row.add_child(retry_btn)

	var menu_btn := Button.new()
	menu_btn.text = "返回主菜单"
	menu_btn.custom_minimum_size = Vector2(150, 44)
	menu_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(menu_btn, "wood")
	menu_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click")
		scene.get_tree().change_scene_to_file("res://scenes/title_screen.tscn")
	)
	btn_row.add_child(menu_btn)

	vb.add_child(btn_row)


static func _open_expedition_modal(scene: TownScene) -> void:
	SfxManager.play_sfx("click")
	if scene.expedition_hero_bonus_label != null:
		var hb := scene.get_hero_expedition_bonuses()
		scene.expedition_hero_bonus_label.text = "队长「%s」Lv.%d (武T%d/甲T%d) 指挥加成：探险速度 +%d%% · 战利品 +%d%% · 成功率 +%d%%" % [
			GameData.HERO_NAME,
			scene.hero_level,
			scene.hero_weapon_tier,
			scene.hero_armor_tier,
			int(round((float(hb["speed_mult"]) - 1.0) * 100.0)),
			int(round((float(hb["loot_mult"]) - 1.0) * 100.0)),
			int(round(float(hb["success_bonus"]) * 100.0)),
		]
	scene.expedition_modal.visible = true


static func _toggle_pause_modal(scene: TownScene) -> void:
	if scene.ai_settings_modal != null and scene.ai_settings_modal.is_open():
		scene.ai_settings_modal.close()
	SfxManager.play_sfx("click")
	scene.pause_modal.visible = not scene.pause_modal.visible
	scene.get_tree().paused = scene.pause_modal.visible
