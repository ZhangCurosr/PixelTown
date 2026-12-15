# Usage: godot --path game res://tests/test_museum_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 11-A through 11-D (6 unique items, unknown-ID guard & preservation on reload,
# 0/6 legacy save, landmark drops + one-time migration, wood 8+6=1 resin rem 2 & empty-node 0 harvest,
# donate 1 + sell extra +5g without selling exhibit + double-click lock, 2-of-3 incomplete set blocked,
# 3/3 reward +1 bp / +20 gold single payout across reload, and dark/lit screenshots).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

var _failures: Array[String] = []
var _capture_dir: String = ""


func _assert_eq(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		print(msg)
		_failures.append(msg)


func _assert_true(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("PASS | %s | %s" % [label, detail])
	else:
		var msg := "FAIL | %s | %s" % [label, detail]
		print(msg)
		_failures.append(msg)


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture-dir="):
			_capture_dir = arg.substr("--capture-dir=".length())
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	call_deferred("_run_all")


func _make_ctrl(packed: PackedScene, save_dict: Dictionary = {}) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		GameData.cached_save_data = JSON.parse_string(JSON.stringify(save_dict)) as Dictionary
		GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	return ctrl


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _spawn_test_node(ctrl: Node, ntype: String, amount: int) -> int:
	for x in range(-18, 25):
		for y in range(-18, 25):
			var rid: int = ctrl._spawn_resource_node(ntype, Vector2i(x, y), amount)
			if rid > 0:
				return rid
	return -1


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 11-A: Catalog uniqueness, unknown-ID safety, legacy 0/6, unknown save key preservation ---
	var seen_ids: Dictionary = {}
	for iid in CollectionCatalog.ITEM_ORDER:
		seen_ids[iid] = true
	_assert_eq("11A_6_unique_ids", seen_ids.size(), 6)
	_assert_eq("11A_homeland_3", (CollectionCatalog.SETS["homeland"]["items"] as Array).size(), 3)
	_assert_eq("11A_nature_3", (CollectionCatalog.SETS["nature"]["items"] as Array).size(), 3)

	var ctrl: Node = _make_ctrl(packed)
	ctrl.open_museum_modal()
	await get_tree().process_frame
	_assert_eq("11A_empty_0_of_6", int(ctrl.get_collection_summary()["donated"]), 0)
	await _capture("11d_museum_dark.png")
	ctrl.museum_modal.close()

	# Unknown IDs must fail without touching inventory or gold
	var g_before_unk: int = int(ctrl.resources["gold"])
	_assert_eq("11A_unknown_grant_false", bool(ctrl.grant_collectible("mystery_relic", 2)["ok"]), false)
	_assert_eq("11A_unknown_donate_false", bool(ctrl.donate_collectible("mystery_relic")["ok"]), false)
	_assert_eq("11A_unknown_sell_false", bool(ctrl.sell_extra_collectible("mystery_relic")["ok"]), false)
	_assert_eq("11A_unknown_gold_unchanged", int(ctrl.resources["gold"]), g_before_unk)

	# Preserve unknown future keys across save/reload
	var save_unk: Dictionary = ctrl._build_save_dict()
	var legacy_no_col: Dictionary = JSON.parse_string(JSON.stringify(save_unk)) as Dictionary
	(legacy_no_col["extensions"] as Dictionary).erase("collection")
	ctrl.collection_state["bag"]["future_coin"] = 3
	ctrl.collection_state["donated"]["future_coin"] = true
	ctrl.collection_state["claimed_sets"]["future_set"] = true
	var save_with_unk: Dictionary = ctrl._build_save_dict()
	ctrl.queue_free()
	await get_tree().process_frame

	var ctrl_leg: Node = _make_ctrl(packed, legacy_no_col)
	_assert_eq("11A_legacy_save_0_of_6", int(ctrl_leg.get_collection_summary()["donated"]), 0)
	ctrl_leg.queue_free()
	await get_tree().process_frame

	var ctrl_unk: Node = _make_ctrl(packed, save_with_unk)
	_assert_eq("11A_preserve_unknown_bag", int(ctrl_unk.collection_state["bag"].get("future_coin", 0)), 3)
	_assert_eq("11A_preserve_unknown_donated", bool(ctrl_unk.collection_state["donated"].get("future_coin", false)), true)
	_assert_eq("11A_preserve_unknown_claimed", bool(ctrl_unk.collection_state["claimed_sets"].get("future_set", false)), true)
	ctrl_unk.queue_free()
	await get_tree().process_frame

	# --- 11-B: Wood 8 + 6 = 1 resin rem 2, empty node 0, reload keeps rem, landmark & migration single drop ---
	var ctrl_b: Node = _make_ctrl(packed)
	ctrl_b.total_days_survived = 4
	var w1: int = _spawn_test_node(ctrl_b, "wood", 8)
	var h1: Dictionary = ctrl_b.harvest_resource_node(w1, 8)
	_assert_eq("11B_wood8_taken", int(h1.get("amount", 0)), 8)
	_assert_eq("11B_wood8_no_drop_yet", int(ctrl_b.collection_state["bag"].get("resin", 0)), 0)
	var w2: int = _spawn_test_node(ctrl_b, "wood", 6)
	var h2: Dictionary = ctrl_b.harvest_resource_node(w2, 6)
	_assert_eq("11B_wood6_taken", int(h2.get("amount", 0)), 6)
	_assert_eq("11B_wood14_grants_1_resin", int(ctrl_b.collection_state["bag"].get("resin", 0)), 1)
	_assert_eq("11B_wood14_keeps_rem_2", int(ctrl_b.collection_state["harvest_progress"].get("wood", 0)), 2)

	# Empty node returns 0 and must NOT modify remainder 2
	var empty_n: int = _spawn_test_node(ctrl_b, "wood", 0)
	var he: Dictionary = ctrl_b.harvest_resource_node(empty_n, 5)
	_assert_eq("11B_empty_node_returns_0", int(he.get("amount", -1)), 0)
	_assert_eq("11B_empty_node_keeps_rem_2", int(ctrl_b.collection_state["harvest_progress"].get("wood", 0)), 2)

	# Reload preserves harvest remainder
	var save_b: Dictionary = ctrl_b._build_save_dict()
	ctrl_b.queue_free()
	await get_tree().process_frame
	var ctrl_b2: Node = _make_ctrl(packed, save_b)
	_assert_eq("11B_reload_keeps_rem_2", int(ctrl_b2.collection_state["harvest_progress"].get("wood", 0)), 2)

	# Landmark resolution grants 1 item and refuses repeat resolution
	var ov_id: String = str(ctrl_b2.first_village_info.get("id", ""))
	_assert_true("11B_has_first_village", not ov_id.is_empty())
	var ov_lm: Dictionary = ctrl_b2.landmarks_by_id[ov_id]
	ctrl_b2.territory_zones.append({"pos": ov_lm["world_pos"], "radius": 180.0, "bid": -1})
	var lres1: Dictionary = ctrl_b2.resolve_landmark_action(ov_id, "salvage")
	var lres2: Dictionary = ctrl_b2.resolve_landmark_action(ov_id, "salvage")
	_assert_eq("11B_landmark_resolve_ok", bool(lres1["ok"]), true)
	_assert_eq("11B_landmark_repeat_blocked", bool(lres2["ok"]), false)
	_assert_eq("11B_landmark_granted_1_sign", int(ctrl_b2.collection_state["bag"].get("sign", 0)), 1)

	# Pre-11 legacy save with resolved landmark gets 1 sign migrated ONCE on load
	var pre11_save: Dictionary = ctrl_b2._build_save_dict()
	(pre11_save["extensions"] as Dictionary).erase("collection")
	ctrl_b2.queue_free()
	await get_tree().process_frame
	var ctrl_mig: Node = _make_ctrl(packed, pre11_save)
	_assert_eq("11B_legacy_landmark_migrated_once", int(ctrl_mig.collection_state["bag"].get("sign", 0)), 1)
	var mig_save2: Dictionary = ctrl_mig._build_save_dict()
	ctrl_mig.queue_free()
	await get_tree().process_frame
	var ctrl_mig2: Node = _make_ctrl(packed, mig_save2)
	_assert_eq("11B_reload_no_double_migration", int(ctrl_mig2.collection_state["bag"].get("sign", 0)), 1)
	ctrl_mig2.queue_free()
	await get_tree().process_frame

	# --- 11-C & 11-D: 2 lamps -> donate 1 + sell 1 (+5g), double-click guard, cap independence, 2/3 block vs 3/3 claim + screenshot ---
	var ctrl_c: Node = _make_ctrl(packed)
	ctrl_c.total_days_survived = 7
	ctrl_c.resources["gold"] = 10
	ctrl_c.resources["blueprint"] = 0
	ctrl_c.grant_collectible("lamp", 2)
	ctrl_c.grant_collectible("resin", 200)
	_assert_eq("11C_independent_of_resource_cap", int(ctrl_c.collection_state["bag"].get("resin", 0)), 200)

	# Donate 1 lamp, test double donate fails
	var don1: Dictionary = ctrl_c.donate_collectible("lamp")
	var don2: Dictionary = ctrl_c.donate_collectible("lamp")
	_assert_eq("11C_donate_lamp_ok", bool(don1["ok"]), true)
	_assert_eq("11C_double_donate_blocked", bool(don2["ok"]), false)
	_assert_eq("11C_lamp_bag_1", int(ctrl_c.collection_state["bag"].get("lamp", 0)), 1)

	# Sell 1 extra lamp -> bag 0, gold 15, then sell on empty bag blocked
	var sell1: Dictionary = ctrl_c.sell_extra_collectible("lamp")
	var sell2: Dictionary = ctrl_c.sell_extra_collectible("lamp")
	_assert_eq("11C_sell_extra_ok", bool(sell1["ok"]), true)
	_assert_eq("11C_sell_lamp_bag_0", int(ctrl_c.collection_state["bag"].get("lamp", 0)), 0)
	_assert_eq("11C_sell_gold_15", int(ctrl_c.resources["gold"]), 15)
	_assert_eq("11C_sell_empty_blocked", bool(sell2["ok"]), false)
	_assert_eq("11C_exhibited_still_true", bool(ctrl_c.collection_state["donated"].get("lamp", false)), true)

	# Nature set with 2 distinct items (resin + cluster, bag total >= 9) must STILL fail reward claim
	ctrl_c.grant_collectible("cluster", 4)
	ctrl_c.donate_collectible("resin")
	ctrl_c.donate_collectible("cluster")
	_assert_eq("11D_2_of_3_cannot_claim", bool(ctrl_c.claim_collection_set_reward("nature")["ok"]), false)

	# Donate 3rd nature item ("pit") -> claim succeeds (+20 gold), repeat & reload keep gold 35
	ctrl_c.grant_collectible("pit", 1)
	ctrl_c.donate_collectible("pit")
	var clm_nat1: Dictionary = ctrl_c.claim_collection_set_reward("nature")
	var clm_nat2: Dictionary = ctrl_c.claim_collection_set_reward("nature")
	_assert_eq("11D_nature_claim_ok", bool(clm_nat1["ok"]), true)
	_assert_eq("11D_nature_repeat_blocked", bool(clm_nat2["ok"]), false)
	_assert_eq("11D_gold_after_nature_35", int(ctrl_c.resources["gold"]), 35)

	# Complete homeland too -> claim +1 bp
	ctrl_c.grant_collectible("sign", 1)
	ctrl_c.grant_collectible("rope", 1)
	ctrl_c.donate_collectible("sign")
	ctrl_c.donate_collectible("rope")
	var clm_home: Dictionary = ctrl_c.claim_collection_set_reward("homeland")
	_assert_eq("11D_homeland_claim_ok", bool(clm_home["ok"]), true)
	_assert_eq("11D_blueprint_1", int(ctrl_c.resources["blueprint"]), 1)

	# Reload and verify all 6 donated, both claimed, no duplicate payout
	var save_lit: Dictionary = ctrl_c._build_save_dict()
	ctrl_c.queue_free()
	await get_tree().process_frame
	var ctrl_lit: Node = _make_ctrl(packed, save_lit)
	_assert_eq("11D_reload_6_of_6", int(ctrl_lit.get_collection_summary()["donated"]), 6)
	_assert_eq("11D_reload_gold_35", int(ctrl_lit.resources["gold"]), 35)
	_assert_eq("11D_reload_bp_1", int(ctrl_lit.resources["blueprint"]), 1)
	_assert_eq("11D_reload_reclaim_blocked", bool(ctrl_lit.claim_collection_set_reward("nature")["ok"]), false)

	ctrl_lit.open_museum_modal("resin")
	await get_tree().process_frame
	_assert_true("11C_detail_shows_discovery_day", ctrl_lit.museum_modal.detail_status_lbl.text.contains("第 7 天"))
	await _capture("11d_museum_lit.png")
	ctrl_lit.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_11_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)
