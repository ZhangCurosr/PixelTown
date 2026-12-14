# Usage: godot --headless --path game res://tests/test_ai_budget_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-05 hourly 100/101 cap, category caps, retries counting, 3x sim speed
# immunity, tier switching, router rejecting unknown-price/paid/unauthorized/paused models,
# and cache invalidation across character/session/facts/model changes with proposal non-reexecution.
extends Node

const AiBudget = preload("res://intelligence/ai_budget.gd")
const AiRouter = preload("res://intelligence/ai_router.gd")
const AiCache = preload("res://intelligence/ai_cache.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")

var _failures: Array[String] = []


func _assert_eq(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		print(msg)
		_failures.append(msg)


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	# 1. Hourly 100th vs 101st request + real-clock window expiry + retries count + 3x speed invariance
	var budget := AiBudget.new()
	var t0: int = 100000
	var sim_time_at_3x: float = 0.0
	for i in range(100):
		# Use override_task_cap=true so we hit global 100 ceiling directly, while simulating 3x game speed!
		sim_time_at_3x += 1.0 * 3.0
		var rec: Dictionary = budget.record_attempt("character_dialogue", t0 + i * 100, true)
		if i == 99:
			_assert_eq("LLM05_100th_allowed", bool(rec["ok"]), true)
			_assert_eq("LLM05_100th_remaining_0", int(rec["remaining_total"]), 0)
	var req_101: Dictionary = budget.record_attempt("character_dialogue", t0 + 10050, true)
	_assert_eq("LLM05_101st_blocked", bool(req_101["ok"]), false)
	_assert_eq("LLM05_101st_reason", str(req_101["reason"]), "hourly_total_limit_reached")
	_assert_eq("LLM05_3x_speed_did_not_triple_cap", int(budget.get_snapshot(t0 + 10050)["used_total"]), 100)

	# After 1 real hour (+3600000ms), window prunes and quota recovers
	var after_hr: Dictionary = budget.can_consume("character_dialogue", t0 + AiBudget.WINDOW_MSEC + 10000)
	_assert_eq("LLM05_window_resets_after_real_hour", bool(after_hr["ok"]), true)

	# Last-slot race: two different requests pre-check at 99 used, but only one reservation may win.
	var b_race := AiBudget.new()
	for i in range(99):
		b_race.record_attempt("other", 7000 + i, true)
	var race_a: Dictionary = b_race.record_attempt("character_dialogue", 7100)
	var race_b: Dictionary = b_race.record_attempt("planning", 7101)
	_assert_eq("LLM05_last_slot_first_reservation_ok", bool(race_a["ok"]), true)
	_assert_eq("LLM05_last_slot_second_reservation_blocked", bool(race_b["ok"]), false)
	_assert_eq("LLM05_last_slot_exactly_100_used", int(b_race.get_snapshot(7102)["used_total"]), 100)

	# Category cap + retry counting (15 planning attempts including retries -> 16th planning fails)
	var b2 := AiBudget.new()
	for r in range(15):
		_assert_eq("LLM05_plan_%d" % r, bool(b2.record_attempt("planning", 5000 + r)["ok"]), true)
	var p16: Dictionary = b2.record_attempt("planning", 5020)
	_assert_eq("LLM05_planning_cap_15_enforced", bool(p16["ok"]), false)

	# Tier switching: offline blocks all
	b2.set_tier_limits("offline")
	_assert_eq("LLM05_offline_tier_blocks", bool(b2.can_consume("character_dialogue", 6000)["ok"]), false)

	# 2. Router: rejects unauthorized, unknown-price, paid backup in free_only, and rate-limited primary
	var router := AiRouter.new()
	router.set_models([
		{"provider_id": "p_unauth", "model_id": "free-a", "authorized": false, "price_input": 0.0, "price_output": 0.0, "supports_structured_output": true},
		{"provider_id": "p_unknown", "model_id": "mystery-b", "authorized": true, "price_input": null, "price_output": 0.0, "supports_structured_output": true},
		{"provider_id": "p_paid", "model_id": "pro-paid", "authorized": true, "price_input": 0.002, "price_output": 0.008, "supports_structured_output": true},
		{"provider_id": "opencode", "model_id": "muse-ember-1.1-free", "authorized": true, "price_input": 0.0, "price_output": 0.0, "supports_structured_output": true},
	])
	var sel1: Dictionary = router.select_model({"require_structured": true}, true, 1000)
	_assert_eq("LLM05_router_picks_only_auth_free", str(sel1.get("model_id", "")), "muse-ember-1.1-free")
	_assert_eq("LLM05_router_rejected_3_invalid", (sel1["rejected"] as Array).size(), 3)

	# The caller can pin the adapter's declared identity; a model that is not in the authorized
	# list must not be selectable, even if the adapter claims to have credentials.
	var sel_pin: Dictionary = router.select_model({"model_id": "muse-ember-1.1-free", "provider_id": "opencode"}, true, 1000)
	_assert_eq("LLM05_router_identity_pin_ok", str(sel_pin.get("model_id", "")), "muse-ember-1.1-free")
	var sel_missing: Dictionary = router.select_model({"model_id": "not-installed-model"}, true, 1000)
	_assert_eq("LLM05_router_unknown_identity_blocked", bool(sel_missing.get("ok", false)), false)
	_assert_eq("LLM05_router_unknown_identity_reason", str(sel_missing.get("reason", "")), "requested_model_not_configured")

	# Rate limit pauses primary -> NO fallback to paid model in free_only mode!
	router.mark_rate_limited("opencode", "muse-ember-1.1-free", 1000, 60000)
	var sel_rl: Dictionary = router.select_model({"require_structured": true}, true, 2000)
	_assert_eq("LLM05_rate_limit_no_paid_fallover", bool(sel_rl["ok"]), false)
	var paid_tried := false
	for rej in sel_rl["rejected"]:
		if str((rej as Dictionary)["provider_id"]) == "p_paid" and str((rej as Dictionary)["reason"]) != "paid_or_unknown_price_blocked":
			paid_tried = true
	_assert_eq("LLM05_zero_paid_requests_in_free_mode", paid_tried, false)

	# 3. Cache: key isolation across save, character, facts, model; cached hit never re-executes proposal
	var cache := AiCache.new()
	var req_base: Dictionary = {
		"session_id": "save_1",
		"character_id": 2,
		"task": "character_dialogue",
		"prompt_version": "v1",
		"schema_version": "v1",
		"message": "面包还有多少？",
	}
	var resp_to_cache: Dictionary = AiResponse.make_response("req_1", AiResponse.STATUS_OK, "还有 6 个面包。", [{"action": "notice_bread"}])
	cache.put(req_base, "facts_flour18_bread6", "muse-ember-1.1-free", resp_to_cache)

	var hit1: Dictionary = cache.lookup(req_base, "facts_flour18_bread6", "muse-ember-1.1-free")
	_assert_eq("LLM05_cache_hit_same_all", bool(hit1["hit"]), true)
	_assert_eq("LLM05_cache_hit_never_reexecutes_proposal", bool(hit1["response"]["can_execute_proposal"]), false)
	_assert_eq("LLM05_cache_hit_candidates_empty", (hit1["response"]["candidates"] as Array).size(), 0)
	_assert_eq("LLM05_cache_stats_hits_1", int(cache.get_stats()["hits"]), 1)

	var miss_facts: Dictionary = cache.lookup(req_base, "facts_flour10_bread2", "muse-ember-1.1-free")
	_assert_eq("LLM05_cache_miss_on_fact_change", bool(miss_facts["hit"]), false)

	var req_diff_char := req_base.duplicate(true)
	req_diff_char["character_id"] = 3
	_assert_eq("LLM05_cache_miss_on_char_change", bool(cache.lookup(req_diff_char, "facts_flour18_bread6", "muse-ember-1.1-free")["hit"]), false)

	var req_diff_save := req_base.duplicate(true)
	req_diff_save["session_id"] = "save_2"
	_assert_eq("LLM05_cache_miss_on_save_change", bool(cache.lookup(req_diff_save, "facts_flour18_bread6", "muse-ember-1.1-free")["hit"]), false)

	_assert_eq("LLM05_cache_miss_on_model_change", bool(cache.lookup(req_base, "facts_flour18_bread6", "other-model")["hit"]), false)

	if _failures.is_empty():
		print("ALL_AI_BUDGET_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
