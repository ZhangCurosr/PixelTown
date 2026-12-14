class_name CaravanMarketModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var active_tab: int = 0 # 0=流浪商队订单, 1=动态行情市场

var tab_buttons: Array[Button] = []
var tab_containers: Array[Control] = []
var header_status_lbl: Label
var header_gold_lbl: Label

# Tab 0: Caravan Orders
var caravan_banner_lbl: Label
var caravan_timer_bar: ProgressBar
var caravan_orders_vb: VBoxContainer

# Tab 1: Dynamic Market
var market_season_hint_lbl: Label
var market_grid: GridContainer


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
	card.custom_minimum_size = Vector2(960, 610)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 7)
	card.add_child(vb)

	# --- HEADER ---
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 10)

	var icon_slot := PanelContainer.new()
	UITheme.style_panel(icon_slot, "pill")
	var hdr_icon := TextureRect.new()
	hdr_icon.texture = load("res://assets/sprites/caravan_wagon.png")
	hdr_icon.custom_minimum_size = Vector2(36, 30)
	hdr_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hdr_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hdr_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon_slot.add_child(hdr_icon)
	hdr.add_child(icon_slot)

	var title := Label.new()
	title.text = "边境集市 · 流浪商队与动态行情 [M]"
	UITheme.style_title_label(title, 20, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var gold_pill := PanelContainer.new()
	UITheme.style_panel(gold_pill, "pill")
	header_gold_lbl = Label.new()
	header_gold_lbl.text = "金币：0"
	header_gold_lbl.add_theme_font_size_override("font_size", 13)
	header_gold_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.34))
	gold_pill.add_child(header_gold_lbl)
	hdr.add_child(gold_pill)

	var status_pill := PanelContainer.new()
	UITheme.style_panel(status_pill, "pill")
	header_status_lbl = Label.new()
	header_status_lbl.text = "商队在途"
	header_status_lbl.add_theme_font_size_override("font_size", 13)
	header_status_lbl.add_theme_color_override("font_color", Color(0.68, 0.96, 0.78))
	status_pill.add_child(header_status_lbl)
	hdr.add_child(status_pill)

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
	var tab_names := ["流浪商队订单", "动态行情市场"]
	for idx in range(tab_names.size()):
		var tbtn := Button.new()
		tbtn.text = tab_names[idx]
		tbtn.focus_mode = Control.FOCUS_NONE
		UITheme.style_button(tbtn, "tab_active" if idx == 0 else "tab_inactive")
		var ti := idx
		tbtn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click", 0.04, -3.0)
			_switch_tab(ti)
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

	var tab0 := _build_caravan_tab()
	var tab1 := _build_market_tab()
	for tc in [tab0, tab1]:
		tc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		body_holder.add_child(tc)
		tab_containers.append(tc)

	_switch_tab(0)


func _build_caravan_tab() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)

	var banner_panel := PanelContainer.new()
	UITheme.style_panel(banner_panel, "card")
	var bvb := VBoxContainer.new()
	bvb.add_theme_constant_override("separation", 5)
	banner_panel.add_child(bvb)

	caravan_banner_lbl = Label.new()
	caravan_banner_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caravan_banner_lbl.add_theme_font_size_override("font_size", 14)
	caravan_banner_lbl.add_theme_color_override("font_color", Color(1.0, 0.93, 0.62))
	bvb.add_child(caravan_banner_lbl)

	caravan_timer_bar = ProgressBar.new()
	caravan_timer_bar.custom_minimum_size = Vector2(0, 12)
	caravan_timer_bar.show_percentage = false
	bvb.add_child(caravan_timer_bar)
	vb.add_child(banner_panel)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	caravan_orders_vb = VBoxContainer.new()
	caravan_orders_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	caravan_orders_vb.add_theme_constant_override("separation", 8)
	scroll.add_child(caravan_orders_vb)

	return vb


func _build_market_tab() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)

	var hint_panel := PanelContainer.new()
	UITheme.style_panel(hint_panel, "pill")
	market_season_hint_lbl = Label.new()
	market_season_hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	market_season_hint_lbl.add_theme_font_size_override("font_size", 13)
	market_season_hint_lbl.add_theme_color_override("font_color", Color(0.84, 0.94, 1.0))
	hint_panel.add_child(market_season_hint_lbl)
	vb.add_child(hint_panel)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)

	market_grid = GridContainer.new()
	market_grid.columns = 2
	market_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	market_grid.add_theme_constant_override("h_separation", 8)
	market_grid.add_theme_constant_override("v_separation", 8)
	scroll.add_child(market_grid)

	return vb


func _switch_tab(idx: int) -> void:
	active_tab = clampi(idx, 0, tab_containers.size() - 1)
	for i in range(tab_containers.size()):
		tab_containers[i].visible = (i == active_tab)
		UITheme.style_button(tab_buttons[i], "tab_active" if i == active_tab else "tab_inactive")
	refresh()


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open(tab_idx: int = -1) -> void:
	if modal_root == null:
		return
	modal_root.visible = true
	if tab_idx >= 0:
		_switch_tab(tab_idx)
	else:
		refresh()


func close() -> void:
	if modal_root != null:
		modal_root.visible = false


func refresh() -> void:
	if controller == null or modal_root == null or not modal_root.visible:
		return

	var cur_gold: int = int(controller.resources.get("gold", 0))
	header_gold_lbl.text = "金币：%d" % cur_gold

	var is_active: bool = bool(controller.caravan_active)
	var c_timer: float = maxf(0.0, float(controller.caravan_timer))
	if is_active:
		header_status_lbl.text = "商队驻留 · 剩 %ds" % int(ceil(c_timer))
		header_status_lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.36))
	else:
		header_status_lbl.text = "商队抵达：%ds" % int(ceil(c_timer))
		header_status_lbl.add_theme_color_override("font_color", Color(0.72, 0.88, 0.96))

	if active_tab == 0:
		_refresh_caravan_tab()
	else:
		_refresh_market_tab()


var _last_caravan_sig: String = ""
var _market_row_refs: Dictionary = {}


func _refresh_caravan_tab() -> void:
	var is_active: bool = bool(controller.caravan_active)
	var c_timer: float = maxf(0.0, float(controller.caravan_timer))

	if not is_active:
		caravan_banner_lbl.text = "流浪商队目前正在荒野商路行进中，预计 %d 秒后抵达小镇集市广场！\n提前备好当季热门物资（面包、御寒衣物、麦酒、精铁），即可在商队驻留期间抢先交付高额订单赚取金币与领地声望。" % int(ceil(c_timer))
		caravan_timer_bar.max_value = maxf(1.0, float(controller.CARAVAN_INTERVAL))
		caravan_timer_bar.value = clampf(float(controller.CARAVAN_INTERVAL) - c_timer, 0.0, float(controller.CARAVAN_INTERVAL))
		if _last_caravan_sig == "inactive":
			return
		_last_caravan_sig = "inactive"
		for ch in caravan_orders_vb.get_children():
			ch.queue_free()

		var empty_card := PanelContainer.new()
		UITheme.style_panel(empty_card, "pill")
		var elbl := Label.new()
		elbl.text = "提示：等待商队期间，可切换至【动态行情市场】标签页，趁低价买入紧缺物资或高价抛售盈余库存！"
		elbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		elbl.add_theme_font_size_override("font_size", 13)
		elbl.add_theme_color_override("font_color", Color(0.78, 0.92, 1.0))
		empty_card.add_child(elbl)
		caravan_orders_vb.add_child(empty_card)
		return

	caravan_banner_lbl.text = "★ 流浪商队（第 %d 批）正在小镇驻留！剩余停留时间：%d 秒 — 及时交付大宗订单可赢取丰厚金币与领地声望！" % [
		int(controller.caravan_visit_count),
		int(ceil(c_timer)),
	]
	caravan_timer_bar.max_value = maxf(1.0, float(controller.CARAVAN_STAY_DURATION))
	caravan_timer_bar.value = clampf(c_timer, 0.0, float(controller.CARAVAN_STAY_DURATION))

	var orders: Array = controller.caravan_orders
	var sig_parts: PackedStringArray = PackedStringArray(["active", str(controller.caravan_visit_count)])
	for ord_v in orders:
		var o: Dictionary = ord_v
		sig_parts.append("%s:%s" % [str(o["id"]), "1" if bool(o.get("completed", false)) else "0"])
		var oreq: Dictionary = o.get("req", {})
		for rk in oreq.keys():
			sig_parts.append("%s=%d" % [str(rk), int(controller.resources.get(rk, 0))])
	var new_sig := "|".join(sig_parts)
	if new_sig == _last_caravan_sig:
		return
	_last_caravan_sig = new_sig

	for ch in caravan_orders_vb.get_children():
		ch.queue_free()

	for ord_v in orders:
		var ord: Dictionary = ord_v
		var oid: int = int(ord["id"])
		var completed: bool = bool(ord.get("completed", false))
		var req: Dictionary = ord.get("req", {})
		var can_fill: bool = (not completed) and controller.has_enough_resources(req)

		var row_p := PanelContainer.new()
		UITheme.style_panel(row_p, "card")
		var rhb := HBoxContainer.new()
		rhb.add_theme_constant_override("separation", 12)
		row_p.add_child(rhb)

		var info_vb := VBoxContainer.new()
		info_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vb.add_theme_constant_override("separation", 4)
		rhb.add_child(info_vb)

		var title_row := HBoxContainer.new()
		title_row.add_theme_constant_override("separation", 8)
		var t_lbl := Label.new()
		t_lbl.text = "%s%s" % ["✓ " if completed else "📜 ", str(ord["title"])]
		UITheme.style_title_label(t_lbl, 16, Color(0.58, 0.98, 0.68) if completed else Color(1.0, 0.92, 0.48), 2)
		title_row.add_child(t_lbl)

		var rew_lbl := Label.new()
		var eff_gold: int = controller.get_policy_caravan_gold(int(ord["reward_gold"]))
		rew_lbl.text = "奖励：+%d 金币  ·  +%d 声望★" % [eff_gold, int(ord["reward_prestige"])]
		rew_lbl.add_theme_font_size_override("font_size", 13)
		rew_lbl.add_theme_color_override("font_color", Color(1.0, 0.88, 0.36))
		title_row.add_child(rew_lbl)
		info_vb.add_child(title_row)

		var d_lbl := Label.new()
		d_lbl.text = str(ord["desc"])
		d_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		d_lbl.add_theme_font_size_override("font_size", 12)
		d_lbl.add_theme_color_override("font_color", Color(0.88, 0.86, 0.78))
		info_vb.add_child(d_lbl)

		# Required items chips
		var req_row := HBoxContainer.new()
		req_row.add_theme_constant_override("separation", 8)
		for rkey in req.keys():
			var need: int = int(req[rkey])
			var have: int = int(controller.resources.get(rkey, 0))
			var chip := PanelContainer.new()
			UITheme.style_panel(chip, "pill")
			var chb := HBoxContainer.new()
			chb.add_theme_constant_override("separation", 4)
			var ic := TextureRect.new()
			ic.texture = GameData.get_resource_icon(str(rkey))
			ic.custom_minimum_size = Vector2(18, 18)
			ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			chb.add_child(ic)
			var clbl := Label.new()
			clbl.text = "%s %d/%d" % [GameData.get_resource_name(str(rkey)), have, need]
			clbl.add_theme_font_size_override("font_size", 12)
			clbl.add_theme_color_override("font_color", Color(0.55, 0.98, 0.68) if (completed or have >= need) else Color(1.0, 0.48, 0.40))
			chb.add_child(clbl)
			chip.add_child(chb)
			req_row.add_child(chip)
		info_vb.add_child(req_row)

		var btn := Button.new()
		btn.custom_minimum_size = Vector2(116, 44)
		btn.focus_mode = Control.FOCUS_NONE
		if completed:
			btn.text = "已交付 ✓"
			btn.disabled = true
			UITheme.style_button(btn, "compact")
		elif can_fill:
			btn.text = "交付订单"
			btn.disabled = false
			UITheme.style_button(btn, "gold")
		else:
			btn.text = "库存不足"
			btn.disabled = true
			UITheme.style_button(btn, "compact")
		var cap_oid: int = oid
		btn.pressed.connect(func() -> void:
			if controller.complete_caravan_order(cap_oid):
				refresh()
		)
		rhb.add_child(btn)
		caravan_orders_vb.add_child(row_p)


func _ensure_market_rows_built() -> void:
	if not _market_row_refs.is_empty():
		return
	for item_def in GameData.DYNAMIC_MARKET_ITEMS:
		var item_id: String = str(item_def["id"])
		var cell_p := PanelContainer.new()
		cell_p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UITheme.style_panel(cell_p, "card")

		var chb := HBoxContainer.new()
		chb.add_theme_constant_override("separation", 8)
		cell_p.add_child(chb)

		var icon_box := PanelContainer.new()
		UITheme.style_panel(icon_box, "pill")
		var ic := TextureRect.new()
		ic.texture = GameData.get_resource_icon(item_id)
		ic.custom_minimum_size = Vector2(26, 26)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon_box.add_child(ic)
		chb.add_child(icon_box)

		var info_vb := VBoxContainer.new()
		info_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_vb.add_theme_constant_override("separation", 2)
		chb.add_child(info_vb)

		var top_r := HBoxContainer.new()
		top_r.add_theme_constant_override("separation", 6)
		var name_lbl := Label.new()
		name_lbl.add_theme_font_size_override("font_size", 14)
		name_lbl.add_theme_color_override("font_color", Color(0.98, 0.94, 0.84))
		top_r.add_child(name_lbl)

		var trend_lbl := Label.new()
		trend_lbl.add_theme_font_size_override("font_size", 12)
		top_r.add_child(trend_lbl)
		info_vb.add_child(top_r)

		var stock_lbl := Label.new()
		stock_lbl.add_theme_font_size_override("font_size", 12)
		stock_lbl.add_theme_color_override("font_color", Color(0.75, 0.88, 0.96))
		info_vb.add_child(stock_lbl)

		var btn_hb := HBoxContainer.new()
		btn_hb.add_theme_constant_override("separation", 4)
		chb.add_child(btn_hb)

		var buy_btn := Button.new()
		buy_btn.custom_minimum_size = Vector2(78, 34)
		buy_btn.focus_mode = Control.FOCUS_NONE
		var cap_buy_id := item_id
		buy_btn.pressed.connect(func() -> void:
			if controller.market_buy_item(cap_buy_id):
				refresh()
		)
		btn_hb.add_child(buy_btn)

		var sell_btn := Button.new()
		sell_btn.custom_minimum_size = Vector2(82, 34)
		sell_btn.focus_mode = Control.FOCUS_NONE
		var cap_sell_id := item_id
		sell_btn.pressed.connect(func() -> void:
			if controller.market_sell_item(cap_sell_id):
				refresh()
		)
		btn_hb.add_child(sell_btn)

		market_grid.add_child(cell_p)
		_market_row_refs[item_id] = {
			"name_lbl": name_lbl,
			"trend_lbl": trend_lbl,
			"stock_lbl": stock_lbl,
			"buy_btn": buy_btn,
			"sell_btn": sell_btn,
			"last_trend": -999,
		}


func _refresh_market_tab() -> void:
	var s_idx: int = clampi(int(controller.season_index), 0, GameData.SEASON_MARKET_HINTS.size() - 1)
	var s_name: String = str(GameData.SEASONS[s_idx]["name"])
	var has_mkt: bool = controller.has_building_type("market")
	var mkt_note := "（已建边境集市：行情每日波动，买卖即时成交）" if has_mkt else "（未建边境集市：仍可通过行商交易，建造集市可享额外商税收益）"
	var hint_txt := "【%s动态行情】%s %s" % [s_name, GameData.SEASON_MARKET_HINTS[s_idx], mkt_note]
	if market_season_hint_lbl.text != hint_txt:
		market_season_hint_lbl.text = hint_txt

	_ensure_market_rows_built()
	var cur_gold: int = int(controller.resources.get("gold", 0))

	for item_def in GameData.DYNAMIC_MARKET_ITEMS:
		var item_id: String = str(item_def["id"])
		var row: Dictionary = _market_row_refs[item_id]
		var quote: Dictionary = controller.get_market_quote(item_id)
		var unit_qty: int = int(quote["unit_qty"])
		var buy_p: int = int(quote["buy_price"])
		var sell_p: int = int(quote["sell_price"])
		var trend: int = int(quote["trend"])
		var stock: int = int(controller.resources.get(item_id, 0))

		var name_lbl: Label = row["name_lbl"]
		var name_txt := "%s ×%d" % [GameData.get_resource_name(item_id), unit_qty]
		if name_lbl.text != name_txt:
			name_lbl.text = name_txt

		if int(row["last_trend"]) != trend:
			row["last_trend"] = trend
			var trend_lbl: Label = row["trend_lbl"]
			if trend > 0:
				trend_lbl.text = "↑高价"
				trend_lbl.add_theme_color_override("font_color", Color(1.0, 0.42, 0.34))
			elif trend < 0:
				trend_lbl.text = "↓低价"
				trend_lbl.add_theme_color_override("font_color", Color(0.45, 0.96, 0.58))
			else:
				trend_lbl.text = "—平稳"
				trend_lbl.add_theme_color_override("font_color", Color(0.76, 0.78, 0.74))

		var stock_lbl: Label = row["stock_lbl"]
		var stock_txt := "库存：%d" % stock
		if stock_lbl.text != stock_txt:
			stock_lbl.text = stock_txt

		var buy_btn: Button = row["buy_btn"]
		var buy_txt := "买 %d金" % buy_p
		if buy_btn.text != buy_txt:
			buy_btn.text = buy_txt
		var can_buy := cur_gold >= buy_p
		buy_btn.disabled = not can_buy
		UITheme.style_button(buy_btn, "primary" if can_buy else "compact")

		var sell_btn: Button = row["sell_btn"]
		sell_btn.visible = sell_p > 0
		if sell_p > 0:
			var sell_txt := "卖 +%d金" % sell_p
			if sell_btn.text != sell_txt:
				sell_btn.text = sell_txt
			var can_sell := stock >= unit_qty
			sell_btn.disabled = not can_sell
			UITheme.style_button(sell_btn, "gold" if can_sell else "compact")
