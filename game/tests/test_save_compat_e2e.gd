# Usage: godot --headless --path game res://tests/test_save_compat_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies ARCH-04 cross-version save compatibility using immutable JSON fixtures (v7 legacy,
# v8 policy+families+events, v8 with unknown sibling keys) across _hydrate_from_save ->
# _build_save_dict -> JSON text roundtrips, double-load non-reward, fresh settlement isolation,
# unknown-building save blocking, the pause-menu exit gate on write failure, storage replace
# safety, resource-node deltas captured through the real harvest entry, load-time milestone
# non-retrigger with no premature write, and normal player building still granting rewards.
# Does not: Modify fixture files or read player saves.
extends Node

const SavePipeline = preload("res://infrastructure/persistence/save_pipeline.gd")
const PackLoader = preload("res://content/pack_loader.gd")
const PersistenceOps = preload("res://scripts/controller/persistence.gd")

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
	_stop_audio()
	call_deferred("_run_all")


## Mutes and releases the shared BGM/SFX streams so the headless test exits without audio leaks.
func _stop_audio() -> void:
	if SfxManager == null:
		return
	SfxManager.set_muted(true)
	SfxManager.stop_all()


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
	await _run_arch14_building_preservation_tests(packed, v8_data)
	await _run_arch14_save_gate_tests(packed, v8_data)
	await _run_arch14_settlement_guard_tests(packed, v8_data)
	await _run_appearance_persistence_tests(packed, v8_data)
	await _run_resource_delta_wiring_tests(packed, v8_data)
	await _run_storage_safe_replace_tests()
	_run_save_pipeline_building_checks()
	await _run_exit_button_failure_test(packed, v8_data)
	await _run_milestone_load_regression_tests(packed)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	_stop_audio()
	for _i in range(3):
		await get_tree().process_frame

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
	var expected_bytes: int = JSON.stringify(c_ok._build_save_dict()).to_utf8_buffer().size()
	var s1: Dictionary = await c_ok._save_checkpoint()
	_assert_eq("ARCH14_initial_save_ok", bool(s1.get("ok", false)), true)
	_assert_true("ARCH14_save_bytes_under_64k", int(c_ok.last_save_bytes) > 0 and int(c_ok.last_save_bytes) < SavePipeline.WEB_SINGLE_KEY_LIMIT_BYTES, "bytes=%d" % int(c_ok.last_save_bytes))
	_assert_eq("ARCH14_save_bytes_exact", int(c_ok.last_save_bytes), expected_bytes)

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

	# Pre-serialized budget check must agree with the payload overload (same message text).
	var budget_payload := {"blob": mid_blob, "count": 7, "tag": "中文"}
	var via_payload := SavePipeline.check_web_payload_budget(GameData.SAVE_KEY, budget_payload)
	var via_json := SavePipeline.check_web_payload_budget_from_json(JSON.stringify(budget_payload))
	_assert_eq("ARCH14_budget_json_bytes_match", int(via_json["bytes"]), int(via_payload["bytes"]))
	_assert_eq("ARCH14_budget_json_ok_match", bool(via_json["ok"]), bool(via_payload["ok"]))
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
	# register_content_packs now refuses invalid sets and keeps the old registry, so install the
	# too-new pack directly: this scene asserts the save-side check, not pack registration.
	GameData.active_content_packs.clear()
	GameData.active_content_packs.append(base_p)
	GameData.active_content_packs.append(addon_v99)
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


# --- ARCH-14: unknown building records must never be dropped by a save ---

func _read_local_store_file() -> Dictionary:
	var path := "user://pillowfort_storage.json"
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var raw := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		return parsed
	return {}


func _store_gold(store: Dictionary) -> int:
	var payload: Dictionary = {}
	if store.get(GameData.SAVE_KEY) is Dictionary:
		payload = store[GameData.SAVE_KEY]
	var resources: Dictionary = {}
	if payload.get("resources") is Dictionary:
		resources = payload["resources"]
	return int(resources.get("gold", -1))


func _run_arch14_building_preservation_tests(packed: PackedScene, valid_v8: Dictionary) -> void:
	await PillowfortStorage.clear()
	var unknown_save: Dictionary = valid_v8.duplicate(true)
	var records: Array = (unknown_save["buildings"] as Array).duplicate(true)
	records.append({"type": "removed_mill", "cx": 100, "cy": 100, "level": 2})
	unknown_save["buildings"] = records
	var exts: Dictionary = (unknown_save.get("extensions", {}) as Dictionary).duplicate(true)
	exts["unknown"] = {"value": 123}
	unknown_save["extensions"] = exts
	var seeded: Dictionary = await PillowfortStorage.set_value(GameData.SAVE_KEY, unknown_save)
	_assert_eq("ARCH14_unknown_fixture_written", bool(seeded["ok"]), true)
	var disk_before: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var hash_before: String = JSON.stringify(disk_before["data"]).sha256_text()
	var records_before: int = ((disk_before["data"] as Dictionary)["buildings"] as Array).size()

	var c_unk: Node = _make_ctrl(packed, disk_before["data"] as Dictionary)
	_assert_eq("ARCH14_unknown_loads_known_buildings", c_unk.buildings.size(), 4)
	_assert_eq("ARCH14_unknown_blocks_overwrite", bool(c_unk.save_overwrite_blocked), true)
	_assert_true("ARCH14_unknown_alert_lists_type", str(c_unk.alert_label.text).contains("removed_mill"), str(c_unk.alert_label.text))
	_assert_true("ARCH14_unknown_alert_lists_cell", str(c_unk.alert_label.text).contains("(100,100)"), str(c_unk.alert_label.text))
	var blocked_meta: Array = c_unk.get_meta("save_blocked_buildings", [])
	_assert_eq("ARCH14_unknown_blocked_meta_count", blocked_meta.size(), 1)
	var kept_ext: Dictionary = {}
	if c_unk.save_extensions.get("unknown") is Dictionary:
		kept_ext = c_unk.save_extensions["unknown"]
	_assert_eq("ARCH14_unknown_extension_kept", int(kept_ext.get("value", 0)), 123)

	c_unk.resources["gold"] = 777
	var manual: Dictionary = await c_unk._save_checkpoint()
	_assert_eq("ARCH14_unknown_manual_save_refused", bool(manual["ok"]), false)
	var disk_manual: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_unknown_manual_kept_disk", JSON.stringify(disk_manual["data"]).sha256_text(), hash_before)
	_assert_eq("ARCH14_unknown_manual_disk_gold", int((disk_manual["data"] as Dictionary)["resources"]["gold"]), 145)

	# Timed auto-save goes through the same guard instead of rebuilding from 4 buildings.
	PillowfortStorage._process(16.0)
	var disk_auto: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_unknown_autosave_kept_disk", JSON.stringify(disk_auto["data"]).sha256_text(), hash_before)
	_assert_eq("ARCH14_unknown_autosave_record_count", ((disk_auto["data"] as Dictionary)["buildings"] as Array).size(), records_before)
	_assert_eq("ARCH14_unknown_autosave_records_failure", bool(c_unk.last_save_result.get("ok", true)), false)

	# "Save and return to title" must stay in the round while the record cannot be rebuilt.
	c_unk.pause_modal.visible = true
	var unknown_exit: Button = _find_button(c_unk.pause_modal, "保存并返回主菜单")
	_assert_true("ARCH14_unknown_exit_button_found", unknown_exit != null)
	if unknown_exit != null:
		unknown_exit.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
	_assert_true("ARCH14_unknown_exit_stays_in_round", get_tree().current_scene == self)
	var disk_exit: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_unknown_exit_kept_disk", JSON.stringify(disk_exit["data"]).sha256_text(), hash_before)
	c_unk.queue_free()
	await get_tree().process_frame

	# Simulated "definition restored": the record survived on disk, so a build that knows
	# the type rebuilds it at the same cell and saving is allowed again.
	var recovered: Dictionary = (disk_auto["data"] as Dictionary).duplicate(true)
	var rec2: Array = (recovered["buildings"] as Array).duplicate(true)
	var last_rec: Dictionary = rec2[rec2.size() - 1]
	last_rec["type"] = "house"
	rec2[rec2.size() - 1] = last_rec
	recovered["buildings"] = rec2
	var c_rec: Node = _make_ctrl(packed, recovered)
	_assert_eq("ARCH14_recovered_buildings_5", c_rec.buildings.size(), 5)
	_assert_eq("ARCH14_recovered_not_blocked", bool(c_rec.save_overwrite_blocked), false)
	c_rec.queue_free()
	await get_tree().process_frame
	await PillowfortStorage.clear()


# --- ARCH-14: "save" and "save then leave" share one success judgment ---

func _run_arch14_save_gate_tests(packed: PackedScene, valid_v8: Dictionary) -> void:
	await PillowfortStorage.clear()
	var c: Node = _make_ctrl(packed, valid_v8)
	var first: Dictionary = await c._save_checkpoint()
	_assert_eq("ARCH14_gate_first_save_ok", bool(first["ok"]), true)
	c.resources["gold"] = 200
	PillowfortStorage.force_write_error = "SIMULATED_IO_DENIED"
	var failed: Dictionary = await PersistenceOps._save_and_report_failure(c)
	_assert_eq("ARCH14_gate_failure_reports_not_ok", bool(failed["ok"]), false)
	_assert_true("ARCH14_gate_failure_alert", str(c.alert_label.text).contains("保存失败"), str(c.alert_label.text))
	var memory_after_fail: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_gate_failure_memory_clean", int((memory_after_fail["data"] as Dictionary)["resources"]["gold"]), 145)
	var file_after_fail: Dictionary = _read_local_store_file()
	_assert_eq("ARCH14_gate_failure_disk_clean", _store_gold(file_after_fail), 145)
	PillowfortStorage.force_write_error = ""
	var retry: Dictionary = await PersistenceOps._save_and_report_failure(c)
	_assert_eq("ARCH14_gate_retry_ok", bool(retry["ok"]), true)
	var disk_retry: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_gate_retry_disk_gold_200", int((disk_retry["data"] as Dictionary)["resources"]["gold"]), 200)
	var file_retry: Dictionary = _read_local_store_file()
	_assert_eq("ARCH14_gate_retry_file_gold_200", _store_gold(file_retry), 200)
	c.queue_free()
	await get_tree().process_frame

	# Restart equivalent: a fresh scene only sees what the file kept.
	var restarted: Node = _make_ctrl(packed, disk_retry["data"] as Dictionary)
	_assert_eq("ARCH14_gate_restart_gold_200", int(restarted.resources["gold"]), 200)
	restarted.queue_free()
	await get_tree().process_frame
	await PillowfortStorage.clear()


# --- ARCH-13/14: no writes while a day is being settled ---

func _run_arch14_settlement_guard_tests(packed: PackedScene, valid_v8: Dictionary) -> void:
	await PillowfortStorage.clear()
	var c: Node = _make_ctrl(packed, valid_v8)
	var first: Dictionary = await c._save_checkpoint()
	_assert_eq("ARCH14_settle_baseline_save_ok", bool(first["ok"]), true)
	var baseline_disk: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var hash_before: String = JSON.stringify(baseline_disk["data"]).sha256_text()
	c.resources["gold"] = 314
	c.is_settling_new_day = true
	var deferred: Dictionary = await c._save_checkpoint()
	_assert_eq("ARCH14_settle_mid_save_refused", bool(deferred["ok"]), false)
	_assert_eq("ARCH14_settle_mid_save_deferred", bool(deferred.get("deferred", false)), true)
	PillowfortStorage._process(16.0)
	var disk_mid: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_settle_mid_disk_unchanged", JSON.stringify(disk_mid["data"]).sha256_text(), hash_before)
	c.is_settling_new_day = false
	var after: Dictionary = await c._save_checkpoint()
	_assert_eq("ARCH14_settle_after_ok", bool(after["ok"]), true)
	var disk_after: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_settle_after_disk_314", int((disk_after["data"] as Dictionary)["resources"]["gold"]), 314)
	c.queue_free()
	await get_tree().process_frame
	await PillowfortStorage.clear()


# --- Main town appearance id survives save/reload; old saves derive it from resident id ---

func _run_appearance_persistence_tests(packed: PackedScene, valid_v8: Dictionary) -> void:
	await PillowfortStorage.clear()
	var c: Node = _make_ctrl(packed, valid_v8)
	var target: Node = c.get_villager_by_resident_id(1)
	_assert_true("appearance_target_found", target != null)
	if target == null:
		c.queue_free()
		await get_tree().process_frame
		return
	target.appearance_variant = 3
	var saved: Dictionary = await c._save_checkpoint()
	_assert_eq("appearance_save_ok", bool(saved["ok"]), true)
	var disk: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var vlist: Array = (disk["data"] as Dictionary)["villagers_data"]
	_assert_eq("appearance_saved_value", int((vlist[0] as Dictionary).get("appearance_variant", -1)), 3)
	c.queue_free()
	await get_tree().process_frame

	var reloaded: Node = _make_ctrl(packed, disk["data"] as Dictionary)
	var reloaded_target: Node = reloaded.get_villager_by_resident_id(1)
	_assert_true("appearance_reload_target_found", reloaded_target != null)
	_assert_eq("appearance_reloaded_value", int(reloaded_target.appearance_variant), 3)
	reloaded.queue_free()
	await get_tree().process_frame

	var legacy: Dictionary = valid_v8.duplicate(true)
	for vd in (legacy["villagers_data"] as Array):
		(vd as Dictionary).erase("appearance_variant")
	var c_legacy: Node = _make_ctrl(packed, legacy)
	var legacy_ids: Array[int] = [1, 2, 3]
	for rid in legacy_ids:
		var vnode: Node = c_legacy.get_villager_by_resident_id(rid)
		if vnode == null:
			_assert_true("appearance_legacy_resident_%d" % rid, false, "missing resident")
			continue
		_assert_eq("appearance_legacy_resident_%d" % rid, int(vnode.appearance_variant), (rid - 1) % 4)
	c_legacy.queue_free()
	await get_tree().process_frame
	await PillowfortStorage.clear()


func _run_resource_delta_wiring_tests(packed: PackedScene, valid_v8: Dictionary) -> void:
	await PillowfortStorage.clear()
	var c: Node = _make_ctrl(packed, valid_v8)
	var picked_id: int = -1
	for rid_v in c.resource_nodes.keys():
		var rn: Dictionary = c.resource_nodes[rid_v]
		if bool(rn.get("snapshot_starter", false)):
			continue
		if not c.chunks.has(rn.get("chunk", c._cell_to_chunk(rn["cell"]))):
			continue
		if int(rn.get("max_amount", 0)) < 4 or int(rn.get("amount", 0)) < 3:
			continue
		picked_id = int(rid_v)
		break
	_assert_true("resource_delta_node_found", picked_id != -1)
	if picked_id == -1:
		c.queue_free()
		await get_tree().process_frame
		return
	var picked: Dictionary = c.resource_nodes[picked_id]
	var picked_cell: Vector2i = picked["cell"]
	var before_amount: int = int(picked.get("amount", 0))
	var harvested: Dictionary = c.harvest_resource_node(picked_id, 1)
	_assert_true("resource_delta_harvest_positive", int(harvested.get("amount", 0)) > 0, str(harvested))
	var depleted: int = before_amount - 1
	_assert_true("resource_delta_node_still_present", c.resource_nodes.has(picked_id))
	if c.resource_nodes.has(picked_id):
		_assert_eq("resource_delta_harvest_decrements", int(c.resource_nodes[picked_id].get("amount", -1)), depleted)
	var saved: Dictionary = await c._save_checkpoint()
	_assert_eq("resource_delta_save_ok", bool(saved["ok"]), true)
	var disk: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var payload: Dictionary = disk["data"]
	var delta_map: Dictionary = {}
	if payload.get("resource_deltas") is Dictionary:
		var deltas: Dictionary = payload["resource_deltas"]
		if deltas.get("deltas") is Dictionary:
			delta_map = deltas["deltas"]
	var cell_key := "%d,%d" % [picked_cell.x, picked_cell.y]
	_assert_true("resource_delta_captured_cell", delta_map.has(cell_key), cell_key)
	c.queue_free()
	await get_tree().process_frame

	var reloaded: Node = _make_ctrl(packed, payload)
	var restored_amount: int = -1
	for rid_v in reloaded.resource_nodes.keys():
		var rn: Dictionary = reloaded.resource_nodes[rid_v]
		var cell_v: Vector2i = rn["cell"]
		if cell_v == picked_cell:
			restored_amount = int(rn.get("amount", -1))
			break
	_assert_eq("resource_delta_restored_amount", restored_amount, depleted)
	reloaded.queue_free()
	await get_tree().process_frame
	await PillowfortStorage.clear()


func _run_save_pipeline_building_checks() -> void:
	var known := {"house": {}, "farm": {}}
	var good := SavePipeline.inspect_save_buildings([{"type": "house", "cx": 1, "cy": 2}], known)
	_assert_eq("ARCH14_precheck_good_ok", bool(good["ok"]), true)
	var bad := SavePipeline.inspect_save_buildings([{"type": "removed_mill", "cx": 100, "cy": 100}], known)
	_assert_eq("ARCH14_precheck_unknown_ok", bool(bad["ok"]), false)
	_assert_eq("ARCH14_precheck_unknown_reason", str((bad["unrestorable"][0] as Dictionary)["reason"]), "unknown_type")
	_assert_eq("ARCH14_precheck_unknown_index", int((bad["unrestorable"][0] as Dictionary)["index"]), 0)
	var bad_cell := SavePipeline.inspect_save_buildings([{"type": "house", "cx": "abc", "cy": 2}], known)
	_assert_eq("ARCH14_precheck_bad_cell_reason", str((bad_cell["unrestorable"][0] as Dictionary)["reason"]), "bad_cell")
	var mixed := SavePipeline.inspect_save_buildings([{"type": "house", "cx": 1, "cy": 1}, "junk"], known)
	_assert_eq("ARCH14_precheck_record_not_dict", str((mixed["unrestorable"][0] as Dictionary)["reason"]), "record_not_dict")
	_assert_eq("ARCH14_precheck_message", SavePipeline.format_unrestorable(bad["unrestorable"]), "removed_mill@(100,100)")


# --- Storage: a failed replace must never delete the live save ---

func _read_store_gold(path: String) -> int:
	if not FileAccess.file_exists(path):
		return -1
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var raw := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(raw) if not raw.is_empty() else null
	if not (parsed is Dictionary):
		return -1
	var payload: Dictionary = {}
	if (parsed as Dictionary).get(GameData.SAVE_KEY) is Dictionary:
		payload = (parsed as Dictionary)[GameData.SAVE_KEY]
	var resources: Dictionary = {}
	if payload.get("resources") is Dictionary:
		resources = payload["resources"]
	return int(resources.get("gold", -1))


func _run_storage_safe_replace_tests() -> void:
	await PillowfortStorage.clear()
	var seed_res: Dictionary = await PillowfortStorage.set_value(GameData.SAVE_KEY, {"resources": {"gold": 100}})
	_assert_eq("ARCH14_storage_seed_written", bool(seed_res["ok"]), true)

	# A platform that refuses to rename over an existing file must fall back to a verified
	# in-place replace with a backup copy, not remove the live file first.
	PillowfortStorage.force_rename_error = true
	var replaced: Dictionary = await PillowfortStorage.set_value(GameData.SAVE_KEY, {"resources": {"gold": 200}})
	PillowfortStorage.force_rename_error = false
	_assert_eq("ARCH14_storage_rename_fail_write_ok", bool(replaced["ok"]), true)
	_assert_eq("ARCH14_storage_rename_fail_live_gold", _read_store_gold("user://pillowfort_storage.json"), 200)
	_assert_eq("ARCH14_storage_rename_fail_prev_removed", FileAccess.file_exists("user://pillowfort_storage.json.prev"), false)
	var cached: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_storage_rename_fail_cache_gold", int((cached["data"] as Dictionary)["resources"]["gold"]), 200)

	# Crash window: a verified copy of the last good store exists, then the live file is
	# damaged. Loading and the restore helper must both use that copy, never empty data.
	_assert_eq("ARCH14_storage_prev_copy_ok", PillowfortStorage._copy_live_store_to_prev(), true)
	var damage := FileAccess.open("user://pillowfort_storage.json", FileAccess.WRITE)
	damage.store_string("{broken")
	damage.close()
	PillowfortStorage._local_loaded = false
	PillowfortStorage._local_store = {}
	var recovered: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_storage_corrupt_live_recovers_prev", int((recovered["data"] as Dictionary)["resources"]["gold"]), 200)
	PillowfortStorage._restore_previous_store()
	_assert_eq("ARCH14_storage_restore_prev_gold", _read_store_gold("user://pillowfort_storage.json"), 200)
	await PillowfortStorage.clear()
	DirAccess.remove_absolute("user://pillowfort_storage.json.corrupt")


# --- Pause menu "save and return to title" must stay in the round when the write fails ---

func _find_button(node: Node, label: String) -> Button:
	for child in node.get_children():
		if child is Button and str((child as Button).text) == label:
			return child as Button
		var found := _find_button(child, label)
		if found != null:
			return found
	return null


func _run_exit_button_failure_test(packed: PackedScene, valid_v8: Dictionary) -> void:
	await PillowfortStorage.clear()
	var c: Node = _make_ctrl(packed, valid_v8)
	var first: Dictionary = await c._save_checkpoint()
	_assert_eq("ARCH14_exit_first_save_ok", bool(first["ok"]), true)
	c.resources["gold"] = 200
	PillowfortStorage.force_write_error = "SIMULATED_IO_DENIED"
	var title_btn: Button = _find_button(c.pause_modal, "保存并返回主菜单")
	_assert_true("ARCH14_exit_button_found", title_btn != null)
	c.pause_modal.visible = true
	if title_btn != null:
		title_btn.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
	_assert_true("ARCH14_exit_failure_stays_in_round", get_tree().current_scene == self)
	_assert_eq("ARCH14_exit_failure_last_save_ok", bool(c.last_save_result.get("ok", true)), false)
	_assert_eq("ARCH14_exit_failure_pause_still_open", bool(c.pause_modal.visible), true)
	var disk_fail: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_exit_failure_disk_kept_145", int((disk_fail["data"] as Dictionary)["resources"]["gold"]), 145)
	PillowfortStorage.force_write_error = ""

	# Retry from the same round: one shared success judgment writes 200, and a restarted
	# scene reads the same 200 from storage.
	var retry: Dictionary = await PersistenceOps._save_and_report_failure(c)
	_assert_eq("ARCH14_exit_retry_ok", bool(retry["ok"]), true)
	var disk_retry: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("ARCH14_exit_retry_disk_gold_200", int((disk_retry["data"] as Dictionary)["resources"]["gold"]), 200)
	c.queue_free()
	await get_tree().process_frame
	var restarted: Node = _make_ctrl(packed, disk_retry["data"] as Dictionary)
	_assert_eq("ARCH14_exit_restart_gold_200", int(restarted.resources["gold"]), 200)
	restarted.queue_free()
	await get_tree().process_frame
	await PillowfortStorage.clear()


# --- Loading a save whose buildings satisfy an unfinished milestone must not run the reward/save ---

func _resources_int_map(ctrl: Node) -> Dictionary:
	var out: Dictionary = {}
	for k in ctrl.resources.keys():
		out[str(k)] = int(ctrl.resources[k])
	return out


func _live_resident_ids(ctrl: Node) -> Array[int]:
	var ids: Array[int] = []
	for v in ctrl.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead):
			ids.append(int(v.resident_id))
	ids.sort()
	return ids


func _live_resident_names_for_id(ctrl: Node, rid: int) -> Array[String]:
	var names: Array[String] = []
	for v in ctrl.villagers:
		if is_instance_valid(v) and not v.is_queued_for_deletion() and not bool(v.is_dead) and int(v.resident_id) == rid:
			names.append(str(v.villager_name))
	return names


func _find_open_build_cell(ctrl: Node, btype: String) -> Vector2i:
	var best := Vector2i(9999, 9999)
	var best_dist: int = 999999
	for y in range(-9, 10):
		for x in range(-9, 10):
			var cell := Vector2i(x, y)
			if not ctrl.can_place_building_terrain_only(btype, cell):
				continue
			var dist: int = x * x + y * y
			if dist < best_dist:
				best_dist = dist
				best = cell
	return best


func _reward_for_milestone(mid: String) -> Dictionary:
	for m in GameData.MILESTONES:
		if str(m["id"]) == mid:
			return m["reward"] as Dictionary
	return {}


func _run_milestone_load_regression_tests(packed: PackedScene) -> void:
	await PillowfortStorage.clear()
	var expected_resources: Dictionary = {
		"wood": 60, "stone": 40, "ore": 12, "iron": 0, "tools": 0,
		"food": 30, "flour": 4, "ration": 8, "water": 30, "gold": 100,
		"blueprint": 1, "wool": 0, "cloth": 0, "clothes": 4, "fruit": 0, "ale": 2,
	}
	# Minimal self-contained save: one resident #1 阿木 and the two buildings that satisfy
	# m_food_chain (+12 flour, +25 gold, +1 villager). The milestone is intentionally unfinished.
	var minimal_save: Dictionary = {
		"schemaVersion": 8,
		"world_seed": 20261214,
		"difficulty": 1,
		"resources": expected_resources.duplicate(true),
		"total_days_survived": 3,
		"season_index": 0,
		"day_in_season": 1,
		"year": 1,
		"morale": 80.0,
		"completed_milestones": {},
		"villagers_data": [
			{
				"resident_id": 1, "name": "阿木", "trait_id": "industrious",
				"talent_id": "artisan", "affinity": 0, "gifts_today": 0,
				"job_xp": {}, "birth_day": -1,
			},
		],
		"buildings": [
			{"type": "windmill", "level": 1, "cx": -4, "cy": 3, "hp": 125.0, "target_mode": 0},
			{"type": "bakery", "level": 1, "cx": -3, "cy": 3, "hp": 120.0, "target_mode": 0},
		],
		"extensions": {"people": {"next_id": 2, "assignments": []}},
	}
	var seeded: Dictionary = await PillowfortStorage.set_value(GameData.SAVE_KEY, minimal_save)
	_assert_eq("MILESTONE_LOAD_seed_ok", bool(seeded.get("ok", false)), true)
	var store_before: Dictionary = _read_local_store_file()
	var store_before_json: String = JSON.stringify(store_before)
	var disk_before: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var disk_before_json: String = JSON.stringify(disk_before.get("data", {}))
	var disk_before_hash: String = disk_before_json.sha256_text()
	var store_before_hash: String = store_before_json.sha256_text()

	var c_load: Node = _make_ctrl(packed, minimal_save)
	# Let any stray deferred save coroutine finish before checking disk/cache.
	await get_tree().process_frame
	await get_tree().process_frame
	var load_ids: Array[int] = _live_resident_ids(c_load)
	var rid1_names: Array[String] = _live_resident_names_for_id(c_load, 1)
	var load_snapshot: Dictionary = {
		"villagers": c_load.villagers.size(),
		"resident_ids": load_ids,
		"rid1_names": rid1_names,
		"resources": _resources_int_map(c_load),
		"completed_milestones": c_load.completed_milestones.duplicate(true),
		"last_save_bytes": int(c_load.last_save_bytes),
		"last_save_result": c_load.last_save_result.duplicate(true),
	}
	print("SNAPSHOT_MILESTONE_LOAD | ", JSON.stringify(load_snapshot))
	_assert_eq("MILESTONE_LOAD_resident_count_unchanged", load_ids.size(), 1)
	_assert_eq("MILESTONE_LOAD_resident_ids_only_1", load_ids, [1])
	_assert_eq("MILESTONE_LOAD_villager_nodes_1", c_load.villagers.size(), 1)
	_assert_eq("MILESTONE_LOAD_no_extra_rid1_am", rid1_names, ["阿木"])
	_assert_eq("MILESTONE_LOAD_completed_milestones_unchanged", c_load.completed_milestones.duplicate(true), {})
	_assert_eq("MILESTONE_LOAD_resources_unchanged", _resources_int_map(c_load), expected_resources)
	_assert_eq("MILESTONE_LOAD_no_extra_gold_reward", int(c_load.resources.get("gold", -1)), 100)
	_assert_eq("MILESTONE_LOAD_no_extra_flour_reward", int(c_load.resources.get("flour", -1)), 4)
	_assert_eq("MILESTONE_LOAD_no_premature_save_bytes", int(c_load.last_save_bytes), 0)
	_assert_true("MILESTONE_LOAD_no_save_result", c_load.last_save_result.is_empty(), str(c_load.last_save_result))
	var disk_after: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("MILESTONE_LOAD_storage_payload_unchanged", JSON.stringify(disk_after.get("data", {})).sha256_text(), disk_before_hash)
	_assert_eq("MILESTONE_LOAD_disk_file_unchanged", JSON.stringify(_read_local_store_file()).sha256_text(), store_before_hash)
	var stored_after_load: Dictionary = disk_after.get("data", {}) as Dictionary
	_assert_eq("MILESTONE_LOAD_stored_villager_count_1", (stored_after_load.get("villagers_data", []) as Array).size(), 1)
	_assert_eq("MILESTONE_LOAD_stored_building_count_2", (stored_after_load.get("buildings", []) as Array).size(), 2)
	c_load.queue_free()
	await get_tree().process_frame

	# Normal player building after load must still grant the milestone reward and save it once.
	await PillowfortStorage.clear()
	var c_build: Node = _make_ctrl(packed)
	var wm_cell: Vector2i = _find_open_build_cell(c_build, "windmill")
	_assert_true("MILESTONE_BUILD_has_windmill_cell", wm_cell.x != 9999, str(wm_cell))
	var wm_bid: int = c_build._spawn_building("windmill", wm_cell, false)
	_assert_true("MILESTONE_BUILD_windmill_placed", wm_bid != -1, str(wm_cell))
	_assert_eq("MILESTONE_BUILD_food_chain_not_done_yet", c_build.completed_milestones.has("m_food_chain"), false)
	var villagers_before: int = c_build.villagers.size()
	var ids_before: Array[int] = _live_resident_ids(c_build)
	var resources_before: Dictionary = _resources_int_map(c_build)

	var bk_cell: Vector2i = _find_open_build_cell(c_build, "bakery")
	_assert_true("MILESTONE_BUILD_has_bakery_cell", bk_cell.x != 9999, str(bk_cell))
	var bk_bid: int = c_build._spawn_building("bakery", bk_cell, false)
	_assert_true("MILESTONE_BUILD_bakery_placed", bk_bid != -1, str(bk_cell))
	var expected_after: Dictionary = resources_before.duplicate()
	var bakery_cost: Dictionary = (GameData.BUILDINGS["bakery"] as Dictionary).get("cost", {})
	for ck in bakery_cost.keys():
		expected_after[str(ck)] = int(expected_after.get(str(ck), 0)) - int(bakery_cost[ck])
	var reward: Dictionary = _reward_for_milestone("m_food_chain")
	for rk in reward.keys():
		if str(rk) == "new_villager":
			continue
		expected_after[str(rk)] = int(expected_after.get(str(rk), 0)) + int(reward[rk])
	var build_ids: Array[int] = _live_resident_ids(c_build)
	var unique_ids: Dictionary = {}
	for rid in build_ids:
		unique_ids[rid] = true
	_assert_eq("MILESTONE_BUILD_completed_and_rewarded", c_build.completed_milestones.get("m_food_chain", false), true)
	_assert_eq("MILESTONE_BUILD_resources_cost_and_reward", _resources_int_map(c_build), expected_after)
	_assert_eq("MILESTONE_BUILD_new_villager_added", c_build.villagers.size(), villagers_before + 1)
	_assert_eq("MILESTONE_BUILD_resident_ids_unique", unique_ids.size(), build_ids.size())
	_assert_eq("MILESTONE_BUILD_existing_ids_preserved", build_ids.slice(0, ids_before.size()), ids_before)
	_assert_true("MILESTONE_BUILD_reward_checkpoint_saved", int(c_build.last_save_bytes) > 0 and bool(c_build.last_save_result.get("ok", false)), "bytes=%d result=%s" % [int(c_build.last_save_bytes), str(c_build.last_save_result)])
	var build_disk: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var saved_payload: Dictionary = build_disk.get("data", {}) as Dictionary
	_assert_eq("MILESTONE_BUILD_disk_has_milestone", bool((saved_payload.get("completed_milestones", {}) as Dictionary).get("m_food_chain", false)), true)
	_assert_eq("MILESTONE_BUILD_disk_villager_count_matches", (saved_payload.get("villagers_data", []) as Array).size(), c_build.villagers.size())
	c_build.queue_free()
	await get_tree().process_frame
	await PillowfortStorage.clear()
