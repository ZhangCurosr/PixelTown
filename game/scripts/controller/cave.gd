## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: cave. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const HistoryApi = preload("res://modules/history/history_api.gd")
const MuseumOps = preload("res://scripts/controller/museum.gd")


# ============================================================================
# Card 14: Underground Mine Cave Graph Exploration
# ============================================================================

static func _hydrate_cave_from_data(scene: TownScene, data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("cave") is Dictionary:
			scene.cave_state = CaveRun.sanitize_state(exts["cave"] as Dictionary)
			return
	scene.cave_state = CaveRun.make_default_state()


static func has_cave_active_or_pending(scene: TownScene) -> bool:
	if scene.cave_state.is_empty():
		return false
	return (not (scene.cave_state.get("active_run", {}) as Dictionary).is_empty()) or (not (scene.cave_state.get("pending_claim", {}) as Dictionary).is_empty())


static func can_start_cave_run(scene: TownScene, landmark_id: String) -> Dictionary:
	if scene.cave_state.is_empty():
		scene.cave_state = CaveRun.make_default_state()
	var lm: Dictionary = scene.get_landmark_info(landmark_id)
	return CaveRun.can_start_run(scene.cave_state, landmark_id, lm, scene.total_days_survived, scene.resources)


static func start_cave_run(scene: TownScene, landmark_id: String) -> Dictionary:
	if scene.cave_state.is_empty():
		scene.cave_state = CaveRun.make_default_state()
	var chk: Dictionary = can_start_cave_run(scene, landmark_id)
	if not bool(chk.get("ok", false)):
		return chk
	if not scene._consume_resources(CaveRun.ENTRY_COST):
		return {"ok": false, "reason": "物资扣除失败"}
	var res: Dictionary = CaveRun.begin_run(scene.cave_state, landmark_id, scene.total_days_survived)
	scene._refresh_hud()
	scene._save_checkpoint()
	return res


static func step_cave_run(scene: TownScene, target_node_id: String) -> Dictionary:
	if scene.cave_state.is_empty():
		return {"ok": false, "reason": "无进行中的探洞"}
	var res: Dictionary = CaveRun.step_to(scene.cave_state, target_node_id)
	if not bool(res.get("ok", false)):
		return res
	if bool(res.get("finished", false)):
		var mode: String = str(res.get("exit_mode", ""))
		if mode == "safe_return":
			res["message"] = "安全返回洞口！全部战利品已转入待领，请点击结清。"
		else:
			res["message"] = "灯油已耗尽触发紧急撤离！普通资源已减半，蓝图与藏品全数保留。"
	else:
		var nname: String = str((CaveRun.NODES[target_node_id] as Dictionary)["name"])
		if bool(res.get("first_visit", false)):
			res["message"] = "抵达【%s】并完成搜寻！" % nname
		else:
			res["message"] = "返回【%s】（已搜过，消耗 1 灯油）。" % nname
	scene._refresh_hud()
	scene._save_checkpoint()
	return res


static func retreat_cave_run(scene: TownScene) -> Dictionary:
	if scene.cave_state.is_empty():
		return {"ok": false, "reason": "无进行中的探洞"}
	var res: Dictionary = CaveRun.retreat_now(scene.cave_state)
	if not bool(res.get("ok", false)):
		return res
	res["message"] = "已主动撤离矿洞（普通资源折半保留，蓝图与藏品全留），请一次性结清战利品。"
	scene._refresh_hud()
	scene._save_checkpoint()
	return res


static func claim_cave_pending(scene: TownScene) -> Dictionary:
	if scene.cave_state.is_empty():
		return {"ok": false, "reason": "暂无待领探洞战利品"}
	var chk: Dictionary = CaveRun.can_claim_pending(scene.cave_state, scene.resources, scene.resource_cap)
	if not bool(chk.get("ok", false)):
		return chk
	var pc: Dictionary = scene.cave_state["pending_claim"]
	var pres: Dictionary = pc.get("resources", {})
	var pcol: Dictionary = pc.get("collectibles", {})
	var run_id_claim: int = int(pc.get("run_id", scene.cave_state.get("last_run_id", 0)))
	var lm_id_claim: String = str(pc.get("landmark_id", ""))
	# One transaction: stock, collection, history and pending flag all change before the only write.
	for rk in pres.keys():
		var amt: int = int(pres[rk])
		if amt > 0:
			scene.add_resource(str(rk), amt, scene.get_town_center_pos())
	for ck in pcol.keys():
		var camt: int = int(pcol[ck])
		if camt > 0:
			MuseumOps.grant_collectible(scene, str(ck), camt, true)
	HistoryApi.record_discovery(scene.history_state, "cave_claim", "%s#%d" % [lm_id_claim, run_id_claim], scene.total_days_survived, "矿洞探险结清：%s" % lm_id_claim)
	scene.cave_state["pending_claim"] = {}
	scene._refresh_hud()
	if not scene.is_settling_new_day:
		scene._save_checkpoint()
	return {"ok": true, "message": "战利品已一次性全部结清带回小镇！"}


static func open_cave_modal(scene: TownScene) -> void:
	if scene.cave_modal == null:
		return
	scene.cave_modal.open()
