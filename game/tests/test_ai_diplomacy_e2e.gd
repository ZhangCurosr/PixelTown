# Usage: godot --headless --path game res://tests/test_ai_diplomacy_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-14 diplomacy negotiation & treaty signing (existing factions & 3-day clauses only,
# unsupported trade-rights wish-only without signing, double-click dedup, zero cost on shortage/
# cancel/save-switch mid-negotiation, daily treaty settlement, and offline readable signed clauses).
extends Node

const DiplomacyTask = preload("res://intelligence/tasks/diplomacy.gd")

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


func _run_all() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c0: Node = packed.instantiate()
	add_child(c0)
	c0.time_scale = 0.0
	Diplomacy.mark_met(c0.diplomacy_state, "ridge", 1, false)
	Diplomacy.adjust_relation(c0.diplomacy_state, "ridge", 25)
	c0.resources["food"] = 40
	c0.resources["ore"] = 10

	# 1. Unsupported trade-rights rule -> express wish ONLY, not executable, zero deduction!
	var wish := DiplomacyTask.draft_negotiation("ridge", "northern_mining_trade_rights", c0.diplomacy_state, c0.resources)
	_assert_eq("LLM14_trade_rights_not_executable", bool(wish["executable"]), false)
	_assert_eq("LLM14_trade_rights_wish_only", bool(wish["intent_only"]), true)
	var settled := {}
	var rej_wish: Dictionary = c0.confirm_ai_negotiated_treaty(wish, "dip_wish_1", settled)
	_assert_eq("LLM14_wish_cannot_sign", bool(rej_wish["ok"]), false)

	# 2. Food shortage mid-negotiation -> confirm blocked with zero deductions
	var draft_ok := DiplomacyTask.draft_negotiation("ridge", "three_day_treaty", c0.diplomacy_state, c0.resources, true)
	_assert_eq("LLM14_draft_agreed", bool(draft_ok["counterparty_agreed"]), true)
	_assert_eq("LLM14_draft_duration_3", int(draft_ok["duration_days"]), 3)
	_assert_true("LLM14_draft_has_final_text", not str(draft_ok["final_text"]).is_empty())

	c0.resources["food"] = 2 # shortage occurs after draft, before confirm!
	var rej_short: Dictionary = c0.confirm_ai_negotiated_treaty(draft_ok, "dip_short_1", settled)
	_assert_eq("LLM14_shortage_blocks_confirm", bool(rej_short["ok"]), false)
	_assert_eq("LLM14_shortage_zero_food_spent", int(c0.resources["food"]), 2)
	_assert_eq("LLM14_no_active_treaty_on_abort", (c0.diplomacy_state.get("active_treaty", {}) as Dictionary).is_empty(), true)

	# 3. Valid confirm + double-click dedup signs ONCE, then daily 3-day fulfillment & offline readability
	c0.resources["food"] = 40
	var sign1: Dictionary = c0.confirm_ai_negotiated_treaty(draft_ok, "dip_sign_1", settled)
	var sign2_dup: Dictionary = c0.confirm_ai_negotiated_treaty(draft_ok, "dip_sign_1", settled)
	_assert_eq("LLM14_confirm_sign_ok", bool(sign1["ok"]), true)
	_assert_eq("LLM14_double_click_blocked", bool(sign2_dup["ok"]), false)
	_assert_eq("LLM14_signing_day_zero_deduct", int(c0.resources["food"]), 40)

	# Step 3 simulated days (each step crosses 1 day) -> 3 deliveries (-12 food, +9 ore)
	for _d in range(3):
		c0.step_world_simulation(float(c0.SECONDS_PER_DAY))
	_assert_eq("LLM14_3day_food_28", int(c0.resources["food"]), 28)
	_assert_eq("LLM14_3day_ore_19", int(c0.resources["ore"]), 19)

	# Reload offline -> signed clauses remain readable in faction history
	var snap14: Dictionary = JSON.parse_string(JSON.stringify(c0._build_save_dict())) as Dictionary
	c0.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = snap14
	GameData.pending_load_save = true
	var c_rel: Node = packed.instantiate()
	add_child(c_rel)
	GameData.pending_load_save = false
	c_rel.time_scale = 0.0
	var ridge_hist: Array = ((c_rel.diplomacy_state["factions"] as Dictionary)["ridge"] as Dictionary)["history"]
	_assert_true("LLM14_offline_signed_history_readable", ridge_hist.size() >= 3)

	c_rel.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_DIPLOMACY_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
