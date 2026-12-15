# Usage: outpost_modal = OutpostModal.new(); outpost_modal.build(self, modal_layer, ui_theme); outpost_modal.open()
# Runtime: Godot 4.8 GDScript UI modal built with UITheme.
# Does: Displays side-by-side main vs outpost stocks, population, tomorrow forecast, two-way shipment dispatch & return,
# resident transfer controls, and the 20-entry accounting ledger without advancing simulation on open.
# Does not: Duplicate main town resources or alter villager state directly outside controller APIs.
class_name OutpostModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var _last_sig: String = ""

var title_lbl: Label
var compare_lbl: Label
var shipments_vb: VBoxContainer
var ship_dir_opt: OptionButton
var ship_item_opt: OptionButton
var ship_qty_spin: SpinBox
var ship_send_btn: Button
var send_res_opt: OptionButton
var recall_res_opt: OptionButton
var send_res_btn: Button
var recall_res_btn: Button
var ledger_lbl: Label
var feedback_lbl: Label


func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller

	modal_root = ColorRect.new()
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.76)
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
	card.custom_minimum_size = Vector2(940, 610)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	card.add_child(vb)

	# --- HEADER ---
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)
	title_lbl = Label.new()
	title_lbl.text = "分镇管理总览 · 两镇协同与物流账本"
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
	vb.add_child(UITheme.make_divider())

	# --- TOP COMPARISON ---
	var cmp_panel := PanelContainer.new()
	UITheme.style_panel(cmp_panel, "card")
	compare_lbl = Label.new()
	compare_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	compare_lbl.add_theme_font_size_override("font_size", 12)
	compare_lbl.add_theme_color_override("font_color", Color(0.92, 0.94, 0.88))
	cmp_panel.add_child(compare_lbl)
	vb.add_child(cmp_panel)

	# --- SHIPMENT DISPATCH & ACTIVE BATCHES ---
	var ship_panel := PanelContainer.new()
	UITheme.style_panel(ship_panel, "card")
	var svb := VBoxContainer.new()
	svb.add_theme_constant_override("separation", 6)
	ship_panel.add_child(svb)

	var shdr := Label.new()
	shdr.text = "双向运输（单批 1~20 单位 · 2 天后到达 · 每镇同时 1 批）"
	UITheme.style_title_label(shdr, 14, Color(1.0, 0.88, 0.45), 1)
	svb.add_child(shdr)

	var dispatch_hb := HBoxContainer.new()
	dispatch_hb.add_theme_constant_override("separation", 8)
	svb.add_child(dispatch_hb)

	ship_dir_opt = OptionButton.new()
	ship_dir_opt.add_item("分镇 → 主镇", 0)
	ship_dir_opt.add_item("主镇 → 分镇", 1)
	ship_dir_opt.focus_mode = Control.FOCUS_NONE
	dispatch_hb.add_child(ship_dir_opt)

	ship_item_opt = OptionButton.new()
	for iid in ShipmentRules.ALLOWED_ITEMS:
		ship_item_opt.add_item(GameData.get_resource_name(iid))
		ship_item_opt.set_item_metadata(ship_item_opt.get_item_count() - 1, iid)
	ship_item_opt.focus_mode = Control.FOCUS_NONE
	dispatch_hb.add_child(ship_item_opt)

	ship_qty_spin = SpinBox.new()
	ship_qty_spin.min_value = ShipmentRules.MIN_QTY
	ship_qty_spin.max_value = ShipmentRules.MAX_QTY
	ship_qty_spin.value = 10
	ship_qty_spin.step = 1
	dispatch_hb.add_child(ship_qty_spin)

	ship_send_btn = Button.new()
	ship_send_btn.text = "立即发货"
	ship_send_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(ship_send_btn, "primary")
	ship_send_btn.pressed.connect(_on_dispatch_pressed)
	dispatch_hb.add_child(ship_send_btn)

	shipments_vb = VBoxContainer.new()
	shipments_vb.add_theme_constant_override("separation", 4)
	svb.add_child(shipments_vb)
	vb.add_child(ship_panel)

	# --- RESIDENT TRANSFERS ---
	var tr_panel := PanelContainer.new()
	UITheme.style_panel(tr_panel, "card")
	var thb := HBoxContainer.new()
	thb.add_theme_constant_override("separation", 10)
	tr_panel.add_child(thb)

	send_res_opt = OptionButton.new()
	send_res_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	send_res_opt.focus_mode = Control.FOCUS_NONE
	thb.add_child(send_res_opt)

	send_res_btn = Button.new()
	send_res_btn.text = "调往分镇"
	send_res_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(send_res_btn, "gold")
	send_res_btn.pressed.connect(_on_send_resident_pressed)
	thb.add_child(send_res_btn)

	recall_res_opt = OptionButton.new()
	recall_res_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	recall_res_opt.focus_mode = Control.FOCUS_NONE
	thb.add_child(recall_res_opt)

	recall_res_btn = Button.new()
	recall_res_btn.text = "接回主镇"
	recall_res_btn.focus_mode = Control.FOCUS_NONE
	UITheme.style_button(recall_res_btn, "primary")
	recall_res_btn.pressed.connect(_on_recall_resident_pressed)
	thb.add_child(recall_res_btn)
	vb.add_child(tr_panel)

	# --- LEDGER ---
	var leg_scroll := ScrollContainer.new()
	leg_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	leg_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(leg_scroll)

	ledger_lbl = Label.new()
	ledger_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ledger_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ledger_lbl.add_theme_font_size_override("font_size", 11)
	ledger_lbl.add_theme_color_override("font_color", Color(0.84, 0.88, 0.96))
	leg_scroll.add_child(ledger_lbl)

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
	_last_sig = ""
	feedback_lbl.text = ""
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
	if bool(controller.is_settling_new_day):
		return
	var os: Dictionary = controller.outpost_state if controller.outpost_state is Dictionary else Outpost.make_default_state()
	var sig: String = "%d|%s|%s" % [int(controller.total_days_survived), JSON.stringify(controller.resources), JSON.stringify(os)]
	if sig == _last_sig:
		return
	_last_sig = sig

	if not bool(os.get("exists", false)):
		title_lbl.text = "分镇管理总览 · 尚无分镇"
		compare_lbl.text = "当前尚未建立分镇。请前往领地爵位面板 [R] 的【领地】页建立第一座分镇。"
		ship_send_btn.disabled = true
		send_res_btn.disabled = true
		recall_res_btn.disabled = true
		ledger_lbl.text = ""
		return

	var rdef: Dictionary = Outpost.ROUTES.get(str(os.get("route", "farm_outpost")), Outpost.ROUTES["farm_outpost"])
	var o_res: Array = os.get("residents", [])
	var o_pop: int = o_res.size()
	var o_stock: Dictionary = os.get("stock", {})
	var prod_amt: int = int(rdef["prod_per_person"]) * o_pop
	var prod_name: String = GameData.get_resource_name(str(rdef["prod_item"]))
	title_lbl.text = "分镇【%s】· %s（第 %d 天建成）" % [str(os["name"]), str(rdef["name"]), int(os["founded_day"])]

	var main_line: String = "主镇库存（cap %d）：木%d 石%d 麦%d 水%d 铁%d ｜ 在镇人口：%d/%d" % [
		int(controller.resource_cap),
		int(controller.resources.get("wood", 0)),
		int(controller.resources.get("stone", 0)),
		int(controller.resources.get("food", 0)),
		int(controller.resources.get("water", 0)),
		int(controller.resources.get("ore", 0)),
		controller.villagers.size(),
		controller.get_pop_cap(),
	]
	var out_line: String = "分镇库存（cap 100）：木%d 石%d 麦%d 水%d 铁%d ｜ 驻民：%d/%d" % [
		int(o_stock.get("wood", 0)),
		int(o_stock.get("stone", 0)),
		int(o_stock.get("food", 0)),
		int(o_stock.get("water", 0)),
		int(o_stock.get("ore", 0)),
		o_pop,
		Outpost.MAX_OUTPOST_POP,
	]
	var forecast_line: String = "预计明日收支：消耗 %d 麦 %d 水 ｜ 产出 +%d %s ｜ 上日结算：%s" % [
		o_pop,
		o_pop,
		prod_amt,
		prod_name,
		str(os.get("last_daily_note", "待明日结算")),
	]
	compare_lbl.text = "%s\n%s\n%s" % [main_line, out_line, forecast_line]
	ship_send_btn.disabled = false

	for ch in shipments_vb.get_children():
		ch.queue_free()
	var ships: Array = os.get("shipments", [])
	if ships.is_empty():
		var elbl := Label.new()
		elbl.text = "当前无在途或待卸运输批次"
		elbl.add_theme_font_size_override("font_size", 12)
		elbl.add_theme_color_override("font_color", Color(0.76, 0.78, 0.84))
		shipments_vb.add_child(elbl)
	else:
		for b in ships:
			if not (b is Dictionary):
				continue
			var shb := HBoxContainer.new()
			shb.add_theme_constant_override("separation", 8)
			var slbl := Label.new()
			var d_str: String = "主镇→分镇" if str(b["dir"]) == "to_outpost" else "分镇→主镇"
			var st_str: String = "待卸（仓满）" if str(b["status"]) == "waiting_unload" else ("第%d天抵达" % int(b["arrive_day"]))
			var ret_str: String = " [退回中]" if bool(b.get("returned", false)) else ""
			slbl.text = "批次 #%d｜%s｜%s x%d｜%s%s" % [int(b["id"]), d_str, GameData.get_resource_name(str(b["item"])), int(b["qty"]), st_str, ret_str]
			slbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			slbl.add_theme_font_size_override("font_size", 12)
			slbl.add_theme_color_override("font_color", Color(1.0, 0.78, 0.42) if str(b["status"]) == "waiting_unload" else Color(0.75, 0.94, 1.0))
			shb.add_child(slbl)
			if str(b["status"]) == "waiting_unload":
				var rbtn := Button.new()
				rbtn.text = "退回原仓"
				rbtn.focus_mode = Control.FOCUS_NONE
				UITheme.style_button(rbtn, "compact_danger")
				var cap_bid: int = int(b["id"])
				rbtn.pressed.connect(func() -> void:
					var res: Dictionary = controller.return_outpost_shipment(cap_bid)
					feedback_lbl.text = str(res.get("message", res.get("reason", "")))
					_last_sig = ""
					refresh()
				)
				shb.add_child(rbtn)
			shipments_vb.add_child(shb)

	send_res_opt.clear()
	var elig: Array[Node2D] = controller.get_eligible_outpost_transfer_villagers()
	for ev in elig:
		send_res_opt.add_item("#%d %s" % [int(ev.resident_id), str(ev.villager_name)])
		send_res_opt.set_item_metadata(send_res_opt.get_item_count() - 1, int(ev.resident_id))
	send_res_btn.disabled = elig.is_empty() or o_pop >= Outpost.MAX_OUTPOST_POP or controller._count_in_town_adults() <= Outpost.MIN_MAIN_ADULTS_LEFT

	recall_res_opt.clear()
	for r_v in o_res:
		if r_v is Dictionary:
			recall_res_opt.add_item("#%d %s" % [int(r_v["resident_id"]), str(r_v["name"])])
			recall_res_opt.set_item_metadata(recall_res_opt.get_item_count() - 1, int(r_v["resident_id"]))
	recall_res_btn.disabled = o_pop <= Outpost.MIN_OUTPOST_POP_LEFT or controller.villagers.size() >= controller.get_pop_cap()

	var ledger: Array = os.get("ledger", [])
	if ledger.is_empty():
		ledger_lbl.text = "近期分镇账目（最多记 20 笔）：暂无记录"
	else:
		var lines: PackedStringArray = []
		for li in range(ledger.size() - 1, -1, -1):
			var le: Dictionary = ledger[li]
			lines.append("• 第 %d 天｜%s" % [int(le.get("day", 1)), str(le.get("detail", ""))])
		ledger_lbl.text = "近期分镇账目（最多记 %d 笔）：\n%s" % [Outpost.LEDGER_CAP, "\n".join(lines)]


func _on_dispatch_pressed() -> void:
	if controller == null or ship_item_opt.selected < 0:
		return
	var dir: String = "to_main" if ship_dir_opt.selected == 0 else "to_outpost"
	var item_id: String = str(ship_item_opt.get_item_metadata(ship_item_opt.selected))
	var qty: int = int(ship_qty_spin.value)
	var res: Dictionary = controller.dispatch_outpost_shipment(dir, item_id, qty)
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	_last_sig = ""
	refresh()


func _on_send_resident_pressed() -> void:
	if controller == null or send_res_opt.selected < 0:
		return
	var rid: int = int(send_res_opt.get_item_metadata(send_res_opt.selected))
	var res: Dictionary = controller.transfer_villager_to_outpost(rid)
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	_last_sig = ""
	refresh()


func _on_recall_resident_pressed() -> void:
	if controller == null or recall_res_opt.selected < 0:
		return
	var rid: int = int(recall_res_opt.get_item_metadata(recall_res_opt.selected))
	var res: Dictionary = controller.recall_villager_from_outpost(rid)
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	_last_sig = ""
	refresh()
