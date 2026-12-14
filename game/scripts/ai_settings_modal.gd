class_name AiSettingsModal
extends RefCounted

## Runtime: Godot 4.8, no external packages.
## Does: device AI settings UI (provider/model, free limit, quota, toggles, consent,
## explicit connectivity probe, catalog refresh, revoke/reset).
## Does not: store credentials, contact the network on open/refresh, or enable unknown/paid
## models. The probe only runs after a model is enabled with explicit consent.
## Reads: controller.load_ai_config / save_ai_config, environment presence via AiRuntime.
## Writes: device config JSON only; never the world save.

const AiSettings = preload("res://intelligence/ai_settings.gd")
const AiRuntime = preload("res://app/ai_runtime.gd")
const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")

var controller: Node
var modal_root: ColorRect
var config_path: String = "user://ai_config.json"
var config: Dictionary = AiSettings.make_default_config()
var catalog_models: Array[Dictionary] = []
var network_probe_count: int = 0
var _probe_in_flight: bool = false
var _probe_id: String = ""
var _test_transport: Variant = null

var status_lbl: Label
var quota_lbl: Label
var scope_notice_lbl: Label
var cred_lbl: Label
var catalog_lbl: Label
var probe_lbl: Label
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
	catalog_models = AiRuntime.get_model_catalog()

	modal_root = ColorRect.new()
	modal_root.process_mode = Node.PROCESS_MODE_ALWAYS
	modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.color = Color(0.03, 0.02, 0.02, 0.78)
	modal_root.visible = false
	modal_root.theme = ui_theme
	modal_root.tree_exiting.connect(_on_modal_tree_exiting)
	modal_layer.add_child(modal_root)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	modal_root.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(620, 0)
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

	cred_lbl = Label.new()
	cred_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cred_lbl.add_theme_color_override("font_color", Color(0.80, 0.88, 0.95))
	vb.add_child(cred_lbl)

	catalog_lbl = Label.new()
	catalog_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(catalog_lbl)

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
			if cap_fk == "dialogue" and not on:
				AiRuntime.revoke_now("dialogue_toggle_off")
				_refresh_labels()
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
		var free_spec: Dictionary = _find_catalog_model("opencode", "opencode/muse-ember-1.1-free")
		begin_provider_switch(free_spec if not free_spec.is_empty() else catalog_models[1])
	)
	btn_row.add_child(provider_opt_btn)

	test_conn_btn = Button.new()
	test_conn_btn.text = "测试连接"
	test_conn_btn.focus_mode = Control.FOCUS_ALL
	UITheme.style_button(test_conn_btn, "compact")
	test_conn_btn.pressed.connect(test_connection)
	btn_row.add_child(test_conn_btn)

	refresh_btn = Button.new()
	refresh_btn.text = "刷新本地目录"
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

	probe_lbl = Label.new()
	probe_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	probe_lbl.add_theme_color_override("font_color", Color(0.72, 0.95, 0.72))
	vb.add_child(probe_lbl)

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
	if _probe_in_flight:
		cancel_test_connection()
	if modal_root != null:
		modal_root.visible = false


## A scene switch can free this modal before the probe returns. Cancel only this modal's
## probe so the static probe slot is not left occupied for the next scene.
func _on_modal_tree_exiting() -> void:
	if not _probe_in_flight or _probe_id.is_empty():
		return
	AiRuntime.cancel_probe(_probe_id)
	_probe_in_flight = false
	_probe_id = ""


## Test hook: inject a controlled local transport or sender. Never used in production.
func set_test_transport(transport: Variant) -> void:
	_test_transport = transport


func _get_active_dialogue_task() -> Variant:
	if controller != null and controller.pastoral_modal != null:
		return controller.pastoral_modal.dialogue_task
	return null


func _get_active_queue() -> Variant:
	var task: Variant = _get_active_dialogue_task()
	return task.queue if task != null else null


func _find_catalog_model(provider_id: String, model_id: String) -> Dictionary:
	for spec in catalog_models:
		if str(spec.get("provider_id", "")) == provider_id and str(spec.get("model_id", "")) == model_id:
			return spec.duplicate(true)
	return {}


func begin_provider_switch(spec: Dictionary) -> void:
	if _probe_in_flight:
		cancel_test_connection()
	_pending_switch_spec = spec.duplicate(true)
	scope_notice_lbl.text = AiSettings.build_data_scope_notice(str(spec.get("provider_id", "")), str(spec.get("model_id", "")))
	consent_accept_btn.visible = true
	consent_decline_btn.visible = true
	probe_lbl.text = ""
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
	AiRuntime.revoke_now("settings_changed")
	if controller != null:
		controller.save_ai_config(config, config_path)
	_refresh_labels()
	return res


func test_connection() -> Dictionary:
	if _probe_in_flight:
		cancel_test_connection()
		return {"ok": false, "reason": "probe_cancelled"}
	error_lbl.text = ""
	probe_lbl.text = ""
	var res: Dictionary = AiRuntime.probe_provider(controller, _on_probe_done, _test_transport)
	if not bool(res.get("ok", false)):
		var reason: String = str(res.get("reason", "not_ready"))
		error_lbl.text = "连接未就绪：%s（保持离线回退）" % ProviderContract.redact_secrets(AiSettings.reason_text(reason))
		return res
	_probe_in_flight = true
	_probe_id = str(res.get("request_id", ""))
	network_probe_count += 1
	test_conn_btn.text = "取消测试"
	probe_lbl.text = "正在测试连接（仅发送固定探针文本，不含存档或私人对话）…"
	return res


func cancel_test_connection() -> void:
	if _probe_in_flight and not _probe_id.is_empty():
		AiRuntime.cancel_probe(_probe_id)
	_probe_in_flight = false
	_probe_id = ""
	if test_conn_btn != null:
		test_conn_btn.text = "测试连接"
	if probe_lbl != null:
		probe_lbl.text = "已取消连接测试。"


func _on_probe_done(out: Dictionary) -> void:
	_probe_in_flight = false
	_probe_id = ""
	if test_conn_btn != null:
		test_conn_btn.text = "测试连接"
	if bool(out.get("ok", false)):
		probe_lbl.text = "连接成功：%s · %s · %dms · 远端已核实（仅本次会话）" % [
			str(out.get("provider_id", "")),
			str(out.get("model_id", "")),
			int(out.get("elapsed_ms", 0)),
		]
		error_lbl.text = ""
	else:
		var reason: String = str(out.get("reason", out.get("error_type", "probe_failed")))
		probe_lbl.text = ""
		error_lbl.text = "连接失败：%s（保持离线回退）" % ProviderContract.redact_secrets(reason)
	_refresh_labels()


func refresh_catalog() -> void:
	catalog_models = AiRuntime.get_model_catalog()
	catalog_lbl.text = "本地已知目录：%d 个模型（只复核环境变量；远端目录、价格与限额未联网核实）" % catalog_models.size()
	_refresh_labels()


func revoke_auth() -> void:
	if _probe_in_flight:
		cancel_test_connection()
	AiRuntime.revoke_now("auth_revoked")
	config = AiSettings.revoke_authorization(config, _get_active_queue())
	if controller != null:
		controller.save_ai_config(config, config_path)
	error_lbl.text = "已撤销授权，切回离线并取消排队与在途请求。"
	probe_lbl.text = ""
	_refresh_labels()


func restore_defaults() -> void:
	if _probe_in_flight:
		cancel_test_connection()
	AiRuntime.revoke_now("settings_reset")
	config = AiSettings.restore_defaults(_get_active_queue())
	if controller != null:
		controller.save_ai_config(config, config_path)
	error_lbl.text = "已恢复默认配置（远端关闭）。"
	probe_lbl.text = ""
	_refresh_labels()


func _refresh_labels() -> void:
	if status_lbl == null:
		return
	var status: Dictionary = AiRuntime.describe_status(controller, _get_active_dialogue_task())
	var cfg_enabled: bool = bool(config.get("ai_enabled", false))
	var effective: bool = bool(status.get("effective_enabled", false))
	if effective:
		status_lbl.text = "状态：已开启（远端）· 服务商：%s · 模型：%s · 仅免费：%s" % [
			str(config.get("provider_id", "offline")),
			str(config.get("model_id", "local-rules-v1")),
			"是" if bool(config.get("free_only", true)) else "否",
		]
	elif cfg_enabled:
		status_lbl.text = "状态：已选择远端，实际保持离线（%s）· 服务商：%s · 模型：%s" % [
			str(status.get("reason_text", status.get("reason", ""))),
			str(config.get("provider_id", "offline")),
			str(config.get("model_id", "local-rules-v1")),
		]
	else:
		status_lbl.text = "状态：已关闭（离线）· 服务商：%s · 模型：%s · 仅免费：%s" % [
			str(config.get("provider_id", "offline")),
			str(config.get("model_id", "local-rules-v1")),
			"是" if bool(config.get("free_only", true)) else "否",
		]

	var quota: Dictionary = status.get("quota", {})
	var used_txt: String = ""
	if quota is Dictionary and not (quota as Dictionary).is_empty():
		used_txt = " · 本小时已用 %d" % int((quota as Dictionary).get("used_total", 0))
	quota_lbl.text = "每小时上限：%d 次%s · 并发上限：%d · 超时：%d 秒" % [
		int(config.get("hourly_limit", 100)),
		used_txt,
		int(config.get("max_concurrency", 2)),
		int(config.get("timeout_seconds", 12)),
	]
	var cred_txt: String = "已设置" if bool(status.get("credentials_present", false)) else "未设置"
	var verified_txt: String = "已验证（本次会话）" if bool(status.get("remote_verified", false)) else "未验证"
	cred_lbl.text = "凭据：环境变量 %s %s（不读取到配置或日志）· 远端连接：%s" % [
		str(status.get("credential_env_var", "OPENCODE_API_KEY")),
		cred_txt,
		verified_txt,
	]
	if catalog_lbl.text.is_empty():
		catalog_lbl.text = "本地已知目录：%d 个模型（远端目录未联网核实）" % catalog_models.size()
	for fk in feature_checks.keys():
		var cb: CheckBox = feature_checks[fk]
		if cb != null:
			cb.set_pressed_no_signal(bool((config.get("toggles", {}) as Dictionary).get(fk, true)))
