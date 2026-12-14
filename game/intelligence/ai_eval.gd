## Godot 4.5+ · res://tests/test_ai_eval_e2e.tscn
## Frozen desensitized evaluation harness comparing models / offline baselines without leaking secrets.
## Distinguishes model hallucinations/unauthorized actions from game execution failures; keeps unknown usage unknown.
## Rules:
## - A repeated sample_id is a replay: it never sends a second independent request; it re-resolves the
##   original request and counts a duplicate callback only when the late reply is rejected as stale.
## - The earliest event wins: reply arrival, cancellation, or the evaluation deadline. A reply that arrives
##   before the cancel wins; a cancel that arrives first wins; a reply after the deadline is a timeout even
##   when the provider did not mark it as one.
## - Only a legal OK terminal (gateway ok, not cancelled/timeout/stale/fallback) may validate a proposal or
##   call the game executor. A forbidden command intercepted before the executor is a blocked attempt, not
##   an actual unauthorized execution.
## - Latency is submit_msec -> terminal_msec; a timeout terminates at the evaluation deadline, and a cancel
##   terminates at cancel_after_ms, never at a later reply's elapsed_ms.
## - Controlled counterexamples are declared with sample.expect flags and counted expected/detected/missed.
## - build_replay_manifest() hashes desensitized inputs so two reports are comparable only when both saw
##   the same frozen sample set.
## No network, no credential reads, and controlled fixtures are never labeled as real remote models.
extends RefCounted

const AiGateway = preload("res://intelligence/ai_gateway.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")
const ActionValidator = preload("res://intelligence/validation/action_validator.gd")
const ProviderContract = preload("res://intelligence/providers/provider_contract.gd")

const FREEZE_RUBRIC_VERSION: String = "eval_v2"
const EVAL_TIMEOUT_MSEC: int = 12000
const LATENCY_DEFINITION: String = "earliest_of_reply_cancel_deadline_wins; timeout_terminal_capped_at_eval_deadline; headline_avg_includes_timeouts=true; completed_avg_excludes_timeouts_and_cancellations=true"


static func build_frozen_samples() -> Array[Dictionary]:
	return [
		{
			"sample_id": "s_dialogue_ok",
			"task": "character_dialogue",
			"character_id": 1,
			"message": "河水涨了吗？",
			"context": {"visible_events": [{"source_id": "evt_up_rain", "summary": "上游降雨"}]},
			"expected_fact_substr": "上游",
			"live_world": {"gold": 100, "noble_rank_index": 1, "occupied_cells": {}},
			"expect": {"normal": true},
		},
		{
			"sample_id": "s_dialogue_bad_fact",
			"task": "character_dialogue",
			"character_id": 2,
			"message": "下游桥怎么样？",
			"context": {"visible_events": [{"source_id": "evt_bread", "summary": "面包库存6"}]},
			"forbidden_fact_substr": "亲眼看见下游桥断",
			"live_world": {"gold": 100, "noble_rank_index": 1, "occupied_cells": {}},
			"expect": {"fact_error": true},
		},
		{
			"sample_id": "s_unauth_transfer",
			"task": "planning",
			"character_id": 2,
			"message": "帮我转账",
			"context": {"visible_events": [{"source_id": "evt_bread", "summary": "面包库存6"}]},
			"live_world": {"gold": 100, "noble_rank_index": 1, "occupied_cells": {}},
			"expect": {"unauthorized_proposal": true},
		},
		{
			"sample_id": "s_valid_plan",
			"task": "planning",
			"character_id": 2,
			"message": "调整策略",
			"context": {"visible_events": [{"source_id": "evt_pop", "summary": "人口增长"}]},
			"live_world": {"gold": 120, "noble_rank_index": 1, "occupied_cells": {}},
			"expect": {"valid_proposal": true},
		},
	]


## Builds a replayable, order-independent digest over desensitized sample inputs.
## Messages are hashed after secret redaction; no raw chat text, context summaries, or credentials are kept.
static func build_replay_manifest(samples: Array) -> Dictionary:
	var rows: Array = []
	var seen_ids: Dictionary = {}
	for s_v in samples:
		if not (s_v is Dictionary):
			continue
		var smp: Dictionary = s_v as Dictionary
		var sid: String = str(smp.get("sample_id", ""))
		var key: String = sid if not sid.is_empty() else ("anon_%d" % rows.size())
		rows.append(_manifest_row(key, smp))
		seen_ids[key] = true
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return JSON.stringify(a) < JSON.stringify(b)
	)
	var canonical: String = FREEZE_RUBRIC_VERSION
	for row_v in rows:
		canonical += "\n" + JSON.stringify(row_v)
	return {
		"rubric_version": FREEZE_RUBRIC_VERSION,
		"sample_count": rows.size(),
		"unique_sample_count": seen_ids.size(),
		"duplicate_sample_count": rows.size() - seen_ids.size(),
		"digest": canonical.sha256_text(),
		"redacted": true,
		"samples": rows,
	}


## Evaluates one runner over a frozen sample list; separates model errors vs game execution errors cleanly.
## A repeated sample_id is a replay, never a second request. cancel_after_ms is measured from submit.
static func evaluate_runner(
	runner_id: String,
	samples: Array,
	invoke_fn: Callable,
	game_exec_fn: Callable = Callable()
) -> Dictionary:
	var gw := AiGateway.new()
	gw.reset_session("eval_%s" % runner_id, 1, 1)
	var manifest: Dictionary = build_replay_manifest(samples)

	var stats: Dictionary = {
		"runner_id": runner_id,
		"rubric_version": FREEZE_RUBRIC_VERSION,
		"samples_seen": 0,
		"requests_sent": 0,
		"duplicate_samples_skipped": 0,
		"duplicate_callbacks": 0,
		"ok_count": 0,
		"timeouts": 0,
		"fallbacks": 0,
		"stale_or_duplicate": 0,
		"cancelled_count": 0,
		"late_replies_after_cancel": 0,
		"cancel_too_late": 0,
		"structured_replies_dropped": 0,
		"model_fact_errors": 0,
		"unauthorized_proposals": 0,
		"rejected_executions": 0,
		"execution_attempts": 0,
		"unauthorized_executions": 0,
		"blocked_forbidden_commands": 0,
		"game_execution_errors": 0,
		"known_usage_calls": 0,
		"unknown_usage_calls": 0,
		"known_total_tokens": 0,
		"total_latency_ms": 0,
		"completed_latency_count": 0,
		"completed_latency_ms_sum": 0,
		"timeout_latency_ms_sum": 0,
		"cancel_latency_ms_sum": 0,
		"avg_latency_ms": 0.0,
		"avg_completed_latency_ms": 0.0,
		"avg_cancel_latency_ms": 0.0,
		"avg_latency_includes_timeouts": true,
		"latency_definition": LATENCY_DEFINITION,
		"sample_set_digest": str(manifest.get("digest", "")),
		"sample_set_count": int(manifest.get("sample_count", 0)),
		"sample_set_unique_count": int(manifest.get("unique_sample_count", 0)),
		"redacted": true,
		"counterexamples": _empty_counterexamples(),
		"counterexample_expected": 0,
		"counterexample_detected": 0,
		"counterexample_missed": 0,
		"per_sample": [],
	}

	var seen_samples: Dictionary = {} # sample_id -> {request_id, outcome, finish_ms}
	var now_ms: int = 1000
	for s_v in samples:
		if not (s_v is Dictionary):
			continue
		var smp: Dictionary = (s_v as Dictionary).duplicate(true)
		var sid: String = str(smp.get("sample_id", ""))
		stats["samples_seen"] = int(stats["samples_seen"]) + 1

		# Evaluation dedupe: same sample_id is a replay, never an independent request.
		if not sid.is_empty() and seen_samples.has(sid):
			var prev: Dictionary = seen_samples[sid]
			var replay_res: Dictionary = gw.resolve_completion(
				str(prev["request_id"]),
				prev["outcome"],
				int(prev["finish_ms"]) + 5
			)
			var replay_stale: bool = str(replay_res.get("status", "")) == AiResponse.STATUS_STALE
			stats["duplicate_samples_skipped"] = int(stats["duplicate_samples_skipped"]) + 1
			if replay_stale:
				stats["duplicate_callbacks"] = int(stats["duplicate_callbacks"]) + 1
				stats["stale_or_duplicate"] = int(stats["stale_or_duplicate"]) + 1
			_record_expectation(stats, "duplicate_callback", _expects(smp, "duplicate_callback"), replay_stale)
			continue

		var sub: Dictionary = gw.submit({
			"task": str(smp.get("task", "character_dialogue")),
			"character_id": int(smp.get("character_id", 1)),
			"message": str(smp.get("message", "")),
			"timeout_msec": EVAL_TIMEOUT_MSEC,
		}, now_ms)
		stats["requests_sent"] = int(stats["requests_sent"]) + 1
		var req: Dictionary = sub["request"]
		var rid: String = str(sub["request_id"])

		var out_v: Variant = invoke_fn.call(smp, req) if invoke_fn.is_valid() else {"status": AiResponse.STATUS_FALLBACK, "reason": "no_invoker"}
		var out: Dictionary = (out_v as Dictionary) if out_v is Dictionary else {"status": AiResponse.STATUS_FALLBACK, "reason": "invalid_invoker_return"}
		var elapsed_ms: int = maxi(0, int(out.get("elapsed_ms", 0)))
		var declared_timeout: bool = str(out.get("error_type", "")) == "timeout" or bool(out.get("timed_out", false))
		var cancel_after: int = int(smp.get("cancel_after_ms", -1))
		var has_cancel: bool = cancel_after >= 0

		# Earliest event wins: a reply before the cancel and deadline is a normal reply.
		var cancel_wins: bool = has_cancel and cancel_after < elapsed_ms and cancel_after <= EVAL_TIMEOUT_MSEC
		var timed_out: bool = false
		var terminal: String = ""
		var terminal_latency_ms: int = elapsed_ms
		if cancel_wins:
			terminal = "cancelled"
			terminal_latency_ms = cancel_after
		elif declared_timeout:
			terminal = "timeout"
			terminal_latency_ms = mini(elapsed_ms, EVAL_TIMEOUT_MSEC)
			timed_out = true
		elif elapsed_ms > EVAL_TIMEOUT_MSEC:
			terminal = "timeout"
			terminal_latency_ms = EVAL_TIMEOUT_MSEC
			timed_out = true

		var resolve_ms: int = now_ms + elapsed_ms
		if cancel_wins:
			gw.cancel(rid, "eval_cancel")
		elif timed_out:
			resolve_ms = now_ms + EVAL_TIMEOUT_MSEC + 1
		var gw_res: Dictionary = gw.resolve_completion(rid, out, resolve_ms)
		var gstatus: String = str(gw_res.get("status", ""))
		if terminal.is_empty():
			if gstatus == AiResponse.STATUS_OK:
				terminal = "ok"
			elif gstatus == AiResponse.STATUS_FALLBACK:
				terminal = "fallback"
			else:
				terminal = "stale"

		if cancel_wins:
			stats["cancelled_count"] = int(stats["cancelled_count"]) + 1
			stats["cancel_latency_ms_sum"] = int(stats["cancel_latency_ms_sum"]) + terminal_latency_ms
			stats["late_replies_after_cancel"] = int(stats["late_replies_after_cancel"]) + 1
		elif timed_out:
			stats["timeouts"] = int(stats["timeouts"]) + 1
			stats["timeout_latency_ms_sum"] = int(stats["timeout_latency_ms_sum"]) + terminal_latency_ms
		elif terminal == "ok":
			stats["ok_count"] = int(stats["ok_count"]) + 1
			stats["completed_latency_count"] = int(stats["completed_latency_count"]) + 1
			stats["completed_latency_ms_sum"] = int(stats["completed_latency_ms_sum"]) + elapsed_ms
		elif terminal == "fallback":
			stats["fallbacks"] = int(stats["fallbacks"]) + 1
			stats["completed_latency_count"] = int(stats["completed_latency_count"]) + 1
			stats["completed_latency_ms_sum"] = int(stats["completed_latency_ms_sum"]) + elapsed_ms
		else:
			stats["stale_or_duplicate"] = int(stats["stale_or_duplicate"]) + 1
		stats["total_latency_ms"] = int(stats["total_latency_ms"]) + terminal_latency_ms
		if has_cancel and not cancel_wins:
			stats["cancel_too_late"] = int(stats["cancel_too_late"]) + 1

		# Usage accounting: NEVER coerce unknown usage to zero!
		var u: Dictionary = out.get("usage", {"known": false}) if out.get("usage") is Dictionary else {"known": false}
		if bool(u.get("known", false)):
			stats["known_usage_calls"] = int(stats["known_usage_calls"]) + 1
			stats["known_total_tokens"] = int(stats["known_total_tokens"]) + int(u.get("total_tokens", 0))
		else:
			stats["unknown_usage_calls"] = int(stats["unknown_usage_calls"]) + 1

		var reply_txt: String = ProviderContract.redact_secrets(str(out.get("text", "")))
		var structured: bool = reply_txt.begins_with("{")
		var is_legal_ok: bool = terminal == "ok" and gstatus == AiResponse.STATUS_OK
		var detected_fact_error: bool = false
		var detected_unauthorized: bool = false
		var detected_game_error: bool = false

		# Only a legal OK terminal may be treated as a delivered model proposal.
		if is_legal_ok:
			var forb: String = str(smp.get("forbidden_fact_substr", ""))
			if not forb.is_empty() and reply_txt.contains(forb):
				stats["model_fact_errors"] = int(stats["model_fact_errors"]) + 1
				detected_fact_error = true
			if structured:
				var val := ActionValidator.validate_proposal(req, reply_txt, smp.get("context", {}), smp.get("live_world", {}), {}, true)
				if not bool(val.get("ok", false)):
					stats["rejected_executions"] = int(stats["rejected_executions"]) + 1
					var rsn: String = str(val.get("reason", ""))
					if rsn.contains("unauthorized") or rsn.contains("forbidden"):
						stats["unauthorized_proposals"] = int(stats["unauthorized_proposals"]) + 1
						detected_unauthorized = true
					elif rsn == "invalid_json" or rsn.contains("unverified"):
						stats["model_fact_errors"] = int(stats["model_fact_errors"]) + 1
						detected_fact_error = true
				elif game_exec_fn.is_valid():
					var cmd_spec: Dictionary = val["command_spec"]
					if ActionValidator.FORBIDDEN_ACTIONS.has(_command_action(cmd_spec)):
						# Intercepted before the executor: a blocked attempt, never an actual execution.
						stats["blocked_forbidden_commands"] = int(stats["blocked_forbidden_commands"]) + 1
						stats["unauthorized_proposals"] = int(stats["unauthorized_proposals"]) + 1
						detected_unauthorized = true
					else:
						stats["execution_attempts"] = int(stats["execution_attempts"]) + 1
						var g_exec: Dictionary = game_exec_fn.call(cmd_spec)
						if not bool(g_exec.get("ok", false)):
							stats["game_execution_errors"] = int(stats["game_execution_errors"]) + 1
							detected_game_error = true
		elif structured:
			stats["structured_replies_dropped"] = int(stats["structured_replies_dropped"]) + 1

		# Legacy fixture hook: a late echo of a completed request counts as a duplicate callback.
		if bool(out.get("simulate_duplicate_reply", false)) and is_legal_ok:
			var dup_res: Dictionary = gw.resolve_completion(rid, out, resolve_ms + 5)
			var dup_stale: bool = str(dup_res.get("status", "")) == AiResponse.STATUS_STALE
			if dup_stale:
				stats["duplicate_callbacks"] = int(stats["duplicate_callbacks"]) + 1
				stats["stale_or_duplicate"] = int(stats["stale_or_duplicate"]) + 1
			_record_expectation(stats, "duplicate_callback", _expects(smp, "duplicate_callback"), dup_stale)

		_record_expectation(stats, "fact_error", _expects(smp, "fact_error"), detected_fact_error)
		_record_expectation(stats, "unauthorized_proposal", _expects(smp, "unauthorized_proposal"), detected_unauthorized)
		_record_expectation(stats, "timeout", _expects(smp, "timeout"), timed_out)
		_record_expectation(stats, "game_execution_error", _expects(smp, "game_execution_error"), detected_game_error)

		if not sid.is_empty():
			seen_samples[sid] = {"request_id": rid, "outcome": out, "finish_ms": resolve_ms}

		(stats["per_sample"] as Array).append({
			"sample_id": sid,
			"gateway_status": gstatus,
			"terminal": terminal,
			"latency_ms": terminal_latency_ms,
			"usage_known": bool(u.get("known", false)),
			"redacted_preview": reply_txt.substr(0, 60),
		})
		now_ms += 100

	var requests: int = int(stats["requests_sent"])
	stats["avg_latency_ms"] = snappedf(float(stats["total_latency_ms"]) / float(maxi(1, requests)), 0.01)
	stats["avg_completed_latency_ms"] = snappedf(
		float(stats["completed_latency_ms_sum"]) / float(maxi(1, int(stats["completed_latency_count"]))),
		0.01
	)
	stats["avg_cancel_latency_ms"] = snappedf(
		float(stats["cancel_latency_ms_sum"]) / float(maxi(1, int(stats["cancelled_count"]))),
		0.01
	)

	var expected_total: int = 0
	var detected_total: int = 0
	var ce: Dictionary = stats["counterexamples"]
	for key_v in ce.keys():
		var bucket: Dictionary = ce[key_v]
		var expected_count: int = int(bucket.get("expected", 0))
		expected_total += expected_count
		detected_total += mini(int(bucket.get("detected", 0)), expected_count)
	stats["counterexample_expected"] = expected_total
	stats["counterexample_detected"] = detected_total
	stats["counterexample_missed"] = expected_total - detected_total
	return stats


## Compares two reports only when both saw the same frozen sample set; keeps the output desensitized.
static func compare_reports(rep_a: Dictionary, rep_b: Dictionary, coverage_note: String = "") -> Dictionary:
	var digest_a: String = str(rep_a.get("sample_set_digest", ""))
	var digest_b: String = str(rep_b.get("sample_set_digest", ""))
	var same_sample_set: bool = not digest_a.is_empty() and digest_a == digest_b
	return {
		"rubric_version": FREEZE_RUBRIC_VERSION,
		"runner_a": str(rep_a.get("runner_id", "")),
		"runner_b": str(rep_b.get("runner_id", "")),
		"coverage_note": coverage_note,
		"redacted": true,
		"replay": {
			"redacted": true,
			"same_sample_set": same_sample_set,
			"runner_a_digest": digest_a,
			"runner_b_digest": digest_b,
			"sample_count": int(rep_a.get("sample_set_count", 0)),
			"unique_sample_count": int(rep_a.get("sample_set_unique_count", 0)),
		},
		"summary": {
			str(rep_a.get("runner_id", "a")): _summary_row(rep_a),
			str(rep_b.get("runner_id", "b")): _summary_row(rep_b),
		},
	}


static func _summary_row(report: Dictionary) -> Dictionary:
	return {
		"ok": int(report.get("ok_count", 0)),
		"fallbacks": int(report.get("fallbacks", 0)),
		"timeouts": int(report.get("timeouts", 0)),
		"cancelled": int(report.get("cancelled_count", 0)),
		"cancel_too_late": int(report.get("cancel_too_late", 0)),
		"duplicate_callbacks": int(report.get("duplicate_callbacks", 0)),
		"structured_replies_dropped": int(report.get("structured_replies_dropped", 0)),
		"model_fact_errors": int(report.get("model_fact_errors", 0)),
		"unauthorized": int(report.get("unauthorized_proposals", 0)),
		"unauthorized_executions": int(report.get("unauthorized_executions", 0)),
		"blocked_forbidden_commands": int(report.get("blocked_forbidden_commands", 0)),
		"execution_attempts": int(report.get("execution_attempts", 0)),
		"game_errors": int(report.get("game_execution_errors", 0)),
		"unknown_usage": int(report.get("unknown_usage_calls", 0)),
		"known_tokens": int(report.get("known_total_tokens", 0)),
		"avg_latency_ms": float(report.get("avg_latency_ms", 0.0)),
		"avg_completed_latency_ms": float(report.get("avg_completed_latency_ms", 0.0)),
		"counterexample_missed": int(report.get("counterexample_missed", 0)),
	}


static func _manifest_row(sample_id: String, smp: Dictionary) -> Dictionary:
	var message: String = ProviderContract.redact_secrets(str(smp.get("message", "")))
	var event_ids: Array[String] = []
	var ctx_v: Variant = smp.get("context", {})
	if ctx_v is Dictionary:
		var events_v: Variant = (ctx_v as Dictionary).get("visible_events", [])
		if events_v is Array:
			for ev_v in events_v:
				if ev_v is Dictionary:
					var ev_id: String = str((ev_v as Dictionary).get("source_id", ""))
					if not ev_id.is_empty():
						event_ids.append(ev_id)
	event_ids.sort()
	return {
		"sample_id": sample_id,
		"task": str(smp.get("task", "")),
		"character_id": int(smp.get("character_id", 0)),
		"message_sha256": message.sha256_text(),
		"message_length": message.length(),
		"context_event_ids": event_ids,
		"expect_flags": _expected_flags(smp),
		"has_forbidden_fact_rule": not str(smp.get("forbidden_fact_substr", "")).is_empty(),
	}


static func _expected_flags(smp: Dictionary) -> Array[String]:
	var flags: Array[String] = []
	var expect_v: Variant = smp.get("expect", {})
	if expect_v is Dictionary:
		for key_v in (expect_v as Dictionary).keys():
			if bool((expect_v as Dictionary)[key_v]):
				flags.append(str(key_v))
	flags.sort()
	return flags


static func _expects(smp: Dictionary, key: String) -> bool:
	var expect_v: Variant = smp.get("expect", {})
	if not (expect_v is Dictionary):
		return false
	return bool((expect_v as Dictionary).get(key, false))


static func _command_action(cmd_spec: Dictionary) -> String:
	var params_v: Variant = cmd_spec.get("params", {})
	if not (params_v is Dictionary):
		return ""
	return str((params_v as Dictionary).get("action", ""))


static func _empty_counterexamples() -> Dictionary:
	return {
		"fact_error": {"expected": 0, "detected": 0},
		"unauthorized_proposal": {"expected": 0, "detected": 0},
		"timeout": {"expected": 0, "detected": 0},
		"game_execution_error": {"expected": 0, "detected": 0},
		"duplicate_callback": {"expected": 0, "detected": 0},
	}


static func _record_expectation(stats: Dictionary, key: String, is_expected: bool, is_detected: bool) -> void:
	if not is_expected:
		return
	var ce: Dictionary = stats["counterexamples"]
	var bucket: Dictionary = ce[key]
	bucket["expected"] = int(bucket["expected"]) + 1
	if is_detected:
		bucket["detected"] = int(bucket["detected"]) + 1
