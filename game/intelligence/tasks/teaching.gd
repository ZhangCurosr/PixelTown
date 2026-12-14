## Godot 4.5+ · res://tests/test_ai_teaching_e2e.tscn
## Financial cashflow teaching module driven by player-accessible reports and LedgerApi tx_ids.
## Computes exact numerical answers in code, freezes report_version on open questions, and refuses
## to fabricate ending cash balances when opening cash or other cashflows are missing.
extends RefCounted


## Checks whether the player has read permission for report_snapshot.
static func can_player_read_report(report_snapshot: Dictionary) -> bool:
	if report_snapshot.is_empty():
		return false
	if str(report_snapshot.get("visibility", "public")) == "private_unreleased":
		return false
	return bool(report_snapshot.get("player_accessible", true))


## Creates a frozen lesson card preserving report_version and source_tx_ids before player prediction.
static func create_lesson(report_snapshot: Dictionary, teacher_name: String = "奥利弗") -> Dictionary:
	if not can_player_read_report(report_snapshot):
		return {"ok": false, "reason": "unauthorized_or_unreleased_report"}

	var rver: int = int(report_snapshot.get("report_version", 1))
	var profit: int = int(report_snapshot.get("profit", 0))
	var receivables: int = int(report_snapshot.get("receivables", 0))
	var capex: int = int(report_snapshot.get("equipment_spend", report_snapshot.get("capex", 0)))
	var op_cash_flow: int = profit - receivables
	var net_cash_delta: int = op_cash_flow - capex
	var cash_tight: bool = net_cash_delta < 0

	var has_opening: bool = report_snapshot.has("opening_cash") and report_snapshot.get("opening_cash") != null
	var has_other: bool = bool(report_snapshot.get("other_cash_flows_known", false))
	var ending_known: bool = has_opening and has_other
	var ending_cash: Variant = null
	var ending_note: String = "缺少期初现金或其他现金流明细，无法计算期末现金余额。"
	if ending_known:
		var other_cf: int = int(report_snapshot.get("other_cash_flows", 0))
		ending_cash = int(report_snapshot["opening_cash"]) + net_cash_delta + other_cf
		ending_note = "期末现金余额 = %d 金币。" % int(ending_cash)

	var tx_ids: Array[String] = []
	if report_snapshot.get("source_tx_ids") is Array:
		for tx_v in report_snapshot["source_tx_ids"] as Array:
			tx_ids.append(str(tx_v))

	return {
		"ok": true,
		"lesson_id": "fin_cash_v%d" % rver,
		"teacher": teacher_name,
		"stage": "predict",
		"report_version": rver,
		"frozen_inputs": {
			"profit": profit,
			"receivables": receivables,
			"capex": capex,
		},
		"source_tx_ids": tx_ids,
		"prediction_prompt": "%s问：本期盈利 %d 金币、未收回货款 %d 金币、购置设备花费 %d 金币。你预测现金是充裕还是吃紧？" % [teacher_name, profit, receivables, capex],
		"computed_answer": {
			"operating_cash_flow": op_cash_flow,
			"net_cash_delta": net_cash_delta,
			"cash_tight": cash_tight,
			"verdict": "盈利但现金流吃紧" if (profit > 0 and cash_tight) else ("现金净流入" if net_cash_delta >= 0 else "亏损且现金流出"),
			"ending_cash_known": ending_known,
			"ending_cash": ending_cash,
			"ending_cash_note": ending_note,
		},
		"player_prediction": "",
		"explanation": "",
	}


## Submits player's prediction and advances lesson to reveal + conditions/counterexamples using frozen report values.
static func submit_prediction_and_reveal(
	lesson: Dictionary,
	prediction_text: String,
	model_explain_fn: Callable = Callable()
) -> Dictionary:
	if not bool(lesson.get("ok", false)):
		return {"ok": false, "reason": "invalid_lesson"}
	var out: Dictionary = lesson.duplicate(true)
	out["player_prediction"] = prediction_text
	out["stage"] = "revealed"

	var inp: Dictionary = out["frozen_inputs"]
	var ans: Dictionary = out["computed_answer"]
	var profit: int = int(inp["profit"])
	var rec: int = int(inp["receivables"])
	var capex: int = int(inp["capex"])
	var op_cf: int = int(ans["operating_cash_flow"])
	var net_cf: int = int(ans["net_cash_delta"])

	var base_explain: String = (
		"核算过程（报表版本 v%d）：账面利润 %d 中有 %d 尚未收回（应收货款），"
		+ "经营实际回款 %d；再扣除设备投资支出 %d，现金净变动为 %+d 金币，因此虽然账面盈利仍会现金吃紧。"
		+ "%s\n【适用条件与反例】利润按权责发生制计算，未计入固定资产全额支出与赊销回款延迟；若全额现销且无大额设备支出，盈利与现金流入才会接近。"
	) % [int(out["report_version"]), profit, rec, op_cf, capex, net_cf, str(ans["ending_cash_note"])]

	if model_explain_fn.is_valid():
		var model_note: String = str(model_explain_fn.call({
			"report_version": int(out["report_version"]),
			"computed_answer": ans,
			"frozen_inputs": inp,
		})).strip_edges()
		if not model_note.is_empty():
			base_explain += "\n[补充讲解] " + model_note

	out["explanation"] = base_explain
	return out
