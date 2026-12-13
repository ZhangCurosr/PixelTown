class_name NobleRankModal
extends RefCounted

var controller: Node
var modal_root: ColorRect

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

	# --- BODY (2 Columns) ---
	var body := HBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	vb.add_child(body)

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


func open() -> void:
	if modal_root == null:
		return
	modal_root.visible = true
	refresh()


func close() -> void:
	if modal_root != null:
		modal_root.visible = false


func refresh() -> void:
	if controller == null or modal_root == null or not modal_root.visible:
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
