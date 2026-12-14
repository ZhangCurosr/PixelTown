# Usage: var journal = TownJournalModal.new(); journal.build(scene, scene.modal_layer, theme); journal.open(0)
# Runtime: Godot 4.8 GDScript UI modal built with UITheme.
# Does: Town desk with four reachable tabs: Frontier Morning Post, resident memories, cash-flow classroom,
# and the advisor desk. Reads live game data; opening the memory tab appends only deduplicated family
# backfill entries using the shared "family:<rid>:<day>:<kind>:<other_rid>" ID.
# Does not: call remote models, replace Households.memories, invent missing financial figures, or request
# a save before the player publishes news, syncs memories, or adopts a goal.
class_name TownJournalModal
extends RefCounted

const Data = preload("res://scripts/town_journal_data.gd")
const NewspaperTask = preload("res://intelligence/tasks/newspaper.gd")
const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")
const TeachingTask = preload("res://intelligence/tasks/teaching.gd")
const TownAdvisor = preload("res://scripts/town_advisor.gd")

const TAB_NEWS: int = 0
const TAB_MEMORY: int = 1
const TAB_TEACHING: int = 2
const TAB_ADVISOR: int = 3
const TAB_NAMES: Array[String] = ["晨报", "居民记忆", "理财课堂", "镇务顾问"]
const MAX_SOURCE_LINE: int = 12

var controller: Node
var modal_root: ColorRect
var card: PanelContainer
var tab_buttons: Array[Button] = []
var content_by_tab: Dictionary = {}
var current_tab: int = TAB_NEWS
var _alert_original_y: float = 0.0
var _alert_moved: bool = false

# Morning post
var news_status_lbl: Label
var news_list_vb: VBoxContainer
var news_facts_lbl: Label
var news_comment_lbl: Label
var news_extra_lbl: Label
var news_resident_opt: OptionButton
var _selected_issue_no: int = 0

# Memories
var mem_resident_opt: OptionButton
var mem_status_lbl: Label
var mem_detail_lbl: Label
var mem_goal_opt: OptionButton
var mem_goal_edit: LineEdit
var mem_goal_btn: Button
var _important_cache: Array[Dictionary] = []

# Classroom
var teach_report_lbl: Label
var teach_stage_lbl: Label
var teach_prompt_lbl: Label
var teach_prediction_edit: TextEdit
var teach_action_btn: Button
var teach_explain_lbl: Label
var _report_snapshot: Dictionary = {}
var _lesson: Dictionary = {}

# Advisor tab
var advisor_note_lbl: Label
var advisor_box: VBoxContainer
var _advisor_built: bool = false


func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller

	modal_root = ColorRect.new()
	modal_root.name = "TownJournalRoot"
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.78)
	modal_root.mouse_filter = Control.MOUSE_FILTER_STOP
	modal_root.visible = false
	modal_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	modal_root.theme = ui_theme
	modal_layer.add_child(modal_root)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	card = PanelContainer.new()
	card.custom_minimum_size = Vector2(1120, 636)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	card.add_child(vb)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	var title := Label.new()
	title.text = "镇务所 · 晨报、记忆、课堂与顾问"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UITheme.style_title_label(title, 20, Color(1.0, 0.92, 0.48), 3)
	hdr.add_child(title)

	var offline_lbl := Label.new()
	offline_lbl.text = "离线优先 · 不会自动联网"
	offline_lbl.add_theme_font_size_override("font_size", 12)
	offline_lbl.add_theme_color_override("font_color", Color(0.68, 0.94, 0.80))
	hdr.add_child(offline_lbl)

	var close_btn := Button.new()
	close_btn.text = "关闭 [Esc]"
	close_btn.focus_mode = Control.FOCUS_ALL
	close_btn.custom_minimum_size = Vector2(104, 30)
	UITheme.style_button(close_btn, "compact_danger")
	close_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		close()
	)
	hdr.add_child(close_btn)
	vb.add_child(hdr)
	vb.add_child(UITheme.make_divider())

	var main := HBoxContainer.new()
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.add_theme_constant_override("separation", 8)
	vb.add_child(main)

	var tab_col := VBoxContainer.new()
	tab_col.custom_minimum_size = Vector2(148, 0)
	tab_col.add_theme_constant_override("separation", 6)
	main.add_child(tab_col)

	for i in range(TAB_NAMES.size()):
		var btn := Button.new()
		btn.text = TAB_NAMES[i]
		btn.custom_minimum_size = Vector2(148, 38)
		btn.focus_mode = Control.FOCUS_ALL
		btn.add_theme_font_size_override("font_size", 14)
		UITheme.style_button(btn, "tab_inactive")
		var tab_idx: int = i
		btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click", 0.03, -4.0)
			switch_tab(tab_idx)
		)
		tab_col.add_child(btn)
		tab_buttons.append(btn)

	var tab_hint := Label.new()
	tab_hint.text = "[J] 打开或关闭\n晨报按期号存档\n家事按来源合并"
	tab_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tab_hint.add_theme_font_size_override("font_size", 11)
	tab_hint.add_theme_color_override("font_color", Color(0.74, 0.82, 0.78, 0.92))
	tab_col.add_child(tab_hint)

	var content_panel := PanelContainer.new()
	content_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(content_panel, "card")
	main.add_child(content_panel)

	var content_vb := VBoxContainer.new()
	content_vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_vb.add_theme_constant_override("separation", 4)
	content_panel.add_child(content_vb)

	content_by_tab[TAB_NEWS] = _build_news_tab()
	content_by_tab[TAB_MEMORY] = _build_memory_tab()
	content_by_tab[TAB_TEACHING] = _build_teaching_tab()
	content_by_tab[TAB_ADVISOR] = _build_advisor_tab()
	for i in range(TAB_NAMES.size()):
		var page: Control = content_by_tab[i] as Control
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		page.size_flags_vertical = Control.SIZE_EXPAND_FILL
		page.visible = (i == current_tab)
		content_vb.add_child(page)

	switch_tab(current_tab)


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open(tab_idx: int = -1) -> void:
	if modal_root == null:
		return
	if controller != null:
		if bool(controller.is_game_over):
			return
		if controller.has_method("_is_any_blocking_modal_open") and bool(controller._is_any_blocking_modal_open()):
			return
		var tree: SceneTree = controller.get_tree()
		if tree != null and tree.paused:
			return
	if tab_idx >= 0:
		switch_tab(tab_idx)
	_lift_alert_for_journal()
	modal_root.visible = true
	refresh_all()
	if current_tab == TAB_ADVISOR:
		_build_advisor()


func close() -> void:
	_restore_alert_position()
	_cancel_advisor()
	if modal_root != null:
		modal_root.visible = false
	if controller != null and controller.has_method("_on_modal_closed"):
		controller._on_modal_closed()


func switch_tab(tab_idx: int) -> void:
	current_tab = clampi(tab_idx, 0, TAB_NAMES.size() - 1)
	for i in range(tab_buttons.size()):
		UITheme.style_button(tab_buttons[i], "tab_active" if i == current_tab else "tab_inactive")
	for i in range(TAB_NAMES.size()):
		if content_by_tab.has(i):
			(content_by_tab[i] as Control).visible = (i == current_tab)
	if current_tab == TAB_NEWS:
		refresh_news()
	elif current_tab == TAB_MEMORY:
		refresh_memory()
	elif current_tab == TAB_TEACHING:
		refresh_teaching()
	elif current_tab == TAB_ADVISOR:
		_build_advisor()


func refresh_all() -> void:
	refresh_news()
	refresh_memory()
	refresh_teaching()
	if current_tab == TAB_ADVISOR:
		_build_advisor()


# --- Morning post tab -------------------------------------------------------

func _build_news_tab() -> Control:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 5)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	root.add_child(actions)

	var publish_btn := Button.new()
	publish_btn.text = "发行本期晨报"
	publish_btn.custom_minimum_size = Vector2(150, 32)
	publish_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(publish_btn, "primary")
	publish_btn.pressed.connect(_publish_current_issue)
	actions.add_child(publish_btn)

	var resident_lbl := Label.new()
	resident_lbl.text = "人物："
	resident_lbl.add_theme_font_size_override("font_size", 12)
	actions.add_child(resident_lbl)

	news_resident_opt = OptionButton.new()
	news_resident_opt.custom_minimum_size = Vector2(120, 30)
	news_resident_opt.focus_mode = Control.FOCUS_ALL
	news_resident_opt.add_theme_font_size_override("font_size", 12)
	actions.add_child(news_resident_opt)

	var bio_btn := Button.new()
	bio_btn.text = "生成小传"
	bio_btn.focus_mode = Control.FOCUS_ALL
	bio_btn.custom_minimum_size = Vector2(94, 30)
	UITheme.style_button(bio_btn, "compact")
	bio_btn.pressed.connect(_generate_biography)
	actions.add_child(bio_btn)

	var chron_btn := Button.new()
	chron_btn.text = "编纂镇志"
	chron_btn.focus_mode = Control.FOCUS_ALL
	chron_btn.custom_minimum_size = Vector2(94, 30)
	UITheme.style_button(chron_btn, "compact")
	chron_btn.pressed.connect(_compile_chronicle)
	actions.add_child(chron_btn)

	news_status_lbl = Label.new()
	news_status_lbl.text = "本局尚未发行晨报。"
	news_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	news_status_lbl.add_theme_font_size_override("font_size", 12)
	news_status_lbl.add_theme_color_override("font_color", Color(0.78, 0.92, 0.94))
	root.add_child(news_status_lbl)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	root.add_child(body)

	var list_col := VBoxContainer.new()
	list_col.custom_minimum_size = Vector2(150, 0)
	list_col.add_theme_constant_override("separation", 4)
	body.add_child(list_col)

	var list_title := Label.new()
	list_title.text = "已发行期号"
	list_title.add_theme_font_size_override("font_size", 12)
	list_title.add_theme_color_override("font_color", Color(1.0, 0.88, 0.52))
	list_col.add_child(list_title)

	var list_scroll := ScrollContainer.new()
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	list_col.add_child(list_scroll)

	news_list_vb = VBoxContainer.new()
	news_list_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	news_list_vb.add_theme_constant_override("separation", 4)
	list_scroll.add_child(news_list_vb)

	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	text_col.add_theme_constant_override("separation", 4)
	body.add_child(text_col)

	var facts_title := Label.new()
	facts_title.text = "事实栏（日期、人名、产量与成交数字由本局数据填入）"
	facts_title.add_theme_font_size_override("font_size", 12)
	facts_title.add_theme_color_override("font_color", Color(1.0, 0.90, 0.58))
	text_col.add_child(facts_title)

	var facts_scroll := ScrollContainer.new()
	facts_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	facts_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	text_col.add_child(facts_scroll)

	news_facts_lbl = Label.new()
	news_facts_lbl.text = "尚无已发行正文。"
	news_facts_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	news_facts_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	news_facts_lbl.add_theme_font_size_override("font_size", 12)
	news_facts_lbl.add_theme_color_override("font_color", Color(0.95, 0.93, 0.86))
	facts_scroll.add_child(news_facts_lbl)

	var comment_title := Label.new()
	comment_title.text = "评论栏（离线撰写，与事实分栏）"
	comment_title.add_theme_font_size_override("font_size", 12)
	comment_title.add_theme_color_override("font_color", Color(0.72, 0.90, 1.0))
	text_col.add_child(comment_title)

	news_comment_lbl = Label.new()
	news_comment_lbl.text = "尚未发行。"
	news_comment_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	news_comment_lbl.add_theme_font_size_override("font_size", 12)
	news_comment_lbl.add_theme_color_override("font_color", Color(0.82, 0.90, 0.96))
	text_col.add_child(news_comment_lbl)

	var extra_scroll := ScrollContainer.new()
	extra_scroll.custom_minimum_size = Vector2(0, 78)
	extra_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(extra_scroll)

	news_extra_lbl = Label.new()
	news_extra_lbl.text = "小传与镇志只使用本局已发行内容和来源记录。"
	news_extra_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	news_extra_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	news_extra_lbl.add_theme_font_size_override("font_size", 12)
	news_extra_lbl.add_theme_color_override("font_color", Color(0.92, 0.88, 0.78))
	extra_scroll.add_child(news_extra_lbl)
	return root


func refresh_news() -> void:
	if controller == null or news_list_vb == null:
		return
	if not (controller.ai_press_state is Dictionary):
		controller.ai_press_state = NewspaperTask.make_default_state()
	_refresh_bio_options()
	_clear_children(news_list_vb)
	var press: Dictionary = controller.ai_press_state
	var order: Array = press.get("issue_order", []) if press.get("issue_order") is Array else []
	var chosen_btn: Button = null
	for i in range(order.size() - 1, -1, -1):
		var issue_no: int = int(order[i])
		var btn := Button.new()
		btn.text = "第 %d 期" % issue_no
		btn.focus_mode = Control.FOCUS_ALL
		btn.custom_minimum_size = Vector2(132, 30)
		btn.add_theme_font_size_override("font_size", 12)
		UITheme.style_button(btn, "tab_active" if issue_no == _selected_issue_no else "tab_inactive")
		btn.pressed.connect(_select_issue.bind(issue_no))
		news_list_vb.add_child(btn)
		if issue_no == _selected_issue_no:
			chosen_btn = btn
	if _selected_issue_no == 0 and not order.is_empty():
		_selected_issue_no = int(order[order.size() - 1])
		refresh_news()
		return
	if chosen_btn == null and not order.is_empty():
		_selected_issue_no = int(order[order.size() - 1])
		refresh_news()
		return
	if order.is_empty():
		news_status_lbl.text = "本局尚未发行晨报；点“发行本期晨报”会把当前公开事实写入第 %d 期。" % Data.current_issue_no(controller)
		news_facts_lbl.text = "尚无已发行正文，来源未知。"
		news_comment_lbl.text = "尚未发行。"
	else:
		_render_issue(_selected_issue_no)


func _select_issue(issue_no: int) -> void:
	_selected_issue_no = issue_no
	refresh_news()


func _render_issue(issue_no: int) -> void:
	var press: Dictionary = controller.ai_press_state
	var issues: Dictionary = press.get("issues", {}) if press.get("issues") is Dictionary else {}
	var rec_v: Variant = issues.get(str(issue_no), {})
	if not (rec_v is Dictionary) or (rec_v as Dictionary).is_empty():
		news_status_lbl.text = "第 %d 期不在存档中，来源未知。" % issue_no
		news_facts_lbl.text = "未找到已保存正文。"
		news_comment_lbl.text = "未找到已保存评论。"
		return
	var rec: Dictionary = rec_v as Dictionary
	var src_join: String = _join_sources(rec.get("sources", []))
	news_status_lbl.text = "正在阅读第 %d 期 · 第 %d 天（%s）%s" % [
		int(rec.get("issue_no", issue_no)),
		int(rec.get("day", 0)),
		str(rec.get("season_name", "")),
		(" · 来源：" + src_join) if not src_join.is_empty() else " · 来源：无公开交易号",
	]
	news_facts_lbl.text = str(rec.get("facts_column", "（空）"))
	news_comment_lbl.text = str(rec.get("commentary_column", "（空）"))


func _publish_current_issue() -> void:
	if controller == null:
		return
	var issue_no: int = Data.current_issue_no(controller)
	var facts: Dictionary = Data.build_press_facts(controller, issue_no)
	var rec: Dictionary = NewspaperTask.publish_or_get_issue(controller.ai_press_state, issue_no, facts)
	if not bool(rec.get("ok", false)):
		news_status_lbl.text = "发行失败：%s" % str(rec.get("reason", "未知原因"))
		return
	_selected_issue_no = issue_no
	refresh_news()
	if bool(rec.get("reused_archive", false)):
		news_status_lbl.text = "第 %d 期已存在，直接读取存档，没有重新生成。" % issue_no
	else:
		news_status_lbl.text = "已发行第 %d 期；正文与来源已写入本局存档。" % issue_no
		_request_save()


func _refresh_bio_options() -> void:
	if news_resident_opt == null:
		return
	var keep: int = news_resident_opt.get_selected_id()
	news_resident_opt.clear()
	var residents: Array[Dictionary] = Data.list_residents(controller)
	if residents.is_empty():
		news_resident_opt.add_item("无居民", 0)
		news_resident_opt.disabled = true
		return
	news_resident_opt.disabled = false
	for r in residents:
		news_resident_opt.add_item("%s (#%d)" % [str(r["name"]), int(r["rid"])], int(r["rid"]))
	if keep >= 0:
		for i in range(news_resident_opt.get_item_count()):
			if news_resident_opt.get_item_id(i) == keep:
				news_resident_opt.select(i)
				break


func _generate_biography() -> void:
	if controller == null or news_resident_opt == null or news_resident_opt.disabled:
		return
	var rid: int = news_resident_opt.get_selected_id()
	if rid <= 0:
		news_extra_lbl.text = "没有可用的居民号，无法生成小传。"
		return
	var rname: String = Data.resident_name(controller, rid)
	var rec: Dictionary = NewspaperTask.compile_biography(
		controller.ai_press_state, rid, rname, controller.ai_memory_state, controller.family_state
	)
	if not bool(rec.get("ok", false)):
		news_extra_lbl.text = "小传生成失败：%s" % str(rec.get("reason", "未知原因"))
		return
	news_extra_lbl.text = str(rec.get("text", ""))
	_request_save()


func _compile_chronicle() -> void:
	if controller == null:
		return
	var rec: Dictionary = NewspaperTask.compile_town_chronicle(controller.ai_press_state, controller.history_state)
	news_extra_lbl.text = str(rec.get("text", ""))
	_request_save()


# --- Memory tab ------------------------------------------------------------

func _build_memory_tab() -> Control:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 5)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	root.add_child(top)

	var who_lbl := Label.new()
	who_lbl.text = "居民："
	who_lbl.add_theme_font_size_override("font_size", 12)
	top.add_child(who_lbl)

	mem_resident_opt = OptionButton.new()
	mem_resident_opt.custom_minimum_size = Vector2(150, 30)
	mem_resident_opt.focus_mode = Control.FOCUS_ALL
	top.add_child(mem_resident_opt)
	mem_resident_opt.item_selected.connect(func(_idx: int) -> void:
		_render_memory()
	)

	var sync_btn := Button.new()
	sync_btn.text = "补录旧档家事记忆"
	sync_btn.focus_mode = Control.FOCUS_ALL
	sync_btn.custom_minimum_size = Vector2(154, 30)
	UITheme.style_button(sync_btn, "compact")
	sync_btn.pressed.connect(func() -> void:
		var res: Dictionary = Data.backfill_family_memories(controller)
		mem_status_lbl.text = "补录完成：新增 %d 条，跳过重复 %d 条。" % [int(res["added"]), int(res["skipped"])]
		refresh_memory()
		if int(res["added"]) > 0:
			_request_save()
	)
	top.add_child(sync_btn)

	mem_status_lbl = Label.new()
	mem_status_lbl.text = "家事记录只读；反思与目标分开保存。"
	mem_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mem_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mem_status_lbl.add_theme_font_size_override("font_size", 12)
	mem_status_lbl.add_theme_color_override("font_color", Color(0.78, 0.92, 0.94))
	top.add_child(mem_status_lbl)

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	root.add_child(body)

	var detail_scroll := ScrollContainer.new()
	detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(detail_scroll)

	mem_detail_lbl = Label.new()
	mem_detail_lbl.text = "本局暂无居民记忆记录。"
	mem_detail_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mem_detail_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mem_detail_lbl.add_theme_font_size_override("font_size", 12)
	mem_detail_lbl.add_theme_color_override("font_color", Color(0.94, 0.92, 0.86))
	detail_scroll.add_child(mem_detail_lbl)

	var goal_col := VBoxContainer.new()
	goal_col.custom_minimum_size = Vector2(268, 0)
	goal_col.add_theme_constant_override("separation", 5)
	body.add_child(goal_col)

	var goal_title := Label.new()
	goal_title.text = "从重要经历采纳人生目标"
	goal_title.add_theme_font_size_override("font_size", 12)
	goal_title.add_theme_color_override("font_color", Color(1.0, 0.90, 0.54))
	goal_col.add_child(goal_title)

	mem_goal_opt = OptionButton.new()
	mem_goal_opt.custom_minimum_size = Vector2(258, 30)
	mem_goal_opt.focus_mode = Control.FOCUS_ALL
	mem_goal_opt.add_theme_font_size_override("font_size", 11)
	goal_col.add_child(mem_goal_opt)

	mem_goal_edit = LineEdit.new()
	mem_goal_edit.text = "守住这段经历"
	mem_goal_edit.placeholder_text = "目标标题"
	mem_goal_edit.custom_minimum_size = Vector2(258, 30)
	goal_col.add_child(mem_goal_edit)

	mem_goal_btn = Button.new()
	mem_goal_btn.text = "采纳为居民目标"
	mem_goal_btn.focus_mode = Control.FOCUS_ALL
	mem_goal_btn.custom_minimum_size = Vector2(258, 32)
	UITheme.style_button(mem_goal_btn, "primary")
	mem_goal_btn.pressed.connect(_adopt_goal)
	goal_col.add_child(mem_goal_btn)

	var goal_note := Label.new()
	goal_note.text = "同一段经历只能采纳一次。"
	goal_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	goal_note.custom_minimum_size = Vector2(258, 0)
	goal_note.add_theme_font_size_override("font_size", 11)
	goal_note.add_theme_color_override("font_color", Color(0.80, 0.84, 0.86))
	goal_col.add_child(goal_note)
	return root


func refresh_memory() -> void:
	if controller == null or mem_resident_opt == null:
		return
	var backfill: Dictionary = Data.backfill_family_memories(controller)
	if int(backfill["added"]) > 0:
		mem_status_lbl.text = "已自动补录旧家事 %d 条；原始记录未改动。" % int(backfill["added"])
	_refresh_memory_residents()
	_render_memory()


func _refresh_memory_residents() -> void:
	var keep: int = mem_resident_opt.get_selected_id()
	mem_resident_opt.clear()
	var residents: Array[Dictionary] = Data.list_residents(controller)
	if residents.is_empty():
		mem_resident_opt.add_item("无居民", 0)
		mem_resident_opt.disabled = true
		return
	mem_resident_opt.disabled = false
	for r in residents:
		mem_resident_opt.add_item("%s (#%d)" % [str(r["name"]), int(r["rid"])], int(r["rid"]))
	if keep >= 0:
		for i in range(mem_resident_opt.get_item_count()):
			if mem_resident_opt.get_item_id(i) == keep:
				mem_resident_opt.select(i)
				break


func _render_memory() -> void:
	if controller == null or mem_detail_lbl == null:
		return
	var rid: int = mem_resident_opt.get_selected_id()
	if rid <= 0:
		mem_detail_lbl.text = "本局暂无在世居民，居民记忆未知。"
		_important_cache.clear()
		mem_goal_opt.clear()
		mem_goal_btn.disabled = true
		return
	var prof: Dictionary = ReflectionTask.query_combined_profile(controller.ai_memory_state, controller.family_state, rid)
	var rname: String = Data.resident_name(controller, rid)
	var lines: Array[String] = ["【%s · 居民 #%d】" % [rname, rid], ""]

	lines.append("一、家事原始记录（只读，最多 8 条）")
	var hh_mems: Array = prof.get("household_memories", []) if prof.get("household_memories") is Array else []
	if hh_mems.is_empty():
		lines.append("· 暂无家庭关系记忆。")
	else:
		for i in range(mini(hh_mems.size(), 8)):
			var mem_v: Variant = hh_mems[i]
			if mem_v is Dictionary:
				lines.append("· " + Households.format_memory_line(controller.family_state, mem_v))

	lines.append("")
	lines.append("二、近期反思（最多 8 条，含来源）")
	var recent: Array = prof.get("recent_reflections", []) if prof.get("recent_reflections") is Array else []
	if recent.is_empty():
		lines.append("· 暂无反思记录。")
	else:
		for item_v in recent:
			if item_v is Dictionary:
				var item: Dictionary = item_v as Dictionary
				lines.append("· %s [%s]（来源:%s）" % [
					_day_text(int(item.get("day", 1)), str(item.get("summary", ""))),
					str(item.get("source_type", "unknown")),
					str(item.get("source_id", "")),
				])

	lines.append("")
	lines.append("三、重要摘要与来源")
	var important: Array = prof.get("important_memories", []) if prof.get("important_memories") is Array else []
	_important_cache.clear()
	if important.is_empty():
		lines.append("· 暂无重要经历。")
	else:
		for item_v in important:
			if item_v is Dictionary:
				var item: Dictionary = item_v as Dictionary
				_important_cache.append((item as Dictionary).duplicate(true))
				lines.append("· %s（来源:%s）" % [
					_day_text(int(item.get("day", 1)), str(item.get("narrative", item.get("summary", "")))),
					str(item.get("source_id", "")),
				])
				var refl: String = str(item.get("reflection", ""))
				if not refl.is_empty():
					lines.append("  反思：" + refl)

	lines.append("")
	lines.append("四、已采纳目标")
	var goals: Array = prof.get("adopted_goals", []) if prof.get("adopted_goals") is Array else []
	if goals.is_empty():
		lines.append("· 暂无采纳目标。")
	else:
		for goal_v in goals:
			if goal_v is Dictionary:
				var goal: Dictionary = goal_v as Dictionary
				lines.append("· %s（来源:%s，状态:%s）" % [
					_day_text(int(goal.get("day", 1)), str(goal.get("title", ""))),
					str(goal.get("source_event_id", "")),
					str(goal.get("status", "")),
				])
	mem_detail_lbl.text = "\n".join(lines)

	mem_goal_opt.clear()
	for item in _important_cache:
		mem_goal_opt.add_item(_day_text(int(item.get("day", 1)), str(item.get("summary", ""))))
	mem_goal_btn.disabled = _important_cache.is_empty()


func _adopt_goal() -> void:
	if controller == null or mem_goal_btn.disabled:
		return
	var rid: int = mem_resident_opt.get_selected_id()
	var idx: int = mem_goal_opt.get_selected()
	if rid <= 0 or idx < 0 or idx >= _important_cache.size():
		mem_status_lbl.text = "请先选择一位居民和一条重要经历。"
		return
	var source: Dictionary = _important_cache[idx]
	var source_id: String = str(source.get("source_id", ""))
	var goal_id: String = "goal:" + source_id if not source_id.is_empty() else "goal:%d:%d" % [rid, idx]
	var res: Dictionary = ReflectionTask.adopt_life_goal(controller.ai_memory_state, rid, {
		"goal_id": goal_id,
		"title": mem_goal_edit.text.strip_edges() if not mem_goal_edit.text.strip_edges().is_empty() else "守住这段经历",
		"reason": "由居民重要经历采纳",
		"source_event_id": source_id,
		"day": int(source.get("day", 1)),
	})
	if bool(res.get("ok", false)):
		mem_status_lbl.text = "已采纳目标；来源事件号 %s。" % source_id
		_request_save()
	else:
		mem_status_lbl.text = "未采纳：%s" % str(res.get("reason", "未知原因"))
	_render_memory()


# --- Classroom tab ---------------------------------------------------------

func _build_teaching_tab() -> Control:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 5)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	root.add_child(top)

	var refresh_btn := Button.new()
	refresh_btn.text = "刷新本局报表"
	refresh_btn.focus_mode = Control.FOCUS_ALL
	refresh_btn.custom_minimum_size = Vector2(128, 30)
	UITheme.style_button(refresh_btn, "compact")
	refresh_btn.pressed.connect(func() -> void:
		refresh_teaching()
		teach_stage_lbl.text = "报表已刷新；已开题目的答案仍按开课时的报表计算。"
	)
	top.add_child(refresh_btn)

	teach_stage_lbl = Label.new()
	teach_stage_lbl.text = "尚未开课。"
	teach_stage_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	teach_stage_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	teach_stage_lbl.add_theme_font_size_override("font_size", 12)
	teach_stage_lbl.add_theme_color_override("font_color", Color(0.78, 0.92, 0.94))
	top.add_child(teach_stage_lbl)

	var report_scroll := ScrollContainer.new()
	report_scroll.custom_minimum_size = Vector2(0, 146)
	report_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(report_scroll)

	teach_report_lbl = Label.new()
	teach_report_lbl.text = "正在读取本局账本……"
	teach_report_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	teach_report_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	teach_report_lbl.add_theme_font_size_override("font_size", 12)
	teach_report_lbl.add_theme_color_override("font_color", Color(0.94, 0.92, 0.86))
	report_scroll.add_child(teach_report_lbl)

	teach_prompt_lbl = Label.new()
	teach_prompt_lbl.text = "先写下预测，再揭晓；代码算答案，讲解只解释口径与反例。"
	teach_prompt_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	teach_prompt_lbl.add_theme_font_size_override("font_size", 12)
	teach_prompt_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.52))
	root.add_child(teach_prompt_lbl)

	teach_prediction_edit = TextEdit.new()
	teach_prediction_edit.placeholder_text = "我的预测：现金充裕还是吃紧？为什么？"
	teach_prediction_edit.custom_minimum_size = Vector2(0, 58)
	teach_prediction_edit.add_theme_font_size_override("font_size", 12)
	root.add_child(teach_prediction_edit)

	teach_action_btn = Button.new()
	teach_action_btn.text = "用当前报表开课"
	teach_action_btn.focus_mode = Control.FOCUS_ALL
	teach_action_btn.custom_minimum_size = Vector2(180, 32)
	UITheme.style_button(teach_action_btn, "primary")
	teach_action_btn.pressed.connect(_on_teach_action)
	root.add_child(teach_action_btn)

	var explain_scroll := ScrollContainer.new()
	explain_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	explain_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(explain_scroll)

	teach_explain_lbl = Label.new()
	teach_explain_lbl.text = "尚未开课。"
	teach_explain_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	teach_explain_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	teach_explain_lbl.add_theme_font_size_override("font_size", 12)
	teach_explain_lbl.add_theme_color_override("font_color", Color(0.92, 0.94, 0.88))
	explain_scroll.add_child(teach_explain_lbl)
	return root


func refresh_teaching() -> void:
	if controller == null or teach_report_lbl == null:
		return
	var report: Dictionary = Data.build_finance_report(controller)
	_report_snapshot = report
	if not bool(report.get("ok", false)):
		teach_report_lbl.text = "本局尚无已结算交易，账本为空，无法生成本局课堂报表。期末数字未知，不能编造。"
		teach_action_btn.disabled = true
		if not _lesson.is_empty():
			teach_stage_lbl.text = "当前题目仍按旧报表 v%d 计算；本局暂无新报表。" % int(_lesson.get("report_version", 0))
		return
	teach_action_btn.disabled = false
	var src_join: String = _join_sources(report.get("source_tx_ids", []))
	teach_report_lbl.text = (
		"报表版本 v%d · %s\n%s\n"
		+ "交易净结余（现金口径）：%+d 金币\n"
		+ "已收成交额 %d 金币，采购支出 %d 金币\n"
		+ "应收货款：0 金币（%s）\n"
		+ "设备投资：0 金币（%s）\n"
		+ "期初现金：未知 → 期末现金余额未知\n"
		+ "%s\n来源交易号：%s"
	) % [
		int(report["report_version"]),
		str(report.get("period_label", "")),
		str(report.get("basis_note", "")),
		int(report.get("profit", 0)),
		int(report.get("income_cash", 0)),
		int(report.get("spend_cash", 0)),
		str(report.get("receivables_basis", "")),
		str(report.get("equipment_basis", "")),
		str(report.get("data_note", "")),
		src_join if not src_join.is_empty() else "无",
	]
	if _lesson.is_empty():
		teach_stage_lbl.text = "当前报表 v%d 可开课；先预测，再揭晓。" % int(report["report_version"])
	else:
		teach_stage_lbl.text = "当前题目按报表 v%d 计算；页面已更新到 v%d。" % [
			int(_lesson.get("report_version", 0)),
			int(report["report_version"]),
		]


func _on_teach_action() -> void:
	if controller == null or not bool(_report_snapshot.get("ok", false)):
		return
	if _lesson.is_empty() or str(_lesson.get("stage", "")) == "revealed":
		var created: Dictionary = TeachingTask.create_lesson(_report_snapshot)
		if not bool(created.get("ok", false)):
			teach_stage_lbl.text = "无法开课：%s" % str(created.get("reason", "未知原因"))
			return
		_lesson = created
		teach_prompt_lbl.text = str(created["prediction_prompt"])
		teach_stage_lbl.text = "等待预测 · 本题按报表 v%d 计算" % int(created["report_version"])
		teach_explain_lbl.text = "先写下预测，再点“揭晓答案”。"
		teach_action_btn.text = "揭晓答案"
		return
	var prediction: String = teach_prediction_edit.text.strip_edges()
	if prediction.is_empty():
		teach_stage_lbl.text = "请先写下你的预测，再揭晓答案。"
		teach_prediction_edit.grab_focus()
		return
	var revealed: Dictionary = TeachingTask.submit_prediction_and_reveal(_lesson, prediction)
	if not bool(revealed.get("ok", false)):
		teach_stage_lbl.text = "揭晓失败：%s" % str(revealed.get("reason", "未知原因"))
		return
	_lesson = revealed
	teach_stage_lbl.text = "已揭晓 · 答案按报表 v%d 计算" % int(revealed.get("report_version", 0))
	teach_explain_lbl.text = str(revealed.get("explanation", ""))
	teach_action_btn.text = "按当前报表再开一课"


# --- Advisor tab -----------------------------------------------------------

func _build_advisor_tab() -> Control:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)

	advisor_note_lbl = Label.new()
	advisor_note_lbl.text = "用本局数据生成经营、外交和建造建议；确认前不会建造或扣料。"
	advisor_note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	advisor_note_lbl.add_theme_font_size_override("font_size", 12)
	advisor_note_lbl.add_theme_color_override("font_color", Color(0.80, 0.90, 0.94))
	root.add_child(advisor_note_lbl)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)

	advisor_box = VBoxContainer.new()
	advisor_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	advisor_box.add_theme_constant_override("separation", 6)
	scroll.add_child(advisor_box)
	return root


func _build_advisor() -> void:
	if advisor_box == null or _advisor_built:
		return
	advisor_note_lbl.text = "经营、外交和建造建议都使用本局数据；可先看草案再决定。"
	_advisor_built = true
	TownAdvisor.build(controller, advisor_box)


func _cancel_advisor() -> void:
	if not _advisor_built:
		return
	_advisor_built = false
	TownAdvisor.cancel(controller)


# --- Helpers ---------------------------------------------------------------

## Moves the top alert to the screen edge while the journal is open.
func _lift_alert_for_journal() -> void:
	if _alert_moved or controller == null:
		return
	var alert: Control = controller.get("alert_panel") as Control
	if alert == null or not is_instance_valid(alert):
		return
	_alert_original_y = alert.position.y
	_alert_moved = true
	alert.position.y = 0.0


func _restore_alert_position() -> void:
	if not _alert_moved:
		return
	_alert_moved = false
	if controller == null:
		return
	var alert: Control = controller.get("alert_panel") as Control
	if alert != null and is_instance_valid(alert):
		alert.position.y = _alert_original_y


func _day_text(day_num: int, text: String) -> String:
	var clean: String = text.strip_edges()
	return clean if clean.begins_with("第") else "第%d天 %s" % [day_num, clean]


func _clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


func _join_sources(values: Variant) -> String:
	if not (values is Array):
		return ""
	var out: Array[String] = []
	for v in values as Array:
		var s: String = str(v)
		if s.is_empty() or out.has(s):
			continue
		out.append(s)
		if out.size() >= MAX_SOURCE_LINE:
			break
	if out.size() < (values as Array).size():
		return ", ".join(out) + " …"
	return ", ".join(out)


func _request_save() -> void:
	if controller != null and controller.has_method("_save_checkpoint"):
		controller._save_checkpoint()
