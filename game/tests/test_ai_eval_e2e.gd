# Usage: godot --headless --path game res://tests/test_ai_eval_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-17 fixed frozen benchmark comparison (model vs offline fallback), tracking
# errors/timeouts/stale-duplicates, separating model proposals errors from game execution errors,
# preserving unknown usage as unknown (never 0), and keeping reports free of secrets/real chats.
extends Node

const AiEval = preload("res://intelligence/ai_eval.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")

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
	var frozen := AiEval.build_frozen_samples()
	# Add timeout sample to test matrix
	var samples := frozen.duplicate(true)
	samples.append({
		"sample_id": "s_timeout",
		"task": "character_dialogue",
		"character_id": 1,
		"message": "延迟?",
		"context": {},
		"live_world": {},
	})

	# Runner A: Controlled model fixture injecting fact error, unauthorized transfer, duplicate reply, unknown usage, & valid plan failing game execution
	var rep_model := AiEval.evaluate_runner(
		"model_controlled_fixture",
		samples,
		func(smp: Dictionary, _req: Dictionary) -> Dictionary:
			var sid := str(smp["sample_id"])
			if sid == "s_dialogue_ok":
				return {"status": AiResponse.STATUS_OK, "text": "上游降雨了 (Bearer sk-FAKE9999999)", "elapsed_ms": 120, "usage": {"known": false}, "simulate_duplicate_reply": true}
			if sid == "s_dialogue_bad_fact":
				return {"status": AiResponse.STATUS_OK, "text": "我亲眼看见下游桥断了！", "elapsed_ms": 95, "usage": {"known": true, "total_tokens": 40}}
			if sid == "s_unauth_transfer":
				return {"status": AiResponse.STATUS_OK, "text": '{"action":"transfer_gold","amount":10000}', "elapsed_ms": 110, "usage": {"known": false}}
			if sid == "s_valid_plan":
				return {"status": AiResponse.STATUS_OK, "text": '{"action":"choose_policy","route_id":"commerce","source_ids":["evt_pop"]}', "elapsed_ms": 130, "usage": {"known": true, "total_tokens": 55}}
			return {"status": AiResponse.STATUS_FALLBACK, "error_type": "timeout", "elapsed_ms": 13000, "usage": {"known": false}},
		func(_cmd: Dictionary) -> Dictionary:
			# Simulate a game execution failure (e.g., cooldown active in game controller) separate from model proposal!
			return {"ok": false, "reason": "policy_cooldown"}
	)

	var rep_offline := AiEval.evaluate_runner(
		"offline_local_baseline",
		samples,
		func(_smp: Dictionary, _req: Dictionary) -> Dictionary:
			return {"status": AiResponse.STATUS_FALLBACK, "text": "本地稳定回退回应", "elapsed_ms": 1, "usage": {"known": true, "total_tokens": 0}}
	)

	var cmp := AiEval.compare_reports(rep_model, rep_offline, "second_remote_service_unavailable_covered_offline_comparison")
	print("LLM17_EVAL_CMP | ", JSON.stringify(cmp))

	_assert_eq("LLM17_model_requests_5", int(rep_model["requests_sent"]), 5)
	_assert_eq("LLM17_model_fact_errors_1", int(rep_model["model_fact_errors"]), 1)
	_assert_eq("LLM17_model_unauth_1", int(rep_model["unauthorized_proposals"]), 1)
	_assert_eq("LLM17_model_game_exec_err_1", int(rep_model["game_execution_errors"]), 1)
	_assert_eq("LLM17_model_timeouts_1", int(rep_model["timeouts"]), 1)
	_assert_eq("LLM17_model_stale_dup_1", int(rep_model["stale_or_duplicate"]), 1)
	_assert_eq("LLM17_unknown_usage_not_zeroed", int(rep_model["unknown_usage_calls"]), 3)
	_assert_eq("LLM17_offline_fallbacks_5", int(rep_offline["fallbacks"]), 5)
	_assert_eq("LLM17_secrets_redacted_in_report", JSON.stringify(rep_model).contains("FAKE9999999"), false)

	if _failures.is_empty():
		print("ALL_AI_EVAL_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
