# Usage: var res := ShipmentRules.create_shipment(outpost_state, "to_main", "ore", 10, main_res, cur_day)
# Runtime: Godot 4.8 GDScript (pure static two-way cargo dispatch, 2-day transit, arrival sorting, and return logic).
# Does: Enforces 1 active shipment per origin slot, validates 1..20 units of allowed items, moves cargo into
# in_transit on dispatch day, settles arrivals sorted by batch ID, holds full-cap waiting_unload safely, and handles returns.
# Does not: Mutate world scenes directly or call controller save methods.
class_name ShipmentRules
extends RefCounted

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")

const ALLOWED_ITEMS: Array[String] = ["wood", "stone", "food", "water", "ore"]
const MIN_QTY: int = 1
const MAX_QTY: int = 20
const TRANSIT_DAYS: int = 2
const OUTPOST_ITEM_CAP: int = 100


## Returns true if batch_id is currently occupying its origin dispatch slot.
static func has_active_for_origin(shipments: Array, origin_side: String) -> bool:
	for s in shipments:
		if s is Dictionary and str(s.get("origin", "")) == origin_side:
			var st: String = str(s.get("status", ""))
			if st == "in_transit" or st == "waiting_unload":
				return true
	return false


## Validates and dispatches 1..20 units of item_id from main <-> outpost, moving cargo immediately to in_transit.
static func create_shipment(outpost_state: Dictionary, dir: String, item_id: String, qty: int, main_resources: Dictionary, cur_day: int) -> Dictionary:
	if not bool(outpost_state.get("exists", false)):
		return {"ok": false, "reason": "尚未建立分镇，无法发货"}
	if dir != "to_outpost" and dir != "to_main":
		return {"ok": false, "reason": "无效运输方向"}
	if not ALLOWED_ITEMS.has(item_id):
		return {"ok": false, "reason": "该货物不支持分镇双向运输"}
	if qty < MIN_QTY or qty > MAX_QTY:
		return {"ok": false, "reason": "单批数量须为 %d 至 %d 单位" % [MIN_QTY, MAX_QTY]}

	var origin_side: String = "main" if dir == "to_outpost" else "outpost"
	var ships: Array = outpost_state.get("shipments", [])
	if has_active_for_origin(ships, origin_side):
		return {"ok": false, "reason": "出发地已有在途或待卸批次，结清或退回后方可再发"}

	var ostock: Dictionary = outpost_state.get("stock", {})
	if dir == "to_outpost":
		var deb_m: Dictionary = InventoryApi.debit(main_resources, {item_id: qty})
		if not bool(deb_m.get("ok", false)):
			return {"ok": false, "reason": "主镇库存不足（需要 %d，现有 %d）" % [qty, int(main_resources.get(item_id, 0))]}
	else:
		var deb_o: Dictionary = InventoryApi.debit(ostock, {item_id: qty})
		if not bool(deb_o.get("ok", false)):
			return {"ok": false, "reason": "分镇库存不足（需要 %d，现有 %d）" % [qty, int(ostock.get(item_id, 0))]}
		outpost_state["stock"] = ostock

	var sid: int = int(outpost_state.get("next_shipment_id", 1))
	outpost_state["next_shipment_id"] = sid + 1
	var batch: Dictionary = {
		"id": sid,
		"origin": origin_side,
		"dir": dir,
		"item": item_id,
		"qty": qty,
		"send_day": cur_day,
		"arrive_day": cur_day + TRANSIT_DAYS,
		"status": "in_transit",
		"returned": false,
	}
	ships.append(batch)
	outpost_state["shipments"] = ships
	return {"ok": true, "reason": "", "batch": batch}


## Reverses a waiting_unload batch back to its sender while preserving batch ID and dispatch slot occupancy.
static func return_waiting_shipment(outpost_state: Dictionary, batch_id: int, cur_day: int) -> Dictionary:
	var ships: Array = outpost_state.get("shipments", [])
	for i in range(ships.size()):
		var b: Variant = ships[i]
		if not (b is Dictionary):
			continue
		if int((b as Dictionary).get("id", 0)) != batch_id:
			continue
		if str((b as Dictionary).get("status", "")) != "waiting_unload":
			return {"ok": false, "reason": "仅待卸中的批次可执行退回"}
		var old_dir: String = str((b as Dictionary).get("dir", "to_main"))
		(b as Dictionary)["dir"] = "to_outpost" if old_dir == "to_main" else "to_main"
		(b as Dictionary)["status"] = "in_transit"
		(b as Dictionary)["returned"] = true
		(b as Dictionary)["send_day"] = cur_day
		(b as Dictionary)["arrive_day"] = cur_day + TRANSIT_DAYS
		ships[i] = b
		outpost_state["shipments"] = ships
		return {"ok": true, "reason": "", "batch": (b as Dictionary).duplicate()}
	return {"ok": false, "reason": "未找到对应运输批次 #%d" % batch_id}


## Settles all due batches sorted ascending by batch ID; returns {settled: Array, waiting: Array}.
static func process_arrivals(outpost_state: Dictionary, main_resources: Dictionary, main_cap: int, cur_day: int) -> Dictionary:
	var ships: Array = outpost_state.get("shipments", [])
	if ships.is_empty():
		return {"settled": [], "waiting": []}

	ships.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int((a as Dictionary).get("id", 0)) < int((b as Dictionary).get("id", 0))
	)
	var ostock: Dictionary = outpost_state.get("stock", {})
	var remaining: Array = []
	var settled: Array[Dictionary] = []
	var waiting: Array[Dictionary] = []

	for b_v in ships:
		if not (b_v is Dictionary):
			continue
		var b: Dictionary = b_v
		var arrive_d: int = int(b.get("arrive_day", 999999))
		if arrive_d > cur_day:
			remaining.append(b)
			continue
		var dir: String = str(b.get("dir", "to_main"))
		var item_id: String = str(b.get("item", ""))
		var qty: int = int(b.get("qty", 0))
		if dir == "to_main":
			# can_deposit guarantees the whole batch fits, so a waiting batch is never split.
			if InventoryApi.can_deposit(main_resources, item_id, qty, main_cap):
				InventoryApi.deposit(main_resources, item_id, qty, main_cap)
				settled.append(b.duplicate())
			else:
				b["status"] = "waiting_unload"
				remaining.append(b)
				waiting.append(b.duplicate())
		else:
			if InventoryApi.can_deposit(ostock, item_id, qty, OUTPOST_ITEM_CAP):
				InventoryApi.deposit(ostock, item_id, qty, OUTPOST_ITEM_CAP)
				settled.append(b.duplicate())
			else:
				b["status"] = "waiting_unload"
				remaining.append(b)
				waiting.append(b.duplicate())

	outpost_state["stock"] = ostock
	outpost_state["shipments"] = remaining
	return {"settled": settled, "waiting": waiting}


## Sums all quantities of item_id currently in transit or waiting to unload for conservation accounting.
static func get_total_in_transit(outpost_state: Dictionary, item_id: String) -> int:
	var total: int = 0
	for b in outpost_state.get("shipments", []):
		if b is Dictionary and str((b as Dictionary).get("item", "")) == item_id:
			total += maxi(0, int((b as Dictionary).get("qty", 0)))
	return total
