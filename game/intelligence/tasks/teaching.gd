## Godot 4.5+ · res://tests/test_ai_teaching_e2e.tscn
## Financial cashflow teaching module driven by player-accessible reports and LedgerApi tx_ids.
## Computes exact numerical answers in code, freezes report_version on open questions, keeps
## missing receivables/capex/opening cash explicitly unknown, and never fabricates ending balances.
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
	if not report_snapshot.has("profit") or report_snapshot.get("profit") == null:
		return {"ok": false, "reason": "profit_unknown"}

	var rver: int = int(report_snapshot.get("report_version", 1))
	var profit_label: String = str(report_snapshot.get("profit_label", "账面利润"))
	var profit: int = int(report_snapshot.get("profit", 0))
	var receivables_known: bool = bool(report_snapshot.get("receivables_known", report_snapshot.has("receivables")))
	var equipment_known: bool = bool(report_snapshot.get("equipment_known", report_snapshot.has("equipment_spend") or report_snapshot.has("capex")))
	var receivables: int = int(report_snapshot.get("receivables", 0))
	var capex: int = int(report_snapshot.get("equipment_spend", report_snapshot.get("capex", 0)))

	var op_cash_flow: Variant = null
	if receivables_known:
		op_cash_flow = profit - receivables
	var net_cash_delta: Variant = null
	if op_cash_flow != null and equipment_known:
		net_cash_delta = int(op_cash_flow) - capex
	var cash_tight: Variant = null
	if net_cash_delta != null:
		cash_tight = int(net_cash_delta) < 0

	var verdict: String = "数据不足，无法判断现金净变动"
	if net_cash_delta != null:
		if profit > 0 and bool(cash_tight):
			verdict = "盈利但现金流吃紧"
		elif int(net_cash_delta) >= 0:
			verdict = "现金净流入"
		else:
			verdict = "亏损且现金流出"

	var has_opening: bool = report_snapshot.has("opening_cash") and report_snapshot.get("opening_cash") != null
	var has_other: bool = bool(report_snapshot.get("other_cash_flows_known", false))
	var ending_known: bool = has_opening and has_other
	var ending_cash: Variant = null
	var ending_note: String = "缺少期初现金或其他现金流明细，无法计算期末现金余额。"
	if ending_known and net_cash_delta != null:
		var other_cf: int = int(report_snapshot.get("other_cash_flows", 0))
		ending_cash = int(report_snapshot["opening_cash"]) + int(net_cash_delta) + other_cf
		ending_note = "期末现金余额 = %d 金币。" % int(ending_cash)

	var tx_ids: Array[String] = []
	if report_snapshot.get("source_tx_ids") is Array:
		for tx_v in report_snapshot["source_tx_ids"] as Array:
			tx_ids.append(str(tx_v))

	var rec_text: String = ("%d 金币" % receivables) if receivables_known else "数据未知"
	var capex_text: String = ("%d 金币" % capex) if equipment_known else "数据未知"
	var prompt: String = (
		"%s问：本期%s %d 金币、未收回货款 %s、购置设备花费 %s。你预测现金是充裕还是吃紧？"
		% [teacher_name, profit_label, profit, rec_text, capex_text]
	)

	return {
		"ok": true,
		"lesson_id": "fin_cash_v%d" % rver,
		"teacher": teacher_name,
		"stage": "predict",
		"report_version": rver,
		"period_label": str(report_snapshot.get("period_label", "")),
		"basis_note": str(report_snapshot.get("basis_note", "")),
		"frozen_inputs": {
			"profit": profit,
			"profit_label": profit_label,
			"receivables": receivables,
			"capex": capex,
			"receivables_known": receivables_known,
			"equipment_known": equipment_known,
		},
		"source_tx_ids": tx_ids,
		"prediction_prompt": prompt,
		"computed_answer": {
			"operating_cash_flow": op_cash_flow,
			"net_cash_delta": net_cash_delta,
			"cash_tight": cash_tight,
			"verdict": verdict,
			"receivables_known": receivables_known,
			"equipment_known": equipment_known,
			"ending_cash_known": ending_known and net_cash_delta != null,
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
	var profit_label: String = str(inp.get("profit_label", "账面利润"))
	var profit: int = int(inp["profit"])
	var rec_known: bool = bool(inp.get("receivables_known", true))
	var capex_known: bool = bool(inp.get("equipment_known", true))
	var rec: int = int(inp.get("receivables", 0))
	var capex: int = int(inp.get("capex", 0))
	var op_cf: Variant = ans.get("operating_cash_flow")
	var net_cf: Variant = ans.get("net_cash_delta")

	var accounting_part: String = ""
	if rec_known and capex_known and op_cf != null and net_cf != null:
		var verdict_sentence: String = "因此账面盈利仍可能现金吃紧。"
		if int(net_cf) >= 0:
			verdict_sentence = "因此本期现金净流入。"
		elif profit <= 0:
			verdict_sentence = "因此本期亏损且现金流出。"
		accounting_part = (
			"核算过程（报表版本 v%d）：%s %d 中有 %d 尚未收回（应收货款），"
			+ "经营实际回款 %d；再扣除设备投资支出 %d，现金净变动为 %+d 金币，%s"
		) % [int(out["report_version"]), profit_label, profit, rec, int(op_cf), capex, int(net_cf), verdict_sentence]
	else:
		var rec_text: String = ("%d 金币" % rec) if rec_known else "数据未知"
		var capex_text: String = ("%d 金币" % capex) if capex_known else "数据未知"
		accounting_part = (
			"核算过程（报表版本 v%d）：%s %d 金币；未收货款%s；设备投资%s。"
			+ "缺少口径数据，无法计算经营现金流与现金净变动。"
		) % [int(out["report_version"]), profit_label, profit, rec_text, capex_text]

	var basis_text: String = str(out.get("basis_note", "")).strip_edges()
	var base_explain: String = (
		accounting_part
		+ (("\n【报表口径】" + basis_text) if not basis_text.is_empty() else "")
		+ "%s\n【适用条件与反例】利润按权责发生制计算，未计入固定资产全额支出与赊销回款延迟；若全额现销且无大额设备支出，盈利与现金流入才会接近。"
	) % str(ans["ending_cash_note"])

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
