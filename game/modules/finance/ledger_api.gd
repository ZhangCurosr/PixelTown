## Godot 4.5+ · res://tests/test_policy_e2e.tscn
## Immutable committed trade ledger with idempotent request dedup and tx_id audit summaries.
## No scene, UI, clock or persistence dependencies.
extends RefCounted

const DEDUP_CAP: int = 512
const LEDGER_CAP: int = 256


static func make_default_state() -> Dictionary:
	return {
		"next_tx_num": 1,
		"committed": [],
		"dedup_ids": [],
	}


static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	out["next_tx_num"] = maxi(1, int(raw.get("next_tx_num", 1)))
	var rows: Array = []
	if raw.get("committed") is Array:
		for r_v in raw["committed"]:
			if r_v is Dictionary and str((r_v as Dictionary).get("status", "")) == "committed":
				rows.append((r_v as Dictionary).duplicate(true))
	while rows.size() > LEDGER_CAP:
		rows.pop_front()
	out["committed"] = rows
	var d_ids: Array = []
	var seen: Dictionary = {}
	if raw.get("dedup_ids") is Array:
		for did_v in raw["dedup_ids"]:
			var did: String = str(did_v)
			if not did.is_empty() and not seen.has(did):
				seen[did] = true
				d_ids.append(did)
	while d_ids.size() > DEDUP_CAP:
		d_ids.pop_front()
	out["dedup_ids"] = d_ids
	return out


static func is_duplicate(ledger: Dictionary, request_id: String) -> bool:
	if request_id.is_empty():
		return false
	var d_ids: Array = ledger.get("dedup_ids", []) if ledger.get("dedup_ids") is Array else []
	return d_ids.has(request_id)


static func find_tx_by_request_id(ledger: Dictionary, request_id: String) -> Dictionary:
	if request_id.is_empty():
		return {}
	var rows: Array = ledger.get("committed", []) if ledger.get("committed") is Array else []
	for r_v in rows:
		if r_v is Dictionary and str((r_v as Dictionary).get("request_id", "")) == request_id:
			return (r_v as Dictionary).duplicate(true)
	return {}


## Atomically settles a two-party trade and commits one immutable ledger record only on success.
static func execute_settlement(
	ledger: Dictionary,
	buyer_inv: Dictionary,
	seller_inv: Dictionary,
	req: Dictionary,
	buyer_cap: int = 0
) -> Dictionary:
	var req_id: String = str(req.get("request_id", ""))
	if not req_id.is_empty() and is_duplicate(ledger, req_id):
		var prior: Dictionary = find_tx_by_request_id(ledger, req_id)
		return {
			"ok": false,
			"duplicate": true,
			"reason": "duplicate_request",
			"tx_id": str(prior.get("tx_id", "")),
		}

	var item_id: String = str(req.get("item_id", ""))
	var qty: int = int(req.get("qty", 0))
	var unit_price: float = float(req.get("unit_price", 0.0))
	var fee: int = maxi(0, int(req.get("fee", 0)))
	if item_id.is_empty() or qty <= 0 or unit_price < 0.0:
		return {"ok": false, "reason": "invalid_trade_params"}

	var total_amount: int = int(req.get("total", int(round(float(qty) * unit_price))))
	if total_amount < 0:
		return {"ok": false, "reason": "invalid_total"}

	var buyer_gold: int = int(buyer_inv.get("gold", 0))
	if buyer_gold < (total_amount + fee):
		return {"ok": false, "reason": "insufficient_gold"}

	var unlimited_seller: bool = bool(req.get("unlimited_seller_stock", false))
	var seller_stock: int = int(seller_inv.get(item_id, 0))
	if not unlimited_seller and seller_stock < qty:
		return {"ok": false, "reason": "insufficient_stock"}

	if buyer_cap > 0 and item_id != "gold" and item_id != "blueprint":
		if int(buyer_inv.get(item_id, 0)) + qty > buyer_cap:
			return {"ok": false, "reason": "warehouse_full"}

	buyer_inv["gold"] = buyer_gold - (total_amount + fee)
	seller_inv["gold"] = int(seller_inv.get("gold", 0)) + total_amount
	if not unlimited_seller:
		seller_inv[item_id] = seller_stock - qty
	if not bool(req.get("unlimited_buyer_stock", false)):
		buyer_inv[item_id] = int(buyer_inv.get(item_id, 0)) + qty

	var entry: Dictionary = record_committed_entry(ledger, {
		"request_id": req_id,
		"sim_time": float(req.get("sim_time", 0.0)),
		"day": int(req.get("day", 1)),
		"buyer": str(req.get("buyer", "buyer")),
		"seller": str(req.get("seller", "seller")),
		"item_id": item_id,
		"qty": qty,
		"unit": str(req.get("unit", "个")),
		"unit_price": unit_price,
		"total": total_amount,
		"fee": fee,
	})
	return {"ok": true, "entry": entry}


## Appends an already-validated committed transaction row to ledger and records its request_id.
static func record_committed_entry(ledger: Dictionary, fields: Dictionary) -> Dictionary:
	var tx_num: int = maxi(1, int(ledger.get("next_tx_num", 1)))
	ledger["next_tx_num"] = tx_num + 1
	var tx_id: String = "TX-%06d" % tx_num
	var req_id: String = str(fields.get("request_id", ""))
	var entry: Dictionary = {
		"tx_id": tx_id,
		"request_id": req_id,
		"sim_time": snappedf(float(fields.get("sim_time", 0.0)), 0.001),
		"day": int(fields.get("day", 1)),
		"buyer": str(fields.get("buyer", "")),
		"seller": str(fields.get("seller", "")),
		"item_id": str(fields.get("item_id", "")),
		"qty": int(fields.get("qty", 0)),
		"unit": str(fields.get("unit", "个")),
		"unit_price": snappedf(float(fields.get("unit_price", 0.0)), 0.001),
		"total": int(fields.get("total", 0)),
		"fee": int(fields.get("fee", 0)),
		"status": "committed",
	}
	var rows: Array = ledger.get("committed", []) if ledger.get("committed") is Array else []
	rows.append(entry)
	while rows.size() > LEDGER_CAP:
		rows.pop_front()
	ledger["committed"] = rows

	if not req_id.is_empty():
		var d_ids: Array = ledger.get("dedup_ids", []) if ledger.get("dedup_ids") is Array else []
		if not d_ids.has(req_id):
			d_ids.append(req_id)
		while d_ids.size() > DEDUP_CAP:
			d_ids.pop_front()
		ledger["dedup_ids"] = d_ids
	return entry.duplicate(true)


static func find_by_tx_id(ledger: Dictionary, tx_id: String) -> Dictionary:
	var rows: Array = ledger.get("committed", []) if ledger.get("committed") is Array else []
	for r_v in rows:
		if r_v is Dictionary and str((r_v as Dictionary).get("tx_id", "")) == tx_id:
			return (r_v as Dictionary).duplicate(true)
	return {}


## Summarizes volume, quantity, fees, and audit tx_id trail from committed rows only.
static func summarize_report(ledger: Dictionary, item_filter: String = "") -> Dictionary:
	var rows: Array = ledger.get("committed", []) if ledger.get("committed") is Array else []
	var tx_count: int = 0
	var total_qty: int = 0
	var total_volume: int = 0
	var total_fees: int = 0
	var source_tx_ids: Array[String] = []
	for r_v in rows:
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v as Dictionary
		if str(r.get("status", "")) != "committed":
			continue
		if not item_filter.is_empty() and str(r.get("item_id", "")) != item_filter:
			continue
		tx_count += 1
		total_qty += int(r.get("qty", 0))
		total_volume += int(r.get("total", 0))
		total_fees += int(r.get("fee", 0))
		source_tx_ids.append(str(r.get("tx_id", "")))
	return {
		"tx_count": tx_count,
		"total_qty": total_qty,
		"total_volume": total_volume,
		"total_fees": total_fees,
		"source_tx_ids": source_tx_ids,
	}
