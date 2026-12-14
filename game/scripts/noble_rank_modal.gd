class_name NobleRankModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var active_tab: int = 0
var _resolving: bool = false
var _pending_switch_route: String = ""
var _pending_build_route: String = ""
var _policy_req_seq: int = 0
var _unsub_policy: Callable = Callable()
var refresh_count: int = 0
var last_policy_event: Dictionary = {}

var tab_buttons: Array[Button] = []
var tab_containers: Array[Control] = []

var policy_summary_lbl: Label
var policy_confirm_panel: PanelContainer
var policy_confirm_lbl: Label
var policy_build_confirm_panel: PanelContainer
var policy_build_confirm_lbl: Label
var policy_columns_hb: HBoxContainer
var policy_feedback_lbl: Label

var terr_info_lbl: Label
var terr_quote_lbl: Label
var terr_name_edit: LineEdit
var terr_route_opt: OptionButton
var terr_pick1_opt: OptionButton
var terr_pick2_opt: OptionButton
var terr_action_btn: Button
var terr_open_btn: Button
var terr_feedback_lbl: Label
var _last_terr_sig: String = ""

var current_rank_title_lbl: Label
var current_rank_desc_lbl: Label
var prestige_total_lbl: Label
var breakdown_lbl: Label
var active_bonuses_lbl: Label

var next_rank_title_lbl: Label
var next_progress_bar: ProgressBar
var next_progress_lbl: Label
var req_prestige_lbl: Label
var req_pop_lbl: Label
var req_morale_lbl: Label
var next_reward_lbl: Label
var promote_btn: Button

var ladder_vb: VBoxContainer


func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller

	modal_root = ColorRect.new()
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.74)
	modal_root.visible = false
	modal_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	modal_root.theme = ui_theme
	modal_layer.add_child(modal_root)
	if controller != null and controller.has_method("subscribe_policy_changed"):
		_unsub_policy = controller.subscribe_policy_changed(func(payload: Dictionary) -> void:
			_on_policy_changed(payload)
		)
	modal_root.tree_exiting.connect(dispose)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(920, 580)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	card.add_child(vb)

	# --- HEADER ---
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)

	var icon_slot := PanelContainer.new()
	UITheme.style_panel(icon_slot, "pill")
	var hdr_icon := TextureRect.new()
	hdr_icon.texture = load("res://assets/sprites/icon_crown.png")
	hdr_icon.custom_minimum_size = Vector2(30, 30)
	hdr_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hdr_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hdr_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon_slot.add_child(hdr_icon)
	hdr.add_child(icon_slot)

	var title := Label.new()
	title.text = "领地声望与爵位晋升 [R]"
	UITheme.style_title_label(title, 21, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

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

	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 8)
	var tab_names := ["领地爵位", "城镇方向", "领地"]
	for idx in range(tab_names.size()):
		var tbtn := Button.new()
		tbtn.text = tab_names[idx]
		tbtn.focus_mode = Control.FOCUS_NONE
		UITheme.style_button(tbtn, "tab_active" if idx == 0 else "tab_inactive")
		var ti := idx
		tbtn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click", 0.04, -3.0)
			switch_tab(ti)
		)
		tab_row.add_child(tbtn)
		tab_buttons.append(tbtn)
	vb.add_child(tab_row)

	var stack := Control.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(stack)

	# --- BODY (2 Columns) ---
	var body := HBoxContainer.new()
	body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	body.add_theme_constant_override("separation", 12)
	stack.add_child(body)
	tab_containers.append(body)

	var policy_tab := _build_policy_tab()
	policy_tab.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	policy_tab.visible = false
	stack.add_child(policy_tab)
	tab_containers.append(policy_tab)

	var terr_tab := _build_territory_tab()
	terr_tab.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	terr_tab.visible = false
	stack.add_child(terr_tab)
	tab_containers.append(terr_tab)

	# Left Column: Current Rank + Promotion Progress
	var left_vb := VBoxContainer.new()
	left_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_vb.size_flags_stretch_ratio = 1.35
	left_vb.add_theme_constant_override("separation", 8)
	body.add_child(left_vb)

	# Current Rank Card
	var cur_panel := PanelContainer.new()
	UITheme.style_panel(cur_panel, "card")
	left_vb.add_child(cur_panel)

	var cvb := VBoxContainer.new()
	cvb.add_theme_constant_override("separation", 5)
	cur_panel.add_child(cvb)

	var cur_hdr := HBoxContainer.new()
	cur_hdr.add_theme_constant_override("separation", 8)
	current_rank_title_lbl = Label.new()
	current_rank_title_lbl.text = "当前爵位：开拓村长"
	UITheme.style_title_label(current_rank_title_lbl, 19, Color(1.0, 0.92, 0.48), 2)
	current_rank_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cur_hdr.add_child(current_rank_title_lbl)

	var p_pill := PanelContainer.new()
	UITheme.style_panel(p_pill, "pill")
	prestige_total_lbl = Label.new()
	prestige_total_lbl.text = "总声望：0"
	prestige_total_lbl.add_theme_font_size_override("font_size", 14)
	prestige_total_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.36))
	p_pill.add_child(prestige_total_lbl)
	cur_hdr.add_child(p_pill)
	cvb.add_child(cur_hdr)

	current_rank_desc_lbl = Label.new()
	current_rank_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	current_rank_desc_lbl.add_theme_font_size_override("font_size", 12)
	current_rank_desc_lbl.add_theme_color_override("font_color", Color(0.90, 0.88, 0.82))
	cvb.add_child(current_rank_desc_lbl)

	var bd_pill := PanelContainer.new()
	UITheme.style_panel(bd_pill, "pill")
	breakdown_lbl = Label.new()
	breakdown_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	breakdown_lbl.add_theme_font_size_override("font_size", 12)
	breakdown_lbl.add_theme_color_override("font_color", Color(0.76, 0.94, 1.0))
	bd_pill.add_child(breakdown_lbl)
	cvb.add_child(bd_pill)

	active_bonuses_lbl = Label.new()
	active_bonuses_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	active_bonuses_lbl.add_theme_font_size_override("font_size", 13)
	active_bonuses_lbl.add_theme_color_override("font_color", Color(0.56, 0.98, 0.68))
	cvb.add_child(active_bonuses_lbl)

	# Next Rank Promotion Card
	var next_panel := PanelContainer.new()
	next_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	UITheme.style_panel(next_panel, "card")
	left_vb.add_child(next_panel)

	var nvb := VBoxContainer.new()
	nvb.add_theme_constant_override("separation", 6)
	next_panel.add_child(nvb)

	next_rank_title_lbl = Label.new()
	next_rank_title_lbl.text = "下一阶爵位：边境骑士"
	UITheme.style_title_label(next_rank_title_lbl, 17, Color(0.62, 0.92, 1.0), 2)
	nvb.add_child(next_rank_title_lbl)

	var prog_hdr := HBoxContainer.new()
	next_progress_lbl = Label.new()
	next_progress_lbl.text = "声望进度：0 / 120"
	next_progress_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	next_progress_lbl.add_theme_font_size_override("font_size", 12)
	next_progress_lbl.add_theme_color_override("font_color", Color(1.0, 0.92, 0.62))
	prog_hdr.add_child(next_progress_lbl)
	nvb.add_child(prog_hdr)

	next_progress_bar = ProgressBar.new()
	next_progress_bar.custom_minimum_size = Vector2(0, 14)
	next_progress_bar.show_percentage = false
	nvb.add_child(next_progress_bar)

	var req_box := PanelContainer.new()
	UITheme.style_panel(req_box, "pill")
	var rvb := VBoxContainer.new()
	rvb.add_theme_constant_override("separation", 3)
	req_prestige_lbl = Label.new()
	req_prestige_lbl.add_theme_font_size_override("font_size", 12)
	req_pop_lbl = Label.new()
	req_pop_lbl.add_theme_font_size_override("font_size", 12)
	req_morale_lbl = Label.new()
	req_morale_lbl.add_theme_font_size_override("font_size", 12)
	rvb.add_child(req_prestige_lbl)
	rvb.add_child(req_pop_lbl)
	rvb.add_child(req_morale_lbl)
	req_box.add_child(rvb)
	nvb.add_child(req_box)

	next_reward_lbl = Label.new()
	next_reward_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	next_reward_lbl.add_theme_font_size_override("font_size", 12)
	next_reward_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.56))
	nvb.add_child(next_reward_lbl)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	nvb.add_child(spacer)

	promote_btn = Button.new()
	promote_btn.text = "晋升爵位"
	promote_btn.custom_minimum_size = Vector2(0, 42)
	promote_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(promote_btn, "gold")
	promote_btn.pressed.connect(func() -> void:
		if controller.promote_noble_rank():
			refresh()
	)
	nvb.add_child(promote_btn)

	# Right Column: All 6 Noble Ranks Ladder
	var right_panel := PanelContainer.new()
	right_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_panel.size_flags_stretch_ratio = 1.0
	UITheme.style_panel(right_panel, "card")
	body.add_child(right_panel)

	var right_vb := VBoxContainer.new()
	right_vb.add_theme_constant_override("separation", 6)
	right_panel.add_child(right_vb)

	var l_hdr := Label.new()
	l_hdr.text = "边境爵位晋升阶梯"
	UITheme.style_title_label(l_hdr, 15, Color(1.0, 0.90, 0.48), 2)
	right_vb.add_child(l_hdr)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_vb.add_child(scroll)

	ladder_vb = VBoxContainer.new()
	ladder_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ladder_vb.add_theme_constant_override("separation", 6)
	scroll.add_child(ladder_vb)


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open(tab_idx: int = 0) -> void:
	if modal_root == null:
		return
	_pending_switch_route = ""
	_pending_build_route = ""
	_last_terr_sig = ""
	if policy_feedback_lbl != null:
		policy_feedback_lbl.text = ""
	if terr_feedback_lbl != null:
		terr_feedback_lbl.text = ""
	modal_root.visible = true
	switch_tab(tab_idx)


func switch_tab(idx: int) -> void:
	_pending_switch_route = ""
	_pending_build_route = ""
	_last_terr_sig = ""
	active_tab = clampi(idx, 0, tab_containers.size() - 1)
	for i in range(tab_containers.size()):
		tab_containers[i].visible = (i == active_tab)
		UITheme.style_button(tab_buttons[i], "tab_active" if i == active_tab else "tab_inactive")
	refresh()


func close() -> void:
	_pending_switch_route = ""
	_pending_build_route = ""
	if modal_root != null:
		modal_root.visible = false


func dispose() -> void:
	if _unsub_policy.is_valid():
		_unsub_policy.call()
	_unsub_policy = Callable()


func _on_policy_changed(payload: Dictionary) -> void:
	last_policy_event = payload.duplicate(true)
	if is_open():
		refresh()


func refresh() -> void:
	if controller == null or modal_root == null or not modal_root.visible:
		return
	refresh_count += 1
	if active_tab == 1:
		_refresh_policy_tab()
		return
	if active_tab == 2:
		_refresh_territory_tab()
		return

	var cur_idx: int = int(controller.noble_rank_index)
	var cur_def: Dictionary = GameData.get_noble_rank_def(cur_idx)
	var bd: Dictionary = controller.get_prestige_breakdown()
	var total_p: int = int(bd["total"])

	current_rank_title_lbl.text = "当前爵位：%s" % str(cur_def["title"])
	current_rank_title_lbl.add_theme_color_override("font_color", cur_def["badge_color"])
	prestige_total_lbl.text = "领地声望：%d ★" % total_p
	current_rank_desc_lbl.text = str(cur_def["desc"])

	breakdown_lbl.text = "声望构成：人口 +%d · 建筑与升级 +%d · 幸福 +%d · 守城 +%d · 商队勋章 +%d" % [
		int(bd["pop_pts"]),
		int(bd["building_pts"]),
		int(bd["happiness_pts"]),
		int(bd["defense_pts"]),
		int(bd["order_pts"]),
	]

	var r_bonus: int = int(round(float(cur_def["radius_bonus"])))
	var p_bonus: int = int(cur_def["pop_cap_bonus"])
	var s_bonus: int = int(cur_def["storage_bonus"])
	var prod_pct: int = int(round(float(cur_def["prod_mult"]) * 100.0))
	var tax_pct: int = int(round(float(cur_def["tax_mult"]) * 100.0))
	if cur_idx == 0:
		active_bonuses_lbl.text = "当前爵位加成：基础拓荒领地（晋升【边境骑士】即可扩张领地、人口上限与产税加成！）"
	else:
		active_bonuses_lbl.text = "已生效加成：领地半径 +%dpx · 人口上限 +%d · 仓容 +%d · 生产 +%d%% · 税收 +%d%%" % [
			r_bonus, p_bonus, s_bonus, prod_pct, tax_pct
		]

	# Next rank section
	var check: Dictionary = controller.can_promote_rank()
	if bool(check.get("is_max", false)):
		next_rank_title_lbl.text = "已达最高爵位：黄金公爵 ★"
		next_rank_title_lbl.add_theme_color_override("font_color", Color(1.0, 0.92, 0.42))
		next_progress_bar.max_value = 100.0
		next_progress_bar.value = 100.0
		next_progress_lbl.text = "声望进度：已登峰造极 (%d ★)" % total_p
		req_prestige_lbl.text = "✓ 你已成为边境传奇的黄金公爵，所有领地加成均已解锁！"
		req_prestige_lbl.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68))
		req_pop_lbl.text = ""
		req_morale_lbl.text = ""
		next_reward_lbl.text = "继续完成流浪商队订单与抵御兽潮，刷新你的边境最高声望纪录！"
		promote_btn.disabled = true
		promote_btn.text = "已封黄金公爵"
		UITheme.style_button(promote_btn, "compact")
	else:
		var next_def: Dictionary = check["next_def"]
		var req_p: int = int(next_def["req_prestige"])
		var req_pop: int = int(next_def["req_pop"])
		var req_mor: int = int(next_def["req_morale"])
		var cur_pop: int = controller.villagers.size()
		var cur_mor: int = int(round(float(controller.morale)))

		next_rank_title_lbl.text = "下一阶爵位：%s" % str(next_def["title"])
		next_rank_title_lbl.add_theme_color_override("font_color", next_def["badge_color"])

		next_progress_bar.max_value = maxf(1.0, float(req_p))
		next_progress_bar.value = clampf(float(total_p), 0.0, float(req_p))
		var pct := int(round(clampf(float(total_p) / maxf(1.0, float(req_p)), 0.0, 1.0) * 100.0))
		next_progress_lbl.text = "声望进度：%d / %d (%d%%)" % [total_p, req_p, pct]

		var ok_p: bool = total_p >= req_p
		var ok_pop: bool = cur_pop >= req_pop
		var ok_mor: bool = cur_mor >= req_mor

		req_prestige_lbl.text = "%s 领地声望：%d / %d" % ["✓" if ok_p else "✗", total_p, req_p]
		req_prestige_lbl.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68) if ok_p else Color(1.0, 0.52, 0.42))

		req_pop_lbl.text = "%s 镇民人口：%d / %d 人" % ["✓" if ok_pop else "✗", cur_pop, req_pop]
		req_pop_lbl.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68) if ok_pop else Color(1.0, 0.52, 0.42))

		req_morale_lbl.text = "%s 平均幸福度：%d%% / %d%%" % ["✓" if ok_mor else "✗", cur_mor, req_mor]
		req_morale_lbl.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68) if ok_mor else Color(1.0, 0.52, 0.42))

		next_reward_lbl.text = "晋升奖励：+%d金币 · +%d蓝图 · 领地半径+%dpx · 人口上限+%d · 生产+%d%% · 税收+%d%%" % [
			int(next_def["reward_gold"]),
			int(next_def["reward_blueprint"]),
			int(round(float(next_def["radius_bonus"]))),
			int(next_def["pop_cap_bonus"]),
			int(round(float(next_def["prod_mult"]) * 100.0)),
			int(round(float(next_def["tax_mult"]) * 100.0)),
		]

		var can_up: bool = bool(check.get("ok", false))
		promote_btn.disabled = not can_up
		if can_up:
			promote_btn.text = "★ 晋升爵位：%s ★" % str(next_def["title"])
			UITheme.style_button(promote_btn, "gold")
		else:
			promote_btn.text = "尚未满足晋升条件"
			UITheme.style_button(promote_btn, "compact")

	# Rebuild Rank Ladder only when rank changes
	if get_meta("_last_ladder_rank", -99) == cur_idx:
		return
	set_meta("_last_ladder_rank", cur_idx)
	for ch in ladder_vb.get_children():
		ch.queue_free()

	for rdef in GameData.NOBLE_RANKS:
		var ridx: int = int(rdef["index"])
		var row_p := PanelContainer.new()
		UITheme.style_panel(row_p, "pill" if ridx != cur_idx else "stone")
		var rvb := VBoxContainer.new()
		rvb.add_theme_constant_override("separation", 2)
		row_p.add_child(rvb)

		var rhb := HBoxContainer.new()
		var rname := Label.new()
		var tag := "【当前】" if ridx == cur_idx else ("✓ " if ridx < cur_idx else "")
		rname.text = "%s%d. %s" % [tag, ridx + 1, str(rdef["title"])]
		rname.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rname.add_theme_font_size_override("font_size", 13)
		rname.add_theme_color_override("font_color", rdef["badge_color"] if ridx <= cur_idx else Color(0.74, 0.72, 0.66))
		rhb.add_child(rname)

		var rreq := Label.new()
		rreq.text = ("初始" if ridx == 0 else "%d★ · %d人 · %d%%幸福" % [int(rdef["req_prestige"]), int(rdef["req_pop"]), int(rdef["req_morale"])])
		rreq.add_theme_font_size_override("font_size", 11)
		rreq.add_theme_color_override("font_color", Color(0.95, 0.88, 0.62) if ridx <= cur_idx else Color(0.66, 0.64, 0.60))
		rhb.add_child(rreq)
		rvb.add_child(rhb)

		var rperk := Label.new()
		if ridx == 0:
			rperk.text = "基础领地范围与城镇建设权限"
		else:
			rperk.text = "领地+%dpx · 人口+%d · 产+%d%% · 税+%d%%" % [
				int(round(float(rdef["radius_bonus"]))),
				int(rdef["pop_cap_bonus"]),
				int(round(float(rdef["prod_mult"]) * 100.0)),
				int(round(float(rdef["tax_mult"]) * 100.0)),
			]
		rperk.add_theme_font_size_override("font_size", 11)
		rperk.add_theme_color_override("font_color", Color(0.56, 0.94, 0.68) if ridx <= cur_idx else Color(0.68, 0.70, 0.66))
		rvb.add_child(rperk)

		ladder_vb.add_child(row_p)

	if active_tab == 1:
		_refresh_policy_tab()


func _build_policy_tab() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)

	var top_pill := PanelContainer.new()
	UITheme.style_panel(top_pill, "pill")
	policy_summary_lbl = Label.new()
	policy_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	policy_summary_lbl.add_theme_font_size_override("font_size", 13)
	policy_summary_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.56))
	top_pill.add_child(policy_summary_lbl)
	vb.add_child(top_pill)

	policy_confirm_panel = PanelContainer.new()
	policy_confirm_panel.visible = false
	UITheme.style_panel(policy_confirm_panel, "card_inner")
	var chb := HBoxContainer.new()
	chb.add_theme_constant_override("separation", 10)
	policy_confirm_lbl = Label.new()
	policy_confirm_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	policy_confirm_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	policy_confirm_lbl.add_theme_font_size_override("font_size", 12)
	policy_confirm_lbl.add_theme_color_override("font_color", Color(1.0, 0.80, 0.42))
	chb.add_child(policy_confirm_lbl)

	var c_ok := Button.new()
	c_ok.text = "确认切线"
	c_ok.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(c_ok, "primary")
	c_ok.pressed.connect(func() -> void:
		if _resolving or _pending_switch_route.is_empty():
			return
		_resolving = true
		var rid := _pending_switch_route
		_pending_switch_route = ""
		_policy_req_seq += 1
		var req_id: String = "ui:choose_policy:%s:%d" % [rid, _policy_req_seq]
		var res: Dictionary = controller.dispatch_choose_policy("ui", req_id, rid, "commit")
		_resolving = false
		_show_policy_feedback(res)
		if not bool(res.get("ok", false)):
			refresh()
	)
	chb.add_child(c_ok)

	var c_cancel := Button.new()
	c_cancel.text = "取消"
	c_cancel.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(c_cancel, "compact")
	c_cancel.pressed.connect(func() -> void:
		_pending_switch_route = ""
		refresh()
	)
	chb.add_child(c_cancel)
	policy_confirm_panel.add_child(chb)
	vb.add_child(policy_confirm_panel)

	policy_build_confirm_panel = PanelContainer.new()
	policy_build_confirm_panel.visible = false
	UITheme.style_panel(policy_build_confirm_panel, "card_inner")
	var bchb := HBoxContainer.new()
	bchb.add_theme_constant_override("separation", 10)
	policy_build_confirm_lbl = Label.new()
	policy_build_confirm_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	policy_build_confirm_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	policy_build_confirm_lbl.add_theme_font_size_override("font_size", 12)
	policy_build_confirm_lbl.add_theme_color_override("font_color", Color(0.72, 1.0, 0.78))
	bchb.add_child(policy_build_confirm_lbl)

	var b_ok := Button.new()
	b_ok.text = "确认兴建"
	b_ok.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(b_ok, "primary")
	b_ok.pressed.connect(func() -> void:
		if _resolving or _pending_build_route.is_empty():
			return
		_resolving = true
		var rid := _pending_build_route
		_pending_build_route = ""
		var bres: Dictionary = controller.build_policy_project(rid)
		_resolving = false
		_show_policy_feedback(bres)
		if not bool(bres.get("ok", false)):
			refresh()
	)
	bchb.add_child(b_ok)

	var b_cancel := Button.new()
	b_cancel.text = "取消"
	b_cancel.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(b_cancel, "compact")
	b_cancel.pressed.connect(func() -> void:
		_pending_build_route = ""
		refresh()
	)
	bchb.add_child(b_cancel)
	policy_build_confirm_panel.add_child(bchb)
	vb.add_child(policy_build_confirm_panel)

	policy_columns_hb = HBoxContainer.new()
	policy_columns_hb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	policy_columns_hb.add_theme_constant_override("separation", 10)
	vb.add_child(policy_columns_hb)

	policy_feedback_lbl = Label.new()
	policy_feedback_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	policy_feedback_lbl.add_theme_font_size_override("font_size", 12)
	vb.add_child(policy_feedback_lbl)
	return vb


func _refresh_policy_tab() -> void:
	if policy_columns_hb == null or controller == null:
		return
	for child in policy_columns_hb.get_children():
		child.queue_free()

	var snap: Dictionary = controller.query_policy_snapshot()
	var pstate: Dictionary = snap.get("policy_state", {})
	var cur_route: String = str(snap.get("route_id", ""))
	var rank_idx: int = int(snap.get("noble_rank_index", 0))
	var cur_day: int = int(snap.get("total_days_survived", 0))
	var cur_gold: int = int(snap.get("gold", 0))

	if rank_idx < TownPolicy.REQUIRED_NOBLE_RANK:
		policy_summary_lbl.text = "城镇方向：需先晋升【边境骑士】(爵位下标 ≥ 1) 后可选定一条专精路线，解锁专属永久工程。"
	elif cur_route.is_empty():
		policy_summary_lbl.text = "城镇方向：尚未定策（首次选择免费；选定后需满 10 天且耗 40 金币才可改选，当前不强制选择）。"
	else:
		var rname: String = str((TownPolicy.ROUTES[cur_route] as Dictionary)["name"])
		var last_sw: int = int(pstate.get("last_switch_day", pstate.get("chosen_day", 0)))
		var rem: int = maxi(0, TownPolicy.SWITCH_COOLDOWN_DAYS - maxi(0, cur_day - last_sw))
		var cd_str: String = "距可改选还剩 %d 天" % rem if rem > 0 else "已满 10 天，可花 40 金币改选其他路线"
		policy_summary_lbl.text = "当前路线：【%s】  |  %s  |  已切走路线不丢失已完成科研，已建工程切回即恢复" % [rname, cd_str]

	policy_confirm_panel.visible = (not _pending_switch_route.is_empty())
	if policy_confirm_panel.visible and TownPolicy.is_valid_route(_pending_switch_route):
		var tname: String = str((TownPolicy.ROUTES[_pending_switch_route] as Dictionary)["name"])
		var cur_txt: String = "原路线【%s】加成将暂歇" % str((TownPolicy.ROUTES[cur_route] as Dictionary)["short"]) if not cur_route.is_empty() else "首次定策免费"
		var cost_txt: String = "消耗 40 金币并进入 10 天改选冷却" if not cur_route.is_empty() else "选定后进入 10 天冷却"
		policy_confirm_lbl.text = "确认选定【%s】？%s；%s。" % [tname, cur_txt, cost_txt]

	if not _pending_build_route.is_empty() and TownPolicy.is_valid_route(_pending_build_route):
		var bdef: Dictionary = TownPolicy.ROUTES[_pending_build_route]
		policy_build_confirm_panel.visible = true
		var bchk: Dictionary = TownPolicy.can_build_project(pstate, _pending_build_route, controller.resources)
		if bool(bchk.get("ok", false)):
			policy_build_confirm_lbl.text = "确认兴建【%s】？消耗 30 木材、20 石料、1 蓝图；永久生效且不占地图格。" % str(bdef["project_name"])
		else:
			policy_build_confirm_lbl.text = "暂不能兴建【%s】：%s" % [str(bdef["project_name"]), str(bchk.get("reason", "条件不足"))]
	else:
		_pending_build_route = ""
		policy_build_confirm_panel.visible = false

	for rid in TownPolicy.ROUTE_ORDER:
		var rdef: Dictionary = TownPolicy.ROUTES[rid]
		var is_active: bool = (rid == cur_route)
		var has_proj: bool = TownPolicy.has_project_for_route(pstate, rid)

		var col := PanelContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UITheme.style_panel(col, "card" if is_active else "card_inner")
		var cvb := VBoxContainer.new()
		cvb.add_theme_constant_override("separation", 6)
		col.add_child(cvb)

		var tag_txt: String = "【当前路线】" if is_active else ("【暂歇 · 已建工程】" if has_proj else "【候选】")
		var hdr_lbl := Label.new()
		hdr_lbl.text = "%s\n%s" % [str(rdef["name"]), tag_txt]
		UITheme.style_title_label(hdr_lbl, 15, Color(0.56, 0.96, 0.72) if is_active else Color(1.0, 0.90, 0.50), 2)
		cvb.add_child(hdr_lbl)

		var desc_lbl := Label.new()
		desc_lbl.text = str(rdef["desc"])
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_lbl.add_theme_font_size_override("font_size", 11)
		desc_lbl.add_theme_color_override("font_color", Color(0.88, 0.86, 0.80))
		cvb.add_child(desc_lbl)

		var mult_lbl := Label.new()
		var eff_mult: float = TownPolicy.get_route_multiplier(pstate, rid)
		mult_lbl.text = "基础：%s\n专属工程：%s\n当前倍率：×%.2f" % [str(rdef["base_text"]), str(rdef["project_text"]), eff_mult]
		mult_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		mult_lbl.add_theme_font_size_override("font_size", 12)
		mult_lbl.add_theme_color_override("font_color", Color(0.76, 0.94, 0.98) if is_active else Color(0.74, 0.76, 0.80))
		cvb.add_child(mult_lbl)

		var rchk: Dictionary = controller.dispatch_choose_policy("ui", "", rid, "preview")
		var sw_btn := Button.new()
		sw_btn.focus_mode = Control.FOCUS_NONE
		var can_sw: bool = bool(rchk["ok"])
		sw_btn.disabled = not can_sw
		if is_active:
			sw_btn.text = "正在执行"
		elif cur_route.is_empty():
			sw_btn.text = "免费选定" if can_sw else str(rchk["reason"])
		elif can_sw:
			sw_btn.text = "改选 (-40 金)"
		else:
			sw_btn.text = str(rchk["reason"])
		UITheme.style_button(sw_btn, "primary" if can_sw else "secondary")
		var cap_rid := rid
		sw_btn.pressed.connect(func() -> void:
			_pending_switch_route = cap_rid
			refresh()
		)
		cvb.add_child(sw_btn)

		cvb.add_child(UITheme.make_divider())

		# Permanent exclusive project sub-card (with artwork & build guard)
		var p_hb := HBoxContainer.new()
		p_hb.add_theme_constant_override("separation", 8)
		var p_tex := TextureRect.new()
		p_tex.texture = load(str(rdef["project_art"]))
		p_tex.custom_minimum_size = Vector2(44, 44)
		p_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		p_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		p_tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		p_hb.add_child(p_tex)

		var p_vb := VBoxContainer.new()
		p_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var p_name := Label.new()
		var p_state_txt: String = "已建成" + ("（生效）" if has_proj and is_active else ("（暂歇）" if has_proj else ""))
		p_name.text = "工程：%s · %s" % [str(rdef["project_name"]), p_state_txt if has_proj else "未建"]
		p_name.add_theme_font_size_override("font_size", 12)
		p_name.add_theme_color_override("font_color", Color(0.56, 0.96, 0.72) if (has_proj and is_active) else Color(0.95, 0.88, 0.62))
		p_vb.add_child(p_name)
		var p_desc := Label.new()
		p_desc.text = str(rdef["project_desc"])
		p_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		p_desc.add_theme_font_size_override("font_size", 10)
		p_desc.add_theme_color_override("font_color", Color(0.80, 0.78, 0.72))
		p_vb.add_child(p_desc)
		p_hb.add_child(p_vb)
		cvb.add_child(p_hb)

		var pchk: Dictionary = TownPolicy.can_build_project(pstate, rid, controller.resources)
		var p_btn := Button.new()
		p_btn.focus_mode = Control.FOCUS_NONE
		var can_p: bool = bool(pchk["ok"])
		p_btn.disabled = not can_p
		if has_proj:
			p_btn.text = "永久工程已建成" + (" (暂歇)" if not is_active else "")
		elif can_p:
			p_btn.text = "兴建工程 (30木 20石 1蓝图)"
		else:
			p_btn.text = str(pchk["reason"])
		UITheme.style_button(p_btn, "gold" if can_p else "compact")
		p_btn.pressed.connect(func() -> void:
			if _resolving:
				return
			_pending_build_route = cap_rid
			refresh()
		)
		cvb.add_child(p_btn)

		policy_columns_hb.add_child(col)


func _build_territory_tab() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)

	var top_p := PanelContainer.new()
	UITheme.style_panel(top_p, "card")
	var tvb := VBoxContainer.new()
	tvb.add_theme_constant_override("separation", 5)
	top_p.add_child(tvb)

	terr_info_lbl = Label.new()
	terr_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	terr_info_lbl.add_theme_font_size_override("font_size", 13)
	terr_info_lbl.add_theme_color_override("font_color", Color(0.88, 0.94, 0.88))
	tvb.add_child(terr_info_lbl)

	terr_quote_lbl = Label.new()
	terr_quote_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	terr_quote_lbl.add_theme_font_size_override("font_size", 12)
	terr_quote_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.52))
	tvb.add_child(terr_quote_lbl)
	vb.add_child(top_p)

	var form_p := PanelContainer.new()
	UITheme.style_panel(form_p, "card")
	var fvb := VBoxContainer.new()
	fvb.add_theme_constant_override("separation", 8)
	form_p.add_child(fvb)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 10)
	var nl := Label.new()
	nl.text = "分镇名称（1~10字）："
	row1.add_child(nl)
	terr_name_edit = LineEdit.new()
	terr_name_edit.text = "新垦分镇"
	terr_name_edit.custom_minimum_size = Vector2(200, 0)
	row1.add_child(terr_name_edit)

	var rl := Label.new()
	rl.text = "分镇类型："
	row1.add_child(rl)
	terr_route_opt = OptionButton.new()
	terr_route_opt.add_item("农庄分镇（产 3 小麦/人日）")
	terr_route_opt.set_item_metadata(0, "farm_outpost")
	terr_route_opt.add_item("矿镇分镇（产 2 铁矿/人日）")
	terr_route_opt.set_item_metadata(1, "mine_outpost")
	terr_route_opt.focus_mode = Control.FOCUS_NONE
	row1.add_child(terr_route_opt)
	fvb.add_child(row1)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 10)
	var pl := Label.new()
	pl.text = "指派拓荒镇民（2名）："
	row2.add_child(pl)
	terr_pick1_opt = OptionButton.new()
	terr_pick1_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	terr_pick1_opt.focus_mode = Control.FOCUS_NONE
	row2.add_child(terr_pick1_opt)
	terr_pick2_opt = OptionButton.new()
	terr_pick2_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	terr_pick2_opt.focus_mode = Control.FOCUS_NONE
	row2.add_child(terr_pick2_opt)
	fvb.add_child(row2)

	var row3 := HBoxContainer.new()
	row3.add_theme_constant_override("separation", 10)
	terr_action_btn = Button.new()
	terr_action_btn.text = "成立第一座分镇"
	terr_action_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(terr_action_btn, "gold")
	terr_action_btn.pressed.connect(_on_found_outpost_pressed)
	row3.add_child(terr_action_btn)

	terr_open_btn = Button.new()
	terr_open_btn.text = "打开分镇管理总览"
	terr_open_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(terr_open_btn, "primary")
	terr_open_btn.pressed.connect(func() -> void:
		close()
		controller.open_outpost_modal()
	)
	row3.add_child(terr_open_btn)
	fvb.add_child(row3)
	vb.add_child(form_p)

	terr_feedback_lbl = Label.new()
	terr_feedback_lbl.text = ""
	terr_feedback_lbl.add_theme_font_size_override("font_size", 12)
	terr_feedback_lbl.add_theme_color_override("font_color", Color(0.68, 0.96, 0.72))
	vb.add_child(terr_feedback_lbl)
	return vb


func _refresh_territory_tab() -> void:
	if terr_info_lbl == null or controller == null:
		return
	var os: Dictionary = controller.outpost_state if controller.outpost_state is Dictionary else Outpost.make_default_state()
	var sig: String = "%d|%d|%s|%s" % [int(controller.noble_rank_index), controller.villagers.size(), JSON.stringify(controller.resources), JSON.stringify(os)]
	if sig == _last_terr_sig:
		return
	_last_terr_sig = sig

	var pstate: Dictionary = controller.policy_state if controller.policy_state is Dictionary else {}
	var pol_id: String = str(pstate.get("route_id", ""))
	var pol_name: String = str((TownPolicy.ROUTES.get(pol_id, {}) as Dictionary).get("name", "未选定"))
	var mets: Array[Dictionary] = controller.get_diplomacy_met_factions()
	var met_names: PackedStringArray = []
	for m in mets:
		met_names.append(str(m.get("short_name", "")))
	var met_str: String = "、".join(met_names) if not met_names.is_empty() else "尚无"
	terr_info_lbl.text = "09 城镇方向：%s ｜ 13 已结识邻邦：%s" % [pol_name, met_str]

	var exists: bool = bool(os.get("exists", false))
	if exists:
		terr_quote_lbl.text = "已建立分镇【%s】（%s · 驻民 %d/%d）。点击下方按钮管理库存、运输与调人。" % [
			str(os["name"]),
			str((Outpost.ROUTES.get(str(os.get("route", "farm_outpost")), {}) as Dictionary).get("name", "")),
			(os.get("residents", []) as Array).size(),
			Outpost.MAX_OUTPOST_POP,
		]
		terr_action_btn.disabled = true
		terr_open_btn.visible = true
	else:
		var q: Dictionary = controller.get_outpost_founding_quote()
		var ok: bool = bool(q.get("ok", false))
		var status_line: String = "条件已齐备，可立即派遣 2 名独立成年镇民开建分镇。" if ok else ("尚未满足：" + "；".join(q.get("reasons", [])))
		terr_quote_lbl.text = "尚无分镇｜建镇报价：消耗 30 木材、20 石料，另调拨 20 小麦、20 清水（保留主镇≥2名成年人）\n%s" % status_line
		terr_open_btn.visible = false
		terr_action_btn.disabled = not ok

	terr_pick1_opt.clear()
	terr_pick2_opt.clear()
	var elig: Array[Node2D] = controller.get_eligible_outpost_transfer_villagers()
	for v in elig:
		var txt: String = "#%d %s" % [int(v.resident_id), str(v.villager_name)]
		terr_pick1_opt.add_item(txt)
		terr_pick1_opt.set_item_metadata(terr_pick1_opt.get_item_count() - 1, int(v.resident_id))
		terr_pick2_opt.add_item(txt)
		terr_pick2_opt.set_item_metadata(terr_pick2_opt.get_item_count() - 1, int(v.resident_id))
	if terr_pick2_opt.get_item_count() >= 2:
		terr_pick2_opt.select(1)


func _on_found_outpost_pressed() -> void:
	if controller == null or terr_pick1_opt.selected < 0 or terr_pick2_opt.selected < 0:
		return
	var r1: int = int(terr_pick1_opt.get_item_metadata(terr_pick1_opt.selected))
	var r2: int = int(terr_pick2_opt.get_item_metadata(terr_pick2_opt.selected))
	var route_id: String = str(terr_route_opt.get_item_metadata(terr_route_opt.selected))
	var oname: String = terr_name_edit.text.strip_edges()
	var res: Dictionary = controller.found_outpost(oname, route_id, [r1, r2])
	terr_feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	_last_terr_sig = ""
	refresh()


func _show_policy_feedback(res: Dictionary) -> void:
	if policy_feedback_lbl == null:
		return
	if bool(res.get("ok", false)):
		SfxManager.play_sfx("celebrate", 0.05, -2.0)
		policy_feedback_lbl.text = str(res.get("message", "已更新城镇方向"))
		policy_feedback_lbl.add_theme_color_override("font_color", Color(0.55, 0.96, 0.68))
	else:
		SfxManager.play_sfx("click", 0.04, -3.0)
		policy_feedback_lbl.text = str(res.get("reason", "操作未执行"))
		policy_feedback_lbl.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
