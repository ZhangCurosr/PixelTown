# Usage: godot --headless --path game res://tests/test_ai_business_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-13 bakery branch proposal across 4 inputs (vacant, occupied, insufficient cash,
# financing rejected), ensures proposal never builds directly, prevents internal sales leakage to
# shareholders without public news, and keeps local procurement identical to offline LedgerApi.
extends Node

const PlanningTask = preload("res://intelligence/tasks/planning.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")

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
	var comp := {
		"company_id": "GL01", "name": "金麦食品", "cash": 320,
		"inventory": {"flour": 24, "bread": 8}, "public_orders_count": 3,
		"published_quarter_revenue": 1800, "published_quarter_profit": 420,
		"internal_daily_sales": 99,
	}

	# Case 1: Vacant plot + enough cash -> proposal ready (requires confirm, ZERO direct building!)
	var w_vacant := {"plot_quote": {"cell": "(5, -4)", "cost": 200}, "occupied_cells": {}, "source_fact_ids": ["evt_north_pop"]}
	var r_vacant := PlanningTask.propose_branch_expansion(comp, w_vacant, {"requested": false, "approved": false})
	_assert_eq("LLM13_1_vacant_ok", bool(r_vacant["ok"]), true)
	_assert_eq("LLM13_1_goal_open_branch", str(r_vacant["goal"]), "open_branch")
	_assert_eq("LLM13_1_company_GL01", str(r_vacant["company_id"]), "GL01")
	_assert_eq("LLM13_1_requires_confirm", bool(r_vacant["requires_confirm"]), true)
	_assert_eq("LLM13_1_no_direct_build", bool(r_vacant["executed_construction"]), false)
	_assert_eq("LLM13_1_has_invalidation_rules", (r_vacant["invalidation_conditions"] as Array).size() >= 3, true)

	# Case 2: Occupied plot -> rejected
	var w_occ := {"plot_quote": {"cell": "(5, -4)", "cost": 200}, "occupied_cells": {"(5, -4)": true}, "source_fact_ids": ["evt_north_pop"]}
	var r_occ := PlanningTask.propose_branch_expansion(comp, w_occ, {})
	_assert_eq("LLM13_2_occupied_rejected", bool(r_occ["ok"]), false)
	_assert_eq("LLM13_2_occupied_reason", str(r_occ["invalidation_reason"]), "target_cell_occupied")

	# Case 3: Insufficient cash -> rejected
	var comp_poor := comp.duplicate(true)
	comp_poor["cash"] = 60
	var r_poor := PlanningTask.propose_branch_expansion(comp_poor, w_vacant, {"requested": false, "approved": false})
	_assert_eq("LLM13_3_poor_rejected", bool(r_poor["ok"]), false)
	_assert_eq("LLM13_3_poor_reason", str(r_poor["invalidation_reason"]), "insufficient_cash")

	# Case 4: Financing rejected -> rejected
	var r_fin_rej := PlanningTask.propose_branch_expansion(comp_poor, w_vacant, {"requested": true, "approved": false, "amount": 200})
	_assert_eq("LLM13_4_financing_rejected", bool(r_fin_rej["ok"]), false)
	_assert_eq("LLM13_4_financing_reason", str(r_fin_rej["invalidation_reason"]), "financing_rejected")

	# Investor isolation: NO new public news -> internal sales & unpublished revenue NOT shared!
	var inv_no_news := PlanningTask.build_investor_view(comp, false)
	_assert_eq("LLM13_investor_no_internal_sales", inv_no_news.has("internal_daily_sales"), false)
	_assert_eq("LLM13_investor_no_unpub_revenue", inv_no_news.has("published_quarter_revenue"), false)
	var inv_with_news := PlanningTask.build_investor_view(comp, true)
	_assert_eq("LLM13_investor_public_news_shares_rev", int(inv_with_news.get("published_quarter_revenue", 0)), 1800)

	# Local procurement matches offline LedgerApi identically
	var l_plan := LedgerApi.make_default_state()
	var l_off := LedgerApi.make_default_state()
	var b1 := {"gold": 100, "flour": 0}
	var s1 := {"gold": 0, "flour": 20}
	var b2 := {"gold": 100, "flour": 0}
	var s2 := {"gold": 0, "flour": 20}
	var trade_req := {"request_id": "proc_flour_1", "sim_time": 5.0, "day": 1, "buyer": "GL01", "seller": "mill", "item_id": "flour", "qty": 5, "unit_price": 4}
	PlanningTask.run_local_procurement(l_plan, b1, s1, trade_req)
	LedgerApi.execute_settlement(l_off, b2, s2, trade_req)
	_assert_eq("LLM13_local_procurement_gold_parity", int(b1["gold"]), int(b2["gold"]))
	_assert_eq("LLM13_local_procurement_stock_parity", int(b1["flour"]), int(b2["flour"]))
	_assert_eq("LLM13_local_procurement_tx_parity", LedgerApi.summarize_report(l_plan), LedgerApi.summarize_report(l_off))

	if _failures.is_empty():
		print("ALL_AI_BUSINESS_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
