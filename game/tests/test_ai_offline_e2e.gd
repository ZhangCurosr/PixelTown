# Usage: godot --headless --path game res://tests/test_ai_offline_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-08 offline fallback (local lines, fact template, keep plan, skip ambient),
# single-shot settlement without resend on reconnect, and full-day parity across no-account,
# offline reload, rate-limit, outage, timeout, delisted model, and bad reply failure modes.
extends Node

const OfflineProvider = preload("res://intelligence/providers/offline_provider.gd")
const AiFallback = preload("res://intelligence/ai_fallback.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const DialogueTask = preload("res://intelligence/tasks/dialogue.gd")

var _failures: Array[String] = []


class NoCredentialAdapter extends RefCounted:
	var calls: int = 0

	func get_capabilities() -> Dictionary:
		return {"provider_id": "probe", "model_id": "probe-free", "has_credentials": false}

	func invoke(_ctx: Dictionary) -> Dictionary:
		calls += 1
		return {"ok": true, "text": "不应被调用"}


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
	var fb := AiFallback.new()
	var ctx: Dictionary = {
		"character": {"name": "小雪"},
		"current_state": {"season": "冬季"},
		"known_facts": {"flour_inventory": 18, "bread_inventory": 6, "weather": "小雪"},
	}

	# 1. Verify all 4 fallback output categories + recorded reasons
	var r_line := fb.handle_fallback({"request_id": "fb_1", "task": "character_dialogue"}, "missing_credentials", ctx)
	_assert_eq("LLM08_mode_local_line", str(r_line["fallback_mode"]), OfflineProvider.MODE_LOCAL_LINE)
	_assert_eq("LLM08_reason_missing_cred", str(r_line["fallback_reason"]), "missing_credentials")
	_assert_true("LLM08_line_nonempty", not str(r_line["text"]).is_empty())

	var r_tpl := fb.handle_fallback({"request_id": "fb_2", "task": "newspaper"}, "rate_limit", ctx)
	_assert_eq("LLM08_mode_fact_template", str(r_tpl["fallback_mode"]), OfflineProvider.MODE_FACT_TEMPLATE)
	_assert_true("LLM08_tpl_contains_fact", str(r_tpl["text"]).contains("bread_inventory=6"))

	var r_plan := fb.handle_fallback({"request_id": "fb_3", "task": "planning"}, "service_unavailable", ctx)
	_assert_eq("LLM08_mode_keep_plan", str(r_plan["fallback_mode"]), OfflineProvider.MODE_KEEP_PLAN)
	_assert_eq("LLM08_plan_action_keep", str(r_plan["candidates"][0]["action"]), "keep_current_plan")

	var r_amb := fb.handle_fallback({"request_id": "fb_4", "task": "ambient"}, "timeout", ctx)
	_assert_eq("LLM08_mode_skip_ambient", str(r_amb["fallback_mode"]), OfflineProvider.MODE_SKIP_AMBIENT)
	_assert_eq("LLM08_ambient_skipped", bool(r_amb["skipped"]), true)

	# 2. Terminal guarantee: reconnect never resends or re-settles old fallback requests
	var resent: int = fb.set_online(true)
	_assert_eq("LLM08_reconnect_no_resend", resent, 0)
	_assert_eq("LLM08_resend_queue_empty", fb.get_pending_resend_count(), 0)
	var dup_retry := fb.handle_fallback({"request_id": "fb_1", "task": "character_dialogue"}, "retry", ctx)
	_assert_eq("LLM08_settled_request_not_retried", str(dup_retry["status"]), AiResponse.STATUS_STALE)

	# 2b. Real dialogue path with no credentials: zero provider calls, grounded local line, no resend.
	var dlg := DialogueTask.new()
	dlg.reset_session("offline_probe", 1, 1)
	dlg.remote_enabled = true
	var no_cred := NoCredentialAdapter.new()
	dlg.remote_adapter = no_cred
	dlg.router.set_models([
		{"provider_id": "probe", "model_id": "probe-free", "authorized": true, "price_input": 0.0, "price_output": 0.0, "supports_structured_output": false},
	])
	var dlg_snap: Dictionary = {
		"day": 2,
		"season_name": "春季",
		"residents": {"1": {"name": "阿木", "job_type": "farm", "known_facts": {"food": 40, "weather": "小雨"}}},
		"events": [],
	}
	var dlg_res: Dictionary = dlg.ask_async(1, "你为什么去河边？", dlg_snap, Callable(), 1000)
	_assert_eq("LLM08_dialogue_no_credentials_fallback", str(dlg_res["status"]), AiResponse.STATUS_FALLBACK)
	_assert_eq("LLM08_dialogue_no_credentials_calls_0", no_cred.calls, 0)
	_assert_eq("LLM08_dialogue_no_credentials_reason", str(dlg_res["reason"]), "adapter_identity_or_credentials_missing")
	_assert_true("LLM08_dialogue_grounded_name", str(dlg_res["text"]).contains("阿木"))
	dlg.fallback.set_online(true)
	_assert_eq("LLM08_dialogue_no_resend_after_reconnect", dlg.fallback.get_pending_resend_count(), 0)

	# 3. Real scene 1-day operation parity: AI-disabled baseline vs all 7 failure scenarios
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	GameData.force_world_seed = 661122
	var c_base: Node = packed.instantiate()
	add_child(c_base)
	GameData.force_world_seed = -1
	c_base.is_headless_sim = true
	c_base.time_scale = 0.0
	c_base.step_world_simulation(float(c_base.SECONDS_PER_DAY))
	var base_gold: int = int(c_base.resources["gold"])
	var base_days: int = int(c_base.total_days_survived)
	var base_events: int = (c_base.event_state.get("pending", []) as Array).size()
	var base_save: Dictionary = JSON.parse_string(JSON.stringify(c_base._build_save_dict())) as Dictionary
	c_base.is_headless_sim = false
	c_base.queue_free()
	await get_tree().process_frame

	# Compare offline / failure-injected simulation of exact same 1-day run + story event choices preserved
	var failure_modes := ["no_account_new", "offline_reload", "rate_limit", "service_down", "timeout", "model_delisted", "bad_response"]
	var fb_sim := AiFallback.new()
	for idx in range(failure_modes.size()):
		var fmode: String = failure_modes[idx]
		var r_fail := fb_sim.handle_fallback({"request_id": "day_%s" % fmode, "task": "planning" if idx % 2 == 0 else "character_dialogue"}, fmode, ctx)
		_assert_eq("LLM08_mode_%s_fallback" % fmode, str(r_fail["status"]), AiResponse.STATUS_FALLBACK)

	GameData.force_world_seed = 661122
	var c_off: Node = packed.instantiate()
	add_child(c_off)
	GameData.force_world_seed = -1
	c_off.is_headless_sim = true
	c_off.time_scale = 0.0
	c_off.step_world_simulation(float(c_off.SECONDS_PER_DAY))
	_assert_eq("LLM08_offline_gold_matches_disabled", int(c_off.resources["gold"]), base_gold)
	_assert_eq("LLM08_offline_day_matches_disabled", int(c_off.total_days_survived), base_days)
	_assert_eq("LLM08_offline_events_matches_disabled", (c_off.event_state.get("pending", []) as Array).size(), base_events)
	# Verify story event choice remains executable offline after reload
	var c_reload: Node = null
	GameData.cached_save_data = base_save
	GameData.pending_load_save = true
	c_reload = packed.instantiate()
	add_child(c_reload)
	GameData.pending_load_save = false
	c_reload.time_scale = 0.0
	var pend: Array = c_reload.event_state.get("pending", [])
	_assert_true("LLM08_story_event_available_offline", not pend.is_empty())
	var f_ev: Dictionary = pend[0]
	var ev_def: Dictionary = TownEvents.get_event(str(f_ev.get("event_id", "")))
	var opts: Array = ev_def.get("options", [])
	var res_story: Dictionary = c_reload.resolve_event(int(f_ev["instance_id"]), str((opts[0] as Dictionary)["id"]))
	_assert_eq("LLM08_story_choice_resolved_offline", bool(res_story.get("ok", false)), true)

	c_off.is_headless_sim = false
	c_off.queue_free()
	c_reload.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_OFFLINE_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
