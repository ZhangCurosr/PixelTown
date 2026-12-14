class_name PastoralModal
extends RefCounted

const DialogueTask = preload("res://intelligence/tasks/dialogue.gd")
const AiRuntime = preload("res://app/ai_runtime.gd")

var controller: Node
var modal_root: ColorRect
var active_tab: int = 0 # 0=镇民名录与送礼, 1=镇民委托告示, 2=四季作物仓, 3=节日日历
var selected_villager_name: String = ""
var selected_resident_id: int = 0
var roster_scroll: ScrollContainer
var museum_entry_btn: Button
var _roster_btn_map: Dictionary = {}
var _roster_id_order: Array[int] = []
var _fest_confirm_pending: bool = false

var tab_buttons: Array[Button] = []
var tab_containers: Array[Control] = []

# Tab 0: Villager Roster & Gifting
var roster_list_vb: VBoxContainer
var detail_portrait_rect: TextureRect
var detail_name_lbl: Label
var detail_trait_lbl: Label
var detail_bond_lbl: Label
var detail_bond_bar: ProgressBar
var detail_perk_lbl: Label
var detail_pref_lbl: Label
var detail_limit_lbl: Label
var detail_quote_lbl: Label
var detail_family_stage_lbl: Label
var detail_family_links_flow: HFlowContainer
var detail_memories_lbl: Label
var gift_grid: GridContainer
var chat_input: LineEdit
var chat_ask_btn: Button
var chat_cancel_btn: Button
var chat_status_lbl: Label
var chat_reply_lbl: Label
var dialogue_task: DialogueTask = DialogueTask.new()
var _active_chat_req_id: String = ""
var _chat_resident_id: int = 0

# Tab 1: Commissions
var comm_summary_lbl: Label
var comm_refresh_btn: Button
var comm_list_vb: VBoxContainer

# Tab 2: Seasonal Crop Granary
var granary_season_lbl: Label
var granary_grid: GridContainer

# Tab 3: Festival Calendar
var fest_header_lbl: Label
var fest_list_vb: VBoxContainer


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
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(960, 620)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	card.add_child(vb)

	# --- HEADER ---
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	var hdr_icon_slot := PanelContainer.new()
	UITheme.style_panel(hdr_icon_slot, "pill")
	var hdr_icon := TextureRect.new()
	hdr_icon.texture = load("res://assets/sprites/bld_notice_board.png")
	hdr_icon.custom_minimum_size = Vector2(30, 30)
	hdr_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hdr_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hdr_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	hdr_icon_slot.add_child(hdr_icon)
	hdr.add_child(hdr_icon_slot)

	var title := Label.new()
	title.text = "小镇民生 · 镇民羁绊、委托与季作"
	UITheme.style_title_label(title, 21, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	museum_entry_btn = Button.new()
	museum_entry_btn.text = "博物展柜 (0/6)"
	museum_entry_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(museum_entry_btn, "gold")
	museum_entry_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		close()
		if controller != null and controller.has_method("open_museum_modal"):
			controller.open_museum_modal()
	)
	hdr.add_child(museum_entry_btn)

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

	# --- TABS ---
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 8)
	var tab_names := ["镇民名录与送礼", "镇民委托告示", "四季作物仓", "节日日历"]
	for idx in range(tab_names.size()):
		var tbtn := Button.new()
		tbtn.text = tab_names[idx]
		tbtn.focus_mode = Control.FOCUS_NONE
		UITheme.style_button(tbtn, "tab_active" if idx == 0 else "tab_inactive")
		var tab_i := idx
		tbtn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click", 0.04, -3.0)
			_switch_tab(tab_i)
		)
		tab_row.add_child(tbtn)
		tab_buttons.append(tbtn)
	vb.add_child(tab_row)
	vb.add_child(UITheme.make_divider())

	# --- BODY STACK ---
	var body_holder := Control.new()
	body_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(body_holder)

	var tab0 := _build_roster_tab()
	var tab1 := _build_commissions_tab()
	var tab2 := _build_granary_tab()
	var tab3 := _build_festivals_tab()
	for tc in [tab0, tab1, tab2, tab3]:
		tc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		body_holder.add_child(tc)
		tab_containers.append(tc)

	_switch_tab(0)


func _build_roster_tab() -> Control:
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)

	# Left: Villager Roster List
	var left_panel := PanelContainer.new()
	left_panel.custom_minimum_size = Vector2(310, 0)
	UITheme.style_panel(left_panel, "card")
	hbox.add_child(left_panel)

	var lvb := VBoxContainer.new()
	lvb.add_theme_constant_override("separation", 6)
	left_panel.add_child(lvb)

	var lhdr := Label.new()
	lhdr.text = "在籍镇民 (点击查看与送礼)"
	UITheme.style_title_label(lhdr, 14, Color(1.0, 0.90, 0.48), 2)
	lvb.add_child(lhdr)

	var lscroll := ScrollContainer.new()
	lscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lvb.add_child(lscroll)
	roster_scroll = lscroll

	roster_list_vb = VBoxContainer.new()
	roster_list_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	roster_list_vb.add_theme_constant_override("separation", 6)
	lscroll.add_child(roster_list_vb)

	# Right: Selected Villager Profile & Gift Shelf
	var right_panel := PanelContainer.new()
	right_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UITheme.style_panel(right_panel, "card")
	hbox.add_child(right_panel)

	var rvb := VBoxContainer.new()
	rvb.add_theme_constant_override("separation", 7)
	right_panel.add_child(rvb)

	var profile_hdr := HBoxContainer.new()
	profile_hdr.add_theme_constant_override("separation", 12)
	rvb.add_child(profile_hdr)

	var portrait_slot := PanelContainer.new()
	UITheme.style_panel(portrait_slot, "stone")
	detail_portrait_rect = TextureRect.new()
	detail_portrait_rect.custom_minimum_size = Vector2(88, 108)
	detail_portrait_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	detail_portrait_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	detail_portrait_rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	portrait_slot.add_child(detail_portrait_rect)
	profile_hdr.add_child(portrait_slot)

	var profile_right := VBoxContainer.new()
	profile_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	profile_right.add_theme_constant_override("separation", 6)
	profile_hdr.add_child(profile_right)

	var top_info := HBoxContainer.new()
	top_info.add_theme_constant_override("separation", 10)
	detail_name_lbl = Label.new()
	detail_name_lbl.text = "阿木"
	UITheme.style_title_label(detail_name_lbl, 19, Color(1.0, 0.92, 0.50), 2)
	detail_name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_info.add_child(detail_name_lbl)

	var limit_pill := PanelContainer.new()
	UITheme.style_panel(limit_pill, "pill")
	detail_limit_lbl = Label.new()
	detail_limit_lbl.text = "今日送礼：0/2"
	detail_limit_lbl.add_theme_font_size_override("font_size", 12)
	detail_limit_lbl.add_theme_color_override("font_color", Color(0.75, 0.94, 1.0))
	limit_pill.add_child(detail_limit_lbl)
	top_info.add_child(limit_pill)
	profile_right.add_child(top_info)

	detail_trait_lbl = Label.new()
	detail_trait_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_trait_lbl.add_theme_font_size_override("font_size", 13)
	detail_trait_lbl.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
	profile_right.add_child(detail_trait_lbl)

	var bond_row := HBoxContainer.new()
	bond_row.add_theme_constant_override("separation", 10)
	detail_bond_lbl = Label.new()
	detail_bond_lbl.text = "好感度：0/500 · 初识 ♡♡♡♡♡"
	detail_bond_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_bond_lbl.add_theme_font_size_override("font_size", 13)
	detail_bond_lbl.add_theme_color_override("font_color", Color(1.0, 0.68, 0.80))
	bond_row.add_child(detail_bond_lbl)
	profile_right.add_child(bond_row)

	detail_bond_bar = ProgressBar.new()
	detail_bond_bar.custom_minimum_size = Vector2(0, 12)
	detail_bond_bar.max_value = 500.0
	detail_bond_bar.value = 0.0
	detail_bond_bar.show_percentage = false
	profile_right.add_child(detail_bond_bar)

	var rscroll := ScrollContainer.new()
	rscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rscroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rvb.add_child(rscroll)

	var inner_rvb := VBoxContainer.new()
	inner_rvb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner_rvb.add_theme_constant_override("separation", 6)
	rscroll.add_child(inner_rvb)

	var perk_pill := PanelContainer.new()
	UITheme.style_panel(perk_pill, "pill")
	var perk_vb := VBoxContainer.new()
	perk_vb.add_theme_constant_override("separation", 3)
	detail_perk_lbl = Label.new()
	detail_perk_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_perk_lbl.add_theme_font_size_override("font_size", 12)
	detail_perk_lbl.add_theme_color_override("font_color", Color(0.58, 0.98, 0.68))
	detail_pref_lbl = Label.new()
	detail_pref_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_pref_lbl.add_theme_font_size_override("font_size", 12)
	detail_pref_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.56))
	perk_vb.add_child(detail_perk_lbl)
	perk_vb.add_child(detail_pref_lbl)
	perk_pill.add_child(perk_vb)
	inner_rvb.add_child(perk_pill)

	detail_quote_lbl = Label.new()
	detail_quote_lbl.text = "挑选一份农产或手作好礼赠予镇民，增进羁绊！"
	detail_quote_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_quote_lbl.add_theme_font_size_override("font_size", 12)
	detail_quote_lbl.add_theme_color_override("font_color", Color(0.75, 0.92, 1.0))
	inner_rvb.add_child(detail_quote_lbl)

	var family_pill := PanelContainer.new()
	UITheme.style_panel(family_pill, "pill")
	var fam_vb := VBoxContainer.new()
	fam_vb.add_theme_constant_override("separation", 4)
	var fam_hdr := Label.new()
	fam_hdr.text = "家人与往事"
	UITheme.style_title_label(fam_hdr, 13, Color(1.0, 0.88, 0.45), 1)
	fam_vb.add_child(fam_hdr)

	detail_family_stage_lbl = Label.new()
	detail_family_stage_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_family_stage_lbl.add_theme_font_size_override("font_size", 12)
	detail_family_stage_lbl.add_theme_color_override("font_color", Color(0.92, 0.96, 0.82))
	fam_vb.add_child(detail_family_stage_lbl)

	detail_family_links_flow = HFlowContainer.new()
	detail_family_links_flow.add_theme_constant_override("h_separation", 6)
	detail_family_links_flow.add_theme_constant_override("v_separation", 4)
	fam_vb.add_child(detail_family_links_flow)

	detail_memories_lbl = Label.new()
	detail_memories_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_memories_lbl.add_theme_font_size_override("font_size", 11)
	detail_memories_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.96))
	fam_vb.add_child(detail_memories_lbl)

	family_pill.add_child(fam_vb)
	inner_rvb.add_child(family_pill)

	var chat_pill := PanelContainer.new()
	UITheme.style_panel(chat_pill, "pill")
	var chat_vb := VBoxContainer.new()
	chat_vb.add_theme_constant_override("separation", 5)
	var chat_hdr := Label.new()
	chat_hdr.text = "交谈与近况"
	UITheme.style_title_label(chat_hdr, 13, Color(0.68, 0.92, 1.0), 1)
	chat_vb.add_child(chat_hdr)

	var chat_row := HBoxContainer.new()
	chat_row.add_theme_constant_override("separation", 6)
	chat_input = LineEdit.new()
	chat_input.placeholder_text = "问点什么（例：你为什么去河边？）"
	chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chat_input.text_submitted.connect(func(_txt: String) -> void:
		submit_resident_question(chat_input.text)
	)
	chat_row.add_child(chat_input)

	chat_ask_btn = Button.new()
	chat_ask_btn.text = "提问"
	chat_ask_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(chat_ask_btn, "primary")
	chat_ask_btn.pressed.connect(func() -> void:
		submit_resident_question(chat_input.text if chat_input != null else "")
	)
	chat_row.add_child(chat_ask_btn)

	chat_cancel_btn = Button.new()
	chat_cancel_btn.text = "取消"
	chat_cancel_btn.focus_mode = Control.FOCUS_NONE
	chat_cancel_btn.disabled = true
	UITheme.style_button(chat_cancel_btn, "compact")
	chat_cancel_btn.pressed.connect(func() -> void:
		cancel_resident_question()
	)
	chat_row.add_child(chat_cancel_btn)
	chat_vb.add_child(chat_row)

	chat_status_lbl = Label.new()
	chat_status_lbl.text = "就绪（默认本地响应）"
	chat_status_lbl.add_theme_font_size_override("font_size", 11)
	chat_status_lbl.add_theme_color_override("font_color", Color(0.75, 0.86, 0.96))
	chat_vb.add_child(chat_status_lbl)

	chat_reply_lbl = Label.new()
	chat_reply_lbl.text = ""
	chat_reply_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	chat_reply_lbl.add_theme_font_size_override("font_size", 12)
	chat_reply_lbl.add_theme_color_override("font_color", Color(0.96, 0.94, 0.86))
	chat_vb.add_child(chat_reply_lbl)

	chat_pill.add_child(chat_vb)
	inner_rvb.add_child(chat_pill)

	inner_rvb.add_child(UITheme.make_divider())

	var g_hdr := Label.new()
	g_hdr.text = "赠送礼物 (点击立即赠出 1 份)"
	UITheme.style_title_label(g_hdr, 14, Color(1.0, 0.88, 0.45), 2)
	inner_rvb.add_child(g_hdr)

	gift_grid = GridContainer.new()
	gift_grid.columns = 3
	gift_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gift_grid.add_theme_constant_override("h_separation", 8)
	gift_grid.add_theme_constant_override("v_separation", 8)
	inner_rvb.add_child(gift_grid)

	return hbox


func _build_commissions_tab() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)

	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 10)
	comm_summary_lbl = Label.new()
	comm_summary_lbl.text = "镇民告示牌：完成轮换委托可赚取金币、大幅提升镇民好感度与全镇幸福度！"
	comm_summary_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	comm_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	comm_summary_lbl.add_theme_font_size_override("font_size", 13)
	comm_summary_lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.84))
	top_bar.add_child(comm_summary_lbl)

	comm_refresh_btn = Button.new()
	comm_refresh_btn.text = "刷新委托 (5金币)"
	comm_refresh_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(comm_refresh_btn, "compact")
	comm_refresh_btn.pressed.connect(func() -> void:
		if controller.refresh_commissions_paid():
			refresh()
	)
	top_bar.add_child(comm_refresh_btn)
	vb.add_child(top_bar)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	comm_list_vb = VBoxContainer.new()
	comm_list_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	comm_list_vb.add_theme_constant_override("separation", 10)
	scroll.add_child(comm_list_vb)

	return vb


func _build_granary_tab() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)

	var season_pill := PanelContainer.new()
	UITheme.style_panel(season_pill, "pill")
	granary_season_lbl = Label.new()
	granary_season_lbl.text = "当前季节：春季"
	granary_season_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	granary_season_lbl.add_theme_font_size_override("font_size", 13)
	granary_season_lbl.add_theme_color_override("font_color", Color(0.76, 0.96, 0.80))
	season_pill.add_child(granary_season_lbl)
	vb.add_child(season_pill)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	granary_grid = GridContainer.new()
	granary_grid.columns = 2
	granary_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	granary_grid.add_theme_constant_override("h_separation", 10)
	granary_grid.add_theme_constant_override("v_separation", 10)
	scroll.add_child(granary_grid)

	return vb


func _build_festivals_tab() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)

	var hdr_pill := PanelContainer.new()
	UITheme.style_panel(hdr_pill, "pill")
	fest_header_lbl = Label.new()
	fest_header_lbl.text = "四季节日日历"
	fest_header_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	fest_header_lbl.add_theme_font_size_override("font_size", 13)
	fest_header_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.56))
	hdr_pill.add_child(fest_header_lbl)
	vb.add_child(hdr_pill)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	fest_list_vb = VBoxContainer.new()
	fest_list_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fest_list_vb.add_theme_constant_override("separation", 8)
	scroll.add_child(fest_list_vb)

	return vb


func _switch_tab(idx: int) -> void:
	_fest_confirm_pending = false
	active_tab = clampi(idx, 0, tab_containers.size() - 1)
	for i in range(tab_containers.size()):
		tab_containers[i].visible = (i == active_tab)
		UITheme.style_button(tab_buttons[i], "tab_active" if i == active_tab else "tab_inactive")
	refresh()


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open(tab_idx: int = 0, focus_villager: Node2D = null) -> void:
	if focus_villager != null and is_instance_valid(focus_villager):
		selected_villager_name = str(focus_villager.villager_name)
		selected_resident_id = int(focus_villager.resident_id)
	modal_root.visible = true
	_switch_tab(tab_idx)


func close() -> void:
	cancel_resident_question()
	if modal_root != null:
		modal_root.visible = false


func _make_hearts_str(bond_lv: int) -> String:
	var s := ""
	for i in range(5):
		s += "♥" if i < bond_lv else "♡"
	return s


func refresh() -> void:
	if modal_root == null or not modal_root.visible:
		return
	if museum_entry_btn != null and controller != null and controller.has_method("get_collection_summary"):
		var csum: Dictionary = controller.get_collection_summary()
		var b_cnt: int = int(csum.get("bag_total", 0))
		var b_tag: String = (" · 背包+%d" % b_cnt) if b_cnt > 0 else ""
		museum_entry_btn.text = "博物展柜 (%d/%d%s)" % [int(csum.get("donated", 0)), int(csum.get("total", 6)), b_tag]
	if active_tab == 0:
		_refresh_roster_tab()
	elif active_tab == 1:
		_refresh_commissions_tab()
	elif active_tab == 2:
		_refresh_granary_tab()
	else:
		_refresh_festivals_tab()


func _get_selected_villager() -> Node2D:
	var valid_list: Array[Node2D] = []
	for v in controller.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			valid_list.append(v)
	if valid_list.is_empty():
		return null
	if selected_resident_id > 0:
		for v in valid_list:
			if int(v.resident_id) == selected_resident_id:
				return v
		# The outpost list shares the selection. A main-town fallback would replace it.
		if controller.outpost_state.get("exists", false):
			for record in controller.outpost_state.get("residents", []):
				if record is Dictionary and int(record.get("resident_id", 0)) == selected_resident_id:
					return null
	for v in valid_list:
		if str(v.villager_name) == selected_villager_name:
			selected_resident_id = int(v.resident_id)
			return v
	selected_resident_id = int(valid_list[0].resident_id)
	selected_villager_name = str(valid_list[0].villager_name)
	return valid_list[0]


func _format_roster_job_progress(v: Node2D) -> String:
	var jtype: String = str(v.job_type)
	if ProfessionRules.is_tracked_job(jtype):
		var batches: int = int(v.job_xp.get(jtype, 0))
		var minfo: Dictionary = ProfessionRules.get_mastery_info(batches)
		if bool(minfo["is_max"]):
			return "%s·大师(%d批)" % [ProfessionRules.get_job_display_name(jtype), batches]
		return "%s·%s(%d批,差%d升)" % [ProfessionRules.get_job_display_name(jtype), str(minfo["title"]), batches, int(minfo["to_next"])]
	var max_b: int = 0
	for jk in ProfessionRules.TRACKED_JOBS:
		max_b = maxi(max_b, int(v.job_xp.get(jk, 0)))
	return "最高%d批" % max_b


func _refresh_roster_tab() -> void:
	var prev_scroll: int = roster_scroll.scroll_vertical if roster_scroll != null else 0
	var sel_v := _get_selected_villager()

	var current_villagers: Array[Node2D] = []
	var outpost_residents: Array = []
	var current_ids: Array[int] = []
	for v in controller.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		current_villagers.append(v)
		current_ids.append(int(v.resident_id))
	if controller.outpost_state is Dictionary and bool(controller.outpost_state.get("exists", false)):
		for ores in controller.outpost_state.get("residents", []):
			if ores is Dictionary:
				outpost_residents.append(ores)
				current_ids.append(-int((ores as Dictionary).get("resident_id", 0)))

	var need_rebuild: bool = (current_ids != _roster_id_order) or _roster_btn_map.is_empty()
	if need_rebuild:
		for child in roster_list_vb.get_children():
			child.queue_free()
		_roster_btn_map.clear()
		_roster_id_order = current_ids.duplicate()
		for v in current_villagers:
			var rid: int = int(v.resident_id)
			var vname_cap: String = str(v.villager_name)
			var btn := Button.new()
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.custom_minimum_size = Vector2(0, 62)
			btn.focus_mode = Control.FOCUS_NONE
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			btn.add_theme_font_size_override("font_size", 12)
			btn.pressed.connect(func() -> void:
				SfxManager.play_sfx("click", 0.04, -3.0)
				selected_resident_id = rid
				selected_villager_name = vname_cap
				detail_quote_lbl.text = "挑选一份农产或手作好礼赠予「%s」，增进羁绊！" % vname_cap
				_refresh_roster_tab()
			)
			roster_list_vb.add_child(btn)
			_roster_btn_map[rid] = btn
		for ores in outpost_residents:
			var orid: int = int((ores as Dictionary).get("resident_id", 0))
			var oname_cap: String = str((ores as Dictionary).get("name", ""))
			var obtn := Button.new()
			obtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			obtn.custom_minimum_size = Vector2(0, 56)
			obtn.focus_mode = Control.FOCUS_NONE
			obtn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			obtn.add_theme_font_size_override("font_size", 12)
			obtn.pressed.connect(func() -> void:
				SfxManager.play_sfx("click", 0.04, -3.0)
				selected_resident_id = orid
				selected_villager_name = oname_cap
				_refresh_roster_tab()
			)
			roster_list_vb.add_child(obtn)
			_roster_btn_map[orid] = obtn

	for ores in outpost_residents:
		var orid: int = int((ores as Dictionary).get("resident_id", 0))
		var obtn: Button = _roster_btn_map.get(orid, null)
		if obtn != null:
			var is_osel: bool = (selected_resident_id == orid)
			UITheme.style_button(obtn, "card_selected" if is_osel else "card")
			obtn.text = "#%d [驻分镇] %s · 好感 %d/500" % [orid, str((ores as Dictionary).get("name", "")), int((ores as Dictionary).get("affinity", 0))]

	for v in current_villagers:
		var rid: int = int(v.resident_id)
		var btn: Button = _roster_btn_map.get(rid, null)
		if btn == null:
			continue
		var vname: String = str(v.villager_name)
		var blv: int = v.get_bond_level()
		var tdef: Dictionary = ProfessionRules.get_talent_def(str(v.talent_id))
		var tname: String = str(tdef.get("name", "无"))
		var tjob: String = str(tdef.get("job_name", ""))
		var is_sel: bool = (sel_v == v)
		UITheme.style_button(btn, "card_selected" if is_sel else "card")
		var jtitle: String = "孩童" if v.is_child() else v.get_job_title()
		var prog_txt: String = _format_roster_job_progress(v)
		btn.icon = v.get_portrait_texture()
		btn.expand_icon = true
		btn.add_theme_constant_override("icon_max_width", 34)
		btn.text = "#%d [%s] %s · 天赋:%s(%s)\n%s · %s (好感 %d/500)" % [rid, jtitle, vname, tname, tjob, prog_txt, _make_hearts_str(blv), int(v.affinity)]

	if need_rebuild and roster_scroll != null:
		roster_scroll.set_deferred("scroll_vertical", prev_scroll)

	# Clear & rebuild right detail pane
	for child in gift_grid.get_children():
		child.queue_free()
	if detail_family_links_flow != null:
		for child in detail_family_links_flow.get_children():
			child.queue_free()

	var sel_outpost: Dictionary = {}
	for ores in outpost_residents:
		if int((ores as Dictionary).get("resident_id", 0)) == selected_resident_id:
			sel_outpost = ores
			break

	if not sel_outpost.is_empty():
		_render_outpost_resident_detail(sel_outpost)
		return

	if sel_v == null:
		detail_name_lbl.text = "暂无在籍镇民"
		detail_trait_lbl.text = ""
		detail_bond_lbl.text = ""
		detail_perk_lbl.text = ""
		detail_pref_lbl.text = ""
		if detail_family_stage_lbl != null:
			detail_family_stage_lbl.text = ""
		if detail_memories_lbl != null:
			detail_memories_lbl.text = ""
		return

	_refresh_family_detail_box(sel_v)
	_sync_dialogue_target(int(sel_v.resident_id))

	var tr: Dictionary = GameData.get_trait_by_id(str(sel_v.trait_id))
	var blv: int = sel_v.get_bond_level()
	var btitle: String = GameData.BOND_TITLES[clampi(blv, 0, GameData.BOND_TITLES.size() - 1)]
	var jtitle_sel: String = sel_v.get_job_title()
	var tdef_sel: Dictionary = ProfessionRules.get_talent_def(str(sel_v.talent_id))
	var tname_sel: String = str(tdef_sel.get("name", "无"))
	var tjob_sel: String = str(tdef_sel.get("job_name", ""))
	if detail_portrait_rect != null:
		detail_portrait_rect.texture = sel_v.get_portrait_texture()
	detail_name_lbl.text = "#%d [%s] %s · %s" % [int(sel_v.resident_id), jtitle_sel, str(sel_v.villager_name), str(tr["name"])]
	var xp_parts: Array[String] = []
	for jk in ProfessionRules.TRACKED_JOBS:
		var jb: int = int(sel_v.job_xp.get(jk, 0))
		var jmi: Dictionary = ProfessionRules.get_mastery_info(jb)
		var next_txt: String = "大师" if bool(jmi["is_max"]) else "%s(%d批,距升级%d)" % [str(jmi["title"]), jb, int(jmi["to_next"])]
		xp_parts.append("%s:%s" % [ProfessionRules.get_job_display_name(jk), next_txt])
	detail_trait_lbl.text = "性格：%s\n天赋：%s（适合%s +15%%） · 熟练：%s" % [str(tr["desc"]), tname_sel, tjob_sel, " | ".join(xp_parts)]
	detail_bond_lbl.text = "好感度：%d / 500 · %s  %s" % [int(sel_v.affinity), btitle, _make_hearts_str(blv)]
	detail_bond_bar.value = float(sel_v.affinity)
	detail_limit_lbl.text = "今日送礼：%d/2" % int(sel_v.gifts_today)
	detail_limit_lbl.add_theme_color_override("font_color", Color(0.62, 0.96, 0.72) if int(sel_v.gifts_today) < 2 else Color(1.0, 0.68, 0.45))

	var spd_pct := blv * 6
	var crit_pct := blv * 5
	var gift_note := "每日概率回礼已激活!" if blv >= 2 else "达 2♥ 解锁每日回礼"
	detail_perk_lbl.text = "羁绊加成：工作与移速 +%d%% · 采集暴击 +%d%% · %s" % [spd_pct, crit_pct, gift_note]

	var fav_names: PackedStringArray = []
	for fid in tr.get("favorites", []):
		fav_names.append(GameData.get_item_name(str(fid)))
	var like_names: PackedStringArray = []
	for lid in tr.get("likes", []):
		like_names.append(GameData.get_item_name(str(lid)))
	detail_pref_lbl.text = "挚爱：%s  |  喜欢：%s" % ["、".join(fav_names), "、".join(like_names)]

	var favs: Array = tr.get("favorites", [])
	var likes: Array = tr.get("likes", [])
	var can_gift_today := int(sel_v.gifts_today) < 2

	for item_id in GameData.GIFT_ITEM_IDS:
		var stock: int = controller.get_item_count(item_id)
		var iname: String = GameData.get_item_name(item_id)
		var tag := ""
		if favs.has(item_id):
			tag = " ★挚爱"
		elif likes.has(item_id):
			tag = " ♥喜欢"

		var gbtn := Button.new()
		gbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gbtn.custom_minimum_size = Vector2(0, 48)
		gbtn.focus_mode = Control.FOCUS_NONE
		gbtn.icon = GameData.get_item_icon(item_id)
		gbtn.expand_icon = true
		gbtn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		gbtn.text = "%s%s\n库存: %d" % [iname, tag, stock]
		gbtn.add_theme_font_size_override("font_size", 12)
		gbtn.disabled = (stock <= 0 or not can_gift_today)
		UITheme.style_button(gbtn, "gold" if (favs.has(item_id) and not gbtn.disabled) else "compact")
		var iid := item_id
		gbtn.pressed.connect(func() -> void:
			var res: Dictionary = controller.give_gift_to_villager(sel_v, iid)
			if bool(res.get("ok", false)):
				detail_quote_lbl.text = "「%s」%s — %s" % [str(sel_v.villager_name), str(res["label"]), str(res["quote"])]
				detail_quote_lbl.add_theme_color_override("font_color", res.get("color", Color(1.0, 0.85, 0.65)))
				_refresh_roster_tab()
		)
		gift_grid.add_child(gbtn)


func _refresh_family_detail_box(sel_v: Node2D) -> void:
	if detail_family_stage_lbl == null or detail_family_links_flow == null or detail_memories_lbl == null:
		return
	var rid: int = int(sel_v.resident_id)
	var fam: Dictionary = controller.family_state if controller.family_state is Dictionary else {}
	var cur_day: int = int(controller.total_days_survived)
	if sel_v.is_child():
		var left_days: int = maxi(1, Households.CHILD_ADULT_DAYS - (cur_day - int(sel_v.birth_day)))
		detail_family_stage_lbl.text = "阶段：孩童（约 %d 天后成年，当前不参与劳作）" % left_days
	else:
		var grief_until_d: int = int((fam.get("grief_until", {}) as Dictionary).get(str(rid), 0))
		if grief_until_d >= cur_day:
			detail_family_stage_lbl.text = "阶段：成年 · 悼念亡故伴侣中（娱乐 -5）"
		else:
			detail_family_stage_lbl.text = "阶段：成年"

	var live_map: Dictionary = {}
	for v in controller.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			live_map[int(v.resident_id)] = v
	_populate_family_links_for_rid(rid, fam, live_map)
	_refresh_family_memories_label(rid, fam)


func _refresh_family_memories_label(rid: int, fam: Dictionary) -> void:
	if detail_memories_lbl == null:
		return
	var raw_mems: Array = (fam.get("memories", {}) as Dictionary).get(str(rid), [])
	if raw_mems.is_empty():
		detail_memories_lbl.text = "往事：暂无重要记录"
		return
	var lines: PackedStringArray = []
	for item in raw_mems:
		if item is Dictionary:
			lines.append("• " + Households.format_memory_line(fam, item))
	detail_memories_lbl.text = "往事（最多记 %d 条）：\n%s" % [Households.MEMORY_CAP, "\n".join(lines)]


func _render_outpost_resident_detail(ores: Dictionary) -> void:
	var rid: int = int(ores.get("resident_id", 0))
	var vname: String = str(ores.get("name", ""))
	var tr: Dictionary = GameData.get_trait_by_id(str(ores.get("trait_id", "")))
	var tdef: Dictionary = ProfessionRules.get_talent_def(str(ores.get("talent_id", "")))
	var aff: int = int(ores.get("affinity", 0))
	var blv: int = clampi(aff / 100, 0, 5)
	var btitle: String = GameData.BOND_TITLES[clampi(blv, 0, GameData.BOND_TITLES.size() - 1)]
	detail_name_lbl.text = "#%d [驻分镇] %s · %s" % [rid, vname, str(tr.get("name", ""))]
	detail_trait_lbl.text = "位置：驻守分镇【%s】\n天赋：%s（适合%s +15%%）" % [
		str((controller.outpost_state as Dictionary).get("name", "")),
		str(tdef.get("name", "无")),
		str(tdef.get("job_name", "")),
	]
	detail_bond_lbl.text = "好感度：%d / 500 · %s  %s" % [aff, btitle, _make_hearts_str(blv)]
	detail_bond_bar.value = float(aff)
	detail_limit_lbl.text = "今日送礼：%d/2（驻分镇中不可送礼）" % int(ores.get("gifts_today", 0))
	detail_perk_lbl.text = "驻外说明：保留原好感、天赋、经验、往事与家族关系；接回主镇后可继续履职。"
	detail_pref_lbl.text = ""
	detail_quote_lbl.text = "「%s」目前正在分镇驻守，无法直接在主镇送礼。" % vname
	if detail_family_stage_lbl != null:
		detail_family_stage_lbl.text = "阶段：成年 · 驻分镇"
	if detail_portrait_rect != null:
		var o_job: String = str(ores.get("job_type", ""))
		var o_variant: int = int(ores.get("appearance_variant", 0))
		detail_portrait_rect.texture = VillagerAppearance.get_custom_sprite_texture(o_job, o_variant)
	var fam: Dictionary = controller.family_state if controller.family_state is Dictionary else {}
	var live_map: Dictionary = {}
	for v in controller.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			live_map[int(v.resident_id)] = v
	_populate_family_links_for_rid(rid, fam, live_map)
	_refresh_family_memories_label(rid, fam)


func _populate_family_links_for_rid(rid: int, fam: Dictionary, live_map: Dictionary) -> void:
	if detail_family_links_flow == null:
		return
	var outpost_map: Dictionary = {}
	if controller.outpost_state is Dictionary and bool(controller.outpost_state.get("exists", false)):
		for ores in controller.outpost_state.get("residents", []):
			if ores is Dictionary:
				outpost_map[int((ores as Dictionary).get("resident_id", 0))] = ores
	var names_map: Dictionary = fam.get("names", {})
	var link_specs: Array[Dictionary] = []
	var partner_rid: int = Households.get_partner_rid(fam, rid)
	if partner_rid > 0:
		link_specs.append({"role": "伴侣", "rid": partner_rid})
	for p_v in (fam.get("parents", {}) as Dictionary).get(str(rid), []):
		var prid: int = int(p_v)
		if prid > 0:
			link_specs.append({"role": "父母", "rid": prid})
	for c_v in (fam.get("children", {}) as Dictionary).get(str(rid), []):
		var crid: int = int(c_v)
		if crid > 0:
			link_specs.append({"role": "子女", "rid": crid})
	if link_specs.is_empty():
		var none_lbl := Label.new()
		none_lbl.text = "家人：暂无亲属或伴侣"
		none_lbl.add_theme_font_size_override("font_size", 11)
		none_lbl.add_theme_color_override("font_color", Color(0.76, 0.78, 0.84))
		detail_family_links_flow.add_child(none_lbl)
		return
	for spec in link_specs:
		var trid: int = int(spec["rid"])
		var role: String = str(spec["role"])
		var rel_txt: String = " · 关系分 %d/100" % Households.get_bond_score(fam, rid, trid)
		var rel_day: int = _latest_family_memory_day(fam, rid, trid)
		if rel_day > 0:
			rel_txt += " · 最近第 %d 天" % rel_day
		var target_v: Node2D = live_map.get(trid, null)
		if target_v != null:
			var jbtn := Button.new()
			jbtn.text = "%s: #%d %s%s" % [role, trid, str(target_v.villager_name), rel_txt]
			jbtn.focus_mode = Control.FOCUS_NONE
			jbtn.add_theme_font_size_override("font_size", 11)
			UITheme.style_button(jbtn, "compact")
			var cap_rid: int = trid
			var cap_name: String = str(target_v.villager_name)
			jbtn.pressed.connect(func() -> void:
				SfxManager.play_sfx("click", 0.04, -3.0)
				selected_resident_id = cap_rid
				selected_villager_name = cap_name
				_refresh_roster_tab()
			)
			detail_family_links_flow.add_child(jbtn)
		elif outpost_map.has(trid):
			var ores_d: Dictionary = outpost_map[trid]
			var obtn := Button.new()
			obtn.text = "%s: #%d %s（驻分镇）%s" % [role, trid, str(ores_d.get("name", "")), rel_txt]
			obtn.focus_mode = Control.FOCUS_NONE
			obtn.add_theme_font_size_override("font_size", 11)
			UITheme.style_button(obtn, "compact")
			var cap_orid: int = trid
			var cap_oname: String = str(ores_d.get("name", ""))
			obtn.pressed.connect(func() -> void:
				SfxManager.play_sfx("click", 0.04, -3.0)
				selected_resident_id = cap_orid
				selected_villager_name = cap_oname
				_refresh_roster_tab()
			)
			detail_family_links_flow.add_child(obtn)
		else:
			var old_name: String = str(names_map.get(str(trid), "#%d" % trid))
			var dead_lbl := Label.new()
			dead_lbl.text = "%s: %s（已故/离开）%s" % [role, old_name, rel_txt]
			dead_lbl.add_theme_font_size_override("font_size", 11)
			dead_lbl.add_theme_color_override("font_color", Color(0.72, 0.72, 0.76))
			detail_family_links_flow.add_child(dead_lbl)


func _latest_family_memory_day(fam: Dictionary, rid: int, other_rid: int) -> int:
	var best_day: int = 0
	var mems: Variant = (fam.get("memories", {}) as Dictionary).get(str(rid), [])
	if mems is Array:
		for item in mems:
			if item is Dictionary and int((item as Dictionary).get("other_rid", 0)) == other_rid:
				best_day = maxi(best_day, int((item as Dictionary).get("day", 0)))
	return best_day


func _refresh_commissions_tab() -> void:
	for child in comm_list_vb.get_children():
		child.queue_free()

	comm_refresh_btn.disabled = int(controller.resources.get("gold", 0)) < 5
	var ready_cnt: int = controller.count_ready_commissions()
	comm_summary_lbl.text = "当前 %d 项轮换委托（%d 项已备齐可交付）· 完成后立即刷新新委托！" % [controller.active_commissions.size(), ready_cnt]

	for comm in controller.active_commissions:
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UITheme.style_panel(card, "card")
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 12)
		card.add_child(hb)

		var icon_slot := PanelContainer.new()
		UITheme.style_panel(icon_slot, "pill")
		var ic := TextureRect.new()
		var req_item := str(comm["req_item"])
		ic.texture = GameData.get_item_icon(req_item)
		ic.custom_minimum_size = Vector2(44, 44)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon_slot.add_child(ic)
		hb.add_child(icon_slot)

		var info_vb := VBoxContainer.new()
		info_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vb.add_theme_constant_override("separation", 3)
		hb.add_child(info_vb)

		var t_lbl := Label.new()
		t_lbl.text = "【%s的委托】%s  (剩余 %d 天)" % [str(comm["villager_name"]), str(comm["title"]), int(comm["days_left"])]
		UITheme.style_title_label(t_lbl, 15, Color(1.0, 0.92, 0.48), 2)
		info_vb.add_child(t_lbl)

		var d_lbl := Label.new()
		d_lbl.text = str(comm["desc"])
		d_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d_lbl.add_theme_font_size_override("font_size", 12)
		d_lbl.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
		info_vb.add_child(d_lbl)

		var have: int = controller.get_item_count(req_item)
		var need: int = int(comm["req_amount"])
		var ready := have >= need
		var req_lbl := Label.new()
		req_lbl.text = "需求：%s ×%d (当前持有 %d)  |  奖励：+%d金币 · +%d好感 · +%d幸福" % [
			GameData.get_item_name(req_item), need, have,
			int(comm["reward_gold"]), int(comm["reward_affinity"]), int(comm["reward_morale"])
		]
		req_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		req_lbl.add_theme_font_size_override("font_size", 12)
		req_lbl.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68) if ready else Color(1.0, 0.84, 0.52))
		info_vb.add_child(req_lbl)

		var turn_btn := Button.new()
		turn_btn.text = "交付委托" if ready else "物资不足"
		turn_btn.custom_minimum_size = Vector2(116, 44)
		turn_btn.focus_mode = Control.FOCUS_NONE
		turn_btn.disabled = not ready
		UITheme.style_button(turn_btn, "primary" if ready else "compact")
		var cid: int = int(comm["id"])
		turn_btn.pressed.connect(func() -> void:
			if controller.complete_commission(cid):
				refresh()
		)
		hb.add_child(turn_btn)

		comm_list_vb.add_child(card)


func _refresh_granary_tab() -> void:
	for child in granary_grid.get_children():
		child.queue_free()

	var s_idx: int = int(controller.season_index)
	var sname: String = str(GameData.SEASONS[s_idx]["name"])
	var irr_info: Dictionary = controller.get_farm_irrigation_summary()
	granary_season_lbl.text = "当前季节：【%s】  |  麦田灌溉覆盖：%d / %d 座 (+35%%生长与产量)  |  四季作物可直接送礼、交付委托或出售换金！" % [
		sname, int(irr_info["irrigated"]), int(irr_info["total"])
	]

	for cid in GameData.SEASONAL_CROP_ORDER:
		var cdef: Dictionary = GameData.SEASONAL_CROPS[cid]
		var suited: bool = GameData.is_crop_suited_for_season(cid, s_idx)
		var stock: int = controller.get_item_count(cid)
		var sell_each: int = int(cdef["sell_gold"])

		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UITheme.style_panel(card, "card")
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 10)
		card.add_child(hb)

		var icon_slot := PanelContainer.new()
		UITheme.style_panel(icon_slot, "pill")
		var ic := TextureRect.new()
		ic.texture = load(str(cdef["icon"]))
		ic.custom_minimum_size = Vector2(40, 40)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon_slot.add_child(ic)
		hb.add_child(icon_slot)

		var cvb := VBoxContainer.new()
		cvb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cvb.add_theme_constant_override("separation", 3)
		hb.add_child(cvb)

		var tag_txt := "【本季当令】" if suited else "(适宜:%s)" % str(cdef["season_label"])
		var name_lbl := Label.new()
		name_lbl.text = "%s %s  ·  库存 %d" % [str(cdef["name"]), tag_txt, stock]
		UITheme.style_title_label(name_lbl, 14, Color(0.62, 0.98, 0.72) if suited else Color(0.95, 0.90, 0.78), 2)
		cvb.add_child(name_lbl)

		var desc_lbl := Label.new()
		desc_lbl.text = str(cdef["desc"])
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_lbl.add_theme_font_size_override("font_size", 11)
		desc_lbl.add_theme_color_override("font_color", Color(0.90, 0.88, 0.82))
		cvb.add_child(desc_lbl)

		var sell_btn := Button.new()
		var sell_qty := mini(3, stock) if stock > 0 else 3
		sell_btn.text = "售%d份 (+%d金)" % [sell_qty, sell_qty * sell_each]
		sell_btn.focus_mode = Control.FOCUS_NONE
		sell_btn.disabled = stock <= 0
		UITheme.style_button(sell_btn, "gold" if stock > 0 else "compact")
		var crop_k := cid
		sell_btn.pressed.connect(func() -> void:
			if controller.sell_specialty_crop(crop_k, 3):
				refresh()
		)
		cvb.add_child(sell_btn)

		granary_grid.add_child(card)


func _refresh_festivals_tab() -> void:
	if fest_list_vb == null:
		return
	for child in fest_list_vb.get_children():
		child.queue_free()

	var info: Dictionary = controller.get_festival_calendar_snapshot()
	var cur_season: int = int(info.get("season_index", 0))
	var cur_day: int = int(info.get("day_in_season", 1))
	var cur_year: int = int(info.get("year", 1))
	var fstate: Dictionary = info.get("state", {})
	var prepared: bool = bool(fstate.get("prepared", false))
	var result_str: String = str(fstate.get("result", ""))

	fest_header_lbl.text = "当前：第 %d 年 · %s D%d（每季第 3 天举办，第 1-2 天可自愿提前交齐整份筹备物资；交完锁定且不能撤回，未筹备亦无惩罚）" % [
		cur_year, str(GameData.SEASONS[cur_season]["name"]), cur_day
	]

	for s_idx in range(Festivals.CATALOG.size()):
		var fdef: Dictionary = Festivals.CATALOG[s_idx]
		var is_cur: bool = (s_idx == cur_season)
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UITheme.style_panel(card, "card" if is_cur else "card_inner")
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 12)
		card.add_child(hb)

		var vb_left := VBoxContainer.new()
		vb_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb_left.add_theme_constant_override("separation", 3)
		hb.add_child(vb_left)

		var tag_txt: String = "【本季当前】" if is_cur else "（未到/下一轮）"
		var title_lbl := Label.new()
		title_lbl.text = "%s季 · %s %s" % [str(fdef["season_name"]), str(fdef["name"]), tag_txt]
		UITheme.style_title_label(title_lbl, 15, Color(1.0, 0.92, 0.48) if is_cur else Color(0.84, 0.82, 0.78), 2)
		vb_left.add_child(title_lbl)

		var cost: Dictionary = fdef.get("cost", {})
		var cost_parts: Array[String] = []
		for rk in cost.keys():
			var need: int = int(cost[rk])
			var have: int = int(controller.resources.get(str(rk), 0))
			cost_parts.append("%s %d（库存 %d）" % [GameData.get_resource_name(str(rk)), need, have])
		var meta_lbl := Label.new()
		meta_lbl.text = "筹备需：%s   |   第 3 天收益：%s   |   布置：%s" % ["、".join(cost_parts), str(fdef["reward_text"]), str(fdef["deco_name"])]
		meta_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		meta_lbl.add_theme_font_size_override("font_size", 12)
		meta_lbl.add_theme_color_override("font_color", Color(0.76, 0.94, 0.78))
		vb_left.add_child(meta_lbl)

		var desc_lbl := Label.new()
		desc_lbl.text = str(fdef["desc"])
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_lbl.add_theme_font_size_override("font_size", 11)
		desc_lbl.add_theme_color_override("font_color", Color(0.86, 0.84, 0.78))
		vb_left.add_child(desc_lbl)

		var vb_right := VBoxContainer.new()
		vb_right.alignment = BoxContainer.ALIGNMENT_CENTER
		vb_right.add_theme_constant_override("separation", 4)
		hb.add_child(vb_right)

		var status_lbl := Label.new()
		status_lbl.add_theme_font_size_override("font_size", 12)
		if is_cur:
			if result_str == "rewarded":
				status_lbl.text = "结果：庆典圆满，已领收益"
				status_lbl.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
			elif result_str == "skipped":
				status_lbl.text = "结果：未筹备，照常平淡过节"
				status_lbl.add_theme_color_override("font_color", Color(0.78, 0.80, 0.85))
			elif result_str == "missed":
				status_lbl.text = "结果：本季节日已过（不追扣）"
				status_lbl.add_theme_color_override("font_color", Color(0.72, 0.72, 0.76))
			elif prepared:
				status_lbl.text = "状态：已筹备（锁定，待第 3 天庆典）"
				status_lbl.add_theme_color_override("font_color", Color(0.56, 0.95, 0.72))
			elif cur_day <= Festivals.PREP_LAST_DAY:
				status_lbl.text = "状态：第 %d 天预告（提交后不能撤回）" % cur_day
				status_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.45))
			elif cur_day == Festivals.CELEBRATION_DAY:
				status_lbl.text = "状态：今日正举办庆典"
				status_lbl.add_theme_color_override("font_color", Color(0.95, 0.85, 0.45))
			else:
				status_lbl.text = "状态：筹备窗已过"
				status_lbl.add_theme_color_override("font_color", Color(0.75, 0.75, 0.78))
		else:
			status_lbl.text = "非本季（第 1-2 天开启）"
			status_lbl.add_theme_color_override("font_color", Color(0.68, 0.68, 0.72))
		vb_right.add_child(status_lbl)

		if is_cur:
			var chk: Dictionary = Festivals.get_prep_check(cur_season, cur_day, fstate, controller.resources)
			var can_prep: bool = bool(chk["ok"])
			if _fest_confirm_pending and can_prep:
				var warn_lbl := Label.new()
				warn_lbl.text = "确定交付？提交后不能撤回"
				warn_lbl.add_theme_font_size_override("font_size", 11)
				warn_lbl.add_theme_color_override("font_color", Color(1.0, 0.72, 0.36))
				vb_right.add_child(warn_lbl)

				var c_row := HBoxContainer.new()
				c_row.add_theme_constant_override("separation", 6)
				var ok_btn := Button.new()
				ok_btn.text = "确认交付（不可撤回）"
				ok_btn.focus_mode = Control.FOCUS_NONE
				UITheme.style_button(ok_btn, "primary")
				ok_btn.pressed.connect(func() -> void:
					_fest_confirm_pending = false
					controller.prepare_current_festival()
					refresh()
				)
				c_row.add_child(ok_btn)

				var cancel_btn := Button.new()
				cancel_btn.text = "取消"
				cancel_btn.focus_mode = Control.FOCUS_NONE
				UITheme.style_button(cancel_btn, "compact")
				cancel_btn.pressed.connect(func() -> void:
					_fest_confirm_pending = false
					refresh()
				)
				c_row.add_child(cancel_btn)
				vb_right.add_child(c_row)
			else:
				var prep_btn := Button.new()
				prep_btn.focus_mode = Control.FOCUS_NONE
				prep_btn.disabled = not can_prep
				if prepared:
					prep_btn.text = "已筹备"
				elif cur_day > Festivals.PREP_LAST_DAY:
					prep_btn.text = "已过期"
				elif not can_prep:
					prep_btn.text = str(chk["reason"])
				else:
					prep_btn.text = "交付筹备物资"
				UITheme.style_button(prep_btn, "primary" if can_prep else "secondary")
				prep_btn.pressed.connect(func() -> void:
					_fest_confirm_pending = true
					refresh()
				)
				vb_right.add_child(prep_btn)

		fest_list_vb.add_child(card)


func _sync_dialogue_target(rid: int) -> void:
	if _chat_resident_id != rid:
		cancel_resident_question()
		_chat_resident_id = rid
		dialogue_task.set_active_resident(rid)
		if chat_reply_lbl != null:
			chat_reply_lbl.text = ""
		if chat_status_lbl != null:
			chat_status_lbl.text = "就绪（#%d）" % rid


func _build_dialogue_snapshot() -> Dictionary:
	var residents: Dictionary = {}
	for v in controller.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		var known_f: Dictionary = {
			"food": int(controller.resources.get("food", 0)),
			"wood": int(controller.resources.get("wood", 0)),
			"weather": str(controller.daily_weather_id),
		}
		residents[str(rid)] = {
			"name": str(v.villager_name),
			"trait_id": str(v.trait_id),
			"talent_id": str(v.talent_id),
			"job_type": str(v.job_type),
			"affinity": int(v.affinity),
			"partner_rid": Households.get_partner_rid(controller.family_state, rid),
			"location": "小镇",
			"known_facts": known_f,
		}
	var ev_list: Array[Dictionary] = []
	for v2 in controller.villagers:
		if is_instance_valid(v2) and int(v2.resident_id) == selected_resident_id:
			for km in v2.ai_known_messages:
				if km is Dictionary:
					ev_list.append({
						"source_id": str((km as Dictionary).get("event_id", "msg")),
						"source_type": str((km as Dictionary).get("source_type", "rumor")),
						"audience": "private",
						"visible_to": [selected_resident_id],
						"summary": str((km as Dictionary).get("summary", (km as Dictionary).get("topic", ""))),
						"day": int(controller.total_days_survived),
					})
	return {
		"day": int(controller.total_days_survived),
		"season_name": str(GameData.SEASONS[clampi(int(controller.season_index), 0, 3)]["name"]),
		"residents": residents,
		"events": ev_list,
	}


## Refresh device settings for managed dialogue without replacing an injected adapter.
func _configure_dialogue_runtime() -> void:
	if dialogue_task == null:
		return
	if dialogue_task.remote_adapter != null and AiRuntime.get_active_adapter(dialogue_task) != dialogue_task.remote_adapter:
		return
	AiRuntime.configure_dialogue(controller, dialogue_task)


## Submits a dialogue question for the currently selected resident; supports deferred remote or offline fallback.
func submit_resident_question(question: String, defer_remote: bool = false) -> Dictionary:
	var q_txt: String = question.strip_edges()
	if q_txt.is_empty():
		return {"ok": false, "reason": "empty_question"}
	# One reply slot per panel. A late answer must not replace the latest question.
	if not _active_chat_req_id.is_empty():
		cancel_resident_question()
	_sync_dialogue_target(selected_resident_id)
	_configure_dialogue_runtime()
	var rid_at_send: int = selected_resident_id
	if chat_status_lbl != null:
		chat_status_lbl.text = "等待回应中…"
	if chat_cancel_btn != null:
		chat_cancel_btn.disabled = false
	var snap: Dictionary = _build_dialogue_snapshot()
	var res: Dictionary = dialogue_task.ask_async(rid_at_send, q_txt, snap, func(resp: Dictionary) -> void:
		if not is_open() or selected_resident_id != rid_at_send:
			return
		_active_chat_req_id = ""
		if chat_cancel_btn != null:
			chat_cancel_btn.disabled = true
		var st: String = str(resp.get("status", "fallback"))
		if st == "cancelled" or st == "stale":
			if chat_status_lbl != null:
				chat_status_lbl.text = "已取消" if st == "cancelled" else "已过期"
			return
		if chat_reply_lbl != null:
			chat_reply_lbl.text = str(resp.get("text", ""))
		if chat_status_lbl != null:
			chat_status_lbl.text = "模型回答（%dms）" % int(resp.get("elapsed_ms", 0)) if st == "ok" else "离线本地回答（%s）" % str(resp.get("reason", "offline"))
	, -1, defer_remote)
	if str(res.get("status", "")) == "pending":
		_active_chat_req_id = str(res.get("request_id", ""))
	else:
		_active_chat_req_id = ""
	return res


## Cancels any active dialogue request for the resident modal cleanly.
func cancel_resident_question() -> void:
	if not _active_chat_req_id.is_empty():
		dialogue_task.cancel_request(_active_chat_req_id, "modal_cancelled_or_closed")
		_active_chat_req_id = ""
	else:
		dialogue_task.cancel_all("modal_cancelled_or_closed")
	if chat_cancel_btn != null:
		chat_cancel_btn.disabled = true
	if chat_status_lbl != null:
		chat_status_lbl.text = "已取消"
