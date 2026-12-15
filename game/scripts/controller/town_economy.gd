## Godot 4.5+ · res://scripts/controller/events.gd
## Adapts live town sites, households and treasury to the finance economy rules.
## Reads sites, workers, people and world state; writes economy_state, resources and meal hunger.
## Never assigns jobs, saves checkpoints or opens firms during loading or settlement.
## Usage: TownEconomy.query(scene, rid); TownEconomy.open_business(scene, rid); TownEconomy.set_reserve(scene, rid, amount); TownEconomy.settle_day(scene, day)
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")
const InventoryApi = preload("res://modules/inventory/inventory_api.gd")
const Assignments = preload("res://scripts/controller/assignments.gd")

const MEAL_HUNGER_RESTORE: float = 72.0
const MAX_HUNGER: float = 100.0
const SINGLE_HOUSE_PREFIX: String = "single:"
const FAMILY_HOUSE_PREFIX: String = "family:"


## Returns a detached view for the selected resident without creating or changing state.
static func query(scene: TownScene, rid: int) -> Dictionary:
	var day: int = int(scene.total_days_survived)
	var previous: Dictionary = _previous_state(scene)
	var snapshot: Dictionary = _snapshot(scene, day)
	var wallet: Dictionary = _wallet(previous, rid)
	var budget: Dictionary = _budget_view(previous, snapshot, rid)
	var reserve_cap: Dictionary = _reserve_capability(scene, rid)
	var base: Dictionary = {
		"job_name": "",
		"firm_key": "",
		"opened": false,
		"can_open": false,
		"can_refill": false,
		"can_set_reserve": bool(reserve_cap.get("can_set", false)),
		"reserve_reason": str(reserve_cap.get("reason", "")),
		"reason": "",
		"capital": 0,
		"balance": int(wallet.get("balance", 0)),
		"earned": int(wallet.get("earned", 0)),
		"spent": int(wallet.get("spent", 0)),
		"reserve": int(budget.get("reserve", 0)),
		"house_reserve": int(budget.get("house_reserve", 0)),
		"house_balance": int(budget.get("house_balance", 0)),
		"available": int(budget.get("available", 0)),
		"events": _recent_events(previous),
		"open_cost": int(LedgerApi.BUSINESS_CAPITAL),
		"wage": int(LedgerApi.DAILY_WAGE),
		"price": int(LedgerApi.MEAL_PRICE),
	}
	var local: Dictionary = _find_local_site(scene, rid)
	if not bool(local.get("found", false)):
		base["reason"] = str(local.get("reason", "当前没有可开办的岗位"))
		return base
	var key: String = str(local["key"])
	var job: String = str(local["job"])
	base["job_name"] = str(ProfessionRules.JOB_NAMES.get(job, job))
	base["firm_key"] = key
	var firms: Dictionary = _firms(previous)
	var firm_v: Variant = firms.get(key, null)
	var is_opened: bool = firm_v is Dictionary
	base["opened"] = is_opened
	var wage: int = int(LedgerApi.DAILY_WAGE)
	if is_opened:
		var firm: Dictionary = firm_v
		var capital: int = int(firm.get("balance", 0))
		base["capital"] = capital
		if capital >= wage:
			return base
		var bond: String = _write_block_reason(scene, "续资")
		if not bond.is_empty():
			base["reason"] = "企业余额 %d 金不足日薪 %d 金；%s" % [capital, wage, bond]
			return base
		var refill_res: Dictionary = _call_step(
			previous.duplicate(true),
			snapshot,
			{"kind": "refill", "key": key}
		)
		if bool(refill_res.get("ok", false)):
			base["can_refill"] = true
			base["reason"] = "企业余额 %d 金不足日薪 %d 金，可续资 %d 金" % [
				capital, wage, int(LedgerApi.BUSINESS_CAPITAL),
			]
		else:
			base["reason"] = "企业余额 %d 金不足日薪 %d 金，无法续资：%s" % [
				capital, wage, _reason_text(refill_res.get("reason", ""), "当前无法续资"),
			]
		return base
	if not bool(local.get("eligible", false)):
		base["reason"] = str(local.get("reason", "当前不在岗"))
		return base
	var block: String = _write_block_reason(scene, "开办企业")
	if not block.is_empty():
		base["reason"] = block
		return base
	var open_res: Dictionary = _call_step(
		previous.duplicate(true),
		snapshot,
		{"kind": "open", "key": key}
	)
	if bool(open_res.get("ok", false)):
		base["can_open"] = true
		return base
	base["reason"] = _reason_text(open_res.get("reason", ""), "当前无法开办企业")
	return base


## Opens one firm at the selected resident's current site; never opens a second firm or refills it.
static func open_business(scene: TownScene, rid: int) -> Dictionary:
	var block: String = _write_block_reason(scene, "开办企业")
	if not block.is_empty():
		return {"ok": false, "reason": block}
	var day: int = int(scene.total_days_survived)
	var local: Dictionary = _find_local_site(scene, rid)
	if not bool(local.get("found", false)):
		return {"ok": false, "reason": str(local.get("reason", "当前没有可开办的岗位"))}
	if not bool(local.get("eligible", false)):
		return {"ok": false, "reason": str(local.get("reason", "当前不在岗"))}
	var key: String = str(local["key"])
	var previous: Dictionary = _previous_state(scene)
	if _firms(previous).has(key):
		return {"ok": false, "reason": "该岗位已开办企业，不能重复开办"}
	var snapshot: Dictionary = _snapshot(scene, day)
	var res: Dictionary = _run_write(scene, snapshot, {"kind": "open", "key": key})
	if not bool(res.get("ok", false)):
		return {"ok": false, "reason": _reason_text(res.get("reason", ""), "无法开办企业")}
	return {"ok": true, "reason": str(res.get("reason", ""))}


## Refills one existing firm with town gold only when its balance is below one daily wage.
static func refill_business(scene: TownScene, rid: int) -> Dictionary:
	var block: String = _write_block_reason(scene, "续资")
	if not block.is_empty():
		return {"ok": false, "reason": block}
	var day: int = int(scene.total_days_survived)
	var local: Dictionary = _find_local_site(scene, rid)
	if not bool(local.get("found", false)):
		return {"ok": false, "reason": str(local.get("reason", "当前没有可续资的企业"))}
	var key: String = str(local["key"])
	var previous: Dictionary = _previous_state(scene)
	var firm_v: Variant = _firms(previous).get(key, null)
	if not (firm_v is Dictionary):
		return {"ok": false, "reason": "尚未开办企业"}
	if int((firm_v as Dictionary).get("balance", 0)) >= int(LedgerApi.DAILY_WAGE):
		return {"ok": false, "reason": "企业余额足够支付日薪，无需续资"}
	var snapshot: Dictionary = _snapshot(scene, day)
	var res: Dictionary = _run_write(scene, snapshot, {"kind": "refill", "key": key})
	if not bool(res.get("ok", false)):
		return {"ok": false, "reason": _reason_text(res.get("reason", ""), "无法续资")}
	return {"ok": true, "reason": str(res.get("reason", ""))}


## Sets one main-town adult's household reserve (0, 2 or 4 gold); wallet and study funds stay unchanged.
static func set_reserve(scene: TownScene, rid: int, amount: int) -> Dictionary:
	var block: String = _write_block_reason(scene, "设置家庭储蓄")
	if not block.is_empty():
		return {"ok": false, "reason": block}
	var previous: Dictionary = _previous_state(scene)
	var snapshot: Dictionary = _snapshot(scene, int(scene.total_days_survived))
	var result: Dictionary = _call_step(
		previous.duplicate(true),
		snapshot,
		{"kind": "reserve", "rid": rid, "amount": amount}
	)
	if not bool(result.get("ok", false)):
		return {"ok": false, "reason": _reserve_reason_text(result.get("reason", ""), "无法设置家庭储蓄")}
	var applied: Dictionary = _apply_step(scene, result)
	if not bool(applied.get("ok", false)):
		return {"ok": false, "reason": _reserve_reason_text(applied.get("reason", ""), "无法设置家庭储蓄")}
	return {"ok": true, "reason": str(applied.get("reason", ""))}


## Settles daily wages, sales and meals once inside the day scheduler; never saves by itself.
static func settle_day(scene: TownScene, day: int) -> bool:
	if scene.is_loading_save or scene.is_game_over:
		return false
	var previous: Dictionary = _previous_state(scene)
	if _firms(previous).is_empty() and _wallets(previous).is_empty():
		return false
	var snapshot: Dictionary = _snapshot(scene, day)
	var result: Dictionary = _call_step(
		previous.duplicate(true),
		snapshot,
		{"kind": "day"}
	)
	if not bool(result.get("ok", false)):
		return false
	var state_v: Variant = result.get("state", null)
	if state_v is Dictionary and (state_v as Dictionary) == previous:
		var meals_v: Variant = result.get("meals", {})
		var meals_empty: bool = (not (meals_v is Dictionary)) or (meals_v as Dictionary).is_empty()
		if int(result.get("gold_delta", 0)) == 0 and int(result.get("ration_delta", 0)) == 0 and meals_empty:
			return false
	var applied: Dictionary = _apply_step(scene, result)
	return bool(applied.get("ok", false))


## Closes a firm when its site building is removed; skips loading, missing cells and absent firms.
static func close_for_building(scene: TownScene, btype: String, cell: Vector2i) -> bool:
	if scene.is_loading_save:
		return false
	if not ProfessionRules.is_tracked_job(btype):
		return false
	var key: String = _site_key(btype, cell)
	var previous: Dictionary = _previous_state(scene)
	if not _firms(previous).has(key):
		return false
	var snapshot: Dictionary = _snapshot(scene, int(scene.total_days_survived))
	var res: Dictionary = _run_write(scene, snapshot, {"kind": "close", "key": key})
	return bool(res.get("ok", false))


static func _previous_state(scene: TownScene) -> Dictionary:
	if scene.economy_state.is_empty():
		return LedgerApi.economy_default()
	return scene.economy_state


static func _site_key(btype: String, cell: Vector2i) -> String:
	return "%s@%d,%d" % [btype, cell.x, cell.y]


static func _write_block_reason(scene: TownScene, action: String) -> String:
	if scene.is_settling_new_day:
		return "请等换日结束再%s" % action
	if scene.is_loading_save:
		return "读档中不能%s" % action
	if scene.is_game_over:
		return "游戏已结束，不能%s" % action
	if scene.save_overwrite_blocked:
		return "当前无法%s" % action
	return ""


static func _call_step(previous: Dictionary, snapshot: Dictionary, command: Dictionary) -> Dictionary:
	var raw: Variant = LedgerApi.economy_step(previous, snapshot, command)
	if raw is Dictionary:
		return raw
	return {"ok": false, "reason": "经济规则返回无效"}


static func _run_write(scene: TownScene, snapshot: Dictionary, command: Dictionary) -> Dictionary:
	var previous: Dictionary = _previous_state(scene)
	var result: Dictionary = _call_step(previous.duplicate(true), snapshot, command)
	return _apply_step(scene, result)


## Validates every resource and meal target before the first mutation, then commits once.
static func _apply_step(scene: TownScene, result: Dictionary) -> Dictionary:
	if not bool(result.get("ok", false)):
		return {"ok": false, "reason": _reason_text(result.get("reason", ""), "操作失败")}
	var state_v: Variant = result.get("state", null)
	if not (state_v is Dictionary):
		return {"ok": false, "reason": "经济状态无效"}
	var new_state: Dictionary = state_v
	var gold_delta: int = int(result.get("gold_delta", 0))
	var ration_delta: int = int(result.get("ration_delta", 0))
	var meals_v: Variant = result.get("meals", {})
	var meals: Dictionary = meals_v if meals_v is Dictionary else {}
	var cost: Dictionary = {}
	if gold_delta < 0:
		cost["gold"] = -gold_delta
	if ration_delta < 0:
		cost["ration"] = -ration_delta
	if not cost.is_empty() and not InventoryApi.has_enough(scene.resources, cost):
		return {"ok": false, "reason": "镇库资源不足"}
	var gains: Dictionary = {}
	if gold_delta > 0:
		if not InventoryApi.can_deposit(scene.resources, "gold", gold_delta, scene.resource_cap):
			return {"ok": false, "reason": "镇库无法入库"}
		gains["gold"] = gold_delta
	if ration_delta > 0:
		if not InventoryApi.can_deposit(scene.resources, "ration", ration_delta, scene.resource_cap):
			return {"ok": false, "reason": "镇库仓容不足"}
		gains["ration"] = ration_delta
	var meal_targets: Array[Node2D] = []
	for rid_key_v in meals.keys():
		var amount: int = int(meals[rid_key_v])
		if amount <= 0:
			continue
		var rid: int = _parse_int_key(rid_key_v)
		if rid <= 0:
			return {"ok": false, "reason": "用餐成员数据无效"}
		var member: Node2D = scene.get_villager_by_resident_id(rid)
		if not _is_living_villager(member):
			return {"ok": false, "reason": "用餐成员不在本镇"}
		meal_targets.append(member)
	var before_resources: Dictionary = scene.resources.duplicate(true)
	if not cost.is_empty():
		var deb: Dictionary = InventoryApi.debit(scene.resources, cost)
		if not bool(deb.get("ok", false)):
			return {"ok": false, "reason": "镇库资源不足"}
	for rtype_v in gains.keys():
		var rtype: String = str(rtype_v)
		var amount: int = int(gains[rtype_v])
		var dep: Dictionary = InventoryApi.deposit(scene.resources, rtype, amount, scene.resource_cap)
		if int(dep.get("received", 0)) != amount:
			_restore_resources(scene, before_resources)
			return {"ok": false, "reason": "镇库无法入库"}
	for member in meal_targets:
		member.hunger = minf(MAX_HUNGER, float(member.hunger) + MEAL_HUNGER_RESTORE)
	scene.economy_state = new_state.duplicate(true)
	return {"ok": true, "reason": _reason_text(result.get("reason", ""), "")}


static func _restore_resources(scene: TownScene, snapshot: Dictionary) -> void:
	scene.resources.clear()
	for key in snapshot.keys():
		scene.resources[key] = snapshot[key]


static func _worker_rid_for_site(worker: Node2D) -> int:
	if not _is_living_villager(worker):
		return 0
	if worker.is_child():
		return 0
	var rid: int = int(worker.resident_id)
	if rid <= 0:
		return 0
	var duty: Dictionary = Assignments.get_worker_duty_status(worker)
	if not bool(duty.get("on_duty", false)):
		return 0
	return rid


static func _collect_sites(scene: TownScene) -> Array[Dictionary]:
	var sites: Array[Dictionary] = []
	for bid_v in scene.buildings.keys():
		var b_v: Variant = scene.buildings[bid_v]
		if not (b_v is Dictionary):
			continue
		var b: Dictionary = b_v
		var btype: String = str(b.get("type", ""))
		if not ProfessionRules.is_tracked_job(btype):
			continue
		var cell_v: Variant = b.get("cell", null)
		if not (cell_v is Vector2i):
			continue
		var cell: Vector2i = cell_v
		var worker: Node2D = Assignments.get_building_worker(scene, int(bid_v))
		sites.append({
			"key": _site_key(btype, cell),
			"job": btype,
			"rid": _worker_rid_for_site(worker),
		})
	sites.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["key"]) < str(b["key"])
	)
	return sites


static func _find_local_site(scene: TownScene, rid: int) -> Dictionary:
	if rid <= 0:
		return {"found": false, "reason": "居民不在本镇"}
	var v: Node2D = scene.get_villager_by_resident_id(rid)
	if not _is_living_villager(v):
		return {"found": false, "reason": "居民不在本镇"}
	if v.is_child():
		return {"found": false, "reason": "孩童不能开办企业"}
	for bid_v in scene.buildings.keys():
		var b_v: Variant = scene.buildings[bid_v]
		if not (b_v is Dictionary):
			continue
		var b: Dictionary = b_v
		var btype: String = str(b.get("type", ""))
		if not ProfessionRules.is_tracked_job(btype):
			continue
		var worker: Node2D = Assignments.get_building_worker(scene, int(bid_v))
		if worker == null or not is_instance_valid(worker):
			continue
		if int(worker.resident_id) != rid:
			continue
		var cell_v: Variant = b.get("cell", null)
		if not (cell_v is Vector2i):
			continue
		var cell: Vector2i = cell_v
		var duty: Dictionary = Assignments.get_worker_duty_status(worker)
		var eligible: bool = bool(duty.get("on_duty", false))
		var reason: String = ""
		if not eligible:
			reason = "当前不在岗：%s" % str(duty.get("reason", "无法上工"))
		return {
			"found": true,
			"bid": int(bid_v),
			"key": _site_key(btype, cell),
			"job": btype,
			"cell": cell,
			"eligible": eligible,
			"reason": reason,
		}
	return {"found": false, "reason": "当前没有可开办的岗位"}


static func _snapshot(scene: TownScene, day: int) -> Dictionary:
	return {
		"day": int(day),
		"gold": int(scene.resources.get("gold", 0)),
		"ration": int(scene.resources.get("ration", 0)),
		"sites": _collect_sites(scene),
		"people": _build_people(scene),
	}


static func _build_people(scene: TownScene) -> Array[Dictionary]:
	var main_vs: Dictionary = {}
	var main_rids: Array[int] = []
	for v in scene.villagers:
		if not _is_living_villager(v):
			continue
		var rid: int = int(v.resident_id)
		if main_vs.has(rid):
			continue
		main_vs[rid] = v
		main_rids.append(rid)
	main_rids.sort()
	var outpost_map: Dictionary = {}
	var outpost_v: Variant = scene.outpost_state.get("residents", [])
	if outpost_v is Array:
		for resident_v in outpost_v:
			if not (resident_v is Dictionary):
				continue
			var ores: Dictionary = resident_v
			var orid: int = int(ores.get("resident_id", 0))
			if orid <= 0 or main_vs.has(orid) or outpost_map.has(orid):
				continue
			outpost_map[orid] = ores
	var parent: Dictionary = {}
	for rid in main_rids:
		parent[rid] = rid
	var fam_v: Variant = scene.family_state
	if fam_v is Dictionary:
		_union_family_edges(parent, fam_v as Dictionary)
	var comp_min: Dictionary = {}
	var comp_count: Dictionary = {}
	for rid in main_rids:
		var root: int = _find_root(parent, rid)
		if not comp_min.has(root) or rid < int(comp_min[root]):
			comp_min[root] = rid
		comp_count[root] = int(comp_count.get(root, 0)) + 1
	var people: Array[Dictionary] = []
	for rid in main_rids:
		var root: int = _find_root(parent, rid)
		var house: String = SINGLE_HOUSE_PREFIX + str(rid)
		if int(comp_count[root]) >= 2:
			house = FAMILY_HOUSE_PREFIX + str(int(comp_min[root]))
		var mv: Node2D = main_vs[rid]
		people.append({
			"rid": rid,
			"house": house,
			"child": mv.is_child(),
		})
	var outpost_rids: Array = outpost_map.keys()
	outpost_rids.sort()
	for orid_v in outpost_rids:
		var orid: int = int(orid_v)
		people.append({
			"rid": orid,
			"house": "",
			"child": false,
		})
	people.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["rid"]) < int(b["rid"])
	)
	return people


static func _union_family_edges(parent: Dictionary, fam: Dictionary) -> void:
	var partners_v: Variant = fam.get("partners", {})
	if partners_v is Dictionary:
		var partners: Dictionary = partners_v
		for key_v in partners.keys():
			var a: int = _parse_int_key(key_v)
			var b: int = _parse_int_key(partners[key_v])
			if a > 0 and b > 0 and parent.has(a) and parent.has(b):
				_union(parent, a, b)
	var parents_v: Variant = fam.get("parents", {})
	if parents_v is Dictionary:
		var parents: Dictionary = parents_v
		for key_v in parents.keys():
			var child: int = _parse_int_key(key_v)
			if not parent.has(child):
				continue
			var plist_v: Variant = parents[key_v]
			if not (plist_v is Array):
				continue
			for p_v in plist_v:
				var pid: int = _parse_int_key(p_v)
				if pid > 0 and parent.has(pid):
					_union(parent, child, pid)
	var children_v: Variant = fam.get("children", {})
	if children_v is Dictionary:
		var children: Dictionary = children_v
		for key_v in children.keys():
			var pid: int = _parse_int_key(key_v)
			if not parent.has(pid):
				continue
			var clist_v: Variant = children[key_v]
			if not (clist_v is Array):
				continue
			for c_v in clist_v:
				var cid: int = _parse_int_key(c_v)
				if cid > 0 and parent.has(cid):
					_union(parent, pid, cid)


static func _find_root(parent: Dictionary, rid: int) -> int:
	var cur: int = rid
	while parent.has(cur) and int(parent[cur]) != cur:
		cur = int(parent[cur])
	var node: int = rid
	while parent.has(node) and int(parent[node]) != cur:
		var nxt: int = int(parent[node])
		parent[node] = cur
		node = nxt
	return cur


static func _union(parent: Dictionary, a: int, b: int) -> void:
	if not parent.has(a) or not parent.has(b):
		return
	var ra: int = _find_root(parent, a)
	var rb: int = _find_root(parent, b)
	if ra == rb:
		return
	if ra < rb:
		parent[rb] = ra
	else:
		parent[ra] = rb


static func _is_living_villager(v: Node2D) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	if v.is_queued_for_deletion() or bool(v.is_dead):
		return false
	return int(v.resident_id) > 0


static func _parse_int_key(value: Variant) -> int:
	if value is int:
		return value
	if value is float:
		return int(value)
	if value is String:
		var text: String = value
		if text.is_valid_int():
			return int(text)
	return 0


static func _firms(state: Dictionary) -> Dictionary:
	var raw: Variant = state.get("firms", {})
	if raw is Dictionary:
		return raw
	return {}


static func _wallets(state: Dictionary) -> Dictionary:
	var raw: Variant = state.get("wallets", {})
	if raw is Dictionary:
		return raw
	return {}


static func _wallet(state: Dictionary, rid: int) -> Dictionary:
	var wallets: Dictionary = _wallets(state)
	var wallet_v: Variant = wallets.get(str(rid), null)
	if wallet_v is Dictionary:
		return wallet_v
	return {}


static func _is_outpost_resident(scene: TownScene, rid: int) -> bool:
	if rid <= 0:
		return false
	var residents_v: Variant = scene.outpost_state.get("residents", [])
	if not (residents_v is Array):
		return false
	for resident_v in residents_v:
		if resident_v is Dictionary and int((resident_v as Dictionary).get("resident_id", 0)) == rid:
			return true
	return false


static func _reserve_capability(scene: TownScene, rid: int) -> Dictionary:
	if rid <= 0:
		return {"can_set": false, "reason": "居民不在本镇"}
	var v: Node2D = scene.get_villager_by_resident_id(rid)
	if not _is_living_villager(v):
		if _is_outpost_resident(scene, rid):
			return {"can_set": false, "reason": "分镇居民不能设置家庭储蓄"}
		return {"can_set": false, "reason": "居民不在本镇"}
	if v.is_child():
		return {"can_set": false, "reason": "儿童不能设置家庭储蓄"}
	if scene.is_loading_save:
		return {"can_set": false, "reason": "读档中不能设置家庭储蓄"}
	if scene.is_game_over:
		return {"can_set": false, "reason": "游戏已结束，不能设置家庭储蓄"}
	if scene.save_overwrite_blocked:
		return {"can_set": false, "reason": "当前无法设置家庭储蓄"}
	return {"can_set": true, "reason": ""}


static func _snapshot_has_person(snapshot: Dictionary, rid: int) -> bool:
	var people_v: Variant = snapshot.get("people", [])
	if not (people_v is Array):
		return false
	for person_v in people_v:
		if person_v is Dictionary and int((person_v as Dictionary).get("rid", 0)) == rid:
			return true
	return false


static func _safe_int_amount(value: Variant) -> int:
	if value is int:
		return maxi(0, value)
	if value is float:
		var number: float = float(value)
		if not is_finite(number):
			return 0
		return maxi(0, int(number))
	return 0


static func _budget_view(state: Dictionary, snapshot: Dictionary, rid: int) -> Dictionary:
	var safe: Dictionary = {
		"reserve": 0,
		"house_reserve": 0,
		"house_balance": 0,
		"available": 0,
	}
	if rid <= 0 or not _snapshot_has_person(snapshot, rid):
		return safe
	var raw: Variant = LedgerApi.household_budget(state.duplicate(true), snapshot, rid)
	if not (raw is Dictionary):
		return safe
	var budget: Dictionary = raw
	for key in ["reserve", "house_reserve", "house_balance", "available"]:
		safe[key] = _safe_int_amount(budget.get(key, 0))
	return safe


static func _recent_events(state: Dictionary) -> Array:
	var out: Array = []
	var events_v: Variant = state.get("events", [])
	if events_v is Array:
		var events: Array = events_v
		var start_idx: int = maxi(0, events.size() - 3)
		for i in range(start_idx, events.size()):
			out.append(str(events[i]))
	return out


static func _reason_text(raw: Variant, fallback: String) -> String:
	var text: String = str(raw).strip_edges() if raw != null else ""
	if text.is_empty():
		return fallback
	match text:
		"insufficient_gold", "no_gold":
			return "镇库不足 %d 金" % int(LedgerApi.BUSINESS_CAPITAL)
		"insufficient_ration":
			return "镇库干粮不足"
		"already_open", "already_opened", "firm_exists", "duplicate_firm":
			return "该岗位已开办企业"
		"no_firm", "not_opened", "firm_missing", "firm_not_found":
			return "尚未开办企业"
		"not_needed", "balance_ok", "balance_sufficient":
			return "企业余额足够支付日薪"
		"invalid_key", "no_site", "site_missing", "unknown_site":
			return "岗位不存在"
		"invalid_job":
			return "该岗位不能开办企业"
		"not_on_duty", "unavailable", "no_worker", "no_eligible_worker":
			return "当前没有在岗工人"
		"child":
			return "孩童不能开办企业"
		"already_settled", "same_day", "day_already_settled":
			return "当日已结算"
		"invalid_state", "invalid_snapshot", "invalid_command":
			return "经济状态无效"
	if not _has_non_ascii(text):
		return fallback
	return text


static func _reserve_reason_text(raw: Variant, fallback: String) -> String:
	var text: String = str(raw).strip_edges() if raw != null else ""
	if text.is_empty():
		return fallback
	match text:
		"invalid_amount", "invalid_reserve", "reserve_amount", "amount_not_allowed", "bad_amount", "not_allowed_amount":
			return "储蓄金额只能是 0、2、4 金"
		"invalid_rid", "invalid_resident", "resident_not_found", "no_resident", "person_not_found", "missing_person", "no_person", "unknown_resident", "invalid_person":
			return "居民不在本镇"
		"child", "is_child", "minor", "not_adult":
			return "儿童不能设置家庭储蓄"
		"outpost", "in_outpost", "not_in_town", "not_local", "no_house", "house_empty", "subtown":
			return "分镇居民不能设置家庭储蓄"
		"insufficient_balance", "insufficient_funds", "reserve_too_high", "insufficient_reserve":
			return "可用余额不足，无法设置该储蓄"
		"same_reserve", "already_set", "unchanged", "no_change":
			return "储蓄金额未变化"
	return _reason_text(text, fallback)


static func _has_non_ascii(text: String) -> bool:
	for i in range(text.length()):
		if text.unicode_at(i) > 127:
			return true
	return false
