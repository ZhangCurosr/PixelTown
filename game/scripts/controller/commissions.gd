## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: commissions. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


static func _generate_one_commission(scene: TownScene, exclude_items: Array[String]) -> Dictionary:
	var vname := "小禾"
	var living: Array[Node2D] = []
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			living.append(v)
	if not living.is_empty():
		var chosen_v: Node2D = living[randi() % living.size()]
		vname = str(chosen_v.villager_name)

	# Mix of current-season specialty crops + everyday town goods
	var pool: Array[String] = []
	for cid in GameData.SEASONAL_CROP_ORDER:
		if GameData.is_crop_suited_for_season(cid, scene.season_index):
			pool.append(cid)
			pool.append(cid) # Higher weight for in-season specialty crops
	pool.append_array(["ration", "ale", "fruit", "clothes", "flour", "wood", "stone"])

	var filtered: Array[String] = []
	for p in pool:
		if not exclude_items.has(p):
			filtered.append(p)
	if filtered.is_empty():
		filtered = pool

	var req_item: String = filtered[randi() % filtered.size()]
	var is_crop := GameData.SEASONAL_CROPS.has(req_item)
	var req_amt := randi_range(3, 5) if is_crop else (randi_range(8, 14) if req_item in ["wood", "stone"] else randi_range(2, 4))
	var rew_gold := req_amt * (int(GameData.SEASONAL_CROPS[req_item]["sell_gold"]) + 4) if is_crop else (26 + req_amt * 5)
	var rew_aff := randi_range(48, 68)
	var rew_mor := randi_range(4, 7)
	var iname := GameData.get_item_name(req_item)
	var title := "急需 %d 份%s" % [req_amt, iname]
	var desc := "「最近正在筹备%s储备，能否帮忙筹集 %d 份%s？定有重谢！」" % [str(GameData.SEASONS[scene.season_index]["name"]), req_amt, iname]

	var cid_num := scene.next_commission_id
	scene.next_commission_id += 1
	return {
		"id": cid_num,
		"villager_name": vname,
		"title": title,
		"desc": desc,
		"req_item": req_item,
		"req_amount": req_amt,
		"reward_gold": rew_gold,
		"reward_affinity": rew_aff,
		"reward_morale": rew_mor,
		"days_left": randi_range(3, 5),
	}


static func _ensure_commissions(scene: TownScene) -> void:
	while scene.active_commissions.size() < 3:
		var used: Array[String] = []
		for c in scene.active_commissions:
			used.append(str(c.get("req_item", "")))
		scene.active_commissions.append(_generate_one_commission(scene, used))


static func count_ready_commissions(scene: TownScene) -> int:
	var cnt := 0
	for c in scene.active_commissions:
		if scene.get_item_count(str(c.get("req_item", ""))) >= int(c.get("req_amount", 1)):
			cnt += 1
	return cnt


static func complete_commission(scene: TownScene, comm_id: int) -> bool:
	var idx := -1
	for i in range(scene.active_commissions.size()):
		if int(scene.active_commissions[i].get("id", -1)) == comm_id:
			idx = i
			break
	if idx == -1:
		return false
	var comm: Dictionary = scene.active_commissions[idx]
	var req_item := str(comm["req_item"])
	var req_amt := int(comm["req_amount"])
	if not scene.consume_item(req_item, req_amt):
		scene.show_alert("委托所需【%s】数量不足！" % GameData.get_item_name(req_item), Color(1.0, 0.55, 0.35), 2.5)
		return false

	var rgold := int(comm["reward_gold"])
	var raff := int(comm["reward_affinity"])
	var rmor := float(comm["reward_morale"])
	var vname := str(comm["villager_name"])
	scene.add_resource("gold", rgold, scene.get_town_center_pos() + Vector2(0, -24))
	scene.adjust_morale(rmor)

	# Award affinity to the requesting villager
	for v in scene.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and str(v.villager_name) == vname:
			v.add_affinity(raff)
			scene._spawn_heart_particles(v.position, 8, Color(1.0, 0.52, 0.72))
			scene._spawn_floating_text("委托完成 ♥+%d!" % raff, v.position + Vector2(0, -34), Color(1.0, 0.72, 0.86))
			break

	scene.active_commissions.remove_at(idx)
	_ensure_commissions(scene)
	SfxManager.play_sfx("celebrate", 0.05, -2.0)
	scene.show_alert("完成【%s】的委托！获得 +%d 金币、+%d 好感、+%d 幸福度！" % [vname, rgold, raff, int(rmor)], Color(0.58, 0.98, 0.70), 4.5)
	scene._refresh_hud()
	scene._save_checkpoint()
	return true


static func refresh_commissions_paid(scene: TownScene) -> bool:
	if not scene._consume_resources({"gold": 5}):
		scene.show_alert("刷新委托需要 5 金币！", Color(1.0, 0.55, 0.35), 2.5)
		return false
	scene.active_commissions.clear()
	_ensure_commissions(scene)
	SfxManager.play_sfx("click", 0.04, -2.0)
	scene.show_alert("告示牌已张贴 3 项全新镇民委托！", Color(1.0, 0.90, 0.48), 3.0)
	scene._refresh_hud()
	return true


static func _on_new_day_pastoral(scene: TownScene) -> void:
	# 1. Reset daily gift limit & roll thank-you gifts from high-bond villagers (>= 2 hearts)
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		v.gifts_today = 0
	if scene.outpost_state is Dictionary and scene.outpost_state.get("residents") is Array:
		for ores in scene.outpost_state["residents"]:
			if ores is Dictionary:
				(ores as Dictionary)["gifts_today"] = 0
	var thank_given := false
	for v in scene.villagers:
		if not is_instance_valid(v) or v.is_queued_for_deletion() or bool(v.is_dead):
			continue
		var blv: int = v.get_bond_level()
		if not thank_given and blv >= 2 and randf() < float(blv) * 0.14:
			thank_given = true
			var roll := randi() % 3
			if roll == 0:
				scene.add_resource("gold", 5 + blv * 2, v.position)
				scene.show_alert("挚友回礼：【%s】(♥%d) 感谢你的关照，赠予小镇 +%d 金币！" % [str(v.villager_name), blv, 5 + blv * 2], Color(1.0, 0.86, 0.56), 4.5)
			elif roll == 1:
				var scrop := GameData.get_default_crop_for_season(scene.season_index)
				scene.add_specialty_crop(scrop, 2, v.position)
				scene.show_alert("挚友回礼：【%s】(♥%d) 悄悄送来了 2 份【%s】！" % [str(v.villager_name), blv, GameData.get_item_name(scrop)], Color(1.0, 0.78, 0.88), 4.5)
			else:
				scene.add_resource("ration", 2, v.position)
				scene.show_alert("挚友回礼：【%s】(♥%d) 亲手烘烤了 2 份精制面包送入仓库！" % [str(v.villager_name), blv], Color(1.0, 0.88, 0.58), 4.5)
			scene._spawn_heart_particles(v.position, 6, Color(1.0, 0.56, 0.74))

	# 2. Age & rotate town commissions
	var ci := scene.active_commissions.size() - 1
	while ci >= 0:
		scene.active_commissions[ci]["days_left"] = int(scene.active_commissions[ci].get("days_left", 1)) - 1
		if int(scene.active_commissions[ci]["days_left"]) <= 0:
			scene.active_commissions.remove_at(ci)
		ci -= 1
	_ensure_commissions(scene)
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.refresh()


static func _open_pastoral_modal(scene: TownScene, tab_idx: int = 0, focus_villager: Node2D = null) -> void:
	if scene.pastoral_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
		scene.tech_tree_modal.close()
	if scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open():
		scene.hero_garrison_modal.close()
	if scene.expedition_modal != null:
		scene.expedition_modal.visible = false
	if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
		scene.caravan_market_modal.close()
	if scene.noble_rank_modal != null and scene.noble_rank_modal.is_open():
		scene.noble_rank_modal.close()
	if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
		scene.event_inbox_modal.close()
	scene.pastoral_modal.open(tab_idx, focus_villager)
