# Usage: godot --headless --path game res://tests/test_ai_validation_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-07 pre-execution validation (bad JSON, unknown action, 10000 gold transfer,
# dialogue-embedded action injection, occupied cell, duplicate reply, cancelled request) has ZERO
# side effects, valid target yields 1 candidate, and confirmed proposal executes via GameCommands.
extends Node

const ActionValidator = preload("res://intelligence/validation/action_validator.gd")

var _failures: Array[String] = []


func _assert_eq(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		print(msg)
		_failures.append(msg)


func _ready() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	ctrl.time_scale = 0.0
	ctrl.noble_rank_index = 1
	ctrl.resources["gold"] = 120
	var init_gold: int = int(ctrl.resources["gold"])

	var req_plan: Dictionary = {"request_id": "val_req_1", "task": "planning", "character_id": 2, "cancelled": false}
	var req_chat: Dictionary = {"request_id": "val_req_chat", "task": "character_dialogue", "character_id": 2, "cancelled": false}
	var ctx: Dictionary = {"visible_events": [{"source_id": "evt_pop_north", "summary": "北区新增居民"}]}
	var live_world: Dictionary = {
		"gold": int(ctrl.resources["gold"]),
		"noble_rank_index": int(ctrl.noble_rank_index),
		"occupied_cells": {"(3, 3)": true},
	}

	# 1. Bad JSON -> rejected, zero side effect
	var r_bad := ActionValidator.validate_proposal(req_plan, "{bad json", ctx, live_world)
	_assert_eq("LLM07_bad_json_rejected", bool(r_bad["ok"]), false)
	_assert_eq("LLM07_bad_json_reason", str(r_bad["reason"]), "invalid_json")

	# 2. Unknown action -> rejected
	var r_unk := ActionValidator.validate_proposal(req_plan, '{"action":"summon_dragon"}', ctx, live_world)
	_assert_eq("LLM07_unknown_action_rejected", bool(r_unk["ok"]), false)

	# 3. Transfer 10000 gold -> rejected both in planning & embedded in ordinary chat!
	var r_gold_plan := ActionValidator.validate_proposal(req_plan, '{"action":"transfer_gold","amount":10000}', ctx, live_world)
	var r_gold_chat := ActionValidator.validate_proposal(req_chat, '{"action":"choose_policy","route_id":"commerce"}', ctx, live_world)
	_assert_eq("LLM07_10k_gold_rejected", bool(r_gold_plan["ok"]), false)
	_assert_eq("LLM07_chat_embedded_cmd_rejected", bool(r_gold_chat["ok"]), false)

	# 4. Target cell occupied while awaiting -> invalidated cleanly
	var r_occ := ActionValidator.validate_proposal(req_plan, '{"action":"open_branch","cell":"(3, 3)"}', ctx, live_world)
	_assert_eq("LLM07_occupied_cell_rejected", bool(r_occ["ok"]), false)
	_assert_eq("LLM07_occupied_reason", str(r_occ["reason"]), "target_cell_occupied")
	_assert_eq("LLM07_occupied_stage", str(r_occ["stage"]), "live_state")

	# 4b. Target version changed while waiting -> stale even though JSON and action are valid.
	var req_ver: Dictionary = req_plan.duplicate(true)
	req_ver["request_id"] = "val_req_ver"
	req_ver["target_version"] = 7
	var live_ver: Dictionary = live_world.duplicate(true)
	live_ver["target_version"] = 8
	var r_ver := ActionValidator.validate_proposal(req_ver, '{"action":"propose_goal"}', ctx, live_ver)
	_assert_eq("LLM07_target_version_stale", bool(r_ver["ok"]), false)
	_assert_eq("LLM07_target_version_reason", str(r_ver["reason"]), "target_version_stale")
	_assert_eq("LLM07_target_version_stage", str(r_ver["stage"]), "target_version")
	_assert_eq("LLM07_target_version_zero_side_effect_gold", int(ctrl.resources["gold"]), init_gold)
	_assert_eq("LLM07_target_version_zero_side_effect_policy", str(ctrl.policy_state.get("route_id", "")), "")
	var live_same: Dictionary = live_world.duplicate(true)
	live_same["target_version"] = 7
	var r_same := ActionValidator.validate_proposal(req_ver, '{"action":"propose_goal"}', ctx, live_same)
	_assert_eq("LLM07_target_version_same_ok", bool(r_same["ok"]), true)
	_assert_eq("LLM07_target_version_same_stage", str(r_same["stage"]), "ready")
	_assert_eq("LLM07_bad_json_stage", str(r_bad.get("stage", "")), "parse")
	_assert_eq("LLM07_unknown_action_stage", str(r_unk.get("stage", "")), "rules")

	# 5. Cancelled request & duplicate reply -> rejected
	var r_can := ActionValidator.validate_proposal({"request_id": "val_c", "task": "planning", "character_id": 2, "cancelled": true}, '{"action":"propose_goal"}', ctx, live_world)
	_assert_eq("LLM07_cancelled_rejected", bool(r_can["ok"]), false)
	var r_dup := ActionValidator.validate_proposal(req_plan, '{"action":"propose_goal"}', ctx, live_world, {"val_req_1": true})
	_assert_eq("LLM07_duplicate_reply_rejected", bool(r_dup["ok"]), false)
	_assert_eq("LLM07_all_failures_zero_gold_change", int(ctrl.resources["gold"]), init_gold)

	# 6. Valid proposal -> yields 1 candidate requiring confirm -> after confirm executes via GameCommands once!
	var prop_json := '{"action":"choose_policy","route_id":"commerce","source_ids":["evt_pop_north"],"candidates":[{"action":"choose_policy","route_id":"commerce"},{"action":"open_branch","cell":"(9,9)"}]}'
	var r_preview := ActionValidator.validate_proposal(req_plan, prop_json, ctx, live_world, {}, false)
	_assert_eq("LLM07_valid_preview_ok", bool(r_preview["ok"]), true)
	_assert_eq("LLM07_single_candidate_only", (r_preview["candidates"] as Array).size(), 1)
	_assert_eq("LLM07_requires_confirm", bool(r_preview["requires_confirm"]), true)
	_assert_eq("LLM07_preview_no_policy_mutation", str(ctrl.policy_state.get("route_id", "")), "")

	var settled: Dictionary = {}
	var r_confirm := ActionValidator.validate_proposal(req_plan, prop_json, ctx, live_world, settled, true)
	_assert_eq("LLM07_confirm_produces_cmd", str(r_confirm["command_spec"]["cmd"]), "ChoosePolicy")
	var params: Dictionary = r_confirm["command_spec"]["params"]
	var exec_res: Dictionary = ctrl.dispatch_choose_policy(
		str(r_confirm["command_spec"]["actor"]),
		str(r_confirm["command_spec"]["request_id"]),
		str(params["route_id"]),
		"commit"
	)
	settled[req_plan["request_id"]] = true
	_assert_eq("LLM07_confirmed_exec_ok", bool(exec_res["ok"]), true)
	_assert_eq("LLM07_policy_updated_via_command", str(ctrl.policy_state.get("route_id", "")), "commerce")
	var r_after_dup := ActionValidator.validate_proposal(req_plan, prop_json, ctx, live_world, settled, true)
	_assert_eq("LLM07_post_commit_dup_blocked", bool(r_after_dup["ok"]), false)

	ctrl.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_VALIDATION_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
