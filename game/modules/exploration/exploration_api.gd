## Godot 4.5+ · res://tests/test_landmarks_e2e.tscn
## Pure exploration progress, persistent resident linkage, and capacity-safe pending reward claim helpers.
## Behavior addition: ongoing expedition progress is now saved in extensions.exploration; legacy saves without it default cleanly.
extends RefCounted

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")


## Serializes active expedition using stable resident_ids alongside legacy indices.
static func make_expedition_save(active_exp: Dictionary) -> Dictionary:
	if active_exp.is_empty():
		return {}
	var rids: Array[int] = []
	for rid_v in active_exp.get("resident_ids", []):
		var rid: int = int(rid_v)
		if rid > 0 and not rids.has(rid):
			rids.append(rid)
	var idxs: Array[int] = []
	for idx_v in active_exp.get("villager_indices", []):
		idxs.append(int(idx_v))
	return {
		"id": str(active_exp.get("id", "")),
		"name": str(active_exp.get("name", "")),
		"risk": str(active_exp.get("risk", "低风险")),
		"time_left": maxf(0.0, float(active_exp.get("time_left", 0.0))),
		"duration": maxf(1.0, float(active_exp.get("duration", 1.0))),
		"resident_ids": rids,
		"villager_indices": idxs,
		"rewards": (active_exp.get("rewards", {}) as Dictionary).duplicate(true),
		"villager_chance": clampf(float(active_exp.get("villager_chance", 0.0)), 0.0, 0.98),
		"loot_mult": maxf(0.5, float(active_exp.get("loot_mult", 1.0))),
		"success_rate": clampf(float(active_exp.get("success_rate", 1.0)), 0.0, 1.0),
	}


## Restores active expedition from extensions.exploration; returns empty dict for legacy saves missing it.
static func restore_expedition_save(raw: Variant) -> Dictionary:
	if not (raw is Dictionary) or (raw as Dictionary).is_empty():
		return {}
	var d: Dictionary = raw as Dictionary
	var eid: String = str(d.get("id", ""))
	if eid.is_empty():
		return {}
	return make_expedition_save(d)


## Resolves participant villagers primarily by stable resident_id, falling back to legacy index only if missing.
static func resolve_participant_rids(active_exp: Dictionary) -> Array[int]:
	var rids: Array[int] = []
	for rid_v in active_exp.get("resident_ids", []):
		var rid: int = int(rid_v)
		if rid > 0 and not rids.has(rid):
			rids.append(rid)
	return rids


## Claims pending_rewards up to resource_cap via InventoryApi; leaves remainder untouched in pending_rewards.
static func claim_pending_rewards(pending_rewards: Dictionary, resources: Dictionary, resource_cap: int) -> Dictionary:
	if pending_rewards.is_empty():
		return {"claimed": {}, "remaining": {}}
	var claimed: Dictionary = {}
	for rk in pending_rewards.keys().duplicate():
		var rkey: String = str(rk)
		var amt: int = int(pending_rewards[rk])
		if amt <= 0:
			pending_rewards.erase(rk)
			continue
		var dep: Dictionary = InventoryApi.deposit(resources, rkey, amt, resource_cap)
		var rec: int = int(dep.get("received", 0))
		var rem: int = int(dep.get("remaining", 0))
		if rec > 0:
			claimed[rkey] = rec
		if rem > 0:
			pending_rewards[rkey] = rem
		else:
			pending_rewards.erase(rk)
	return {
		"claimed": claimed,
		"remaining": pending_rewards.duplicate(true),
	}
