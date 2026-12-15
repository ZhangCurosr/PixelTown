## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: outpost. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")
const PopulationApi = preload("res://modules/population/population_api.gd")


# ============================================================================
# Card 15: First Outpost, Daily Simulation, Two-Way Shipments & Transfers
# ============================================================================

static func _hydrate_outpost_from_data(scene: TownScene, data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("outpost") is Dictionary:
			scene.outpost_state = Outpost.sanitize_state(exts["outpost"] as Dictionary)
		else:
			scene.outpost_state = Outpost.make_default_state()
	else:
		scene.outpost_state = Outpost.make_default_state()

	# Keep next resident ID above any resident currently stationed at the outpost
	var orids: Array = []
	for r in scene.outpost_state.get("residents", []):
		if r is Dictionary:
			orids.append(int((r as Dictionary).get("resident_id", 0)))
	IdAllocator.raise_resident_floor(scene.people_state, orids)


static func _count_in_town_adults(scene: TownScene) -> int:
	var cnt: int = 0
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			if not v.is_child() and v.state != v.State.ON_EXPEDITION:
				cnt += 1
	return cnt


static func _is_villager_eligible_for_outpost(scene: TownScene, v: Node2D) -> bool:
	if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
		return false
	if v.is_child():
		return false
	if v.state == v.State.ON_EXPEDITION or bool(v.is_hiding) or v.state == v.State.HIDING:
		return false
	if int(v.carry_amount) > 0 or not str(v.carry_type).is_empty():
		return false
	var rid: int = int(v.resident_id)
	if rid <= 0:
		return false
	if Households.get_partner_rid(scene.family_state, rid) > 0:
		return false
	for cid_v in (scene.family_state.get("children", {}) as Dictionary).get(str(rid), []):
		var cid: int = int(cid_v)
		if cid > 0 and not Households.is_adult(scene.family_state, cid, scene.total_days_survived):
			return false
	return true


## Returns live main-town villagers meeting all 15-B/15-E outpost transfer eligibility rules.
static func get_eligible_outpost_transfer_villagers(scene: TownScene) -> Array[Node2D]:
	var out: Array[Node2D] = []
	for v in scene.villagers:
		if _is_villager_eligible_for_outpost(scene, v):
			out.append(v)
	return out


## Read-only founding quote evaluating rank, neighbor contact, adult counts, and stocks without mutating anything.
static func get_outpost_founding_quote(scene: TownScene) -> Dictionary:
	if scene.outpost_state.is_empty():
		scene.outpost_state = Outpost.make_default_state()
	var total_adults: int = _count_in_town_adults(scene)
	var elig_cnt: int = get_eligible_outpost_transfer_villagers(scene).size()
	var met_cnt: int = scene.get_diplomacy_met_factions().size()
	return Outpost.get_founding_quote(scene.outpost_state, scene.resources, scene.noble_rank_index, met_cnt, total_adults, elig_cnt)


static func _snapshot_villager_for_outpost(scene: TownScene, v: Node2D) -> Dictionary:
	var xp_copy: Dictionary = {}
	for jk in v.job_xp.keys():
		xp_copy[str(jk)] = int(v.job_xp[jk])
	return {
		"resident_id": int(v.resident_id),
		"name": str(v.villager_name),
		"trait_id": str(v.trait_id),
		"talent_id": str(v.talent_id),
		"affinity": int(v.affinity),
		"gifts_today": int(v.gifts_today),
		"job_xp": xp_copy,
		"birth_day": int(v.birth_day),
		"appearance_variant": int(v.appearance_variant),
		"moved_day": scene.total_days_survived,
	}


static func _detach_villager_to_outpost(scene: TownScene, v: Node2D) -> Dictionary:
	var snap: Dictionary = _snapshot_villager_for_outpost(scene, v)
	var rid: int = int(v.resident_id)
	scene._clear_assignment_for_resident(rid)
	if bool(scene.pet_state.get("exists", false)) and int(scene.pet_state.get("companion_rid", 0)) == rid:
		scene.pet_state["companion_rid"] = 0
		scene._sync_cat_node_from_state()
	scene.villagers.erase(v)
	v.queue_free()
	scene._jobs_dirty = true
	return snap


## Founds the player's first outpost after full precondition validation; never calls on_villager_died.
static func found_outpost(scene: TownScene, outpost_name: String, route_id: String, chosen_rids: Array) -> Dictionary:
	if scene.outpost_state.is_empty():
		scene.outpost_state = Outpost.make_default_state()
	var tname: String = outpost_name.strip_edges()
	if tname.length() < 1 or tname.length() > Outpost.NAME_MAX_LEN:
		return {"ok": false, "reason": "分镇名称须为 1 至 %d 个字符" % Outpost.NAME_MAX_LEN}
	if not Outpost.ROUTES.has(route_id):
		return {"ok": false, "reason": "请选择农庄或矿镇路线"}
	if chosen_rids.size() != 2 or int(chosen_rids[0]) == int(chosen_rids[1]):
		return {"ok": false, "reason": "须选择 2 名不同的成年镇民出发"}

	var q: Dictionary = get_outpost_founding_quote(scene)
	if not bool(q.get("ok", false)):
		return {"ok": false, "reason": "；".join(q.get("reasons", ["条件尚不满足"]))}

	var v1: Node2D = scene.get_villager_by_resident_id(int(chosen_rids[0]))
	var v2: Node2D = scene.get_villager_by_resident_id(int(chosen_rids[1]))
	if not _is_villager_eligible_for_outpost(scene, v1) or not _is_villager_eligible_for_outpost(scene, v2):
		return {"ok": false, "reason": "所选镇民不满足分镇派遣条件"}
	if (_count_in_town_adults(scene) - 2) < Outpost.MIN_MAIN_ADULTS_LEFT:
		return {"ok": false, "reason": "主镇须保留至少 %d 名成年人" % Outpost.MIN_MAIN_ADULTS_LEFT}

	var total_cost: Dictionary = q["total_cost"]
	if not scene._consume_resources(total_cost):
		return {"ok": false, "reason": "主镇物资扣除失败"}

	var s1: Dictionary = _detach_villager_to_outpost(scene, v1)
	var s2: Dictionary = _detach_villager_to_outpost(scene, v2)
	scene.outpost_state["exists"] = true
	scene.outpost_state["name"] = tname
	scene.outpost_state["route"] = route_id
	scene.outpost_state["founded_day"] = scene.total_days_survived
	scene.outpost_state["last_settled_day"] = scene.total_days_survived
	scene.outpost_state["stock"] = {"wood": 0, "stone": 0, "food": int(Outpost.INIT_TRANSFER["food"]), "water": int(Outpost.INIT_TRANSFER["water"]), "ore": 0}
	scene.outpost_state["residents"] = [s1, s2]
	scene.outpost_state["last_daily_note"] = "第 %d 天建镇成立，明日开始每日消费与生产" % scene.total_days_survived
	Outpost.append_ledger(scene.outpost_state, scene.total_days_survived, "found", "成立分镇【%s】，%s、%s 驻守（携 20 小麦 20 水）" % [tname, str(s1["name"]), str(s2["name"])], {"food": 20, "water": 20})
	scene._refresh_hud()
	scene._save_checkpoint()
	scene.show_alert("分镇【%s】正式建成！可在顶部「分镇」按钮管理运输与人员。" % tname, Color(0.55, 0.96, 0.72), 5.5)
	return {"ok": true, "message": "分镇【%s】建立成功！" % tname}


static func _settle_outpost_arrivals(scene: TownScene, cur_day: int) -> bool:
	if scene.outpost_state.is_empty() or not bool(scene.outpost_state.get("exists", false)):
		return false
	var res: Dictionary = ShipmentRules.process_arrivals(scene.outpost_state, scene.resources, scene.resource_cap, cur_day)
	var settled: Array = res.get("settled", [])
	var waiting: Array = res.get("waiting", [])
	for sb in settled:
		var dir_lbl: String = "主镇→分镇" if str(sb["dir"]) == "to_outpost" else "分镇→主镇"
		var rnote: String = "（退回返仓）" if bool(sb.get("returned", false)) else ""
		Outpost.append_ledger(scene.outpost_state, cur_day, "shipment_arrived", "批次 #%d 到货%s：%s %s x%d" % [
			int(sb["id"]), rnote, dir_lbl, GameData.get_resource_name(str(sb["item"])), int(sb["qty"])
		], {})
	for wb in waiting:
		Outpost.append_ledger(scene.outpost_state, cur_day, "shipment_wait", "批次 #%d 目标仓满待卸：%s x%d" % [
			int(wb["id"]), GameData.get_resource_name(str(wb["item"])), int(wb["qty"])
		], {})
	return (not settled.is_empty()) or (not waiting.is_empty())


static func _settle_outpost_daily(scene: TownScene, cur_day: int) -> bool:
	if scene.outpost_state.is_empty() or not bool(scene.outpost_state.get("exists", false)):
		return false
	var res: Dictionary = Outpost.settle_daily(scene.outpost_state, cur_day)
	return bool(res.get("settled", false))


## Dispatches 1..20 units of wood/stone/food/water/ore between main town and outpost (arrives after 2 days).
static func dispatch_outpost_shipment(scene: TownScene, dir: String, item_id: String, qty: int) -> Dictionary:
	if scene.outpost_state.is_empty():
		scene.outpost_state = Outpost.make_default_state()
	var res: Dictionary = ShipmentRules.create_shipment(scene.outpost_state, dir, item_id, qty, scene.resources, scene.total_days_survived)
	if not bool(res.get("ok", false)):
		return res
	var b: Dictionary = res["batch"]
	var dir_lbl: String = "主镇→分镇" if dir == "to_outpost" else "分镇→主镇"
	Outpost.append_ledger(scene.outpost_state, scene.total_days_survived, "shipment_send", "发出批次 #%d（%s）：%s x%d，预计第 %d 天到达" % [
		int(b["id"]), dir_lbl, GameData.get_resource_name(item_id), qty, int(b["arrive_day"])
	], {})
	scene._refresh_hud()
	scene._save_checkpoint()
	res["message"] = "已发出批次 #%d（%s x%d），将于第 %d 天到达！" % [int(b["id"]), GameData.get_resource_name(item_id), qty, int(b["arrive_day"])]
	return res


## Returns a waiting_unload batch back toward its original sender keeping batch ID and origin slot locked.
static func return_outpost_shipment(scene: TownScene, batch_id: int) -> Dictionary:
	if scene.outpost_state.is_empty():
		return {"ok": false, "reason": "尚未建立分镇"}
	var res: Dictionary = ShipmentRules.return_waiting_shipment(scene.outpost_state, batch_id, scene.total_days_survived)
	if not bool(res.get("ok", false)):
		return res
	var b: Dictionary = res["batch"]
	Outpost.append_ledger(scene.outpost_state, scene.total_days_survived, "shipment_return", "批次 #%d 已发起退回（%s x%d，第 %d 天返抵）" % [
		batch_id, GameData.get_resource_name(str(b["item"])), int(b["qty"]), int(b["arrive_day"])
	], {})
	scene._refresh_hud()
	scene._save_checkpoint()
	res["message"] = "批次 #%d 已退回原仓库，预计第 %d 天到达！" % [batch_id, int(b["arrive_day"])]
	return res


## Transfers one eligible adult villager from main town to outpost (cap 4, keeping >=2 main adults).
static func transfer_villager_to_outpost(scene: TownScene, rid: int) -> Dictionary:
	if scene.outpost_state.is_empty() or not bool(scene.outpost_state.get("exists", false)):
		return {"ok": false, "reason": "尚未建立分镇"}
	var o_res: Array = scene.outpost_state.get("residents", [])
	if o_res.size() >= Outpost.MAX_OUTPOST_POP:
		return {"ok": false, "reason": "分镇人口已达上限（%d 人）" % Outpost.MAX_OUTPOST_POP}
	if (_count_in_town_adults(scene) - 1) < Outpost.MIN_MAIN_ADULTS_LEFT:
		return {"ok": false, "reason": "主镇须保留至少 %d 名成年人" % Outpost.MIN_MAIN_ADULTS_LEFT}
	var v: Node2D = scene.get_villager_by_resident_id(rid)
	if not _is_villager_eligible_for_outpost(scene, v):
		return {"ok": false, "reason": "该镇民不满足派遣条件"}
	var snap: Dictionary = _detach_villager_to_outpost(scene, v)
	o_res.append(snap)
	scene.outpost_state["residents"] = o_res
	Outpost.append_ledger(scene.outpost_state, scene.total_days_survived, "resident_in", "调派 #%d %s 前往分镇驻守" % [rid, str(snap["name"])], {})
	scene._refresh_hud()
	scene._save_checkpoint()
	return {"ok": true, "message": "已将 #%d %s 调往分镇！" % [rid, str(snap["name"])]}


## Recalls one resident from outpost back to main town preserving resident_id, XP, traits, gifts_today & family.
static func recall_villager_from_outpost(scene: TownScene, rid: int) -> Dictionary:
	if scene.outpost_state.is_empty() or not bool(scene.outpost_state.get("exists", false)):
		return {"ok": false, "reason": "尚未建立分镇"}
	if scene.villagers.size() >= scene.get_pop_cap():
		return {"ok": false, "reason": "主镇人口已满，无法接回驻民"}
	var o_res: Array = scene.outpost_state.get("residents", [])
	if o_res.size() <= Outpost.MIN_OUTPOST_POP_LEFT:
		return {"ok": false, "reason": "分镇须保留至少 %d 名驻民" % Outpost.MIN_OUTPOST_POP_LEFT}

	var found_idx: int = -1
	var snap: Dictionary = {}
	for i in range(o_res.size()):
		if o_res[i] is Dictionary and int((o_res[i] as Dictionary).get("resident_id", 0)) == rid:
			found_idx = i
			snap = o_res[i]
			break
	if found_idx == -1:
		return {"ok": false, "reason": "分镇中未找到居民 #%d" % rid}

	o_res.remove_at(found_idx)
	scene.outpost_state["residents"] = o_res
	var dx: float = scene.rng_streams.randf_range_stream("residents", -36.0, 36.0) if scene.rng_streams != null else randf_range(-36.0, 36.0)
	var dy: float = scene.rng_streams.randf_range_stream("residents", 18.0, 48.0) if scene.rng_streams != null else randf_range(18.0, 48.0)
	var spawn_pos: Vector2 = scene.get_town_center_pos() + Vector2(dx, dy)
	var vnode: Node2D = scene._spawn_villager(
		str(snap.get("name", "")),
		spawn_pos,
		str(snap.get("trait_id", "")),
		int(snap.get("affinity", 0)),
		rid,
		str(snap.get("talent_id", "")),
		snap.get("job_xp", {}),
		int(snap.get("birth_day", -1))
	)
	vnode.gifts_today = clampi(int(snap.get("gifts_today", 0)), 0, 2)
	if snap.has("appearance_variant"):
		vnode.appearance_variant = int(snap["appearance_variant"])
		vnode._refresh_appearance()
	Outpost.append_ledger(scene.outpost_state, scene.total_days_survived, "resident_out", "接回 #%d %s 返回主镇" % [rid, str(snap.get("name", ""))], {})
	scene._refresh_hud()
	scene._save_checkpoint()
	return {"ok": true, "message": "已将 #%d %s 接回主镇！" % [rid, str(snap.get("name", ""))]}


## Returns standardized L3 LOD handoff records for all outpost residents.
static func get_outpost_handoff_records(scene: TownScene) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var settled_day: int = int(scene.outpost_state.get("last_settled_day", 0))
	var route_id: String = str(scene.outpost_state.get("route", ""))
	for r_v in scene.outpost_state.get("residents", []):
		if not (r_v is Dictionary):
			continue
		var r: Dictionary = r_v
		out.append(PopulationApi.build_lod_handoff(
			int(r.get("resident_id", 0)),
			PopulationApi.LOD_L3_OUTPOST,
			settled_day,
			{"outpost_route": route_id},
			"",
			0,
			"OUTPOST_DAILY",
			-1,
			0.0
		))
	return out


static func open_outpost_modal(scene: TownScene) -> void:
	if scene.outpost_modal == null:
		return
	scene.outpost_modal.open()
