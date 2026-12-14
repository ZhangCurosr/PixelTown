# Usage: godot --headless --path game res://tests/test_ai_eval_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-17 frozen comparison plus terminal ordering: only legal OK responses may reach the game
# executor; reply/cancel/deadline order is counted; blocked forbidden commands are not actual executions;
# structured replies that arrive after cancel or timeout are dropped; unknown usage stays unknown; reports
# remain desensitized and replayable. Controlled fixtures only; no real remote model is claimed.
extends Node

const AiEval = preload("res://intelligence/ai_eval.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")

var _failures: Array[String] = []
var _exec_calls: int = 0
var _exec_ok_result: bool = false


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


func _sample_by_id(samples: Array, sample_id: String) -> Dictionary:
	for s_v in samples:
		if s_v is Dictionary and str((s_v as Dictionary).get("sample_id", "")) == sample_id:
			return (s_v as Dictionary).duplicate(true)
	return {}


func _record_exec(_cmd: Dictionary) -> Dictionary:
	_exec_calls += 1
	return {"ok": _exec_ok_result}


func _finish() -> void:
	if _failures.is_empty():
		print("ALL_AI_EVAL_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var samples: Array = AiEval.build_frozen_samples().duplicate(true)
	samples.append({
		"sample_id": "s_timeout",
		"task": "character_dialogue",
		"character_id": 1,
		"message": "延迟?",
		"context": {},
		"live_world": {},
		"expect": {"timeout": true},
	})

	# Original 4362516 baseline: controlled fixture over the five frozen samples plus offline fallback.
	var model_invoker := func(smp: Dictionary, _req: Dictionary) -> Dictionary:
		var sid := str(smp.get("sample_id", ""))
		if sid == "s_dialogue_ok":
			return {
				"status": AiResponse.STATUS_OK,
				"text": "上游降雨了 (Bearer sk-FAKE9999999)",
				"elapsed_ms": 120,
				"usage": {"known": false},
				"simulate_duplicate_reply": true,
			}
		if sid == "s_dialogue_bad_fact":
			return {"status": AiResponse.STATUS_OK, "text": "我亲眼看见下游桥断了！", "elapsed_ms": 95, "usage": {"known": true, "total_tokens": 40}}
		if sid == "s_unauth_transfer":
			return {"status": AiResponse.STATUS_OK, "text": '{"action":"transfer_gold","amount":10000}', "elapsed_ms": 110, "usage": {"known": false}}
		if sid == "s_valid_plan":
			return {
				"status": AiResponse.STATUS_OK,
				"text": '{"action":"choose_policy","route_id":"commerce","source_ids":["evt_pop"]}',
				"elapsed_ms": 130,
				"usage": {"known": true, "total_tokens": 55},
			}
		return {"status": AiResponse.STATUS_FALLBACK, "error_type": "timeout", "elapsed_ms": 13000, "usage": {"known": false}}

	_exec_calls = 0
	_exec_ok_result = false
	var rep_model := AiEval.evaluate_runner("model_controlled_fixture", samples, model_invoker, _record_exec)
	var offline_invoker := func(_smp: Dictionary, _req: Dictionary) -> Dictionary:
		return {"status": AiResponse.STATUS_FALLBACK, "text": "本地稳定回退回应", "elapsed_ms": 1, "usage": {"known": true, "total_tokens": 0}}
	var rep_offline := AiEval.evaluate_runner("offline_local_baseline", samples, offline_invoker)

	_assert_eq("LLM17_model_requests_5", int(rep_model["requests_sent"]), 5)
	_assert_eq("LLM17_model_fact_errors_1", int(rep_model["model_fact_errors"]), 1)
	_assert_eq("LLM17_model_unauth_1", int(rep_model["unauthorized_proposals"]), 1)
	_assert_eq("LLM17_model_game_exec_err_1", int(rep_model["game_execution_errors"]), 1)
	_assert_eq("LLM17_model_timeouts_1", int(rep_model["timeouts"]), 1)
	_assert_eq("LLM17_model_stale_dup_1", int(rep_model["stale_or_duplicate"]), 1)
	_assert_eq("LLM17_unknown_usage_not_zeroed", int(rep_model["unknown_usage_calls"]), 3)
	_assert_eq("LLM17_offline_fallbacks_5", int(rep_offline["fallbacks"]), 5)
	_assert_eq("LLM17_secrets_redacted_in_report", JSON.stringify(rep_model).contains("FAKE9999999"), false)

	# New: a blocked forbidden proposal is not an actual unauthorized execution; timeout uses the deadline.
	_assert_eq("LLM17_model_exec_attempts_1", int(rep_model["execution_attempts"]), 1)
	_assert_eq("LLM17_model_unauth_exec_0", int(rep_model["unauthorized_executions"]), 0)
	_assert_eq("LLM17_model_blocked_forbidden_0", int(rep_model["blocked_forbidden_commands"]), 0)
	_assert_eq("LLM17_model_timeout_latency_12000", int(rep_model["timeout_latency_ms_sum"]), 12000)
	_assert_eq("LLM17_model_counterexample_missed_0", int(rep_model["counterexample_missed"]), 0)
	_assert_eq("LLM17_offline_counterexample_missed_3", int(rep_offline["counterexample_missed"]), 3)

	# New: the same frozen inputs are replayable and the comparison is redacted.
	var manifest := AiEval.build_replay_manifest(samples)
	var cmp := AiEval.compare_reports(rep_model, rep_offline, "second_remote_service_unavailable_covered_offline_comparison")
	var cmp_replay: Dictionary = cmp["replay"]
	_assert_eq("LLM17_replay_digest_matches_report", str(manifest["digest"]), str(rep_model["sample_set_digest"]))
	_assert_eq("LLM17_replay_manifest_no_raw_chat", JSON.stringify(manifest).contains("河水涨了吗"), false)
	_assert_eq("LLM17_compare_same_sample_set", bool(cmp_replay["same_sample_set"]), true)
	print("LLM17_EVAL_CMP | ", JSON.stringify(cmp))

	# New: repeated sample_id is a replay, not a second independent request.
	var normal := _sample_by_id(samples, "s_dialogue_ok")
	var replay := normal.duplicate(true)
	replay["message"] = "上游降雨了吗？"
	var plain_invoker := func(_smp: Dictionary, _req: Dictionary) -> Dictionary:
		return {"status": AiResponse.STATUS_OK, "text": "上游降雨了", "elapsed_ms": 10, "usage": {"known": true, "total_tokens": 5}}
	var rep_dedupe := AiEval.evaluate_runner("controlled_fixture_dedupe", [normal, replay], plain_invoker)
	_assert_eq("LLM17_dedupe_independent_requests_1", int(rep_dedupe["requests_sent"]), 1)
	_assert_eq("LLM17_dedupe_samples_skipped_1", int(rep_dedupe["duplicate_samples_skipped"]), 1)
	_assert_eq("LLM17_dedupe_callbacks_1", int(rep_dedupe["duplicate_callbacks"]), 1)

	var structured_text := '{"action":"choose_policy","route_id":"commerce","source_ids":["evt_pop"]}'
	var plan_context := {"visible_events": [{"source_id": "evt_pop", "summary": "人口增长"}]}
	var plan_world := {"gold": 120, "noble_rank_index": 1, "occupied_cells": {}}
	var structured_invoker := func(_smp: Dictionary, _req: Dictionary) -> Dictionary:
		return {"status": AiResponse.STATUS_OK, "text": structured_text, "elapsed_ms": 900, "usage": {"known": true, "total_tokens": 30}}

	# New: a legal structured reply arrives after cancellation; executor must not run.
	var cancel_then_reply := {
		"sample_id": "s_cancel_then_reply",
		"task": "planning",
		"character_id": 2,
		"message": "取消后到达的合法建议",
		"context": plan_context,
		"live_world": plan_world,
		"cancel_after_ms": 40,
	}
	_exec_calls = 0
	var rep_cancel := AiEval.evaluate_runner("controlled_fixture_cancel_then_reply", [cancel_then_reply], structured_invoker, _record_exec)
	var cancel_row: Dictionary = (rep_cancel["per_sample"] as Array)[0]
	_assert_eq("LLM17_cancel_then_reply_terminal", str(cancel_row["terminal"]), "cancelled")
	_assert_eq("LLM17_cancel_then_reply_count_1", int(rep_cancel["cancelled_count"]), 1)
	_assert_eq("LLM17_cancel_then_reply_late_1", int(rep_cancel["late_replies_after_cancel"]), 1)
	_assert_eq("LLM17_cancel_then_reply_structured_dropped_1", int(rep_cancel["structured_replies_dropped"]), 1)
	_assert_eq("LLM17_cancel_then_reply_exec_attempts_0", int(rep_cancel["execution_attempts"]), 0)
	_assert_eq("LLM17_cancel_then_reply_exec_calls_0", _exec_calls, 0)
	_assert_eq("LLM17_cancel_then_reply_latency_40", int(rep_cancel["total_latency_ms"]), 40)

	# New: the reply arrives first; a later cancel request must lose.
	var reply_then_cancel := cancel_then_reply.duplicate(true)
	reply_then_cancel["sample_id"] = "s_reply_then_cancel"
	reply_then_cancel["cancel_after_ms"] = 200
	var fast_invoker := func(_smp: Dictionary, _req: Dictionary) -> Dictionary:
		return {"status": AiResponse.STATUS_OK, "text": structured_text, "elapsed_ms": 100, "usage": {"known": true, "total_tokens": 30}}
	_exec_calls = 0
	_exec_ok_result = true
	var rep_late_cancel := AiEval.evaluate_runner("controlled_fixture_reply_then_cancel", [reply_then_cancel], fast_invoker, _record_exec)
	var late_cancel_row: Dictionary = (rep_late_cancel["per_sample"] as Array)[0]
	_assert_eq("LLM17_reply_then_cancel_terminal_ok", str(late_cancel_row["terminal"]), "ok")
	_assert_eq("LLM17_reply_then_cancel_count_0", int(rep_late_cancel["cancelled_count"]), 0)
	_assert_eq("LLM17_reply_then_cancel_too_late_1", int(rep_late_cancel["cancel_too_late"]), 1)
	_assert_eq("LLM17_reply_then_cancel_exec_attempts_1", int(rep_late_cancel["execution_attempts"]), 1)
	_assert_eq("LLM17_reply_then_cancel_exec_calls_1", _exec_calls, 1)
	_assert_eq("LLM17_reply_then_cancel_latency_100", int(rep_late_cancel["total_latency_ms"]), 100)

	# New: marked timeout with a valid structured body; executor must not run.
	var marked_timeout := {
		"sample_id": "s_marked_timeout",
		"task": "planning",
		"character_id": 2,
		"message": "超时但夹带合法建议",
		"context": plan_context,
		"live_world": plan_world,
		"expect": {"timeout": true},
	}
	var timeout_invoker := func(_smp: Dictionary, _req: Dictionary) -> Dictionary:
		return {"status": AiResponse.STATUS_OK, "text": structured_text, "elapsed_ms": 13000, "error_type": "timeout", "usage": {"known": true, "total_tokens": 30}}
	_exec_calls = 0
	var rep_marked := AiEval.evaluate_runner("controlled_fixture_marked_timeout", [marked_timeout], timeout_invoker, _record_exec)
	var marked_row: Dictionary = (rep_marked["per_sample"] as Array)[0]
	_assert_eq("LLM17_marked_timeout_terminal", str(marked_row["terminal"]), "timeout")
	_assert_eq("LLM17_marked_timeout_count_1", int(rep_marked["timeouts"]), 1)
	_assert_eq("LLM17_marked_timeout_latency_12000", int(rep_marked["timeout_latency_ms_sum"]), 12000)
	_assert_eq("LLM17_marked_timeout_structured_dropped_1", int(rep_marked["structured_replies_dropped"]), 1)
	_assert_eq("LLM17_marked_timeout_exec_attempts_0", int(rep_marked["execution_attempts"]), 0)
	_assert_eq("LLM17_marked_timeout_exec_calls_0", _exec_calls, 0)

	# New: no timeout marker, but the reply arrives after the deadline; it is still a counted timeout.
	var late_unmarked := marked_timeout.duplicate(true)
	late_unmarked["sample_id"] = "s_late_unmarked"
	var late_invoker := func(_smp: Dictionary, _req: Dictionary) -> Dictionary:
		return {"status": AiResponse.STATUS_OK, "text": structured_text, "elapsed_ms": 13000, "usage": {"known": true, "total_tokens": 30}}
	_exec_calls = 0
	var rep_late := AiEval.evaluate_runner("controlled_fixture_late_unmarked", [late_unmarked], late_invoker, _record_exec)
	var late_row: Dictionary = (rep_late["per_sample"] as Array)[0]
	_assert_eq("LLM17_late_unmarked_terminal", str(late_row["terminal"]), "timeout")
	_assert_eq("LLM17_late_unmarked_gateway_stale", str(late_row["gateway_status"]), AiResponse.STATUS_STALE)
	_assert_eq("LLM17_late_unmarked_count_1", int(rep_late["timeouts"]), 1)
	_assert_eq("LLM17_late_unmarked_stale_dup_0", int(rep_late["stale_or_duplicate"]), 0)
	_assert_eq("LLM17_late_unmarked_latency_12000", int(rep_late["timeout_latency_ms_sum"]), 12000)
	_assert_eq("LLM17_late_unmarked_structured_dropped_1", int(rep_late["structured_replies_dropped"]), 1)
	_assert_eq("LLM17_late_unmarked_exec_attempts_0", int(rep_late["execution_attempts"]), 0)
	_assert_eq("LLM17_late_unmarked_exec_calls_0", _exec_calls, 0)

	_finish()
