# Usage: godot --headless --path game res://tests/test_market_ledger_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies ARCH-21/28 trade fixes: one displayed quote per commit, whole-bundle capacity,
# ledger-computed totals, explicit fee destination, request-id replay protection and UI entry paths.
# Does not: Touch player saves; run it through tools/run_scenes.py so user:// stays isolated.
extends Node

var _failures: Array[String] = []

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")
const EconomyApi = preload("res://modules/economy/economy_api.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")
const MarketOps = preload("res://scripts/controller/market.gd")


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
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	if SfxManager != null:
		SfxManager.set_muted(true)
		SfxManager.stop_all()
	call_deferred("_run_all")


func _make_ctrl(packed: PackedScene, save_dict: Dictionary = {}) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		GameData.cached_save_data = JSON.parse_string(JSON.stringify(save_dict)) as Dictionary
		GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	return ctrl


func _find_button_by_text(root: Node, label_text: String) -> Button:
	for ch in root.get_children():
		if ch is Button and (ch as Button).text == label_text:
			return ch as Button
		var found: Button = _find_button_by_text(ch, label_text)
		if found != null:
			return found
	return null


## Sends one malformed row through both public entry points and proves neither moves balances or rows.
func _assert_both_entrypoints_reject(label: String, req: Dictionary, expected_reason: String) -> void:
	var ledger: Dictionary = LedgerApi.make_default_state()
	var buyer: Dictionary = {"gold": 1000, "bread": 0}
	var seller: Dictionary = {"gold": 0, "bread": 1000}
	var tx: Dictionary = LedgerApi.execute_settlement(ledger, buyer, seller, req.duplicate(true))
	_assert_eq("%s_execute_rejected" % label, bool(tx.get("ok", false)), false)
	_assert_eq("%s_reason" % label, str(tx.get("reason", "")), expected_reason)
	_assert_eq("%s_buyer_gold_intact" % label, int(buyer["gold"]), 1000)
	_assert_eq("%s_buyer_stock_intact" % label, int(buyer["bread"]), 0)
	_assert_eq("%s_seller_gold_intact" % label, int(seller["gold"]), 0)
	_assert_eq("%s_seller_stock_intact" % label, int(seller["bread"]), 1000)
	_assert_eq("%s_execute_rows_0" % label, (ledger["committed"] as Array).size(), 0)
	_assert_eq("%s_execute_next_tx_1" % label, int(ledger["next_tx_num"]), 1)
	var direct_ledger: Dictionary = LedgerApi.make_default_state()
	var direct: Dictionary = LedgerApi.record_committed_entry(direct_ledger, req.duplicate(true))
	_assert_eq("%s_record_rejected" % label, direct.is_empty(), true)
	_assert_eq("%s_record_rows_0" % label, (direct_ledger["committed"] as Array).size(), 0)
	_assert_eq("%s_record_next_tx_1" % label, int(direct_ledger["next_tx_num"]), 1)


func _run_ledger_rule_tests() -> void:
	# 1. Contradictory external total is rejected before either side or the ledger changes.
	var ledger: Dictionary = LedgerApi.make_default_state()
	var buyer: Dictionary = {"gold": 10, "bread": 0}
	var seller: Dictionary = {"gold": 0, "bread": 5}
	var bad: Dictionary = LedgerApi.execute_settlement(ledger, buyer, seller, {
		"request_id": "bad_total_1",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"total": 0,
	})
	_assert_eq("ARCH28_bad_total_rejected", bool(bad.get("ok", false)), false)
	_assert_eq("ARCH28_bad_total_reason", str(bad.get("reason", "")), "total_mismatch")
	_assert_eq("ARCH28_bad_total_expected_6", int(bad.get("expected_total", -1)), 6)
	_assert_eq("ARCH28_bad_total_buyer_gold_intact", int(buyer["gold"]), 10)
	_assert_eq("ARCH28_bad_total_buyer_bread_intact", int(buyer["bread"]), 0)
	_assert_eq("ARCH28_bad_total_seller_bread_intact", int(seller["bread"]), 5)
	_assert_eq("ARCH28_bad_total_rows_0", (ledger["committed"] as Array).size(), 0)
	_assert_eq("ARCH28_bad_total_next_tx_1", int(ledger["next_tx_num"]), 1)

	# 2. Normal settlement computes 6 from qty*price, moves goods, and writes one tx.
	var ok_tx: Dictionary = LedgerApi.execute_settlement(ledger, buyer, seller, {
		"request_id": "bread_ok_1",
		"sim_time": 12.5,
		"day": 2,
		"buyer": "resident_1",
		"seller": "bakery",
		"item_id": "bread",
		"qty": 2,
		"unit": "个",
		"unit_price": 3,
	})
	_assert_eq("ARCH28_ok_true", bool(ok_tx.get("ok", false)), true)
	_assert_eq("ARCH28_ok_buyer_gold_4", int(buyer["gold"]), 4)
	_assert_eq("ARCH28_ok_buyer_bread_2", int(buyer["bread"]), 2)
	_assert_eq("ARCH28_ok_seller_gold_6", int(seller["gold"]), 6)
	_assert_eq("ARCH28_ok_seller_bread_3", int(seller["bread"]), 3)
	_assert_eq("ARCH28_ok_total_6", int((ok_tx["entry"] as Dictionary)["total"]), 6)
	_assert_eq("ARCH28_ok_tx_id", str((ok_tx["entry"] as Dictionary)["tx_id"]), "TX-000001")

	# 3. Replaying the same request id changes nothing.
	var dup: Dictionary = LedgerApi.execute_settlement(ledger, buyer, seller, {
		"request_id": "bread_ok_1",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
	})
	_assert_eq("ARCH28_replay_rejected", bool(dup.get("ok", false)), false)
	_assert_eq("ARCH28_replay_duplicate", bool(dup.get("duplicate", false)), true)
	_assert_eq("ARCH28_replay_gold_unchanged", int(buyer["gold"]), 4)
	_assert_eq("ARCH28_replay_rows_1", (ledger["committed"] as Array).size(), 1)

	# 4. Capacity is checked on the buyer side; exact fit passes, one slot short rejects.
	var cap_ledger: Dictionary = LedgerApi.make_default_state()
	var cap_buyer: Dictionary = {"gold": 100, "bread": 1}
	var cap_seller: Dictionary = {"gold": 0, "bread": 10}
	var full: Dictionary = LedgerApi.execute_settlement(cap_ledger, cap_buyer, cap_seller, {
		"request_id": "cap_reject",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
	}, 2)
	_assert_eq("ARCH28_cap_one_short_rejected", bool(full.get("ok", false)), false)
	_assert_eq("ARCH28_cap_one_short_reason", str(full.get("reason", "")), "warehouse_full")
	_assert_eq("ARCH28_cap_one_short_gold_intact", int(cap_buyer["gold"]), 100)
	_assert_eq("ARCH28_cap_one_short_bread_intact", int(cap_buyer["bread"]), 1)
	_assert_eq("ARCH28_cap_one_short_rows_0", (cap_ledger["committed"] as Array).size(), 0)
	var fit: Dictionary = LedgerApi.execute_settlement(cap_ledger, cap_buyer, cap_seller, {
		"request_id": "cap_exact",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
	}, 3)
	_assert_eq("ARCH28_cap_exact_fit_ok", bool(fit.get("ok", false)), true)
	_assert_eq("ARCH28_cap_exact_fit_bread_3", int(cap_buyer["bread"]), 3)

	# 5. The low-level writer also refuses a contradictory total and leaves the next tx number alone.
	var direct: Dictionary = LedgerApi.record_committed_entry(cap_ledger, {
		"request_id": "direct_bad_total",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"total": 0,
	})
	_assert_eq("ARCH28_record_bad_total_empty", direct.is_empty(), true)
	_assert_eq("ARCH28_record_bad_total_rows_1", (cap_ledger["committed"] as Array).size(), 1)

	# 6. Fee destination is explicit: default market sink vs seller credit.
	var sink_ledger: Dictionary = LedgerApi.make_default_state()
	var sink_buyer: Dictionary = {"gold": 20, "bread": 0}
	var sink_seller: Dictionary = {"gold": 0, "bread": 5}
	var sink_tx: Dictionary = LedgerApi.execute_settlement(sink_ledger, sink_buyer, sink_seller, {
		"request_id": "fee_sink_1",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"fee": 2,
	})
	_assert_eq("ARCH28_fee_sink_ok", bool(sink_tx.get("ok", false)), true)
	_assert_eq("ARCH28_fee_sink_buyer_gold_12", int(sink_buyer["gold"]), 12)
	_assert_eq("ARCH28_fee_sink_seller_gold_6", int(sink_seller["gold"]), 6)
	_assert_eq("ARCH28_fee_sink_recorded", int((sink_tx["entry"] as Dictionary)["fee"]), 2)
	_assert_eq("ARCH28_fee_sink_recipient", str((sink_tx["entry"] as Dictionary)["fee_recipient"]), "market")
	var sink_report: Dictionary = LedgerApi.summarize_report(sink_ledger, "bread")
	_assert_eq("ARCH28_fee_sink_report_total", int(sink_report["total_fees"]), 2)
	_assert_eq("ARCH28_fee_sink_report_split", int((sink_report["fees_by_recipient"] as Dictionary).get("market", 0)), 2)

	var seller_fee_ledger: Dictionary = LedgerApi.make_default_state()
	var seller_fee_buyer: Dictionary = {"gold": 20, "bread": 0}
	var seller_fee_seller: Dictionary = {"gold": 0, "bread": 5}
	var seller_fee_tx: Dictionary = LedgerApi.execute_settlement(seller_fee_ledger, seller_fee_buyer, seller_fee_seller, {
		"request_id": "fee_seller_1",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"fee": 2,
		"fee_recipient": "seller",
	})
	_assert_eq("ARCH28_fee_seller_ok", bool(seller_fee_tx.get("ok", false)), true)
	_assert_eq("ARCH28_fee_seller_buyer_gold_12", int(seller_fee_buyer["gold"]), 12)
	_assert_eq("ARCH28_fee_seller_gold_8", int(seller_fee_seller["gold"]), 8)
	_assert_eq("ARCH28_fee_seller_recipient", str((seller_fee_tx["entry"] as Dictionary)["fee_recipient"]), "seller")

	var bad_fee: Dictionary = LedgerApi.execute_settlement(LedgerApi.make_default_state(), {"gold": 20, "bread": 0}, {"gold": 0, "bread": 5}, {
		"request_id": "fee_bad_1",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"fee": 1,
		"fee_recipient": "nobody",
	})
	_assert_eq("ARCH28_fee_bad_recipient_rejected", bool(bad_fee.get("ok", false)), false)
	_assert_eq("ARCH28_fee_bad_recipient_reason", str(bad_fee.get("reason", "")), "invalid_fee_recipient")


func _run_ledger_guard_tests() -> void:
	# 7. NaN price cannot turn into a negative total and credit the buyer.
	var nan_ledger: Dictionary = LedgerApi.make_default_state()
	var nan_buyer: Dictionary = {"gold": 10, "bread": 0}
	var nan_seller: Dictionary = {"gold": 0, "bread": 5}
	var nan_tx: Dictionary = LedgerApi.execute_settlement(nan_ledger, nan_buyer, nan_seller, {
		"request_id": "nan_price_1",
		"item_id": "bread",
		"qty": 2,
		"unit_price": NAN,
	})
	_assert_eq("ARCH28_nan_price_rejected", bool(nan_tx.get("ok", false)), false)
	_assert_eq("ARCH28_nan_price_reason", str(nan_tx.get("reason", "")), "invalid_unit_price")
	_assert_eq("ARCH28_nan_price_buyer_gold_intact", int(nan_buyer["gold"]), 10)
	_assert_eq("ARCH28_nan_price_buyer_stock_intact", int(nan_buyer["bread"]), 0)
	_assert_eq("ARCH28_nan_price_rows_0", (nan_ledger["committed"] as Array).size(), 0)
	_assert_eq("ARCH28_nan_price_next_tx_1", int(nan_ledger["next_tx_num"]), 1)

	# 8. Malformed values are rejected by both entry points before balances or tx numbers move.
	_assert_both_entrypoints_reject("ARCH28_negative_fee", {
		"request_id": "neg_fee_1", "item_id": "bread", "qty": 2, "unit_price": 3, "fee": -1,
	}, "invalid_fee")
	_assert_both_entrypoints_reject("ARCH28_qty_nan", {
		"request_id": "qty_nan_1", "item_id": "bread", "qty": NAN, "unit_price": 3,
	}, "invalid_trade_params")
	_assert_both_entrypoints_reject("ARCH28_qty_string", {
		"request_id": "qty_string_1", "item_id": "bread", "qty": "2", "unit_price": 3,
	}, "invalid_trade_params")
	_assert_both_entrypoints_reject("ARCH28_qty_fraction", {
		"request_id": "qty_fraction_1", "item_id": "bread", "qty": 1.5, "unit_price": 3,
	}, "invalid_trade_params")
	_assert_both_entrypoints_reject("ARCH28_price_string", {
		"request_id": "price_string_1", "item_id": "bread", "qty": 2, "unit_price": "3",
	}, "invalid_unit_price")
	_assert_both_entrypoints_reject("ARCH28_total_string", {
		"request_id": "total_string_1", "item_id": "bread", "qty": 2, "unit_price": 3, "total": "6",
	}, "invalid_total")
	_assert_both_entrypoints_reject("ARCH28_total_nan", {
		"request_id": "total_nan_1", "item_id": "bread", "qty": 2, "unit_price": 3, "total": NAN,
	}, "invalid_total")
	_assert_both_entrypoints_reject("ARCH28_request_id_type", {
		"request_id": 7, "item_id": "bread", "qty": 2, "unit_price": 3,
	}, "invalid_request_id")
	_assert_both_entrypoints_reject("ARCH28_item_id_type", {
		"request_id": "item_type_1", "item_id": 5, "qty": 2, "unit_price": 3,
	}, "invalid_trade_params")
	_assert_both_entrypoints_reject("ARCH28_fee_fraction", {
		"request_id": "fee_fraction_1", "item_id": "bread", "qty": 2, "unit_price": 3, "fee": 1.5,
	}, "invalid_fee")
	_assert_both_entrypoints_reject("ARCH28_fee_recipient_type", {
		"request_id": "fee_type_1", "item_id": "bread", "qty": 2, "unit_price": 3, "fee": 1, "fee_recipient": 5,
	}, "invalid_fee_recipient")
	_assert_both_entrypoints_reject("ARCH28_fee_recipient_unknown", {
		"request_id": "fee_unknown_1", "item_id": "bread", "qty": 2, "unit_price": 3, "fee": 1, "fee_recipient": "nobody",
	}, "invalid_fee_recipient")

	# 9. qty * price beyond the exact-int bound is rejected instead of wrapping.
	_assert_both_entrypoints_reject("ARCH28_amount_overflow", {
		"request_id": "overflow_1", "item_id": "bread", "qty": 9_000_000_000_000_000, "unit_price": 2.0,
	}, "amount_overflow")

	# 10. A self-trade against the same inventory moves no gold and writes no row.
	var self_inv: Dictionary = {"gold": 10, "bread": 2}
	var self_ledger: Dictionary = LedgerApi.make_default_state()
	var self_tx: Dictionary = LedgerApi.execute_settlement(self_ledger, self_inv, self_inv, {
		"request_id": "self_trade_1",
		"item_id": "bread",
		"qty": 1,
		"unit_price": 3,
		"fee": 1,
		"fee_recipient": "seller",
	})
	_assert_eq("ARCH28_self_trade_rejected", bool(self_tx.get("ok", false)), false)
	_assert_eq("ARCH28_self_trade_reason", str(self_tx.get("reason", "")), "self_trade")
	_assert_eq("ARCH28_self_trade_gold_intact", int(self_inv["gold"]), 10)
	_assert_eq("ARCH28_self_trade_stock_intact", int(self_inv["bread"]), 2)
	_assert_eq("ARCH28_self_trade_rows_0", (self_ledger["committed"] as Array).size(), 0)
	_assert_eq("ARCH28_self_trade_next_tx_1", int(self_ledger["next_tx_num"]), 1)

	# 11. A reload provides whole floats; stored rows still use canonical int/float types.
	var canon_ledger: Dictionary = LedgerApi.make_default_state()
	var canon: Dictionary = LedgerApi.record_committed_entry(canon_ledger, {
		"request_id": "canon_1", "item_id": "bread", "qty": 2.0, "unit_price": 3,
		"total": 6.0, "fee": 1.0, "fee_recipient": "seller",
	})
	_assert_eq("ARCH28_record_canon_ok", canon.is_empty(), false)
	_assert_eq("ARCH28_record_canon_qty_int", typeof(canon.get("qty")), TYPE_INT)
	_assert_eq("ARCH28_record_canon_total_int", typeof(canon.get("total")), TYPE_INT)
	_assert_eq("ARCH28_record_canon_fee_int", typeof(canon.get("fee")), TYPE_INT)
	_assert_eq("ARCH28_record_canon_price_float", typeof(canon.get("unit_price")), TYPE_FLOAT)
	_assert_eq("ARCH28_record_canon_fee_recipient", str(canon.get("fee_recipient", "")), "seller")
	var canon_dup: Dictionary = LedgerApi.record_committed_entry(canon_ledger, {
		"request_id": "canon_1", "item_id": "bread", "qty": 2.0, "unit_price": 3,
		"total": 6.0, "fee": 1.0, "fee_recipient": "seller",
	})
	_assert_eq("ARCH28_record_replay_same_tx", str(canon_dup.get("tx_id", "")), str(canon.get("tx_id", "")))
	_assert_eq("ARCH28_record_replay_rows_1", (canon_ledger["committed"] as Array).size(), 1)
	_assert_eq("ARCH28_record_replay_next_tx_2", int(canon_ledger["next_tx_num"]), 2)

	# 12. One valid row yields the same canonical amount through both entry points.
	var pair_fields: Dictionary = {
		"request_id": "pair_1", "item_id": "bread", "qty": 2, "unit_price": 3,
		"total": 6, "fee": 1, "fee_recipient": "seller", "buyer": "b", "seller": "s",
	}
	var pair_ledger: Dictionary = LedgerApi.make_default_state()
	var pair_tx: Dictionary = LedgerApi.execute_settlement(pair_ledger, {"gold": 10, "bread": 0}, {"gold": 0, "bread": 5}, pair_fields)
	var pair_direct_ledger: Dictionary = LedgerApi.make_default_state()
	var pair_direct: Dictionary = LedgerApi.record_committed_entry(pair_direct_ledger, pair_fields)
	_assert_eq("ARCH28_pair_execute_ok", bool(pair_tx.get("ok", false)), true)
	_assert_eq("ARCH28_pair_record_ok", pair_direct.is_empty(), false)
	_assert_eq("ARCH28_pair_qty", int(pair_direct.get("qty", 0)), int((pair_tx["entry"] as Dictionary)["qty"]))
	_assert_eq("ARCH28_pair_total", int(pair_direct.get("total", 0)), int((pair_tx["entry"] as Dictionary)["total"]))
	_assert_eq("ARCH28_pair_fee_recipient", str(pair_direct.get("fee_recipient", "")), str((pair_tx["entry"] as Dictionary)["fee_recipient"]))


func _run_economy_bundle_tests() -> void:
	var idef: Dictionary = {"unit_qty": 15, "base_buy": 16, "base_sell": 11}
	var quote_a: Dictionary = EconomyApi.get_market_quote("wood", idef, 1.0, 0, 5, 3)
	_assert_eq("ARCH21_quote_id_present", str(quote_a.get("quote_id", "")).is_empty(), false)
	_assert_eq("ARCH21_quote_bundle_15", int(quote_a["unit_qty"]), 15)
	_assert_eq("ARCH21_quote_price_16", int(quote_a["buy_price"]), 16)
	var quote_b: Dictionary = EconomyApi.get_market_quote("wood", idef, 1.5, 0, 5, 3)
	_assert_eq("ARCH21_quote_changed_after_mult", EconomyApi.quote_matches(quote_a, quote_b), false)
	_assert_eq("ARCH21_quote_empty_never_matches", EconomyApi.quote_matches(quote_a, {}), false)

	var inv: Dictionary = {"gold": 100, "wood": 390}
	var r10: Dictionary = EconomyApi.buy_item(inv, 400, {"wood": 1.0}, {"wood": 0.0}, "wood", quote_a, 5, 3)
	_assert_eq("ARCH21_space10_rejected", bool(r10.get("ok", false)), false)
	_assert_eq("ARCH21_space10_reason", str(r10.get("reason", "")), "warehouse_full")
	_assert_eq("ARCH21_space10_left", int(r10.get("space_left", -1)), 10)
	_assert_eq("ARCH21_space10_gold_intact", int(inv["gold"]), 100)
	_assert_eq("ARCH21_space10_wood_intact", int(inv["wood"]), 390)

	inv["wood"] = 385
	var r15: Dictionary = EconomyApi.buy_item(inv, 400, {"wood": 1.0}, {"wood": 0.0}, "wood", quote_a, 5, 3)
	_assert_eq("ARCH21_space15_ok", bool(r15.get("ok", false)), true)
	_assert_eq("ARCH21_space15_gold_84", int(inv["gold"]), 84)
	_assert_eq("ARCH21_space15_wood_400", int(inv["wood"]), 400)
	_assert_eq("ARCH21_space15_overflow_0", int(r15.get("overflow", -1)), 0)

	var inv2: Dictionary = {"gold": 100, "wood": 384}
	var r16: Dictionary = EconomyApi.buy_item(inv2, 400, {"wood": 1.0}, {"wood": 0.0}, "wood", quote_a, 5, 3)
	_assert_eq("ARCH21_space16_ok", bool(r16.get("ok", false)), true)
	_assert_eq("ARCH21_space16_gold_84", int(inv2["gold"]), 84)
	_assert_eq("ARCH21_space16_wood_399", int(inv2["wood"]), 399)

	var inv3: Dictionary = {"gold": 100, "wood": 400}
	var r0: Dictionary = EconomyApi.buy_item(inv3, 400, {"wood": 1.0}, {"wood": 0.0}, "wood", quote_a, 5, 3)
	_assert_eq("ARCH21_space0_rejected", bool(r0.get("ok", false)), false)
	_assert_eq("ARCH21_space0_gold_intact", int(inv3["gold"]), 100)
	_assert_eq("ARCH21_space0_wood_intact", int(inv3["wood"]), 400)


func _run_scene_capacity_tests(packed: PackedScene) -> void:
	var c: Node = _make_ctrl(packed)
	c.resource_cap = 400
	c.resources["gold"] = 100
	c.resources["wood"] = 400
	c.market_price_mults["wood"] = 1.0
	c.market_quote_version += 1
	_assert_eq("ARCH11_scene_space0_rejected", c.market_buy_item("wood", "scene_cap0"), false)
	_assert_eq("ARCH11_scene_space0_gold_100", int(c.resources["gold"]), 100)
	_assert_eq("ARCH11_scene_space0_wood_400", int(c.resources["wood"]), 400)
	_assert_eq("ARCH11_scene_space0_ledger_0", (c.finance_ledger["committed"] as Array).size(), 0)

	c.resources["wood"] = 390
	_assert_eq("ARCH11_scene_space10_rejected", c.market_buy_item("wood", "scene_cap10"), false)
	_assert_eq("ARCH11_scene_space10_gold_100", int(c.resources["gold"]), 100)
	_assert_eq("ARCH11_scene_space10_wood_390", int(c.resources["wood"]), 390)
	_assert_eq("ARCH11_scene_space10_ledger_0", (c.finance_ledger["committed"] as Array).size(), 0)

	c.resources["wood"] = 385
	_assert_eq("ARCH11_scene_space15_ok", c.market_buy_item("wood", "scene_cap15"), true)
	_assert_eq("ARCH11_scene_space15_gold_84", int(c.resources["gold"]), 84)
	_assert_eq("ARCH11_scene_space15_wood_400", int(c.resources["wood"]), 400)
	var row15: Dictionary = c.finance_ledger["committed"][0] as Dictionary
	_assert_eq("ARCH11_scene_space15_ledger_qty", int(row15["qty"]), 15)
	_assert_eq("ARCH11_scene_space15_ledger_total", int(row15["total"]), 16)

	c.resources["gold"] = 100
	c.resources["wood"] = 384
	c.market_price_mults["wood"] = 1.0
	c.market_quote_version += 1
	_assert_eq("ARCH11_scene_space16_ok", c.market_buy_item("wood", "scene_cap16"), true)
	_assert_eq("ARCH11_scene_space16_gold_84", int(c.resources["gold"]), 84)
	_assert_eq("ARCH11_scene_space16_wood_399", int(c.resources["wood"]), 399)
	_assert_eq("ARCH11_scene_ledger_rows_2", (c.finance_ledger["committed"] as Array).size(), 2)
	c.queue_free()
	await get_tree().process_frame


func _run_scene_ledger_reject_tests(packed: PackedScene) -> void:
	var c: Node = _make_ctrl(packed)
	c.resources["gold"] = 100
	c.resources["wood"] = 0
	c.market_price_mults["wood"] = 1.0
	c.market_supply_shift["wood"] = 0.0
	c.market_price_trends["wood"] = 1
	c.market_quote_version += 1

	# An empty item id is rejected by the ledger before EconomyApi can debit gold or move its prices.
	var res: Dictionary = c.submit_market_quote("", "scene_empty_item", {}, true)
	_assert_eq("ARCH28_scene_ledger_reject_ok", bool(res.get("ok", false)), false)
	_assert_eq("ARCH28_scene_ledger_reject_reason", str(res.get("reason", "")), "ledger_rejected")
	_assert_eq("ARCH28_scene_ledger_reject_gold_100", int(c.resources["gold"]), 100)
	_assert_eq("ARCH28_scene_ledger_reject_wood_0", int(c.resources["wood"]), 0)
	_assert_eq("ARCH28_scene_ledger_reject_no_empty_resource", c.resources.has(""), false)
	_assert_eq("ARCH28_scene_ledger_reject_no_empty_mult", c.market_price_mults.has(""), false)
	_assert_eq("ARCH28_scene_ledger_reject_no_empty_shift", c.market_supply_shift.has(""), false)
	_assert_eq("ARCH28_scene_ledger_reject_no_empty_trend", c.market_price_trends.has(""), false)
	_assert_eq("ARCH28_scene_ledger_reject_rows_0", (c.finance_ledger["committed"] as Array).size(), 0)
	_assert_eq("ARCH28_scene_ledger_reject_next_tx_1", int(c.finance_ledger["next_tx_num"]), 1)
	c.queue_free()
	await get_tree().process_frame


func _run_ui_quote_tests(packed: PackedScene) -> void:
	var c: Node = _make_ctrl(packed)
	c.resources["gold"] = 100
	c.resources["wood"] = 0
	c.market_price_mults["wood"] = 1.0
	c.market_quote_version += 1
	c.caravan_market_modal.open(1)

	var pending_a: Dictionary = c.caravan_market_modal._market_pending.get("wood", {})
	_assert_eq("ARCH21_ui_initial_price_16", int((pending_a.get("quote", {}) as Dictionary).get("buy_price", 0)), 16)
	_assert_eq("ARCH21_ui_initial_bundle_15", int((pending_a.get("quote", {}) as Dictionary).get("unit_qty", 0)), 15)
	var request_a: String = str(pending_a.get("request_id", ""))
	_assert_true("ARCH21_ui_request_id_nonempty", not request_a.is_empty(), request_a)
	var buy_btn: Button = c.caravan_market_modal._market_row_refs["wood"]["buy_btn"]
	_assert_eq("ARCH21_ui_button_shows_16", buy_btn.text, "买 16金")

	# Price moves after the player saw 16g; the first click must not charge anything.
	c.market_price_mults["wood"] = 1.5
	buy_btn.pressed.emit()
	_assert_eq("ARCH21_ui_stale_gold_100", int(c.resources["gold"]), 100)
	_assert_eq("ARCH21_ui_stale_wood_0", int(c.resources["wood"]), 0)
	_assert_eq("ARCH21_ui_stale_ledger_0", (c.finance_ledger["committed"] as Array).size(), 0)
	var pending_b: Dictionary = c.caravan_market_modal._market_pending.get("wood", {})
	_assert_eq("ARCH21_ui_refreshed_price_24", int((pending_b.get("quote", {}) as Dictionary).get("buy_price", 0)), 24)
	var request_b: String = str(pending_b.get("request_id", ""))
	_assert_true("ARCH21_ui_request_id_changed", request_b != request_a, "%s -> %s" % [request_a, request_b])
	_assert_eq("ARCH21_ui_button_shows_24", buy_btn.text, "买 24金")

	# The second click confirms the newly displayed quote.
	buy_btn.pressed.emit()
	_assert_eq("ARCH21_ui_confirm_gold_76", int(c.resources["gold"]), 76)
	_assert_eq("ARCH21_ui_confirm_wood_15", int(c.resources["wood"]), 15)
	_assert_eq("ARCH21_ui_confirm_ledger_1", (c.finance_ledger["committed"] as Array).size(), 1)
	var row: Dictionary = c.finance_ledger["committed"][0] as Dictionary
	_assert_eq("ARCH21_ui_ledger_request_matches", str(row["request_id"]), request_b)
	_assert_eq("ARCH21_ui_ledger_total_24", int(row["total"]), 24)
	_assert_eq("ARCH21_ui_ledger_qty_15", int(row["qty"]), 15)
	_assert_eq("ARCH21_ui_ledger_quote_matches", str(row["quote_id"]), str((pending_b.get("quote", {}) as Dictionary).get("quote_id", "")))

	var snap: Dictionary = JSON.parse_string(JSON.stringify(c._build_save_dict())) as Dictionary
	c.queue_free()
	await get_tree().process_frame

	var c_rel: Node = _make_ctrl(packed, snap)
	_assert_eq("ARCH28_ui_reload_replay_rejected", c_rel.market_buy_item("wood", request_b), false)
	_assert_eq("ARCH28_ui_reload_gold_76", int(c_rel.resources["gold"]), 76)
	_assert_eq("ARCH28_ui_reload_ledger_1", (c_rel.finance_ledger["committed"] as Array).size(), 1)
	c_rel.queue_free()
	await get_tree().process_frame


func _run_ui_empty_quote_tests(packed: PackedScene) -> void:
	var c: Node = _make_ctrl(packed)
	c.resources["gold"] = 100
	c.resources["wood"] = 0
	c.market_price_mults["wood"] = 1.0
	c.market_quote_version += 1
	c.caravan_market_modal.open(1)
	var buy_btn: Button = c.caravan_market_modal._market_row_refs["wood"]["buy_btn"]

	# A click without a displayed quote must rebuild the quote, not trade at live pricing.
	c.caravan_market_modal._market_pending.clear()
	buy_btn.pressed.emit()
	_assert_eq("ARCH28_ui_empty_quote_gold_100", int(c.resources["gold"]), 100)
	_assert_eq("ARCH28_ui_empty_quote_wood_0", int(c.resources["wood"]), 0)
	_assert_eq("ARCH28_ui_empty_quote_ledger_0", (c.finance_ledger["committed"] as Array).size(), 0)
	var restored_v: Variant = c.caravan_market_modal._market_pending.get("wood", {})
	var restored: Dictionary = restored_v if restored_v is Dictionary else {}
	var restored_req: String = str(restored.get("request_id", ""))
	_assert_eq("ARCH28_ui_empty_quote_restored_price_16", int((restored.get("quote", {}) as Dictionary).get("buy_price", 0)), 16)
	_assert_true("ARCH28_ui_empty_quote_restored_id", not restored_req.is_empty(), restored_req)

	# Once the quote is back, the same real button still commits exactly one order.
	buy_btn.pressed.emit()
	_assert_eq("ARCH28_ui_empty_quote_recover_gold_84", int(c.resources["gold"]), 84)
	_assert_eq("ARCH28_ui_empty_quote_recover_wood_15", int(c.resources["wood"]), 15)
	_assert_eq("ARCH28_ui_empty_quote_recover_ledger_1", (c.finance_ledger["committed"] as Array).size(), 1)
	var row: Dictionary = c.finance_ledger["committed"][0] as Dictionary
	_assert_eq("ARCH28_ui_empty_quote_recover_request", str(row["request_id"]), restored_req)
	c.queue_free()
	await get_tree().process_frame


func _run_ui_caravan_request_tests(packed: PackedScene) -> void:
	var c: Node = _make_ctrl(packed)
	c.resources["gold"] = 100
	c.resources["food"] = 50
	c._spawn_caravan_visit()
	c.caravan_orders.clear()
	c.caravan_orders.append({
		"id": 8801,
		"title": "真实按钮商单",
		"desc": "请求号必须非空",
		"req": {"food": 5},
		"reward_gold": 100,
		"reward_prestige": 5,
		"completed": false,
	})
	c.caravan_market_modal.open(0)
	var deliver_btn: Button = _find_button_by_text(c.caravan_market_modal.modal_root, "交付订单")
	_assert_true("ARCH28_caravan_button_found", deliver_btn != null, "交付订单")
	if deliver_btn != null:
		deliver_btn.pressed.emit()
	_assert_eq("ARCH28_caravan_ledger_1", (c.finance_ledger["committed"] as Array).size(), 1)
	var row: Dictionary = c.finance_ledger["committed"][0] as Dictionary
	var request_id: String = str(row.get("request_id", ""))
	_assert_true("ARCH28_caravan_request_nonempty", not request_id.is_empty(), request_id)
	_assert_true("ARCH28_caravan_request_ui_prefix", request_id.begins_with("ui_caravan_"), request_id)
	_assert_true("ARCH28_caravan_request_order_id", request_id.contains("8801"), request_id)
	var gold_after: int = int(c.resources["gold"])
	# A second press of the same real button must not settle the order twice.
	if deliver_btn != null:
		deliver_btn.pressed.emit()
	_assert_eq("ARCH28_caravan_double_click_ledger_1", (c.finance_ledger["committed"] as Array).size(), 1)
	_assert_eq("ARCH28_caravan_double_click_gold_intact", int(c.resources["gold"]), gold_after)
	_assert_eq("ARCH28_caravan_replay_rejected", c.complete_caravan_order(8801, request_id), false)
	_assert_eq("ARCH28_caravan_replay_gold_intact", int(c.resources["gold"]), gold_after)
	c.queue_free()
	await get_tree().process_frame


func _run_all() -> void:
	_run_ledger_rule_tests()
	_run_ledger_guard_tests()
	_run_economy_bundle_tests()
	var packed: PackedScene = load("res://scenes/main.tscn")
	await _run_scene_capacity_tests(packed)
	await _run_scene_ledger_reject_tests(packed)
	await _run_ui_quote_tests(packed)
	await _run_ui_empty_quote_tests(packed)
	await _run_ui_caravan_request_tests(packed)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	await _finish()


func _finish() -> void:
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame
	if _failures.is_empty():
		print("ALL_MARKET_LEDGER_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
