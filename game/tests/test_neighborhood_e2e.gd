# Usage: godot --path game res://tests/test_neighborhood_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 08-A through 08-D (3 Manhattan rules & tie-breakers, 0.5 avg happiness without 100-frame drift,
# 1.10 bakery non-stacking & unchanged batch input, read-only hover preview & 3->4 disappear & inspector display,
# incremental dirty-radius invalidation vs full oracle across build/demolish/rebuild/damage/flowerbed/reload, and screenshots).
# Does not: Overwrite player saves when launched from an isolated test project copy.
extends Node

const TEST_WORLD_SEED: int = 9901
const TEST_PAD_CELLS: Array[Vector2i] = [
	Vector2i(-4, 0), Vector2i(-3, 0),
	Vector2i(-4, 4), Vector2i(-3, 4), Vector2i(-1, 4), Vector2i(0, 4),
	Vector2i(-2, 1), Vector2i(-1, 1),
]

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


func _assert_approx(label: String, actual: float, expected: float, eps: float = 0.001) -> void:
	if absf(actual - expected) <= eps:
		print("PASS | %s | actual=%.4f" % [label, actual])
	else:
		var msg := "FAIL | %s | actual=%.4f | expected=%.4f" % [label, actual, expected]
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


func _bid_labels(ctrl: Node) -> Dictionary:
	var labels: Dictionary = {}
	for bid in ctrl.buildings.keys():
		var b: Dictionary = ctrl.buildings[bid]
		var cell: Vector2i = b["cell"]
		labels[int(bid)] = "%s@(%d,%d)" % [str(b["type"]), cell.x, cell.y]
	return labels


func _verify_cache_matches_oracle(ctrl: Node, step_tag: String) -> void:
	var oracle: Dictionary = ctrl.compute_neighborhood_oracle_snapshot()
	var cached_avg: float = ctrl.get_average_house_neighborhood_score()
	_assert_approx("%s_avg_matches_oracle" % step_tag, cached_avg, float(oracle["avg_house_score"]))
	var bid_labels: Dictionary = _bid_labels(ctrl)
	var map_parts: Array[String] = []
	for bid in bid_labels.keys():
		map_parts.append("%d=%s" % [int(bid), str(bid_labels[bid])])
	map_parts.sort()
	print("BID_MAP | %s | %s" % [step_tag, " ".join(PackedStringArray(map_parts))])
	var per_bid: Dictionary = oracle["per_bid"]
	for bid in per_bid.keys():
		var cached: Dictionary = ctrl.get_building_neighborhood_info(int(bid))
		var exp: Dictionary = per_bid[bid]
		var label: String = str(bid_labels.get(int(bid), "bid_%d" % int(bid)))
		_assert_eq("%s_score_%s" % [step_tag, label], int(cached["house_score"]), int(exp["house_score"]))
		_assert_approx("%s_mult_%s" % [step_tag, label], float(cached["prod_mult"]), float(exp["prod_mult"]))


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


func _run_all() -> void:
	GameData.force_world_seed = TEST_WORLD_SEED
	var packed: PackedScene = load("res://scenes/main.tscn")

	# --- 08-A: Pure unit rules verification ---
	var r1: Dictionary = Neighborhood.evaluate_building("house", Vector2i(0, 0), [], [Vector2i(3, 0)], [Vector2i(1, 1)])
	_assert_eq("08A_flower11_smelter30_is_minus1", int(r1["house_score"]), -1)
	var r2: Dictionary = Neighborhood.evaluate_building("house", Vector2i(0, 0), [], [Vector2i(3, 0)], [Vector2i(1, 1), Vector2i(-1, 0)])
	_assert_eq("08A_second_flowerbed_no_stack", int(r2["house_score"]), -1)
	var r3: Dictionary = Neighborhood.evaluate_building("house", Vector2i(0, 0), [], [Vector2i(3, 1)], [Vector2i(1, 1), Vector2i(-1, 0)])
	_assert_eq("08A_smelter31_out_is_plus2", int(r3["house_score"]), 2)
	var r4: Dictionary = Neighborhood.evaluate_building("bakery", Vector2i(0, 0), [Vector2i(3, 0), Vector2i(0, 3)], [], [])
	_assert_eq("08A_tiebreak_smallest_x", r4["sources"][0]["cell"], Vector2i(0, 3))
	_assert_approx("08A_bakery_near_warehouse_110", float(r4["prod_mult"]), 1.10)

	# --- 08-B & 08-C & 08-D live scene integration ---
	var ctrl: Node = _make_ctrl(packed)
	ctrl.resources["wood"] = 400
	ctrl.resources["stone"] = 400
	ctrl.resources["water"] = 200
	ctrl.resources["flour"] = 100
	ctrl.resources["food"] = 100
	# Clear starting resource obstacles near center for clean grid layout
	for r_id in ctrl.resource_nodes.keys().duplicate():
		var rn: Dictionary = ctrl.resource_nodes[r_id]
		ctrl.occupancy.erase(rn["cell"])
		if is_instance_valid(rn["node"]):
			(rn["node"] as Node).queue_free()
	ctrl.resource_nodes.clear()
	# Random chunk landmarks can occupy the fixed test pad; this scene does not assert landmarks.
	ctrl._reset_landmarks_state()
	for pad_cell in TEST_PAD_CELLS:
		ctrl.surfaces.erase(pad_cell)
	var pad_blockers: Array[String] = []
	for pad_cell in TEST_PAD_CELLS:
		if not ctrl.is_cell_unlocked(pad_cell):
			pad_blockers.append("locked@%s" % str(pad_cell))
		if ctrl.get_terrain_at(pad_cell) == SurfaceRules.TERRAIN_WATER:
			pad_blockers.append("water@%s" % str(pad_cell))
		if ctrl.occupancy.has(pad_cell):
			pad_blockers.append("occ@%s" % str(pad_cell))
		if ctrl.landmark_cell_index.has(pad_cell):
			pad_blockers.append("landmark@%s" % str(pad_cell))
		if not ctrl.surface_at(pad_cell).is_empty():
			pad_blockers.append("surface@%s" % str(pad_cell))
	_assert_true("08B_test_pad_clear", pad_blockers.is_empty(), str(pad_blockers))
	# Set villagers to uniform fixed needs so _tick_happiness target is crystal clear
	for v in ctrl.villagers:
		v.hunger = 80.0
		v.thirst = 80.0
		v.clothing_need = 80.0
		v.entertainment_need = 80.0
		v.faith_need = 80.0
	ctrl.tax_rate_index = 1
	ctrl.celebration_buff_timer = 0.0

	# Spawn 2 houses cleanly on dry tiles: house A at (-4, 0) (+2 from flowerbed), house B at (-4, 4) (+2 - 3 = -1)
	var hA_cell := Vector2i(-4, 0)
	var hB_cell := Vector2i(-4, 4)
	var hA_bid: int = ctrl._spawn_building("house", hA_cell, true)
	var hB_bid: int = ctrl._spawn_building("house", hB_cell, true)
	_assert_true("08B_spawn_2_houses", hA_bid != -1 and hB_bid != -1)
	_assert_eq("08B_place_flowerbeds", bool(ctrl.place_surface_line("flowerbed", hA_cell + Vector2i(1, 0), hA_cell + Vector2i(1, 0))["ok"]), true)
	_assert_eq("08B_place_flowerbed_B", bool(ctrl.place_surface_line("flowerbed", hB_cell + Vector2i(1, 0), hB_cell + Vector2i(1, 0))["ok"]), true)

	# 08-C Read-only hover preview: hover smelter 3 tiles from hB_cell (-1, 4) vs 4 tiles from hB_cell (0, 4)
	# Also verify zero cache mutation & zero recompute during preview!
	var avg_before_prev: float = ctrl.get_average_house_neighborhood_score()
	var prev_in_range: Dictionary = ctrl.get_neighborhood_preview_at("smelter", hB_cell + Vector2i(3, 0))
	_assert_true("08C_preview_in_range_nonempty", str(prev_in_range["summary"]).contains("1 户"))
	var prev_out_range: Dictionary = ctrl.get_neighborhood_preview_at("smelter", hB_cell + Vector2i(4, 0))
	_assert_eq("08C_preview_3_to_4_clears", str(prev_out_range["summary"]), "")
	_assert_approx("08C_preview_did_not_mutate_avg", ctrl.get_average_house_neighborhood_score(), avg_before_prev)

	# Capture smelter preview screenshots (3 cells away vs 4 cells away)
	ctrl.selected_build_id = "smelter"
	ctrl.hover_cell = hB_cell + Vector2i(3, 0)
	ctrl._update_tooltip("smelter")
	ctrl.camera.position = ctrl._cell_to_world(hB_cell + Vector2i(1, 0))
	ctrl.world_renderer.queue_redraw()
	await _capture("08d_preview_smelter.png")

	ctrl.hover_cell = hB_cell + Vector2i(4, 0)
	ctrl._update_tooltip("smelter")
	ctrl.world_renderer.queue_redraw()
	await _capture("08d_preview_out_of_range.png")
	ctrl.selected_build_id = ""
	ctrl._update_tooltip("")

	# Place smelter at hB_cell + (3, 0) -> real scores: hA=+2, hB=-1 -> avg=0.5!
	var sm_bid: int = ctrl._spawn_building("smelter", hB_cell + Vector2i(3, 0), true)
	_assert_true("08C_smelter_placed", sm_bid != -1)
	_assert_eq("08B_houseA_score_2", int(ctrl.get_building_neighborhood_info(hA_bid)["house_score"]), 2)
	_assert_eq("08B_houseB_score_minus1", int(ctrl.get_building_neighborhood_info(hB_bid)["house_score"]), -1)
	_assert_approx("08B_two_house_avg_05", ctrl.get_average_house_neighborhood_score(), 0.5)

	# Verify 100 _tick_happiness calls converge to 80.5 (no +50 accumulation!)
	ctrl.morale = 50.0
	for _i in range(100):
		ctrl._tick_happiness(0.5)
	_assert_approx("08B_100_ticks_no_accumulation_80_5", ctrl.morale, 80.5, 0.05)

	# Happiness panel displays 1 decimal place (+0.5)
	ctrl.happiness_panel.visible = true
	ctrl._refresh_happiness_panel()
	_assert_true("08B_hap_panel_1_decimal", ctrl.hap_effect_label.text.contains("+0.5"), ctrl.hap_effect_label.text)
	ctrl.happiness_panel.visible = false

	# Inspector shows source coords & distance
	ctrl._select_building(hB_bid)
	_assert_true("08C_inspector_shows_sources", ctrl.insp_stats.text.contains("花坛") and ctrl.insp_stats.text.contains("炼铁炉"), ctrl.insp_stats.text)
	ctrl._close_inspector()

	# Bakery + 2 warehouses: mult stays 1.10, batch flour/water cost stays 2/2
	var bk_cell := Vector2i(-2, 1)
	var bk_bid: int = ctrl._spawn_building("bakery", bk_cell, true)
	_assert_approx("08B_bakery_1_wh_110", float(ctrl.get_building_production_speed_info(bk_bid)["neighborhood_mult"]), 1.10)
	var wh2_bid: int = ctrl._spawn_building("warehouse", bk_cell + Vector2i(1, 0), true)
	_assert_approx("08B_bakery_2_wh_still_110", float(ctrl.get_building_production_speed_info(bk_bid)["neighborhood_mult"]), 1.10)

	# Bakery prod batch timing & unchanged 2 flour / 2 water consumption
	var f_pre: int = int(ctrl.resources["flour"])
	var w_pre: int = int(ctrl.resources["water"])
	var p_int: float = float(GameData.BUILDINGS["bakery"]["produce_interval"])
	ctrl.buildings[bk_bid]["prod_timer"] = p_int - 0.05
	ctrl._tick_buildings(0.2)
	_assert_eq("08B_bakery_consumes_2_flour", f_pre - int(ctrl.resources["flour"]), 2)
	_assert_eq("08B_bakery_consumes_2_water", w_pre - int(ctrl.resources["water"]), 2)

	# Idle 200 queries must cause ZERO cache recomputations
	ctrl.get_average_house_neighborhood_score()
	var rc_before_idle: int = int(ctrl._neighborhood_recompute_count)
	for _idle in range(200):
		ctrl.get_average_house_neighborhood_score()
		ctrl.get_building_neighborhood_info(hA_bid)
	_assert_eq("08D_zero_recompute_when_idle", int(ctrl._neighborhood_recompute_count), rc_before_idle)

	# 08-D sequence: build warehouse -> demolish warehouse -> rebuild warehouse -> damage smelter -> reload
	_verify_cache_matches_oracle(ctrl, "08D_step1_after_wh2")
	ctrl._demolish_building(wh2_bid)
	_verify_cache_matches_oracle(ctrl, "08D_step2_demolish_wh2")
	var wh3_bid: int = ctrl._spawn_building("warehouse", bk_cell + Vector2i(1, 0), true)
	_assert_true("08D_wh3_rebuilt", wh3_bid != -1)
	_verify_cache_matches_oracle(ctrl, "08D_step3_rebuild_wh3")
	ctrl.damage_building(sm_bid, 9999.0)
	_verify_cache_matches_oracle(ctrl, "08D_step4_damage_smelter")

	# Verify save has zero neighborhood cache data & reload recomputes accurately once
	var save_08: Dictionary = JSON.parse_string(JSON.stringify(ctrl._build_save_dict())) as Dictionary
	_assert_eq("08D_not_written_to_save", (save_08.get("extensions", {}) as Dictionary).has("neighborhood"), false)
	ctrl.queue_free()
	await get_tree().process_frame

	var ctrl_rel: Node = _make_ctrl(packed, save_08)
	_verify_cache_matches_oracle(ctrl_rel, "08D_step5_after_reload")
	ctrl_rel.queue_free()

	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	GameData.force_world_seed = -1

	if _failures.is_empty():
		print("ALL_08_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
