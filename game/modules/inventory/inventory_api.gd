## Godot 4.5+ · res://tests/test_events_e2e.tscn
## Single-writer inventory rules: atomic multi-item debit and capacity-bounded deposit.
## No scene, UI, clock, SFX or persistence dependencies.
extends RefCounted

const UNCAPPED_TYPES := ["gold", "blueprint"]


## Returns true when resource type bypasses warehouse capacity limits.
static func is_uncapped(rtype: String) -> bool:
	return rtype in UNCAPPED_TYPES


## Returns remaining warehouse slots for rtype; uncapped types report -1.
static func space_left(resources: Dictionary, rtype: String, cap: int) -> int:
	if is_uncapped(rtype):
		return -1
	return maxi(0, cap - int(resources.get(rtype, 0)))


## Returns true only when the whole amount fits; uncapped types always fit.
static func can_deposit(resources: Dictionary, rtype: String, amount: int, cap: int) -> bool:
	if amount <= 0:
		return false
	if is_uncapped(rtype):
		return true
	return int(resources.get(rtype, 0)) + amount <= cap


## Returns true if resources satisfy every positive entry in cost.
static func has_enough(resources: Dictionary, cost: Dictionary) -> bool:
	for k in cost.keys():
		var need: int = int(cost[k])
		if need < 0:
			return false
		if int(resources.get(k, 0)) < need:
			return false
	return true


## Validates all entries first; only mutates resources when every item can be paid.
static func debit(resources: Dictionary, cost: Dictionary) -> Dictionary:
	for k in cost.keys():
		var need: int = int(cost[k])
		if need < 0 or int(resources.get(k, 0)) < need:
			return {"ok": false, "reason": "库存不足", "missing": str(k)}
	for k in cost.keys():
		var need: int = int(cost[k])
		resources[k] = maxi(0, int(resources.get(k, 0)) - need)
	return {"ok": true, "debited": cost.duplicate()}


## Deposits up to cap (except gold/blueprint) and returns {ok, rtype, requested, received, remaining, before, after, cap}.
static func deposit(resources: Dictionary, rtype: String, amount: int, cap: int) -> Dictionary:
	var before: int = int(resources.get(rtype, 0))
	if amount <= 0:
		return {
			"ok": false,
			"rtype": rtype,
			"requested": amount,
			"received": 0,
			"remaining": maxi(0, amount),
			"before": before,
			"after": before,
			"cap": cap,
		}
	var received: int = 0
	var remaining: int = 0
	if is_uncapped(rtype):
		received = amount
		remaining = 0
	else:
		var space: int = maxi(0, cap - before)
		received = mini(amount, space)
		remaining = amount - received
	var after: int = before + received
	resources[rtype] = after
	return {
		"ok": received > 0,
		"rtype": rtype,
		"requested": amount,
		"received": received,
		"remaining": remaining,
		"before": before,
		"after": after,
		"cap": cap,
	}
