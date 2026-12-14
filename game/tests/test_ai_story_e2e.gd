# Usage: godot --headless --path game res://tests/test_ai_story_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-15 solvable dynamic quest composition via C/director.gd -> TownEvents.
# Rejects missing/unreachable plants, wrong season, insufficient reward pool, preserves director
# fallback when unsolvable, and deduplicates repeat requests to a single inbox letter.
extends Node

var _failures: Array[String] = []


func _assert_eq(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		print(msg)
		_failures.append(msg)


func _find_three_dry_cells(ctrl: Node) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var start: Vector2i = ctrl._world_to_cell(ctrl.get_town_center_pos())
	for dx in range(-4, 5):
		for dy in range(-4, 5):
			var c := Vector2i(dx, dy)
			if c == Vector2i.ZERO or int(ctrl.occupancy.get(c, 0)) > 0:
				continue
			if ctrl.get_terrain_at(c) == 4:
				continue
			if not HaulRoute.find_route(ctrl, start, c).is_empty():
				out.append(c)
				if out.size() >= 3:
					return out
	return out


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	GameData.force_world_seed = 445566
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	GameData.force_world_seed = -1
	ctrl.time_scale = 0.0
	ctrl.season_index = 0 # Spring/Rainy
	(ctrl.event_state["pending"] as Array).clear()

	var cells := _find_three_dry_cells(ctrl)
	_assert_eq("LLM15_found_3_dry_cells", cells.size(), 3)
	var base_plants: Array[Dictionary] = [
		{"id": "plant_glow_moss", "cell": cells[0], "present": true},
		{"id": "plant_rain_fern", "cell": cells[1], "present": true},
		{"id": "plant_mist_reed", "cell": cells[2], "present": true},
	]
	var spec: Dictionary = {
		"event_id": "scholar_botany",
		"resident_id": int(ctrl.villagers[0].resident_id),
		"allowed_seasons": [0, 1],
		"required_plants": ["plant_glow_moss", "plant_rain_fern", "plant_mist_reed"],
		"reward_id": "blueprint",
		"reward_amt": 1,
	}

	# 1. Remove one reachable plant -> MUST NOT publish unsolvable quest!
	var missing_plants := [base_plants[0], base_plants[1]]
	var p_miss: Dictionary = ctrl.build_ai_story_pools(missing_plants, {"blueprint": 1})
	var r_miss: Dictionary = ctrl.propose_and_enqueue_ai_story(p_miss, spec, "story:scholar:miss", true)
	_assert_eq("LLM15_missing_plant_rejected", bool(r_miss["ok"]), false)
	_assert_eq("LLM15_missing_plant_fallback", bool(r_miss["fallback_to_director"]), true)
	_assert_eq("LLM15_missing_plant_0_letters", (ctrl.event_state["pending"] as Array).size(), 0)

	# 2. Switch to wrong season (Winter = 3) -> MUST NOT publish unsolvable quest!
	ctrl.season_index = 3
	var p_winter: Dictionary = ctrl.build_ai_story_pools(base_plants, {"blueprint": 1})
	var r_winter: Dictionary = ctrl.propose_and_enqueue_ai_story(p_winter, spec, "story:scholar:winter", true)
	_assert_eq("LLM15_wrong_season_rejected", bool(r_winter["ok"]), false)
	_assert_eq("LLM15_wrong_season_0_letters", (ctrl.event_state["pending"] as Array).size(), 0)

	# 3. Insufficient reward budget (blueprint = 0) -> MUST NOT publish!
	ctrl.season_index = 0
	var p_poor: Dictionary = ctrl.build_ai_story_pools(base_plants, {"blueprint": 0})
	var r_poor: Dictionary = ctrl.propose_and_enqueue_ai_story(p_poor, spec, "story:scholar:poor", true)
	_assert_eq("LLM15_insufficient_reward_rejected", bool(r_poor["ok"]), false)
	_assert_eq("LLM15_insufficient_reward_0_letters", (ctrl.event_state["pending"] as Array).size(), 0)

	# Original EventDirector selection still works intact when AI story falls back!
	ctrl.resources["food"] = 100
	var dir_eval: Dictionary = EventDirector.evaluate_daily(ctrl.director_state, ctrl._build_director_snapshot(5, false))
	_assert_eq("LLM15_fallback_preserves_original_director", not str(dir_eval.get("selected_id", "")).is_empty(), true)

	# 4. Valid conditions + duplicate request -> publishes ONLY 1 letter!
	var p_ok: Dictionary = ctrl.build_ai_story_pools(base_plants, {"blueprint": 1})
	var r_ok1: Dictionary = ctrl.propose_and_enqueue_ai_story(p_ok, spec, "story:scholar:spring_1", true)
	var r_ok2_dup: Dictionary = ctrl.propose_and_enqueue_ai_story(p_ok, spec, "story:scholar:spring_1", true)
	_assert_eq("LLM15_valid_story_enqueued", bool(r_ok1["ok"]), true)
	_assert_eq("LLM15_duplicate_rejected", bool(r_ok2_dup["ok"]), false)
	_assert_eq("LLM15_exactly_one_letter_in_inbox", (ctrl.event_state["pending"] as Array).size(), 1)

	ctrl.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_STORY_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
