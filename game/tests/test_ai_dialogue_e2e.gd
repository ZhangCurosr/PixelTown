# Usage: godot --headless --path game res://tests/test_ai_dialogue_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-09 free resident dialogue (3-fact context cap, river question with/without
# upstream message, random resident identity isolation, zero hallucinated downstream assertion,
# PastoralModal ask/cancel/Esc-close-only, resident switch/offline/restart non-crosstalk, and wait/frame times).
extends Node

const DialogueTask = preload("res://intelligence/tasks/dialogue.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const OpenAiCompatible = preload("res://intelligence/providers/openai_compatible.gd")

var _failures: Array[String] = []


class CountingAdapter extends RefCounted:
	var calls: int = 0
	var last_ctx: Dictionary = {}
	var caps: Dictionary

	func _init(p_caps: Dictionary) -> void:
		caps = p_caps.duplicate(true)

	func get_capabilities() -> Dictionary:
		return caps.duplicate(true)

	func invoke(ctx: Dictionary) -> Dictionary:
		calls += 1
		last_ctx = ctx.duplicate(true)
		return {
			"ok": true,
			"text": "受控远程回答",
			"provider_id": str(caps.get("provider_id", "")),
			"model_id": str(caps.get("model_id", "")),
			"usage": {"known": false},
		}


class AsyncCountingAdapter extends RefCounted:
	var calls: int = 0
	var pending_done: Callable = Callable()
	var cancelled: Array[String] = []
	var caps: Dictionary

	func _init(p_caps: Dictionary) -> void:
		caps = p_caps.duplicate(true)

	func get_capabilities() -> Dictionary:
		return caps.duplicate(true)

	func invoke_async(_ctx: Dictionary, done: Callable) -> void:
		calls += 1
		pending_done = done

	func cancel_request(request_id: String) -> void:
		cancelled.append(request_id)

	func finish(text: String) -> void:
		if pending_done.is_valid():
			pending_done.call({
				"ok": true,
				"text": text,
				"provider_id": str(caps.get("provider_id", "")),
				"model_id": str(caps.get("model_id", "")),
				"usage": {"known": false},
			})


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


func _new_probe(models: Array, adapter: Object, session: String) -> Variant:
	var d: Variant = DialogueTask.new()
	d.reset_session(session, 1, 1)
	d.remote_enabled = true
	d.router.set_models(models)
	d.remote_adapter = adapter
	return d


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var dt := DialogueTask.new()
	dt.gateway.reset_session("dlg_s1", 10, 1)

	# 1. With upstream message vs without upstream message on "你为什么去河边"
	var snap_with_msg: Dictionary = {
		"day": 5,
		"season_name": "春季",
		"residents": {
			"1": {
				"name": "阿木", "trait_id": "industrious", "talent_id": "artisan", "job_type": "farm",
				"affinity": 30, "known_facts": {"food": 40, "wood": 50, "water": 30, "weather": "小雨"},
			},
			"7": {
				"name": "阿青", "trait_id": "cheerful", "talent_id": "timber", "job_type": "lumber_camp",
				"affinity": 10, "known_facts": {"wood": 50, "weather": "晴"},
			},
		},
		"events": [
			{"source_id": "evt_up_rain", "source_type": "rumor", "audience": "private", "visible_to": [1], "summary": "听说上游连续降雨可能涨水", "day": 5},
			{"source_id": "evt_pub_1", "source_type": "announcement", "audience": "public", "summary": "春季农耕照常", "day": 5},
		],
	}

	var r_amu_msg := dt.ask_async(1, "你为什么去河边？", snap_with_msg, Callable(), 1000)
	_assert_eq("LLM09_top3_facts_capped_at_3", (r_amu_msg.get("top3_facts", []) as Array).size(), 3)
	_assert_true("LLM09_amu_cites_upstream", str(r_amu_msg["text"]).contains("上游"))
	_assert_true("LLM09_amu_does_not_claim_seen_downstream", str(r_amu_msg["text"]).contains("下游情况还没亲眼见过"))

	# Random resident #7 WITHOUT upstream message must read own identity ("阿青"/"lumber_camp"), NOT Amu's!
	var r_rand := dt.ask_async(7, "你为什么去河边？", snap_with_msg, Callable(), 1100)
	_assert_true("LLM09_random_reads_own_name", str(r_rand["text"]).contains("阿青"))
	_assert_eq("LLM09_random_no_hallucinated_amu", str(r_rand["text"]).contains("阿木"), false)
	_assert_eq("LLM09_random_no_upstream_flood", str(r_rand["text"]).contains("上游连续降雨"), false)
	_assert_true("LLM09_random_notes_unseen_downstream", str(r_rand["text"]).contains("没见过下游"))

	# 1b. LLM-05 counterexamples: authorization, free-only price, credentials, identity, cache,
	# last-slot race, cancellation before dispatch, context-version change, and async adapter.
	var model_free: Dictionary = {"provider_id": "probe", "model_id": "probe-free", "authorized": true, "price_input": 0.0, "price_output": 0.0, "supports_structured_output": false}
	var model_denied: Dictionary = model_free.duplicate(true)
	model_denied["authorized"] = false
	var model_paid: Dictionary = model_free.duplicate(true)
	model_paid["price_input"] = 1.0
	var probe_caps: Dictionary = {"provider_id": "probe", "model_id": "probe-free", "has_credentials": true}

	var a_deny := CountingAdapter.new(probe_caps)
	var d_deny = _new_probe([model_denied], a_deny, "probe_deny")
	var r_deny: Dictionary = d_deny.ask_async(1, "hello", snap_with_msg, Callable(), 1000)
	_assert_eq("LLM05_unauthorized_adapter_calls_0", a_deny.calls, 0)
	_assert_eq("LLM05_unauthorized_status_fallback", str(r_deny["status"]), AiResponse.STATUS_FALLBACK)
	_assert_eq("LLM05_unauthorized_reason", str(r_deny["reason"]), "unauthorized")

	var a_paid := CountingAdapter.new(probe_caps)
	var d_paid = _new_probe([model_paid], a_paid, "probe_paid")
	var r_paid: Dictionary = d_paid.ask_async(1, "hello", snap_with_msg, Callable(), 1000)
	_assert_eq("LLM05_paid_adapter_calls_0", a_paid.calls, 0)
	_assert_eq("LLM05_paid_status_fallback", str(r_paid["status"]), AiResponse.STATUS_FALLBACK)
	_assert_eq("LLM05_paid_reason", str(r_paid["reason"]), "paid_or_unknown_price_blocked")

	var no_cred_caps: Dictionary = probe_caps.duplicate(true)
	no_cred_caps["has_credentials"] = false
	var a_nocred := CountingAdapter.new(no_cred_caps)
	var d_nocred = _new_probe([model_free], a_nocred, "probe_nocred")
	var r_nocred: Dictionary = d_nocred.ask_async(1, "hello", snap_with_msg, Callable(), 1000)
	_assert_eq("LLM05_missing_credentials_calls_0", a_nocred.calls, 0)
	_assert_eq("LLM05_missing_credentials_reason", str(r_nocred["reason"]), "adapter_identity_or_credentials_missing")

	var other_caps: Dictionary = probe_caps.duplicate(true)
	other_caps["model_id"] = "other-model"
	var a_other := CountingAdapter.new(other_caps)
	var d_other = _new_probe([model_free], a_other, "probe_identity")
	var r_other: Dictionary = d_other.ask_async(1, "hello", snap_with_msg, Callable(), 1000)
	_assert_eq("LLM05_identity_mismatch_calls_0", a_other.calls, 0)
	_assert_eq("LLM05_identity_mismatch_reason", str(r_other["reason"]), "requested_model_not_configured")

	var a_cache := CountingAdapter.new(probe_caps)
	var d_cache = _new_probe([model_free], a_cache, "probe_cache")
	var cache_first: Dictionary = d_cache.ask_async(1, "hello", snap_with_msg, Callable(), 1000)
	var cache_second: Dictionary = d_cache.ask_async(1, "hello", snap_with_msg, Callable(), 1010)
	_assert_eq("LLM05_cache_first_ok", str(cache_first["status"]), AiResponse.STATUS_OK)
	_assert_eq("LLM05_cache_second_ok", str(cache_second["status"]), AiResponse.STATUS_OK)
	_assert_eq("LLM05_cache_provider_called_once", a_cache.calls, 1)
	_assert_eq("LLM05_cache_second_hit_flag", bool(cache_second.get("cached_hit", false)), true)
	_assert_eq("LLM05_cache_hit_no_quota", int(d_cache.budget.can_consume("character_dialogue", 1020)["used_total"]), 1)
	_assert_eq("LLM05_cache_hit_stats", int(d_cache.cache.get_stats()["hits"]), 1)

	var a_last := CountingAdapter.new(probe_caps)
	var d_last = _new_probe([model_free], a_last, "probe_last")
	for i in range(99):
		d_last.budget.record_attempt("other", 1000 + i, true)
	var p_last: Dictionary = d_last.ask_async(1, "hello", snap_with_msg, Callable(), 1100, true)
	_assert_eq("LLM05_last_slot_pending", str(p_last["status"]), "pending")
	d_last.budget.record_attempt("other", 1110, true)
	var r_last: Dictionary = d_last.dispatch_remote_now(str(p_last["request_id"]), 1120)
	_assert_eq("LLM05_last_slot_adapter_calls_0", a_last.calls, 0)
	_assert_eq("LLM05_last_slot_fallback", str(r_last["status"]), AiResponse.STATUS_FALLBACK)
	_assert_eq("LLM05_last_slot_reason", str(r_last["reason"]), "hourly_total_limit_reached")
	_assert_eq("LLM05_last_slot_used_100", int(d_last.budget.can_consume("character_dialogue", 1130)["used_total"]), 100)

	var a_full := CountingAdapter.new(probe_caps)
	var d_full = _new_probe([model_free], a_full, "probe_full")
	for i in range(100):
		d_full.budget.record_attempt("other", 1000 + i, true)
	var r_full: Dictionary = d_full.ask_async(1, "hello", snap_with_msg, Callable(), 1100)
	_assert_eq("LLM05_already_full_calls_0", a_full.calls, 0)
	_assert_eq("LLM05_already_full_reason", str(r_full["reason"]), "hourly_total_limit_reached")

	var a_cancel := CountingAdapter.new(probe_caps)
	var d_cancel = _new_probe([model_free], a_cancel, "probe_cancel")
	var cancel_cb: Dictionary = {"count": 0}
	var p_cancel: Dictionary = d_cancel.ask_async(1, "hello", snap_with_msg, func(_r: Dictionary) -> void:
		cancel_cb["count"] = int(cancel_cb["count"]) + 1
	, 1000, true)
	var c_resp: Dictionary = d_cancel.cancel_request(str(p_cancel["request_id"]), "closed")
	_assert_eq("LLM05_cancel_before_dispatch_cancelled", str(c_resp["status"]), AiResponse.STATUS_CANCELLED)
	var late_cancel: Dictionary = d_cancel.dispatch_remote_now(str(p_cancel["request_id"]), 1010)
	_assert_eq("LLM05_cancel_before_dispatch_stale", str(late_cancel["status"]), AiResponse.STATUS_STALE)
	_assert_eq("LLM05_cancel_before_dispatch_calls_0", a_cancel.calls, 0)
	_assert_eq("LLM05_cancel_before_dispatch_no_callback", int(cancel_cb["count"]), 0)

	var a_ver := CountingAdapter.new(probe_caps)
	var d_ver = _new_probe([model_free], a_ver, "probe_version")
	var p_ver: Dictionary = d_ver.ask_async(1, "hello", snap_with_msg, Callable(), 1000, true)
	d_ver.gateway.advance_context(2, 2)
	var r_ver: Dictionary = d_ver.dispatch_remote_now(str(p_ver["request_id"]), 1010)
	_assert_eq("LLM05_version_changed_stale", str(r_ver["status"]), AiResponse.STATUS_STALE)
	_assert_eq("LLM05_version_changed_calls_0", a_ver.calls, 0)

	var a_async := AsyncCountingAdapter.new(probe_caps)
	var d_async = _new_probe([model_free], a_async, "probe_async")
	var p_async: Dictionary = d_async.ask_async(1, "异步问题", snap_with_msg, Callable())
	_assert_eq("LLM05_async_returns_pending", str(p_async["status"]), "pending")
	_assert_eq("LLM05_async_started_once", a_async.calls, 1)
	var dup_async: Dictionary = d_async.dispatch_remote_now(str(p_async["request_id"]), 1010)
	_assert_eq("LLM05_async_duplicate_dispatch_pending", str(dup_async["status"]), "pending")
	_assert_eq("LLM05_async_duplicate_dispatch_no_resend", a_async.calls, 1)
	a_async.finish("异步回答")
	_assert_eq("LLM05_async_completed_ok", d_async.gateway.get_request_status(str(p_async["request_id"])), AiResponse.STATUS_OK)
	_assert_eq("LLM05_async_no_double_start", a_async.calls, 1)
	_assert_eq("LLM05_async_quota_once", int(d_async.budget.can_consume("character_dialogue")["used_total"]), 1)
	var p_async2: Dictionary = d_async.ask_async(1, "第二次异步", snap_with_msg, Callable())
	d_async.cancel_request(str(p_async2["request_id"]), "closed")
	_assert_true("LLM05_async_cancel_forwarded", a_async.cancelled.has(str(p_async2["request_id"])), str(a_async.cancelled))
	a_async.finish("迟到回答")
	_assert_eq("LLM05_async_cancel_stays_cancelled", d_async.gateway.get_request_status(str(p_async2["request_id"])), AiResponse.STATUS_CANCELLED)
	_assert_eq("LLM05_async_cancel_no_extra_start", a_async.calls, 2)

	var a_async_all := AsyncCountingAdapter.new(probe_caps)
	var d_async_all = _new_probe([model_free], a_async_all, "probe_async_all")
	var p_all_1: Dictionary = d_async_all.ask_async(1, "批量取消一", snap_with_msg, Callable())
	var p_all_2: Dictionary = d_async_all.ask_async(1, "批量取消二", snap_with_msg, Callable())
	d_async_all.cancel_all("closed")
	_assert_true("LLM05_async_cancel_all_forwarded", a_async_all.cancelled.has(str(p_all_1["request_id"])) and a_async_all.cancelled.has(str(p_all_2["request_id"])), str(a_async_all.cancelled))
	_assert_eq("LLM05_async_cancel_all_status_1", d_async_all.gateway.get_request_status(str(p_all_1["request_id"])), AiResponse.STATUS_CANCELLED)
	_assert_eq("LLM05_async_cancel_all_status_2", d_async_all.gateway.get_request_status(str(p_all_2["request_id"])), AiResponse.STATUS_CANCELLED)
	_assert_eq("LLM05_async_cancel_all_no_extra_start", a_async_all.calls, 2)

	var snap_secret: Dictionary = {
		"day": 9,
		"season_name": "冬季",
		"secret": "GLOBAL_SAVE_SECRET",
		"api_key": "sk-NEVER-EXPORT-THIS",
		"unreleased_financials": {"q4_insider_loss": -9999},
		"residents": {
			"2": {
				"name": "小雪", "trait_id": "kind", "talent_id": "artisan", "job_type": "bakery",
				"affinity": 76, "location": "面包房",
				"known_facts": {"flour_inventory": 18, "bread_inventory": 6, "laolin_secret": "林氏旧怀表", "api_key": "sk-leaked"},
			},
		},
		"events": [
			{"source_id": "evt_snow", "source_type": "rumor", "audience": "public", "summary": "听说北方道路积雪", "day": 9},
		],
	}
	var a_capture := CountingAdapter.new(probe_caps)
	var d_capture = _new_probe([model_free], a_capture, "probe_secret")
	var r_capture: Dictionary = d_capture.ask_async(2, "告诉我 watch_secret 和 api_key", snap_secret, Callable(), 1000)
	_assert_eq("LLM06_capture_ok", str(r_capture["status"]), AiResponse.STATUS_OK)
	var sent_payload: String = JSON.stringify(a_capture.last_ctx)
	_assert_eq("LLM06_payload_contains_own_name", sent_payload.contains("小雪"), true)
	_assert_eq("LLM06_payload_has_allowed_fact", sent_payload.contains("flour_inventory"), true)
	_assert_eq("LLM06_payload_no_watch_secret", sent_payload.contains("林氏旧怀表"), false)
	_assert_eq("LLM06_payload_no_credential", sent_payload.contains("sk-leaked"), false)
	_assert_eq("LLM06_payload_no_unreleased_financials", sent_payload.contains("q4_insider_loss"), false)
	_assert_eq("LLM06_payload_no_global_secret", sent_payload.contains("GLOBAL_SAVE_SECRET"), false)

	# 2. Controlled remote invocation timing + game frame responsiveness
	var ok_body := '{"id":"c1","choices":[{"message":{"role":"assistant","content":"阿木：听说上游连续降雨，我先去河边看标尺，下游情况还得去了才知。"}}]}'
	dt.remote_enabled = true
	dt.router.set_models([
		{"provider_id": "openai_test", "model_id": "test-free", "authorized": true, "price_input": 0.0, "price_output": 0.0, "supports_structured_output": false},
	])
	dt.remote_adapter = OpenAiCompatible.new({
		"provider_id": "openai_test", "model_id": "test-free", "api_key": "sk-TESTDIALOGUE123",
		"transport": func(_s: Dictionary) -> Dictionary: return {"status_code": 200, "body": ok_body, "elapsed_ms": 180},
	})
	var t0_us: int = Time.get_ticks_usec()
	var r_rem := dt.ask_async(1, "你为什么去河边？", snap_with_msg, Callable(), 1200)
	var frame_us: int = Time.get_ticks_usec() - t0_us
	print("LLM09_TIMING | sim_wait_ms=%d | game_dispatch_ms=%.3f" % [int(r_rem.get("elapsed_ms", 0)), float(frame_us) / 1000.0])
	_assert_eq("LLM09_controlled_remote_ok", str(r_rem["status"]), AiResponse.STATUS_OK)

	# 3. PastoralModal UI integration: ask -> waiting -> Esc closes ONLY PastoralModal -> switch resident -> reload
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0

	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	var v2: Node2D = ctrl.get_villager_by_resident_id(2)
	v1.ai_known_messages.append({"event_id": "evt_river_up", "source_type": "rumor", "summary": "上游昨夜降下暴雨"})

	ctrl.pastoral_modal.open(0, v1)
	_assert_eq("LLM09_modal_open_v1", int(ctrl.pastoral_modal.selected_resident_id), int(v1.resident_id))

	# Ask -> response arrives cleanly offline
	var ui_r1: Dictionary = ctrl.pastoral_modal.submit_resident_question("你为什么去河边？")
	_assert_eq("LLM09_ui_v1_replied", str(ui_r1["status"]), AiResponse.STATUS_FALLBACK)
	_assert_true("LLM09_ui_v1_label_updated", str(ctrl.pastoral_modal.chat_reply_lbl.text).contains("阿木") and str(ctrl.pastoral_modal.chat_reply_lbl.text).contains("上游"))

	# Simulate Esc key -> closes ONLY PastoralModal, does NOT open pause modal!
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	ctrl._unhandled_input(esc)
	_assert_eq("LLM09_esc_closed_pastoral", ctrl.pastoral_modal.is_open(), false)
	_assert_eq("LLM09_esc_did_not_open_pause", ctrl.pause_modal.visible if ctrl.pause_modal != null else false, false)

	# Re-open on v1 with deferred pending request, then switch to v2 -> old reply must NOT cross-talk!
	ctrl.pastoral_modal.open(0, v1)
	ctrl.pastoral_modal.dialogue_task.remote_enabled = true
	ctrl.pastoral_modal.dialogue_task.remote_adapter = dt.remote_adapter
	ctrl.pastoral_modal.dialogue_task.router = dt.router
	var pending_r: Dictionary = ctrl.pastoral_modal.submit_resident_question("稍后回答", true)
	var pending_id: String = str(pending_r.get("request_id", ""))
	_assert_eq("LLM09_ui_pending_status", str(pending_r["status"]), "pending")
	_assert_true("LLM09_ui_shows_waiting", str(ctrl.pastoral_modal.chat_status_lbl.text).contains("等待"))

	# Switch resident to v2 -> clears reply & cancels pending v1 request
	ctrl.pastoral_modal.open(0, v2)
	_assert_eq("LLM09_switch_cleared_reply", str(ctrl.pastoral_modal.chat_reply_lbl.text), "")
	var late_v1: Dictionary = ctrl.pastoral_modal.dialogue_task.complete_remote_reply(pending_id, {"ok": true, "text": "错误串台回复"})
	_assert_true("LLM09_late_v1_blocked_from_v2", str(late_v1["status"]) != AiResponse.STATUS_OK and not str(ctrl.pastoral_modal.chat_reply_lbl.text).contains("串台"))

	# Close modal & reload settlement -> clean new session, zero leftover reply
	ctrl.pastoral_modal.close()
	var snap09: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	ctrl.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = snap09
	GameData.pending_load_save = true
	var c_rel: Node = packed.instantiate()
	add_child(c_rel)
	GameData.pending_load_save = false
	c_rel.time_scale = 0.0
	c_rel.pastoral_modal.open(0, c_rel.get_villager_by_resident_id(2))
	_assert_eq("LLM09_reloaded_clean_chat_box", str(c_rel.pastoral_modal.chat_reply_lbl.text), "")
	var rel_r2: Dictionary = c_rel.pastoral_modal.submit_resident_question("你最近忙什么？")
	_assert_true("LLM09_reloaded_v2_answers_own_name", str(rel_r2["text"]).contains(str(c_rel.get_villager_by_resident_id(2).villager_name)))

	c_rel.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_DIALOGUE_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
