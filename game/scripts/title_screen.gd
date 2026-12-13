extends Control

@onready var main_card: PanelContainer = $CenterWrap/MainCard
@onready var continue_btn: Button = $CenterWrap/MainCard/VBox/BtnRow/ContinueBtn
@onready var new_game_btn: Button = $CenterWrap/MainCard/VBox/BtnRow/NewGameBtn
@onready var mute_btn: Button = $TopRightWrap/MuteBtn
@onready var title_label: Label = $CenterWrap/MainCard/VBox/TitleLabel
@onready var sub_ribbon: PanelContainer = $CenterWrap/MainCard/VBox/SubRibbon
@onready var sub_label: Label = $CenterWrap/MainCard/VBox/SubRibbon/SubLabel
@onready var tips_pill: PanelContainer = $CenterWrap/MainCard/VBox/TipsPill
@onready var tips_label: Label = $CenterWrap/MainCard/VBox/TipsPill/TipsLabel
@onready var main_vbox: VBoxContainer = $CenterWrap/MainCard/VBox

var diff_buttons: Array[Button] = []
var diff_desc_label: Label


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	theme = GameData.create_ui_theme()
	if PillowfortGamepad != null:
		PillowfortGamepad.clear_controls()

	UITheme.style_panel(main_card, "title")
	UITheme.style_panel(sub_ribbon, "ribbon")
	UITheme.style_panel(tips_pill, "pill")
	UITheme.style_button(new_game_btn, "primary")
	UITheme.style_button(continue_btn, "gold")
	UITheme.style_button(mute_btn, "wood")

	# Insert ornate pixel divider below the subtitle ribbon
	var ribbon_idx := sub_ribbon.get_index()
	var div := UITheme.make_divider()
	main_vbox.add_child(div)
	main_vbox.move_child(div, ribbon_idx + 1)

	new_game_btn.pressed.connect(_on_new_game)
	continue_btn.pressed.connect(_on_continue_game)
	mute_btn.pressed.connect(_on_toggle_mute)

	continue_btn.disabled = true
	continue_btn.text = "检查存档..."

	sub_label.text = "无尽程序化边境 · 多阶生产链经营 · 战术塔防生存"

	_build_difficulty_selector()

	if DisplayServer.is_touchscreen_available():
		new_game_btn.custom_minimum_size = Vector2(200, 68)
		continue_btn.custom_minimum_size = Vector2(200, 68)
		mute_btn.custom_minimum_size = Vector2(124, 52)
		tips_label.text = "单指拖拽探索无尽地图 · 磨坊面包/炼铁军工/金币税收 · 箭塔/冰霜/迫击炮/修理站协同御敌！"
	else:
		tips_label.text = "WASD/右键拖拽探索无尽边境 · 麦田→磨坊→面包房 · 铁矿→炼铁→铁匠铺 · 战术塔防抵御攻城兽潮！"

	_update_mute_text()
	_check_save_async()


func _build_difficulty_selector() -> void:
	var diff_card := PanelContainer.new()
	UITheme.style_panel(diff_card, "card")

	var diff_wrap := VBoxContainer.new()
	diff_wrap.add_theme_constant_override("separation", 8)
	diff_card.add_child(diff_wrap)

	var diff_row := HBoxContainer.new()
	diff_row.alignment = BoxContainer.ALIGNMENT_CENTER
	diff_row.add_theme_constant_override("separation", 10)

	var lbl := Label.new()
	lbl.text = "拓荒难度"
	lbl.add_theme_font_size_override("font_size", 15)
	lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.52))
	diff_row.add_child(lbl)

	for d in GameData.DIFFICULTIES:
		var did: int = int(d["id"])
		var btn := Button.new()
		btn.text = str(d["name"])
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(116, 38)
		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click")
			GameData.selected_difficulty = did
			_refresh_diff_ui()
		)
		diff_row.add_child(btn)
		diff_buttons.append(btn)

	diff_desc_label = Label.new()
	diff_desc_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	diff_desc_label.add_theme_font_size_override("font_size", 13)
	diff_desc_label.add_theme_color_override("font_color", Color(0.86, 0.94, 0.84))
	diff_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	diff_wrap.add_child(diff_row)
	diff_wrap.add_child(diff_desc_label)

	# Insert right before BtnRow
	var btn_row_idx := main_vbox.get_node("BtnRow").get_index()
	main_vbox.add_child(diff_card)
	main_vbox.move_child(diff_card, btn_row_idx)
	_refresh_diff_ui()


func _refresh_diff_ui() -> void:
	for i in range(diff_buttons.size()):
		var b: Button = diff_buttons[i]
		UITheme.style_button(b, "pill_active" if i == GameData.selected_difficulty else "pill_inactive")
	var cfg: Dictionary = GameData.get_difficulty_cfg()
	if diff_desc_label != null:
		diff_desc_label.text = str(cfg["desc"])


func _check_save_async() -> void:
	var has_save: bool = await GameData.check_has_save()
	if not is_inside_tree():
		return
	if has_save:
		continue_btn.disabled = false
		continue_btn.text = "继续存档"
		UITheme.style_button(continue_btn, "gold")
	else:
		continue_btn.disabled = true
		continue_btn.text = "暂无存档"
		UITheme.style_button(continue_btn, "wood")


func _on_new_game() -> void:
	SfxManager.play_sfx("click")
	GameData.pending_load_save = false
	get_tree().change_scene_to_file("res://scenes/main.tscn")


func _on_continue_game() -> void:
	SfxManager.play_sfx("click")
	GameData.pending_load_save = true
	get_tree().change_scene_to_file("res://scenes/main.tscn")


func _on_toggle_mute() -> void:
	SfxManager.set_muted(not SfxManager.muted)
	SfxManager.play_sfx("click")
	_update_mute_text()


func _update_mute_text() -> void:
	if mute_btn != null:
		mute_btn.text = "音效: 关" if SfxManager.muted else "音效: 开"
		UITheme.style_button(mute_btn, "danger" if SfxManager.muted else "wood")
