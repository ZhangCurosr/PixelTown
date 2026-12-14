# Usage: python tools/run_scenes.py ui_boundary
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies UI boundary commands: HUD tax cycling and label refresh, speed command and
# speed buttons, upgrade cost deduction at the building's actual level and max-level refusal,
# repair cost deduction and insufficient-resource guard, demolish refund and cell cleanup.
# Does not: Write player saves; launched from an isolated test project copy.
extends Node

const ContentBuildings = preload("res://content/buildings.gd")
const ContentTown = preload("res://content/town.gd")
const ConstructionOps = preload("res://scripts/controller/construction.gd")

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


func _negated(cost: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key in cost.keys():
		out[key] = -int(cost[key])
	return out


func _refund_of(cost: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key in cost.keys():
		var refund: int = int(floor(float(cost[key]) * 0.5))
		if refund > 0:
			out[key] = refund
	return out


func _assert_resource_delta(label: String, before: Dictionary, after: Dictionary, expected_delta: Dictionary) -> void:
	var ok: bool = true
	var details: Array[String] = []
	for key in before.keys():
		var actual_delta: int = int(after.get(key, 0)) - int(before.get(key, 0))
		var expected: int = int(expected_delta.get(key, 0))
		if actual_delta != expected:
			ok = false
			details.append("%s actual=%d expected=%d" % [str(key), actual_delta, expected])
	_assert_true(label, ok, "; ".join(details))


func _ready() -> void:
	if PillowfortStorage != null:
		PillowfortStorage.set_process(false)
	call_deferred("_run_all")


func _run_all() -> void:
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	await get_tree().process_frame
	await get_tree().process_frame
	ctrl.time_scale = 0.0

	# Tax cycling through the HUD tax button.
	var tax_btn: Button = ctrl.tax_btn
	_assert_true("UI_tax_button_exists", tax_btn != null)
	if tax_btn != null:
		for i in range(ContentTown.TAX_RATES.size()):
			var prev_idx: int = int(ctrl.tax_rate_index)
			tax_btn.pressed.emit()
			var next_idx: int = (prev_idx + 1) % ContentTown.TAX_RATES.size()
			_assert_eq("UI_tax_cycle_%d_index" % i, int(ctrl.tax_rate_index), next_idx)
			_assert_eq("UI_tax_cycle_%d_label" % i, tax_btn.text, "税:" + str(ContentTown.TAX_RATES[next_idx]["name"]))

	# Speed changes through the scene command and the HUD speed button.
	ctrl._set_time_scale(2.0)
	_assert_eq("UI_speed_command_2x", float(ctrl.time_scale), 2.0)
	_assert_eq("UI_speed_refresh_2x", float(ctrl._last_speed_scale), 2.0)
	var speed_btn_3x: Button = ctrl.speed_buttons.get(3.0, null) as Button
	_assert_true("UI_speed_button_3x_exists", speed_btn_3x != null)
	if speed_btn_3x != null:
		speed_btn_3x.pressed.emit()
		_assert_eq("UI_speed_button_3x", float(ctrl.time_scale), 3.0)
		_assert_eq("UI_speed_refresh_3x", float(ctrl._last_speed_scale), 3.0)
	ctrl._set_time_scale(0.0)
	_assert_eq("UI_speed_command_pause", float(ctrl.time_scale), 0.0)

	# Upgrade costs are deducted at the building's actual level and refused at max level.
	ctrl.resources["wood"] = 500
	ctrl.resources["stone"] = 500
	ctrl.resources["gold"] = 500
	ctrl.resources["iron"] = 50
	ctrl.resources["water"] = 200
	ctrl.resources["blueprint"] = 5
	var house_bid: int = ctrl._spawn_building("house", Vector2i(6, 6), true, 1)
	_assert_true("UI_upgrade_spawn_house", house_bid != -1 and ctrl.buildings.has(house_bid))
	ctrl.selected_building_id = house_bid
	var cost_lv1: Dictionary = ContentBuildings.get_upgrade_cost("house", 1)
	_assert_eq("UI_upgrade_cost_forward_lv1", GameData.get_upgrade_cost("house", 1), cost_lv1)
	var before_lv1: Dictionary = ctrl.resources.duplicate(true)
	ctrl._upgrade_selected_building()
	_assert_eq("UI_upgrade_lv1_to_lv2", int(ctrl.buildings[house_bid]["level"]), 2)
	_assert_resource_delta("UI_upgrade_lv1_exact_cost", before_lv1, ctrl.resources, _negated(cost_lv1))

	var cost_lv2: Dictionary = ContentBuildings.get_upgrade_cost("house", 2)
	_assert_true("UI_upgrade_cost_forward_lv2", GameData.get_upgrade_cost("house", 2) == cost_lv2 and not cost_lv2.is_empty())
	var before_lv2: Dictionary = ctrl.resources.duplicate(true)
	ctrl._upgrade_selected_building()
	_assert_eq("UI_upgrade_lv2_to_lv3", int(ctrl.buildings[house_bid]["level"]), 3)
	_assert_resource_delta("UI_upgrade_lv2_exact_cost", before_lv2, ctrl.resources, _negated(cost_lv2))

	_assert_true("UI_upgrade_cost_max_empty", GameData.get_upgrade_cost("house", 3).is_empty())
	var before_max: Dictionary = ctrl.resources.duplicate(true)
	ctrl._upgrade_selected_building()
	_assert_eq("UI_upgrade_max_level_stays", int(ctrl.buildings[house_bid]["level"]), 3)
	_assert_resource_delta("UI_upgrade_max_no_charge", before_max, ctrl.resources, {})

	var cmd_bid: int = ctrl._spawn_building("house", Vector2i(8, 8), true, 1)
	var before_cmd: Dictionary = ctrl.resources.duplicate(true)
	var cmd_res: Dictionary = ConstructionOps.upgrade_building(ctrl, cmd_bid)
	_assert_eq("UI_upgrade_command_ok", bool(cmd_res.get("ok", false)), true)
	_assert_eq("UI_upgrade_command_level", int(ctrl.buildings[cmd_bid]["level"]), 2)
	_assert_resource_delta("UI_upgrade_command_exact_cost", before_cmd, ctrl.resources, _negated(cost_lv1))

	# Repair deducts the fixed cost only when damaged and affordable.
	ctrl.selected_building_id = house_bid
	ctrl.damage_building(house_bid, 40.0)
	var before_repair: Dictionary = ctrl.resources.duplicate(true)
	ctrl._repair_selected_building()
	_assert_eq("UI_repair_hp_restored", float(ctrl.buildings[house_bid]["hp"]), float(ctrl.buildings[house_bid]["max_hp"]))
	_assert_resource_delta("UI_repair_exact_cost", before_repair, ctrl.resources, {"wood": -6, "stone": -4})

	ctrl.damage_building(house_bid, 40.0)
	var hp_before_fail: float = float(ctrl.buildings[house_bid]["hp"])
	var wood_saved: int = int(ctrl.resources["wood"])
	var stone_saved: int = int(ctrl.resources["stone"])
	ctrl.resources["wood"] = 5
	var before_repair_fail: Dictionary = ctrl.resources.duplicate(true)
	ctrl._repair_selected_building()
	_assert_eq("UI_repair_insufficient_keeps_hp", float(ctrl.buildings[house_bid]["hp"]), hp_before_fail)
	_assert_resource_delta("UI_repair_insufficient_no_partial_cost", before_repair_fail, ctrl.resources, {})
	ctrl.resources["wood"] = wood_saved
	ctrl.resources["stone"] = stone_saved

	# Demolish refunds half of the building's base cost and clears its cell.
	var demo_bid: int = ctrl._spawn_building("house", Vector2i(10, 10), true, 1)
	var demo_cell: Vector2i = ctrl.buildings[demo_bid]["cell"]
	ctrl.resources["wood"] = 100
	ctrl.resources["stone"] = 100
	var refund: Dictionary = _refund_of(ContentBuildings.BUILDINGS["house"]["cost"])
	var before_demo: Dictionary = ctrl.resources.duplicate(true)
	ctrl._demolish_building(demo_bid)
	_assert_eq("UI_demolish_removed_building", ctrl.buildings.has(demo_bid), false)
	_assert_eq("UI_demolish_clears_occupancy", ctrl.occupancy.has(demo_cell), false)
	_assert_resource_delta("UI_demolish_exact_refund", before_demo, ctrl.resources, refund)

	ctrl.queue_free()
	await get_tree().process_frame
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame
	await get_tree().create_timer(0.2).timeout
	await get_tree().process_frame
	if _failures.is_empty():
		print("ALL_UI_BOUNDARY_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
