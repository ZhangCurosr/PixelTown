## Godot 4.5+ · res://tests/test_policy_e2e.tscn
## Pure market quotes (with item, qty, price, expiry/version) and trade/caravan order commits.
## Delegates all balance and stock changes to InventoryApi.
extends RefCounted

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")


## Builds a price quote snapshot with item, unit quantity, rounded prices, trend, and validity metadata.
static func get_market_quote(
	item_id: String,
	item_def: Dictionary,
	mult: float,
	trend: int,
	valid_until_day: int = 999999,
	quote_version: int = 1
) -> Dictionary:
	if item_def.is_empty():
		return {
			"item_id": item_id,
			"unit_qty": 1,
			"buy_price": 10,
			"sell_price": 0,
			"mult": 1.0,
			"trend": 0,
			"valid_until_day": valid_until_day,
			"quote_version": quote_version,
			"quote_id": make_quote_id(item_id, 1, 10, 0, valid_until_day, quote_version),
		}
	var buy_p: int = maxi(4, int(round(float(item_def["base_buy"]) * mult)))
	var base_sell: int = int(item_def.get("base_sell", 0))
	var sell_p: int = maxi(2, int(round(float(base_sell) * mult))) if base_sell > 0 else 0
	var qty: int = int(item_def["unit_qty"])
	return {
		"item_id": item_id,
		"unit_qty": qty,
		"buy_price": buy_p,
		"sell_price": sell_p,
		"mult": mult,
		"trend": trend,
		"valid_until_day": valid_until_day,
		"quote_version": quote_version,
		"quote_id": make_quote_id(item_id, qty, buy_p, sell_p, valid_until_day, quote_version),
	}


## Stable identity for one displayed quote; any price, bundle or validity change makes a new id.
static func make_quote_id(item_id: String, qty: int, buy_p: int, sell_p: int, valid_until_day: int, quote_version: int) -> String:
	return "%s:v%d:d%d:q%d:b%d:s%d" % [item_id, quote_version, valid_until_day, qty, buy_p, sell_p]


## Compares a submitted UI quote with the live quote so stale prices cannot be charged.
## An empty submission never matches: callers that want live pricing must say so explicitly.
static func quote_matches(current: Dictionary, submitted: Dictionary) -> bool:
	if submitted.is_empty():
		return false
	var cur_id: String = str(current.get("quote_id", ""))
	var sub_id: String = str(submitted.get("quote_id", ""))
	if not cur_id.is_empty() and not sub_id.is_empty():
		return cur_id == sub_id
	for key in ["item_id", "unit_qty", "buy_price", "sell_price", "valid_until_day", "quote_version"]:
		if current.get(key) != submitted.get(key):
			return false
	return true


## Commits a quoted purchase after revalidating expiry/version, warehouse capacity, and gold balance.
static func buy_item(
	resources: Dictionary,
	resource_cap: int,
	market_price_mults: Dictionary,
	market_supply_shift: Dictionary,
	item_id: String,
	quote: Dictionary,
	cur_day: int = 1,
	cur_quote_version: int = 1
) -> Dictionary:
	if cur_day > int(quote.get("valid_until_day", cur_day)) or cur_quote_version != int(quote.get("quote_version", cur_quote_version)):
		return {"ok": false, "reason": "quote_expired"}
	if str(quote.get("item_id", "")) != item_id:
		return {"ok": false, "reason": "invalid_quote"}
	var buy_p: int = int(quote.get("buy_price", 0))
	var qty: int = int(quote.get("unit_qty", 0))
	if buy_p <= 0 or qty <= 0:
		return {"ok": false, "reason": "invalid_quote"}
	# The whole bundle must fit; paying for a partially received bundle is treated as a rejected trade.
	if not InventoryApi.can_deposit(resources, item_id, qty, resource_cap):
		return {
			"ok": false,
			"reason": "warehouse_full",
			"space_left": InventoryApi.space_left(resources, item_id, resource_cap),
			"need": qty,
		}
	var gold_before: int = int(resources.get("gold", 0))
	var stock_before: int = int(resources.get(item_id, 0))
	var deb: Dictionary = InventoryApi.debit(resources, {"gold": buy_p})
	if not bool(deb.get("ok", false)):
		return {"ok": false, "reason": "insufficient_gold"}
	var dep: Dictionary = InventoryApi.deposit(resources, item_id, qty, resource_cap)
	if int(dep.get("received", 0)) != qty:
		resources["gold"] = gold_before
		resources[item_id] = stock_before
		return {
			"ok": false,
			"reason": "warehouse_full",
			"space_left": InventoryApi.space_left(resources, item_id, resource_cap),
			"need": qty,
		}
	var cur_shift: float = float(market_supply_shift.get(item_id, 0.0))
	market_supply_shift[item_id] = clampf(cur_shift + 0.06, -0.25, 0.25)
	var new_m: float = clampf(float(market_price_mults.get(item_id, 1.0)) + 0.05, 0.70, 1.50)
	market_price_mults[item_id] = snappedf(new_m, 0.01)
	return {
		"ok": true,
		"item_id": item_id,
		"qty": qty,
		"overflow": 0,
		"paid_gold": buy_p,
		"new_mult": market_price_mults[item_id],
		"quote_id": str(quote.get("quote_id", "")),
	}


## Commits a quoted sale after revalidating expiry/version and item stock.
static func sell_item(
	resources: Dictionary,
	market_price_mults: Dictionary,
	market_supply_shift: Dictionary,
	item_id: String,
	quote: Dictionary,
	cur_day: int = 1,
	cur_quote_version: int = 1
) -> Dictionary:
	if cur_day > int(quote.get("valid_until_day", cur_day)) or cur_quote_version != int(quote.get("quote_version", cur_quote_version)):
		return {"ok": false, "reason": "quote_expired"}
	if str(quote.get("item_id", "")) != item_id:
		return {"ok": false, "reason": "invalid_quote"}
	var sell_p: int = int(quote.get("sell_price", 0))
	var qty: int = int(quote.get("unit_qty", 0))
	if sell_p <= 0 or qty <= 0:
		return {"ok": false, "reason": "not_sellable"}
	var deb: Dictionary = InventoryApi.debit(resources, {item_id: qty})
	if not bool(deb.get("ok", false)):
		return {"ok": false, "reason": "insufficient_stock"}
	InventoryApi.deposit(resources, "gold", sell_p, 0)
	var cur_shift: float = float(market_supply_shift.get(item_id, 0.0))
	market_supply_shift[item_id] = clampf(cur_shift - 0.06, -0.25, 0.25)
	var new_m: float = clampf(float(market_price_mults.get(item_id, 1.0)) - 0.05, 0.70, 1.50)
	market_price_mults[item_id] = snappedf(new_m, 0.01)
	return {
		"ok": true,
		"item_id": item_id,
		"qty": qty,
		"earned_gold": sell_p,
		"new_mult": market_price_mults[item_id],
	}


## Completes a caravan order once after revalidating caravan presence, completion status, and required stock.
static func complete_caravan_order(
	caravan_active: bool,
	orders: Array,
	order_id: int,
	resources: Dictionary,
	commerce_gold_fn: Callable = Callable()
) -> Dictionary:
	if not caravan_active:
		return {"ok": false, "reason": "caravan_departed"}
	for i in range(orders.size()):
		var ord: Dictionary = orders[i]
		if int(ord.get("id", -1)) != order_id:
			continue
		if bool(ord.get("completed", false)):
			return {"ok": false, "reason": "already_completed"}
		var req: Dictionary = ord.get("req", {})
		var deb: Dictionary = InventoryApi.debit(resources, req)
		if not bool(deb.get("ok", false)):
			return {"ok": false, "reason": "insufficient_stock"}
		ord["completed"] = true
		var base_gold: int = int(ord.get("reward_gold", 100))
		var r_gold: int = int(commerce_gold_fn.call(base_gold)) if commerce_gold_fn.is_valid() else base_gold
		InventoryApi.deposit(resources, "gold", r_gold, 0)
		var r_prest: int = int(ord.get("reward_prestige", 20))
		var all_done := true
		for o2 in orders:
			if not bool((o2 as Dictionary).get("completed", false)):
				all_done = false
				break
		return {
			"ok": true,
			"order_id": order_id,
			"title": str(ord.get("title", "")),
			"reward_gold": r_gold,
			"reward_prestige": r_prest,
			"all_done": all_done,
		}
	return {"ok": false, "reason": "order_not_found"}
