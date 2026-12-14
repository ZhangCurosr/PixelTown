class_name AiSettingsModal
extends RefCounted

const AiSettings = preload("res://intelligence/ai_settings.gd")
const OpenCodeProvider = preload("res://intelligence/providers/opencode_provider.gd")

var controller: Node
var modal_root: ColorRect
var config_path: String = "user://ai_config.json"
var config: Dictionary = AiSettings.make_default_config()
var catalog_models: Array[Dictionary] = []
var network_probe_count: int = 0

var status_lbl: Label
var scope_notice_lbl: Label
var quota_lbl: Label
var error_lbl: Label
var provider_opt_btn: Button
var test_conn_btn: Button
var refresh_btn: Button
var reset_btn: Button
var revoke_btn: Button
var consent_accept_btn: Button
var consent_decline_btn: Button
var close_btn: Button
var feature_checks: Dictionary = {}
var _pending_switch_spec: Dictionary = {}


func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void:
	controller = p_controller
	config = controller.load_ai_config(config_path) if controller != null else AiSettings.make_default_config()
	catalog_models = [
		{"provider_id": "offline", "model_id": "local-rules-v1", "price_input": 0.0, "price_output": 0.0, "authorized": true},
		{"provider_id": "opencode", "model_id": "opencode/muse-ember-1.1-free", "price_input": 0.0, "price_output": 0.0, "authorized": false},
		{"provider_id": "unknown_prov", "model_id": "mystery-unknown-price", "price_input": null, "price_output": null, "authorized": true},
	]

	modal_root = ColorRect.new()
	modal_root.process_mode = Node.PROCESS_MODE_ALWAYS
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.78)
	modal_root.visible = false
	modal_root.theme = ui_theme
	modal_layer.add_child(modal_root)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(580, 0)
	UITheme.style_panel(card, "modal")
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	card.add_child(vb)

	var hdr := HBoxContainer.new()
	var title := Label.new()
	title.text = "本机智能体与模型设置（独立于世界存档）"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UITheme.style_title_label(title, 18, Color(1.0, 0.92, 0.48), 2)
	hdr.add_child(title)

	close_btn = Button.new()
	close_btn.text = "关闭 [Esc]"
	close_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(close_btn, "compact")
	close_btn.pressed.connect(close)
	hdr.add_child(close_btn)
	vb.add_child(hdr)
	vb.add_child(UITheme.make_divider())

	status_lbl = Label.new()
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(status_lbl)

	quota_lbl = Label.new()
	quota_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(quota_lbl)

	scope_notice_lbl = Label.new()
	scope_notice_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scope_notice_lbl.add_theme_color_override("font_color", Color(0.75, 0.90, 1.0))
	vb.add_child(scope_notice_lbl)

	# Feature toggles
	var tbox := HFlowContainer.new()
	tbox.add_theme_constant_override("h_separation", 10)
	var labels := {"dialogue": "自由对话", "planning": "长期规划", "newspaper": "晨报摘要", "enterprise": "企业建议", "teaching": "课堂教学"}
	for fk in AiSettings.ALL_FEATURE_KEYS:
		var cb := CheckBox.new()
		cb.text = str(labels.get(fk, fk))
		cb.focus_mode = Control.FOCUS_ALL
		cb.button_pressed = bool((config.get("toggles", {}) as Dictionary).get(fk, true))
		var cap_fk := fk
		cb.toggled.connect(func(on: bool) -> void:
			(config["toggles"] as Dictionary)[cap_fk] = on
			if controller != null:
				controller.save_ai_config(config, config_path)
		)
		tbox.add_child(cb)
		feature_checks[fk] = cb
	vb.add_child(tbox)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	provider_opt_btn = Button.new()
	provider_opt_btn.text = "切换OpenCode免费"
	provider_opt_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(provider_opt_btn, "wood")
	provider_opt_btn.pressed.connect(func() -> void:
		begin_provider_switch(catalog_models[1])
	)
	btn_row.add_child(provider_opt_btn)

	test_conn_btn = Button.new()
	test_conn_btn.text = "测试连接"
	test_conn_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(test_conn_btn, "compact")
	test_conn_btn.pressed.connect(test_connection)
	btn_row.add_child(test_conn_btn)

	refresh_btn = Button.new()
	refresh_btn.text = "刷新目录"
	refresh_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(refresh_btn, "compact")
	refresh_btn.pressed.connect(refresh_catalog)
	btn_row.add_child(refresh_btn)

	revoke_btn = Button.new()
	revoke_btn.text = "撤销授权"
	revoke_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(revoke_btn, "danger")
	revoke_btn.pressed.connect(revoke_auth)
	btn_row.add_child(revoke_btn)

	reset_btn = Button.new()
	reset_btn.text = "恢复默认"
	reset_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(reset_btn, "secondary")
	reset_btn.pressed.connect(restore_defaults)
	btn_row.add_child(reset_btn)
	vb.add_child(btn_row)

	var consent_row := HBoxContainer.new()
	consent_row.add_theme_constant_override("separation", 8)
	consent_accept_btn = Button.new()
	consent_accept_btn.text = "同意发送范围并启用"
	consent_accept_btn.focus_mode = Control.FOCUS_ALL
	consent_accept_btn.visible = false
	UITheme.style_button(consent_accept_btn, "primary")
	consent_accept_btn.pressed.connect(func() -> void: confirm_provider_switch(true))
	consent_row.add_child(consent_accept_btn)

	consent_decline_btn = Button.new()
	consent_decline_btn.text = "拒绝并保持离线"
	consent_decline_btn.focus_mode = Control.FOCUS_ALL
	consent_decline_btn.visible = false
	UITheme.style_button(consent_decline_btn, "compact")
	consent_decline_btn.pressed.connect(func() -> void: confirm_provider_switch(false))
	consent_row.add_child(consent_decline_btn)
	vb.add_child(consent_row)

	error_lbl = Label.new()
	error_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_lbl.add_theme_color_override("font_color", Color(1.0, 0.48, 0.42))
	vb.add_child(error_lbl)

	_refresh_labels()


func is_open() -> bool:
	return modal_root != null and modal_root.visible


func open() -> void:
	if modal_root == null:
		return
	config = controller.load_ai_config(config_path) if controller != null else AiSettings.make_default_config()
	modal_root.visible = true
	_refresh_labels()
	if close_btn != null:
		close_btn.grab_focus()


func close() -> void:
	if modal_root != null:
		modal_root.visible = false


func _get_active_queue() -> Variant:
	if controller != null and controller.pastoral_modal != null:
		return controller.pastoral_modal.dialogue_task.queue
	return null


func begin_provider_switch(spec: Dictionary) -> void:
	_pending_switch_spec = spec.duplicate(true)
	scope_notice_lbl.text = AiSettings.build_data_scope_notice(str(spec.get("provider_id", "")), str(spec.get("model_id", "")))
	consent_accept_btn.visible = true
	consent_decline_btn.visible = true
	error_lbl.text = ""


func confirm_provider_switch(accepted: bool) -> Dictionary:
	consent_accept_btn.visible = false
	consent_decline_btn.visible = false
	var res: Dictionary = AiSettings.switch_provider(config, _pending_switch_spec, accepted)
	config = res["config"]
	scope_notice_lbl.text = str(res.get("notice", ""))
	if not bool(res.get("ok", false)):
		error_lbl.text = str(res.get("error", res.get("reason", "")))
	else:
		error_lbl.text = ""
	if controller != null:
		controller.save_ai_config(config, config_path)
	_refresh_labels()
	return res


func test_connection() -> Dictionary:
	network_probe_count += 1
	var oc := OpenCodeProvider.new()
	var env_res: Dictionary = oc.check_local_environment()
	if not bool(env_res.get("has_credentials", false)):
		error_lbl.text = "连接未就绪：%s（远端未验，保持离线回退）" % str(env_res.get("reason", "missing_credentials"))
		return {"ok": false, "reason": str(env_res.get("reason", ""))}
	error_lbl.text = "凭证就绪，待发探针（免费模式）。"
	return {"ok": true, "reason": "ready"}


func refresh_catalog() -> void:
	_refresh_labels()


func revoke_auth() -> void:
	config = AiSettings.revoke_authorization(config, _get_active_queue())
	if controller != null:
		controller.save_ai_config(config, config_path)
	error_lbl.text = "已撤销授权，切回离线并取消排队请求。"
	_refresh_labels()


func restore_defaults() -> void:
	config = AiSettings.restore_defaults(_get_active_queue())
	if controller != null:
		controller.save_ai_config(config, config_path)
	error_lbl.text = "已恢复默认配置（远端关闭）。"
	_refresh_labels()


func _refresh_labels() -> void:
	if status_lbl == null:
		return
	var en_txt: String = "已开启" if bool(config.get("ai_enabled", false)) else "已关闭（离线）"
	status_lbl.text = "状态：%s · 服务商：%s · 模型：%s · 仅免费：%s" % [
		en_txt,
		str(config.get("provider_id", "offline")),
		str(config.get("model_id", "local-rules-v1")),
		"是" if bool(config.get("free_only", true)) else "否",
	]
	quota_lbl.text = "每小时上限：%d 次 · 并发上限：%d · 超时：%d 秒" % [
		int(config.get("hourly_limit", 100)),
		int(config.get("max_concurrency", 2)),
		int(config.get("timeout_seconds", 12)),
	]
	for fk in feature_checks.keys():
		var cb: CheckBox = feature_checks[fk]
		if cb != null:
			cb.set_pressed_no_signal(bool((config.get("toggles", {}) as Dictionary).get(fk, true)))
