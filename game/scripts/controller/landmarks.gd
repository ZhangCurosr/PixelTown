## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: landmarks. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const ExplorationApi = preload("res://modules/exploration/exploration_api.gd")
const HistoryApi = preload("res://modules/history/history_api.gd")


# --- Landmarks & Frontier Ruins (05-A..05-E) ---

static func _reset_landmarks_state(scene: TownScene) -> void:
	for lm in scene.landmarks_by_id.values():
		_unmount_landmark_visual(lm)
	scene.landmarks_by_id.clear()
	scene.landmark_cell_index.clear()
	scene.chunk_landmark_ids.clear()
	scene.generated_landmark_chunks.clear()
	scene.first_village_info = {}


static func _is_landmark_cell_legal(scene: TownScene, cell: Vector2i) -> bool:
	var bt: int = scene.get_terrain_at(cell)
	if bt == 1 or bt == 3:
		return false
	if Landmarks.is_plaza_cell(cell):
		return false
	if scene.occupancy.has(cell) or scene.landmark_cell_index.has(cell):
		return false
	if not scene.surface_at(cell).is_empty():
		return false
	return true


static func _try_generate_chunk_landmark(scene: TownScene, cpos: Vector2i) -> void:
	if scene.generated_landmark_chunks.has(cpos):
		return
	scene.generated_landmark_chunks[cpos] = true
	if cpos == Vector2i.ZERO:
		return
	var cand: Dictionary = Landmarks.get_chunk_candidate_slots(scene.world_seed, cpos, GameData.CHUNK_SIZE)
	if cand.is_empty():
		return
	var ltype: String = str(cand["type"])
	var cells: Array = cand["cells"]
	for cell_v in cells:
		var cell: Vector2i = cell_v
		if _is_landmark_cell_legal(scene, cell):
			var lm_id: String = Landmarks.make_landmark_id(cpos, cell)
			_register_landmark(scene, {
				"id": lm_id,
				"type": ltype,
				"cell": cell,
				"chunk": cpos,
				"discovered": scene.is_cell_unlocked(cell) and not scene._suppress_landmark_alerts,
				"outcome": "",
				"surveyed": false,
				"pending_rewards": {},
				"is_first_village": false,
			})
			return


static func _ensure_first_village_if_needed(scene: TownScene) -> void:
	if not scene.first_village_info.is_empty():
		var fid: String = str(scene.first_village_info.get("id", ""))
		if scene.landmarks_by_id.has(fid):
			return
	for lm_id in scene.landmarks_by_id.keys():
		var lm: Dictionary = scene.landmarks_by_id[lm_id]
		if bool(lm.get("is_first_village", false)):
			scene.first_village_info = {"id": str(lm_id), "cx": (lm["cell"] as Vector2i).x, "cy": (lm["cell"] as Vector2i).y}
			return
	var cands: Array[Vector2i] = Landmarks.get_first_village_candidate_cells(scene.world_seed)
	for cell in cands:
		var cpos: Vector2i = scene._cell_to_chunk(cell)
		if not scene.chunks.has(cpos):
			scene._generate_chunk(cpos, true)
		if _is_landmark_cell_legal(scene, cell):
			var lm_id: String = Landmarks.make_landmark_id(cpos, cell)
			_register_landmark(scene, {
				"id": lm_id,
				"type": "old_village",
				"cell": cell,
				"chunk": cpos,
				"discovered": false,
				"outcome": "",
				"surveyed": false,
				"pending_rewards": {},
				"is_first_village": true,
			})
			scene.first_village_info = {"id": lm_id, "cx": cell.x, "cy": cell.y}
			return


static func _register_landmark(scene: TownScene, raw: Dictionary) -> void:
	var lm_id: String = str(raw.get("id", ""))
	var ltype: String = str(raw.get("type", ""))
	if lm_id.is_empty() or not Landmarks.is_valid_type(ltype):
		return
	var cell: Vector2i = raw["cell"]
	if scene.landmark_cell_index.has(cell):
		return
	var cpos: Vector2i = raw.get("chunk", scene._cell_to_chunk(cell))
	var entry: Dictionary = {
		"id": lm_id,
		"type": ltype,
		"cell": cell,
		"chunk": cpos,
		"world_pos": scene._cell_to_world(cell),
		"discovered": bool(raw.get("discovered", false)),
		"outcome": str(raw.get("outcome", "")),
		"surveyed": bool(raw.get("surveyed", false)),
		"pending_rewards": (raw.get("pending_rewards", {}) as Dictionary).duplicate(),
		"is_first_village": bool(raw.get("is_first_village", false)),
		"node": null,
		"sprite": null,
		"label": null,
	}
	scene.landmarks_by_id[lm_id] = entry
	scene.landmark_cell_index[cell] = lm_id
	if not scene.chunk_landmark_ids.has(cpos):
		scene.chunk_landmark_ids[cpos] = []
	var arr: Array = scene.chunk_landmark_ids[cpos]
	if not arr.has(lm_id):
		arr.append(lm_id)


static func _check_landmark_discoveries(scene: TownScene, emit_alerts: bool) -> void:
	for lm_id in scene.landmarks_by_id.keys():
		var lm: Dictionary = scene.landmarks_by_id[lm_id]
		if bool(lm.get("discovered", false)):
			continue
		var cell: Vector2i = lm["cell"]
		if scene.is_cell_unlocked(cell):
			lm["discovered"] = true
			if emit_alerts:
				var title: String = Landmarks.get_display_name(str(lm["type"]), str(lm.get("outcome", "")))
				scene.show_alert("拨开迷雾发现【%s】！点击该地标即可进行调查。" % title, Color(1.0, 0.86, 0.36), 4.0)
				scene._spawn_floating_text("发现：%s" % title, (lm["world_pos"] as Vector2) + Vector2(0, -34), Color(1.0, 0.90, 0.42))


static func _mount_landmark_visual(scene: TownScene, lm: Dictionary) -> void:
	var existing: Variant = lm.get("node")
	if existing != null and is_instance_valid(existing):
		_apply_landmark_visual_style(scene, lm)
		return
	if scene.entities_root == null:
		return

	var root := Node2D.new()
	root.position = lm["world_pos"]
	root.z_as_relative = false
	root.z_index = 2

	var spr := Sprite2D.new()
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.add_child(spr)

	var lbl := Label.new()
	lbl.position = Vector2(-42.0, -48.0)
	lbl.custom_minimum_size = Vector2(84.0, 0.0)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_constant_override("outline_size", 3)
	lbl.add_theme_color_override("font_outline_color", Color(0.06, 0.04, 0.02, 0.95))
	lbl.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	root.add_child(lbl)

	scene.entities_root.add_child(root)
	lm["node"] = root
	lm["sprite"] = spr
	lm["label"] = lbl
	_apply_landmark_visual_style(scene, lm)


static func _apply_landmark_visual_style(scene: TownScene, lm: Dictionary) -> void:
	var spr: Sprite2D = lm.get("sprite") as Sprite2D
	var lbl: Label = lm.get("label") as Label
	if spr == null or lbl == null:
		return
	var ltype: String = str(lm.get("type", ""))
	var outcome: String = str(lm.get("outcome", ""))
	var def: Dictionary = Landmarks.CATALOG.get(ltype, {})
	var spath: String = str(def.get("sprite", "res://assets/sprites/bld_house.png"))
	if outcome == "outpost" and ResourceLoader.exists("res://assets/sprites/bld_expedition.png"):
		spath = "res://assets/sprites/bld_expedition.png"
	var tex: Texture2D = null
	if scene._landmark_tex_cache.has(spath):
		tex = scene._landmark_tex_cache[spath]
	else:
		tex = load(spath)
		scene._landmark_tex_cache[spath] = tex
	spr.texture = tex
	if tex != null:
		var th: float = 46.0
		var h: float = maxf(1.0, float(tex.get_height()))
		var s: float = th / h
		spr.scale = Vector2(s, s)
		spr.offset = Vector2(0.0, -h * 0.14)

	if outcome.is_empty():
		spr.modulate = Color(0.86, 0.82, 0.72, 1.0)
		lbl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.44))
	elif outcome == "ruins":
		spr.modulate = Color(0.56, 0.54, 0.56, 0.90)
		lbl.add_theme_color_override("font_color", Color(0.76, 0.78, 0.84))
	elif outcome == "outpost":
		spr.modulate = Color(1.0, 0.98, 0.92, 1.0)
		lbl.add_theme_color_override("font_color", Color(0.56, 0.96, 0.78))
	else:
		spr.modulate = Color(0.76, 0.84, 0.86, 0.95)
		lbl.add_theme_color_override("font_color", Color(0.68, 0.92, 0.96))

	lbl.text = Landmarks.get_display_name(ltype, outcome)


static func _unmount_landmark_visual(lm: Dictionary) -> void:
	var n: Variant = lm.get("node")
	if n != null and is_instance_valid(n):
		(n as Node).queue_free()
	lm["node"] = null
	lm["sprite"] = null
	lm["label"] = null


## Opens the investigation modal for a discovered landmark ID.
static func open_landmark_modal(scene: TownScene, landmark_id: String) -> void:
	if scene.landmark_modal == null or not scene.landmarks_by_id.has(landmark_id):
		return
	var lm: Dictionary = scene.landmarks_by_id[landmark_id]
	if not scene.is_cell_unlocked(lm["cell"]):
		return
	if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
		scene.tech_tree_modal.close()
	if scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open():
		scene.hero_garrison_modal.close()
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.close()
	if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
		scene.noble_rank_modal.close()
	if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
		scene.caravan_market_modal.close()
	if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
		scene.event_inbox_modal.close()
	SfxManager.play_sfx("click", 0.04, -3.0)
	scene.landmark_modal.open(landmark_id)


## Resolves one mutually exclusive or one-time action on a frontier landmark.
static func resolve_landmark_action(scene: TownScene, landmark_id: String, action_id: String) -> Dictionary:
	if not scene.landmarks_by_id.has(landmark_id):
		return {"ok": false, "reason": "未找到该地标"}
	var lm: Dictionary = scene.landmarks_by_id[landmark_id]
	if not scene.is_cell_unlocked(lm["cell"]):
		return {"ok": false, "reason": "地标尚在迷雾之中"}
	if not str(lm.get("outcome", "")).is_empty():
		return {"ok": false, "reason": "该地标已完成抉择"}

	var acts: Array[Dictionary] = Landmarks.build_action_states(lm, scene.resources)
	var chosen: Dictionary = {}
	for act in acts:
		if str(act["id"]) == action_id:
			chosen = act
			break
	if chosen.is_empty():
		return {"ok": false, "reason": "未知地标指令"}
	if not bool(chosen.get("enabled", false)):
		return {"ok": false, "reason": str(chosen.get("reason", "资源不足"))}

	var cost: Dictionary = chosen.get("cost", {})
	if not cost.is_empty() and not scene._consume_resources(cost):
		return {"ok": false, "reason": "资源不足，未能扣款"}

	var new_outcome: String = str(chosen.get("outcome", ""))
	lm["outcome"] = new_outcome
	if new_outcome == "surveyed":
		lm["surveyed"] = true
	lm["discovered"] = true

	var reward: Dictionary = chosen.get("reward", {})
	var pending_r: Dictionary = lm.get("pending_rewards", {})
	var granted: Dictionary = {}
	var overflowed: Dictionary = {}
	var wpos: Vector2 = lm["world_pos"]
	for rk in reward.keys():
		var rkey: String = str(rk)
		var amt: int = int(reward[rk])
		if amt <= 0:
			continue
		if rkey == "gold" or rkey == "blueprint":
			scene.add_resource(rkey, amt, wpos)
			granted[rkey] = amt
		else:
			var cur: int = int(scene.resources.get(rkey, 0))
			var space: int = maxi(0, scene.resource_cap - cur)
			var give: int = mini(amt, space)
			var rem: int = amt - give
			if give > 0:
				scene.add_resource(rkey, give, wpos)
				granted[rkey] = give
			if rem > 0:
				pending_r[rkey] = int(pending_r.get(rkey, 0)) + rem
				overflowed[rkey] = rem
	lm["pending_rewards"] = pending_r

	var followup_ev: String = str(chosen.get("followup_event", ""))
	if not followup_ev.is_empty():
		var src_key: String = "%s:repair" % landmark_id
		schedule_followup_event(scene, src_key, followup_ev, scene.total_days_survived + 1, {"landmark_id": landmark_id})

	var lm_type: String = str(lm["type"])
	if CollectionCatalog.LANDMARK_DROPS.has(lm_type):
		if scene.collection_state.is_empty():
			scene.collection_state = CollectionCatalog.make_default_state()
		var migrated: Dictionary = scene.collection_state.get("migrated_landmarks", {})
		migrated[landmark_id] = true
		scene.collection_state["migrated_landmarks"] = migrated
		var col_id: String = str(CollectionCatalog.LANDMARK_DROPS[lm_type])
		var gres: Dictionary = CollectionCatalog.grant(scene.collection_state, col_id, 1, scene.total_days_survived)
		if bool(gres.get("ok", false)):
			var cname: String = str((CollectionCatalog.ITEMS[col_id] as Dictionary)["name"])
			scene.show_alert("旅途拾遗：获得藏品【%s】x1，可前往田园「博物展柜」捐赠！" % cname, Color(1.0, 0.88, 0.45), 5.0)

	var dfid: String = Diplomacy.get_faction_for_landmark(lm_type)
	if not dfid.is_empty():
		if scene.diplomacy_state.is_empty():
			scene.diplomacy_state = Diplomacy.make_default_state()
		if Diplomacy.mark_met(scene.diplomacy_state, dfid, scene.total_days_survived, true):
			var dname: String = str((Diplomacy.FACTIONS[dfid] as Dictionary)["name"])
			scene.show_alert("邻邦初识：已结识【%s】！可打开集市「邻邦外交」页查看详情。" % dname, Color(0.68, 0.96, 0.82), 5.0)
			scene._flush_queued_diplomacy_letters(scene.total_days_survived)

	_apply_landmark_visual_style(scene, lm)
	HistoryApi.record_discovery(scene.history_state, "landmark", "%s:%s" % [landmark_id, new_outcome], scene.total_days_survived, Landmarks.get_display_name(str(lm["type"]), new_outcome))
	if scene.world_renderer != null:
		scene.world_renderer.queue_redraw()
	scene._refresh_hud()
	scene._save_checkpoint()

	var msg: String = "已决定：%s" % Landmarks.get_display_name(str(lm["type"]), new_outcome)
	if not overflowed.is_empty():
		msg += "（部分物资因仓库已满，暂存于地标待领）"
	return {
		"ok": true,
		"outcome": new_outcome,
		"granted": granted,
		"pending_rewards": overflowed,
		"message": msg,
	}


## Transfers stored landmark overflow rewards into settlement stock up to resource_cap.
static func claim_landmark_rewards(scene: TownScene, landmark_id: String) -> Dictionary:
	if not scene.landmarks_by_id.has(landmark_id):
		return {}
	var lm: Dictionary = scene.landmarks_by_id[landmark_id]
	var pending_r: Dictionary = lm.get("pending_rewards", {})
	if not (pending_r is Dictionary) or pending_r.is_empty():
		return {}
	var res: Dictionary = ExplorationApi.claim_pending_rewards(pending_r, scene.resources, scene.resource_cap)
	var claimed: Dictionary = res.get("claimed", {})
	lm["pending_rewards"] = pending_r
	if not claimed.is_empty():
		var parts: Array[String] = []
		for rk in claimed.keys():
			parts.append("+%d%s" % [int(claimed[rk]), GameData.get_resource_name(str(rk))])
		scene._spawn_floating_text(" ".join(parts), lm["world_pos"], Color(0.68, 0.96, 0.72))
		HistoryApi.record_discovery(scene.history_state, "landmark_claim", landmark_id, scene.total_days_survived, "领取遗迹待领奖励：%s" % landmark_id)
		scene._refresh_hud()
		# During a day settlement the outer calendar step owns the single final write.
		if not scene.is_settling_new_day:
			scene._save_checkpoint()
	return claimed


## Schedules a deduplicated follow-up letter in Card 01's event queue by source_key.
static func schedule_followup_event(scene: TownScene, source_key: String, event_id: String, due_day: int, payload: Dictionary = {}) -> bool:
	if scene.event_state.is_empty():
		scene.event_state = scene._make_default_event_state(scene.total_days_survived, false)
	if not TownEvents.EVENTS.has(event_id):
		return false
	if not source_key.is_empty() and scene._has_event_source_key(source_key):
		return false
	var res_id: String = "lm_%s" % source_key
	if scene._has_scheduled_reservation(res_id) or scene._has_pending_reservation(res_id):
		return false
	var scheduled: Array = scene.event_state.get("scheduled", [])
	scheduled.append({
		"reservation_id": res_id,
		"event_id": event_id,
		"due_day": maxi(scene.total_days_survived + 1, due_day),
		"source_instance_id": 0,
		"source_key": source_key,
		"payload": payload.duplicate(true),
	})
	scene.event_state["scheduled"] = scheduled
	return true


## Read-only summary list of all active landmarks for downstream cards (11, 13, 14).
static func get_landmark_records(scene: TownScene) -> Array[Dictionary]:
	var keys: Array = scene.landmarks_by_id.keys()
	keys.sort()
	var out: Array[Dictionary] = []
	for k in keys:
		out.append(get_landmark_info(scene, str(k)))
	return out


## Read-only deep-copy query for one landmark ID.
static func get_landmark_info(scene: TownScene, landmark_id: String) -> Dictionary:
	if not scene.landmarks_by_id.has(landmark_id):
		return {}
	var lm: Dictionary = scene.landmarks_by_id[landmark_id]
	var c: Vector2i = lm["cell"]
	var out_str: String = str(lm.get("outcome", ""))
	return {
		"id": str(lm["id"]),
		"type": str(lm["type"]),
		"cell": c,
		"discovered": bool(lm.get("discovered", false)),
		"outcome": out_str,
		"surveyed": bool(lm.get("surveyed", false)),
		"resolved": not out_str.is_empty(),
		"pending_rewards": (lm.get("pending_rewards", {}) as Dictionary).duplicate(),
		"is_first_village": bool(lm.get("is_first_village", false)),
	}


static func _build_landmarks_save_dict(scene: TownScene) -> Dictionary:
	var rec_arr: Array = []
	var keys: Array = scene.landmarks_by_id.keys()
	keys.sort()
	for lm_id in keys:
		var lm: Dictionary = scene.landmarks_by_id[lm_id]
		var pr: Dictionary = lm.get("pending_rewards", {})
		var is_first: bool = bool(lm.get("is_first_village", false))
		var disc: bool = bool(lm.get("discovered", false))
		var out_str: String = str(lm.get("outcome", ""))
		if not is_first and not disc and out_str.is_empty() and pr.is_empty():
			continue
		var c: Vector2i = lm["cell"]
		var cp: Vector2i = lm["chunk"]
		var item: Dictionary = {
			"id": str(lm["id"]),
			"type": str(lm["type"]),
			"cx": c.x,
			"cy": c.y,
			"chunk_x": cp.x,
			"chunk_y": cp.y,
			"discovered": disc,
			"outcome": out_str,
			"surveyed": bool(lm.get("surveyed", false)),
		}
		if not pr.is_empty():
			item["pending_rewards"] = pr.duplicate()
		if is_first:
			item["is_first_village"] = true
		rec_arr.append(item)

	return {
		"first_village": scene.first_village_info.duplicate(),
		"records": rec_arr,
	}


static func _hydrate_landmarks_from_data(scene: TownScene, data: Dictionary) -> bool:
	if not (data.get("extensions") is Dictionary):
		return false
	var exts: Dictionary = data["extensions"]
	if not (exts.get("landmarks") is Dictionary):
		return false
	var raw: Dictionary = exts["landmarks"]
	if raw.get("first_village") is Dictionary and not (raw["first_village"] as Dictionary).is_empty():
		var fv: Dictionary = raw["first_village"]
		scene.first_village_info = {"id": str(fv.get("id", "")), "cx": int(fv.get("cx", 0)), "cy": int(fv.get("cy", 0))}

	if raw.get("records") is Array:
		for item in raw["records"]:
			if not (item is Dictionary):
				continue
			var lm_id: String = str(item.get("id", ""))
			var ltype: String = str(item.get("type", ""))
			if lm_id.is_empty() or not Landmarks.is_valid_type(ltype):
				continue
			var cell := Vector2i(int(item.get("cx", 0)), int(item.get("cy", 0)))
			var cpos := Vector2i(int(item.get("chunk_x", scene._cell_to_chunk(cell).x)), int(item.get("chunk_y", scene._cell_to_chunk(cell).y)))
			# Existing buildings in save take precedence over a conflicting landmark coordinate
			if int(scene.occupancy.get(cell, 0)) > 0:
				continue
			var is_first: bool = bool(item.get("is_first_village", false))
			if not is_first and cpos != Vector2i.ZERO:
				scene.generated_landmark_chunks[cpos] = true
			var pr_clean: Dictionary = {}
			if item.get("pending_rewards") is Dictionary:
				for rk in (item["pending_rewards"] as Dictionary).keys():
					var amt: int = int((item["pending_rewards"] as Dictionary)[rk])
					if amt > 0:
						pr_clean[str(rk)] = amt
			_register_landmark(scene, {
				"id": lm_id,
				"type": ltype,
				"cell": cell,
				"chunk": cpos,
				"discovered": bool(item.get("discovered", false)),
				"outcome": str(item.get("outcome", "")),
				"surveyed": bool(item.get("surveyed", false)),
				"pending_rewards": pr_clean,
				"is_first_village": is_first,
			})
	return true
