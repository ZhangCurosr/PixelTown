## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: market. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const EconomyApi = preload("res://modules/economy/economy_api.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")


# --- Dynamic Market & Wandering Caravan System ---

static func _refresh_market_prices(scene: TownScene, decay_supply: bool = true) -> void:
	scene.market_quote_version += 1
	var s_idx := clampi(scene.season_index, 0, 3)
	for item_def in GameData.DYNAMIC_MARKET_ITEMS:
		var item_id: String = str(item_def["id"])
		var sbias_arr: Array = item_def.get("season_bias", [1.0, 1.0, 1.0, 1.0])
		var sbias: float = float(sbias_arr[s_idx])
		var shift: float = float(scene.market_supply_shift.get(item_id, 0.0))
		if decay_supply:
			shift *= 0.65
			if absf(shift) < 0.01:
				shift = 0.0
			scene.market_supply_shift[item_id] = shift
		var noise_v: float = scene.rng_streams.randf_range_stream("economy", -0.10, 0.10) if scene.rng_streams != null else randf_range(-0.10, 0.10)
		var mult: float = clampf(sbias + shift + noise_v, 0.70, 1.50)
		scene.market_price_mults[item_id] = snappedf(mult, 0.01)
		if mult >= 1.12:
			scene.market_price_trends[item_id] = 1
		elif mult <= 0.90:
			scene.market_price_trends[item_id] = -1
		else:
			scene.market_price_trends[item_id] = 0


static func get_market_quote(scene: TownScene, item_id: String) -> Dictionary:
	var item_def: Dictionary = GameData.get_dynamic_market_item(item_id)
	var mult: float = float(scene.market_price_mults.get(item_id, 1.0))
	var trend: int = int(scene.market_price_trends.get(item_id, 0))
	return EconomyApi.get_market_quote(item_id, item_def, mult, trend, scene.total_days_survived, scene.market_quote_version)


static func _append_trade_record(scene: TownScene, entry: Dictionary) -> void:
	scene.trade_records.append(entry)
	while scene.trade_records.size() > 64:
		scene.trade_records.pop_front()


## Builds the exact ledger row for one quoted market trade before stock, gold or prices move.
static func _market_entry_fields(
	scene: TownScene,
	item_id: String,
	request_id: String,
	quote: Dictionary,
	qty: int,
	total: int,
	is_buy: bool
) -> Dictionary:
	return {
		"request_id": request_id,
		"sim_time": float(scene.total_days_survived) + float(scene.day_progress),
		"day": scene.total_days_survived,
		"buyer": "town" if is_buy else "caravan_market",
		"seller": "caravan_market" if is_buy else "town",
		"item_id": item_id,
		"qty": qty,
		"unit": "批",
		"unit_price": float(total) / float(maxi(1, qty)),
		"total": total,
		"fee": 0,
		"quote_id": str(quote.get("quote_id", "")),
	}


static func market_buy_item(scene: TownScene, item_id: String, request_id: String = "") -> bool:
	return bool(try_market_buy(scene, item_id, request_id).get("ok", false))


## Buys a quoted bundle. A submitted UI quote must still match the live quote, or nothing is charged.
static func try_market_buy(scene: TownScene, item_id: String, request_id: String = "", submitted_quote: Dictionary = {}) -> Dictionary:
	if not request_id.is_empty() and LedgerApi.is_duplicate(scene.finance_ledger, request_id):
		var prior: Dictionary = LedgerApi.find_tx_by_request_id(scene.finance_ledger, request_id)
		return {
			"ok": false,
			"duplicate": true,
			"reason": "duplicate_request",
			"tx_id": str(prior.get("tx_id", "")),
		}
	var quote: Dictionary = get_market_quote(scene, item_id)
	if not submitted_quote.is_empty() and not EconomyApi.quote_matches(quote, submitted_quote):
		scene.show_alert("行情已变化，请按新报价确认后再交易。", Color(1.0, 0.72, 0.32), 2.5)
		return {"ok": false, "reason": "quote_changed", "current_quote": quote}
	var planned_qty: int = int(quote.get("unit_qty", 0))
	var planned_total: int = int(quote.get("buy_price", 0))
	var ledger_check: Dictionary = LedgerApi.validate_committed_fields(
		_market_entry_fields(scene, item_id, request_id, quote, planned_qty, planned_total, true)
	)
	if not bool(ledger_check.get("ok", false)):
		return {"ok": false, "reason": "ledger_rejected"}
	var gold_before: int = int(scene.resources.get("gold", 0))
	var stock_before: int = int(scene.resources.get(item_id, 0))
	var had_stock: bool = scene.resources.has(item_id)
	var mult_before: float = float(scene.market_price_mults.get(item_id, 1.0))
	var had_mult: bool = scene.market_price_mults.has(item_id)
	var shift_before: float = float(scene.market_supply_shift.get(item_id, 0.0))
	var had_shift: bool = scene.market_supply_shift.has(item_id)
	var res: Dictionary = EconomyApi.buy_item(
		scene.resources,
		scene.resource_cap,
		scene.market_price_mults,
		scene.market_supply_shift,
		item_id,
		quote,
		scene.total_days_survived,
		scene.market_quote_version
	)
	if not bool(res.get("ok", false)):
		var rsn: String = str(res.get("reason", ""))
		if rsn == "warehouse_full":
			scene.show_alert("仓库剩余空位不足一整捆，无法采购%s！" % GameData.get_resource_name(item_id), Color(1.0, 0.45, 0.32), 2.5)
		else:
			scene.show_alert("金币不足，无法采购！", Color(1.0, 0.45, 0.32), 2.5)
		return res
	var new_m: float = float(res["new_mult"])
	var qty_bought: int = int(res["qty"])
	var paid_gold: int = int(res["paid_gold"])
	var entry: Dictionary = LedgerApi.record_committed_entry(scene.finance_ledger,
		_market_entry_fields(scene, item_id, request_id, quote, qty_bought, paid_gold, true)
	)
	if entry.is_empty():
		scene.resources["gold"] = gold_before
		if had_stock:
			scene.resources[item_id] = stock_before
		else:
			scene.resources.erase(item_id)
		if had_mult:
			scene.market_price_mults[item_id] = mult_before
		else:
			scene.market_price_mults.erase(item_id)
		if had_shift:
			scene.market_supply_shift[item_id] = shift_before
		else:
			scene.market_supply_shift.erase(item_id)
		return {"ok": false, "reason": "ledger_rejected"}
	scene.market_price_trends[item_id] = 1 if new_m >= 1.12 else (-1 if new_m <= 0.90 else 0)
	_append_trade_record(scene, {"day": scene.total_days_survived, "kind": "buy", "item_id": item_id, "qty": qty_bought, "gold": -paid_gold})
	var dock_pos := _get_caravan_dock_pos(scene)
	scene._spawn_floating_text("+%d %s" % [int(res["qty"]), GameData.get_resource_name(item_id)], dock_pos + Vector2(0, -18), Color(0.65, 0.96, 0.72))
	SfxManager.play_sfx("resource")
	scene._refresh_hud()
	return {
		"ok": true,
		"item_id": item_id,
		"qty": qty_bought,
		"paid_gold": paid_gold,
		"new_mult": new_m,
		"quote_id": str(quote.get("quote_id", "")),
		"tx_id": str(entry.get("tx_id", "")),
	}


static func market_sell_item(scene: TownScene, item_id: String, request_id: String = "") -> bool:
	return bool(try_market_sell(scene, item_id, request_id).get("ok", false))


## Sells a quoted bundle. A submitted UI quote must still match the live quote, or nothing is sold.
static func try_market_sell(scene: TownScene, item_id: String, request_id: String = "", submitted_quote: Dictionary = {}) -> Dictionary:
	if not request_id.is_empty() and LedgerApi.is_duplicate(scene.finance_ledger, request_id):
		var prior: Dictionary = LedgerApi.find_tx_by_request_id(scene.finance_ledger, request_id)
		return {
			"ok": false,
			"duplicate": true,
			"reason": "duplicate_request",
			"tx_id": str(prior.get("tx_id", "")),
		}
	var quote: Dictionary = get_market_quote(scene, item_id)
	if not submitted_quote.is_empty() and not EconomyApi.quote_matches(quote, submitted_quote):
		scene.show_alert("行情已变化，请按新报价确认后再交易。", Color(1.0, 0.72, 0.32), 2.5)
		return {"ok": false, "reason": "quote_changed", "current_quote": quote}
	var planned_qty: int = int(quote.get("unit_qty", 0))
	var planned_total: int = int(quote.get("sell_price", 0))
	var ledger_check: Dictionary = LedgerApi.validate_committed_fields(
		_market_entry_fields(scene, item_id, request_id, quote, planned_qty, planned_total, false)
	)
	if not bool(ledger_check.get("ok", false)):
		return {"ok": false, "reason": "ledger_rejected"}
	var gold_before: int = int(scene.resources.get("gold", 0))
	var stock_before: int = int(scene.resources.get(item_id, 0))
	var had_stock: bool = scene.resources.has(item_id)
	var mult_before: float = float(scene.market_price_mults.get(item_id, 1.0))
	var had_mult: bool = scene.market_price_mults.has(item_id)
	var shift_before: float = float(scene.market_supply_shift.get(item_id, 0.0))
	var had_shift: bool = scene.market_supply_shift.has(item_id)
	var res: Dictionary = EconomyApi.sell_item(
		scene.resources,
		scene.market_price_mults,
		scene.market_supply_shift,
		item_id,
		quote,
		scene.total_days_survived,
		scene.market_quote_version
	)
	if not bool(res.get("ok", false)):
		scene.show_alert("库存不足，无法出售！", Color(1.0, 0.45, 0.32), 2.5)
		return res
	var new_m: float = float(res["new_mult"])
	var qty_sold: int = int(res["qty"])
	var earned_gold: int = int(res["earned_gold"])
	var entry: Dictionary = LedgerApi.record_committed_entry(scene.finance_ledger,
		_market_entry_fields(scene, item_id, request_id, quote, qty_sold, earned_gold, false)
	)
	if entry.is_empty():
		scene.resources["gold"] = gold_before
		if had_stock:
			scene.resources[item_id] = stock_before
		else:
			scene.resources.erase(item_id)
		if had_mult:
			scene.market_price_mults[item_id] = mult_before
		else:
			scene.market_price_mults.erase(item_id)
		if had_shift:
			scene.market_supply_shift[item_id] = shift_before
		else:
			scene.market_supply_shift.erase(item_id)
		return {"ok": false, "reason": "ledger_rejected"}
	scene.market_price_trends[item_id] = 1 if new_m >= 1.12 else (-1 if new_m <= 0.90 else 0)
	_append_trade_record(scene, {"day": scene.total_days_survived, "kind": "sell", "item_id": item_id, "qty": qty_sold, "gold": earned_gold})
	var dock_pos := _get_caravan_dock_pos(scene)
	scene._spawn_floating_text("+%d 金币" % int(res["earned_gold"]), dock_pos + Vector2(0, -18), Color(1.0, 0.92, 0.38))
	SfxManager.play_sfx("resource")
	scene._refresh_hud()
	return {
		"ok": true,
		"item_id": item_id,
		"qty": qty_sold,
		"earned_gold": earned_gold,
		"new_mult": new_m,
		"quote_id": str(quote.get("quote_id", "")),
		"tx_id": str(entry.get("tx_id", "")),
	}


static func _get_caravan_dock_pos(scene: TownScene) -> Vector2:
	if scene.has_building_type("market"):
		var mpos := scene.get_nearest_building_pos("market", scene.get_town_center_pos())
		return mpos + Vector2(54.0, 26.0)
	return scene.get_town_center_pos() + Vector2(106.0, 56.0)


static func _ensure_caravan_visual(scene: TownScene) -> void:
	if scene.caravan_node != null and is_instance_valid(scene.caravan_node):
		return
	scene.caravan_node = Node2D.new()
	scene.caravan_node.z_index = 6
	scene.caravan_node.visible = false
	scene.entities_root.add_child(scene.caravan_node)

	var spr := Sprite2D.new()
	spr.texture = load("res://assets/sprites/caravan_wagon.png")
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var s_scale := 58.0 / maxf(1.0, float(spr.texture.get_height()))
	spr.scale = Vector2(s_scale, s_scale)
	spr.offset = Vector2(0, -10)
	scene.caravan_node.add_child(spr)

	scene.caravan_label = Label.new()
	scene.caravan_label.text = "流浪商队"
	scene.caravan_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scene.caravan_label.position = Vector2(-60, -54)
	scene.caravan_label.custom_minimum_size = Vector2(120, 0)
	scene.caravan_label.add_theme_font_size_override("font_size", 11)
	scene.caravan_label.add_theme_color_override("font_color", Color(1.0, 0.94, 0.48))
	scene.caravan_label.add_theme_color_override("font_outline_color", Color(0.08, 0.04, 0.02, 0.95))
	scene.caravan_label.add_theme_constant_override("outline_size", 3)
	scene.caravan_node.add_child(scene.caravan_label)


static func _sync_caravan_visual(scene: TownScene) -> void:
	_ensure_caravan_visual(scene)
	scene.caravan_world_pos = _get_caravan_dock_pos(scene)
	scene.caravan_node.visible = scene.caravan_active
	scene.caravan_node.position = scene.caravan_world_pos


static func _generate_caravan_orders(scene: TownScene) -> Array[Dictionary]:
	var pool: Array[Dictionary] = []
	var fallback_pool: Array[Dictionary] = []
	for tpl in GameData.CARAVAN_ORDER_TEMPLATES:
		var min_r: int = int(tpl.get("min_rank", 0))
		if min_r > scene.noble_rank_index + 1:
			continue
		var seasons: Array = tpl.get("seasons", [0, 1, 2, 3])
		if seasons.has(scene.season_index):
			pool.append(tpl)
		else:
			fallback_pool.append(tpl)
	pool.shuffle()
	fallback_pool.shuffle()
	var count := 3 if (scene.noble_rank_index >= 1 or scene.caravan_visit_count >= 2) else 2
	var out: Array[Dictionary] = []
	var used_ids: Dictionary = {}
	for src in [pool, fallback_pool]:
		for tpl in src:
			if out.size() >= count:
				break
			var tid: String = str(tpl["id"])
			if used_ids.has(tid):
				continue
			used_ids[tid] = true
			var oid := scene.next_caravan_order_id
			scene.next_caravan_order_id += 1
			out.append({
				"id": oid,
				"template_id": tid,
				"title": str(tpl["title"]),
				"desc": str(tpl["desc"]),
				"req": (tpl["req"] as Dictionary).duplicate(),
				"reward_gold": int(tpl["reward_gold"]),
				"reward_prestige": int(tpl["reward_prestige"]),
				"completed": false,
			})
	return out


static func _spawn_caravan_visit(scene: TownScene) -> void:
	scene.caravan_active = true
	scene.caravan_visit_count += 1
	scene.caravan_timer = scene.CARAVAN_STAY_DURATION
	scene.caravan_orders = _generate_caravan_orders(scene)
	_sync_caravan_visual(scene)
	scene._spawn_blast_fx(scene.caravan_world_pos, 68.0, Color(1.0, 0.88, 0.35, 1.0), 0.55)
	scene._spawn_floating_text("流浪商队抵达!", scene.caravan_world_pos + Vector2(0, -40), Color(1.0, 0.92, 0.45))
	SfxManager.play_sfx("celebrate")
	scene.show_alert("【流浪商队抵达】第 %d 批远行商队携 %d 份高额限时订单停靠集市！按 [M] 或点击商队马车查看订单！" % [scene.caravan_visit_count, scene.caravan_orders.size()], Color(1.0, 0.90, 0.42), 6.5)


static func _depart_caravan_visit(scene: TownScene) -> void:
	scene.caravan_active = false
	scene.caravan_timer = scene.CARAVAN_INTERVAL
	scene.caravan_orders.clear()
	_sync_caravan_visual(scene)
	if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
		scene.caravan_market_modal.refresh()
	scene.show_alert("流浪商队已启程离开边境小镇，下一批商队预计 %d 秒后再度来访。" % int(scene.CARAVAN_INTERVAL), Color(0.75, 0.88, 0.98), 4.0)


static func _tick_caravan(scene: TownScene, dt: float) -> void:
	scene.caravan_timer -= dt
	if scene.caravan_active:
		if scene.caravan_timer <= 0.0:
			_depart_caravan_visit(scene)
	else:
		if scene.caravan_timer <= 0.0:
			_spawn_caravan_visit(scene)


static func count_ready_caravan_orders(scene: TownScene) -> int:
	if not scene.caravan_active:
		return 0
	var c := 0
	for ord in scene.caravan_orders:
		if not bool(ord.get("completed", false)) and scene.has_enough_resources(ord.get("req", {})):
			c += 1
	return c


static func complete_caravan_order(scene: TownScene, order_id: int, request_id: String = "") -> bool:
	if not request_id.is_empty() and LedgerApi.is_duplicate(scene.finance_ledger, request_id):
		return false
	var res: Dictionary = EconomyApi.complete_caravan_order(
		scene.caravan_active,
		scene.caravan_orders,
		order_id,
		scene.resources,
		scene.get_policy_caravan_gold
	)
	if not bool(res.get("ok", false)):
		var rsn: String = str(res.get("reason", ""))
		if rsn == "caravan_departed":
			scene.show_alert("流浪商队已离开，订单已失效！", Color(1.0, 0.45, 0.32), 2.5)
		elif rsn == "insufficient_stock":
			scene.show_alert("库存不足，无法交付该商队订单！", Color(1.0, 0.45, 0.32), 2.5)
		return false
	var r_gold: int = int(res["reward_gold"])
	var r_prest: int = int(res["reward_prestige"])
	var all_done: bool = bool(res["all_done"])
	var ord_title: String = str(res["title"])
	scene.earned_prestige += r_prest
	LedgerApi.record_committed_entry(scene.finance_ledger, {
		"request_id": request_id,
		"sim_time": float(scene.total_days_survived) + float(scene.day_progress),
		"day": scene.total_days_survived,
		"buyer": "caravan",
		"seller": "town",
		"item_id": "caravan_order:%d" % order_id,
		"qty": 1,
		"unit": "单",
		"unit_price": float(r_gold),
		"total": r_gold,
		"fee": 0,
	})
	_append_trade_record(scene, {"day": scene.total_days_survived, "kind": "caravan_order", "order_id": order_id, "gold": r_gold, "prestige": r_prest})
	scene._spawn_floating_text("+%d金 +%d声望★" % [r_gold, r_prest], scene.caravan_world_pos + Vector2(0, -44), Color(1.0, 0.92, 0.38))
	scene._spawn_heart_particles(scene.caravan_world_pos, 5, Color(1.0, 0.88, 0.36, 1.0))
	SfxManager.play_sfx("celebrate")
	if all_done:
		scene.earned_prestige += 15
		scene.show_alert("商队订单【%s】已交付！全单清空额外奖励 +15 领地声望！" % ord_title, Color(0.55, 0.98, 0.68), 5.0)
	else:
		scene.show_alert("成功交付商队订单【%s】：获得 +%d 金币 与 +%d 领地声望！" % [ord_title, r_gold, r_prest], Color(0.55, 0.98, 0.68), 4.5)
	scene._save_checkpoint()
	scene._refresh_hud()
	return true


static func _open_caravan_market_modal(scene: TownScene, tab_idx: int = -1) -> void:
	if scene.caravan_market_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if scene.caravan_market_modal.is_open() and tab_idx == -1:
		scene.caravan_market_modal.close()
	else:
		if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
			scene.noble_rank_modal.close()
		if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
			scene.pastoral_modal.close()
		if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
			scene.tech_tree_modal.close()
		if scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open():
			scene.hero_garrison_modal.close()
		if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
			scene.event_inbox_modal.close()
		scene.caravan_market_modal.open(tab_idx if tab_idx >= 0 else (0 if scene.caravan_active else 1))


static func _execute_trade(scene: TownScene, trade_def: Dictionary) -> void:
	var give_cost: Dictionary = trade_def["give"]
	var get_rew: Dictionary = trade_def["get"]
	if not scene._consume_resources(give_cost):
		scene.show_alert("交易物资不足！", Color(1.0, 0.45, 0.35), 2.5)
		return
	var mpos := scene.get_nearest_building_pos("market", scene.get_town_center_pos())
	for k in get_rew.keys():
		scene.add_resource(k, int(get_rew[k]), mpos)
	SfxManager.play_sfx("celebrate", 0.05, -3.0)
	scene.show_alert("商队交易完成：【%s】！" % str(trade_def["title"]), Color(0.55, 0.98, 0.68), 3.0)
	scene._refresh_hud()
