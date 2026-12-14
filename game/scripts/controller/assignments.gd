## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: assignments. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const ProductionApi = preload("res://modules/production/production_api.gd")


# --- Villager Profession, Assignment & Mastery Helpers (02-A..02-E) ---

static func _find_building_by_cell_and_type(scene: TownScene, cell: Vector2i, btype: String) -> int:
	var occ: int = int(scene.occupancy.get(cell, 0))
	if occ > 0 and scene.buildings.has(occ):
		if str(scene.buildings[occ]["type"]) == btype:
			return occ
	for bid in scene.buildings.keys():
		var b: Dictionary = scene.buildings[bid]
		if (b["cell"] as Vector2i) == cell and str(b["type"]) == btype:
			return int(bid)
	return -1


static func _clear_assignment_for_building(scene: TownScene, cell: Vector2i, btype: String) -> void:
	var assigns: Array = scene.people_state.get("assignments", [])
	var kept: Array = []
	var changed: bool = false
	for item in assigns:
		if item is Dictionary and int(item.get("cx", 0)) == cell.x and int(item.get("cy", 0)) == cell.y and str(item.get("type", "")) == btype:
			changed = true
			continue
		kept.append(item)
	if changed:
		scene.people_state["assignments"] = kept
		scene._jobs_dirty = true


static func _clear_assignment_for_resident(scene: TownScene, rid: int) -> void:
	if rid <= 0:
		return
	var assigns: Array = scene.people_state.get("assignments", [])
	var kept: Array = []
	var changed: bool = false
	for item in assigns:
		if item is Dictionary and int(item.get("resident_id", 0)) == rid:
			changed = true
			continue
		kept.append(item)
	if changed:
		scene.people_state["assignments"] = kept
		scene._jobs_dirty = true


static func get_villager_by_resident_id(scene: TownScene, rid: int) -> Node2D:
	if rid <= 0:
		return null
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and int(v.resident_id) == rid:
			return v
	return null


static func get_building_assignment_resident_id(scene: TownScene, bid: int) -> int:
	if not scene.buildings.has(bid):
		return 0
	var b: Dictionary = scene.buildings[bid]
	var cell: Vector2i = b["cell"]
	var btype: String = str(b["type"])
	for item in scene.people_state.get("assignments", []):
		if item is Dictionary and int(item.get("cx", 0)) == cell.x and int(item.get("cy", 0)) == cell.y and str(item.get("type", "")) == btype:
			return int(item.get("resident_id", 0))
	return 0


static func get_resident_assignment_building_id(scene: TownScene, rid: int) -> int:
	if rid <= 0:
		return -1
	for item in scene.people_state.get("assignments", []):
		if item is Dictionary and int(item.get("resident_id", 0)) == rid:
			return _find_building_by_cell_and_type(scene, Vector2i(int(item.get("cx", 0)), int(item.get("cy", 0))), str(item.get("type", "")))
	return -1


static func get_building_worker(scene: TownScene, bid: int) -> Node2D:
	if not scene.buildings.has(bid):
		return null
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and int(v.job_building_id) == bid:
			return v
	return null


static func get_worker_duty_status(v: Node2D) -> Dictionary:
	if v == null or not is_instance_valid(v):
		return {"on_duty": false, "reason": "空岗"}
	if bool(v.is_dead):
		return {"on_duty": false, "reason": "已阵亡"}
	if int(v.state) == int(v.State.ON_EXPEDITION):
		return {"on_duty": false, "reason": "外出探险中"}
	if bool(v.is_hiding) or int(v.state) == int(v.State.HIDING):
		return {"on_duty": false, "reason": "避难躲藏中"}
	if int(v.state) == int(v.State.FLEEING):
		return {"on_duty": false, "reason": "躲避敌袭中"}
	if int(v.state) == int(v.State.STRIKING):
		return {"on_duty": false, "reason": "罢工中"}
	return {"on_duty": true, "reason": "在岗"}


static func get_building_production_speed_info(scene: TownScene, bid: int) -> Dictionary:
	return production_info(scene, bid, get_building_worker(scene, bid))


## Keep the first live worker per building, matching get_building_worker in roster order.
## Only valid for the current synchronous production pass after jobs have been assigned.
static func index_workers(villagers: Array[Node2D]) -> Dictionary:
	var workers := {}
	for v in villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var bid := int(v.job_building_id)
		if not workers.has(bid):
			workers[bid] = v
	return workers


## Morale and rank/tech factors shared by the production tick and the inspector display.
static func get_production_speed_context(scene: TownScene) -> Dictionary:
	var morale_mult: float = scene.get_happiness_work_mult()
	if scene.celebration_buff_timer > 0.0:
		morale_mult += 0.25
	var rank_def: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	var tech_mult: float = 1.0 + float(rank_def.get("prod_mult", 0.0))
	if scene.has_tech("tech_efficiency"):
		tech_mult += 0.25
	if scene.has_tech("tech_frontier_prosperity"):
		tech_mult += 0.20
	return {"morale_mult": morale_mult, "tech_mult": tech_mult}


## Irrigation speed bonus; farms add their off-season penalty in production_factors.
static func get_building_extra_speed_mult(b: Dictionary) -> float:
	var btype: String = str(b.get("type", ""))
	if (btype == "farm" or btype == "orchard") and bool(b.get("is_irrigated", false)):
		return 1.35
	return 1.0


## Use the same live duty and multiplier rules for inspection and production.
static func production_info(scene: TownScene, bid: int, worker: Node2D) -> Dictionary:
	if not scene.buildings.has(bid):
		return {"mult": 1.0, "total_mult": 1.0, "worker": null, "on_duty": false, "reason": "空岗", "talent_name": "", "talent_bonus": 0.0, "mastery_title": "", "mastery_bonus": 0.0, "batches": 0, "is_manual": false, "worker_mult": 1.0, "neighborhood_mult": 1.0, "policy_mult": 1.0}
	var info := production_factors(scene, bid, worker, get_production_speed_context(scene))
	info["is_manual"] = get_building_assignment_resident_id(scene, bid) > 0
	var btype: String = str(scene.buildings[bid]["type"])
	var talent: String = str(worker.talent_id) if worker != null else ""
	var mastery: Dictionary = ProfessionRules.get_mastery_info(info["batches"]) if worker != null else {}
	info["talent_name"] = str(ProfessionRules.get_talent_def(talent).get("name", "无")) if worker != null else ""
	info["talent_bonus"] = ProfessionRules.get_talent_bonus(talent, btype) if worker != null else 0.0
	info["mastery_title"] = str(mastery.get("title", ""))
	info["mastery_bonus"] = float(mastery.get("bonus", 0.0))
	return info


## Calculate only live factors during a production pass, sharing town-wide bonuses.
static func production_factors(scene: TownScene, bid: int, worker: Node2D, ctx: Dictionary) -> Dictionary:
	var b: Dictionary = scene.buildings[bid]
	var btype: String = str(b["type"])
	var extra_mult: float = get_building_extra_speed_mult(b)
	if btype == "farm":
		var cid: String = str(b.get("crop_id", GameData.get_default_crop_for_season(scene.season_index)))
		if not GameData.is_crop_suited_for_season(cid, scene.season_index):
			# Unsuited crops crawl at 0.35x, and winter freezes them completely.
			extra_mult = 0.0 if scene.season_index == 3 else extra_mult * 0.35
	var nb_info: Dictionary = scene.get_building_neighborhood_info(bid)
	var nb_mult: float = float(nb_info.get("prod_mult", 1.0))
	var pol_mult: float = scene.get_policy_prod_mult(btype)
	var duty: Dictionary = get_worker_duty_status(worker) if worker != null else {"on_duty": false, "reason": "空岗"}
	var on_duty: bool = bool(duty["on_duty"])
	var tid: String = str(worker.talent_id) if worker != null else ""
	var batches: int = int(worker.job_xp.get(btype, 0)) if worker != null else 0
	var worker_mult: float = ProfessionRules.compute_worker_speed_mult(tid, btype, batches) if on_duty else 1.0
	var mult: float = worker_mult * nb_mult * pol_mult
	var total_mult: float = ProductionApi.compute_effective_mult({
		"worker_mult": worker_mult,
		"neighborhood_mult": nb_mult,
		"policy_mult": pol_mult,
		"morale_mult": float(ctx["morale_mult"]),
		"tech_mult": float(ctx["tech_mult"]),
		"extra_speed": extra_mult,
	})
	return {
		"mult": mult,
		"total_mult": total_mult,
		"worker": worker,
		"on_duty": on_duty,
		"reason": str(duty["reason"]),
		"batches": batches,
		"worker_mult": worker_mult,
		"neighborhood_mult": nb_mult,
		"policy_mult": pol_mult,
	}


static func assign_villager_to_building(scene: TownScene, rid: int, bid: int, confirm_replace: bool = false) -> Dictionary:
	if not scene.buildings.has(bid):
		return {"ok": false, "needs_confirm": false, "reason": "目标建筑不存在"}
	var b: Dictionary = scene.buildings[bid]
	var btype: String = str(b["type"])
	if not ProfessionRules.is_tracked_job(btype):
		return {"ok": false, "needs_confirm": false, "reason": "该建筑不支持指定岗位"}
	var v: Node2D = get_villager_by_resident_id(scene, rid)
	if v == null:
		return {"ok": false, "needs_confirm": false, "reason": "镇民不存在"}
	if v.is_child():
		return {"ok": false, "needs_confirm": false, "reason": "孩童尚未成年，无法指派工作岗位"}

	var current_holder_rid: int = get_building_assignment_resident_id(scene, bid)
	var current_worker: Node2D = get_building_worker(scene, bid)
	var prev_bid: int = get_resident_assignment_building_id(scene, rid)
	if current_holder_rid == rid:
		return {"ok": true, "needs_confirm": false, "reason": ""}

	if not confirm_replace:
		var conflicts: Array[String] = []
		if current_holder_rid > 0:
			var holder_v: Node2D = get_villager_by_resident_id(scene, current_holder_rid)
			var hname: String = str(holder_v.villager_name) if holder_v != null else "#%d" % current_holder_rid
			conflicts.append("原任：#%d %s" % [current_holder_rid, hname])
		elif current_worker != null and int(current_worker.resident_id) != rid:
			conflicts.append("当前在岗：#%d %s" % [int(current_worker.resident_id), str(current_worker.villager_name)])
		if prev_bid != -1 and prev_bid != bid and scene.buildings.has(prev_bid):
			var pbtype: String = str(scene.buildings[prev_bid]["type"])
			conflicts.append("#%d %s 将离开原指定【%s】" % [rid, str(v.villager_name), ProfessionRules.get_job_display_name(pbtype)])
		if not conflicts.is_empty():
			scene._pending_assign_rid = rid
			if scene.insp_assign_confirm_box != null and scene.insp_assign_confirm_lbl != null:
				scene.insp_assign_confirm_lbl.text = "%s，确认替换？" % "；".join(conflicts)
				scene.insp_assign_confirm_box.visible = true
			return {"ok": false, "needs_confirm": true, "reason": "；".join(conflicts)}

	_clear_assignment_for_resident(scene, rid)
	_clear_assignment_for_building(scene, b["cell"], btype)
	var assigns: Array = scene.people_state.get("assignments", [])
	assigns.append({
		"cx": (b["cell"] as Vector2i).x,
		"cy": (b["cell"] as Vector2i).y,
		"type": btype,
		"resident_id": rid,
	})
	scene.people_state["assignments"] = assigns
	scene._pending_assign_rid = -1
	scene._insp_assign_picker_open = false
	if scene.insp_assign_confirm_box != null:
		scene.insp_assign_confirm_box.visible = false
	if scene.insp_assign_picker_vb != null:
		scene.insp_assign_picker_vb.visible = false
	scene._sync_villager_jobs()
	scene._refresh_inspector()
	scene._save_checkpoint()
	return {"ok": true, "needs_confirm": false, "reason": ""}


static func clear_building_assignment(scene: TownScene, bid: int) -> void:
	if not scene.buildings.has(bid):
		return
	var b: Dictionary = scene.buildings[bid]
	_clear_assignment_for_building(scene, b["cell"], str(b["type"]))
	scene._pending_assign_rid = -1
	scene._insp_assign_picker_open = false
	if scene.insp_assign_confirm_box != null:
		scene.insp_assign_confirm_box.visible = false
	if scene.insp_assign_picker_vb != null:
		scene.insp_assign_picker_vb.visible = false
	scene._sync_villager_jobs()
	scene._refresh_inspector()
	scene._save_checkpoint()


static func _on_toggle_assign_picker(scene: TownScene) -> void:
	scene._insp_assign_picker_open = not scene._insp_assign_picker_open
	scene._pending_assign_rid = -1
	if scene.insp_assign_confirm_box != null:
		scene.insp_assign_confirm_box.visible = false
	if scene.insp_assign_picker_vb != null:
		scene.insp_assign_picker_vb.visible = scene._insp_assign_picker_open
		if scene._insp_assign_picker_open:
			_rebuild_assign_picker(scene, scene.selected_building_id)


static func _rebuild_assign_picker(scene: TownScene, bid: int) -> void:
	if scene.insp_assign_picker_vb == null or not scene.buildings.has(bid):
		return
	for child in scene.insp_assign_picker_vb.get_children():
		child.queue_free()
	var btype: String = str(scene.buildings[bid]["type"])
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var rid: int = int(v.resident_id)
		var tdef: Dictionary = ProfessionRules.get_talent_def(str(v.talent_id))
		var t_match: String = "★" if str(tdef.get("job", "")) == btype else ""
		var minfo: Dictionary = ProfessionRules.get_mastery_info(int(v.job_xp.get(btype, 0)))
		var cur_tag: String = v.get_job_title()
		var btn := Button.new()
		btn.text = "#%d %s %s%s · %s (%s)" % [rid, str(v.villager_name), t_match, str(tdef.get("name", "")), str(minfo["title"]), cur_tag]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.focus_mode = Control.FOCUS_NONE
		btn.add_theme_font_size_override("font_size", 11)
		UITheme.style_button(btn, "hud_btn")
		btn.pressed.connect(func() -> void:
			assign_villager_to_building(scene, rid, bid, false)
		)
		scene.insp_assign_picker_vb.add_child(btn)


static func _refresh_inspector_worker_section(scene: TownScene, bid: int, btype: String) -> void:
	if scene.insp_assign_box == null:
		return
	if not ProfessionRules.is_tracked_job(btype):
		scene.insp_assign_box.visible = false
		return
	scene.insp_assign_box.visible = true
	var info: Dictionary = get_building_production_speed_info(scene, bid)
	var worker: Variant = info.get("worker", null)
	var is_manual: bool = bool(info.get("is_manual", false))
	var tag_mode: String = "指定" if is_manual else "自动"
	if worker is Node2D and is_instance_valid(worker):
		var wn: Node2D = worker as Node2D
		var duty_str: String = str(info.get("reason", "在岗"))
		scene.insp_worker_line1.text = "当班[%s]：#%d %s（%s）" % [tag_mode, int(wn.resident_id), str(wn.villager_name), duty_str]
		var tname: String = str(info.get("talent_name", "无"))
		var t_pct: int = int(round(float(info.get("talent_bonus", 0.0)) * 100.0))
		var m_title: String = str(info.get("mastery_title", "学徒"))
		var m_pct: int = int(round(float(info.get("mastery_bonus", 0.0)) * 100.0))
		var batches: int = int(info.get("batches", 0))
		var m_desc: String = "大师(已满级+%d%%)" % m_pct if m_title == "大师" else "%s(+%d%%,%d批)" % [m_title, m_pct, batches]
		scene.insp_worker_line2.text = "天赋：%s(+%d%%) · %s · 岗位倍率×%.2f · 总产速×%.2f" % [tname, t_pct, m_desc, float(info.get("mult", 1.0)), float(info.get("total_mult", 1.0))]
	else:
		scene.insp_worker_line1.text = "当班[空岗]：无人值守（保留原产速）"
		scene.insp_worker_line2.text = "天赋：无 · 熟练度：无 · 岗位倍率×%.2f · 总产速×%.2f" % [float(info.get("mult", 1.0)), float(info.get("total_mult", 1.0))]
	if scene.insp_auto_assign_btn != null:
		scene.insp_auto_assign_btn.disabled = not is_manual
