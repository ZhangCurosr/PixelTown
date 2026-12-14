# Usage: godot --headless --path game res://tests/test_save_compat_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies ARCH-04 cross-version save compatibility using immutable JSON fixtures (v7 legacy,
# v8 policy+families+events, v8 with unknown sibling keys) across _hydrate_from_save ->
# _build_save_dict -> JSON text roundtrips, double-load non-reward, and fresh settlement isolation.
# Does not: Modify fixture files or read player saves.
extends Node

const SavePipeline = preload("res://infrastructure/persistence/save_pipeline.gd")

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
