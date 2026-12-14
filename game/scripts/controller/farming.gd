## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: farming. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")


# --- Pastoral Simulation Helpers (Seasonal Crops, Irrigation, Bonds & Commissions) ---

static func _recompute_irrigation(scene: TownScene) -> void:
	scene._irrigation_dirty = false
	var active_sprinklers: Array[Dictionary] = []
	for sid in scene.get_buildings_of_type("sprinkler"):
		if not scene.buildings.has(sid):
			continue
		var sb: Dictionary = scene.buildings[sid]
		sb["covered_count"] = 0
		if not bool(sb.get("on_fire", false)):
			var srad := 165.0 + float(int(sb.get("level", 1)) - 1) * 45.0
			active_sprinklers.append({"b": sb, "pos": sb["world_pos"], "rad_sq": srad * srad})
	for ftype in ["farm", "orchard"]:
		for fid in scene.get_buildings_of_type(ftype):
			if not scene.buildings.has(fid):
				continue
			var fb: Dictionary = scene.buildings[fid]
			var fpos: Vector2 = fb["world_pos"]
			var irr := false
			for sp in active_sprinklers:
				if fpos.distance_squared_to(sp["pos"]) <= float(sp["rad_sq"]):
					irr = true
					var sb: Dictionary = sp["b"]
					sb["covered_count"] = int(sb.get("covered_count", 0)) + 1
			fb["is_irrigated"] = irr


static func is_building_irrigated(scene: TownScene, wpos: Vector2) -> bool:
	for sid in scene.get_buildings_of_type("sprinkler"):
		if not scene.buildings.has(sid):
			continue
		var b: Dictionary = scene.buildings[sid]
		if not bool(b.get("on_fire", false)):
			var srad := 165.0 + float(int(b.get("level", 1)) - 1) * 45.0
			if wpos.distance_squared_to(b["world_pos"]) <= srad * srad:
				return true
	return false


static func get_farm_irrigation_summary(scene: TownScene) -> Dictionary:
	if scene._irrigation_dirty:
		_recompute_irrigation(scene)
	if scene._jobs_dirty:
		scene._sync_villager_jobs()
	var total := 0
	var irrigated := 0
	for fid in scene.get_buildings_of_type("farm"):
		if not scene.buildings.has(fid):
			continue
		total += 1
		if bool(scene.buildings[fid].get("is_irrigated", false)):
			irrigated += 1
	return {"total": total, "irrigated": irrigated}


static func _update_farm_crop_badge(scene: TownScene, b: Dictionary) -> void:
	if b.get("crop_badge") == null:
		return
	var badge: Sprite2D = b["crop_badge"]
	if not is_instance_valid(badge):
		return
	var cid: String = str(b.get("crop_id", "golden_wheat"))
	var ctex: Texture2D = GameData.get_item_icon(cid)
	badge.texture = ctex
	if ctex != null:
		var cs := 18.0 / maxf(1.0, float(ctex.get_height()))
		badge.scale = Vector2(cs, cs)
	var suited := GameData.is_crop_suited_for_season(cid, scene.season_index)
	badge.modulate = Color.WHITE if suited else Color(0.65, 0.58, 0.52, 0.85)


static func set_farm_crop(scene: TownScene, bid: int, crop_id: String, manual_pick: bool = true) -> void:
	if not scene.buildings.has(bid) or not GameData.SEASONAL_CROPS.has(crop_id):
		return
	var b: Dictionary = scene.buildings[bid]
	if str(b["type"]) != "farm":
		return
	b["crop_id"] = crop_id
	if manual_pick:
		b["auto_crop"] = false
	_update_farm_crop_badge(scene, b)
	SfxManager.play_sfx("click", 0.04, -3.0)
	scene._spawn_floating_text("改种 " + GameData.get_item_name(crop_id), (b["world_pos"] as Vector2) + Vector2(0, -24), Color(0.68, 0.98, 0.72))
	scene._refresh_inspector()


static func toggle_farm_auto_crop(scene: TownScene, bid: int) -> void:
	if not scene.buildings.has(bid):
		return
	var b: Dictionary = scene.buildings[bid]
	if str(b["type"]) != "farm":
		return
	var next_auto := not bool(b.get("auto_crop", true))
	b["auto_crop"] = next_auto
	if next_auto:
		b["crop_id"] = GameData.get_default_crop_for_season(scene.season_index)
		_update_farm_crop_badge(scene, b)
	SfxManager.play_sfx("click", 0.04, -3.0)
	scene._refresh_inspector()


static func _on_season_changed_crops(scene: TownScene) -> void:
	var def_crop := GameData.get_default_crop_for_season(scene.season_index)
	var switched := 0
	for b in scene.buildings.values():
		if str(b["type"]) == "farm":
			if bool(b.get("auto_crop", true)):
				b["crop_id"] = def_crop
				switched += 1
			_update_farm_crop_badge(scene, b)
	if switched > 0:
		scene.show_alert("应季换种：%d 座麦田已自动播种本季良种【%s】！" % [switched, GameData.get_item_name(def_crop)], Color(0.62, 0.98, 0.72), 4.5)
	if scene.selected_building_id != -1:
		scene._refresh_inspector()


static func get_item_count(scene: TownScene, item_id: String) -> int:
	if GameData.SEASONAL_CROPS.has(item_id):
		return int(scene.specialty_crops.get(item_id, 0))
	return int(scene.resources.get(item_id, 0))


static func consume_item(scene: TownScene, item_id: String, amount: int) -> bool:
	if amount <= 0:
		return true
	if get_item_count(scene, item_id) < amount:
		return false
	if GameData.SEASONAL_CROPS.has(item_id):
		scene.specialty_crops[item_id] = maxi(0, int(scene.specialty_crops.get(item_id, 0)) - amount)
	else:
		scene.resources[item_id] = maxi(0, int(scene.resources.get(item_id, 0)) - amount)
	return true


static func add_specialty_crop(scene: TownScene, crop_id: String, amount: int, world_pos: Vector2 = Vector2.ZERO) -> void:
	if amount <= 0 or not GameData.SEASONAL_CROPS.has(crop_id):
		return
	scene.specialty_crops[crop_id] = mini(999, int(scene.specialty_crops.get(crop_id, 0)) + amount)
	if world_pos != Vector2.ZERO:
		var cdef: Dictionary = GameData.SEASONAL_CROPS[crop_id]
		scene._spawn_floating_text("+%d %s" % [amount, str(cdef["name"])], world_pos, cdef.get("color", Color(0.95, 0.92, 0.55)))


static func sell_specialty_crop(scene: TownScene, crop_id: String, max_qty: int = 3) -> bool:
	if not GameData.SEASONAL_CROPS.has(crop_id):
		return false
	var have := get_item_count(scene, crop_id)
	if have <= 0:
		return false
	var qty := mini(have, max_qty)
	var price := int(GameData.SEASONAL_CROPS[crop_id]["sell_gold"]) * qty
	if not consume_item(scene, crop_id, qty):
		return false
	scene.add_resource("gold", price, scene.get_town_center_pos() + Vector2(0, -18))
	SfxManager.play_sfx("resource", 0.06, -2.0)
	scene.show_alert("向商队售出 %d 份【%s】，获得 +%d 金币！" % [qty, GameData.get_item_name(crop_id), price], Color(1.0, 0.90, 0.38), 3.0)
	scene._refresh_hud()
	return true


static func give_gift_to_villager(scene: TownScene, v: Node2D, item_id: String) -> Dictionary:
	if v == null or not is_instance_valid(v) or bool(v.is_dead):
		return {"ok": false}
	if int(v.gifts_today) >= 2:
		scene.show_alert("【%s】今天已经收过 2 份心意了，明天再来吧！" % str(v.villager_name), Color(1.0, 0.78, 0.42), 2.8)
		return {"ok": false}
	if not consume_item(scene, item_id, 1):
		scene.show_alert("库存不足，无法送出【%s】！" % GameData.get_item_name(item_id), Color(1.0, 0.52, 0.35), 2.5)
		return {"ok": false}

	v.gifts_today = int(v.gifts_today) + 1
	var react: Dictionary = GameData.get_gift_reaction(str(v.trait_id), item_id)
	var pts: int = int(react["points"])
	var leveled: bool = v.add_affinity(pts)
	var heart_cnt := 8 if str(react["tier"]) == "favorite" else (5 if str(react["tier"]) == "like" else 3)
	scene._spawn_heart_particles(v.position, heart_cnt, react.get("color", Color(1.0, 0.48, 0.68)))
	scene._spawn_floating_text("♥+%d %s" % [pts, str(react["label"]).left(2)], v.position + Vector2(0, -34), react.get("color", Color(1.0, 0.62, 0.78)))
	scene.adjust_morale(2.0 if str(react["tier"]) == "favorite" else 1.0)
	SfxManager.play_sfx("celebrate" if leveled else "resource", 0.05, -2.0)

	if leveled:
		var blv: int = v.get_bond_level()
		var btitle: String = GameData.BOND_TITLES[clampi(blv, 0, GameData.BOND_TITLES.size() - 1)]
		scene.show_alert("羁绊提升！与【%s】的关系晋升为「%s (♥%d)」：工作移速 +%d%%、采集暴击 +%d%%！" % [
			str(v.villager_name), btitle, blv, blv * 6, blv * 5
		], Color(1.0, 0.72, 0.86), 5.0)
	scene._refresh_hud()
	react["ok"] = true
	return react
