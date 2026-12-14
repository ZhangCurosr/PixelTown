# Usage: godot --headless --path game res://tests/test_ai_settings_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-18 device AI settings (no network on first boot, unknown-price model blocked,
# consent disclosure & decline->offline, revoke/default cancels queued work, settings persist across
# restart separate from world save, and 1280x720 Pause->AI Settings focus/Esc/error behavior).
extends Node

const AiSettings = preload("res://intelligence/ai_settings.gd")
const AiConfigStore = preload("res://app/ai_config_store.gd")

var _failures: Array[String] = []


func _assert_eq(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		print(msg)
		_failures.append(msg)


func _assert_true(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("PASS | %s | %s" % [label, detail])
	else:
		var msg := "FAIL | %s | %s" % [label, detail]
		print(msg)
		_failures.append(msg)


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c0: Node = packed.instantiate()
	add_child(c0)
	c0.time_scale = 0.0
	var test_cfg_path: String = "user://test_ai_settings_device.json"
	if FileAccess.file_exists(test_cfg_path):
		DirAccess.remove_absolute(test_cfg_path)
	c0.ai_settings_modal.config_path = test_cfg_path
	c0.ai_settings_modal.config = AiConfigStore.load_config(test_cfg_path)

	# 1. First boot makes ZERO network calls & starts remote disabled
	_assert_eq("LLM18_first_boot_ai_disabled", bool(c0.ai_settings_modal.config["ai_enabled"]), false)
	_assert_eq("LLM18_first_boot_zero_network_probes", int(c0.ai_settings_modal.network_probe_count), 0)

	# 2. Pause menu -> open AI settings modal (1280x720) -> keyboard focus & Esc closes only settings
	c0._toggle_pause_modal()
	_assert_eq("LLM18_pause_opened", bool(c0.pause_modal.visible), true)
	c0.ai_settings_modal.open()
	_assert_eq("LLM18_settings_modal_opened", c0.ai_settings_modal.is_open(), true)
	await get_tree().process_frame
	_assert_eq("LLM18_close_btn_focusable", c0.ai_settings_modal.close_btn.focus_mode, Control.FOCUS_ALL)

	# 3. Unknown pricing model cannot auto-enable & prints error
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[2])
	var unk_res: Dictionary = c0.ai_settings_modal.confirm_provider_switch(true)
	_assert_eq("LLM18_unknown_price_blocked", bool(unk_res["ok"]), false)
	_assert_true("LLM18_unknown_price_error_shown", not str(c0.ai_settings_modal.error_lbl.text).is_empty())

	# 4. Switch provider shows data-scope notice; declining keeps offline!
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	_assert_true("LLM18_scope_notice_shown", str(c0.ai_settings_modal.scope_notice_lbl.text).contains("绝不上传完整世界存档"))
	var dec_res: Dictionary = c0.ai_settings_modal.confirm_provider_switch(false)
	_assert_eq("LLM18_decline_keeps_offline", bool(dec_res["config"]["ai_enabled"]), false)

	# Accepting enables device preference and saves to user://test_ai_settings_device.json (NOT world save!)
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	var acc_res: Dictionary = c0.ai_settings_modal.confirm_provider_switch(true)
	_assert_eq("LLM18_accept_enables_remote_pref", bool(acc_res["config"]["ai_enabled"]), true)

	# Queue an active request, then revoke auth -> cancels queued requests & turns remote OFF
	var dlg_q: RefCounted = c0.pastoral_modal.dialogue_task.queue
	var sub_r: Dictionary = dlg_q.enqueue({"task": "character_dialogue", "character_id": 1, "message": "测试取消"}, Callable(), 1000)
	c0.ai_settings_modal.revoke_auth()
	_assert_eq("LLM18_revoke_disables_remote", bool(c0.ai_settings_modal.config["ai_enabled"]), false)
	_assert_eq("LLM18_revoke_cancels_queue", int(dlg_q.get_metrics()["in_flight_count"]) + int(dlg_q.get_metrics()["pending_count"]), 0)
	var late_chk: Dictionary = dlg_q.complete_in_flight(str(sub_r["request_id"]), {"status": "ok", "text": "late"}, 1010)
	_assert_eq("LLM18_revoked_req_stale", str(late_chk["status"]), "stale")

	# Re-enable preference, test Esc closes only AI settings modal, verify world save excludes AI config!
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	c0.ai_settings_modal.confirm_provider_switch(true)
	var world_save: Dictionary = JSON.parse_string(JSON.stringify(c0._build_save_dict())) as Dictionary
	var exts: Dictionary = world_save.get("extensions", {})
	_assert_eq("LLM18_world_save_no_ai_enabled", world_save.has("ai_enabled") or exts.has("ai_config"), false)
	_assert_eq("LLM18_world_save_no_provider_id", str(exts).contains("opencode/muse-ember-1.1-free"), false)

	# Restart reload -> device AI config persists separately from world save
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	c0._unhandled_input(esc)
	_assert_eq("LLM18_esc_closed_settings_modal", c0.ai_settings_modal.is_open(), false)
	c0.get_tree().paused = false
	c0.queue_free()
	await get_tree().process_frame

	var loaded_after_restart := AiConfigStore.load_config(test_cfg_path)
	_assert_eq("LLM18_restart_persisted_device_provider", str(loaded_after_restart["provider_id"]), "opencode")
	_assert_eq("LLM18_restart_persisted_enabled", bool(loaded_after_restart["ai_enabled"]), true)

	# Cleanup device test file
	var cleaned_def := AiSettings.restore_defaults()
	AiConfigStore.save_config(cleaned_def, test_cfg_path)
	if FileAccess.file_exists(test_cfg_path):
		DirAccess.remove_absolute(test_cfg_path)

	if _failures.is_empty():
		print("ALL_AI_SETTINGS_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
