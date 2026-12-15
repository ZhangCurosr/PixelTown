## Godot 4.8 · res://tests/test_resident_life_e2e.tscn
## Adapts live residents to the population module for both normal and fast simulation.
## Writes town inventory, personal accounts, experience, history and the job refresh flag.
## No panel, file I/O, global random stream or external model is needed.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const Assignments = preload("res://scripts/controller/assignments.gd")
const Population = preload("res://modules/population/population_api.gd")
const Inventory = preload("res://modules/inventory/inventory_api.gd")
const History = preload("res://modules/history/history_api.gd")
const Buildings = preload("res://content/buildings.gd")
const GRANT_GOLD := Population.STUDY_GRANT
const TRAINING_GOLD := Population.STUDY_FEE


## Build a value snapshot. No Node or mutable scene dictionary crosses the module boundary.
static func person(scene: TownScene, v: Node2D) -> Dictionary:
	var previous: Dictionary = scene.life_state.get(str(v.resident_id), {})
	var resting: bool = v.is_sick or v.energy < 24.0 or v.hunger < 15.0 or v.thirst < 15.0
	var job := str(v.job_type) if scene.buildings.has(v.job_building_id) else ""
	return {
		"rid": int(v.resident_id), "trait": str(v.trait_id), "talent": str(v.talent_id),
		"xp": v.job_xp.duplicate(), "child": v.is_child(), "needs_rest": resting,
		"available": Assignments.get_worker_duty_status(v)["on_duty"],
		"job": job, "job_name": Buildings.BUILDINGS.get(job, {}).get("name", "其他岗位"),
		"preferred": previous.get("preferred", ""),
	}


static func _grant_block(scene: TownScene, v: Node2D, record: Dictionary) -> String:
	if scene.is_game_over or scene.is_loading_save or scene.save_overwrite_blocked:
		return "当前无法拨款"
	if v.is_child():
		return "成年后可领取进修金"
	if not Assignments.get_worker_duty_status(v)["on_duty"]:
		return "回到岗位后再领取"
	if int(record.get("last_grant_day", -1)) >= scene.total_days_survived:
		return "今天已领取"
	if not Inventory.has_enough(scene.resources, {"gold": GRANT_GOLD}):
		return "镇库不足 %d 金" % GRANT_GOLD
	return ""


## Produce a detached view, including eligibility, even before the first daily settlement.
static func query(scene: TownScene, rid: int) -> Dictionary:
	var v := scene.get_villager_by_resident_id(rid)
	if v == null:
		return {"can_grant": false, "grant_reason": "居民不在本镇"}
	var view := Population.view_life(scene.life_state.get(str(rid), {}), person(scene, v), scene.total_days_survived)
	var reason := _grant_block(scene, v, view)
	view["can_grant"] = reason.is_empty()
	view["grant_reason"] = reason
	return view


## Recheck the selected ID and treasury at command time. Never pay from an old panel quote.
static func grant(scene: TownScene, rid: int) -> Dictionary:
	# The roster is refreshed inside settlement, before player input resumes.
	if scene.is_settling_new_day:
		return {"ok": false, "reason": "请等换日结束再拨款"}
	var v := scene.get_villager_by_resident_id(rid)
	if v == null:
		return {"ok": false, "reason": "居民不在本镇"}
	var previous: Dictionary = scene.life_state.get(str(rid), {})
	var reason := _grant_block(scene, v, previous)
	if not reason.is_empty():
		return {"ok": false, "reason": reason}
	var day := scene.total_days_survived
	var record := Population.grant_life(previous, person(scene, v), day)
	if int(record["coins"]) - int(previous.get("coins", 0)) != GRANT_GOLD:
		return {"ok": false, "reason": "拨款金额不符"}
	if not scene._consume_resources({"gold": GRANT_GOLD}):
		return {"ok": false, "reason": "镇库不足 %d 金" % GRANT_GOLD}
	record["last_grant_day"] = day
	record.erase("train_job")
	scene.life_state[str(rid)] = record
	History.record_discovery(scene.history_state, "study_grant", "%d@%d" % [rid, day], day,
		"镇库拨给 %s（#%d）%d 金进修费" % [v.villager_name, rid, GRANT_GOLD])
	return {"ok": true, "reason": "已拨付 %d 金" % GRANT_GOLD}


## Commit one study payment and its experience together. Gold has no warehouse cap.
static func _settle_one(scene: TownScene, v: Node2D, day: int) -> bool:
	var key := str(v.resident_id)
	var previous: Dictionary = scene.life_state.get(key, {})
	if day <= int(previous.get("last_day", -1)):
		return false
	var record := Population.settle_life(previous, person(scene, v), day)
	var job := str(record["train_job"])
	record.erase("train_job")
	record["last_grant_day"] = int(previous.get("last_grant_day", -1))
	if not job.is_empty():
		if job != v.job_type or int(previous["coins"]) - int(record["coins"]) != TRAINING_GOLD:
			push_error("Resident training and wallet disagree for #" + key)
			return false
		Inventory.deposit(scene.resources, "gold", TRAINING_GOLD, scene.resource_cap)
		v.job_xp[job] = int(v.job_xp[job]) + 1
		History.record_discovery(scene.history_state, "study_fee", "%s@%d" % [key, day], day,
			"%s（#%s）完成进修，镇库收到 %d 金" % [v.villager_name, key, TRAINING_GOLD])
	# Initial matching already derived this preference from the same resident snapshot.
	if not previous.is_empty() and record["preferred"] != previous.get("preferred", ""):
		scene._jobs_dirty = true
	scene.life_state[key] = record
	return true


## Return unused study grants once on death. A move to an outpost is not a death.
static func close_account(scene: TownScene, v: Node2D) -> void:
	var key := str(v.resident_id)
	var account: Dictionary = scene.life_state.get(key, {})
	var refund := int(account.get("coins", 0))
	if refund > 0:
		Inventory.deposit(scene.resources, "gold", refund, scene.resource_cap)
		History.record_discovery(scene.history_state, "study_refund", key, scene.total_days_survived,
			"%s（#%s）离世，未用进修金 %d 金退回镇库" % [v.villager_name, key, refund])
	scene.life_state.erase(key)


## Settle only living local residents. Outpost balances stay attached to their permanent IDs.
static func settle_day(scene: TownScene, day: int) -> bool:
	if scene.is_loading_save or scene.is_game_over:
		return false
	var changed := false
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or v.is_dead or v.resident_id <= 0:
			continue
		if _settle_one(scene, v, day):
			changed = true
	return changed
