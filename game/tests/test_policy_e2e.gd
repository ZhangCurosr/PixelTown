# Usage: godot --path game res://tests/test_policy_e2e.tscn -- --capture-dir=PATH
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies workorders 09-A through 09-D (rank 1 unlock, 10-day/40-gold cooldown, legacy 1.0x mult,
# 02*08*09=1.265x farm mult, winter stop priority, rounded 115/125 caravan payout == preview, non-regressing research,
# project single-build & shortage/pause/reactivate without re-pay, 3-city identical-save comparison & screenshot).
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


func _capture(path: String) -> void:
	if _capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var img: Image = get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(_capture_dir.path_join(path))


const PolicyApi = preload("res://modules/governance/policy_api.gd")
const PersistenceOps = preload("res://scripts/controller/persistence.gd")
const PolicyOps = preload("res://scripts/controller/policy.gd")
const GameCommands = preload("res://app/game_commands.gd")
const EconomyApi = preload("res://modules/economy/economy_api.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")


func _run_arch06_headless_api_tests() -> void:
	var pstate: Dictionary = TownPolicy.make_default_state()
	var inv: Dictionary = {"gold": 40, "wood": 30, "stone": 20, "blueprint": 1}
	var calls: Dictionary = {"count": 0, "reject": false}
	var debit := func(cost: Dictionary) -> bool:
		calls["count"] = int(calls["count"]) + 1
		if bool(calls["reject"]):
			return false
		for k in cost.keys():
			if int(inv.get(k, 0)) < int(cost[k]):
				return false
		for k in cost.keys():
			inv[k] = int(inv.get(k, 0)) - int(cost[k])
		return true

	# Rank 0 blocked without calling debit
	var r_rank0: Dictionary = PolicyApi.choose(pstate, "agriculture", 0, 1, int(inv["gold"]), debit)
	_assert_eq("ARCH06_rank0_blocked", bool(r_rank0["ok"]), false)
	_assert_eq("ARCH06_rank0_debit_0", int(calls["count"]), 0)

	# First pick free (0 debit calls)
	var r_first: Dictionary = PolicyApi.choose(pstate, "agriculture", 1, 1, int(inv["gold"]), debit)
	_assert_eq("ARCH06_first_free_ok", bool(r_first["ok"]), true)
	_assert_eq("ARCH06_first_free_debit_0", int(calls["count"]), 0)
	_assert_eq("ARCH06_first_free_gold_40", int(inv["gold"]), 40)

	# Switch after 9 days (day 10) -> blocked
	var r_d9: Dictionary = PolicyApi.choose(pstate, "commerce", 1, 10, int(inv["gold"]), debit)
	_assert_eq("ARCH06_day9_blocked", bool(r_d9["ok"]), false)
	_assert_eq("ARCH06_day9_debit_0", int(calls["count"]), 0)

	# Switch after 10 days (day 11) with 39 gold -> blocked
	var r_g39: Dictionary = PolicyApi.choose(pstate, "commerce", 1, 11, 39, debit)
	_assert_eq("ARCH06_gold39_blocked", bool(r_g39["ok"]), false)
	_assert_eq("ARCH06_gold39_debit_0", int(calls["count"]), 0)

	# Preflight passes (day 11, gold 40) but debit rejects -> state & inventory unchanged
	calls["reject"] = true
	var r_rej: Dictionary = PolicyApi.choose(pstate, "commerce", 1, 11, int(inv["gold"]), debit)
	_assert_eq("ARCH06_choose_debit_reject_ok_false", bool(r_rej["ok"]), false)
	_assert_eq("ARCH06_choose_debit_reject_called_once", int(calls["count"]), 1)
	_assert_eq("ARCH06_choose_debit_reject_route_kept", str(pstate["route_id"]), "agriculture")
	_assert_eq("ARCH06_choose_debit_reject_day_kept", int(pstate["last_switch_day"]), 1)
	_assert_eq("ARCH06_choose_debit_reject_gold_kept", int(inv["gold"]), 40)

	var r_brej: Dictionary = PolicyApi.build(pstate, "agriculture", inv, debit)
	_assert_eq("ARCH06_build_debit_reject_ok_false", bool(r_brej["ok"]), false)
	_assert_eq("ARCH06_build_debit_reject_projects_empty", (pstate["projects"] as Array).size(), 0)
	_assert_eq("ARCH06_build_debit_reject_wood_kept", int(inv["wood"]), 30)

	# Valid switch with 40 gold -> charges exactly 40 once
	calls["reject"] = false
	calls["count"] = 0
	var r_g40: Dictionary = PolicyApi.choose(pstate, "commerce", 1, 11, int(inv["gold"]), debit)
	_assert_eq("ARCH06_gold40_switch_ok", bool(r_g40["ok"]), true)
	_assert_eq("ARCH06_gold40_debit_once", int(calls["count"]), 1)
	_assert_eq("ARCH06_gold40_inv_0", int(inv["gold"]), 0)
	_assert_eq("ARCH06_gold40_day_11", int(pstate["last_switch_day"]), 11)


func _run_arch07_subscription_tests(packed: PackedScene) -> void:
	var c1: Node = _make_ctrl(packed)
	c1.noble_rank_index = 1
	c1.total_days_survived = 6
	c1.resources["gold"] = 200
	c1.resources["wood"] = 100
	c1.resources["stone"] = 100
	c1.resources["blueprint"] = 2
	c1.caravan_active = true
	c1.caravan_orders.clear()
	c1.caravan_orders.append({
		"id": 701,
		"title": "订阅测试商单",
		"desc": "校验预览与成交",
		"req": {"wood": 5},
		"reward_gold": 100,
		"reward_prestige": 5,
		"completed": false,
	})

	var events_log: Array[Dictionary] = []
	var unsub: Callable = c1.subscribe_policy_changed(func(payload: Dictionary) -> void:
		events_log.append(payload)
	)

	# 1. Both modals closed -> switching succeeds without refreshing closed modals
	c1.noble_rank_modal.refresh_count = 0
	c1.caravan_market_modal.refresh_count = 0
	var r1: Dictionary = c1.choose_town_policy("agriculture")
	_assert_eq("ARCH07_closed_switch_ok", bool(r1["ok"]), true)
	_assert_eq("ARCH07_closed_rank_refresh_0", int(c1.noble_rank_modal.refresh_count), 0)
	_assert_eq("ARCH07_closed_caravan_refresh_0", int(c1.caravan_market_modal.refresh_count), 0)
	_assert_eq("ARCH07_event_received_1", events_log.size(), 1)
	_assert_eq("ARCH07_event_route_agri", str(events_log[0]["route_id"]), "agriculture")

	# 2. Failed switch emits 0 notifications
	var r_fail: Dictionary = c1.choose_town_policy("commerce") # cooldown
	_assert_eq("ARCH07_fail_switch_blocked", bool(r_fail["ok"]), false)
	_assert_eq("ARCH07_fail_no_event", events_log.size(), 1)

	# 3. Open both modals -> switch to commerce on Day 16 -> each refreshes exactly once, HUD & preview match
	c1.total_days_survived = 16
	c1.noble_rank_modal.open(1)
	c1.caravan_market_modal.open(0)
	await get_tree().process_frame
	var r_pre := int(c1.noble_rank_modal.refresh_count)
	var m_pre := int(c1.caravan_market_modal.refresh_count)
	var r2: Dictionary = c1.choose_town_policy("commerce")
	_assert_eq("ARCH07_open_switch_ok", bool(r2["ok"]), true)
	_assert_eq("ARCH07_open_rank_refresh_once", int(c1.noble_rank_modal.refresh_count) - r_pre, 1)
	_assert_eq("ARCH07_open_caravan_refresh_once", int(c1.caravan_market_modal.refresh_count) - m_pre, 1)
	_assert_true("ARCH07_hud_gold_160", str(c1.res_labels["gold"].text) == "160", str(c1.res_labels["gold"].text))
	_assert_true("ARCH07_caravan_header_gold_160", str(c1.caravan_market_modal.header_gold_lbl.text).contains("160"))
	_assert_eq("ARCH07_preview_gold_115", c1.get_policy_caravan_gold(100), 115)

	# 4. Close caravan modal -> build commerce project -> reopen -> preview updates to 125 & matches payout
	c1.caravan_market_modal.close()
	var m_closed_pre := int(c1.caravan_market_modal.refresh_count)
	var bp: Dictionary = c1.build_policy_project("commerce")
	_assert_eq("ARCH07_build_project_ok", bool(bp["ok"]), true)
	_assert_eq("ARCH07_closed_caravan_no_refresh_during_build", int(c1.caravan_market_modal.refresh_count), m_closed_pre)
	c1.caravan_market_modal.open(0)
	await get_tree().process_frame
	_assert_eq("ARCH07_reopen_preview_125", c1.get_policy_caravan_gold(100), 125)
	var g_before := int(c1.resources["gold"])
	_assert_eq("ARCH07_caravan_complete_125", c1.complete_caravan_order(701), true)
	_assert_eq("ARCH07_caravan_payout_125", int(c1.resources["gold"]) - g_before, 125)

	# 5. Exit game 1 (without manual unsub) -> _exit_tree releases subscriptions, game 2 independent
	var exit_stats := {"listeners_after_exit": -1}
	c1.tree_exited.connect(func() -> void:
		exit_stats["listeners_after_exit"] = c1._policy_listeners.size()
	)
	c1.queue_free()
	await get_tree().process_frame
	_assert_eq("ARCH07_game1_listeners_cleared_on_exit", int(exit_stats["listeners_after_exit"]), 0)

	var c2: Node = _make_ctrl(packed)
	c2.noble_rank_index = 1
	var ev_count_before := events_log.size()
	_assert_eq("ARCH07_game2_pick_ok", bool(c2.choose_town_policy("scholarship")["ok"]), true)
	_assert_eq("ARCH07_game1_not_notified_by_game2", events_log.size(), ev_count_before)
	c2.queue_free()
	await get_tree().process_frame


func _run_arch08_persistence_tests(packed: PackedScene) -> void:
	var raw_exts := {
		"people": {"next_id": 9, "assignments": []},
		"policy": {
			"route_id": "commerce",
			"chosen_day": 7,
			"last_switch_day": 12,
			"projects": ["chamber_hall", "chamber_hall", "unknown_proj", "seed_vault"],
		},
		"unknown_peer": {"flag": true, "num": 9},
	}
	var save_payload := {"schemaVersion": 8, "extensions": raw_exts}

	# 1. Hydrate order A: people then policy
	var ca: Node = _make_ctrl(packed)
	ca.resources["gold"] = 50
	PersistenceOps._hydrate_people_state_from_data(ca, save_payload)
	PolicyOps._hydrate_policy_from_data(ca, save_payload)
	var pa_after: Dictionary = ca.policy_state.duplicate(true)
	var ppl_a: Dictionary = ca.people_state.duplicate(true)

	# 2. Hydrate order B: policy then people (must NOT overwrite policy!)
	var cb: Node = _make_ctrl(packed)
	cb.resources["gold"] = 50
	PolicyOps._hydrate_policy_from_data(cb, save_payload)
	PersistenceOps._hydrate_people_state_from_data(cb, save_payload)
	_assert_eq("ARCH08_order_independent_route", str(cb.policy_state["route_id"]), str(pa_after["route_id"]))
	_assert_eq("ARCH08_order_independent_projects", cb.policy_state["projects"], pa_after["projects"])
	_assert_eq("ARCH08_order_independent_people_next_id", int(cb.people_state["next_id"]), int(ppl_a["next_id"]))
	_assert_eq("ARCH08_load_no_gold_charge", int(cb.resources["gold"]), 50)
	_assert_eq("ARCH08_dedup_valid_projects", cb.policy_state["projects"], ["chamber_hall", "seed_vault"])

	# 3. Legacy missing-key & unknown-route sanitization
	var leg_loaded := PolicyApi.load_from_extensions({})
	_assert_eq("ARCH08_missing_key_default_route", str(leg_loaded["route_id"]), "")
	_assert_eq("ARCH08_missing_key_default_projects", (leg_loaded["projects"] as Array).size(), 0)
	var unk_loaded := PolicyApi.load_from_extensions({"policy": {"route_id": "bogus_route", "projects": ["seed_vault", "seed_vault"]}})
	_assert_eq("ARCH08_unknown_route_cleared", str(unk_loaded["route_id"]), "")
	_assert_eq("ARCH08_unknown_route_keeps_valid_dedup_proj", unk_loaded["projects"], ["seed_vault"])

	# 4. Two JSON roundtrips preserve valid data + unknown sibling keys, no gold deducted
	var saved_exts1 := PolicyApi.save_to_extensions(cb.policy_state, raw_exts)
	var rt1: Dictionary = JSON.parse_string(JSON.stringify(saved_exts1)) as Dictionary
	var loaded1 := PolicyApi.load_from_extensions(rt1)
	var saved_exts2 := PolicyApi.save_to_extensions(loaded1, rt1)
	var rt2: Dictionary = JSON.parse_string(JSON.stringify(saved_exts2)) as Dictionary
	var loaded2 := PolicyApi.load_from_extensions(rt2)
	_assert_eq("ARCH08_roundtrip2_route", str(loaded2["route_id"]), "commerce")
	_assert_eq("ARCH08_roundtrip2_projects", loaded2["projects"], ["chamber_hall", "seed_vault"])
	_assert_eq("ARCH08_roundtrip2_unknown_sibling_kept", int((rt2["unknown_peer"] as Dictionary)["num"]), 9)

	ca.queue_free()
	cb.queue_free()
	await get_tree().process_frame


func _run_arch09_parity_tests(packed: PackedScene) -> void:
	# Same starting snapshot fed to PolicyApi vs legacy choose_town_policy/build_policy_project
	var seed_ctrl: Node = _make_ctrl(packed)
	seed_ctrl.noble_rank_index = 1
	seed_ctrl.total_days_survived = 6
	seed_ctrl.season_index = 0
	seed_ctrl.resources["gold"] = 120
	seed_ctrl.resources["wood"] = 80
	seed_ctrl.resources["stone"] = 60
	seed_ctrl.resources["blueprint"] = 3
	seed_ctrl.caravan_active = true
	seed_ctrl.caravan_orders.clear()
	seed_ctrl.caravan_orders.append({
		"id": 909,
		"title": "四舍五入对照单",
		"desc": "奇数组合",
		"req": {"wood": 1},
		"reward_gold": 101,
		"reward_prestige": 5,
		"completed": false,
	})
	var snap: Dictionary = JSON.parse_string(JSON.stringify(seed_ctrl._build_save_dict())) as Dictionary
	seed_ctrl.queue_free()
	await get_tree().process_frame

	var c_api: Node = _make_ctrl(packed, snap)
	var c_leg: Node = _make_ctrl(packed, snap)

	# Step 1: First pick commerce (free)
	var r_api_1: Dictionary = PolicyApi.choose(c_api.policy_state, "commerce", c_api.noble_rank_index, c_api.total_days_survived, int(c_api.resources["gold"]), c_api._consume_resources)
	var r_leg_1: Dictionary = c_leg.choose_town_policy("commerce")
	_assert_eq("ARCH09_step1_ok_match", bool(r_api_1["ok"]), bool(r_leg_1["ok"]))
	_assert_eq("ARCH09_step1_route_match", str(r_api_1.get("route_id", "")), str(r_leg_1.get("route_id", "")))
	_assert_eq("ARCH09_step1_msg_match", str(r_api_1.get("message", "")), str(r_leg_1.get("message", "")))
	_assert_eq("ARCH09_step1_state_match", c_api.policy_state, c_leg.policy_state)
	_assert_eq("ARCH09_step1_gold_match", int(c_api.resources["gold"]), int(c_leg.resources["gold"]))
	_assert_eq("ARCH09_caravan_round_115_101", c_leg.get_policy_caravan_gold(101), 116)

	# Step 2: Build chamber_hall (30 wood, 20 stone, 1 bp) & repeat build (0 extra cost)
	var b_api_1: Dictionary = PolicyApi.build(c_api.policy_state, "commerce", c_api.resources, c_api._consume_resources)
	var b_leg_1: Dictionary = c_leg.build_policy_project("commerce")
	_assert_eq("ARCH09_build_ok_match", bool(b_api_1["ok"]), bool(b_leg_1["ok"]))
	_assert_eq("ARCH09_build_pid_match", str(b_api_1.get("project_id", "")), str(b_leg_1.get("project_id", "")))
	_assert_eq("ARCH09_build_wood_50", int(c_api.resources["wood"]), 50)
	_assert_eq("ARCH09_build_stone_40", int(c_api.resources["stone"]), 40)
	_assert_eq("ARCH09_build_bp_2", int(c_api.resources["blueprint"]), 2)
	_assert_eq("ARCH09_build_wood_match", int(c_api.resources["wood"]), int(c_leg.resources["wood"]))
	_assert_eq("ARCH09_build_stone_match", int(c_api.resources["stone"]), int(c_leg.resources["stone"]))
	_assert_eq("ARCH09_build_bp_match", int(c_api.resources["blueprint"]), int(c_leg.resources["blueprint"]))
	_assert_approx("ARCH09_comm_125", c_leg.get_policy_commerce_mult(), 1.25)
	_assert_eq("ARCH09_caravan_round_125_101", c_leg.get_policy_caravan_gold(101), 126)

	var b_api_dup: Dictionary = PolicyApi.build(c_api.policy_state, "commerce", c_api.resources, c_api._consume_resources)
	var b_leg_dup: Dictionary = c_leg.build_policy_project("commerce")
	_assert_eq("ARCH09_dup_ok_match", bool(b_api_dup["ok"]), bool(b_leg_dup["ok"]))
	_assert_eq("ARCH09_dup_reason_match", str(b_api_dup.get("reason", "")), str(b_leg_dup.get("reason", "")))
	_assert_eq("ARCH09_dup_wood_still_50", int(c_api.resources["wood"]), 50)

	# Step 3: Switch to agriculture on Day 16 -> commerce project retained but paused (1.0x), agri 1.15x
	c_api.total_days_survived = 16
	c_leg.total_days_survived = 16
	var r_api_2: Dictionary = PolicyApi.choose(c_api.policy_state, "agriculture", c_api.noble_rank_index, c_api.total_days_survived, int(c_api.resources["gold"]), c_api._consume_resources)
	var r_leg_2: Dictionary = c_leg.choose_town_policy("agriculture")
	_assert_eq("ARCH09_switch_ok_match", bool(r_api_2["ok"]), bool(r_leg_2["ok"]))
	_assert_eq("ARCH09_switch_gold_80", int(c_api.resources["gold"]), 80)
	_assert_eq("ARCH09_switch_gold_match", int(c_api.resources["gold"]), int(c_leg.resources["gold"]))
	_assert_eq("ARCH09_switch_state_match", c_api.policy_state, c_leg.policy_state)
	_assert_approx("ARCH09_comm_paused_1", c_leg.get_policy_commerce_mult(), 1.0)
	_assert_approx("ARCH09_agri_active_115", c_leg.get_policy_prod_mult("farm"), 1.15)
	_assert_eq("ARCH09_old_project_retained", TownPolicy.has_project_for_route(c_leg.policy_state, "commerce"), true)

	c_leg.noble_rank_modal.open(1)
	await _capture("09_arch09_switched_agri.png")
	c_leg.noble_rank_modal.close()
	print("ARCH09_PARITY | api_state=%s | leg_state=%s | wood=%d stone=%d bp=%d gold=%d" % [
		JSON.stringify(c_api.policy_state), JSON.stringify(c_leg.policy_state),
		int(c_leg.resources["wood"]), int(c_leg.resources["stone"]),
		int(c_leg.resources["blueprint"]), int(c_leg.resources["gold"]),
	])

	c_api.queue_free()
	c_leg.queue_free()
	await get_tree().process_frame


func _find_button_by_text(root: Node, label_text: String) -> Button:
	for ch in root.get_children():
		if ch is Button and (ch as Button).text == label_text:
			return ch as Button
		var found: Button = _find_button_by_text(ch, label_text)
		if found != null:
			return found
	return null


func _run_arch15_dispatch_tests(packed: PackedScene) -> void:
	var c1: Node = _make_ctrl(packed)
	c1.noble_rank_index = 1
	c1.total_days_survived = 1
	c1.resources["gold"] = 100

	# 1. Read-only query snapshot returns deep copy
	var snap: Dictionary = GameCommands.query_policy(c1.app_session)
	snap["resources"]["gold"] = 999999
	snap["policy_state"]["route_id"] = "tampered"
	_assert_eq("ARCH15_query_gold_isolated", int(c1.resources["gold"]), 100)
	_assert_eq("ARCH15_query_policy_isolated", str(c1.policy_state.get("route_id", "")), "")

	# 2. First pick & duplicate request_id dedup (deducts & notifies only once)
	var pick1: Dictionary = GameCommands.choose_policy(c1.app_session, "test", "req_pick_1", "agriculture", "commit")
	_assert_eq("ARCH15_first_pick_ok", bool(pick1["ok"]), true)

	var notify_count := {"n": 0}
	var unsub_cnt: Callable = c1.subscribe_policy_changed(func(_ev: Dictionary) -> void:
		notify_count["n"] = int(notify_count["n"]) + 1
	)
	c1.total_days_survived = 11
	var sw1: Dictionary = c1.dispatch_choose_policy("test", "req_sw_1", "commerce", "commit")
	_assert_eq("ARCH15_sw1_ok", bool(sw1["ok"]), true)
	_assert_eq("ARCH15_sw1_gold_60", int(c1.resources["gold"]), 60)
	_assert_eq("ARCH15_sw1_notify_1", int(notify_count["n"]), 1)

	var sw1_dup: Dictionary = c1.dispatch_choose_policy("test", "req_sw_1", "commerce", "commit")
	_assert_eq("ARCH15_dup_ok", bool(sw1_dup["ok"]), true)
	_assert_eq("ARCH15_dup_flag", bool(sw1_dup.get("deduplicated", false)), true)
	_assert_eq("ARCH15_dup_no_double_debit", int(c1.resources["gold"]), 60)
	_assert_eq("ARCH15_dup_no_double_notify", int(notify_count["n"]), 1)

	# 3. Same request_id with different content must be rejected
	var sw1_conflict: Dictionary = c1.dispatch_choose_policy("test", "req_sw_1", "scholarship", "commit")
	_assert_eq("ARCH15_conflict_rejected", bool(sw1_conflict["ok"]), false)
	_assert_eq("ARCH15_conflict_reason", str(sw1_conflict.get("reason", "")), "request_id_conflict")
	_assert_eq("ARCH15_conflict_route_unchanged", str(c1.policy_state.get("route_id", "")), "commerce")
	unsub_cnt.call()

	# 4. Preview then balance drop must revalidate live balance on commit
	c1.total_days_survived = 22
	var prev_ok: Dictionary = c1.dispatch_choose_policy("ai", "req_prev_1", "agriculture", "preview")
	_assert_eq("ARCH15_preview_ok", bool(prev_ok["ok"]), true)
	_assert_eq("ARCH15_preview_no_debit", int(c1.resources["gold"]), 60)
	c1.resources["gold"] = 30
	var commit_after_drop: Dictionary = c1.dispatch_choose_policy("ai", "req_reval_fail", "agriculture", "commit")
	_assert_eq("ARCH15_revalidate_fail", bool(commit_after_drop["ok"]), false)
	_assert_eq("ARCH15_revalidate_gold_30", int(c1.resources["gold"]), 30)

	# 5. Listener proposing second command is queued to next phase (Phase 1 listeners complete first)
	c1.resources["gold"] = 100
	var trace_ev: Array[String] = []
	var queued_ret: Dictionary = {}
	var l1_done := {"sent": false}
	var unsub_l1: Callable = c1.subscribe_policy_changed(func(ev: Dictionary) -> void:
		trace_ev.append("L1:%s" % str(ev.get("route_id", "")))
		if not bool(l1_done["sent"]):
			l1_done["sent"] = true
			c1.total_days_survived += 10
			var qr: Dictionary = c1.dispatch_choose_policy("ai", "req_queued_schol", "scholarship", "commit")
			queued_ret["queued"] = bool(qr.get("queued", false))
	)
	var unsub_l2: Callable = c1.subscribe_policy_changed(func(ev: Dictionary) -> void:
		trace_ev.append("L2:%s" % str(ev.get("route_id", "")))
	)
	var p1_res: Dictionary = c1.dispatch_choose_policy("ui", "req_phase1_agri", "agriculture", "commit")
	_assert_eq("ARCH15_phase1_ok", bool(p1_res["ok"]), true)
	_assert_eq("ARCH15_listener_cmd_queued", bool(queued_ret.get("queued", false)), true)
	_assert_eq("ARCH15_phase_order_count_4", trace_ev.size(), 4)
	if trace_ev.size() == 4:
		_assert_eq("ARCH15_phase1_L1_first", trace_ev[0], "L1:agriculture")
		_assert_eq("ARCH15_phase1_L2_before_phase2", trace_ev[1], "L2:agriculture")
		_assert_eq("ARCH15_phase2_L1_second", trace_ev[2], "L1:scholarship")
		_assert_eq("ARCH15_phase2_L2_second", trace_ev[3], "L2:scholarship")
	_assert_eq("ARCH15_phase2_final_route", str(c1.policy_state.get("route_id", "")), "scholarship")
	_assert_eq("ARCH15_phase2_gold_20", int(c1.resources["gold"]), 20)
	unsub_l1.call()
	unsub_l2.call()

	# 6. UI confirm button routes through shared entry and does not double deduct
	c1.total_days_survived += 10
	c1.resources["gold"] = 90
	c1.noble_rank_modal.open(1)
	c1.noble_rank_modal._pending_switch_route = "commerce"
	c1.noble_rank_modal.refresh()
	var confirm_btn: Button = _find_button_by_text(c1.noble_rank_modal.modal_root, "确认切线")
	_assert_true("ARCH15_ui_confirm_btn_found", confirm_btn != null, "确认切线 button")
	if confirm_btn != null:
		confirm_btn.pressed.emit()
	_assert_eq("ARCH15_ui_switched_commerce", str(c1.policy_state.get("route_id", "")), "commerce")
	_assert_eq("ARCH15_ui_single_debit_50", int(c1.resources["gold"]), 50)
	c1.noble_rank_modal.close()
	c1.queue_free()
	await get_tree().process_frame

	# 7. New settlement session does not inherit old dedup records
	var c2: Node = _make_ctrl(packed)
	c2.noble_rank_index = 1
	_assert_eq("ARCH15_new_game_dedup_empty", int(c2.app_session.get_dedup_count()), 0)
	var c2_reuse: Dictionary = c2.dispatch_choose_policy("test", "req_sw_1", "scholarship", "commit")
	_assert_eq("ARCH15_new_game_reuse_req_id_ok", bool(c2_reuse["ok"]), true)
	c2.queue_free()
	await get_tree().process_frame


func _run_all() -> void:
	_run_arch06_headless_api_tests()
	var packed: PackedScene = load("res://scenes/main.tscn")
	await _run_arch07_subscription_tests(packed)
	await _run_arch08_persistence_tests(packed)
	await _run_arch09_parity_tests(packed)
	await _run_arch15_dispatch_tests(packed)

	# --- 09-A: Rank requirement, legacy default 1.0, Day 6 pick -> Day 15 blocked -> Day 16 cost 40 ---
	var ctrl: Node = _make_ctrl(packed)
	ctrl.noble_rank_index = 0
	_assert_eq("09A_rank0_blocked", bool(ctrl.choose_town_policy("agriculture")["ok"]), false)
	_assert_approx("09A_default_agri_1", ctrl.get_policy_prod_mult("farm"), 1.0)
	_assert_approx("09A_default_comm_1", ctrl.get_policy_commerce_mult(), 1.0)
	_assert_approx("09A_default_schol_1", ctrl.get_policy_scholarship_mult(), 1.0)

	ctrl.noble_rank_index = 1
	ctrl.total_days_survived = 6
	ctrl.resources["gold"] = 100
	var c6: Dictionary = ctrl.choose_town_policy("agriculture")
	_assert_eq("09A_day6_first_free_ok", bool(c6["ok"]), true)
	_assert_eq("09A_day6_first_free_gold100", int(ctrl.resources["gold"]), 100)

	# Day 15 (9 days elapsed) -> still 1 day short!
	ctrl.total_days_survived = 15
	var c15: Dictionary = ctrl.choose_town_policy("commerce")
	_assert_eq("09A_day15_blocked", bool(c15["ok"]), false)
	_assert_true("09A_day15_says_1_day_left", str(c15["reason"]).contains("1 天"), str(c15["reason"]))

	# Day 16 (10 days elapsed): gold=39 rejected, gold=40 succeeds; picking active route rejects without charging
	ctrl.total_days_survived = 16
	ctrl.resources["gold"] = 39
	_assert_eq("09A_day16_39gold_blocked", bool(ctrl.choose_town_policy("commerce")["ok"]), false)
	_assert_eq("09A_reselect_same_no_charge", bool(ctrl.choose_town_policy("agriculture")["ok"]), false)
	_assert_eq("09A_39gold_intact", int(ctrl.resources["gold"]), 39)
	ctrl.resources["gold"] = 40
	_assert_eq("09A_day16_40gold_switch_ok", bool(ctrl.choose_town_policy("commerce")["ok"]), true)
	_assert_eq("09A_40gold_deducted", int(ctrl.resources["gold"]), 0)

	# --- 09-C: UI confirm guard, shortage, double-build once, project suspend/restore without repay ---
	# Test UI modal confirm box close without switching
	ctrl.noble_rank_modal.open(1)
	ctrl.noble_rank_modal._pending_switch_route = "scholarship"
	ctrl.noble_rank_modal.close()
	_assert_eq("09C_close_confirm_keeps_commerce", str(ctrl.policy_state["route_id"]), "commerce")

	# Shortage check for project build
	ctrl.resources["wood"] = 29
	ctrl.resources["stone"] = 20
	ctrl.resources["blueprint"] = 1
	var short_p: Dictionary = TownPolicy.can_build_project(ctrl.policy_state, "commerce", ctrl.resources)
	_assert_eq("09C_wood29_project_disabled", bool(short_p["ok"]), false)
	_assert_true("09C_wood29_shows_shortage", str(short_p["reason"]).contains("1 木材"))

	# Build project twice rapidly -> builds once, upgrades commerce to 1.25x
	ctrl.resources["wood"] = 80
	ctrl.resources["stone"] = 60
	ctrl.resources["blueprint"] = 3
	var bp1: Dictionary = ctrl.build_policy_project("commerce")
	var bp2: Dictionary = ctrl.build_policy_project("commerce")
	_assert_eq("09C_build_project_first_ok", bool(bp1["ok"]), true)
	_assert_eq("09C_build_project_second_blocked", bool(bp2["ok"]), false)
	_assert_eq("09C_project_deducted_once_wood50", int(ctrl.resources["wood"]), 50)
	_assert_approx("09B_commerce_project_125", ctrl.get_policy_commerce_mult(), 1.25)

	# Capture policy UI modal screenshot showing Commerce active + built project + others
	ctrl.noble_rank_modal.open(1)
	await _capture("09d_policy_modal.png")
	ctrl.noble_rank_modal.close()

	# Switch away to agriculture on Day 26 -> commerce drops to 1.0x immediately, then switch back Day 36 -> 1.25x without repaying
	ctrl.total_days_survived = 26
	ctrl.resources["gold"] = 100
	_assert_eq("09C_switch_agri_ok", bool(ctrl.choose_town_policy("agriculture")["ok"]), true)
	_assert_approx("09C_commerce_paused_to_1", ctrl.get_policy_commerce_mult(), 1.0)
	ctrl.total_days_survived = 36
	_assert_eq("09C_switch_back_commerce_ok", bool(ctrl.choose_town_policy("commerce")["ok"]), true)
	_assert_approx("09C_commerce_project_restored_125", ctrl.get_policy_commerce_mult(), 1.25)
	_assert_eq("09D_no_second_project_fee_wood50", int(ctrl.resources["wood"]), 50)
	ctrl.queue_free()
	await get_tree().process_frame

	# --- 09-B Exact formula checks: 1.1 * 1.0 * 1.15 = 1.265, winter freeze priority, research preservation ---
	var c_mul: Node = _make_ctrl(packed)
	c_mul.noble_rank_index = 1
	c_mul.morale = 60.0 # morale work mult = 1.00
	var f_bid: int = c_mul._spawn_building("farm", Vector2i(-3, 2), true)
	var v_fd: Node2D = c_mul.villagers[0]
	v_fd.talent_id = ""
	v_fd.job_xp["farm"] = 5 # mastery 熟手 (+10% -> 1.10)
	_assert_eq("09B_assign_farm_v0", bool(c_mul.assign_villager_to_building(int(v_fd.resident_id), f_bid, true)["ok"]), true)
	c_mul.choose_town_policy("agriculture") # 1.15
	var f_info: Dictionary = c_mul.get_building_production_speed_info(f_bid)
	_assert_approx("09B_combined_11_1_115_eq_1265", float(f_info["mult"]), 1.265, 0.0005)

	# Winter dormant crop stays stopped even under agriculture policy
	c_mul.season_index = 3
	c_mul.buildings[f_bid]["crop_id"] = "golden_wheat"
	c_mul.buildings[f_bid]["prod_timer"] = 0.0
	c_mul._tick_buildings(2.0)
	_assert_approx("09B_winter_dormant_still_priority", float(c_mul.buildings[f_bid]["prod_timer"]), 0.0)
	c_mul.queue_free()
	await get_tree().process_frame

	# --- 09-D: Cloned isolated save 3-city comparison (same crop, same 100g order, same active research) ---
	var c_base: Node = _make_ctrl(packed)
	c_base.noble_rank_index = 1
	c_base.morale = 60.0
	c_base.season_index = 0
	c_base.resources["gold"] = 200
	c_base.resources["wood"] = 200
	c_base.resources["stone"] = 200
	c_base.resources["blueprint"] = 5
	c_base._spawn_building("farm", Vector2i(-3, 2), true)
	c_base._spawn_building("academy", Vector2i(3, -2), true)
	c_base.caravan_active = true
	c_base.caravan_orders.clear()
	c_base.caravan_orders.append({
		"id": 901,
		"title": "对照百金商单",
		"desc": "对照测试",
		"req": {"wood": 5},
		"reward_gold": 100,
		"reward_prestige": 10,
		"completed": false,
	})
	c_base.active_research = {"id": "tech_masonry", "elapsed": 5.0, "duration": 40.0}
	var base_save: Dictionary = JSON.parse_string(JSON.stringify(c_base._build_save_dict())) as Dictionary
	c_base.queue_free()
	await get_tree().process_frame

	# Verify legacy save with empty policy gives 1.0x across all 3
	var leg_save: Dictionary = JSON.parse_string(JSON.stringify(base_save)) as Dictionary
	(leg_save["extensions"] as Dictionary).erase("policy")
	var c_leg: Node = _make_ctrl(packed, leg_save)
	_assert_approx("09A_legacy_agri_1", c_leg.get_policy_prod_mult("farm"), 1.0)
	_assert_approx("09A_legacy_comm_1", c_leg.get_policy_commerce_mult(), 1.0)
	_assert_approx("09A_legacy_schol_1", c_leg.get_policy_scholarship_mult(), 1.0)
	c_leg.queue_free()
	await get_tree().process_frame

	var results: Dictionary = {}
	for route_k in ["baseline", "agriculture", "commerce", "scholarship"]:
		var ci: Node = _make_ctrl(packed, base_save)
		if route_k != "baseline":
			_assert_eq("09D_pick_%s" % route_k, bool(ci.choose_town_policy(route_k)["ok"]), true)
		var farm_bid: int = int(ci.get_buildings_of_type("farm")[0])
		ci.buildings[farm_bid]["prod_timer"] = 0.0
		ci.buildings[farm_bid]["crop_id"] = "golden_wheat"
		ci.buildings[farm_bid]["is_irrigated"] = false
		# Clear workers on farm so worker_mult == 1.0 for pure route comparison
		for v in ci.villagers:
			v.job_building_id = -1
		ci._tick_buildings(1.0)
		var real_farm_dt: float = float(ci.buildings[farm_bid]["prod_timer"])

		var gold_pre: int = int(ci.resources["gold"])
		_assert_eq("09D_caravan_%s" % route_k, ci.complete_caravan_order(901), true)
		var real_order_gold: int = int(ci.resources["gold"]) - gold_pre

		var res_pre: float = float(ci.active_research["elapsed"])
		ci._tick_research(1.0)
		var real_res_dt: float = float(ci.active_research["elapsed"]) - res_pre

		results[route_k] = {"farm_dt": real_farm_dt, "order_gold": real_order_gold, "res_dt": real_res_dt}
		print("POLICY_COMPARE | route=%-11s | real_farm_1s=%.4f | real_order_gold=%d | real_research_1s=%.4f" % [
			route_k, real_farm_dt, real_order_gold, real_res_dt
		])
		if route_k == "scholarship":
			# Switch away after research progress to verify no regression, plus reload with project built
			_assert_eq("09D_build_library", bool(ci.build_policy_project("scholarship")["ok"]), true)
			ci.total_days_survived += 10
			var pre_sw_elapsed: float = float(ci.active_research["elapsed"])
			_assert_eq("09B_switch_from_schol_ok", bool(ci.choose_town_policy("commerce")["ok"]), true)
			_assert_approx("09B_research_progress_preserved", float(ci.active_research["elapsed"]), pre_sw_elapsed)
			var rel_save: Dictionary = JSON.parse_string(JSON.stringify(ci._build_save_dict())) as Dictionary
			ci.queue_free()
			await get_tree().process_frame
			var ci_rel: Node = _make_ctrl(packed, rel_save)
			_assert_eq("09D_reload_library_built", TownPolicy.has_project_for_route(ci_rel.policy_state, "scholarship"), true)
			_assert_approx("09D_reload_comm_115", ci_rel.get_policy_commerce_mult(), 1.15)
			ci_rel.queue_free()
			await get_tree().process_frame
		else:
			ci.queue_free()
			await get_tree().process_frame

	# Cross-verify only the designated metric changes in each route
	var b_m: Dictionary = results["baseline"]
	var a_m: Dictionary = results["agriculture"]
	var c_m: Dictionary = results["commerce"]
	var s_m: Dictionary = results["scholarship"]
	_assert_approx("09D_agri_farm_115x", float(a_m["farm_dt"]) / float(b_m["farm_dt"]), 1.15, 0.002)
	_assert_eq("09D_agri_order_unchanged_100", int(a_m["order_gold"]), 100)
	_assert_approx("09D_agri_research_unchanged", float(a_m["res_dt"]), float(b_m["res_dt"]))

	_assert_approx("09D_comm_farm_unchanged", float(c_m["farm_dt"]), float(b_m["farm_dt"]))
	_assert_eq("09D_comm_order_115", int(c_m["order_gold"]), 115)
	_assert_approx("09D_comm_research_unchanged", float(c_m["res_dt"]), float(b_m["res_dt"]))

	_assert_approx("09D_schol_farm_unchanged", float(s_m["farm_dt"]), float(b_m["farm_dt"]))
	_assert_eq("09D_schol_order_unchanged_100", int(s_m["order_gold"]), 100)
	_assert_approx("09D_schol_research_115x", float(s_m["res_dt"]) / float(b_m["res_dt"]), 1.15, 0.002)

	await _run_arch21_trade_tests(packed)
	await _run_arch28_ledger_tests(packed)

	GameData.pending_load_save = false
	GameData.cached_save_data = {}

	if _failures.is_empty():
		print("ALL_09_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)


func _run_arch21_trade_tests(packed: PackedScene) -> void:
	# 1. Headless pure rule tests: quote validity, rounding, full warehouse guard, buy & sell
	var idef := {"unit_qty": 5, "base_buy": 15, "base_sell": 9}
	var q_pure: Dictionary = EconomyApi.get_market_quote("wood", idef, 1.15, 1, 5, 3)
	_assert_eq("ARCH21_rule_quote_buy_round_17", int(q_pure["buy_price"]), 17)
	_assert_eq("ARCH21_rule_quote_sell_round_10", int(q_pure["sell_price"]), 10)
	_assert_eq("ARCH21_rule_quote_valid_day_5", int(q_pure["valid_until_day"]), 5)

	var p_inv := {"gold": 100, "wood": 20}
	var p_mults := {"wood": 1.15}
	var p_shift := {"wood": 0.0}
	var r_exp: Dictionary = EconomyApi.buy_item(p_inv, 100, p_mults, p_shift, "wood", q_pure, 6, 3)
	_assert_eq("ARCH21_rule_expired_quote_rejected", bool(r_exp["ok"]), false)
	_assert_eq("ARCH21_rule_expired_gold_intact", int(p_inv["gold"]), 100)

	var r_full: Dictionary = EconomyApi.buy_item({"gold": 100, "wood": 50}, 50, p_mults, p_shift, "wood", q_pure, 5, 3)
	_assert_eq("ARCH21_rule_full_warehouse_rejected", bool(r_full["ok"]), false)
	_assert_eq("ARCH21_rule_full_reason", str(r_full["reason"]), "warehouse_full")

	var r_buy: Dictionary = EconomyApi.buy_item(p_inv, 100, p_mults, p_shift, "wood", q_pure, 5, 3)
	_assert_eq("ARCH21_rule_buy_ok", bool(r_buy["ok"]), true)
	_assert_eq("ARCH21_rule_buy_gold_83", int(p_inv["gold"]), 83)
	_assert_eq("ARCH21_rule_buy_wood_25", int(p_inv["wood"]), 25)
	var r_sell: Dictionary = EconomyApi.sell_item(p_inv, p_mults, p_shift, "wood", q_pure, 5, 3)
	_assert_eq("ARCH21_rule_sell_ok", bool(r_sell["ok"]), true)
	_assert_eq("ARCH21_rule_sell_gold_93", int(p_inv["gold"]), 93)
	_assert_eq("ARCH21_rule_sell_wood_20", int(p_inv["wood"]), 20)

	# 2. Real scene: rounding, buy/sell sample, full warehouse, depart preserves records/extensions, double click & reload
	var c: Node = _make_ctrl(packed)
	c.noble_rank_index = 1
	c.dispatch_choose_policy("test", "arch21_comm", "commerce", "commit")
	_assert_eq("ARCH21_scene_comm_round_101", c.get_policy_caravan_gold(101), 116)
	c.resources["gold"] = 300
	c.resources["wood"] = 20
	c.save_extensions["custom_tag"] = "keep_me"

	# Real buy & sell sample in main scene
	var q_wood: Dictionary = c.get_market_quote("wood")
	var g_b0: int = int(c.resources["gold"])
	var w_b0: int = int(c.resources["wood"])
	_assert_eq("ARCH21_scene_real_buy_ok", c.market_buy_item("wood"), true)
	_assert_eq("ARCH21_scene_real_buy_gold", int(c.resources["gold"]), g_b0 - int(q_wood["buy_price"]))
	_assert_eq("ARCH21_scene_real_buy_wood", int(c.resources["wood"]), w_b0 + int(q_wood["unit_qty"]))
	var q_wood_after: Dictionary = c.get_market_quote("wood")
	_assert_eq("ARCH21_scene_real_sell_ok", c.market_sell_item("wood"), true)
	_assert_eq("ARCH21_scene_real_sell_gold", int(c.resources["gold"]), g_b0 - int(q_wood["buy_price"]) + int(q_wood_after["sell_price"]))
	_assert_eq("ARCH21_scene_real_sell_wood", int(c.resources["wood"]), w_b0)
	_assert_eq("ARCH21_scene_trade_records_2", c.trade_records.size(), 2)

	# Full warehouse buy fails without spending gold
	c.resources["wood"] = c.resource_cap
	var g_full_pre: int = int(c.resources["gold"])
	_assert_eq("ARCH21_scene_full_buy_rejected", c.market_buy_item("wood"), false)
	_assert_eq("ARCH21_scene_full_buy_gold_intact", int(c.resources["gold"]), g_full_pre)

	# Caravan order preview -> caravan departs -> completion rejected AND trade_records + save_extensions intact!
	c._spawn_caravan_visit()
	c.caravan_orders.clear()
	c.caravan_orders.append({"id": 701, "template_id": "t_wood", "title": "木料急单", "desc": "", "req": {"wood": 10}, "reward_gold": 100, "reward_prestige": 15, "completed": false})
	c.caravan_market_modal.open(0)
	c._depart_caravan_visit()
	_assert_eq("ARCH21_depart_blocks_order", c.complete_caravan_order(701), false)
	_assert_eq("ARCH21_depart_keeps_trade_records", c.trade_records.size(), 2)
	_assert_eq("ARCH21_depart_keeps_save_extensions", str(c.save_extensions.get("custom_tag", "")), "keep_me")
	c.caravan_market_modal.close()

	# Respawn caravan -> double-click same order completes once -> save & reload -> click again rejected
	c._spawn_caravan_visit()
	c.caravan_orders.clear()
	c.caravan_orders.append({"id": 702, "template_id": "t_food", "title": "粮食订单", "desc": "", "req": {"food": 5}, "reward_gold": 100, "reward_prestige": 20, "completed": false})
	c.resources["food"] = 50
	var g_ord_pre: int = int(c.resources["gold"])
	_assert_eq("ARCH21_order_first_click_ok", c.complete_caravan_order(702), true)
	_assert_eq("ARCH21_order_double_click_rejected", c.complete_caravan_order(702), false)
	_assert_eq("ARCH21_order_paid_once_115", int(c.resources["gold"]) - g_ord_pre, 115)
	_assert_eq("ARCH21_order_records_3", c.trade_records.size(), 3)

	var save21: Dictionary = JSON.parse_string(JSON.stringify(c._build_save_dict())) as Dictionary
	c.queue_free()
	await get_tree().process_frame

	var c_rel: Node = _make_ctrl(packed, save21)
	var g_rel_pre: int = int(c_rel.resources["gold"])
	_assert_eq("ARCH21_reload_completed_order_rejected", c_rel.complete_caravan_order(702), false)
	_assert_eq("ARCH21_reload_gold_intact", int(c_rel.resources["gold"]), g_rel_pre)
	_assert_eq("ARCH21_reload_trade_records_3", c_rel.trade_records.size(), 3)
	c_rel.queue_free()
	await get_tree().process_frame

	# 3. Whole-bundle capacity (ARCH-11/21): 10 slots reject, 15 slots fit exactly.
	var wood_def: Dictionary = {"unit_qty": 15, "base_buy": 16, "base_sell": 11}
	var q_bundle: Dictionary = EconomyApi.get_market_quote("wood", wood_def, 1.0, 0, 5, 3)
	_assert_eq("ARCH21_bundle_quote_qty_15", int(q_bundle["unit_qty"]), 15)
	_assert_eq("ARCH21_bundle_quote_price_16", int(q_bundle["buy_price"]), 16)
	var inv10: Dictionary = {"gold": 100, "wood": 390}
	var r10: Dictionary = EconomyApi.buy_item(inv10, 400, {"wood": 1.0}, {"wood": 0.0}, "wood", q_bundle, 5, 3)
	_assert_eq("ARCH21_bundle_space10_rejected", bool(r10["ok"]), false)
	_assert_eq("ARCH21_bundle_space10_reason", str(r10["reason"]), "warehouse_full")
	_assert_eq("ARCH21_bundle_space10_left", int(r10["space_left"]), 10)
	_assert_eq("ARCH21_bundle_space10_gold_intact", int(inv10["gold"]), 100)
	_assert_eq("ARCH21_bundle_space10_wood_intact", int(inv10["wood"]), 390)
	var inv15: Dictionary = {"gold": 100, "wood": 385}
	var r15: Dictionary = EconomyApi.buy_item(inv15, 400, {"wood": 1.0}, {"wood": 0.0}, "wood", q_bundle, 5, 3)
	_assert_eq("ARCH21_bundle_space15_ok", bool(r15["ok"]), true)
	_assert_eq("ARCH21_bundle_space15_gold_84", int(inv15["gold"]), 84)
	_assert_eq("ARCH21_bundle_space15_wood_400", int(inv15["wood"]), 400)
	_assert_eq("ARCH21_bundle_space15_overflow_0", int(r15["overflow"]), 0)

	# 4. Real modal button: displayed 16g quote must not be charged after multiplier jumps to 1.5.
	var c_ui: Node = _make_ctrl(packed)
	c_ui.resources["gold"] = 100
	c_ui.resources["wood"] = 0
	c_ui.market_price_mults["wood"] = 1.0
	c_ui.market_quote_version += 1
	c_ui.caravan_market_modal.open(1)
	var ui_quote_a: Dictionary = c_ui.caravan_market_modal._market_pending["wood"]["quote"]
	var ui_req_a: String = str(c_ui.caravan_market_modal._market_pending["wood"]["request_id"])
	var ui_buy: Button = c_ui.caravan_market_modal._market_row_refs["wood"]["buy_btn"]
	_assert_eq("ARCH21_ui_quote_16", int(ui_quote_a["buy_price"]), 16)
	_assert_eq("ARCH21_ui_button_16", ui_buy.text, "买 16金")
	_assert_true("ARCH21_ui_request_nonempty", not ui_req_a.is_empty(), ui_req_a)
	c_ui.market_price_mults["wood"] = 1.5
	ui_buy.pressed.emit()
	_assert_eq("ARCH21_ui_stale_gold_100", int(c_ui.resources["gold"]), 100)
	_assert_eq("ARCH21_ui_stale_wood_0", int(c_ui.resources["wood"]), 0)
	_assert_eq("ARCH21_ui_stale_ledger_0", (c_ui.finance_ledger["committed"] as Array).size(), 0)
	_assert_eq("ARCH21_ui_refreshed_24", int(c_ui.caravan_market_modal._market_pending["wood"]["quote"]["buy_price"]), 24)
	_assert_eq("ARCH21_ui_button_24", ui_buy.text, "买 24金")
	var ui_req_b: String = str(c_ui.caravan_market_modal._market_pending["wood"]["request_id"])
	_assert_true("ARCH21_ui_request_changed", ui_req_b != ui_req_a, "%s -> %s" % [ui_req_a, ui_req_b])
	ui_buy.pressed.emit()
	_assert_eq("ARCH21_ui_confirm_gold_76", int(c_ui.resources["gold"]), 76)
	_assert_eq("ARCH21_ui_confirm_wood_15", int(c_ui.resources["wood"]), 15)
	_assert_eq("ARCH21_ui_confirm_ledger_1", (c_ui.finance_ledger["committed"] as Array).size(), 1)
	var ui_row: Dictionary = c_ui.finance_ledger["committed"][0] as Dictionary
	_assert_eq("ARCH21_ui_ledger_total_24", int(ui_row["total"]), 24)
	_assert_eq("ARCH21_ui_ledger_request_matches", str(ui_row["request_id"]), ui_req_b)
	c_ui.queue_free()
	await get_tree().process_frame


func _run_arch28_ledger_tests(packed: PackedScene) -> void:
	# 1. Pure F01 bread example: 2 loaves @ 3g -> buyer -6g/+2 bread, seller +6g/-2 bread
	var ledger: Dictionary = LedgerApi.make_default_state()
	var buyer: Dictionary = {"gold": 20, "bread": 0}
	var seller: Dictionary = {"gold": 10, "bread": 5}
	var res_ok: Dictionary = LedgerApi.execute_settlement(ledger, buyer, seller, {
		"request_id": "bread_tx_01",
		"sim_time": 14.5,
		"day": 2,
		"buyer": "resident_1",
		"seller": "bakery_xiaoxue",
		"item_id": "bread",
		"qty": 2,
		"unit": "个",
		"unit_price": 3,
		"fee": 0,
	})
	_assert_eq("ARCH28_bread_ok", bool(res_ok["ok"]), true)
	_assert_eq("ARCH28_bread_buyer_gold_14", int(buyer["gold"]), 14)
	_assert_eq("ARCH28_bread_buyer_bread_2", int(buyer["bread"]), 2)
	_assert_eq("ARCH28_bread_seller_gold_16", int(seller["gold"]), 16)
	_assert_eq("ARCH28_bread_seller_bread_3", int(seller["bread"]), 3)
	var ent: Dictionary = res_ok["entry"]
	_assert_eq("ARCH28_bread_tx_id", str(ent["tx_id"]), "TX-000001")
	_assert_eq("ARCH28_bread_total_6", int(ent["total"]), 6)
	_assert_eq("ARCH28_bread_status_committed", str(ent["status"]), "committed")

	# Duplicate request settled only once
	var res_dup: Dictionary = LedgerApi.execute_settlement(ledger, buyer, seller, {
		"request_id": "bread_tx_01",
		"sim_time": 14.6,
		"day": 2,
		"buyer": "resident_1",
		"seller": "bakery_xiaoxue",
		"item_id": "bread",
		"qty": 2,
		"unit": "个",
		"unit_price": 3,
		"fee": 0,
	})
	_assert_eq("ARCH28_bread_dup_rejected", bool(res_dup["ok"]), false)
	_assert_eq("ARCH28_bread_dup_gold_unchanged", int(buyer["gold"]), 14)
	_assert_eq("ARCH28_bread_ledger_still_1", (ledger["committed"] as Array).size(), 1)

	# Insufficient gold & insufficient stock write ZERO committed rows
	var res_no_gold: Dictionary = LedgerApi.execute_settlement(ledger, {"gold": 5, "bread": 0}, seller, {
		"request_id": "bread_fail_gold",
		"buyer": "poor",
		"seller": "bakery_xiaoxue",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
	})
	var res_no_stock: Dictionary = LedgerApi.execute_settlement(ledger, buyer, {"gold": 10, "bread": 1}, {
		"request_id": "bread_fail_stock",
		"buyer": "resident_1",
		"seller": "empty_bakery",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
	})
	_assert_eq("ARCH28_short_gold_rejected", bool(res_no_gold["ok"]), false)
	_assert_eq("ARCH28_short_stock_rejected", bool(res_no_stock["ok"]), false)
	_assert_eq("ARCH28_failures_write_zero_rows", (ledger["committed"] as Array).size(), 1)

	# Report reads ONLY committed records & reconciles to tx_id
	var rep_bread: Dictionary = LedgerApi.summarize_report(ledger, "bread")
	_assert_eq("ARCH28_report_tx_count_1", int(rep_bread["tx_count"]), 1)
	_assert_eq("ARCH28_report_volume_6", int(rep_bread["total_volume"]), 6)
	_assert_eq("ARCH28_report_qty_2", int(rep_bread["total_qty"]), 2)
	var traced: Dictionary = LedgerApi.find_by_tx_id(ledger, str((rep_bread["source_tx_ids"] as Array)[0]))
	_assert_eq("ARCH28_trace_by_tx_id_item", str(traced.get("item_id", "")), "bread")
	_assert_eq("ARCH28_trace_by_tx_id_buyer", str(traced.get("buyer", "")), "resident_1")

	# 2. Live scene trade ledger with real item ("wood"), save/reload dedup & reconciliation
	var c: Node = _make_ctrl(packed)
	c.resources["gold"] = 300
	c.resources["wood"] = 20
	var q_wood: Dictionary = c.get_market_quote("wood")
	var buy_price: int = int(q_wood["buy_price"])
	_assert_eq("ARCH28_scene_buy_wood_ok", c.market_buy_item("wood", "scene_buy_wood_1"), true)
	_assert_eq("ARCH28_scene_buy_wood_dup_blocked", c.market_buy_item("wood", "scene_buy_wood_1"), false)
	_assert_eq("ARCH28_scene_gold_debited_once", int(c.resources["gold"]), 300 - buy_price)

	var snap28: Dictionary = JSON.parse_string(JSON.stringify(c._build_save_dict())) as Dictionary
	c.queue_free()
	await get_tree().process_frame

	var c_rel: Node = _make_ctrl(packed, snap28)
	_assert_eq("ARCH28_reload_dup_request_blocked", c_rel.market_buy_item("wood", "scene_buy_wood_1"), false)
	_assert_eq("ARCH28_reload_gold_preserved", int(c_rel.resources["gold"]), 300 - buy_price)
	var rep_scene: Dictionary = LedgerApi.summarize_report(c_rel.finance_ledger, "wood")
	_assert_eq("ARCH28_scene_report_tx_1", int(rep_scene["tx_count"]), 1)
	_assert_eq("ARCH28_scene_report_volume_matches_price", int(rep_scene["total_volume"]), buy_price)
	var scene_src: Dictionary = LedgerApi.find_by_tx_id(c_rel.finance_ledger, str((rep_scene["source_tx_ids"] as Array)[0]))
	_assert_eq("ARCH28_scene_audit_tx_total", int(scene_src.get("total", -1)), buy_price)
	c_rel.queue_free()
	await get_tree().process_frame

	# 3. Contradictory external total must be rejected before any stock or row changes.
	var bad_ledger: Dictionary = LedgerApi.make_default_state()
	var bad_buyer: Dictionary = {"gold": 10, "bread": 0}
	var bad_seller: Dictionary = {"gold": 0, "bread": 5}
	var bad_total: Dictionary = LedgerApi.execute_settlement(bad_ledger, bad_buyer, bad_seller, {
		"request_id": "arch28_bad_total",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"total": 0,
	})
	_assert_eq("ARCH28_bad_total_rejected", bool(bad_total["ok"]), false)
	_assert_eq("ARCH28_bad_total_reason", str(bad_total["reason"]), "total_mismatch")
	_assert_eq("ARCH28_bad_total_expected_6", int(bad_total["expected_total"]), 6)
	_assert_eq("ARCH28_bad_total_buyer_gold_10", int(bad_buyer["gold"]), 10)
	_assert_eq("ARCH28_bad_total_buyer_bread_0", int(bad_buyer["bread"]), 0)
	_assert_eq("ARCH28_bad_total_rows_0", (bad_ledger["committed"] as Array).size(), 0)
	var bad_direct: Dictionary = LedgerApi.record_committed_entry(bad_ledger, {
		"request_id": "arch28_direct_bad",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"total": 0,
	})
	_assert_eq("ARCH28_direct_bad_total_empty", bad_direct.is_empty(), true)
	_assert_eq("ARCH28_direct_bad_total_rows_0", (bad_ledger["committed"] as Array).size(), 0)

	# 4. Fee destination: default market sink, explicit seller credit, report split.
	var fee_ledger: Dictionary = LedgerApi.make_default_state()
	var fee_buyer: Dictionary = {"gold": 20, "bread": 0}
	var fee_seller: Dictionary = {"gold": 0, "bread": 5}
	var fee_tx: Dictionary = LedgerApi.execute_settlement(fee_ledger, fee_buyer, fee_seller, {
		"request_id": "arch28_fee_sink",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"fee": 2,
	})
	_assert_eq("ARCH28_fee_sink_buyer_12", int(fee_buyer["gold"]), 12)
	_assert_eq("ARCH28_fee_sink_seller_6", int(fee_seller["gold"]), 6)
	_assert_eq("ARCH28_fee_sink_recipient", str((fee_tx["entry"] as Dictionary)["fee_recipient"]), "market")
	var fee_report: Dictionary = LedgerApi.summarize_report(fee_ledger, "bread")
	_assert_eq("ARCH28_fee_report_total_2", int(fee_report["total_fees"]), 2)
	_assert_eq("ARCH28_fee_report_market_2", int((fee_report["fees_by_recipient"] as Dictionary).get("market", 0)), 2)
	var fee_seller_ledger: Dictionary = LedgerApi.make_default_state()
	var fee_seller_buyer: Dictionary = {"gold": 20, "bread": 0}
	var fee_seller_inv: Dictionary = {"gold": 0, "bread": 5}
	var fee_seller_tx: Dictionary = LedgerApi.execute_settlement(fee_seller_ledger, fee_seller_buyer, fee_seller_inv, {
		"request_id": "arch28_fee_seller",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"fee": 2,
		"fee_recipient": "seller",
	})
	_assert_eq("ARCH28_fee_seller_gold_8", int(fee_seller_inv["gold"]), 8)
	_assert_eq("ARCH28_fee_seller_recipient", str((fee_seller_tx["entry"] as Dictionary)["fee_recipient"]), "seller")
	var fee_bad: Dictionary = LedgerApi.execute_settlement(LedgerApi.make_default_state(), {"gold": 20, "bread": 0}, {"gold": 0, "bread": 5}, {
		"request_id": "arch28_fee_bad",
		"item_id": "bread",
		"qty": 2,
		"unit_price": 3,
		"fee": 1,
		"fee_recipient": "nobody",
	})
	_assert_eq("ARCH28_fee_bad_rejected", bool(fee_bad["ok"]), false)
	_assert_eq("ARCH28_fee_bad_reason", str(fee_bad["reason"]), "invalid_fee_recipient")
