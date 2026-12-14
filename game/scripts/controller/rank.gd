## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: rank. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- Market Trading ---

# --- Territory Prestige & Noble Rank Progression ---

static func get_rank_prod_mult(scene: TownScene) -> float:
	var rdef: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	return 1.0 + float(rdef.get("prod_mult", 0.0))


static func get_rank_tax_mult(scene: TownScene) -> float:
	var rdef: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	return 1.0 + float(rdef.get("tax_mult", 0.0))


static func _sync_rank_territory_radius(scene: TownScene) -> void:
	var rdef: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	var target_r: float = 385.0 + float(rdef.get("radius_bonus", 0.0))
	for z in scene.territory_zones:
		if int(z.get("bid", 0)) == -1:
			z["radius"] = target_r
			scene._mark_territory_dirty()
			return
	scene.territory_zones.insert(0, {"pos": scene.get_town_center_pos(), "radius": target_r, "bid": -1})
	scene._mark_territory_dirty()


static func get_prestige_breakdown(scene: TownScene) -> Dictionary:
	var pop_pts: int = scene.villagers.size() * 14
	var building_pts: int = 0
	for b in scene.buildings.values():
		var lv: int = int(b.get("level", 1))
		building_pts += 10 + (lv - 1) * 14
	var happiness_pts: int = int(round(maxf(0.0, scene.morale - 40.0) * 1.5))
	var defense_pts: int = scene.raids_repelled * 35
	var order_pts: int = scene.earned_prestige
	var total: int = pop_pts + building_pts + happiness_pts + defense_pts + order_pts
	return {
		"pop_pts": pop_pts,
		"building_pts": building_pts,
		"happiness_pts": happiness_pts,
		"defense_pts": defense_pts,
		"order_pts": order_pts,
		"total": total,
	}


static func can_promote_rank(scene: TownScene) -> Dictionary:
	if scene.noble_rank_index >= GameData.NOBLE_RANKS.size() - 1:
		return {"ok": false, "is_max": true}
	var next_def: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index + 1)
	var bd: Dictionary = get_prestige_breakdown(scene)
	var total_p: int = int(bd["total"])
	var ok_p: bool = total_p >= int(next_def["req_prestige"])
	var ok_pop: bool = scene.villagers.size() >= int(next_def["req_pop"])
	var ok_mor: bool = int(round(scene.morale)) >= int(next_def["req_morale"])
	return {
		"ok": ok_p and ok_pop and ok_mor,
		"is_max": false,
		"next_def": next_def,
		"ok_prestige": ok_p,
		"ok_pop": ok_pop,
		"ok_morale": ok_mor,
	}


static func promote_noble_rank(scene: TownScene) -> bool:
	var check: Dictionary = can_promote_rank(scene)
	if not bool(check.get("ok", false)):
		SfxManager.play_sfx("click", 0.05, -2.0)
		return false
	scene.noble_rank_index += 1
	var rdef: Dictionary = GameData.get_noble_rank_def(scene.noble_rank_index)
	_sync_rank_territory_radius(scene)
	scene._recalc_caps()
	var center_pos := scene.get_town_center_pos()
	scene._ensure_chunks_around(center_pos, 3, 18)

	var r_gold: int = int(rdef.get("reward_gold", 0))
	var r_bp: int = int(rdef.get("reward_blueprint", 0))
	if r_gold > 0:
		scene.add_resource("gold", r_gold, center_pos + Vector2(-18, -22))
	if r_bp > 0:
		scene.add_resource("blueprint", r_bp, center_pos + Vector2(18, -22))

	scene._spawn_blast_fx(center_pos, 180.0, Color(1.0, 0.88, 0.32, 1.0), 0.75)
	scene._spawn_heart_particles(center_pos, 10, Color(1.0, 0.88, 0.36, 1.0))
	scene._spawn_floating_text("★ 晋升爵位：%s ★" % str(rdef["title"]), center_pos + Vector2(0, -46), Color(1.0, 0.94, 0.42))
	scene._trigger_campfire_celebration("普天同庆！领主正式受封【%s】，领地疆界大幅扩张，获赐 %d 金币与 %d 蓝图！" % [str(rdef["title"]), r_gold, r_bp])
	SfxManager.play_sfx("celebrate")
	scene._save_checkpoint()
	scene._refresh_hud()
	return true


static func _toggle_noble_rank_modal(scene: TownScene) -> void:
	if scene.noble_rank_modal == null:
		return
	SfxManager.play_sfx("click", 0.04, -3.0)
	if scene.noble_rank_modal.is_open():
		scene.noble_rank_modal.close()
	else:
		if scene.caravan_market_modal != null and scene.caravan_market_modal.is_open():
			scene.caravan_market_modal.close()
		if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
			scene.pastoral_modal.close()
		if scene.tech_tree_modal != null and scene.tech_tree_modal.is_open():
			scene.tech_tree_modal.close()
		if scene.hero_garrison_modal != null and scene.hero_garrison_modal.is_open():
			scene.hero_garrison_modal.close()
		if scene.event_inbox_modal != null and scene.event_inbox_modal.is_open():
			scene.event_inbox_modal.close()
		scene.noble_rank_modal.open()
