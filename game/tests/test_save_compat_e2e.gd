# Usage: godot --headless --path game res://tests/test_save_compat_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies ARCH-04 cross-version save compatibility using immutable JSON fixtures (v7 legacy,
# v8 policy+families+events, v8 with unknown sibling keys) across _hydrate_from_save ->
# _build_save_dict -> JSON text roundtrips, double-load non-reward, and fresh settlement isolation.
# Does not: Modify fixture files or read player saves.
extends Node

const SavePipeline = preload("res://infrastructure/persistence/save_pipeline.gd")
const PackLoader = preload("res://content/pack_loader.gd")

const FIXTURES := [
	"res://tests/fixtures/save_compat/save_v7_legacy.json",
	"res://tests/fixtures/save_compat/save_v8_policy_families.json",
	"res://tests/fixtures/save_compat/save_v8_unknown_keys.json",
]

var _failures: Array[String] = []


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
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	call_deferred("_run_all")


func _read_fixture_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var txt := f.get_as_text()
	f.close()
	return txt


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


func _snapshot_state(ctrl: Node) -> Dictionary:
	var bcells: Array[String] = []
	for b in ctrl.buildings.values():
		var c: Vector2i = b["cell"] as Vector2i
		bcells.append("%s@(%d,%d)" % [str(b["type"]), c.x, c.y])
	bcells.sort()
	var rids: Array[int] = []
	for v in ctrl.villagers:
		if is_instance_valid(v) and not bool(v.is_dead):
			rids.append(int(v.resident_id))
	rids.sort()
	var pending_r: Dictionary = ctrl.event_state.get("pending_rewards", {})
	var pending_total := 0
	for rk in pending_r.keys():
		pending_total += int(pending_r[rk])
	var hist: Array = ctrl.event_state.get("history", [])
	return {
		"world_seed": int(ctrl.world_seed),
		"gold": int(ctrl.resources.get("gold", 0)),
		"wood": int(ctrl.resources.get("wood", 0)),
		"season": int(ctrl.season_index),
		"day_in_season": int(ctrl.day_in_season),
		"total_days": int(ctrl.total_days_survived),
		"building_cells": bcells,
		"resident_ids": rids,
		"policy_route": str(ctrl.policy_state.get("route_id", "")),
		"policy_projects": (ctrl.policy_state.get("projects", []) as Array).duplicate(),
		"family_partners": (ctrl.family_state.get("partners", {}) as Dictionary).duplicate(true),
		"pending_rewards_count": pending_r.size(),
		"pending_rewards_total": pending_total,
		"history_count": hist.size(),
	}


func _roundtrip_json(ctrl: Node) -> Dictionary:
	var out_dict: Dictionary = ctrl._build_save_dict()
	var json_text: String = JSON.stringify(out_dict)
	var parsed: Variant = JSON.parse_string(json_text)
	return parsed as Dictionary if parsed is Dictionary else {}


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	var raw_before: Dictionary = {}
	for fp in FIXTURES:
		raw_before[fp] = _read_fixture_text(fp)
		_assert_true("fixture_exists_%s" % fp.get_file(), not str(raw_before[fp]).is_empty())

	# --- 1. Version 7 legacy save without extensions ---
	var v7_data: Dictionary = JSON.parse_string(str(raw_before[FIXTURES[0]])) as Dictionary
	var c_v7: Node = _make_ctrl(packed, v7_data)
	var s_v7_1: Dictionary = _snapshot_state(c_v7)
	print("SNAPSHOT_V7_1 | ", JSON.stringify(s_v7_1))
	_assert_eq("v7_seed", s_v7_1["world_seed"], 70707)
	_assert_eq("v7_gold", s_v7_1["gold"], 88)
	_assert_eq("v7_season", s_v7_1["season"], 1)
	_assert_eq("v7_day", s_v7_1["day_in_season"], 3)
	_assert_eq("v7_buildings_3", (s_v7_1["building_cells"] as Array).size(), 3)
	_assert_eq("v7_villagers_3", (s_v7_1["resident_ids"] as Array).size(), 3)
	_assert_eq("v7_default_policy_empty", s_v7_1["policy_route"], "")
	_assert_eq("v7_pending_rewards_0", s_v7_1["pending_rewards_total"], 0)
	_assert_eq("v7_history_0", s_v7_1["history_count"], 0)

	var v7_rt_dict: Dictionary = _roundtrip_json(c_v7)
	_assert_eq("v7_upgrades_schema_to_8", int(v7_rt_dict.get("schemaVersion", 0)), 8)
	c_v7.queue_free()
	await get_tree().process_frame

	var c_v7_2: Node = _make_ctrl(packed, v7_rt_dict)
	var s_v7_2: Dictionary = _snapshot_state(c_v7_2)
	_assert_eq("v7_reload_seed_match", s_v7_2["world_seed"], s_v7_1["world_seed"])
	_assert_eq("v7_reload_gold_no_reward", s_v7_2["gold"], s_v7_1["gold"])
	_assert_eq("v7_reload_buildings_match", s_v7_2["building_cells"], s_v7_1["building_cells"])
	_assert_eq("v7_reload_rids_match", s_v7_2["resident_ids"], s_v7_1["resident_ids"])
	c_v7_2.queue_free()
	await get_tree().process_frame

	# --- 2. Version 8 save with policy, families, pending_rewards & history ---
	var v8_data: Dictionary = JSON.parse_string(str(raw_before[FIXTURES[1]])) as Dictionary
	var c_v8_a: Node = _make_ctrl(packed, v8_data)
	var s_v8_1: Dictionary = _snapshot_state(c_v8_a)
	print("SNAPSHOT_V8_1 | ", JSON.stringify(s_v8_1))
	_assert_eq("v8_seed", s_v8_1["world_seed"], 80808)
	_assert_eq("v8_gold", s_v8_1["gold"], 145)
	_assert_eq("v8_wood_no_auto_claim", s_v8_1["wood"], 95)
	_assert_eq("v8_season", s_v8_1["season"], 2)
	_assert_eq("v8_day", s_v8_1["day_in_season"], 4)
	_assert_eq("v8_rids_123", s_v8_1["resident_ids"], [1, 2, 3])
	_assert_eq("v8_policy_route", s_v8_1["policy_route"], "agriculture")
	_assert_eq("v8_policy_project", s_v8_1["policy_projects"], ["seed_vault"])
	_assert_eq("v8_family_partner_1_2", int((s_v8_1["family_partners"] as Dictionary).get("1", 0)), 2)
	_assert_eq("v8_pending_rewards_7", s_v8_1["pending_rewards_total"], 7)
	_assert_eq("v8_history_count_1", s_v8_1["history_count"], 1)

	var v8_rt1: Dictionary = _roundtrip_json(c_v8_a)
	c_v8_a.queue_free()
	await get_tree().process_frame

	var c_v8_b: Node = _make_ctrl(packed, v8_rt1)
	var s_v8_2: Dictionary = _snapshot_state(c_v8_b)
	_assert_eq("v8_double_load_gold_unchanged", s_v8_2["gold"], 145)
	_assert_eq("v8_double_load_wood_unchanged", s_v8_2["wood"], 95)
	_assert_eq("v8_double_load_pending_unchanged", s_v8_2["pending_rewards_total"], 7)
	_assert_eq("v8_double_load_history_unchanged", s_v8_2["history_count"], 1)
	_assert_eq("v8_double_load_rids_unchanged", s_v8_2["resident_ids"], [1, 2, 3])
	_assert_eq("v8_double_load_buildings_unchanged", s_v8_2["building_cells"], s_v8_1["building_cells"])
	c_v8_b.queue_free()
	await get_tree().process_frame

	# --- 3. Version 8 with unknown sibling keys ---
	var unk_data: Dictionary = JSON.parse_string(str(raw_before[FIXTURES[2]])) as Dictionary
	var c_unk: Node = _make_ctrl(packed, unk_data)
	var unk_rt1: Dictionary = _roundtrip_json(c_unk)
	c_unk.queue_free()
	await get_tree().process_frame
	var exts1: Dictionary = unk_rt1.get("extensions", {})
	_assert_true("unknown_ext_dict_preserved", exts1.get("future_sibling") is Dictionary)
	_assert_eq("unknown_ext_counter_preserved", int(exts1.get("future_counter", 0)), 42)
	_assert_eq("unknown_ext_tags_preserved", (exts1.get("future_sibling", {}) as Dictionary).get("tags", []), ["preserve", "v9"])

	var c_unk_2: Node = _make_ctrl(packed, unk_rt1)
	var unk_rt2: Dictionary = _roundtrip_json(c_unk_2)
	c_unk_2.queue_free()
	await get_tree().process_frame
	var exts2: Dictionary = unk_rt2.get("extensions", {})
	_assert_eq("unknown_ext_2nd_roundtrip_counter", int(exts2.get("future_counter", 0)), 42)
	_assert_eq("unknown_ext_2nd_roundtrip_policy", str((exts2.get("policy", {}) as Dictionary).get("route_id", "")), "commerce")

	# --- 4. Fresh settlement after loading rich save must not inherit old extensions ---
	var c_fresh: Node = _make_ctrl(packed)
	var s_fresh: Dictionary = _snapshot_state(c_fresh)
	print("SNAPSHOT_FRESH | ", JSON.stringify(s_fresh))
	_assert_eq("fresh_no_inherited_policy", s_fresh["policy_route"], "")
	_assert_eq("fresh_no_inherited_projects", (s_fresh["policy_projects"] as Array).size(), 0)
	_assert_eq("fresh_no_inherited_partners", (s_fresh["family_partners"] as Dictionary).size(), 0)
	_assert_eq("fresh_no_inherited_pending_rewards", s_fresh["pending_rewards_total"], 0)
	_assert_eq("fresh_no_inherited_history", s_fresh["history_count"], 0)
	_assert_eq("fresh_no_inherited_unknown_ext", c_fresh.save_extensions.has("future_counter"), false)
	c_fresh.queue_free()
	await get_tree().process_frame

	# --- 5. Original fixture files remain unchanged ---
	for fp in FIXTURES:
		_assert_eq("fixture_immutable_%s" % fp.get_file(), _read_fixture_text(fp), raw_before[fp])

	# --- 6. ARCH-14: future version guard, corrupted sample, write failure non-overwrite, Web 64K/256K budget ---
	await _run_arch14_pipeline_tests(packed, v8_data)
	await _run_arch29_content_pack_tests(packed)

	if _failures.is_empty():
		print("ALL_ARCH04_SAVE_COMPAT_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)


func _run_arch14_pipeline_tests(packed: PackedScene, valid_v8: Dictionary) -> void:
	# Corrupted & future version rejection without mutating original
	var corrupt_empty := SavePipeline.inspect_and_migrate({})
	_assert_eq("ARCH14_corrupt_empty_rejected", bool(corrupt_empty["ok"]), false)
	var corrupt_str := SavePipeline.inspect_and_migrate("not a dict")
	_assert_eq("ARCH14_corrupt_str_rejected", bool(corrupt_str["ok"]), false)
	var corrupt_fields := SavePipeline.inspect_and_migrate({"schemaVersion": 8, "world_seed": 1})
	_assert_eq("ARCH14_corrupt_missing_fields_rejected", bool(corrupt_fields["ok"]), false)

	var future_save: Dictionary = valid_v8.duplicate(true)
	future_save["schemaVersion"] = 99
	var fut_res := SavePipeline.inspect_and_migrate(future_save)
	_assert_eq("ARCH14_future_v99_rejected", bool(fut_res["ok"]), false)
	_assert_eq("ARCH14_future_v99_reason", str(fut_res.get("reason", "")), "unsupported_future_version")

	# Persist a baseline good save (gold=145), then try loading future v99 & simulated disk failure
	var c_ok: Node = _make_ctrl(packed, valid_v8)
	var s1: Dictionary = await c_ok._save_checkpoint()
	_assert_eq("ARCH14_initial_save_ok", bool(s1.get("ok", false)), true)
	_assert_true("ARCH14_save_bytes_under_64k", int(c_ok.last_save_bytes) > 0 and int(c_ok.last_save_bytes) < SavePipeline.WEB_SINGLE_KEY_LIMIT_BYTES, "bytes=%d" % int(c_ok.last_save_bytes))

	# Simulate write rejection -> must NOT display saved alert & must keep gold=145
	c_ok.resources["gold"] = 999
	PillowfortStorage.force_write_error = "SIMULATED_IO_DENIED"
	var s_fail: Dictionary = await c_ok._save_checkpoint()
	_assert_eq("ARCH14_write_fail_ok_false", bool(s_fail.get("ok", true)), false)
	_assert_true("ARCH14_write_fail_alert_not_success", not str(c_ok.alert_label.text).contains("已安全保存") and str(c_ok.alert_label.text).contains("失败"), str(c_ok.alert_label.text))
	PillowfortStorage.force_write_error = ""

	var read_back: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_write_fail_preserved_old_gold_145", int((read_back["data"] as Dictionary)["resources"]["gold"]), 145)
	c_ok.queue_free()
	await get_tree().process_frame

	# Loading future v99 into controller must block checkpoint overwrite of existing gold=145 save
	var c_fut: Node = _make_ctrl(packed, future_save)
	var fut_save_attempt: Dictionary = await c_fut._save_checkpoint()
	_assert_eq("ARCH14_future_overwrite_blocked", bool(fut_save_attempt.get("ok", true)), false)
	var read_after_fut: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_future_did_not_overwrite_disk", int((read_after_fut["data"] as Dictionary)["resources"]["gold"]), 145)
	c_fut.queue_free()
	await get_tree().process_frame

	# Loading corrupt save into controller must also safely initialize fallback world and block overwrite
	var c_bad: Node = _make_ctrl(packed, {"schemaVersion": 8, "world_seed": 1})
	var bad_save_attempt: Dictionary = await c_bad._save_checkpoint()
	_assert_eq("ARCH14_corrupt_overwrite_blocked", bool(bad_save_attempt.get("ok", true)), false)
	var read_after_bad: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_corrupt_did_not_overwrite_disk", int((read_after_bad["data"] as Dictionary)["resources"]["gold"]), 145)
	c_bad.queue_free()
	await get_tree().process_frame

	# Web 64 KiB single-key & 256 KiB total-budget boundary checks
	var big_blob := "x".repeat(66000)
	var b_single := SavePipeline.check_web_payload_budget(GameData.SAVE_KEY, {"blob": big_blob})
	_assert_eq("ARCH14_web_64k_single_exceeded", bool(b_single["ok"]), false)
	_assert_eq("ARCH14_web_64k_reason", str(b_single["reason"]), "web_single_key_limit")

	var mid_blob := "y".repeat(40000)
	var b_total := SavePipeline.check_web_payload_budget(GameData.SAVE_KEY, {"blob": mid_blob}, 230000)
	_assert_eq("ARCH14_web_256k_total_exceeded", bool(b_total["ok"]), false)
	_assert_eq("ARCH14_web_256k_reason", str(b_total["reason"]), "web_total_limit")
	await PillowfortStorage.clear()


func _run_arch29_content_pack_tests(packed: PackedScene) -> void:
	# 1. Base pack alone is playable and produces valid save
	GameData.reset_custom_crops()
	var base_only_reg: Dictionary = GameData.register_content_packs([PackLoader.make_base_manifest()])
	_assert_eq("ARCH29_base_only_valid", bool(base_only_reg["ok"]), true)
	var c_base_only: Node = _make_ctrl(packed)
	c_base_only.time_scale = 1.0
	c_base_only.step_world_simulation(1.0)
	_assert_true("ARCH29_base_only_playable", c_base_only.villagers.size() >= 4 and int(c_base_only.resources["gold"]) > 0)
	c_base_only.queue_free()
	await get_tree().process_frame

	# 2. Build save using [base + addon_rice v1] and compute original save SHA-256 hash
	var addon_v1: Dictionary = {
		"id": "addon_rice",
		"version": 1,
		"max_version": 1,
		"compat_range": [7, 8],
		"dependencies": ["base"],
		"data": {
			"crops": [{
				"id": "pack_terrace_rice",
				"name": "梯田香稻",
				"seasons": [0, 1],
				"food_mult": 1.2,
				"gold_price": 15,
				"icon": "res://assets/sprites/icon_crop_wheat.png",
				"desc": "内容包测试作物",
			}],
		},
	}
	var base_p: Dictionary = PackLoader.make_base_manifest()
	var reg1: Dictionary = GameData.register_content_packs([base_p, addon_v1])
	_assert_eq("ARCH29_addon_v1_registered", bool(reg1["ok"]), true)

	var c_orig: Node = _make_ctrl(packed)
	var f_bid: int = c_orig._spawn_building("farm", Vector2i(3, 2), true)
	c_orig.set_farm_crop(f_bid, "pack_terrace_rice", true)
	c_orig.resources["gold"] = 321
	var orig_save_res: Dictionary = await c_orig._save_checkpoint()
	_assert_eq("ARCH29_orig_save_written", bool(orig_save_res.get("ok", false)), true)
	var orig_disk_res: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var orig_save_json: String = JSON.stringify(orig_disk_res.get("data", {}))
	var orig_hash: String = orig_save_json.sha256_text()
	var save_snapshot: Dictionary = JSON.parse_string(orig_save_json) as Dictionary
	c_orig.queue_free()
	await get_tree().process_frame

	# State 1: Full matching packs [base, addon_rice v1] -> loads cleanly with gold=321 & pack crop
	var c_s1: Node = _make_ctrl(packed, save_snapshot)
	_assert_eq("ARCH29_state1_full_packs_ok", bool(c_s1.save_overwrite_blocked), false)
	_assert_eq("ARCH29_state1_gold_321", int(c_s1.resources["gold"]), 321)
	var rel_fb1: int = c_s1._find_building_by_cell_and_type(Vector2i(3, 2), "farm")
	_assert_eq("ARCH29_state1_crop_preserved", str(c_s1.buildings[rel_fb1]["crop_id"]), "pack_terrace_rice")
	c_s1.queue_free()
	await get_tree().process_frame

	# State 2: Missing addon_rice ([base] only) -> blocks overwrite, lists missing pack, preserves disk save hash
	GameData.register_content_packs([base_p])
	var c_s2: Node = _make_ctrl(packed, save_snapshot)
	_assert_eq("ARCH29_state2_missing_blocks_overwrite", bool(c_s2.save_overwrite_blocked), true)
	_assert_true("ARCH29_state2_alert_lists_missing", str(c_s2.alert_label.text).contains("addon_rice"), str(c_s2.alert_label.text))
	var attempt2: Dictionary = await c_s2._save_checkpoint()
	_assert_eq("ARCH29_state2_save_rejected", bool(attempt2.get("ok", true)), false)
	var disk2: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH29_state2_hash_unchanged", JSON.stringify(disk2.get("data", {})).sha256_text(), orig_hash)
	c_s2.queue_free()
	await get_tree().process_frame

	# State 3: Reinstall addon_rice v1 -> same save restores cleanly & hash stays identical before saving
	GameData.register_content_packs([base_p, addon_v1])
	var disk3_pre: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH29_state3_pre_hash_unchanged", JSON.stringify(disk3_pre.get("data", {})).sha256_text(), orig_hash)
	var c_s3: Node = _make_ctrl(packed, disk3_pre["data"] as Dictionary)
	_assert_eq("ARCH29_state3_reinstalled_ok", bool(c_s3.save_overwrite_blocked), false)
	_assert_eq("ARCH29_state3_reinstalled_gold_321", int(c_s3.resources["gold"]), 321)
	c_s3.queue_free()
	await get_tree().process_frame

	# State 4: Pack version too high (addon_rice v99 > max_version 1) -> rejects, blocks overwrite, preserves hash
	var addon_v99: Dictionary = addon_v1.duplicate(true)
	addon_v99["version"] = 99
	GameData.register_content_packs([base_p, addon_v99])
	var c_s4: Node = _make_ctrl(packed, save_snapshot)
	_assert_eq("ARCH29_state4_too_high_blocks_overwrite", bool(c_s4.save_overwrite_blocked), true)
	_assert_eq("ARCH29_state4_too_high_reason", str(c_s4.last_pack_recovery_info.get("reason", "")), "pack_version_too_high")
	var attempt4: Dictionary = await c_s4._save_checkpoint()
	_assert_eq("ARCH29_state4_save_rejected", bool(attempt4.get("ok", true)), false)
	var disk4: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH29_state4_hash_unchanged", JSON.stringify(disk4.get("data", {})).sha256_text(), orig_hash)
	c_s4.queue_free()
	await get_tree().process_frame

	GameData.reset_custom_crops()
	await PillowfortStorage.clear()
