## Godot 4.5+ · res://tests/test_policy_e2e.tscn
## Immutable committed trade ledger with idempotent request dedup and tx_id audit summaries.
## Also forwards town economy rules: economy_default/economy_restore/household_budget return data dicts;
## economy_restore_checked/economy_step return result envelopes.
## No scene, UI, clock or persistence dependencies.
extends RefCounted

const TownEconomy = preload("res://modules/finance/town_economy.gd")
const BUSINESS_CAPITAL: int = TownEconomy.BUSINESS_CAPITAL
const DAILY_WAGE: int = TownEconomy.DAILY_WAGE
const MEAL_PRICE: int = TownEconomy.MEAL_PRICE
const DEDUP_CAP: int = 512
const LEDGER_CAP: int = 256
## One row may not move more than this amount; qty * unit_price must stay exact in int64.
const MAX_ENTRY_AMOUNT: int = 9_000_000_000_000_000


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


## A request_id stays deduplicated while it is in the newest DEDUP_CAP ids or in the newest LEDGER_CAP rows.
## Once both retention windows drop it, the id may be reused; UI request ids also include the next tx number.
static func is_duplicate(ledger: Dictionary, request_id: String) -> bool:
	if request_id.is_empty():
		return false
	var d_ids: Array = ledger.get("dedup_ids", []) if ledger.get("dedup_ids") is Array else []
	if d_ids.has(request_id):
		return true
	return not find_tx_by_request_id(ledger, request_id).is_empty()


static func find_tx_by_request_id(ledger: Dictionary, request_id: String) -> Dictionary:
	if request_id.is_empty():
		return {}
	var rows: Array = ledger.get("committed", []) if ledger.get("committed") is Array else []
	for r_v in rows:
		if r_v is Dictionary and str((r_v as Dictionary).get("request_id", "")) == request_id:
			return (r_v as Dictionary).duplicate(true)
	return {}


## Canonicalizes one prospective ledger row and rejects malformed values before any balance moves.
## execute_settlement and record_committed_entry share this check so both accept the same rows.
## Returns {"ok": true, "fields": {...}} or {"ok": false, "reason": ...}.
static func validate_committed_fields(fields: Dictionary) -> Dictionary:
	var item_v: Variant = fields.get("item_id", "")
	if not (item_v is String) or str(item_v).is_empty():
		return {"ok": false, "reason": "invalid_trade_params"}
	var request_v: Variant = fields.get("request_id", "")
	if not (request_v is String):
		return {"ok": false, "reason": "invalid_request_id"}
	var qty_v: Variant = fields.get("qty", null)
	if not _is_integer_number(qty_v):
		return {"ok": false, "reason": "invalid_trade_params"}
	var qty: int = int(qty_v)
	if qty <= 0 or qty > MAX_ENTRY_AMOUNT:
		return {"ok": false, "reason": "invalid_trade_params"}
	var price_v: Variant = fields.get("unit_price", null)
	if not _is_finite_number(price_v):
		return {"ok": false, "reason": "invalid_unit_price"}
	var unit_price: float = float(price_v)
	if unit_price < 0.0:
		return {"ok": false, "reason": "invalid_unit_price"}
	# Reject before int conversion: NaN/Inf and products beyond the exact-float range would wrap.
	if float(qty) * unit_price > float(MAX_ENTRY_AMOUNT):
		return {"ok": false, "reason": "amount_overflow"}
	var total: int = int(round(float(qty) * unit_price))
	if fields.has("total"):
		var total_v: Variant = fields["total"]
		if not _is_integer_number(total_v):
			return {"ok": false, "reason": "invalid_total"}
		if int(total_v) != total:
			return {"ok": false, "reason": "total_mismatch", "expected_total": total}
	var fee: int = 0
	if fields.has("fee"):
		var fee_v: Variant = fields["fee"]
		if not _is_integer_number(fee_v):
			return {"ok": false, "reason": "invalid_fee"}
		fee = int(fee_v)
		if fee < 0 or fee > MAX_ENTRY_AMOUNT:
			return {"ok": false, "reason": "invalid_fee"}
	var fee_recipient: String = ""
	if fee > 0:
		var recipient_v: Variant = fields.get("fee_recipient", "market")
		if not (recipient_v is String):
			return {"ok": false, "reason": "invalid_fee_recipient"}
		fee_recipient = str(recipient_v)
		if fee_recipient != "market" and fee_recipient != "seller":
			return {"ok": false, "reason": "invalid_fee_recipient"}
	return {
		"ok": true,
		"fields": {
			"request_id": str(request_v),
			"sim_time": float(fields.get("sim_time", 0.0)),
			"day": int(fields.get("day", 1)),
			"buyer": str(fields.get("buyer", "")),
			"seller": str(fields.get("seller", "")),
			"item_id": str(item_v),
			"qty": qty,
			"unit": str(fields.get("unit", "个")),
			"unit_price": unit_price,
			"total": total,
			"fee": fee,
			"fee_recipient": fee_recipient,
			"quote_id": str(fields.get("quote_id", "")),
		},
	}


static func _is_finite_number(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	return typeof(value) == TYPE_FLOAT and is_finite(float(value))


## Whole floats are accepted because JSON saves reload every number as float; stored rows stay int.
static func _is_integer_number(value: Variant) -> bool:
	if not _is_finite_number(value):
		return false
	if typeof(value) == TYPE_INT:
		return true
	var number: float = float(value)
	return number == floor(number) and absf(number) <= float(MAX_ENTRY_AMOUNT)


## Atomically settles a two-party trade and commits one immutable ledger record only on success.
## Every check runs before the first balance change; the append step cannot reject the row.
static func execute_settlement(
	ledger: Dictionary,
	buyer_inv: Dictionary,
	seller_inv: Dictionary,
	req: Dictionary,
	buyer_cap: int = 0
) -> Dictionary:
	var req_id_v: Variant = req.get("request_id", "")
	if not (req_id_v is String):
		return {"ok": false, "reason": "invalid_request_id"}
	var req_id: String = str(req_id_v)
	if not req_id.is_empty() and is_duplicate(ledger, req_id):
		var prior: Dictionary = find_tx_by_request_id(ledger, req_id)
		return {
			"ok": false,
			"duplicate": true,
			"reason": "duplicate_request",
			"tx_id": str(prior.get("tx_id", "")),
		}
	if is_same(buyer_inv, seller_inv):
		return {"ok": false, "reason": "self_trade"}

	var checked: Dictionary = validate_committed_fields(req)
	if not bool(checked.get("ok", false)):
		return checked
	var fields: Dictionary = checked["fields"]
	var item_id: String = str(fields["item_id"])
	var qty: int = int(fields["qty"])
	var total_amount: int = int(fields["total"])
	var fee: int = int(fields["fee"])
	var fee_recipient: String = str(fields["fee_recipient"])

	var buyer_gold: int = int(buyer_inv.get("gold", 0))
	if buyer_gold < total_amount + fee:
		return {"ok": false, "reason": "insufficient_gold"}

	var unlimited_seller: bool = bool(req.get("unlimited_seller_stock", false))
	var seller_stock: int = int(seller_inv.get(item_id, 0))
	if not unlimited_seller and seller_stock < qty:
		return {"ok": false, "reason": "insufficient_stock"}

	if buyer_cap > 0 and item_id != "gold" and item_id != "blueprint":
		if qty > buyer_cap - int(buyer_inv.get(item_id, 0)):
			return {"ok": false, "reason": "warehouse_full"}

	var seller_gold: int = int(seller_inv.get("gold", 0))
	var seller_credit: int = total_amount + (fee if fee_recipient == "seller" else 0)
	if seller_gold > MAX_ENTRY_AMOUNT - seller_credit:
		return {"ok": false, "reason": "balance_overflow"}

	buyer_inv["gold"] = buyer_gold - total_amount - fee
	seller_inv["gold"] = seller_gold + seller_credit
	if not unlimited_seller:
		seller_inv[item_id] = seller_stock - qty
	if not bool(req.get("unlimited_buyer_stock", false)):
		buyer_inv[item_id] = int(buyer_inv.get(item_id, 0)) + qty

	var entry: Dictionary = _append_entry(ledger, fields)
	return {"ok": true, "entry": entry}


## Appends one validated row and records its request_id.
## Returns {} without mutating the ledger when a field is malformed, a total contradicts qty*price,
## or a fee recipient is unknown. Replaying a known request_id returns the prior row unchanged.
static func record_committed_entry(ledger: Dictionary, fields: Dictionary) -> Dictionary:
	var req_id_v: Variant = fields.get("request_id", "")
	if not (req_id_v is String):
		return {}
	var req_id: String = str(req_id_v)
	if not req_id.is_empty() and is_duplicate(ledger, req_id):
		return find_tx_by_request_id(ledger, req_id)
	var checked: Dictionary = validate_committed_fields(fields)
	if not bool(checked.get("ok", false)):
		return {}
	return _append_entry(ledger, checked["fields"])


## Appends canonical fields; callers must reject duplicates and validate the row first.
static func _append_entry(ledger: Dictionary, fields: Dictionary) -> Dictionary:
	var tx_num: int = maxi(1, int(ledger.get("next_tx_num", 1)))
	ledger["next_tx_num"] = tx_num + 1
	var tx_id: String = "TX-%06d" % tx_num
	var entry: Dictionary = {
		"tx_id": tx_id,
		"request_id": str(fields["request_id"]),
		"sim_time": snappedf(float(fields["sim_time"]), 0.001),
		"day": int(fields["day"]),
		"buyer": str(fields["buyer"]),
		"seller": str(fields["seller"]),
		"item_id": str(fields["item_id"]),
		"qty": int(fields["qty"]),
		"unit": str(fields["unit"]),
		"unit_price": snappedf(float(fields["unit_price"]), 0.001),
		"total": int(fields["total"]),
		"fee": int(fields["fee"]),
		"fee_recipient": str(fields["fee_recipient"]),
		"quote_id": str(fields["quote_id"]),
		"status": "committed",
	}
	var rows: Array = ledger.get("committed", []) if ledger.get("committed") is Array else []
	rows.append(entry)
	while rows.size() > LEDGER_CAP:
		rows.pop_front()
	ledger["committed"] = rows

	var req_id: String = str(fields["request_id"])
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
	var fees_by_recipient: Dictionary = {}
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
		var row_fee: int = int(r.get("fee", 0))
		total_fees += row_fee
		if row_fee > 0:
			var recipient: String = str(r.get("fee_recipient", "market"))
			fees_by_recipient[recipient] = int(fees_by_recipient.get(recipient, 0)) + row_fee
		source_tx_ids.append(str(r.get("tx_id", "")))
	return {
		"tx_count": tx_count,
		"total_qty": total_qty,
		"total_volume": total_volume,
		"total_fees": total_fees,
		"fees_by_recipient": fees_by_recipient,
		"source_tx_ids": source_tx_ids,
	}


## Returns the fixed bare town economy state dict {last_day, firms, wallets, events, next_id}.
static func economy_default() -> Dictionary:
	return TownEconomy.economy_default()


## Validates saved town economy state and returns a bare canonical state dict from economy_restore_checked.
## Never-active empty ledgers keep last_day 0; active states pin last_day to day to block repeated day settlement.
static func economy_restore(raw: Variant, day: int) -> Dictionary:
	return TownEconomy.economy_restore(raw, day)


## Validates saved town economy state and returns {ok, reason, state} with a short Chinese reason on failure.
## Malformed records are dropped while other valid records survive; old firms/wallets without funded/reserve stay valid.
static func economy_restore_checked(raw: Variant, day: int) -> Dictionary:
	return TownEconomy.economy_restore_checked(raw, day)


## Returns {reserve, house_reserve, house_balance, available} for rid from the shared same-house calculation.
static func household_budget(state: Dictionary, snapshot: Dictionary, rid: int) -> Dictionary:
	return TownEconomy.household_budget(state, snapshot, rid)


## Applies one town economy command (open, refill, close, reserve or day) and returns the unified result envelope.
static func economy_step(previous: Dictionary, snapshot: Dictionary, command: Dictionary) -> Dictionary:
	return TownEconomy.economy_step(previous, snapshot, command)
