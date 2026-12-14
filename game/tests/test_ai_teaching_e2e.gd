# Usage: godot --headless --path game res://tests/test_ai_teaching_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-12 financial cashflow teaching (player-only report access, predict->reveal->
# conditions/counterexamples, profit 1200 / receivables 900 / equipment 2000 -> -1700 cash delta,
# refuses to fabricate missing ending cash, report_version freezes answer against later refreshes,
# and reconciles source_tx_ids with LedgerApi).
extends Node

const TeachingTask = preload("res://intelligence/tasks/teaching.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")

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
	# 1. Unauthorized unreleased report is rejected cleanly
	var priv_rep := {"player_accessible": false, "visibility": "private_unreleased", "profit": 5000}
	var rej_less := TeachingTask.create_lesson(priv_rep)
	_assert_eq("LLM12_unreleased_report_rejected", bool(rej_less["ok"]), false)

	# 2. Build real LedgerApi tx_ids and test canonical 1200 profit / 900 receivables / 2000 equipment
	var ledger := LedgerApi.make_default_state()
	var buyer := {"gold": 2500, "bread": 0}
	var seller := {"gold": 100, "bread": 500}
	LedgerApi.execute_settlement(ledger, buyer, seller, {
		"request_id": "teach_tx_1", "sim_time": 10.0, "day": 3, "buyer": "market", "seller": "bakery",
		"item_id": "bread", "qty": 100, "unit_price": 3, "fee": 0,
	})
	var rep_sum := LedgerApi.summarize_report(ledger, "bread")
	var live_report := {
		"player_accessible": true,
		"visibility": "public",
		"report_version": 3,
		"profit": 1200,
		"receivables": 900,
		"equipment_spend": 2000,
		"source_tx_ids": rep_sum["source_tx_ids"],
	}

	var lesson_v3 := TeachingTask.create_lesson(live_report, "奥利弗")
	_assert_eq("LLM12_lesson_ok", bool(lesson_v3["ok"]), true)
	_assert_eq("LLM12_initial_stage_predict", str(lesson_v3["stage"]), "predict")
	_assert_eq("LLM12_report_version_3", int(lesson_v3["report_version"]), 3)
	_assert_eq("LLM12_source_tx_traced", lesson_v3["source_tx_ids"], ["TX-000001"])
	var tx_lookup := LedgerApi.find_by_tx_id(ledger, str(lesson_v3["source_tx_ids"][0]))
	_assert_eq("LLM12_tx_matches_ledger_300", int(tx_lookup.get("total", 0)), 300)

	# Refresh live_report to v4 AFTER lesson_v3 was opened -> old question answer must NOT drift!
	live_report["report_version"] = 4
	live_report["profit"] = 9999
	live_report["receivables"] = 0
	live_report["equipment_spend"] = 0

	var revealed := TeachingTask.submit_prediction_and_reveal(lesson_v3, "猜现金充裕")
	_assert_eq("LLM12_revealed_stage", str(revealed["stage"]), "revealed")
	_assert_eq("LLM12_frozen_report_ver_still_3", int(revealed["report_version"]), 3)
	_assert_eq("LLM12_op_cash_flow_300", int(revealed["computed_answer"]["operating_cash_flow"]), 300)
	_assert_eq("LLM12_net_cash_delta_minus1700", int(revealed["computed_answer"]["net_cash_delta"]), -1700)
	_assert_eq("LLM12_cash_tight_true", bool(revealed["computed_answer"]["cash_tight"]), true)
	_assert_eq("LLM12_missing_opening_ending_cash_null", revealed["computed_answer"]["ending_cash"], null)
	_assert_eq("LLM12_ending_cash_known_false", bool(revealed["computed_answer"]["ending_cash_known"]), false)
	_assert_true("LLM12_explanation_mentions_tight_and_counterexample", str(revealed["explanation"]).contains("现金吃紧") and str(revealed["explanation"]).contains("反例"))
	_assert_true("LLM12_explanation_mentions_missing_ending_balance", str(revealed["explanation"]).contains("缺少期初现金"))

	# Opening cash + complete other cashflows -> ending balance computes cleanly
	var complete_rep := {
		"player_accessible": true, "report_version": 5,
		"profit": 1200, "receivables": 900, "equipment_spend": 2000,
		"opening_cash": 2500, "other_cash_flows_known": true, "other_cash_flows": 0,
	}
	var lesson_v5 := TeachingTask.create_lesson(complete_rep)
	_assert_eq("LLM12_known_ending_cash_800", int(lesson_v5["computed_answer"]["ending_cash"]), 800)

	# 3. Missing receivables/capex must stay unknown instead of being invented as zero.
	var partial_rep := {
		"player_accessible": true, "report_version": 6,
		"profit": 1200, "receivables_known": false, "equipment_known": false,
		"basis_note": "账本仅有已结算交易",
	}
	var lesson_partial := TeachingTask.create_lesson(partial_rep)
	_assert_eq("LLM12_partial_lesson_ok", bool(lesson_partial["ok"]), true)
	_assert_eq("LLM12_partial_op_cash_unknown", lesson_partial["computed_answer"]["operating_cash_flow"], null)
	_assert_eq("LLM12_partial_net_cash_unknown", lesson_partial["computed_answer"]["net_cash_delta"], null)
	_assert_true("LLM12_partial_verdict_unknown", str(lesson_partial["computed_answer"]["verdict"]).contains("数据不足"))
	var partial_revealed := TeachingTask.submit_prediction_and_reveal(lesson_partial, "现金吃紧")
	_assert_true("LLM12_partial_reveal_refuses_math", str(partial_revealed["explanation"]).contains("无法计算") and str(partial_revealed["explanation"]).contains("数据未知"))
	_assert_true("LLM12_partial_keeps_basis_note", str(partial_revealed["explanation"]).contains("账本仅有已结算交易"))

	# 4. A report without a profit field cannot start a lesson.
	var no_profit := {"player_accessible": true, "report_version": 7, "receivables": 900}
	var rejected := TeachingTask.create_lesson(no_profit)
	_assert_eq("LLM12_missing_profit_rejected", bool(rejected["ok"]), false)
	_assert_eq("LLM12_missing_profit_reason", str(rejected["reason"]), "profit_unknown")

	if _failures.is_empty():
		print("ALL_AI_TEACHING_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
