# Usage: museum_modal = MuseumModal.new(); museum_modal.build(self, modal_layer, ui_theme); museum_modal.open()
# Runtime: Godot 4.8 GDScript UI modal built with UITheme.
# Does: Renders the 6-slot frontier museum showcase (homeland & nature sets), silhouette/discovered/exhibited states,
# per-item details, donate/sell-extra actions with double-click lock, and set-completion plaque rewards.
# Does not: Award items upon opening/refreshing or mutate ordinary settlement caps.
class_name MuseumModal
extends RefCounted

var controller: Node
var modal_root: ColorRect
var selected_item_id: String = "sign"
var _action_lock: bool = false

var summary_lbl: Label
var sets_vb: VBoxContainer
var slot_cards: Dictionary = {}
var detail_icon: TextureRect
var detail_title_lbl: Label
var detail_set_lbl: Label
var detail_source_lbl: Label
var detail_lore_lbl: Label
var detail_status_lbl: Label
var donate_btn: Button
var sell_btn: Button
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
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	modal_root.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(920, 610)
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
	var hdr_ic := TextureRect.new()
	hdr_ic.texture = load("res://assets/sprites/col_lamp.png")
	hdr_ic.custom_minimum_size = Vector2(30, 30)
	hdr_ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hdr_ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hdr_ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	icon_slot.add_child(hdr_ic)
	hdr.add_child(icon_slot)

	var title := Label.new()
	title.text = "边境博物馆 · 旅途藏品展柜"
	UITheme.style_title_label(title, 20, Color(1.0, 0.92, 0.48), 3)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	summary_lbl = Label.new()
	summary_lbl.text = "已展出 0/6 · 背包 0 件"
	summary_lbl.add_theme_font_size_override("font_size", 13)
	summary_lbl.add_theme_color_override("font_color", Color(0.82, 0.94, 0.88))
	hdr.add_child(summary_lbl)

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

	# --- TWO SETS (3 slots each) ---
	sets_vb = VBoxContainer.new()
	sets_vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sets_vb.add_theme_constant_override("separation", 10)
	vb.add_child(sets_vb)

	# --- SELECTED ITEM DETAIL ---
	var detail_card := PanelContainer.new()
	UITheme.style_panel(detail_card, "card")
	vb.add_child(detail_card)

	var dhb := HBoxContainer.new()
	dhb.add_theme_constant_override("separation", 14)
	detail_card.add_child(dhb)

	var dic_slot := PanelContainer.new()
	UITheme.style_panel(dic_slot, "pill")
	detail_icon = TextureRect.new()
	detail_icon.custom_minimum_size = Vector2(64, 64)
	detail_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	detail_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	detail_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	dic_slot.add_child(detail_icon)
	dhb.add_child(dic_slot)

	var dinfo := VBoxContainer.new()
	dinfo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dinfo.add_theme_constant_override("separation", 3)
	dhb.add_child(dinfo)

	var dt_row := HBoxContainer.new()
	dt_row.add_theme_constant_override("separation", 8)
	detail_title_lbl = Label.new()
	UITheme.style_title_label(detail_title_lbl, 16, Color(1.0, 0.92, 0.52), 2)
	dt_row.add_child(detail_title_lbl)
	detail_set_lbl = Label.new()
	detail_set_lbl.add_theme_font_size_override("font_size", 12)
	detail_set_lbl.add_theme_color_override("font_color", Color(0.75, 0.90, 1.0))
	dt_row.add_child(detail_set_lbl)
	dinfo.add_child(dt_row)

	detail_source_lbl = Label.new()
	detail_source_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_source_lbl.add_theme_font_size_override("font_size", 12)
	detail_source_lbl.add_theme_color_override("font_color", Color(0.96, 0.84, 0.56))
	dinfo.add_child(detail_source_lbl)

	detail_lore_lbl = Label.new()
	detail_lore_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_lore_lbl.add_theme_font_size_override("font_size", 12)
	detail_lore_lbl.add_theme_color_override("font_color", Color(0.88, 0.88, 0.92))
	dinfo.add_child(detail_lore_lbl)

	detail_status_lbl = Label.new()
	detail_status_lbl.add_theme_font_size_override("font_size", 12)
	detail_status_lbl.add_theme_color_override("font_color", Color(0.62, 0.96, 0.72))
	dinfo.add_child(detail_status_lbl)

	var dacts := VBoxContainer.new()
	dacts.alignment = BoxContainer.ALIGNMENT_CENTER
	dacts.add_theme_constant_override("separation", 6)
	dhb.add_child(dacts)

	donate_btn = Button.new()
	donate_btn.text = "捐赠展出 (1件)"
	donate_btn.custom_minimum_size = Vector2(168, 36)
	donate_btn.focus_mode = Control.FOCUS_NONE
	donate_btn.pressed.connect(_on_donate_pressed)
	dacts.add_child(donate_btn)

	sell_btn = Button.new()
	sell_btn.text = "出售多余 (+5金币)"
	sell_btn.custom_minimum_size = Vector2(168, 36)
	sell_btn.focus_mode = Control.FOCUS_NONE
	sell_btn.pressed.connect(_on_sell_pressed)
	dacts.add_child(sell_btn)

	feedback_lbl = Label.new()
	feedback_lbl.text = ""
	feedback_lbl.add_theme_font_size_override("font_size", 12)
	feedback_lbl.add_theme_color_override("font_color", Color(0.68, 0.96, 0.72))
	vb.add_child(feedback_lbl)


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open(focus_id: String = "") -> void:
	if modal_root == null:
		return
	if CollectionCatalog.is_valid_id(focus_id):
		selected_item_id = focus_id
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
	if controller == null or sets_vb == null:
		return
	var col: Dictionary = controller.collection_state if controller.collection_state is Dictionary else CollectionCatalog.make_default_state()
	var donated_cnt: int = CollectionCatalog.get_donated_count(col)
	var bag_cnt: int = CollectionCatalog.get_total_bag_count(col)
	summary_lbl.text = "已展出 %d / %d · 背包余件 %d" % [donated_cnt, CollectionCatalog.ITEM_ORDER.size(), bag_cnt]

	for ch in sets_vb.get_children():
		ch.queue_free()
	slot_cards.clear()

	var donated_map: Dictionary = col.get("donated", {})
	var bag_map: Dictionary = col.get("bag", {})
	var claimed_map: Dictionary = col.get("claimed_sets", {})

	for set_id in CollectionCatalog.SET_ORDER:
		var sdef: Dictionary = CollectionCatalog.SETS[set_id]
		var sitems: Array = sdef.get("items", [])
		_build_set_panel(col, str(sdef["name"]), sitems, set_id, sdef, donated_map, bag_map, claimed_map)

	_build_set_panel(col, str(CollectionCatalog.UNDERGROUND_INFO["name"]), CollectionCatalog.UNDERGROUND_ORDER, "", {}, donated_map, bag_map, claimed_map)

	_refresh_selected_detail(col)


func _build_set_panel(col: Dictionary, panel_title: String, sitems: Array, set_id: String, sdef: Dictionary, donated_map: Dictionary, bag_map: Dictionary, claimed_map: Dictionary) -> void:
	var s_donated: int = 0
	for id_v in sitems:
		if bool(donated_map.get(str(id_v), false)):
			s_donated += 1

	var set_panel := PanelContainer.new()
	UITheme.style_panel(set_panel, "card")
	sets_vb.add_child(set_panel)

	var svb := VBoxContainer.new()
	svb.add_theme_constant_override("separation", 6)
	set_panel.add_child(svb)

	var shb := HBoxContainer.new()
	shb.add_theme_constant_override("separation", 10)
	svb.add_child(shb)

	var stitle := Label.new()
	stitle.text = "【%s】已展出 %d / %d" % [panel_title, s_donated, sitems.size()]
	UITheme.style_title_label(stitle, 15, Color(1.0, 0.88, 0.45), 2)
	stitle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shb.add_child(stitle)

	if not set_id.is_empty():
		var is_claimed: bool = bool(claimed_map.get(set_id, false))
		var is_complete: bool = CollectionCatalog.is_set_complete(col, set_id)
		if is_claimed:
			var plaque_panel := PanelContainer.new()
			UITheme.style_panel(plaque_panel, "pill")
			var plbl := Label.new()
			plbl.text = "★ 铭牌已刻：%s（%s已领）" % [str(sdef["plaque"]), str(sdef["reward_label"])]
			plbl.add_theme_font_size_override("font_size", 12)
			plbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.46))
			plaque_panel.add_child(plbl)
			shb.add_child(plaque_panel)
		else:
			var rbtn := Button.new()
			rbtn.text = "领取套装奖励（%s）" % str(sdef["reward_label"])
			rbtn.focus_mode = Control.FOCUS_NONE
			rbtn.disabled = (not is_complete) or _action_lock
			UITheme.style_button(rbtn, "gold" if is_complete else "wood")
			var cap_sid: String = set_id
			rbtn.pressed.connect(func() -> void:
				_on_claim_set_pressed(cap_sid)
			)
			shb.add_child(rbtn)
	else:
		var u_lbl := Label.new()
		u_lbl.text = "矿洞独立典藏（不计入旧套装）"
		u_lbl.add_theme_font_size_override("font_size", 12)
		u_lbl.add_theme_color_override("font_color", Color(0.72, 0.86, 0.96))
		shb.add_child(u_lbl)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	svb.add_child(row)

	for id_v in sitems:
		var iid: String = str(id_v)
		var idef: Dictionary = CollectionCatalog.ITEMS[iid]
		var is_don: bool = bool(donated_map.get(iid, false))
		var have: int = int(bag_map.get(iid, 0))
		var is_sel: bool = (iid == selected_item_id)

		var slot_btn := Button.new()
		slot_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot_btn.custom_minimum_size = Vector2(0, 68)
		slot_btn.focus_mode = Control.FOCUS_NONE
		slot_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		UITheme.style_button(slot_btn, "card_selected" if is_sel else ("gold" if is_don else "card"))

		var state_tag: String = ""
		var ic_tex: Texture2D = load(str(idef["icon_path"]))
		slot_btn.icon = ic_tex
		slot_btn.expand_icon = true
		if is_don:
			state_tag = "已展出" + ((" · 背包x%d" % have) if have > 0 else "")
		elif have > 0:
			state_tag = "待捐赠（背包 x%d）" % have
		else:
			state_tag = "未发现\n来源：%s" % str(idef["source_hint"])
			slot_btn.self_modulate = Color(0.68, 0.68, 0.75, 0.88)
			var sil_col := Color(0.06, 0.06, 0.08, 0.86)
			slot_btn.add_theme_color_override("icon_normal_color", sil_col)
			slot_btn.add_theme_color_override("icon_hover_color", sil_col)
			slot_btn.add_theme_color_override("icon_pressed_color", sil_col)
			slot_btn.add_theme_color_override("icon_focus_color", sil_col)
		var display_name: String = str(idef["name"]) if (is_don or have > 0) else "？？？"
		slot_btn.text = "%s\n%s" % [display_name, state_tag]
		slot_btn.add_theme_font_size_override("font_size", 12)
		var cap_iid: String = iid
		slot_btn.pressed.connect(func() -> void:
			SfxManager.play_sfx("click", 0.04, -3.0)
			selected_item_id = cap_iid
			feedback_lbl.text = ""
			refresh()
		)
		row.add_child(slot_btn)
		slot_cards[iid] = slot_btn


func _refresh_selected_detail(col: Dictionary) -> void:
	if not CollectionCatalog.is_valid_id(selected_item_id):
		selected_item_id = CollectionCatalog.ITEM_ORDER[0]
	var idef: Dictionary = CollectionCatalog.ITEMS[selected_item_id]
	var sdef: Dictionary = CollectionCatalog.SETS.get(str(idef["set_id"]), CollectionCatalog.UNDERGROUND_INFO)
	var donated: bool = bool((col.get("donated", {}) as Dictionary).get(selected_item_id, false))
	var bag_qty: int = int((col.get("bag", {}) as Dictionary).get(selected_item_id, 0))
	var dday: int = int((col.get("discovered_day", {}) as Dictionary).get(selected_item_id, 0))
	var discovered: bool = donated or bag_qty > 0 or dday > 0

	detail_icon.texture = load(str(idef["icon_path"]))
	detail_icon.modulate = Color.WHITE if discovered else Color(0.06, 0.06, 0.08, 0.85)
	detail_title_lbl.text = str(idef["name"]) if discovered else "未发现藏品（剪影）"
	detail_set_lbl.text = "所属套装：%s" % str(sdef["name"])
	detail_source_lbl.text = "获取方式：%s" % str(idef["source_hint"])
	if discovered:
		detail_lore_lbl.text = "来历：%s" % str(idef["lore"])
		var day_str: String = "第 %d 天首次发现" % dday if dday > 0 else "已收录"
		var status_str: String = "展柜状态：已永久展出" if donated else "展柜状态：尚未展出（可捐赠）"
		detail_status_lbl.text = "%s · %s · 背包数量：%d" % [day_str, status_str, bag_qty]
	else:
		detail_lore_lbl.text = "来历：尚未发现，按上方来源探索或采集即可收入行囊。"
		detail_status_lbl.text = "展柜状态：未发现（0/1）"

	var can_donate: bool = (not _action_lock) and (not donated) and bag_qty > 0
	donate_btn.disabled = not can_donate
	UITheme.style_button(donate_btn, "primary" if can_donate else "wood")

	var can_sell: bool = (not _action_lock) and donated and bag_qty > 0
	sell_btn.disabled = not can_sell
	UITheme.style_button(sell_btn, "gold" if can_sell else "wood")


func _on_donate_pressed() -> void:
	if _action_lock or controller == null:
		return
	_action_lock = true
	SfxManager.play_sfx("click", 0.04, -3.0)
	var res: Dictionary = controller.donate_collectible(selected_item_id)
	_action_lock = false
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	refresh()


func _on_sell_pressed() -> void:
	if _action_lock or controller == null:
		return
	_action_lock = true
	SfxManager.play_sfx("click", 0.04, -3.0)
	var res: Dictionary = controller.sell_extra_collectible(selected_item_id)
	_action_lock = false
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	refresh()


func _on_claim_set_pressed(set_id: String) -> void:
	if _action_lock or controller == null:
		return
	_action_lock = true
	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	var res: Dictionary = controller.claim_collection_set_reward(set_id)
	_action_lock = false
	feedback_lbl.text = str(res.get("message", res.get("reason", "")))
	refresh()
