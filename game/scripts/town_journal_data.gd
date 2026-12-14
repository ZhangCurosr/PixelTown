## Godot 4.5+ · res://scripts/town_journal_modal.gd
## Reads live controller data for the town journal: residents, household memories, public event
## history, finance ledger trades, and controller press/memory state.
## Does not mutate Households.memories, event history, or ledger rows. Backfill only appends
## deduplicated ReflectionTask entries using "family:<rid>:<day>:<kind>:<other_rid>".
extends RefCounted

const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")
const IconsCatalog = preload("res://content/icons.gd")
const TownCatalog = preload("res://content/town.gd")


static func current_issue_no(controller: Node) -> int:
	return maxi(1, int(controller.total_days_survived))


static func season_name(controller: Node) -> String:
	var idx: int = clampi(int(controller.season_index), 0, TownCatalog.SEASONS.size() - 1)
	return str(TownCatalog.SEASONS[idx]["name"])


static func list_residents(controller: Node) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	for v in controller.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		if rid <= 0 or seen.has(rid):
			continue
		seen[rid] = true
		out.append({
			"rid": rid,
			"name": str(v.villager_name),
			"job_type": str(v.job_type),
			"in_town": v.state != v.State.ON_EXPEDITION,
			"birth_day": int(v.birth_day),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["rid"]) < int(b["rid"])
	)
	return out


static func resident_name(controller: Node, resident_id: int) -> String:
	for v in controller.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and int(v.resident_id) == resident_id:
			return str(v.villager_name)
	var names: Dictionary = controller.family_state.get("names", {}) if controller.family_state.get("names") is Dictionary else {}
	if names.has(str(resident_id)):
		return str(names[str(resident_id)])
	return "居民 #%d" % resident_id


## Backfills legacy household memories into reflection state with the agreed family event ID.
static func backfill_family_memories(controller: Node) -> Dictionary:
	var family: Dictionary = controller.family_state if controller.family_state is Dictionary else {}
	var memory_map: Dictionary = family.get("memories", {}) if family.get("memories") is Dictionary else {}
	var added: int = 0
	var skipped: int = 0
	for rk in memory_map.keys():
		var rid: int = int(rk)
		if rid <= 0:
			continue
		var entries: Variant = memory_map[rk]
		if not (entries is Array):
			continue
		var rname: String = resident_name(controller, rid)
		for item_v in entries as Array:
			if not (item_v is Dictionary):
				continue
			var item: Dictionary = item_v as Dictionary
			var day_num: int = int(item.get("day", 1))
			var kind: String = str(item.get("type", ""))
			var other_rid: int = int(item.get("other_rid", 0))
			if kind.is_empty():
				continue
			var event_id: String = ReflectionTask.family_event_id(rid, day_num, kind, other_rid)
			var summary: String = Households.format_memory_line(family, item)
			var res: Dictionary = ReflectionTask.record_experience(controller.ai_memory_state, rid, rname, {
				"event_id": event_id,
				"day": day_num,
				"witnessed": true,
				"source_type": "firsthand",
				"source_id": event_id,
				"important": true,
				"summary": summary,
			})
			if bool(res.get("ok", false)) and not bool(res.get("duplicate", false)):
				added += 1
			else:
				skipped += 1
	return {"added": added, "skipped": skipped}


## Builds the verified public facts passed to NewspaperTask for the current day.
static func build_press_facts(controller: Node, issue_no: int) -> Dictionary:
	var day_num: int = int(controller.total_days_survived)
	var metrics: Dictionary = _build_market_metrics(controller, day_num)
	return {
		"issue_no": issue_no,
		"day": day_num,
		"year": int(controller.year),
		"day_in_season": int(controller.day_in_season),
		"season_name": season_name(controller),
		"town_name": "无尽边境镇",
		"events": _build_public_events(controller),
		"market_metrics": metrics,
		"financial_report_available": false,
	}


static func _build_public_events(controller: Node) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen: Dictionary = {}
	var history_state: Dictionary = controller.history_state if controller.history_state is Dictionary else {}
	var history_entries: Variant = history_state.get("entries", [])
	if history_entries is Array:
		for h_v in history_entries as Array:
			if not (h_v is Dictionary):
				continue
			var h: Dictionary = h_v as Dictionary
			var sid: String = str(h.get("source_key", ""))
			if sid.is_empty() or seen.has(sid):
				continue
			seen[sid] = true
			out.append({
				"source_id": sid,
				"source_type": str(h.get("kind", "discovery")),
				"audience": "public",
				"day": int(h.get("day", 1)),
				"summary": str(h.get("summary", "")),
			})
	var event_state: Dictionary = controller.event_state if controller.event_state is Dictionary else {}
	var event_history: Variant = event_state.get("history", [])
	if event_history is Array:
		for h_v in event_history as Array:
			if not (h_v is Dictionary):
				continue
			var h: Dictionary = h_v as Dictionary
			var sid: String = "event:%s:%s" % [str(h.get("instance_id", "")), str(h.get("event_id", ""))]
			if seen.has(sid):
				continue
			seen[sid] = true
			var title: String = str(h.get("title", h.get("event_id", "")))
			var option_label: String = str(h.get("option_label", ""))
			var summary: String = title if option_label.is_empty() else "《%s》：%s" % [title, option_label]
			out.append({
				"source_id": sid,
				"source_type": "event",
				"audience": "public",
				"day": int(h.get("day", 1)),
				"summary": summary,
			})
	return out


static func _ledger_rows(controller: Node) -> Array:
	var ledger: Dictionary = controller.finance_ledger if controller.finance_ledger is Dictionary else {}
	var rows: Variant = ledger.get("committed", [])
	return rows if rows is Array else []


static func _build_market_metrics(controller: Node, day_num: int) -> Dictionary:
	var cur_rows: Array = []
	var prev_rows: Array = []
	for row_v in _ledger_rows(controller):
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v as Dictionary
		if str(row.get("status", "")) != "committed":
			continue
		var d: int = int(row.get("day", 0))
		if d == day_num:
			cur_rows.append(row)
		elif d == day_num - 1:
			prev_rows.append(row)

	var item_id: String = _top_traded_item(cur_rows)
	if item_id.is_empty():
		item_id = _top_traded_item(prev_rows)
	var cur_sum: Dictionary = _sum_rows(cur_rows, item_id)
	var prev_sum: Dictionary = _sum_rows(prev_rows, item_id)
	var cur_known: bool = not cur_rows.is_empty()
	var prev_known: bool = not prev_rows.is_empty()
	var item_name: String = "全部成交" if item_id.is_empty() else IconsCatalog.get_resource_name(item_id)
	var yield_label: String = "成交笔数" if item_id.is_empty() else "成交量（批）"
	var tx_ids: Array[String] = []
	for tx_v in prev_sum.get("tx_ids", []):
		tx_ids.append(str(tx_v))
	for tx_v in cur_sum.get("tx_ids", []):
		tx_ids.append(str(tx_v))
	return {
		"item_id": item_id,
		"item_name": item_name,
		"yield_label": yield_label,
		"revenue_label": "成交额",
		"prev_yield": int(prev_sum.get("qty", 0)),
		"cur_yield": int(cur_sum.get("qty", 0)),
		"prev_revenue": int(prev_sum.get("revenue", 0)),
		"cur_revenue": int(cur_sum.get("revenue", 0)),
		"prev_yield_known": prev_known,
		"cur_yield_known": cur_known,
		"prev_revenue_known": prev_known,
		"cur_revenue_known": cur_known,
		"source_tx_ids": tx_ids,
	}


static func _top_traded_item(rows: Array) -> String:
	var totals: Dictionary = {}
	for row_v in rows:
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v as Dictionary
		var item_id: String = str(row.get("item_id", ""))
		if item_id.is_empty() or item_id.contains(":"):
			continue
		totals[item_id] = int(totals.get(item_id, 0)) + int(row.get("qty", 0))
	var best: String = ""
	var best_qty: int = -1
	for item_id in totals.keys():
		if int(totals[item_id]) > best_qty:
			best_qty = int(totals[item_id])
			best = str(item_id)
	return best


static func _sum_rows(rows: Array, item_id: String) -> Dictionary:
	var qty: int = 0
	var revenue: int = 0
	var tx_ids: Array[String] = []
	for row_v in rows:
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v as Dictionary
		if not item_id.is_empty() and str(row.get("item_id", "")) != item_id:
			continue
		if item_id.is_empty():
			qty += 1
		else:
			qty += int(row.get("qty", 0))
		revenue += int(row.get("total", 0))
		tx_ids.append(str(row.get("tx_id", "")))
	return {"qty": qty, "revenue": revenue, "tx_ids": tx_ids}


## Builds a player-readable cash report strictly from committed ledger rows.
## Receivables/capex are zero by ledger scope; opening cash is unknown unless the caller adds it.
static func build_finance_report(controller: Node) -> Dictionary:
	var rows: Array = []
	var tx_ids: Array[String] = []
	for row_v in _ledger_rows(controller):
		if not (row_v is Dictionary):
			continue
		var row: Dictionary = row_v as Dictionary
		if str(row.get("status", "")) != "committed":
			continue
		rows.append(row)
		tx_ids.append(str(row.get("tx_id", "")))
	if rows.is_empty():
		return {"ok": false, "reason": "ledger_empty", "report_version": 0, "source_tx_ids": []}

	var income_cash: int = 0
	var spend_cash: int = 0
	for row_v in rows:
		var row: Dictionary = row_v as Dictionary
		if str(row.get("seller", "")) == "town":
			income_cash += int(row.get("total", 0))
		if str(row.get("buyer", "")) == "town":
			spend_cash += int(row.get("total", 0))
	var profit: int = income_cash - spend_cash
	var ledger: Dictionary = controller.finance_ledger
	var report_version: int = maxi(1, int(ledger.get("next_tx_num", 1)) - 1)
	return {
		"ok": true,
		"player_accessible": true,
		"visibility": "public",
		"report_version": report_version,
		"period_label": "截至总第 %d 天" % int(controller.total_days_survived),
		"profit": profit,
		"profit_label": "交易净结余（现金口径）",
		"income_cash": income_cash,
		"spend_cash": spend_cash,
		"receivables": 0,
		"receivables_known": true,
		"receivables_basis": "账本只记已结算现金交易，没有赊销科目",
		"equipment_spend": 0,
		"equipment_known": true,
		"equipment_basis": "账本不记录建设支出，按 0 计入",
		"opening_cash": null,
		"other_cash_flows_known": false,
		"current_gold": int(controller.resources.get("gold", 0)),
		"source_tx_ids": tx_ids,
		"basis_note": "仅统计账本中已结算的交易；建设支出、赊销和期初现金不在账本内。",
		"data_note": "当前仓库金币 %d 是余额，不是期末现金，不能与经营现金流直接相加。" % int(controller.resources.get("gold", 0)),
	}
