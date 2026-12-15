## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: museum. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const HistoryApi = preload("res://modules/history/history_api.gd")


# ============================================================================
# Card 11: Frontier Museum & Collectibles Catalog
# ============================================================================

static func _hydrate_collection_from_data(scene: TownScene, data: Dictionary) -> void:
	if data.get("extensions") is Dictionary:
		var exts: Dictionary = data["extensions"]
		if exts.get("collection") is Dictionary:
			scene.collection_state = CollectionCatalog.sanitize_state(exts["collection"] as Dictionary)
		else:
			scene.collection_state = CollectionCatalog.make_default_state()
	else:
		scene.collection_state = CollectionCatalog.make_default_state()

	# One-time migration: grant matching homeland collectible for Card 05 landmarks already resolved prior to Card 11
	var migrated: Dictionary = scene.collection_state.get("migrated_landmarks", {})
	for lm in scene.landmarks_by_id.values():
		if not (lm is Dictionary):
			continue
		if str(lm.get("outcome", "")).is_empty():
			continue
		var lm_id: String = str(lm.get("id", ""))
		var ltype: String = str(lm.get("type", ""))
		if lm_id.is_empty() or bool(migrated.get(lm_id, false)):
			continue
		if CollectionCatalog.LANDMARK_DROPS.has(ltype):
			migrated[lm_id] = true
			CollectionCatalog.grant(scene.collection_state, str(CollectionCatalog.LANDMARK_DROPS[ltype]), 1, scene.total_days_survived)
	scene.collection_state["migrated_landmarks"] = migrated


static func _record_collectible_harvest(scene: TownScene, node_type: String, raw_taken: int, wpos: Vector2) -> void:
	if raw_taken <= 0 or not CollectionCatalog.HARVEST_DROPS.has(node_type):
		return
	if scene.collection_state.is_empty():
		scene.collection_state = CollectionCatalog.make_default_state()
	var drops: Array[String] = CollectionCatalog.record_harvest(scene.collection_state, node_type, raw_taken, scene.total_days_survived)
	if not drops.is_empty():
		var col_id: String = drops[0]
		var cname: String = str((CollectionCatalog.ITEMS[col_id] as Dictionary)["name"])
		scene.show_alert("采集奇遇：发现藏品【%s】x%d！" % [cname, drops.size()], Color(0.82, 0.96, 1.0), 4.5)
		if is_instance_valid(scene.fx_root):
			scene._spawn_floating_text("+%s x%d" % [cname, drops.size()], wpos + Vector2(0, -18), Color(1.0, 0.92, 0.50))


## Public collectible grant entrypoint (used by landmarks, harvests, and Card 14 quests).
## defer_save lets an outer transaction finish all state changes and write once.
static func grant_collectible(scene: TownScene, item_id: String, qty: int = 1, defer_save: bool = false) -> Dictionary:
	if scene.collection_state.is_empty():
		scene.collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.grant(scene.collection_state, item_id, qty, scene.total_days_survived)
	if bool(res.get("ok", false)):
		if scene.museum_modal != null and scene.museum_modal.is_open():
			scene.museum_modal.refresh()
		if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
			scene.pastoral_modal.refresh()
		if not defer_save and not scene.is_settling_new_day:
			scene._save_checkpoint()
	return res


## Donates 1 copy of item_id from the collectible bag to the museum showcase permanently.
static func donate_collectible(scene: TownScene, item_id: String) -> Dictionary:
	if scene.collection_state.is_empty():
		scene.collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.donate(scene.collection_state, item_id)
	if not bool(res.get("ok", false)):
		return res
	var cname: String = str((CollectionCatalog.ITEMS[item_id] as Dictionary)["name"])
	res["message"] = "已将【%s】永久捐入博物展柜！" % cname
	HistoryApi.record_discovery(scene.history_state, "museum_donate", item_id, scene.total_days_survived, "博物捐赠：%s" % cname, item_id)
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.refresh()
	scene._save_checkpoint()
	return res


## Sells 1 duplicate copy of an already-exhibited collectible from bag for 5 gold.
static func sell_extra_collectible(scene: TownScene, item_id: String) -> Dictionary:
	if scene.collection_state.is_empty():
		scene.collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.sell_extra(scene.collection_state, item_id)
	if not bool(res.get("ok", false)):
		return res
	var gain: int = int(res.get("gold", CollectionCatalog.SELL_PRICE_GOLD))
	scene.add_resource("gold", gain, scene.get_town_center_pos())
	var cname: String = str((CollectionCatalog.ITEMS[item_id] as Dictionary)["name"])
	res["message"] = "已出售多余【%s】，获 +%d 金币！" % [cname, gain]
	scene._refresh_hud()
	if scene.pastoral_modal != null and scene.pastoral_modal.is_open():
		scene.pastoral_modal.refresh()
	scene._save_checkpoint()
	return res


## Claims the completion reward (1 blueprint or 20 gold) and plaque once all 3 distinct items of set_id are exhibited.
static func claim_collection_set_reward(scene: TownScene, set_id: String) -> Dictionary:
	if scene.collection_state.is_empty():
		scene.collection_state = CollectionCatalog.make_default_state()
	var res: Dictionary = CollectionCatalog.claim_set_reward(scene.collection_state, set_id)
	if not bool(res.get("ok", false)):
		return res
	var rew: Dictionary = res.get("reward", {})
	for rk in rew.keys():
		var amt: int = int(rew[rk])
		if amt > 0:
			scene.add_resource(str(rk), amt, scene.get_town_center_pos())
	var sdef: Dictionary = CollectionCatalog.SETS[set_id]
	res["message"] = "集齐【%s】，已铭刻「%s」并获 %s！" % [str(sdef["name"]), str(res.get("plaque", "")), str(sdef["reward_label"])]
	scene._refresh_hud()
	scene._save_checkpoint()
	return res


static func get_collection_summary(scene: TownScene) -> Dictionary:
	if scene.collection_state.is_empty():
		return {"donated": 0, "total": CollectionCatalog.ITEM_ORDER.size(), "bag_total": 0}
	return {
		"donated": CollectionCatalog.get_donated_count(scene.collection_state),
		"total": CollectionCatalog.ITEM_ORDER.size(),
		"bag_total": CollectionCatalog.get_total_bag_count(scene.collection_state),
	}


static func open_museum_modal(scene: TownScene, focus_id: String = "") -> void:
	if scene.museum_modal == null:
		return
	scene.museum_modal.open(focus_id)
