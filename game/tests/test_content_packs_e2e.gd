# Usage: godot --headless --path game res://tests/test_content_packs_e2e.tscn
# Runtime: Godot 4.5+ GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Exercises ARCH-24/29 through GameData's real startup loader on user://content_packs:
# install full data packs, plant/harvest/reload a pack crop, uninstall and reinstall them,
# run missing-dependency, full-cycle, version-too-high and malformed-pack cases, and compare
# the original save hash after every rejected load.
# Does not: Touch res:// pack files, player saves, or allow scripts inside packs.
extends Node

const PackLoader = preload("res://content/pack_loader.gd")

const FIXTURE_DIR: String = "res://tests/fixtures/content_packs"
const PACK_DIR: String = "user://content_packs"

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


func _assert_contains(label: String, haystack: String, needle: String) -> void:
	_assert_true(label, haystack.contains(needle), "needle=%s text=%s" % [needle, haystack.left(300)])


func _ready() -> void:
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	call_deferred("_run_all")


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	_clear_pack_dir()
	await PillowfortStorage.clear()

	# --- 1. Base-only startup: formal reload path, no residue, playable world ---
	var base_reload: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_base_only_ok", bool(base_reload.get("ok", false)), str(base_reload.get("error", "")))
	_assert_eq("PACK_base_only_ids", _ids_text(base_reload), "base")
	_assert_eq("PACK_base_only_file_count", (base_reload.get("files", []) as Array).size(), 0)
	_assert_true("PACK_base_notice_hidden", not GameData.is_content_pack_notice_visible())
	for legacy_id in ["campfire", "warehouse", "house", "farm", "windmill", "bakery"]:
		_assert_eq("PACK_base_legacy_building_%s" % legacy_id, GameData.BUILDINGS.has(legacy_id), true)
	var c_base: Node = _make_ctrl(packed)
	c_base.time_scale = 1.0
	c_base.step_world_simulation(1.0)
	_assert_true("PACK_base_only_playable", c_base.villagers.size() >= 4 and int(c_base.resources.get("gold", 0)) > 0, "villagers=%d gold=%d" % [c_base.villagers.size(), int(c_base.resources.get("gold", 0))])
	c_base.queue_free()
	await get_tree().process_frame

	# --- 2. Install two real JSON packs (demo_tea depends on demo_seeds) ---
	_install("demo_seeds.json")
	_install("demo_tea.json")
	var full_reload: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_full_install_ok", bool(full_reload.get("ok", false)), str(full_reload.get("error", "")))
	_assert_eq("PACK_full_install_ids", _ids_text(full_reload), "base,demo_seeds,demo_tea")
	_assert_eq("PACK_full_install_file_count", (full_reload.get("files", []) as Array).size(), 2)
	_assert_true("PACK_crop_registered", GameData.SEASONAL_CROPS.has("demo_goji") and GameData.SEASONAL_CROPS.has("demo_cloud_tea"))
	_assert_eq("PACK_item_name_from_pack", GameData.get_item_name("demo_herb"), "灵草")
	_assert_true("PACK_item_icon_from_pack", GameData.get_item_icon("demo_herb") != null)
	_assert_eq("PACK_crop_name_from_pack", GameData.get_item_name("demo_goji"), "枸杞")

	var original: Dictionary = await _build_original_save(packed)
	_assert_true("PACK_original_save_written", bool(original.get("save_ok", false)))
	_assert_true("PACK_original_harvested", int(original.get("qty", 0)) > 0, "qty=%d" % int(original.get("qty", 0)))
	_assert_true("PACK_save_lists_base", (original.get("pack_ids", []) as Array).has("base"))
	_assert_true("PACK_save_lists_seeds", (original.get("pack_ids", []) as Array).has("demo_seeds"))
	_assert_true("PACK_save_lists_tea", (original.get("pack_ids", []) as Array).has("demo_tea"))

	# --- 3. Uninstall both packs: save must stay untouched and load must block overwrite ---
	_clear_pack_dir()
	var off_reload: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_uninstall_reload_ok", bool(off_reload.get("ok", false)))
	_assert_eq("PACK_uninstall_ids", _ids_text(off_reload), "base")
	_assert_true("PACK_uninstall_crop_gone", not GameData.SEASONAL_CROPS.has("demo_goji"))
	var c_off: Node = _make_ctrl(packed, original["snapshot"] as Dictionary)
	_assert_true("PACK_uninstall_blocks_overwrite", bool(c_off.save_overwrite_blocked))
	_assert_eq("PACK_uninstall_reason", str(c_off.last_pack_recovery_info.get("reason", "")), "missing_content_packs")
	_assert_contains("PACK_uninstall_alert_lists_missing", str(c_off.alert_label.text), "demo_seeds")
	var off_attempt: Dictionary = await c_off._save_checkpoint()
	_assert_true("PACK_uninstall_save_rejected", not bool(off_attempt.get("ok", true)))
	var off_disk: Dictionary = await _get_save_data()
	_assert_eq("PACK_uninstall_hash_unchanged", _save_hash(off_disk), str(original["hash"]))
	c_off.queue_free()
	await get_tree().process_frame

	# --- 4. Reinstall: same save loads, crop and quantity recover, hash unchanged ---
	_install("demo_seeds.json")
	_install("demo_tea.json")
	var on_reload: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_reinstall_ok", bool(on_reload.get("ok", false)))
	_assert_eq("PACK_reinstall_ids", _ids_text(on_reload), "base,demo_seeds,demo_tea")
	var pre_reinstall_disk: Dictionary = await _get_save_data()
	_assert_eq("PACK_reinstall_pre_hash", _save_hash(pre_reinstall_disk), str(original["hash"]))
	var disk_after_reinstall: Dictionary = await _get_save_data()
	var c_on: Node = _make_ctrl(packed, disk_after_reinstall)
	_assert_true("PACK_reinstall_loads", not bool(c_on.save_overwrite_blocked))
	_assert_eq("PACK_reinstall_gold", int(c_on.resources.get("gold", 0)), 321)
	var farm_bid: int = c_on._find_building_by_cell_and_type(Vector2i(3, 2), "farm")
	_assert_eq("PACK_reinstall_crop", str(c_on.buildings[farm_bid].get("crop_id", "")), "demo_goji")
	_assert_eq("PACK_reinstall_qty", int(c_on.specialty_crops.get("demo_goji", 0)), int(original["qty"]))
	c_on.queue_free()
	await get_tree().process_frame

	# --- 5. Missing dependency: reject whole set, show base, keep save hash ---
	_clear_pack_dir()
	_install("demo_tea.json")
	var dep_res: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_missing_dep_rejected", not bool(dep_res.get("ok", true)))
	var dep_err: Dictionary = _find_error(dep_res, "missing_dependency")
	_assert_true("PACK_missing_dep_code", not dep_err.is_empty(), str(dep_res.get("errors", [])))
	_assert_contains("PACK_missing_dep_source", str(dep_err.get("source", "")), "demo_tea.json")
	_assert_contains("PACK_missing_dep_notice", GameData.get_content_pack_notice(), "demo_seeds")
	_assert_true("PACK_missing_dep_notice_visible", GameData.is_content_pack_notice_visible())
	_assert_eq("PACK_missing_dep_ids", _ids_text(GameData.get_content_pack_status()), "base")
	_assert_true("PACK_missing_dep_no_partial_crop", not GameData.SEASONAL_CROPS.has("demo_cloud_tea"))
	var dep_disk: Dictionary = await _get_save_data()
	_assert_eq("PACK_missing_dep_hash_unchanged", _save_hash(dep_disk), str(original["hash"]))

	# --- 6. Full dependency ring is reported and no pack is half-registered ---
	_clear_pack_dir()
	_install("demo_cycle_a.json")
	_install("demo_cycle_b.json")
	var cycle_res: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_cycle_rejected", not bool(cycle_res.get("ok", true)))
	var cycle_err: Dictionary = _find_error(cycle_res, "cyclic_dependency")
	_assert_true("PACK_cycle_code", not cycle_err.is_empty(), str(cycle_res.get("errors", [])))
	_assert_contains("PACK_cycle_full_ring", str(cycle_err.get("message", "")), "demo_cycle_a -> demo_cycle_b -> demo_cycle_a")
	_assert_contains("PACK_cycle_notice", GameData.get_content_pack_notice(), "demo_cycle_a -> demo_cycle_b -> demo_cycle_a")
	_assert_eq("PACK_cycle_active_base_only", GameData.active_content_packs.size(), 1)
	var cycle_disk: Dictionary = await _get_save_data()
	_assert_eq("PACK_cycle_hash_unchanged", _save_hash(cycle_disk), str(original["hash"]))

	# --- 7. Pack version too high: old save is preserved, then restore succeeds ---
	_clear_pack_dir()
	_install("demo_seeds.json")
	_install("demo_tea_v99.json")
	var high_reload: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_high_version_installs", bool(high_reload.get("ok", false)), str(high_reload.get("error", "")))
	var c_high: Node = _make_ctrl(packed, original["snapshot"] as Dictionary)
	_assert_true("PACK_high_version_blocks_overwrite", bool(c_high.save_overwrite_blocked))
	_assert_eq("PACK_high_version_reason", str(c_high.last_pack_recovery_info.get("reason", "")), "pack_version_too_high")
	_assert_contains("PACK_high_version_alert", str(c_high.alert_label.text), "demo_tea")
	var high_attempt: Dictionary = await c_high._save_checkpoint()
	_assert_true("PACK_high_version_save_rejected", not bool(high_attempt.get("ok", true)))
	var high_disk: Dictionary = await _get_save_data()
	_assert_eq("PACK_high_version_hash_unchanged", _save_hash(high_disk), str(original["hash"]))
	c_high.queue_free()
	await get_tree().process_frame

	# --- 8. Strict per-file diagnostics: file, field and code for each rejection ---
	var bad_cases: Array[Dictionary] = [
		{"fixture": "demo_bad_icon.json", "code": "missing_sprite", "field": "icon"},
		{"fixture": "demo_dup_crop.json", "code": "duplicate_id", "field": "id"},
		{"fixture": "demo_bad_recipe.json", "code": "missing_recipe_ref", "field": "inputs.ghost_grain"},
		{"fixture": "demo_negative_duration.json", "code": "negative_duration", "field": "duration"},
		{"fixture": "demo_bad_json.json", "code": "invalid_json", "field": "manifest"},
		{"fixture": "demo_script_pack.json", "code": "script_execution_disabled", "field": "scripts"},
	]
	for case in bad_cases:
		_clear_pack_dir()
		_install(str(case["fixture"]))
		var bad_res: Dictionary = GameData.reload_content_packs()
		_assert_true("PACK_bad_%s_rejected" % str(case["code"]), not bool(bad_res.get("ok", true)), str(bad_res.get("error", "")))
		var bad_err: Dictionary = _find_error(bad_res, str(case["code"]))
		_assert_true("PACK_bad_%s_found" % str(case["code"]), not bad_err.is_empty(), str(bad_res.get("errors", [])))
		_assert_contains("PACK_bad_%s_file" % str(case["code"]), str(bad_err.get("source", bad_err.get("file", ""))), str(case["fixture"]))
		_assert_eq("PACK_bad_%s_field" % str(case["code"]), str(bad_err.get("field", "")), str(case["field"]))
		_assert_true("PACK_bad_%s_notice_visible" % str(case["code"]), GameData.is_content_pack_notice_visible())
		_assert_eq("PACK_bad_%s_active_base_only" % str(case["code"]), GameData.active_content_packs.size(), 1)

	# --- 9. Duplicate pack ID across two files names both files ---
	_clear_pack_dir()
	_install("demo_seeds.json")
	_install("demo_duplicate_seeds.json")
	var dup_res: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_duplicate_file_id_rejected", not bool(dup_res.get("ok", true)))
	var dup_err: Dictionary = _find_error(dup_res, "duplicate_pack_id")
	_assert_true("PACK_duplicate_file_id_code", not dup_err.is_empty(), str(dup_res.get("errors", [])))
	_assert_contains("PACK_duplicate_file_id_both_names", str(dup_err.get("message", "")), "demo_seeds.json")
	_assert_contains("PACK_duplicate_file_id_second_name", str(dup_err.get("message", "")), "demo_duplicate_seeds.json")
	var dup_disk: Dictionary = await _get_save_data()
	_assert_eq("PACK_duplicate_file_id_hash_unchanged", _save_hash(dup_disk), str(original["hash"]))

	# --- 10. Cleanup and return to base only ---
	_clear_pack_dir()
	var final_reload: Dictionary = GameData.reload_content_packs()
	_assert_true("PACK_final_base_reload_ok", bool(final_reload.get("ok", false)))
	_assert_eq("PACK_final_base_ids", _ids_text(final_reload), "base")
	_assert_true("PACK_final_notice_hidden", not GameData.is_content_pack_notice_visible())
	await PillowfortStorage.clear()

	SfxManager.set_muted(true)
	SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_ARCH2429_CONTENT_PACK_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)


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


func _build_original_save(packed: PackedScene) -> Dictionary:
	var ctrl: Node = _make_ctrl(packed)
	ctrl.season_index = 0
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(3, 2), true)
	ctrl.set_farm_crop(farm_bid, "demo_goji", true)
	var planted: bool = str(ctrl.buildings[farm_bid].get("crop_id", "")) == "demo_goji"
	ctrl.buildings[farm_bid]["prod_timer"] = 5.95
	ctrl._tick_buildings(1.0)
	ctrl.resources["gold"] = 321
	var qty: int = int(ctrl.specialty_crops.get("demo_goji", 0))
	var save_res: Dictionary = await ctrl._save_checkpoint()
	var disk: Dictionary = await _get_save_data()
	var pack_ids: Array[String] = []
	var exts: Dictionary = disk.get("extensions", {}) if disk.get("extensions") is Dictionary else {}
	var refs: Array = exts.get("content_packs", []) if exts.get("content_packs") is Array else []
	for ref in refs:
		if ref is Dictionary:
			pack_ids.append(str((ref as Dictionary).get("id", "")))
	var result: Dictionary = {
		"save_ok": bool(save_res.get("ok", false)) and planted,
		"snapshot": JSON.parse_string(JSON.stringify(disk)) as Dictionary,
		"hash": _save_hash(disk),
		"qty": qty,
		"pack_ids": pack_ids,
	}
	ctrl.queue_free()
	await get_tree().process_frame
	return result


func _get_save_data() -> Dictionary:
	var res: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	return res.get("data", {}) as Dictionary


func _save_hash(data: Dictionary) -> String:
	return JSON.stringify(data).sha256_text()


func _ids_text(result: Dictionary) -> String:
	var ids: Array = result.get("loaded_ids", [])
	var parts: Array[String] = []
	for id in ids:
		parts.append(str(id))
	return ",".join(parts)


func _find_error(result: Dictionary, code: String) -> Dictionary:
	for err in result.get("errors", []):
		if err is Dictionary and str((err as Dictionary).get("code", "")) == code:
			return err as Dictionary
	return {}


func _clear_pack_dir() -> void:
	var dir: DirAccess = DirAccess.open(PACK_DIR)
	if dir == null:
		return
	for fname in dir.get_files():
		var err: int = dir.remove(fname)
		if err != OK:
			_assert_true("PACK_cleanup_%s" % fname, false, str(err))


func _install(fixture_name: String) -> void:
	var source: String = FIXTURE_DIR.path_join(fixture_name)
	if not FileAccess.file_exists(source):
		_assert_true("PACK_fixture_exists_%s" % fixture_name, false)
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PACK_DIR))
	var target: String = PACK_DIR.path_join(fixture_name)
	var out: FileAccess = FileAccess.open(target, FileAccess.WRITE)
	if out == null:
		_assert_true("PACK_fixture_writable_%s" % fixture_name, false)
		return
	out.store_string(FileAccess.get_file_as_string(source))
	out.close()
