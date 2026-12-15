## Godot 4.5+ · res://tests/test_ai_business_e2e.tscn
## Long-horizon enterprise & investor advisor starting with bakery branch expansion (GL01).
## Enforces public-only investor views, ActionValidator confirmation gates (never builds directly),
## invalidation conditions, and delegates routine procurement/matching locally to LedgerApi.
extends RefCounted

const EconomyContext = preload("res://intelligence/context/economy_context.gd")
const ActionValidator = preload("res://intelligence/validation/action_validator.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")


## Filters enterprise state for shareholders so private internal sales never leak without public news.
static func build_investor_view(company_state: Dictionary, has_new_public_news: bool) -> Dictionary:
	var raw_pub := {
		"company_id": str(company_state.get("company_id", "GL01")),
		"name": str(company_state.get("name", "金麦食品")),
		"sector": str(company_state.get("sector", "food")),
		"public_orders_count": int(company_state.get("public_orders_count", 0)),
	}
	if has_new_public_news:
		raw_pub["published_quarter_revenue"] = int(company_state.get("published_quarter_revenue", 0))
		raw_pub["published_quarter_profit"] = int(company_state.get("published_quarter_profit", 0))
		raw_pub["inventory_summary"] = (company_state.get("inventory", {}) as Dictionary).duplicate(true)
	return EconomyContext.build_company_context(raw_pub)


## Evaluates bakery branch expansion across cell vacancy, cash balance, financing approval, and ActionValidator.
static func propose_branch_expansion(
	company_state: Dictionary,
	world_state: Dictionary,
	financing_state: Dictionary,
	model_reason_fn: Callable = Callable()
) -> Dictionary:
	var comp_id: String = str(company_state.get("company_id", "GL01"))
	var cash: int = int(company_state.get("cash", 0))
	var plot_quote: Dictionary = world_state.get("plot_quote", {}) if world_state.get("plot_quote") is Dictionary else {}
	var plot_cost: int = int(plot_quote.get("cost", 200))
	var cell_key: String = str(plot_quote.get("cell", "(5, -4)"))
	var occupied: Dictionary = world_state.get("occupied_cells", {}) if world_state.get("occupied_cells") is Dictionary else {}
	var fin_needed: int = maxi(0, plot_cost - cash)
	var fin_approved: bool = bool(financing_state.get("approved", false))
	var fin_amount: int = int(financing_state.get("amount", 0)) if fin_approved else 0

	var fact_ids: Array[String] = []
	for fid in world_state.get("source_fact_ids", []):
		fact_ids.append(str(fid))

	var invalidations: Array[String] = [
		"target_cell_occupied:%s" % cell_key,
		"cash_plus_financing_below:%d" % plot_cost,
		"financing_revoked",
	]

	if occupied.has(cell_key):
		return {
			"ok": false,
			"company_id": comp_id,
			"goal": "open_branch",
			"reason": "目标地块 %s 已被占用，建议失效" % cell_key,
			"invalidation_reason": "target_cell_occupied",
			"invalidation_conditions": invalidations,
			"fact_ids": fact_ids,
			"executed_construction": false,
			"proposal": {},
		}

	if fin_needed > 0 and bool(financing_state.get("requested", false)) and not fin_approved:
		return {
			"ok": false,
			"company_id": comp_id,
			"goal": "open_branch",
			"reason": "融资申请遭拒，现有现金 %d 不足支付地价 %d" % [cash, plot_cost],
			"invalidation_reason": "financing_rejected",
			"invalidation_conditions": invalidations,
			"fact_ids": fact_ids,
			"executed_construction": false,
			"proposal": {},
		}

	if (cash + fin_amount) < plot_cost:
		return {
			"ok": false,
			"company_id": comp_id,
			"goal": "open_branch",
			"reason": "现金与授信合计 %d 低于地块报价 %d" % [cash + fin_amount, plot_cost],
			"invalidation_reason": "insufficient_cash",
			"invalidation_conditions": invalidations,
			"fact_ids": fact_ids,
			"executed_construction": false,
			"proposal": {},
		}

	var reason_txt: String = "北区需求增长，建议%s在%s开设面包分店" % [comp_id, cell_key]
	if model_reason_fn.is_valid():
		var mtxt := str(model_reason_fn.call({"company_id": comp_id, "cell": cell_key, "cost": plot_cost})).strip_edges()
		if not mtxt.is_empty():
			reason_txt = mtxt

	var prop_payload := JSON.stringify({
		"action": "open_branch",
		"company_id": comp_id,
		"business": "bakery",
		"cell": cell_key,
		"gold_cost": plot_cost,
		"source_ids": fact_ids,
		"reason": reason_txt,
	})
	var visible_events: Array[Dictionary] = []
	for fid_s in fact_ids:
		visible_events.append({"source_id": fid_s})

	var val := ActionValidator.validate_proposal(
		{"request_id": "plan_%s" % comp_id, "task": "planning", "character_id": 2},
		prop_payload,
		{"visible_events": visible_events},
		{"gold": cash + fin_amount, "occupied_cells": occupied},
		{},
		false
	)
	if not bool(val.get("ok", false)):
		return {
			"ok": false,
			"company_id": comp_id,
			"goal": "open_branch",
			"reason": str(val.get("reason", "validation_failed")),
			"invalidation_reason": str(val.get("reason", "")),
			"invalidation_conditions": invalidations,
			"fact_ids": fact_ids,
			"executed_construction": false,
			"proposal": {},
		}

	return {
		"ok": true,
		"company_id": comp_id,
		"goal": "open_branch",
		"requires_confirm": true,
		"executed_construction": false,
		"reason": reason_txt,
		"fact_ids": fact_ids,
		"invalidation_conditions": invalidations,
		"proposal": val["candidates"][0],
	}


## Executes routine ingredient procurement locally through LedgerApi (never waits on LLM).
static func run_local_procurement(ledger: Dictionary, buyer_inv: Dictionary, seller_inv: Dictionary, req: Dictionary) -> Dictionary:
	return LedgerApi.execute_settlement(ledger, buyer_inv, seller_inv, req)
