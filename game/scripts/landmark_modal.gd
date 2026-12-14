# Usage: var modal := LandmarkModal.new(); modal.build(controller, modal_layer, ui_theme); modal.open(landmark_id)
# Runtime: Godot 4.8 GDScript (relies on UITheme, Landmarks, and controller landmark APIs).
# Does: Renders and handles the frontier landmark investigation modal for old villages, ancient wells, and mine shafts.
# Does not: Mutate world occupancy, resources, or saves directly; delegates all decisions to controller.resolve_landmark_action().
class_name LandmarkModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var current_landmark_id: String = ""
var _resolving: bool = false

var title_lbl: Label
var meta_lbl: Label
var desc_lbl: Label
var status_lbl: Label
var actions_vb: VBoxContainer
var pending_panel: PanelContainer
var pending_lbl: Label
var claim_btn: Button
var feedback_lbl: Label


## Builds the landmark investigation modal tree inside modal_layer.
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
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 24)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(640, 440)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	card.add_child(vb)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	title_lbl = Label.new()
	title_lbl.text = "地标调查"
	UITheme.style_title_label(title_lbl, 20, Color(1.0, 0.92, 0.48), 3)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title_lbl)

	var close_btn := Button.new()
	close_btn.text = "关闭（不做决定）"
	close_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(close_btn, "compact_danger")
	close_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		close()
	)
	hdr.add_child(close_btn)
	vb.add_child(hdr)

	meta_lbl = Label.new()
	meta_lbl.add_theme_font_size_override("font_size", 12)
	meta_lbl.add_theme_color_override("font_color", Color(0.75, 0.80, 0.88))
	vb.add_child(meta_lbl)

	desc_lbl = Label.new()
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_lbl.add_theme_font_size_override("font_size", 14)
	desc_lbl.add_theme_color_override("font_color", Color(0.95, 0.92, 0.84))
	vb.add_child(desc_lbl)

	status_lbl = Label.new()
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.add_theme_font_size_override("font_size", 13)
	vb.add_child(status_lbl)

	pending_panel = PanelContainer.new()
	UITheme.style_panel(pending_panel, "card_inner")
	pending_panel.visible = false
	var pvb := HBoxContainer.new()
	pvb.add_theme_constant_override("separation", 8)
	pending_lbl = Label.new()
	pending_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pending_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pending_lbl.add_theme_font_size_override("font_size", 13)
	pending_lbl.add_theme_color_override("font_color", Color(0.98, 0.86, 0.45))
	pvb.add_child(pending_lbl)
	claim_btn = Button.new()
	claim_btn.text = "领取待领物资"
	claim_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(claim_btn, "primary")
	claim_btn.pressed.connect(_on_claim_pending_pressed)
	pvb.add_child(claim_btn)
	pending_panel.add_child(pvb)
	vb.add_child(pending_panel)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(scroll)

	actions_vb = VBoxContainer.new()
	actions_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions_vb.add_theme_constant_override("separation", 8)
	scroll.add_child(actions_vb)

	feedback_lbl = Label.new()
	feedback_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	feedback_lbl.add_theme_font_size_override("font_size", 13)
	vb.add_child(feedback_lbl)


## Opens the modal for landmark_id if found and unlocked.
func open(landmark_id: String) -> void:
	if modal_root == null or controller == null:
		return
	current_landmark_id = landmark_id
	feedback_lbl.text = ""
	modal_root.visible = true
	refresh()


## Closes the modal without taking any action on unresolved landmarks.
func close() -> void:
	if modal_root == null:
		return
	modal_root.visible = false
	current_landmark_id = ""
	if controller != null and controller.has_method("_on_modal_closed"):
		controller._on_modal_closed()


## Returns true while the landmark modal is visible.
func is_open() -> bool:
	return modal_root != null and modal_root.visible


## Rebuilds the displayed details, status, and action buttons for current_landmark_id.
func refresh() -> void:
	if not is_open() or controller == null:
		return
	for ch in actions_vb.get_children():
		ch.queue_free()

	var lm: Dictionary = controller.get_landmark_info(current_landmark_id)
	if lm.is_empty():
		title_lbl.text = "地标"
		meta_lbl.text = ""
		desc_lbl.text = "未找到对应地标数据。"
		status_lbl.text = ""
		pending_panel.visible = false
		return

	var ltype: String = str(lm.get("type", ""))
	var outcome: String = str(lm.get("outcome", ""))
	var def: Dictionary = Landmarks.CATALOG.get(ltype, {})
	var cell: Vector2i = lm.get("cell", Vector2i.ZERO)

	title_lbl.text = Landmarks.get_display_name(ltype, outcome)
	meta_lbl.text = "地点编号 %s · 坐标 (%d, %d)" % [current_landmark_id, cell.x, cell.y]
	desc_lbl.text = str(def.get("summary", ""))

	if outcome.is_empty():
		status_lbl.text = "状态：尚未决定（可直接关闭窗口，稍后再来做选择）"
		status_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.48))
	else:
		var out_def: Dictionary = (def.get("outcomes", {}) as Dictionary).get(outcome, {})
		var rec_prefix := "勘查记录：" if ltype == "mine_shaft" else "处理结果："
		status_lbl.text = "%s%s" % [rec_prefix, str(out_def.get("desc", outcome))]
		status_lbl.add_theme_color_override("font_color", Color(0.56, 0.94, 0.72))

	var pending_r: Dictionary = lm.get("pending_rewards", {})
	if pending_r is Dictionary and not pending_r.is_empty():
		var parts: Array[String] = []
		for rk in pending_r.keys():
			parts.append("%s ×%d" % [GameData.get_resource_name(str(rk)), int(pending_r[rk])])
		pending_lbl.text = "仓库已满，尚有待领物资：%s" % "、".join(parts)
		pending_panel.visible = true
	else:
		pending_panel.visible = false

	var snap_res: Dictionary = controller.resources.duplicate()
	var acts: Array[Dictionary] = Landmarks.build_action_states(lm, snap_res)
	for act in acts:
		var card := PanelContainer.new()
		UITheme.style_panel(card, "card_inner")
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		card.add_child(row)

		var info_vb := VBoxContainer.new()
		info_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vb.add_theme_constant_override("separation", 2)
		row.add_child(info_vb)

		var lbl := Label.new()
		lbl.text = str(act["label"])
		lbl.add_theme_font_size_override("font_size", 15)
		lbl.add_theme_color_override("font_color", Color(0.98, 0.94, 0.84))
		info_vb.add_child(lbl)

		var d_lbl := Label.new()
		d_lbl.text = str(act["desc"])
		d_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d_lbl.add_theme_font_size_override("font_size", 12)
		d_lbl.add_theme_color_override("font_color", Color(0.76, 0.80, 0.86))
		info_vb.add_child(d_lbl)

		var btn := Button.new()
		btn.focus_mode = Control.FOCUS_NONE
		var is_enabled: bool = bool(act["enabled"])
		btn.disabled = not is_enabled
		if outcome.is_empty():
			if is_enabled:
				btn.text = str(act["label"])
			else:
				btn.text = "%s（%s）" % [str(act["label"]), str(act["reason"])]
		else:
			btn.text = "已不可选"
		UITheme.style_button(btn, "primary" if is_enabled else "secondary")
		var aid: String = str(act["id"])
		btn.pressed.connect(func() -> void:
			_on_action_pressed(aid)
		)
		row.add_child(btn)
		actions_vb.add_child(card)

	if ltype == "mine_shaft" and controller.has_method("can_start_cave_run"):
		var cave_card := PanelContainer.new()
		UITheme.style_panel(cave_card, "card_inner")
		var crow := HBoxContainer.new()
		crow.add_theme_constant_override("separation", 10)
		cave_card.add_child(crow)

		var cinfo := VBoxContainer.new()
		cinfo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cinfo.add_theme_constant_override("separation", 2)
		crow.add_child(cinfo)

		var clbl := Label.new()
		clbl.text = "矿洞地下探险（携 6 格灯油）"
		clbl.add_theme_font_size_override("font_size", 15)
		clbl.add_theme_color_override("font_color", Color(0.98, 0.90, 0.56))
		cinfo.add_child(clbl)

		var cdesc := Label.new()
		cdesc.text = "耗费 4 面包、4 清水下洞（不动用镇民），沿暗河或浅矿岔路探索可带回铁矿、蓝图与化石藏品。"
		cdesc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cdesc.add_theme_font_size_override("font_size", 12)
		cdesc.add_theme_color_override("font_color", Color(0.78, 0.84, 0.90))
		cinfo.add_child(cdesc)

		var cbtn := Button.new()
		cbtn.focus_mode = Control.FOCUS_NONE
		if controller.has_cave_active_or_pending():
			cbtn.text = "继续探洞"
			UITheme.style_button(cbtn, "gold")
			cbtn.pressed.connect(func() -> void:
				SfxManager.play_sfx("click", 0.04, -3.0)
				close()
				controller.open_cave_modal()
			)
		else:
			var cchk: Dictionary = controller.can_start_cave_run(current_landmark_id)
			var cok: bool = bool(cchk.get("ok", false))
			cbtn.disabled = not cok
			cbtn.text = "下洞" if cok else ("下洞（%s）" % str(cchk.get("reason", "")))
			UITheme.style_button(cbtn, "primary" if cok else "secondary")
			var cap_lm: String = current_landmark_id
			cbtn.pressed.connect(func() -> void:
				var sres: Dictionary = controller.start_cave_run(cap_lm)
				if bool(sres.get("ok", false)):
					SfxManager.play_sfx("build", 0.05, -2.0)
					close()
					controller.open_cave_modal()
				else:
					SfxManager.play_sfx("click", 0.04, -3.0)
					feedback_lbl.text = str(sres.get("reason", "无法下洞"))
					refresh()
			)
		crow.add_child(cbtn)
		actions_vb.add_child(cave_card)


func _on_action_pressed(action_id: String) -> void:
	if _resolving or controller == null or current_landmark_id.is_empty():
		return
	_resolving = true
	var res: Dictionary = controller.resolve_landmark_action(current_landmark_id, action_id)
	_resolving = false
	if bool(res.get("ok", false)):
		SfxManager.play_sfx("build", 0.05, -2.0)
		feedback_lbl.text = str(res.get("message", "已处理"))
		feedback_lbl.add_theme_color_override("font_color", Color(0.55, 0.96, 0.68))
	else:
		SfxManager.play_sfx("click", 0.04, -3.0)
		feedback_lbl.text = str(res.get("reason", "无法执行"))
		feedback_lbl.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
	refresh()


func _on_claim_pending_pressed() -> void:
	if _resolving or controller == null or current_landmark_id.is_empty():
		return
	_resolving = true
	var claimed: Dictionary = controller.claim_landmark_rewards(current_landmark_id)
	_resolving = false
	if claimed.is_empty():
		feedback_lbl.text = "仓库当前仍无多余空位，待清理库存后再试。"
		feedback_lbl.add_theme_color_override("font_color", Color(1.0, 0.72, 0.38))
	else:
		feedback_lbl.text = "已领取部分或全部待领物资！"
		feedback_lbl.add_theme_color_override("font_color", Color(0.55, 0.96, 0.68))
	refresh()
