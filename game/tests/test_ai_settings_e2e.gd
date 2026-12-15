# Usage: godot --headless --path game res://tests/test_ai_settings_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-18 device AI settings (no network on first boot, unknown-price and
# unauthorized models blocked, consent disclosure & decline->offline, revoke/default cancel
# queued and in-flight work, env-only credentials, local probe, cache-key normalization,
# quota reservation failure, settings persist separately from world save, and 1280x720 UI).
# All connectivity tests use a controlled local transport; no external network is contacted.
extends Node

const AiSettings = preload("res://intelligence/ai_settings.gd")
const AiConfigStore = preload("res://app/ai_config_store.gd")
const AiRuntime = preload("res://app/ai_runtime.gd")
const DialogueTask = preload("res://intelligence/tasks/dialogue.gd")
const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")
const ManualAsyncTransport = preload("res://tests/support/manual_async_transport.gd")

const ENV_KEY_NAME: String = "OPENCODE_API_KEY"

var _failures: Array[String] = []
var _saved_env: String = ""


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


## Builds a fake credential at runtime so scans never see a literal key. It keeps the
## bearer-token shape so the no-leak assertions still exercise the same path.
func _make_fake_key(tag: String) -> String:
	return "sk-" + tag + str(Time.get_ticks_usec())


class HangingTransport extends RefCounted:
	var sent: int = 0
	var cancelled: Array[String] = []

	func send(request_id: String, _spec: Dictionary, _on_done: Callable) -> Dictionary:
		sent += 1
		return {"ok": true, "request_id": request_id, "kind": "hanging"}

	func cancel(request_id: String) -> bool:
		cancelled.append(request_id)
		return true

	func cancel_all() -> int:
		return 0


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	_saved_env = OS.get_environment(ENV_KEY_NAME)
	var env_key: String = _make_fake_key("TESTSETTINGSENV")
	OS.set_environment(ENV_KEY_NAME, env_key)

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

	# 1b. Runtime stays offline with the default config even when called before a question.
	var dt_default := DialogueTask.new()
	AiRuntime.configure_dialogue(c0, dt_default)
	_assert_eq("LLM18_runtime_default_offline", bool(dt_default.remote_enabled), false)
	_assert_eq("LLM18_runtime_default_no_adapter", dt_default.remote_adapter == null, true)
	_assert_eq("LLM18_runtime_default_reason", str(AiRuntime.get_last_state().get("reason", "")), "remote_disabled")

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

	# 3b. An unauthorized model is rejected even though its price is zero.
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[3])
	var unauthed_res: Dictionary = c0.ai_settings_modal.confirm_provider_switch(true)
	_assert_eq("LLM18_unauthorized_model_blocked", bool(unauthed_res["ok"]), false)
	_assert_eq("LLM18_unauthorized_reason", str(unauthed_res.get("reason", "")), "model_unauthorized")

	# 4. Switch provider shows data-scope notice; declining keeps offline!
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	_assert_true("LLM18_scope_notice_shown", str(c0.ai_settings_modal.scope_notice_lbl.text).contains("绝不上传完整世界存档"))
	var dec_res: Dictionary = c0.ai_settings_modal.confirm_provider_switch(false)
	_assert_eq("LLM18_decline_keeps_offline", bool(dec_res["config"]["ai_enabled"]), false)

	# Accepting enables device preference and saves to user://test_ai_settings_device.json (NOT world save!)
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	var acc_res: Dictionary = c0.ai_settings_modal.confirm_provider_switch(true)
	_assert_eq("LLM18_accept_enables_remote_pref", bool(acc_res["config"]["ai_enabled"]), true)

	# 4b. Runtime now installs an async-capable adapter, applies the quota cap and cache key.
	var dt_live := DialogueTask.new()
	AiRuntime.configure_dialogue(c0, dt_live)
	_assert_eq("LLM18_runtime_enables_with_consent", bool(dt_live.remote_enabled), true)
	var live_adapter: Object = AiRuntime.get_active_adapter(dt_live)
	_assert_true("LLM18_runtime_adapter_async", live_adapter != null and live_adapter.has_method("invoke_async"))
	_assert_true("LLM18_runtime_sync_invoke_rejected", live_adapter != null and str(live_adapter.invoke({"request_id": "r_sync"}).get("error_type", "")) == ProviderContract.ERR_ASYNC_REQUIRED)
	if live_adapter != null:
		var caps: Dictionary = live_adapter.get_capabilities()
		_assert_eq("LLM18_runtime_caps_credentials", bool(caps.get("has_credentials", false)), true)
		_assert_eq("LLM18_runtime_caps_no_secret", str(caps).contains("sk-"), false)
		_assert_eq("LLM18_runtime_caps_pricing", str(caps.get("pricing_status", "")), "catalog_zero_unverified")
	_assert_eq("LLM18_runtime_budget_cap", int(dt_live.budget.hourly_total_cap), 100)
	var cache_req_a: Dictionary = {
		"session_id": "cache_test", "character_id": 1, "task": "character_dialogue",
		"prompt_version": "v1", "schema_version": "v1", "message": "同一问题",
		"input": {"facts_version": "f1", "facts_count": 3},
	}
	var cache_req_b: Dictionary = {
		"session_id": "cache_test", "character_id": 1, "task": "character_dialogue",
		"prompt_version": "v1", "schema_version": "v1", "message": "同一问题",
	}
	dt_live.cache.put(cache_req_a, "f1", "opencode/muse-ember-1.1-free", {"text": "缓存回答"})
	var cache_hit: Dictionary = dt_live.cache.lookup(cache_req_b, "f1", "opencode/muse-ember-1.1-free")
	_assert_eq("LLM18_cache_key_normalized_hit", bool(cache_hit.get("hit", false)), true)

	# 4c. A failed quota reservation blocks the actual adapter dispatch.
	var quota_cfg: Dictionary = AiConfigStore.load_config(test_cfg_path)
	quota_cfg["hourly_limit"] = 1
	AiConfigStore.save_config(quota_cfg, test_cfg_path)
	var dt_quota := DialogueTask.new()
	var quota_transport := ManualAsyncTransport.new()
	AiRuntime.configure_dialogue_with_transport(c0, dt_quota, quota_transport)
	var quota_adapter: Object = AiRuntime.get_active_adapter(dt_quota)
	var quota_got: Array[Dictionary] = []
	var quota_first: Dictionary = dt_quota.budget.record_attempt("character_dialogue", 2000)
	var quota_second: Dictionary = dt_quota.budget.record_attempt("character_dialogue", 2000)
	_assert_eq("LLM18_quota_first_reserved", bool(quota_first.get("ok", false)), true)
	_assert_eq("LLM18_quota_second_rejected", bool(quota_second.get("ok", false)), false)
	if quota_adapter != null:
		quota_adapter.invoke_async({"request_id": "r_quota", "message": "hi"}, func(res: Dictionary) -> void:
			quota_got.append(res)
		)
	await get_tree().process_frame
	_assert_eq("LLM18_quota_failure_not_sent", quota_transport.pending_count(), 0)
	_assert_true("LLM18_quota_failure_callback", not quota_got.is_empty() and not bool(quota_got[0].get("ok", true)))
	if not quota_got.is_empty():
		_assert_true("LLM18_quota_failure_reason", str(quota_got[0].get("reason", "")).contains("hourly_limit_reached"))
	quota_transport.cancel_all()

	# 4d. At quota=1, two direct adapter dispatches may not reuse one reservation.
	var guard_task := DialogueTask.new()
	var guard_transport := ManualAsyncTransport.new()
	AiRuntime.configure_dialogue_with_transport(c0, guard_task, guard_transport)
	var guard_adapter: Object = AiRuntime.get_active_adapter(guard_task)
	var guard_callbacks: Array[Dictionary] = []
	if guard_adapter != null:
		guard_adapter.invoke_async({"request_id": "r_guard_1", "message": "hi"}, func(res: Dictionary) -> void:
			guard_callbacks.append(res)
		)
		guard_adapter.invoke_async({"request_id": "r_guard_2", "message": "hi"}, func(res: Dictionary) -> void:
			guard_callbacks.append(res)
		)
	await get_tree().process_frame
	_assert_eq("LLM18_guard_one_reservation_one_send", guard_transport.pending_count(), 1)
	_assert_eq("LLM18_guard_second_call_blocked", guard_callbacks.size(), 1)
	if not guard_callbacks.is_empty():
		_assert_true("LLM18_guard_second_reason", str(guard_callbacks[0].get("reason", "")).contains("hourly_limit_reached"))
	AiRuntime.release_dialogue(guard_task)

	# Restore normal quota and re-apply to the live dialogue task.
	quota_cfg["hourly_limit"] = 100
	AiConfigStore.save_config(quota_cfg, test_cfg_path)
	AiRuntime.configure_dialogue(c0, dt_live)
	_assert_eq("LLM18_runtime_budget_restored", int(dt_live.budget.hourly_total_cap), 100)

	# 5. Queue an active request, then revoke auth -> cancels queued requests & turns remote OFF
	var dlg_q: RefCounted = c0.pastoral_modal.dialogue_task.queue
	var sub_r: Dictionary = dlg_q.enqueue({"task": "character_dialogue", "character_id": 1, "message": "测试取消"}, Callable(), 1000)
	c0.ai_settings_modal.revoke_auth()
	_assert_eq("LLM18_revoke_disables_remote", bool(c0.ai_settings_modal.config["ai_enabled"]), false)
	_assert_eq("LLM18_revoke_cancels_queue", int(dlg_q.get_metrics()["in_flight_count"]) + int(dlg_q.get_metrics()["pending_count"]), 0)
	var late_chk: Dictionary = dlg_q.complete_in_flight(str(sub_r["request_id"]), {"status": "ok", "text": "late"}, 1010)
	_assert_eq("LLM18_revoked_req_stale", str(late_chk["status"]), "stale")
	_assert_eq("LLM18_runtime_revoked_offline", bool(dt_live.remote_enabled), false)

	# 5b. Re-enable, then revoke must cancel an in-flight async provider request.
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	c0.ai_settings_modal.confirm_provider_switch(true)
	var dt_cancel := DialogueTask.new()
	var cancel_transport := ManualAsyncTransport.new()
	AiRuntime.configure_dialogue_with_transport(c0, dt_cancel, cancel_transport)
	var cancel_adapter: Object = AiRuntime.get_active_adapter(dt_cancel)
	var cancel_got: Array[Dictionary] = []
	cancel_adapter.invoke_async({"request_id": "r_revoke_cancel", "message": "hi"}, func(res: Dictionary) -> void:
		cancel_got.append(res)
	)
	_assert_eq("LLM18_inflight_started", cancel_transport.pending_count(), 1)
	c0.ai_settings_modal.revoke_auth()
	_assert_true("LLM18_revoke_cancels_inflight_transport", cancel_transport.cancelled.has("r_revoke_cancel"))
	await get_tree().process_frame
	_assert_eq("LLM18_revoke_no_late_async_callback", cancel_got.size(), 0)

	# 5c. Releasing one dialogue task cancels only its own bridge; a sibling task keeps
	# its adapter, pending request and callback.
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	c0.ai_settings_modal.confirm_provider_switch(true)
	var dt_rel_a := DialogueTask.new()
	var rel_transport_a := ManualAsyncTransport.new()
	AiRuntime.configure_dialogue_with_transport(c0, dt_rel_a, rel_transport_a)
	var dt_rel_b := DialogueTask.new()
	var rel_transport_b := ManualAsyncTransport.new()
	AiRuntime.configure_dialogue_with_transport(c0, dt_rel_b, rel_transport_b)
	var rel_adapter_a: Object = AiRuntime.get_active_adapter(dt_rel_a)
	var rel_adapter_b: Object = AiRuntime.get_active_adapter(dt_rel_b)
	_assert_true("LLM18_release_two_tasks_configured", rel_adapter_a != null and rel_adapter_b != null and rel_adapter_a != rel_adapter_b)
	var rel_got_a: Array[Dictionary] = []
	var rel_got_b: Array[Dictionary] = []
	rel_adapter_a.invoke_async({"request_id": "r_release_a", "message": "hi"}, func(res: Dictionary) -> void:
		rel_got_a.append(res)
	)
	rel_adapter_b.invoke_async({"request_id": "r_release_b", "message": "hi"}, func(res: Dictionary) -> void:
		rel_got_b.append(res)
	)
	var live_before_release: int = AiRuntime.get_live_adapter_count()
	AiRuntime.release_dialogue(dt_rel_a)
	_assert_true("LLM18_release_cancels_own_inflight", rel_transport_a.cancelled.has("r_release_a"))
	_assert_eq("LLM18_release_clears_own_adapter", dt_rel_a.remote_adapter == null, true)
	_assert_eq("LLM18_release_disables_own_task", bool(dt_rel_a.remote_enabled), false)
	_assert_eq("LLM18_release_removes_own_state", AiRuntime.get_active_adapter(dt_rel_a) == null, true)
	_assert_eq("LLM18_release_keeps_sibling_adapter", AiRuntime.get_active_adapter(dt_rel_b) == rel_adapter_b, true)
	_assert_eq("LLM18_release_keeps_sibling_enabled", bool(dt_rel_b.remote_enabled), true)
	_assert_eq("LLM18_release_live_count_drops_one", AiRuntime.get_live_adapter_count(), live_before_release - 1)
	_assert_eq("LLM18_release_drops_own_callback", rel_got_a.size(), 0)
	_assert_eq("LLM18_release_keeps_sibling_pending", rel_transport_b.pending_count(), 1)
	_assert_eq("LLM18_release_late_reply_rejected", rel_transport_a.complete("r_release_a", {"status_code": 200, "body": "{}"}), false)
	rel_transport_b.complete("r_release_b", {"status_code": 200, "body": '{"choices":[{"message":{"content":"sibling ok"}}]}', "elapsed_ms": 5})
	await get_tree().process_frame
	_assert_eq("LLM18_release_sibling_callback_still_works", rel_got_b.size(), 1)
	_assert_eq("LLM18_release_sibling_reply_ok", bool(rel_got_b[0].get("ok", false)) if not rel_got_b.is_empty() else false, true)
	_assert_eq("LLM18_release_own_callback_stays_empty", rel_got_a.size(), 0)
	AiRuntime.release_dialogue(dt_rel_a)
	AiRuntime.release_dialogue(null)
	_assert_eq("LLM18_release_idempotent_keeps_sibling", AiRuntime.get_active_adapter(dt_rel_b) == rel_adapter_b, true)
	AiRuntime.release_dialogue(dt_rel_b)
	_assert_eq("LLM18_release_all_own_states_gone", AiRuntime.get_live_adapter_count(), live_before_release - 2)

	# 6. Explicit connection probe uses only the fixed short text and a local controlled reply.
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	c0.ai_settings_modal.confirm_provider_switch(true)
	var probe_specs: Array[Dictionary] = []
	var ok_body := '{"id":"probe1","choices":[{"message":{"role":"assistant","content":"OK"}}]}'
	c0.ai_settings_modal.set_test_transport(func(spec: Dictionary) -> Dictionary:
		probe_specs.append(spec.duplicate(true))
		return {"status_code": 200, "body": ok_body, "elapsed_ms": 21}
	)
	var probe_res: Dictionary = c0.ai_settings_modal.test_connection()
	_assert_eq("LLM18_probe_started", bool(probe_res.get("ok", false)), true)
	_assert_eq("LLM18_probe_counted", int(c0.ai_settings_modal.network_probe_count), 1)
	await get_tree().process_frame
	await get_tree().process_frame
	_assert_true("LLM18_probe_success_label", str(c0.ai_settings_modal.probe_lbl.text).contains("连接成功"))
	_assert_eq("LLM18_probe_no_secret_label", str(c0.ai_settings_modal.probe_lbl.text).contains("sk-"), false)
	_assert_eq("LLM18_probe_one_request", probe_specs.size(), 1)
	if not probe_specs.is_empty():
		var probe_body: Dictionary = JSON.parse_string(str(probe_specs[0].get("body", "{}"))) as Dictionary
		var messages: Array = probe_body.get("messages", [])
		var user_text: String = str((messages[1] as Dictionary).get("content", "")) if messages.size() > 1 else ""
		var system_text: String = str((messages[0] as Dictionary).get("content", "")) if not messages.is_empty() else ""
		_assert_eq("LLM18_probe_fixed_text", user_text, "ping")
		_assert_true("LLM18_probe_no_save_fields", not system_text.contains("save") and not system_text.contains("food") and not system_text.contains("resident"))
		_assert_eq("LLM18_probe_max_tokens", int(probe_body.get("max_tokens", 0)), 8)
		_assert_eq("LLM18_probe_body_no_secret", str(probe_specs[0].get("body", "")).contains("sk-"), false)
	_assert_eq("LLM18_probe_remote_verified", bool(AiRuntime.describe_status(c0, c0.pastoral_modal.dialogue_task).get("remote_verified", false)), true)
	c0.ai_settings_modal.set_test_transport(null)

	# 7. Catalog refresh only re-reads local state; it never sends a probe.
	var probes_before_refresh: int = int(c0.ai_settings_modal.network_probe_count)
	c0.ai_settings_modal.refresh_catalog()
	_assert_eq("LLM18_refresh_no_network", int(c0.ai_settings_modal.network_probe_count), probes_before_refresh)
	_assert_true("LLM18_catalog_has_policy_entries", c0.ai_settings_modal.catalog_models.size() >= 4)
	_assert_true("LLM18_catalog_marked_unverified", str(c0.ai_settings_modal.catalog_lbl.text).contains("未联网核实"))

	# 8. Hand-edited config cannot bypass the free-price/authorization flags.
	var hand_cfg: Dictionary = AiSettings.make_default_config()
	hand_cfg["ai_enabled"] = true
	hand_cfg["provider_id"] = "opencode"
	hand_cfg["model_id"] = "opencode/muse-ember-1.1-free"
	hand_cfg["consent_given"] = true
	hand_cfg["provider_authorized"] = true
	hand_cfg["free_price_verified"] = false
	var hand_clean: Dictionary = AiSettings.sanitize_config(hand_cfg)
	_assert_eq("LLM18_hand_edit_needs_price_flag", bool(hand_clean["ai_enabled"]), false)
	var paid_cfg: Dictionary = hand_cfg.duplicate(true)
	paid_cfg["provider_id"] = "unknown_prov"
	paid_cfg["model_id"] = "mystery-unknown-price"
	paid_cfg["free_price_verified"] = true
	var paid_clean: Dictionary = AiSettings.sanitize_config(paid_cfg)
	_assert_eq("LLM18_hand_edit_unknown_price_blocked", bool(paid_clean["ai_enabled"]), false)

	# 8b. Non-boolean security flags are not authorization: strings like "false" and
	# numbers like 1 must leave remote AI closed.
	var strict_ok: Dictionary = hand_cfg.duplicate(true)
	strict_ok["free_price_verified"] = true
	_assert_eq("LLM18_policy_real_bools_accepted", bool(AiSettings.evaluate_remote_policy(strict_ok).get("ok", false)), true)
	var forged_string: Dictionary = strict_ok.duplicate(true)
	forged_string["provider_authorized"] = "true"
	_assert_eq("LLM18_policy_string_auth_rejected", str(AiSettings.evaluate_remote_policy(forged_string).get("reason", "")), "provider_not_authorized")
	var forged_int: Dictionary = strict_ok.duplicate(true)
	forged_int["free_price_verified"] = 1
	_assert_eq("LLM18_policy_int_price_rejected", str(AiSettings.evaluate_remote_policy(forged_int).get("reason", "")), "free_price_unverified")
	var forged_enable: Dictionary = strict_ok.duplicate(true)
	forged_enable["ai_enabled"] = "false"
	_assert_eq("LLM18_policy_string_enable_rejected", str(AiSettings.evaluate_remote_policy(forged_enable).get("reason", "")), "remote_disabled")
	var string_flags: Dictionary = strict_ok.duplicate(true)
	string_flags["ai_enabled"] = "false"
	string_flags["consent_given"] = "false"
	string_flags["provider_authorized"] = "false"
	string_flags["free_price_verified"] = "false"
	var string_clean: Dictionary = AiSettings.sanitize_config(string_flags)
	_assert_eq("LLM18_sanitize_string_flags_closed", bool(string_clean["ai_enabled"]), false)
	var int_flags: Dictionary = strict_ok.duplicate(true)
	int_flags["ai_enabled"] = 1
	int_flags["consent_given"] = 1
	int_flags["provider_authorized"] = 1
	int_flags["free_price_verified"] = 1
	var int_clean: Dictionary = AiSettings.sanitize_config(int_flags)
	_assert_eq("LLM18_sanitize_int_flags_closed", bool(int_clean["ai_enabled"]), false)

	# 9. Re-enable preference, test Esc closes only AI settings modal, verify world save excludes AI config!
	c0.ai_settings_modal.begin_provider_switch(c0.ai_settings_modal.catalog_models[1])
	c0.ai_settings_modal.confirm_provider_switch(true)
	var world_save: Dictionary = JSON.parse_string(JSON.stringify(c0._build_save_dict())) as Dictionary
	var exts: Dictionary = world_save.get("extensions", {})
	_assert_eq("LLM18_world_save_no_ai_enabled", world_save.has("ai_enabled") or exts.has("ai_config"), false)
	_assert_eq("LLM18_world_save_no_provider_id", str(exts).contains("opencode/muse-ember-1.1-free"), false)

	# 10. Device config never stores the credential value, even if a caller passes one.
	var secret_cfg_path: String = "user://test_ai_settings_secret.json"
	var persist_tag: String = "MUSTNOTPERSIST"
	var persisted_key: String = _make_fake_key(persist_tag)
	AiConfigStore.save_config({"api_key": persisted_key, "provider_id": "opencode"}, secret_cfg_path)
	var cfg_text: String = ""
	var cfg_file := FileAccess.open(secret_cfg_path, FileAccess.READ)
	if cfg_file != null:
		cfg_text = cfg_file.get_as_text()
		cfg_file.close()
	_assert_eq("LLM18_config_file_no_secret", cfg_text.contains("sk-"), false)
	_assert_eq("LLM18_config_file_no_secret_key", cfg_text.contains(persist_tag), false)
	if FileAccess.file_exists(secret_cfg_path):
		DirAccess.remove_absolute(secret_cfg_path)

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

	# 11. Freeing a controller while a probe is in flight releases the static probe slot.
	var probe_cfg_path: String = "user://test_ai_probe_exit_%d_%d.json" % [OS.get_process_id(), Time.get_ticks_usec()]
	var c_probe: Node = packed.instantiate()
	add_child(c_probe)
	c_probe.time_scale = 0.0
	c_probe.ai_settings_modal.config_path = probe_cfg_path
	c_probe.ai_settings_modal.begin_provider_switch(c_probe.ai_settings_modal.catalog_models[1])
	c_probe.ai_settings_modal.confirm_provider_switch(true)
	var hang := HangingTransport.new()
	c_probe.ai_settings_modal.set_test_transport(hang)
	var probe_start: Dictionary = c_probe.ai_settings_modal.test_connection()
	_assert_eq("LLM18_probe_exit_started", bool(probe_start.get("ok", false)), true)
	var probe_id: String = str(probe_start.get("request_id", ""))
	c_probe.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	var c_after: Node = packed.instantiate()
	add_child(c_after)
	c_after.time_scale = 0.0
	c_after.ai_settings_modal.config_path = "user://test_ai_probe_exit_absent.json"
	var after_probe: Dictionary = c_after.ai_settings_modal.test_connection()
	_assert_true("LLM18_probe_exit_not_stuck", str(after_probe.get("reason", "")) != "probe_in_progress", str(after_probe))
	_assert_true("LLM18_probe_exit_cancelled", hang.cancelled.has(probe_id), str(hang.cancelled))
	c_after.queue_free()
	await get_tree().process_frame

	# Cleanup device test file
	var cleaned_def := AiSettings.restore_defaults()
	AiConfigStore.save_config(cleaned_def, test_cfg_path)
	if FileAccess.file_exists(test_cfg_path):
		DirAccess.remove_absolute(test_cfg_path)
	OS.set_environment(ENV_KEY_NAME, _saved_env)

	if _failures.is_empty():
		print("ALL_AI_SETTINGS_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
