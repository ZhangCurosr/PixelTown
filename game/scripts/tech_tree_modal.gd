class_name TechTreeModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var academy_status_label: Label
var researched_count_label: Label
var active_banner: PanelContainer
var active_icon: TextureRect
var active_title_label: Label
var active_progress_bar: ProgressBar
var active_time_label: Label
var cancel_research_btn: Button

var branch_containers: Dictionary = {}
var tech_card_buttons: Dictionary = {}
var tech_card_badges: Dictionary = {}
var tech_card_bars: Dictionary = {}

var selected_tech_id: String = "tech_irrigation"
var detail_icon: TextureRect
var detail_title: Label
var detail_prereq: Label
var detail_desc: Label
var detail_cost: Label
var detail_time: Label
var detail_action_btn: Button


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
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_bottom", 18)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(960, 646)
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
	hdr_icon.texture = load("res://assets/sprites/icon_research.png")
	hdr_icon.custom_minimum_size = Vector2(30, 30)
	hdr_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hdr_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hdr_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	hdr_icon_slot.add_child(hdr_icon)
	hdr.add_child(hdr_icon_slot)

	var title := Label.new()
	title.text = "科技研发树 — 边境研究院"
	UITheme.style_title_label(title, 22, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var acad_pill := PanelContainer.new()
	UITheme.style_panel(acad_pill, "pill")
	academy_status_label = Label.new()
	academy_status_label.text = "研究院 Lv.1 · 研发速度 1.0x"
	academy_status_label.add_theme_font_size_override("font_size", 13)
	academy_status_label.add_theme_color_override("font_color", Color(0.68, 0.94, 1.0))
	acad_pill.add_child(academy_status_label)
	hdr.add_child(acad_pill)

	var cnt_pill := PanelContainer.new()
	UITheme.style_panel(cnt_pill, "pill")
	researched_count_label = Label.new()
	researched_count_label.text = "已研发 0/10"
	researched_count_label.add_theme_font_size_override("font_size", 13)
	researched_count_label.add_theme_color_override("font_color", Color(0.65, 0.98, 0.68))
	cnt_pill.add_child(researched_count_label)
	hdr.add_child(cnt_pill)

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

	# --- ACTIVE RESEARCH BANNER ---
	active_banner = PanelContainer.new()
	UITheme.style_panel(active_banner, "stone")
	var ab_hb := HBoxContainer.new()
	ab_hb.add_theme_constant_override("separation", 10)
	active_banner.add_child(ab_hb)

	var ab_icon_slot := PanelContainer.new()
	UITheme.style_panel(ab_icon_slot, "pill")
	active_icon = TextureRect.new()
	active_icon.texture = load("res://assets/sprites/icon_research.png")
	active_icon.custom_minimum_size = Vector2(26, 26)
	active_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	active_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	active_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ab_icon_slot.add_child(active_icon)
	ab_hb.add_child(ab_icon_slot)

	var ab_vb := VBoxContainer.new()
	ab_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ab_vb.add_theme_constant_override("separation", 3)
	var ab_top := HBoxContainer.new()
	active_title_label = Label.new()
	active_title_label.text = "当前暂无研发项目 — 请在下方选择一项科技开始研发"
	active_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	active_title_label.add_theme_font_size_override("font_size", 13)
	active_title_label.add_theme_color_override("font_color", Color(0.95, 0.92, 0.82))
	active_time_label = Label.new()
	active_time_label.text = ""
	active_time_label.add_theme_font_size_override("font_size", 12)
	active_time_label.add_theme_color_override("font_color", Color(0.65, 0.95, 1.0))
	ab_top.add_child(active_title_label)
	ab_top.add_child(active_time_label)
	ab_vb.add_child(ab_top)

	active_progress_bar = ProgressBar.new()
	active_progress_bar.custom_minimum_size = Vector2(0, 12)
	active_progress_bar.show_percentage = false
	active_progress_bar.value = 0.0
	ab_vb.add_child(active_progress_bar)
	ab_hb.add_child(ab_vb)

	cancel_research_btn = Button.new()
	cancel_research_btn.text = "取消 (退50%)"
	cancel_research_btn.focus_mode = Control.FOCUS_NONE
	cancel_research_btn.visible = false
	UITheme.style_button(cancel_research_btn, "compact_danger")
	cancel_research_btn.pressed.connect(func() -> void:
		controller.cancel_research()
		refresh()
	)
	ab_hb.add_child(cancel_research_btn)
	vb.add_child(active_banner)

	# --- TWO-BRANCH SCROLLABLE TECH TREE ---
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 360)
	vb.add_child(scroll)

	var cols := HBoxContainer.new()
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 12)
	scroll.add_child(cols)

	for branch_cfg in GameData.TECH_BRANCHES:
		var bid: String = str(branch_cfg["id"])
		var b_panel := PanelContainer.new()
		b_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UITheme.style_panel(b_panel, "card")
		cols.add_child(b_panel)

		var b_vb := VBoxContainer.new()
		b_vb.add_theme_constant_override("separation", 5)
		b_panel.add_child(b_vb)

		var b_hdr := HBoxContainer.new()
		var b_title := Label.new()
		b_title.text = str(branch_cfg["name"])
		var b_col: Color = branch_cfg["color"]
		UITheme.style_title_label(b_title, 16, b_col, 2)
		b_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var b_sub := Label.new()
		b_sub.text = str(branch_cfg["subtitle"])
		b_sub.add_theme_font_size_override("font_size", 11)
		b_sub.add_theme_color_override("font_color", Color(0.80, 0.78, 0.70))
		b_hdr.add_child(b_title)
		b_hdr.add_child(b_sub)
		b_vb.add_child(b_hdr)
		b_vb.add_child(UITheme.make_divider())

		branch_containers[bid] = b_vb

		var branch_techs: Array[Dictionary] = GameData.get_techs_by_branch(bid)
		for tdef in branch_techs:
			_add_tech_node_card(b_vb, tdef)

	# --- BOTTOM SELECTED TECH DETAIL BAR ---
	var detail_panel := PanelContainer.new()
	UITheme.style_panel(detail_panel, "stone")
	vb.add_child(detail_panel)

	var d_hb := HBoxContainer.new()
	d_hb.add_theme_constant_override("separation", 12)
	detail_panel.add_child(d_hb)

	var d_icon_slot := PanelContainer.new()
	d_icon_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UITheme.style_panel(d_icon_slot, "pill")
	detail_icon = TextureRect.new()
	detail_icon.custom_minimum_size = Vector2(44, 44)
	detail_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	detail_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	detail_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	d_icon_slot.add_child(detail_icon)
	d_hb.add_child(d_icon_slot)

	var d_info := VBoxContainer.new()
	d_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	d_info.add_theme_constant_override("separation", 3)

	var d_top_row := HBoxContainer.new()
	d_top_row.add_theme_constant_override("separation", 10)
	detail_title = Label.new()
	detail_title.add_theme_font_size_override("font_size", 16)
	detail_title.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
	detail_prereq = Label.new()
	detail_prereq.add_theme_font_size_override("font_size", 12)
	detail_prereq.add_theme_color_override("font_color", Color(0.75, 0.90, 0.96))
	d_top_row.add_child(detail_title)
	d_top_row.add_child(detail_prereq)
	d_info.add_child(d_top_row)

	detail_desc = Label.new()
	detail_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_desc.add_theme_font_size_override("font_size", 13)
	detail_desc.add_theme_color_override("font_color", Color(0.95, 0.93, 0.86))
	d_info.add_child(detail_desc)

	var d_cost_row := HBoxContainer.new()
	d_cost_row.add_theme_constant_override("separation", 14)
	detail_cost = Label.new()
	detail_cost.add_theme_font_size_override("font_size", 12)
	detail_cost.add_theme_color_override("font_color", Color(0.74, 0.96, 0.74))
	detail_time = Label.new()
	detail_time.add_theme_font_size_override("font_size", 12)
	detail_time.add_theme_color_override("font_color", Color(0.68, 0.92, 1.0))
	d_cost_row.add_child(detail_cost)
	d_cost_row.add_child(detail_time)
	d_info.add_child(d_cost_row)
	d_hb.add_child(d_info)

	detail_action_btn = Button.new()
	detail_action_btn.text = "开始研发"
	detail_action_btn.custom_minimum_size = Vector2(142, 48)
	detail_action_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	detail_action_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(detail_action_btn, "primary")
	detail_action_btn.pressed.connect(func() -> void:
		if controller.start_research(selected_tech_id):
			refresh()
	)
	d_hb.add_child(detail_action_btn)


func _add_tech_node_card(parent_vb: VBoxContainer, tdef: Dictionary) -> void:
	var tid: String = str(tdef["id"])
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 54)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UITheme.style_button(btn, "card")

	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 7)
	margin.add_theme_constant_override("margin_right", 7)
	margin.add_theme_constant_override("margin_top", 3)
	margin.add_theme_constant_override("margin_bottom", 4)
	btn.add_child(margin)

	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 8)
	margin.add_child(hb)

	var icon_slot := PanelContainer.new()
	icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UITheme.style_panel(icon_slot, "pill")
	var ic := TextureRect.new()
	ic.texture = load(str(tdef["icon"]))
	ic.custom_minimum_size = Vector2(30, 30)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_slot.add_child(ic)
	hb.add_child(icon_slot)

	var tvb := VBoxContainer.new()
	tvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tvb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tvb.alignment = BoxContainer.ALIGNMENT_CENTER
	tvb.add_theme_constant_override("separation", 2)

	var top_r := HBoxContainer.new()
	top_r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_r.add_theme_constant_override("separation", 6)

	var tier_lbl := Label.new()
	tier_lbl.text = "T%d" % int(tdef["tier"])
	tier_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tier_lbl.add_theme_font_size_override("font_size", 11)
	tier_lbl.add_theme_color_override("font_color", Color(1.0, 0.82, 0.42))

	var name_lbl := Label.new()
	name_lbl.text = str(tdef["name"])
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.add_theme_font_size_override("font_size", 14)
	name_lbl.add_theme_color_override("font_color", Color(0.98, 0.95, 0.88))

	var badge_lbl := Label.new()
	badge_lbl.text = "可研发"
	badge_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_lbl.add_theme_font_size_override("font_size", 11)

	top_r.add_child(tier_lbl)
	top_r.add_child(name_lbl)
	top_r.add_child(badge_lbl)
	tvb.add_child(top_r)

	var short_lbl := Label.new()
	short_lbl.text = str(tdef["short_effect"])
	short_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	short_lbl.add_theme_font_size_override("font_size", 11)
	short_lbl.add_theme_color_override("font_color", Color(0.84, 0.82, 0.76))
	tvb.add_child(short_lbl)

	var mini_bar := ProgressBar.new()
	mini_bar.custom_minimum_size = Vector2(0, 6)
	mini_bar.show_percentage = false
	mini_bar.visible = false
	mini_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tvb.add_child(mini_bar)

	hb.add_child(tvb)

	btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		selected_tech_id = tid
		refresh()
	)

	parent_vb.add_child(btn)
	tech_card_buttons[tid] = btn
	tech_card_badges[tid] = badge_lbl
	tech_card_bars[tid] = mini_bar


func open(focus_tech_id: String = "") -> void:
	if not focus_tech_id.is_empty() and GameData.TECHNOLOGIES.has(focus_tech_id):
		selected_tech_id = focus_tech_id
	elif not controller.active_research.is_empty():
		selected_tech_id = str(controller.active_research["id"])
	modal_root.visible = true
	refresh()


func close() -> void:
	if modal_root != null:
		modal_root.visible = false


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func refresh() -> void:
	if modal_root == null or not modal_root.visible:
		return

	var acad_lv: int = controller.get_academy_total_levels()
	var speed_mult: float = controller.get_research_speed_mult()
	if acad_lv <= 0:
		academy_status_label.text = "⚠ 未建研究院（请先在「民生」建造）"
		academy_status_label.add_theme_color_override("font_color", Color(1.0, 0.56, 0.36))
	else:
		academy_status_label.text = "研究院总级 Lv.%d · 研发速度 %.2fx" % [acad_lv, speed_mult]
		academy_status_label.add_theme_color_override("font_color", Color(0.65, 0.96, 1.0))

	researched_count_label.text = "已研发 %d/%d" % [controller.researched_techs.size(), GameData.TECHNOLOGIES.size()]

	# Active research banner
	if not controller.active_research.is_empty():
		var arid: String = str(controller.active_research["id"])
		var ardef: Dictionary = GameData.TECHNOLOGIES.get(arid, {})
		var dur: float = maxf(1.0, float(controller.active_research["duration"]))
		var elapsed: float = clampf(float(controller.active_research["elapsed"]), 0.0, dur)
		var pct: float = (elapsed / dur) * 100.0
		var rem_sec: float = maxf(0.0, (dur - elapsed) / maxf(0.1, speed_mult))
		active_icon.texture = load(str(ardef.get("icon", "res://assets/sprites/icon_research.png")))
		active_title_label.text = "正在研发：【%s】 (%.0f%%)" % [str(ardef.get("name", "")), pct]
		active_title_label.add_theme_color_override("font_color", Color(1.0, 0.94, 0.54))
		active_time_label.text = "剩余 %ds" % int(ceil(rem_sec))
		active_progress_bar.value = pct
		cancel_research_btn.visible = true
	else:
		active_icon.texture = load("res://assets/sprites/icon_research.png")
		if acad_lv <= 0:
			active_title_label.text = "尚未建造【研究院】— 可提前预览科技树，建造研究院后即可启动研发"
			active_title_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.45))
		else:
			active_title_label.text = "研究院空闲中 — 点击下方任意可用科技，再点击「开始研发」"
			active_title_label.add_theme_color_override("font_color", Color(0.86, 0.94, 0.84))
		active_time_label.text = ""
		active_progress_bar.value = 0.0
		cancel_research_btn.visible = false

	# Update each tech card
	for tid_key in GameData.TECHNOLOGIES.keys():
		var tid: String = str(tid_key)
		var btn: Button = tech_card_buttons.get(tid)
		var badge: Label = tech_card_badges.get(tid)
		var bar: ProgressBar = tech_card_bars.get(tid)
		if btn == null:
			continue
		var is_sel: bool = (tid == selected_tech_id)
		var is_done: bool = controller.has_tech(tid)
		var is_active: bool = (not controller.active_research.is_empty() and str(controller.active_research["id"]) == tid)
		var prereqs_met: bool = controller.are_tech_prereqs_met(tid)

		UITheme.style_button(btn, "card_selected" if is_sel else "card")
		bar.visible = is_active

		if is_done:
			badge.text = "✓ 已完成"
			badge.add_theme_color_override("font_color", Color(0.48, 0.98, 0.62))
			btn.modulate = Color(0.88, 1.0, 0.90, 1.0)
		elif is_active:
			var dur: float = maxf(1.0, float(controller.active_research["duration"]))
			var pct := clampf(float(controller.active_research["elapsed"]) / dur * 100.0, 0.0, 100.0)
			badge.text = "⚙ 研发中 %.0f%%" % pct
			badge.add_theme_color_override("font_color", Color(0.55, 0.94, 1.0))
			bar.value = pct
			btn.modulate = Color(0.95, 1.0, 1.05, 1.0)
		elif prereqs_met:
			badge.text = "可研发"
			badge.add_theme_color_override("font_color", Color(1.0, 0.92, 0.48))
			btn.modulate = Color.WHITE
		else:
			badge.text = "🔒 需前置"
			badge.add_theme_color_override("font_color", Color(0.70, 0.66, 0.62))
			btn.modulate = Color(0.76, 0.74, 0.72, 0.92)

	# Bottom detail bar for selected tech
	var sdef: Dictionary = GameData.TECHNOLOGIES.get(selected_tech_id, {})
	if sdef.is_empty():
		return
	detail_icon.texture = load(str(sdef["icon"]))
	detail_title.text = "【第%d阶】%s" % [int(sdef["tier"]), str(sdef["name"])]

	var prereqs: Array = sdef.get("prereqs", [])
	if prereqs.is_empty():
		detail_prereq.text = "前置：无"
		detail_prereq.add_theme_color_override("font_color", Color(0.65, 0.95, 0.72))
	else:
		var pnames: Array[String] = []
		var all_ok := true
		for pid in prereqs:
			var pdef: Dictionary = GameData.TECHNOLOGIES.get(str(pid), {})
			var pname := str(pdef.get("name", pid))
			if controller.has_tech(str(pid)):
				pnames.append("✓" + pname)
			else:
				pnames.append("✗" + pname)
				all_ok = false
		detail_prereq.text = "前置：" + " + ".join(pnames)
		detail_prereq.add_theme_color_override("font_color", Color(0.65, 0.95, 0.72) if all_ok else Color(1.0, 0.58, 0.42))

	detail_desc.text = str(sdef["desc"])

	var cost: Dictionary = sdef.get("cost", {})
	var can_afford: bool = controller.has_enough_resources(cost)
	detail_cost.text = controller._format_cost_full(cost)
	detail_cost.add_theme_color_override("font_color", Color(0.70, 0.98, 0.72) if can_afford else Color(1.0, 0.52, 0.45))

	var eff_sec := float(sdef["duration"]) / maxf(1.0, speed_mult)
	detail_time.text = "耗时：%.0f秒" % ceil(eff_sec)

	var check: Dictionary = controller.can_start_research(selected_tech_id)
	if controller.has_tech(selected_tech_id):
		detail_action_btn.text = "✓ 已完成"
		detail_action_btn.disabled = true
		UITheme.style_button(detail_action_btn, "wood")
	elif not controller.active_research.is_empty() and str(controller.active_research["id"]) == selected_tech_id:
		detail_action_btn.text = "正在研发..."
		detail_action_btn.disabled = true
		UITheme.style_button(detail_action_btn, "gold")
	elif bool(check["ok"]):
		detail_action_btn.text = "开始研发"
		detail_action_btn.disabled = false
		UITheme.style_button(detail_action_btn, "primary")
	else:
		detail_action_btn.text = str(check["short_reason"])
		detail_action_btn.disabled = true
		UITheme.style_button(detail_action_btn, "wood")
