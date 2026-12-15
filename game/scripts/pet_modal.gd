# Usage: var modal := PetModal.new(); modal.build(controller, modal_layer, ui_theme); modal.open()
# Runtime: Godot 4.8 GDScript (relies on UITheme and controller pet APIs).
# Does: Renders the stray cat feeding, naming, and companion assignment modal (requires 3 daily bread feeds to adopt).
# Does not: Apply draft name or companion changes before the player presses confirm.
class_name PetModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var _resolving: bool = false
var _draft_companion_rid: int = 0

var title_lbl: Label
var status_lbl: Label
var feed_btn: Button
var adopt_panel: PanelContainer
var lock_lbl: Label
var name_edit: LineEdit
var companion_vb: VBoxContainer
var confirm_btn: Button
var feedback_lbl: Label


## Builds the pet interaction modal inside modal_layer.
func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller

	modal_root = ColorRect.new()
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.72)
	modal_root.mouse_filter = Control.MOUSE_FILTER_STOP
	modal_root.visible = false
	modal_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	modal_root.theme = ui_theme
	modal_layer.add_child(modal_root)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(640, 520)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	title_lbl = Label.new()
	title_lbl.text = "小镇橘猫"
	UITheme.style_title_label(title_lbl, 20, Color(1.0, 0.92, 0.48), 3)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title_lbl)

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

	status_lbl = Label.new()
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.add_theme_font_size_override("font_size", 13)
	status_lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.84))
	vb.add_child(status_lbl)

	var feed_card := PanelContainer.new()
	UITheme.style_panel(feed_card, "card_inner")
	var fhb := HBoxContainer.new()
	fhb.add_theme_constant_override("separation", 10)
	feed_card.add_child(fhb)

	var f_desc := Label.new()
	f_desc.text = "每日可喂食 1 份面包，累计喂熟 3 次即可正式领养、起名并指定陪伴镇民。"
	f_desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	f_desc.add_theme_font_size_override("font_size", 12)
	f_desc.add_theme_color_override("font_color", Color(0.84, 0.82, 0.76))
	fhb.add_child(f_desc)

	feed_btn = Button.new()
	feed_btn.text = "喂 1 面包"
	feed_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(feed_btn, "primary")
	feed_btn.pressed.connect(_on_feed_pressed)
	fhb.add_child(feed_btn)
	vb.add_child(feed_card)

	lock_lbl = Label.new()
	lock_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lock_lbl.add_theme_font_size_override("font_size", 13)
	lock_lbl.add_theme_color_override("font_color", Color(1.0, 0.84, 0.45))
	vb.add_child(lock_lbl)

	adopt_panel = PanelContainer.new()
	adopt_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	UITheme.style_panel(adopt_panel, "card_inner")
	var avb := VBoxContainer.new()
	avb.add_theme_constant_override("separation", 8)
	adopt_panel.add_child(avb)

	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 8)
	var n_lbl := Label.new()
	n_lbl.text = "宠物名字 (1~8字):"
	n_lbl.add_theme_font_size_override("font_size", 13)
	name_row.add_child(n_lbl)

	name_edit = LineEdit.new()
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.placeholder_text = "例如：小橘"
	name_row.add_child(name_edit)
	avb.add_child(name_row)

	var c_title := Label.new()
	c_title.text = "选择在镇陪伴镇民（点选后需点击下方确认才会生效）："
	c_title.add_theme_font_size_override("font_size", 12)
	c_title.add_theme_color_override("font_color", Color(0.76, 0.88, 0.95))
	avb.add_child(c_title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	avb.add_child(scroll)

	companion_vb = VBoxContainer.new()
	companion_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	companion_vb.add_theme_constant_override("separation", 4)
	scroll.add_child(companion_vb)

	confirm_btn = Button.new()
	confirm_btn.text = "确认领养与陪伴安排"
	confirm_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(confirm_btn, "primary")
	confirm_btn.pressed.connect(_on_confirm_pressed)
	avb.add_child(confirm_btn)

	vb.add_child(adopt_panel)

	feedback_lbl = Label.new()
	feedback_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	feedback_lbl.add_theme_font_size_override("font_size", 13)
	vb.add_child(feedback_lbl)


## Opens the pet modal and initializes draft inputs from current pet state.
func open() -> void:
	if modal_root == null or controller == null:
		return
	var pstate: Dictionary = controller.pet_state
	_draft_companion_rid = int(pstate.get("companion_rid", 0))
	name_edit.text = str(pstate.get("name", ""))
	feedback_lbl.text = ""
	modal_root.visible = true
	refresh()


## Closes the modal without applying unconfirmed edits.
func close() -> void:
	if modal_root == null:
		return
	modal_root.visible = false
	if controller != null and controller.has_method("_on_modal_closed"):
		controller._on_modal_closed()


## Returns true when the pet modal is visible.
func is_open() -> bool:
	return modal_root != null and modal_root.visible


## Updates feed progress, companion buttons, and status text.
func refresh() -> void:
	if not is_open() or controller == null:
		return
	var ps: Dictionary = controller.pet_state
	var p_name: String = str(ps.get("name", ""))
	var feed_cnt: int = int(ps.get("feed_count", 0))
	var last_day: int = int(ps.get("last_fed_day", 0))
	var is_adopted: bool = bool(ps.get("adopted", false))
	var comp_rid: int = int(ps.get("companion_rid", 0))

	title_lbl.text = "镇猫【%s】" % p_name if not p_name.is_empty() else "常来的小橘猫"

	var owner_desc: String = "暂无指定"
	if comp_rid > 0:
		var owner_v: Node2D = controller.get_villager_by_resident_id(comp_rid)
		if owner_v != null and is_instance_valid(owner_v) and not bool(owner_v.is_dead):
			owner_desc = "#%d %s" % [comp_rid, str(owner_v.villager_name)]
	var home_c := Vector2i(int(ps.get("home_cx", 0)), int(ps.get("home_cy", 0)))
	status_lbl.text = "亲密喂食：%d / 3 次  |  状态：%s  |  当前归属：%s  |  家格：(%d, %d)" % [
		feed_cnt,
		"已领养" if is_adopted else "熟络中（需喂满 3 天）",
		owner_desc,
		home_c.x,
		home_c.y,
	]

	var fed_today: bool = (last_day >= int(controller.total_days_survived))
	var bread_cnt: int = int(controller.resources.get("ration", 0))
	var can_feed: bool = not fed_today and bread_cnt >= 1
	feed_btn.disabled = not can_feed
	if fed_today:
		feed_btn.text = "今日已喂（第 %d 天）" % last_day
	elif bread_cnt < 1:
		feed_btn.text = "缺面包（库存 0）"
	else:
		feed_btn.text = "喂 1 面包（库存 %d）" % bread_cnt
	UITheme.style_button(feed_btn, "primary" if can_feed else "secondary")

	lock_lbl.visible = not is_adopted
	if not is_adopted:
		lock_lbl.text = "还差 %d 次每日喂食即可解锁领养与取名。" % maxi(1, 3 - feed_cnt)
	adopt_panel.visible = is_adopted

	for ch in companion_vb.get_children():
		ch.queue_free()

	if is_adopted:
		for v in controller.villagers:
			if not is_instance_valid(v) or bool(v.is_dead):
				continue
			var rid: int = int(v.resident_id)
			var is_exp: bool = (int(v.state) == int(v.State.ON_EXPEDITION))
			var btn := Button.new()
			btn.focus_mode = Control.FOCUS_NONE
			var sel_mark: String = " [待确认]" if rid == _draft_companion_rid else ""
			var exp_mark: String = "（远征离镇中）" if is_exp else ""
			btn.text = "#%d %s%s%s" % [rid, str(v.villager_name), exp_mark, sel_mark]
			UITheme.style_button(btn, "pill_active" if rid == _draft_companion_rid else "pill_inactive")
			var pick_rid: int = rid
			btn.pressed.connect(func() -> void:
				_draft_companion_rid = pick_rid
				refresh()
			)
			companion_vb.add_child(btn)


func _on_feed_pressed() -> void:
	if _resolving or controller == null:
		return
	_resolving = true
	var res: Dictionary = controller.feed_pet_bread()
	_resolving = false
	if bool(res.get("ok", false)):
		SfxManager.play_sfx("celebrate", 0.05, -2.0)
		feedback_lbl.text = str(res.get("message", "小猫开心地吃下了面包！"))
		feedback_lbl.add_theme_color_override("font_color", Color(0.56, 0.96, 0.68))
	else:
		SfxManager.play_sfx("click", 0.04, -3.0)
		feedback_lbl.text = str(res.get("reason", "当前不能喂食"))
		feedback_lbl.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
	refresh()


func _on_confirm_pressed() -> void:
	if _resolving or controller == null:
		return
	_resolving = true
	var res: Dictionary = controller.confirm_pet_adoption(name_edit.text, _draft_companion_rid)
	_resolving = false
	if bool(res.get("ok", false)):
		SfxManager.play_sfx("build", 0.05, -2.0)
		feedback_lbl.text = str(res.get("message", "领养信息已保存！"))
		feedback_lbl.add_theme_color_override("font_color", Color(0.56, 0.96, 0.68))
	else:
		SfxManager.play_sfx("click", 0.04, -3.0)
		feedback_lbl.text = str(res.get("reason", "输入有误"))
		feedback_lbl.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
	refresh()
