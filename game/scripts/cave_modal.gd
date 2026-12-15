# Usage: cave_modal = CaveModal.new(); cave_modal.build(self, modal_layer, ui_theme); cave_modal.open()
# Runtime: Godot 4.8 GDScript UI modal built with UITheme and custom 2D node-graph canvas.
# Does: Draws the 6-node branching underground cavern map with bidirectional edges, remaining oil, return-distance warning,
# scavenge backpack, voluntary retreat, and atomic pending claim while letting surface time & alerts continue running.
# Does not: Pause world time or mutate controller resources directly outside controller cave APIs.
class_name CaveModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var _action_lock: bool = false

var header_info_lbl: Label
var warning_lbl: Label
var bag_lbl: Label
var map_canvas: Control
var node_btns: Dictionary = {}
var action_row: HBoxContainer
var retreat_btn: Button
var claim_btn: Button
var feedback_lbl: Label


class _CaveMapCanvas extends Control:
	var state_ref: Dictionary = {}

	func _draw() -> void:
		var sz: Vector2 = size
		draw_rect(Rect2(Vector2.ZERO, sz), Color(0.08, 0.09, 0.12, 0.96), true)
		draw_rect(Rect2(Vector2.ZERO, sz), Color(0.32, 0.28, 0.24, 0.8), false, 2.0)

		var ar: Dictionary = state_ref.get("active_run", {})
		var cur_node: String = str(ar.get("current_node", ""))
		var visited: Dictionary = ar.get("visited", {})
		var drawn_edges: Dictionary = {}

		for nid in CaveRun.NODE_ORDER:
			var ndef: Dictionary = CaveRun.NODES[nid]
			var p0: Vector2 = (ndef["pos"] as Vector2) * sz
			for nb in ndef["neighbors"]:
				var nbs: String = str(nb)
				var ek: String = "%s-%s" % [nid, nbs] if nid < nbs else "%s-%s" % [nbs, nid]
				if drawn_edges.has(ek):
					continue
				drawn_edges[ek] = true
				var p1: Vector2 = ((CaveRun.NODES[nbs] as Dictionary)["pos"] as Vector2) * sz
				var is_adj: bool = (nid == cur_node or nbs == cur_node)
				var col: Color = Color(0.95, 0.78, 0.36, 0.90) if is_adj else Color(0.36, 0.42, 0.52, 0.55)
				draw_line(p0, p1, col, 3.0 if is_adj else 2.0, true)

		for nid in CaveRun.NODE_ORDER:
			var ndef: Dictionary = CaveRun.NODES[nid]
			var p: Vector2 = (ndef["pos"] as Vector2) * sz
			var is_cur: bool = (nid == cur_node)
			var is_vis: bool = bool(visited.get(nid, false))
			if is_cur:
				draw_circle(p, 26.0, Color(0.98, 0.80, 0.28, 0.25))
			elif not is_vis:
				draw_circle(p, 22.0, Color(0.16, 0.18, 0.22, 0.85))
				draw_arc(p, 22.0, 0.0, TAU, 24, Color(0.45, 0.48, 0.58, 0.7), 1.5)


func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller

	modal_root = ColorRect.new()
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.64)
	modal_root.mouse_filter = Control.MOUSE_FILTER_STOP
	modal_root.visible = false
	modal_root.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	modal_root.theme = ui_theme
	modal_layer.add_child(modal_root)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 42)
	margin.add_theme_constant_override("margin_right", 42)
	margin.add_theme_constant_override("margin_top", 92)
	margin.add_theme_constant_override("margin_bottom", 30)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(860, 520)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	card.add_child(vb)

	# --- HEADER ---
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	var title := Label.new()
	title.text = "地下矿洞探险 · 岔路与灯油路线图"
	UITheme.style_title_label(title, 20, Color(1.0, 0.90, 0.46), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	header_info_lbl = Label.new()
	header_info_lbl.add_theme_font_size_override("font_size", 13)
	header_info_lbl.add_theme_color_override("font_color", Color(0.95, 0.88, 0.56))
	hdr.add_child(header_info_lbl)

	var hide_btn := Button.new()
	hide_btn.text = "收起地图"
	hide_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(hide_btn, "compact")
	hide_btn.pressed.connect(func() -> void:
		SfxManager.play_sfx("click", 0.04, -3.0)
		close()
	)
	hdr.add_child(hide_btn)
	vb.add_child(hdr)

	warning_lbl = Label.new()
	warning_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warning_lbl.add_theme_font_size_override("font_size", 12)
	warning_lbl.add_theme_color_override("font_color", Color(1.0, 0.62, 0.40))
	vb.add_child(warning_lbl)

	# --- GRAPH CANVAS WITH NODE BUTTONS ---
	map_canvas = _CaveMapCanvas.new()
	map_canvas.custom_minimum_size = Vector2(820, 270)
	map_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(map_canvas)

	for nid in CaveRun.NODE_ORDER:
		var ndef: Dictionary = CaveRun.NODES[nid]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(116, 48)
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 12)
		var pos_frac: Vector2 = ndef["pos"]
		btn.anchor_left = pos_frac.x
		btn.anchor_right = pos_frac.x
		btn.anchor_top = pos_frac.y
		btn.anchor_bottom = pos_frac.y
		btn.offset_left = -58
		btn.offset_right = 58
		btn.offset_top = -24
		btn.offset_bottom = 24
		var cap_nid: String = nid
		btn.pressed.connect(func() -> void:
			_on_step_node_pressed(cap_nid)
		)
		map_canvas.add_child(btn)
		node_btns[nid] = btn

	bag_lbl = Label.new()
	bag_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bag_lbl.add_theme_font_size_override("font_size", 13)
	bag_lbl.add_theme_color_override("font_color", Color(0.84, 0.94, 0.88))
	vb.add_child(bag_lbl)

	action_row = HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 10)
	vb.add_child(action_row)

	retreat_btn = Button.new()
	retreat_btn.text = "主动撤离（普通物资减半）"
	retreat_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(retreat_btn, "compact_danger")
	retreat_btn.pressed.connect(_on_retreat_pressed)
	action_row.add_child(retreat_btn)

	claim_btn = Button.new()
	claim_btn.text = "一次性结清带回地面"
	claim_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(claim_btn, "gold")
	claim_btn.pressed.connect(_on_claim_pressed)
	action_row.add_child(claim_btn)

	feedback_lbl = Label.new()
	feedback_lbl.text = ""
	feedback_lbl.add_theme_font_size_override("font_size", 12)
	feedback_lbl.add_theme_color_override("font_color", Color(0.68, 0.96, 0.72))
	vb.add_child(feedback_lbl)


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open() -> void:
	if modal_root == null:
		return
	feedback_lbl.text = ""
	_action_lock = false
	modal_root.visible = true
	refresh()


func close() -> void:
	if modal_root != null:
		modal_root.visible = false
	if controller != null and controller.has_method("_on_modal_closed"):
		controller._on_modal_closed()


func refresh() -> void:
	if controller == null or modal_root == null or not modal_root.visible:
		return
	var cstate: Dictionary = controller.cave_state if controller.cave_state is Dictionary else CaveRun.make_default_state()
	if map_canvas is _CaveMapCanvas:
		(map_canvas as _CaveMapCanvas).state_ref = cstate
		map_canvas.queue_redraw()

	var ar: Dictionary = cstate.get("active_run", {})
	var pc: Dictionary = cstate.get("pending_claim", {})

	if not ar.is_empty():
		var cur: String = str(ar.get("current_node", "entrance"))
		var oil: int = int(ar.get("oil", 0))
		var dist_home: int = CaveRun.get_dist_to_entrance(cur)
		var visited: Dictionary = ar.get("visited", {})
		var nbrs: Array = (CaveRun.NODES[cur] as Dictionary).get("neighbors", [])

		header_info_lbl.text = "第 %d 趟 · 位置：%s · 余油 %d/%d · 回洞口最短 %d 步" % [
			int(ar.get("run_id", 1)),
			str((CaveRun.NODES[cur] as Dictionary)["name"]),
			oil,
			CaveRun.START_OIL,
			dist_home,
		]
		if oil < dist_home:
			warning_lbl.text = "危险：剩余灯油（%d）已不足以安全走回洞口（需 %d 步），强行耗尽将触发紧急撤离并损失半数普通物资！" % [oil, dist_home]
		elif oil == dist_home and cur != "entrance":
			warning_lbl.text = "提示：余油刚好够沿最短路返回洞口（%d 步）；若再向深处走将无法靠剩余灯油返程！" % dist_home
		else:
			warning_lbl.text = "说明：点击高亮邻接点前进（每次耗 1 油）。仅首次抵达新点获取战利品，重复路过只耗油。"

		bag_lbl.text = "当前探洞背包：%s" % _format_loot_summary(ar.get("bag_resources", {}), ar.get("bag_collectibles", {}), {})
		retreat_btn.visible = (cur != "entrance")
		claim_btn.visible = false

		for nid in CaveRun.NODE_ORDER:
			var btn: Button = node_btns[nid]
			var ndef: Dictionary = CaveRun.NODES[nid]
			var is_cur: bool = (nid == cur)
			var is_vis: bool = bool(visited.get(nid, false))
			var is_adj: bool = nbrs.has(nid)
			btn.disabled = (not is_adj) or oil <= 0 or _action_lock
			if is_cur:
				UITheme.style_button(btn, "gold")
				btn.text = "%s\n[当前位置]" % str(ndef["name"])
			elif is_adj:
				var pstep: Dictionary = CaveRun.preview_step(cstate, nid)
				var warn_tag: String = " ⚠回不去" if bool(pstep.get("unsafe_return", false)) else ""
				var vis_tag: String = "已搜" if is_vis else "未探明"
				UITheme.style_button(btn, "primary" if not is_vis else "compact")
				btn.text = "%s%s\n%s(-1油)" % [str(ndef["name"]) if is_vis else "轮廓·" + str(ndef["name"]), warn_tag, vis_tag]
			elif is_vis:
				UITheme.style_button(btn, "compact")
				btn.text = "%s\n已搜" % str(ndef["name"])
			else:
				UITheme.style_button(btn, "wood")
				btn.text = "？？？\n(轮廓·未搜)"
	elif not pc.is_empty():
		var mode: String = str(pc.get("exit_mode", "safe_return"))
		var mode_title: String = "安全返回洞口（全数保留）" if mode == "safe_return" else ("灯油耗尽紧急撤离" if mode == "out_of_oil" else "主动撤离")
		header_info_lbl.text = "第 %d 趟已结束 · %s" % [int(pc.get("run_id", 1)), mode_title]
		warning_lbl.text = "战利品待领中（仓库空间足够时可一次性结清，蓝图与藏品全数保留）。"
		bag_lbl.text = "待领战利品：%s" % _format_loot_summary(pc.get("resources", {}), pc.get("collectibles", {}), pc.get("losses", {}))
		retreat_btn.visible = false
		claim_btn.visible = true
		claim_btn.disabled = _action_lock
		for nid in CaveRun.NODE_ORDER:
			var btn: Button = node_btns[nid]
			btn.disabled = true
			UITheme.style_button(btn, "wood")
			btn.text = str((CaveRun.NODES[nid] as Dictionary)["name"])
	else:
		header_info_lbl.text = "暂无探洞行程"
		warning_lbl.text = "点击地表已勘查的「废弃矿洞」即可耗费 4 面包、4 清水下洞探索。"
		bag_lbl.text = "背包：空"
		retreat_btn.visible = false
		claim_btn.visible = false
		for nid in CaveRun.NODE_ORDER:
			var btn: Button = node_btns[nid]
			btn.disabled = true
			UITheme.style_button(btn, "wood")
			btn.text = str((CaveRun.NODES[nid] as Dictionary)["name"])


func _format_loot_summary(res_d: Dictionary, col_d: Dictionary, losses_d: Dictionary) -> String:
	var parts: Array[String] = []
	for rk in res_d.keys():
		parts.append("%s x%d" % [GameData.get_resource_name(str(rk)), int(res_d[rk])])
	for ck in col_d.keys():
		var cname: String = str((CollectionCatalog.ITEMS.get(str(ck), {}) as Dictionary).get("name", str(ck)))
		parts.append("藏品【%s】x%d" % [cname, int(col_d[ck])])
	var base: String = "、".join(parts) if not parts.is_empty() else "空"
	if not losses_d.is_empty():
		var lparts: Array[String] = []
		for lk in losses_d.keys():
			lparts.append("%s -%d" % [GameData.get_resource_name(str(lk)), int(losses_d[lk])])
		base += " ｜ 撤离损失：" + "、".join(lparts)
	return base


func _on_step_node_pressed(target_node_id: String) -> void:
	if _action_lock or controller == null:
		return
	_action_lock = true
	SfxManager.play_sfx("click", 0.04, -3.0)
	var res: Dictionary = controller.step_cave_run(target_node_id)
	_action_lock = false
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	refresh()


func _on_retreat_pressed() -> void:
	if _action_lock or controller == null:
		return
	_action_lock = true
	SfxManager.play_sfx("click", 0.04, -3.0)
	var res: Dictionary = controller.retreat_cave_run()
	_action_lock = false
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	refresh()


func _on_claim_pressed() -> void:
	if _action_lock or controller == null:
		return
	_action_lock = true
	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	var res: Dictionary = controller.claim_cave_pending()
	_action_lock = false
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	refresh()
