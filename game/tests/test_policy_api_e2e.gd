# Usage: godot --headless --path game res://tests/test_policy_api_e2e.tscn
# Runtime: Godot 4.8 GDScript scene. Needs project.godot for the TownPolicy class only.
# Does: ARCH-06 independent policy_api scene. Uses pure dictionaries and a counting debit
# callback to cover rank gate, free first pick, 9/10-day cooldown, 39/40 gold, and debit
# rejection leaving route, last_switch_day, projects and inventory unchanged.
# Does not: Load scenes/main.tscn, refresh UI, write saves, or change game files.
extends Node

const PolicyApi = preload("res://modules/governance/policy_api.gd")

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
	call_deferred("_run_all")


## Counts debit calls, records the last requested cost, and only mutates inventory on success.
func _make_debit(inventory: Dictionary, calls: Dictionary) -> Callable:
	return func(cost: Dictionary) -> bool:
		calls["count"] = int(calls["count"]) + 1
		calls["cost"] = cost.duplicate(true)
		if bool(calls.get("reject", false)):
			return false
		for key in cost.keys():
			if int(inventory.get(key, 0)) < int(cost[key]):
				return false
		for key in cost.keys():
			inventory[key] = int(inventory.get(key, 0)) - int(cost[key])
		return true


func _run_rank_gate_and_first_pick() -> void:
	var state: Dictionary = PolicyApi.init_fresh_state()
	var inv: Dictionary = {"gold": 40}
	var calls: Dictionary = {"count": 0, "cost": {}}
	var debit := _make_debit(inv, calls)

	var blocked: Dictionary = PolicyApi.choose(state, "agriculture", 0, 3, int(inv["gold"]), debit)
	_assert_eq("POLICY_API_rank0_blocked", bool(blocked["ok"]), false)
	_assert_eq("POLICY_API_rank0_debit_0", int(calls["count"]), 0)
	_assert_eq("POLICY_API_rank0_route_kept", str(state["route_id"]), "")
	_assert_eq("POLICY_API_rank0_gold_kept", int(inv["gold"]), 40)

	var first: Dictionary = PolicyApi.choose(state, "agriculture", 1, 3, int(inv["gold"]), debit)
	_assert_eq("POLICY_API_first_free_ok", bool(first["ok"]), true)
	_assert_eq("POLICY_API_first_free_debit_0", int(calls["count"]), 0)
	_assert_eq("POLICY_API_first_free_gold_40", int(inv["gold"]), 40)
	_assert_eq("POLICY_API_first_route", str(state["route_id"]), "agriculture")
	_assert_eq("POLICY_API_first_chosen_day_3", int(state["chosen_day"]), 3)
	_assert_eq("POLICY_API_first_switch_day_3", int(state["last_switch_day"]), 3)


func _run_cooldown_and_gold_window() -> void:
	var base: Dictionary = PolicyApi.init_fresh_state()
	var base_inv: Dictionary = {"gold": 40}
	var base_calls: Dictionary = {"count": 0, "cost": {}}
	var base_debit := _make_debit(base_inv, base_calls)
	PolicyApi.choose(base, "agriculture", 1, 3, int(base_inv["gold"]), base_debit)

	# Day 12 is only 9 days after the first pick: one day short, no debit and no mutation.
	var day12: Dictionary = base.duplicate(true)
	var inv12: Dictionary = {"gold": 40}
	var calls12: Dictionary = {"count": 0, "cost": {}}
	var debit12 := _make_debit(inv12, calls12)
	var pre12: Dictionary = PolicyApi.can_choose(day12, "commerce", 1, 12, int(inv12["gold"]))
	_assert_eq("POLICY_API_day12_pre_blocked", bool(pre12["ok"]), false)
	_assert_eq("POLICY_API_day12_remaining_1", int(pre12["remaining_days"]), 1)
	var r12: Dictionary = PolicyApi.choose(day12, "commerce", 1, 12, int(inv12["gold"]), debit12)
	_assert_eq("POLICY_API_day12_blocked", bool(r12["ok"]), false)
	_assert_eq("POLICY_API_day12_debit_0", int(calls12["count"]), 0)
	_assert_eq("POLICY_API_day12_route_kept", str(day12["route_id"]), "agriculture")
	_assert_eq("POLICY_API_day12_switch_day_kept", int(day12["last_switch_day"]), 3)
	_assert_eq("POLICY_API_day12_gold_kept", int(inv12["gold"]), 40)

	# Day 13 with 39 gold fails before the callback.
	var day13_39: Dictionary = base.duplicate(true)
	var inv13_39: Dictionary = {"gold": 39}
	var calls13_39: Dictionary = {"count": 0, "cost": {}}
	var debit13_39 := _make_debit(inv13_39, calls13_39)
	var r13_39: Dictionary = PolicyApi.choose(day13_39, "commerce", 1, 13, int(inv13_39["gold"]), debit13_39)
	_assert_eq("POLICY_API_day13_39_blocked", bool(r13_39["ok"]), false)
	_assert_eq("POLICY_API_day13_39_debit_0", int(calls13_39["count"]), 0)
	_assert_true("POLICY_API_day13_39_reason", str(r13_39["reason"]).contains("金币"), str(r13_39["reason"]))
	_assert_eq("POLICY_API_day13_39_route_kept", str(day13_39["route_id"]), "agriculture")

	# Day 13 with 40 gold switches once and charges exactly 40.
	var day13_40: Dictionary = base.duplicate(true)
	var inv13_40: Dictionary = {"gold": 40}
	var calls13_40: Dictionary = {"count": 0, "cost": {}}
	var debit13_40 := _make_debit(inv13_40, calls13_40)
	var pre13_40: Dictionary = PolicyApi.can_choose(day13_40, "commerce", 1, 13, int(inv13_40["gold"]))
	_assert_eq("POLICY_API_day13_40_pre_ok", bool(pre13_40["ok"]), true)
	_assert_eq("POLICY_API_day13_40_pre_free", bool(pre13_40["is_free"]), false)
	_assert_eq("POLICY_API_day13_40_pre_cost_40", int(pre13_40["gold_cost"]), 40)
	_assert_eq("POLICY_API_day13_40_pre_debit_0", int(calls13_40["count"]), 0)
	var r13_40: Dictionary = PolicyApi.choose(day13_40, "commerce", 1, 13, int(inv13_40["gold"]), debit13_40)
	_assert_eq("POLICY_API_day13_40_ok", bool(r13_40["ok"]), true)
	_assert_eq("POLICY_API_day13_40_debit_once", int(calls13_40["count"]), 1)
	_assert_eq("POLICY_API_day13_40_cost", calls13_40["cost"], {"gold": 40})
	_assert_eq("POLICY_API_day13_40_gold_0", int(inv13_40["gold"]), 0)
	_assert_eq("POLICY_API_day13_40_route", str(day13_40["route_id"]), "commerce")
	_assert_eq("POLICY_API_day13_40_chosen_day_3", int(day13_40["chosen_day"]), 3)
	_assert_eq("POLICY_API_day13_40_switch_day_13", int(day13_40["last_switch_day"]), 13)


func _run_debit_reject_keeps_state() -> void:
	var state: Dictionary = PolicyApi.init_fresh_state()
	var inv: Dictionary = {"gold": 40}
	var calls: Dictionary = {"count": 0, "cost": {}}
	var debit := _make_debit(inv, calls)
	PolicyApi.choose(state, "agriculture", 1, 1, int(inv["gold"]), debit)
	var state_before: Dictionary = state.duplicate(true)
	calls["count"] = 0

	var pre: Dictionary = PolicyApi.can_choose(state, "commerce", 1, 11, int(inv["gold"]))
	_assert_eq("POLICY_API_reject_pre_ok", bool(pre["ok"]), true)
	_assert_eq("POLICY_API_reject_pre_debit_0", int(calls["count"]), 0)
	_assert_eq("POLICY_API_reject_pre_state_kept", state, state_before)

	calls["reject"] = true
	var rejected: Dictionary = PolicyApi.choose(state, "commerce", 1, 11, int(inv["gold"]), debit)
	_assert_eq("POLICY_API_reject_ok_false", bool(rejected["ok"]), false)
	_assert_eq("POLICY_API_reject_debit_once", int(calls["count"]), 1)
	_assert_eq("POLICY_API_reject_cost", calls["cost"], {"gold": 40})
	_assert_eq("POLICY_API_reject_route_kept", str(state["route_id"]), "agriculture")
	_assert_eq("POLICY_API_reject_switch_day_kept", int(state["last_switch_day"]), 1)
	_assert_eq("POLICY_API_reject_gold_kept", int(inv["gold"]), 40)
	_assert_eq("POLICY_API_reject_projects_kept", state["projects"], [] as Array)


func _run_project_debit_reject_keeps_state() -> void:
	var state: Dictionary = PolicyApi.init_fresh_state()
	var inv: Dictionary = {"gold": 40, "wood": 30, "stone": 20, "blueprint": 1}
	var calls: Dictionary = {"count": 0, "cost": {}}
	var debit := _make_debit(inv, calls)
	PolicyApi.choose(state, "agriculture", 1, 1, int(inv["gold"]), debit)
	calls["count"] = 0

	calls["reject"] = true
	var rejected: Dictionary = PolicyApi.build(state, "agriculture", inv, debit)
	_assert_eq("POLICY_API_build_reject_ok_false", bool(rejected["ok"]), false)
	_assert_eq("POLICY_API_build_reject_debit_once", int(calls["count"]), 1)
	_assert_eq("POLICY_API_build_reject_cost", calls["cost"], TownPolicy.PROJECT_COST)
	_assert_eq("POLICY_API_build_reject_projects_empty", (state["projects"] as Array).size(), 0)
	_assert_eq("POLICY_API_build_reject_wood_kept", int(inv["wood"]), 30)
	_assert_eq("POLICY_API_build_reject_stone_kept", int(inv["stone"]), 20)
	_assert_eq("POLICY_API_build_reject_blueprint_kept", int(inv["blueprint"]), 1)

	calls["reject"] = false
	var built: Dictionary = PolicyApi.build(state, "agriculture", inv, debit)
	_assert_eq("POLICY_API_build_ok", bool(built["ok"]), true)
	_assert_eq("POLICY_API_build_project_id", str(built["project_id"]), "seed_vault")
	_assert_eq("POLICY_API_build_once", int(calls["count"]), 2)
	_assert_eq("POLICY_API_build_projects", state["projects"], ["seed_vault"] as Array)
	_assert_eq("POLICY_API_build_wood_0", int(inv["wood"]), 0)
	_assert_eq("POLICY_API_build_stone_0", int(inv["stone"]), 0)
	_assert_eq("POLICY_API_build_blueprint_0", int(inv["blueprint"]), 0)

	var again: Dictionary = PolicyApi.build(state, "agriculture", inv, debit)
	_assert_eq("POLICY_API_build_repeat_blocked", bool(again["ok"]), false)
	_assert_eq("POLICY_API_build_repeat_debit_0", int(calls["count"]), 2)
	_assert_eq("POLICY_API_build_repeat_projects_once", state["projects"], ["seed_vault"] as Array)


func _run_all() -> void:
	_run_rank_gate_and_first_pick()
	_run_cooldown_and_gold_window()
	_run_debit_reject_keeps_state()
	_run_project_debit_reject_keeps_state()
	if _failures.is_empty():
		print("ALL_POLICY_API_TESTS_PASSED")
		get_tree().quit(0)
		return
	print("POLICY_API_FAILURES=%d" % _failures.size())
	get_tree().quit(1)
