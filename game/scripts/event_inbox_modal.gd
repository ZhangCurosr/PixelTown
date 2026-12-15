# Usage: var modal := EventInboxModal.new(); modal.build(controller, modal_layer, ui_theme); modal.open()
# Runtime: Godot 4.8 GDScript (relies on UITheme, TownEvents, and controller event methods).
# Does: Builds and drives the town event inbox modal (pending letter list, read-only option preview,
# decision dispatch, "later" / Esc preservation, and read-only history tab).
# Does not: Mutate resources or saves directly; all resolutions go through controller.resolve_event().
class_name EventInboxModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var active_tab: int = 0 # 0=待决信件, 1=来信历史
var selected_instance_id: int = -1
var _resolving: bool = false

var tab_buttons: Array[Button] = []
var tab_containers: Array[Control] = []

# Tab 0: Pending inbox
var pending_list_vb: VBoxContainer
var detail_title_lbl: Label
var detail_meta_lbl: Label
var detail_body_lbl: Label
var detail_options_vb: VBoxContainer
var detail_feedback_lbl: Label
var later_btn: Button

# Tab 1: History
var history_list_vb: VBoxContainer


## Builds the inbox modal UI tree inside modal_layer.
func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller

	modal_root = ColorRect.new()
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.74)
	modal_root.mouse_filter = Control.MOUSE_FILTER_STOP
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
	card.custom_minimum_size = Vector2(900, 560)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	card.add_child(vb)

	# --- HEADER ---
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	var title := Label.new()
	title.text = "镇长信箱 · 边境来信与历史记录"
	UITheme.style_title_label(title, 20, Color(1.0, 0.92, 0.48), 3)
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

	# --- TABS ---
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 8)
	var tab_names := ["待决信件", "来信历史"]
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

	var tab0 := _build_pending_tab()
	var tab1 := _build_history_tab()
	for tc in [tab0, tab1]:
		tc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		body_holder.add_child(tc)
		tab_containers.append(tc)

	_switch_tab(0)


func _build_pending_tab() -> Control:
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)

	var left_panel := PanelContainer.new()
	left_panel.custom_minimum_size = Vector2(280, 0)
	UITheme.style_panel(left_panel, "card")
	hbox.add_child(left_panel)

	var lvb := VBoxContainer.new()
	lvb.add_theme_constant_override("separation", 6)
	left_panel.add_child(lvb)

	var lhdr := Label.new()
	lhdr.text = "待决信件（按到期日排序）"
	UITheme.style_title_label(lhdr, 14, Color(1.0, 0.90, 0.48), 2)
	lvb.add_child(lhdr)

	var lscroll := ScrollContainer.new()
	lscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lvb.add_child(lscroll)

	pending_list_vb = VBoxContainer.new()
	pending_list_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pending_list_vb.add_theme_constant_override("separation", 6)
	lscroll.add_child(pending_list_vb)

	var right_panel := PanelContainer.new()
	right_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UITheme.style_panel(right_panel, "card")
	hbox.add_child(right_panel)

	var rvb := VBoxContainer.new()
	rvb.add_theme_constant_override("separation", 8)
	right_panel.add_child(rvb)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	detail_title_lbl = Label.new()
	detail_title_lbl.text = "暂时没有新信"
	UITheme.style_title_label(detail_title_lbl, 18, Color(1.0, 0.92, 0.50), 2)
	detail_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(detail_title_lbl)

	detail_meta_lbl = Label.new()
	detail_meta_lbl.add_theme_font_size_override("font_size", 12)
	detail_meta_lbl.add_theme_color_override("font_color", Color(0.75, 0.94, 1.0))
	top_row.add_child(detail_meta_lbl)
	rvb.add_child(top_row)

	var body_pill := PanelContainer.new()
	UITheme.style_panel(body_pill, "pill")
	detail_body_lbl = Label.new()
	detail_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_body_lbl.custom_minimum_size = Vector2(0, 72)
	detail_body_lbl.add_theme_font_size_override("font_size", 14)
	detail_body_lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.85))
	body_pill.add_child(detail_body_lbl)
	rvb.add_child(body_pill)

	var opt_scroll := ScrollContainer.new()
	opt_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	opt_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rvb.add_child(opt_scroll)

	detail_options_vb = VBoxContainer.new()
	detail_options_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_options_vb.add_theme_constant_override("separation", 8)
	opt_scroll.add_child(detail_options_vb)

	detail_feedback_lbl = Label.new()
	detail_feedback_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_feedback_lbl.add_theme_font_size_override("font_size", 12)
	detail_feedback_lbl.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
	rvb.add_child(detail_feedback_lbl)

	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_END
	later_btn = Button.new()
	later_btn.text = "稍后再看"
	later_btn.focus_mode = Control.FOCUS_NONE
	later_btn.custom_minimum_size = Vector2(110, 32)
	UITheme.style_button(later_btn, "wood")
	later_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		close()
	)
	foot.add_child(later_btn)
	rvb.add_child(foot)

	return hbox


func _build_history_tab() -> Control:
	var panel := PanelContainer.new()
	UITheme.style_panel(panel, "card")
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	panel.add_child(vb)

	var hdr := Label.new()
	hdr.text = "已处理来信记录（只读，最多保留最近 20 条）"
	UITheme.style_title_label(hdr, 14, Color(1.0, 0.90, 0.48), 2)
	vb.add_child(hdr)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	history_list_vb = VBoxContainer.new()
	history_list_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	history_list_vb.add_theme_constant_override("separation", 6)
	scroll.add_child(history_list_vb)

	return panel


func is_open() -> bool:
	return modal_root != null and modal_root.visible


## Opens the inbox modal on the specified tab (0=pending, 1=history) and marks pending letters read.
func open(tab_idx: int = 0) -> void:
	if modal_root == null:
		return
	modal_root.visible = true
	if controller != null and controller.has_method("mark_all_events_read"):
		controller.mark_all_events_read()
	_switch_tab(tab_idx)


func close() -> void:
	if modal_root != null:
		modal_root.visible = false
	if controller != null and controller.has_method("_on_modal_closed"):
		controller._on_modal_closed()


func _switch_tab(tab_idx: int) -> void:
	active_tab = clampi(tab_idx, 0, tab_containers.size() - 1)
	for i in range(tab_containers.size()):
		tab_containers[i].visible = (i == active_tab)
		UITheme.style_button(tab_buttons[i], "tab_active" if i == active_tab else "tab_inactive")
	refresh()


## Refreshes both pending letters (sorted by due_day then instance_id) and read-only history.
func refresh() -> void:
	if modal_root == null or controller == null:
		return
	_refresh_pending()
	_refresh_history()


func _get_sorted_pending() -> Array:
	var raw: Array = controller.event_state.get("pending", [])
	var items: Array = []
	for item in raw:
		if item is Dictionary:
			items.append(item)
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da: int = int(a.get("due_day", 0))
		var db: int = int(b.get("due_day", 0))
		if da != db:
			return da < db
		return int(a.get("instance_id", 0)) < int(b.get("instance_id", 0))
	)
	return items


func _refresh_pending() -> void:
	for child in pending_list_vb.get_children():
		child.queue_free()
	for child in detail_options_vb.get_children():
		child.queue_free()

	var sorted: Array = _get_sorted_pending()
	if sorted.is_empty():
		selected_instance_id = -1
		var empty_lbl := Label.new()
		empty_lbl.text = "暂时没有新信"
		empty_lbl.add_theme_font_size_override("font_size", 14)
		empty_lbl.add_theme_color_override("font_color", Color(0.82, 0.78, 0.70))
		pending_list_vb.add_child(empty_lbl)

		detail_title_lbl.text = "暂时没有新信"
		detail_meta_lbl.text = ""
		detail_body_lbl.text = "当前没有待处理来信，可稍后查看或切换到“来信历史”翻看既往记录。"
		detail_feedback_lbl.text = ""
		return

	var selected_entry: Dictionary = {}
	for item in sorted:
		if int(item.get("instance_id", -1)) == selected_instance_id:
			selected_entry = item
			break
	if selected_entry.is_empty():
		selected_entry = sorted[0]
		selected_instance_id = int(selected_entry.get("instance_id", -1))

	for item in sorted:
		var iid: int = int(item.get("instance_id", -1))
		var ev_id: String = str(item.get("event_id", ""))
		var ev_def: Dictionary = TownEvents.get_event(ev_id)
		var payload: Dictionary = item.get("payload", {}) if item.get("payload") is Dictionary else {}
		var ev_title: String = str(payload.get("title_text", ev_def.get("title", ev_id)))
		var btn := Button.new()
		var prefix: String = "[新] " if bool(item.get("unread", false)) else ""
		btn.text = "%s#%d %s（第%d天）" % [prefix, iid, ev_title, int(item.get("due_day", item.get("created_day", 1)))]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(0, 36)
		UITheme.style_button(btn, "pill_active" if iid == selected_instance_id else "pill_inactive")
		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click", 0.04, -3.0)
			selected_instance_id = iid
			detail_feedback_lbl.text = ""
			refresh()
		)
		pending_list_vb.add_child(btn)

	_render_selected_detail(selected_entry)


func _render_selected_detail(entry: Dictionary) -> void:
	var ev_id: String = str(entry.get("event_id", ""))
	var ev_def: Dictionary = TownEvents.get_event(ev_id)
	var iid: int = int(entry.get("instance_id", -1))
	var payload: Dictionary = entry.get("payload", {}) if entry.get("payload") is Dictionary else {}
	detail_title_lbl.text = str(payload.get("title_text", ev_def.get("title", ev_id)))
	detail_meta_lbl.text = "编号 #%d · 第 %d 天来信" % [iid, int(entry.get("created_day", 1))]
	detail_body_lbl.text = str(payload.get("body_text", ev_def.get("body", "")))

	var snap: Dictionary = {
		"resources": controller.resources.duplicate(),
		"day": int(controller.total_days_survived),
	}
	var options: Array = ev_def.get("options", [])
	for opt in options:
		if not (opt is Dictionary):
			continue
		var opt_id: String = str(opt.get("id", ""))
		var prev: Dictionary = TownEvents.preview(ev_id, opt_id, snap)
		var row_card := PanelContainer.new()
		UITheme.style_panel(row_card, "pill")
		var row_hb := HBoxContainer.new()
		row_hb.add_theme_constant_override("separation", 10)
		row_card.add_child(row_hb)

		var info_vb := VBoxContainer.new()
		info_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vb.add_theme_constant_override("separation", 2)
		var summary_lbl := Label.new()
		summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		summary_lbl.text = _format_option_summary(opt, prev)
		summary_lbl.add_theme_font_size_override("font_size", 13)
		summary_lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.84))
		info_vb.add_child(summary_lbl)

		var can_exec: bool = bool(prev.get("ok", false))
		if not can_exec:
			var err_lbl := Label.new()
			err_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			err_lbl.text = str(prev.get("reason", ""))
			err_lbl.add_theme_font_size_override("font_size", 12)
			err_lbl.add_theme_color_override("font_color", Color(1.0, 0.50, 0.44))
			info_vb.add_child(err_lbl)
		row_hb.add_child(info_vb)

		var act_btn := Button.new()
		act_btn.text = str(opt.get("label", opt_id))
		act_btn.custom_minimum_size = Vector2(156, 36)
		act_btn.focus_mode = Control.FOCUS_NONE
		act_btn.disabled = (not can_exec) or _resolving
		UITheme.style_button(act_btn, "primary" if can_exec else "wood")
		act_btn.pressed.connect(func() -> void:
			_on_choose_option(iid, opt_id)
		)
		row_hb.add_child(act_btn)
		detail_options_vb.add_child(row_card)


func _on_choose_option(instance_id: int, option_id: String) -> void:
	if _resolving or controller == null:
		return
	_resolving = true
	SfxManager.play_sfx("click", 0.04, -3.0)
	var res: Dictionary = controller.resolve_event(instance_id, option_id)
	_resolving = false
	if not bool(res.get("ok", false)):
		detail_feedback_lbl.text = str(res.get("reason", "结算失败"))
		refresh()
		return
	detail_feedback_lbl.text = ""
	selected_instance_id = -1
	refresh()


func _format_option_summary(opt: Dictionary, prev: Dictionary) -> String:
	var parts: Array[String] = []
	var cost: Dictionary = opt.get("cost", {})
	for ck in cost.keys():
		parts.append("即时花费 %d %s" % [int(cost[ck]), GameData.get_resource_name(str(ck))])
	var reward: Dictionary = opt.get("reward", {})
	for rk in reward.keys():
		parts.append("获得 %d %s" % [int(reward[rk]), GameData.get_resource_name(str(rk))])
	var mdelta: float = float(opt.get("morale_delta", 0.0))
	if not is_zero_approx(mdelta):
		parts.append("士气 %+.0f" % mdelta)
	var due_day: int = int(prev.get("due_day", 0))
	if not str(prev.get("followup_event_id", "")).is_empty() and due_day > 0:
		parts.append("第 %d 天可能有回音" % due_day)
	if parts.is_empty():
		return "无立即变化"
	return " · ".join(parts)


func _refresh_history() -> void:
	for child in history_list_vb.get_children():
		child.queue_free()

	var history: Array = controller.event_state.get("history", [])
	if history.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "暂无已处理来信"
		empty_lbl.add_theme_font_size_override("font_size", 14)
		empty_lbl.add_theme_color_override("font_color", Color(0.82, 0.78, 0.70))
		history_list_vb.add_child(empty_lbl)
		return

	var idx: int = history.size() - 1
	while idx >= 0:
		var h: Variant = history[idx]
		idx -= 1
		if not (h is Dictionary):
			continue
		var card := PanelContainer.new()
		UITheme.style_panel(card, "pill")
		var lbl := Label.new()
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.add_theme_font_size_override("font_size", 13)
		lbl.add_theme_color_override("font_color", Color(0.92, 0.89, 0.82))
		lbl.text = _format_history_line(h as Dictionary)
		card.add_child(lbl)
		history_list_vb.add_child(card)


func _format_history_line(h: Dictionary) -> String:
	var day_num: int = int(h.get("day", 1))
	var title: String = str(h.get("title", h.get("event_id", "")))
	var opt_lbl: String = str(h.get("option_label", h.get("option_id", "")))
	var changes: Array[String] = []
	var deltas: Dictionary = h.get("deltas", {})
	for dk in deltas.keys():
		var val: int = int(deltas[dk])
		if val != 0:
			changes.append("%s %+d" % [GameData.get_resource_name(str(dk)), val])
	var md: float = float(h.get("morale_delta", 0.0))
	if not is_zero_approx(md):
		changes.append("士气 %+.0f" % md)
	var change_str: String = "，".join(changes) if not changes.is_empty() else "无资源变化"
	return "第 %d 天 · 【%s】→ 选择「%s」（%s）" % [day_num, title, opt_lbl, change_str]
