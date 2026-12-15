# Usage: godot --headless --path game res://tests/test_town_economy_e2e.tscn
# Runtime: Godot 4.8 GDScript scene (requires GameData/SfxManager/PillowfortStorage autoloads).
# Does: Verifies pure town-economy rules through LedgerApi (default/restore/step, open/day/refill/close,
#       wages, no overdraft, household bread once, outpost isolation, refunds, events cap, read-only inputs)
#       and real controller entrypoints (query/open/refill/day settlement, manual reassignment, child,
#       no stock, demolition/rebuild, damage_building cleanup, save/load, legacy saves, malformed state).
# Does not: Preload internal economy modules, modify old tests/tools, or touch player saves outside the isolated copy.
extends Node

const LedgerApi = preload("res://modules/finance/ledger_api.gd")
const V8_FIXTURE := "res://tests/fixtures/save_compat/save_v8_policy_families.json"
const V7_FIXTURE := "res://tests/fixtures/save_compat/save_v7_legacy.json"
const FARM_KEY := "farm@4,2"
const MINE_KEY := "iron_mine@5,2"
const BAKERY_KEY := "bakery@6,2"

var _failures: Array[String] = []


func _assert_eq(label: String, actual: Variant, expected: Variant, detail: String = "") -> void:
	if actual == expected:
		print("PASS | %s | actual=%s" % [label, str(actual)])
	else:
		var msg := "FAIL | %s | actual=%s | expected=%s" % [label, str(actual), str(expected)]
		if not detail.is_empty():
			msg += " | detail=%s" % detail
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


func _all_strings(raw: Variant) -> bool:
	if not (raw is Array):
		return false
	for item in (raw as Array):
		if not (item is String):
			return false
	return true


func _deep_copy_variant(value: Variant) -> Variant:
	if value is Dictionary or value is Array:
		return value.duplicate(true)
	return value


func _make_site(key: String, job: String, rid: int) -> Dictionary:
	return {"key": key, "job": job, "rid": rid}


func _make_person(rid: int, house: String, child: bool = false) -> Dictionary:
	return {"rid": rid, "house": house, "child": child}


func _make_snapshot(day: int, gold: int, ration: int, sites: Array, people: Array) -> Dictionary:
	return {"day": day, "gold": gold, "ration": ration, "sites": sites, "people": people}


func _family_state_shape_ok(state: Dictionary) -> bool:
	return (
		state.has("last_day") and state["last_day"] is int
		and state.has("firms") and state["firms"] is Dictionary
		and state.has("wallets") and state["wallets"] is Dictionary
		and state.has("events") and state["events"] is Array
		and state.has("next_id") and state["next_id"] is int
	)


func _assert_economy_state_shape(label: String, state: Dictionary) -> void:
	_assert_true("%s_fields" % label, _family_state_shape_ok(state), "keys=%s" % str(state.keys()))
	_assert_true(
		"%s_events_clean" % label,
		_all_strings(state.get("events", [])) and (state.get("events", []) as Array).size() <= 20,
		"events=%s" % str(state.get("events", []))
	)
	_assert_true("%s_next_id_positive" % label, int(state.get("next_id", 0)) > 0, "next_id=%s" % str(state.get("next_id", 0)))


func _assert_result_shape(label: String, res: Dictionary) -> void:
	var shape_ok: bool = (
		res.has("ok") and res["ok"] is bool
		and res.has("reason") and res["reason"] is String
		and res.has("state") and res["state"] is Dictionary
		and res.has("gold_delta") and res["gold_delta"] is int
		and res.has("ration_delta") and res["ration_delta"] is int
		and res.has("meals") and res["meals"] is Dictionary
	)
	_assert_true("%s_result_shape" % label, shape_ok, "keys=%s" % str(res.keys()))


func _assert_fails_clean(label: String, res: Dictionary, previous: Dictionary) -> void:
	_assert_eq("%s_rejected" % label, bool(res.get("ok", true)), false)
	_assert_true("%s_reason_text" % label, str(res.get("reason", "")).length() > 0, "reason=%s" % str(res.get("reason", "")))
	_assert_eq("%s_gold_delta0" % label, int(res.get("gold_delta", -1)), 0)
	_assert_eq("%s_ration_delta0" % label, int(res.get("ration_delta", -1)), 0)
	_assert_true("%s_meals_empty" % label, (res.get("meals", {}) as Dictionary).is_empty(), "meals=%s" % str(res.get("meals", {})))
	_assert_eq("%s_state_unchanged" % label, res.get("state", {}), previous)


func _step_checked(label: String, previous: Dictionary, snapshot: Dictionary, command: Dictionary) -> Dictionary:
	var prev_copy: Dictionary = previous.duplicate(true)
	var snap_copy: Dictionary = snapshot.duplicate(true)
	var cmd_copy: Dictionary = command.duplicate(true)
	var res: Dictionary = LedgerApi.economy_step(previous, snapshot, command)
	_assert_result_shape(label, res)
	_assert_eq("%s_previous_unchanged" % label, previous, prev_copy)
	_assert_eq("%s_snapshot_unchanged" % label, snapshot, snap_copy)
	_assert_eq("%s_command_unchanged" % label, command, cmd_copy)
	return res


func _wallet_of(state: Dictionary, rid: int) -> Dictionary:
	var wallets_v: Variant = state.get("wallets", {})
	if not (wallets_v is Dictionary):
		return {}
	var wallet_v: Variant = (wallets_v as Dictionary).get(str(rid), {})
	return wallet_v if wallet_v is Dictionary else {}


func _wallet_balance(state: Dictionary, rid: int) -> int:
	return int(_wallet_of(state, rid).get("balance", 0))


func _wallet_earned(state: Dictionary, rid: int) -> int:
	return int(_wallet_of(state, rid).get("earned", 0))


func _wallet_spent(state: Dictionary, rid: int) -> int:
	return int(_wallet_of(state, rid).get("spent", 0))


func _wallet_sum_field(state: Dictionary, rids: Array, field: String) -> int:
	var total := 0
	for rid_v in rids:
		total += int(_wallet_of(state, int(rid_v)).get(field, 0))
	return total


func _assert_firm(
	label: String,
	firm: Dictionary,
	balance: int,
	funded: int,
	paid: int,
	sales: int,
	worker: int,
	last_wage_day: int
) -> void:
	var fields_ok: bool = (
		firm.has("balance") and firm["balance"] is int
		and firm.has("funded") and firm["funded"] is int
		and firm.has("paid") and firm["paid"] is int
		and firm.has("sales") and firm["sales"] is int
		and firm.has("worker") and firm["worker"] is int
		and firm.has("last_wage_day") and firm["last_wage_day"] is int
	)
	_assert_true("%s_fields_int" % label, fields_ok, "firm=%s" % str(firm))
	_assert_eq("%s_balance" % label, int(firm.get("balance", -1)), balance)
	_assert_eq("%s_funded" % label, int(firm.get("funded", -1)), funded)
	_assert_eq("%s_paid" % label, int(firm.get("paid", -1)), paid)
	_assert_eq("%s_sales" % label, int(firm.get("sales", -1)), sales)
	_assert_eq("%s_worker" % label, int(firm.get("worker", -1)), worker)
	_assert_eq("%s_last_wage_day" % label, int(firm.get("last_wage_day", -1)), last_wage_day)


func _assert_wallet(label: String, state: Dictionary, rid: int, balance: int, earned: int, spent: int, reserve: int = -1) -> void:
	var wallet: Dictionary = _wallet_of(state, rid)
	if balance == 0 and earned == 0 and spent == 0 and reserve <= 0 and wallet.is_empty():
		_assert_eq("%s_absent_is_zero" % label, _wallet_balance(state, rid), 0)
		return
	var fields_ok: bool = (
		wallet.has("balance") and wallet["balance"] is int
		and wallet.has("earned") and wallet["earned"] is int
		and wallet.has("spent") and wallet["spent"] is int
		and (reserve < 0 or (wallet.has("reserve") and wallet["reserve"] is int))
	)
	_assert_true("%s_fields_int" % label, fields_ok, "wallet=%s" % str(wallet))
	_assert_eq("%s_balance" % label, int(wallet.get("balance", -1)), balance)
	_assert_eq("%s_earned" % label, int(wallet.get("earned", -1)), earned)
	_assert_eq("%s_spent" % label, int(wallet.get("spent", -1)), spent)
	if reserve >= 0:
		_assert_eq("%s_reserve" % label, int(wallet.get("reserve", -1)), reserve)


func _wallet_reserve(state: Dictionary, rid: int) -> int:
	return int(_wallet_of(state, rid).get("reserve", 0))


func _budget_checked(label: String, state: Dictionary, snapshot: Dictionary, rid: int) -> Dictionary:
	var state_copy: Dictionary = state.duplicate(true)
	var snap_copy: Dictionary = snapshot.duplicate(true)
	var budget_v: Variant = LedgerApi.household_budget(state, snapshot, rid)
	var budget: Dictionary = budget_v as Dictionary if budget_v is Dictionary else {}
	var shape_ok: bool = (
		budget.has("reserve") and budget["reserve"] is int
		and budget.has("house_reserve") and budget["house_reserve"] is int
		and budget.has("house_balance") and budget["house_balance"] is int
		and budget.has("available") and budget["available"] is int
	)
	_assert_true("%s_budget_shape" % label, shape_ok, "budget=%s" % str(budget))
	_assert_eq("%s_budget_state_unchanged" % label, state, state_copy)
	_assert_eq("%s_budget_snapshot_unchanged" % label, snapshot, snap_copy)
	return budget


func _state_balance_sum(state: Dictionary) -> int:
	var total := 0
	var firms_v: Variant = state.get("firms", {})
	if firms_v is Dictionary:
		for firm_v in (firms_v as Dictionary).values():
			if firm_v is Dictionary:
				total += int((firm_v as Dictionary).get("balance", 0))
	var wallets_v: Variant = state.get("wallets", {})
	if wallets_v is Dictionary:
		for wallet_v in (wallets_v as Dictionary).values():
			if wallet_v is Dictionary:
				total += int((wallet_v as Dictionary).get("balance", 0))
	return total


func _assert_conserved(label: String, gold_before: int, prev_state: Dictionary, result: Dictionary, gold_after: int) -> void:
	var before_total := gold_before + _state_balance_sum(prev_state)
	var after_total := gold_after + _state_balance_sum(result["state"] as Dictionary)
	_assert_eq("%s_total_money" % label, after_total, before_total)


func _run_all() -> void:
	if PillowfortStorage != null:
		await PillowfortStorage.clear()
	var packed: PackedScene = load("res://scenes/main.tscn")
	_run_pure_default_and_restore_tests()
	_run_pure_restore_checked_tests()
	_run_pure_open_validation_tests()
	_run_pure_farm_lifecycle_refill_tests()
	_run_pure_close_and_event_tests()
	_run_pure_manual_and_refund_tests()
	_run_pure_household_bakery_tests()
	_run_pure_reserve_tests()
	await _run_controller_open_query_tests(packed)
	await _run_controller_day_and_manual_tests(packed)
	await _run_controller_unopened_tests(packed)
	await _run_controller_family_bakery_tests(packed)
	await _run_controller_no_stock_and_refill_tests(packed)
	await _run_controller_demolish_and_damage_tests(packed)
	await _run_controller_save_reload_tests(packed)
	await _run_controller_legacy_tests(packed)
	await _run_controller_invalid_save_tests(packed)
	await _run_controller_bad_save_protection_tests(packed)
	await _run_controller_study_grant_independence_tests(packed)
	await _run_controller_reserve_tests(packed)
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	_stop_audio()
	if PillowfortStorage != null:
		await PillowfortStorage.clear()
	for _i in range(3):
		await get_tree().process_frame
	_stop_audio()
	if _failures.is_empty():
		print("ALL_TOWN_ECONOMY_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED count=%d" % _failures.size())
		get_tree().quit(1)


# ---------------------------------------------------------------------------
# Pure rule tests (LedgerApi only)
# ---------------------------------------------------------------------------

func _run_pure_default_and_restore_tests() -> void:
	var d0: Dictionary = LedgerApi.economy_default()
	_assert_economy_state_shape("PURE_default_shape", d0)
	_assert_eq("PURE_default_last_day0", int(d0.get("last_day", -1)), 0)
	_assert_eq("PURE_default_firms_empty", (d0.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("PURE_default_wallets_empty", (d0.get("wallets", {}) as Dictionary).size(), 0)
	_assert_eq("PURE_default_events_empty", (d0.get("events", []) as Array).size(), 0)
	var d0_copy: Dictionary = d0.duplicate(true)
	(d0["firms"] as Dictionary)["tampered"] = {"balance": 1}
	var d1: Dictionary = LedgerApi.economy_default()
	_assert_eq("PURE_default_fresh_each_call", d1, d0_copy)

	# economy_restore and economy_default return the state directly; only economy_step returns an envelope.
	var restore_empty_raw: Variant = LedgerApi.economy_restore(LedgerApi.economy_default(), 5)
	_assert_true("PURE_restore_returns_state_not_envelope", restore_empty_raw is Dictionary and not (restore_empty_raw as Dictionary).has("ok") and (restore_empty_raw as Dictionary).has("last_day"), str(restore_empty_raw))
	_assert_eq("PURE_restore_empty_default_day5_equals_default", restore_empty_raw, LedgerApi.economy_default())

	var empty_snap := _make_snapshot(5, 30, 4, [], [])
	var empty_day := _step_checked("PURE_empty_old_state_fast_forward_day", LedgerApi.economy_default(), empty_snap, {"kind": "day"})
	_assert_eq("PURE_empty_day_ok", bool(empty_day["ok"]), true)
	_assert_eq("PURE_empty_day_state_unchanged", empty_day["state"], LedgerApi.economy_default())
	_assert_eq("PURE_empty_day_gold_delta0", int(empty_day["gold_delta"]), 0)
	_assert_eq("PURE_empty_day_ration_delta0", int(empty_day["ration_delta"]), 0)
	_assert_true("PURE_empty_day_meals_empty", (empty_day["meals"] as Dictionary).is_empty())

	var raw_cases: Array = [null, "bad", 7, [], {}]
	for i in range(raw_cases.size()):
		var raw_v: Variant = raw_cases[i]
		var raw_copy: Variant = _deep_copy_variant(raw_v)
		var restore_v: Variant = LedgerApi.economy_restore(raw_v, 5)
		var rest: Dictionary = restore_v as Dictionary if restore_v is Dictionary else {}
		var lbl := "PURE_restore_invalid_%d" % i
		_assert_true("%s_returns_state_not_envelope" % lbl, rest.has("last_day") and rest.has("firms") and not rest.has("ok"), str(rest))
		_assert_economy_state_shape("%s_shape" % lbl, rest)
		_assert_eq("%s_last_day0" % lbl, int(rest.get("last_day", -1)), 0)
		_assert_eq("%s_firms_empty" % lbl, (rest.get("firms", {}) as Dictionary).size(), 0)
		_assert_eq("%s_wallets_empty" % lbl, (rest.get("wallets", {}) as Dictionary).size(), 0)
		_assert_eq("%s_events_empty" % lbl, (rest.get("events", []) as Array).size(), 0)
		_assert_eq("%s_raw_unchanged" % lbl, raw_v, raw_copy)

	var sites := [_make_site(FARM_KEY, "farm", 1)]
	var people := [_make_person(1, "h1", false)]
	var state: Dictionary = LedgerApi.economy_default()
	var snap1 := _make_snapshot(1, 30, 4, sites, people)
	var open_res := _step_checked("PURE_restore_setup_open", state, snap1, {"kind": "open", "key": FARM_KEY})
	state = open_res["state"] as Dictionary
	var snap2 := _make_snapshot(2, 20, 4, sites, people)
	var day2_res := _step_checked("PURE_restore_setup_day2", state, snap2, {"kind": "day"})
	state = day2_res["state"] as Dictionary
	_assert_firm("PURE_restore_setup_firm", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 8, 10, 2, 0, 1, 2)

	var raw_valid: Dictionary = JSON.parse_string(JSON.stringify(state)) as Dictionary
	var raw_valid_copy: Dictionary = raw_valid.duplicate(true)
	var restored_v: Variant = LedgerApi.economy_restore(raw_valid, 2)
	var restored1: Dictionary = restored_v as Dictionary if restored_v is Dictionary else {}
	_assert_true("PURE_restore_valid_returns_state_not_envelope", restored1.has("last_day") and not restored1.has("ok"), str(restored_v))
	_assert_economy_state_shape("PURE_restore_valid_shape", restored1)
	_assert_eq("PURE_restore_valid_equals_state", restored1, state)
	_assert_eq("PURE_restore_valid_raw_unchanged", raw_valid, raw_valid_copy)
	var restored2_v: Variant = LedgerApi.economy_restore(raw_valid, 2)
	var restored2: Dictionary = restored2_v as Dictionary if restored2_v is Dictionary else {}
	_assert_eq("PURE_restore_idempotent", restored2, restored1)
	_assert_eq("PURE_restore_detached_firms", (restored2.get("firms", {}) as Dictionary).size(), 1)
	_assert_eq("PURE_restore_detached_wallet", _wallet_balance(restored2, 1), 2)
	var restored_day5_v: Variant = LedgerApi.economy_restore(raw_valid, 5)
	var restored_day5: Dictionary = {}
	if restored_day5_v is Dictionary:
		restored_day5 = restored_day5_v as Dictionary
	_assert_true("PURE_restore_active_day5_keeps_firm", (restored_day5.get("firms", {}) as Dictionary).has(FARM_KEY), str(restored_day5_v))
	_assert_true("PURE_restore_active_day5_date_bounded", int(restored_day5.get("last_day", 99)) >= 0 and int(restored_day5.get("last_day", 99)) <= 5, "last_day=%s" % str(restored_day5.get("last_day", "?")))

	var bad_raw: Dictionary = raw_valid.duplicate(true)
	bad_raw["last_day"] = 99
	var bad_raw_copy: Dictionary = bad_raw.duplicate(true)
	var future_v: Variant = LedgerApi.economy_restore(bad_raw, 2)
	var future_state: Dictionary = future_v as Dictionary if future_v is Dictionary else {}
	_assert_true("PURE_restore_future_day_state_direct", future_state.has("last_day") and not future_state.has("ok"), str(future_v))
	_assert_economy_state_shape("PURE_restore_future_day_shape", future_state)
	_assert_true(
		"PURE_restore_future_day_rejected_or_clamped",
		int(future_state.get("last_day", 99)) >= 0 and int(future_state.get("last_day", 99)) <= 2,
		"last_day=%s" % str(future_state.get("last_day", "?"))
	)
	_assert_eq("PURE_restore_future_day_raw_unchanged", bad_raw, bad_raw_copy)

	var bad_records: Dictionary = {
		"last_day": 1,
		"next_id": -4,
		"firms": {
			FARM_KEY: {"balance": -5, "funded": 10, "paid": 0, "sales": 0, "worker": 1, "last_wage_day": 1},
			"warehouse@1,1": {"balance": 9, "funded": 10, "paid": 0, "sales": 0, "worker": 2, "last_wage_day": 1},
		},
		"wallets": {
			"0": {"balance": 1, "earned": 1, "spent": 0},
			"abc": {"balance": 0, "earned": 0, "spent": 0},
			"3": {"balance": -3, "earned": 0, "spent": 3},
		},
		"events": ["not-an-event", 5, null],
	}
	var bad_records_copy: Dictionary = bad_records.duplicate(true)
	var cleaned_v: Variant = LedgerApi.economy_restore(bad_records, 1)
	var cleaned: Dictionary = cleaned_v as Dictionary if cleaned_v is Dictionary else {}
	_assert_true("PURE_restore_bad_records_direct_state", cleaned.has("last_day") and cleaned.has("firms") and not cleaned.has("ok"), str(cleaned_v))
	_assert_economy_state_shape("PURE_restore_bad_records_shape", cleaned)
	var cleaned_firms: Dictionary = cleaned.get("firms", {}) as Dictionary
	_assert_true("PURE_restore_bad_negative_firm_dropped", not cleaned_firms.has(FARM_KEY) or int((cleaned_firms[FARM_KEY] as Dictionary).get("balance", -1)) >= 0)
	_assert_true("PURE_restore_bad_job_firm_dropped", not cleaned_firms.has("warehouse@1,1"))
	for firm_v in cleaned_firms.values():
		_assert_true("PURE_restore_bad_firm_nonnegative", int((firm_v as Dictionary).get("balance", -1)) >= 0, str(firm_v))
	var cleaned_wallets: Dictionary = cleaned.get("wallets", {}) as Dictionary
	_assert_true("PURE_restore_bad_wallet_zero_dropped", not cleaned_wallets.has("0"))
	_assert_true("PURE_restore_bad_wallet_text_dropped", not cleaned_wallets.has("abc"))
	_assert_true("PURE_restore_bad_wallet_negative_dropped", not cleaned_wallets.has("3") or int((cleaned_wallets["3"] as Dictionary).get("balance", -1)) >= 0)
	_assert_true("PURE_restore_bad_event_dropped", not (cleaned.get("events", []) as Array).has("not-an-event"))
	_assert_eq("PURE_restore_bad_records_raw_unchanged", bad_records, bad_records_copy)


func _assert_checked_envelope(label: String, raw_result: Variant) -> Dictionary:
	var result: Dictionary = {}
	if raw_result is Dictionary:
		result = raw_result as Dictionary
	var shape_ok: bool = (
		result.has("ok") and result["ok"] is bool
		and result.has("reason") and result["reason"] is String
		and result.has("state") and result["state"] is Dictionary
	)
	_assert_true("%s_shape" % label, shape_ok, "result=%s" % str(raw_result))
	return result


func _run_pure_restore_checked_tests() -> void:
	var default_raw: Dictionary = LedgerApi.economy_default()
	var default_copy: Dictionary = default_raw.duplicate(true)
	var checked_default: Dictionary = _assert_checked_envelope("PURE_checked_default", LedgerApi.economy_restore_checked(default_raw, 5))
	_assert_eq("PURE_checked_default_ok", bool(checked_default.get("ok", false)), true)
	_assert_eq("PURE_checked_default_reason_empty", str(checked_default.get("reason", "x")), "")
	_assert_eq("PURE_checked_default_state_equals_default", checked_default.get("state", {}), default_raw)
	_assert_eq("PURE_checked_default_raw_unchanged", default_raw, default_copy)

	var invalid_checked: Dictionary = _assert_checked_envelope("PURE_checked_invalid_type", LedgerApi.economy_restore_checked("bad", 5))
	_assert_eq("PURE_checked_invalid_type_ok_false", bool(invalid_checked.get("ok", true)), false)
	_assert_true("PURE_checked_invalid_type_reason", str(invalid_checked.get("reason", "")).length() > 0)
	_assert_economy_state_shape("PURE_checked_invalid_type_state_shape", invalid_checked.get("state", {}) as Dictionary)

	# Build a valid state with one firm and one wallet.
	var sites := [_make_site(FARM_KEY, "farm", 1)]
	var people := [_make_person(1, "h1", false)]
	var state: Dictionary = LedgerApi.economy_default()
	var snap1 := _make_snapshot(1, 30, 4, sites, people)
	var open_res := _step_checked("PURE_checked_setup_open", state, snap1, {"kind": "open", "key": FARM_KEY})
	state = open_res["state"] as Dictionary
	var snap2 := _make_snapshot(2, 20, 4, sites, people)
	var day2_res := _step_checked("PURE_checked_setup_day2", state, snap2, {"kind": "day"})
	state = day2_res["state"] as Dictionary
	var valid_raw: Dictionary = JSON.parse_string(JSON.stringify(state)) as Dictionary

	# Missing optional fields are legal: funded is derived as balance - sales + paid, reserve defaults 0.
	var legacy_raw: Dictionary = valid_raw.duplicate(true)
	var legacy_firm: Dictionary = (legacy_raw["firms"] as Dictionary)[FARM_KEY] as Dictionary
	legacy_firm.erase("funded")
	var legacy_wallet: Dictionary = (legacy_raw["wallets"] as Dictionary)["1"] as Dictionary
	legacy_wallet.erase("reserve")
	var legacy_copy: Dictionary = legacy_raw.duplicate(true)
	var legacy_checked: Dictionary = _assert_checked_envelope("PURE_checked_missing_optional", LedgerApi.economy_restore_checked(legacy_raw, 2))
	_assert_eq("PURE_checked_missing_optional_ok", bool(legacy_checked.get("ok", false)), true)
	_assert_eq("PURE_checked_missing_optional_reason_empty", str(legacy_checked.get("reason", "x")), "")
	var legacy_state: Dictionary = legacy_checked.get("state", {}) as Dictionary
	_assert_economy_state_shape("PURE_checked_missing_optional_state_shape", legacy_state)
	_assert_firm("PURE_checked_missing_optional_infers_funded", (legacy_state.get("firms", {}) as Dictionary).get(FARM_KEY, {}) as Dictionary, 8, 10, 2, 0, 1, 2)
	_assert_wallet("PURE_checked_missing_optional_defaults_reserve0", legacy_state, 1, 2, 2, 0, 0)
	var legacy_public_v: Variant = LedgerApi.economy_restore(legacy_raw, 2)
	var legacy_public: Dictionary = legacy_public_v as Dictionary if legacy_public_v is Dictionary else {}
	_assert_true("PURE_checked_public_restore_direct_state", legacy_public.has("last_day") and not legacy_public.has("ok"), str(legacy_public_v))
	_assert_eq("PURE_checked_public_restore_matches_state", legacy_public, legacy_state)
	_assert_eq("PURE_checked_missing_optional_raw_unchanged", legacy_raw, legacy_copy)

	# Mixed bad firm + valid firm and bad wallet + valid wallet: checked false keeps good records only.
	var mixed_raw: Dictionary = valid_raw.duplicate(true)
	var mixed_firms: Dictionary = mixed_raw["firms"] as Dictionary
	mixed_firms["bakery@6,2"] = {"balance": -5, "funded": 10, "paid": 0, "sales": 0, "worker": 2, "last_wage_day": 1}
	mixed_firms["warehouse@1,1"] = {"balance": 10, "funded": 10, "paid": 1, "sales": 0, "worker": 2, "last_wage_day": 1}
	mixed_firms["iron_mine@5,2"] = {"balance": 8, "funded": 10, "paid": 0, "sales": 0, "worker": 3, "last_wage_day": 2}
	mixed_firms["bad_type"] = "not-a-dict"
	var mixed_wallets: Dictionary = mixed_raw["wallets"] as Dictionary
	mixed_wallets["0"] = {"balance": 1, "earned": 1, "spent": 0, "reserve": 0}
	mixed_wallets["abc"] = {"balance": 0, "earned": 0, "spent": 0, "reserve": 0}
	mixed_wallets["3"] = {"balance": -4, "earned": 0, "spent": 4, "reserve": 0}
	mixed_wallets["2"] = {"balance": 5, "earned": 5, "spent": 0, "reserve": 2}
	mixed_raw["wallets"] = mixed_wallets
	mixed_raw["firms"] = mixed_firms
	var mixed_copy: Dictionary = mixed_raw.duplicate(true)
	var mixed_checked: Dictionary = _assert_checked_envelope("PURE_checked_mixed", LedgerApi.economy_restore_checked(mixed_raw, 2))
	_assert_eq("PURE_checked_mixed_ok_false", bool(mixed_checked.get("ok", true)), false)
	_assert_true("PURE_checked_mixed_reason", str(mixed_checked.get("reason", "")).length() > 0)
	var mixed_state: Dictionary = mixed_checked.get("state", {}) as Dictionary
	_assert_economy_state_shape("PURE_checked_mixed_state_shape", mixed_state)
	var mixed_state_firms: Dictionary = mixed_state.get("firms", {}) as Dictionary
	_assert_eq("PURE_checked_mixed_keeps_one_good_firm", mixed_state_firms.size(), 1, "firms=%s" % str(mixed_state_firms.keys()))
	_assert_true("PURE_checked_mixed_keeps_good_farm", mixed_state_firms.has(FARM_KEY))
	_assert_firm("PURE_checked_mixed_good_farm_intact", mixed_state_firms.get(FARM_KEY, {}) as Dictionary, 8, 10, 2, 0, 1, 2)
	_assert_true("PURE_checked_mixed_drops_bad_firms", not mixed_state_firms.has("bakery@6,2") and not mixed_state_firms.has("warehouse@1,1") and not mixed_state_firms.has("iron_mine@5,2") and not mixed_state_firms.has("bad_type"))
	var mixed_state_wallets: Dictionary = mixed_state.get("wallets", {}) as Dictionary
	_assert_eq("PURE_checked_mixed_keeps_wallets", mixed_state_wallets.size(), 2, "wallets=%s" % str(mixed_state_wallets.keys()))
	_assert_wallet("PURE_checked_mixed_good_wallet1_intact", mixed_state, 1, 2, 2, 0, 0)
	_assert_wallet("PURE_checked_mixed_good_wallet2_intact", mixed_state, 2, 5, 5, 0, 2)
	_assert_true("PURE_checked_mixed_drops_bad_wallets", not mixed_state_wallets.has("0") and not mixed_state_wallets.has("abc") and not mixed_state_wallets.has("3"))
	_assert_eq("PURE_checked_mixed_raw_unchanged", mixed_raw, mixed_copy)
	var mixed_public_v: Variant = LedgerApi.economy_restore(mixed_raw, 2)
	var mixed_public: Dictionary = mixed_public_v as Dictionary if mixed_public_v is Dictionary else {}
	_assert_true("PURE_checked_mixed_public_restore_direct_state", mixed_public.has("last_day") and not mixed_public.has("ok"), str(mixed_public_v))
	_assert_eq("PURE_checked_mixed_public_restore_retains_valid", mixed_public, mixed_state)

	# A bad wallet alone also flags false while keeping a valid wallet.
	var wallet_only_raw: Dictionary = valid_raw.duplicate(true)
	var only_wallets: Dictionary = wallet_only_raw["wallets"] as Dictionary
	only_wallets["3"] = {"balance": -2, "earned": 0, "spent": 2, "reserve": 0}
	only_wallets["2"] = {"balance": 3, "earned": 3, "spent": 0, "reserve": 4}
	var wallet_only_checked: Dictionary = _assert_checked_envelope("PURE_checked_bad_wallet_alone", LedgerApi.economy_restore_checked(wallet_only_raw, 2))
	_assert_eq("PURE_checked_bad_wallet_alone_ok_false", bool(wallet_only_checked.get("ok", true)), false)
	var wallet_only_state: Dictionary = wallet_only_checked.get("state", {}) as Dictionary
	_assert_eq("PURE_checked_bad_wallet_alone_keeps_valid_firm", (wallet_only_state.get("firms", {}) as Dictionary).size(), 1)
	_assert_wallet("PURE_checked_bad_wallet_alone_keeps_wallet1", wallet_only_state, 1, 2, 2, 0, 0)
	_assert_wallet("PURE_checked_bad_wallet_alone_keeps_wallet2", wallet_only_state, 2, 3, 3, 0, 4)


func _run_pure_open_validation_tests() -> void:
	var farm_sites := [_make_site(FARM_KEY, "farm", 1)]
	var people := [_make_person(1, "h1", false)]
	var state: Dictionary = LedgerApi.economy_default()
	var gold := 30
	var ration := 4
	var snap1 := _make_snapshot(1, gold, ration, farm_sites, people)
	var open_res := _step_checked("PURE_open_farm", state, snap1, {"kind": "open", "key": FARM_KEY})
	_assert_eq("PURE_open_farm_ok", bool(open_res["ok"]), true)
	_assert_eq("PURE_open_farm_gold_delta", int(open_res["gold_delta"]), -10)
	_assert_eq("PURE_open_farm_ration_delta", int(open_res["ration_delta"]), 0)
	_assert_true("PURE_open_farm_meals_empty", (open_res["meals"] as Dictionary).is_empty())
	var opened: Dictionary = open_res["state"] as Dictionary
	gold += int(open_res["gold_delta"])
	_assert_eq("PURE_open_farm_gold20", gold, 20)
	_assert_economy_state_shape("PURE_open_farm_state_shape", opened)
	_assert_firm("PURE_open_farm_firm", (opened["firms"] as Dictionary)[FARM_KEY] as Dictionary, 10, 10, 0, 0, 1, 1)
	_assert_eq("PURE_open_farm_no_wage_on_open_day_balance", _wallet_balance(opened, 1), 0)
	_assert_eq("PURE_open_farm_no_wage_on_open_day_earned", _wallet_earned(opened, 1), 0)
	_assert_eq("PURE_open_farm_event_has_day", str((opened["events"] as Array)[0]).contains("第1天"), true, str(opened["events"]))
	_assert_eq("PURE_open_farm_event_has_amount", str((opened["events"] as Array)[0]).contains("10金"), true, str(opened["events"]))
	_assert_conserved("PURE_open_farm_conserved", 30, state, open_res, gold)

	var dup_cmd := {"kind": "open", "key": FARM_KEY}
	var dup_snap := _make_snapshot(1, gold, ration, farm_sites, people)
	var dup_res := _step_checked("PURE_open_duplicate", opened, dup_snap, dup_cmd)
	_assert_fails_clean("PURE_open_duplicate", dup_res, opened)
	_assert_conserved("PURE_open_duplicate_conserved", gold, opened, dup_res, gold)
	var dup_res2: Dictionary = LedgerApi.economy_step(opened, dup_snap, dup_cmd)
	_assert_eq("PURE_open_duplicate_deterministic", dup_res2, dup_res)

	var poor_snap := _make_snapshot(1, 9, ration, farm_sites, people)
	var poor_res := _step_checked("PURE_open_insufficient_gold", state, poor_snap, {"kind": "open", "key": FARM_KEY})
	_assert_fails_clean("PURE_open_insufficient_gold", poor_res, state)

	var exact_snap := _make_snapshot(1, 10, ration, farm_sites, people)
	var exact_res := _step_checked("PURE_open_exact10", state, exact_snap, {"kind": "open", "key": FARM_KEY})
	_assert_eq("PURE_open_exact10_ok", bool(exact_res["ok"]), true)
	_assert_eq("PURE_open_exact10_gold_delta", int(exact_res["gold_delta"]), -10)
	_assert_conserved("PURE_open_exact10_conserved", 10, state, exact_res, 0)

	var unknown_res := _step_checked("PURE_open_unknown_site", state, snap1, {"kind": "open", "key": "farm@9,9"})
	_assert_fails_clean("PURE_open_unknown_site", unknown_res, state)

	var warehouse_sites := [_make_site("warehouse@1,1", "warehouse", 2)]
	var warehouse_people := [_make_person(2, "h2", false)]
	var warehouse_snap := _make_snapshot(1, gold, ration, warehouse_sites, warehouse_people)
	var warehouse_res := _step_checked("PURE_open_untracked_job", state, warehouse_snap, {"kind": "open", "key": "warehouse@1,1"})
	_assert_fails_clean("PURE_open_untracked_job", warehouse_res, state)

	var child_sites := [_make_site(BAKERY_KEY, "bakery", 3)]
	var child_people := [_make_person(3, "h1", true)]
	var child_snap := _make_snapshot(1, gold, ration, child_sites, child_people)
	var child_res := _step_checked("PURE_open_child_rejected", state, child_snap, {"kind": "open", "key": BAKERY_KEY})
	_assert_fails_clean("PURE_open_child_rejected", child_res, state)

	var no_worker_sites := [_make_site(FARM_KEY, "farm", 0)]
	var no_worker_snap := _make_snapshot(1, gold, ration, no_worker_sites, people)
	var no_worker_res := _step_checked("PURE_open_no_worker_rejected", state, no_worker_snap, {"kind": "open", "key": FARM_KEY})
	_assert_fails_clean("PURE_open_no_worker_rejected", no_worker_res, state)

	var ghost_sites := [_make_site(FARM_KEY, "farm", 99)]
	var ghost_snap := _make_snapshot(1, gold, ration, ghost_sites, people)
	var ghost_res := _step_checked("PURE_open_missing_person_rejected", state, ghost_snap, {"kind": "open", "key": FARM_KEY})
	_assert_fails_clean("PURE_open_missing_person_rejected", ghost_res, state)

	var outpost_sites := [_make_site(BAKERY_KEY, "bakery", 5)]
	var outpost_people := [_make_person(5, "", false)]
	var outpost_snap := _make_snapshot(1, gold, ration, outpost_sites, outpost_people)
	var outpost_open_res := _step_checked("PURE_open_outpost_rejected", state, outpost_snap, {"kind": "open", "key": BAKERY_KEY})
	_assert_fails_clean("PURE_open_outpost_rejected", outpost_open_res, state)

	var bad_kind_res := _step_checked("PURE_open_invalid_kind", state, snap1, {"kind": "bogus"})
	_assert_fails_clean("PURE_open_invalid_kind", bad_kind_res, state)
	var empty_cmd_res := _step_checked("PURE_open_missing_kind", state, snap1, {})
	_assert_fails_clean("PURE_open_missing_kind", empty_cmd_res, state)
	var bad_key_res := _step_checked("PURE_open_non_string_key", state, snap1, {"kind": "open", "key": 7})
	_assert_fails_clean("PURE_open_non_string_key", bad_key_res, state)

	var multi_sites := [_make_site(MINE_KEY, "iron_mine", 2), _make_site(BAKERY_KEY, "bakery", 4)]
	var multi_people := [_make_person(2, "h2", false), _make_person(4, "h4", false)]
	var multi_state: Dictionary = LedgerApi.economy_default()
	var multi_gold := 30
	var iron_snap := _make_snapshot(1, multi_gold, ration, multi_sites, multi_people)
	var iron_res := _step_checked("PURE_open_iron", multi_state, iron_snap, {"kind": "open", "key": MINE_KEY})
	_assert_eq("PURE_open_iron_ok", bool(iron_res["ok"]), true)
	multi_state = iron_res["state"] as Dictionary
	multi_gold += int(iron_res["gold_delta"])
	_assert_firm("PURE_open_iron_firm", (multi_state["firms"] as Dictionary)[MINE_KEY] as Dictionary, 10, 10, 0, 0, 2, 1)
	var bakery_snap := _make_snapshot(1, multi_gold, ration, multi_sites, multi_people)
	var bakery_res := _step_checked("PURE_open_bakery", multi_state, bakery_snap, {"kind": "open", "key": BAKERY_KEY})
	_assert_eq("PURE_open_bakery_ok", bool(bakery_res["ok"]), true)
	_assert_eq("PURE_open_bakery_gold_delta", int(bakery_res["gold_delta"]), -10)
	multi_state = bakery_res["state"] as Dictionary
	multi_gold += int(bakery_res["gold_delta"])
	_assert_eq("PURE_open_stable_keys", (multi_state["firms"] as Dictionary).has(MINE_KEY) and (multi_state["firms"] as Dictionary).has(BAKERY_KEY), true, str((multi_state["firms"] as Dictionary).keys()))
	_assert_conserved("PURE_open_multi_conserved", 30, LedgerApi.economy_default(), bakery_res, multi_gold)


func _run_pure_farm_lifecycle_refill_tests() -> void:
	var sites := [_make_site(FARM_KEY, "farm", 1)]
	var people := [_make_person(1, "h1", false)]
	var state: Dictionary = LedgerApi.economy_default()
	var gold := 30
	var ration := 4
	var snap1 := _make_snapshot(1, gold, ration, sites, people)
	var open_res := _step_checked("PURE_farm_open", state, snap1, {"kind": "open", "key": FARM_KEY})
	_assert_eq("PURE_farm_open_ok", bool(open_res["ok"]), true)
	state = open_res["state"] as Dictionary
	gold += int(open_res["gold_delta"])
	_assert_eq("PURE_farm_open_gold20", gold, 20)
	_assert_firm("PURE_farm_open_firm", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 10, 10, 0, 0, 1, 1)
	_assert_eq("PURE_farm_open_no_wage_earned", _wallet_earned(state, 1), 0)

	var same_day_res := _step_checked("PURE_farm_same_day_no_wage", state, snap1, {"kind": "day"})
	_assert_firm("PURE_farm_same_day_firm", (same_day_res["state"]["firms"] as Dictionary)[FARM_KEY] as Dictionary, 10, 10, 0, 0, 1, 1)
	_assert_eq("PURE_farm_same_day_wallet0", _wallet_balance(same_day_res["state"] as Dictionary, 1), 0)
	_assert_eq("PURE_farm_same_day_gold_delta", int(same_day_res["gold_delta"]), 0)
	_assert_eq("PURE_farm_same_day_ration_delta", int(same_day_res["ration_delta"]), 0)
	state = same_day_res["state"] as Dictionary
	_assert_conserved("PURE_farm_same_day_conserved", gold, open_res["state"] as Dictionary, same_day_res, gold)

	for day_num in range(2, 7):
		var snap := _make_snapshot(day_num, gold, ration, sites, people)
		var prev_state: Dictionary = state
		var day_res := _step_checked("PURE_farm_day%d" % day_num, prev_state, snap, {"kind": "day"})
		_assert_eq("PURE_farm_day%d_ok" % day_num, bool(day_res["ok"]), true)
		_assert_eq("PURE_farm_day%d_gold_delta0" % day_num, int(day_res["gold_delta"]), 0)
		_assert_eq("PURE_farm_day%d_ration_delta0" % day_num, int(day_res["ration_delta"]), 0)
		_assert_true("PURE_farm_day%d_meals_empty" % day_num, (day_res["meals"] as Dictionary).is_empty())
		state = day_res["state"] as Dictionary
		_assert_eq("PURE_farm_day%d_last_day" % day_num, int(state["last_day"]), day_num)
		var expected_wage_days: int = day_num - 1
		_assert_firm(
			"PURE_farm_day%d_firm" % day_num,
			(state["firms"] as Dictionary)[FARM_KEY] as Dictionary,
			10 - expected_wage_days * 2,
			10,
			expected_wage_days * 2,
			0,
			1,
			day_num
		)
		_assert_wallet("PURE_farm_day%d_wallet" % day_num, state, 1, expected_wage_days * 2, expected_wage_days * 2, 0)
		_assert_conserved("PURE_farm_day%d_conserved" % day_num, gold, prev_state, day_res, gold)
		if day_num == 5:
			var sufficient_snap := _make_snapshot(5, gold, ration, sites, people)
			var refill_sufficient := _step_checked("PURE_farm_refill_balance2_rejected", state, sufficient_snap, {"kind": "refill", "key": FARM_KEY})
			_assert_fails_clean("PURE_farm_refill_balance2_rejected", refill_sufficient, state)
	_assert_eq("PURE_farm_day6_balance0", int(((state["firms"] as Dictionary)[FARM_KEY] as Dictionary)["balance"]), 0)
	_assert_eq("PURE_farm_day6_wallet10", _wallet_balance(state, 1), 10)

	var day7_snap := _make_snapshot(7, gold, ration, sites, people)
	var prev_day7: Dictionary = state
	var day7_res := _step_checked("PURE_farm_day7_no_overdraft", prev_day7, day7_snap, {"kind": "day"})
	_assert_eq("PURE_farm_day7_ok", bool(day7_res["ok"]), true)
	_assert_eq("PURE_farm_day7_last_day", int((day7_res["state"] as Dictionary)["last_day"]), 7)
	_assert_eq("PURE_farm_day7_gold_delta0", int(day7_res["gold_delta"]), 0)
	_assert_eq("PURE_farm_day7_ration_delta0", int(day7_res["ration_delta"]), 0)
	_assert_true("PURE_farm_day7_meals_empty", (day7_res["meals"] as Dictionary).is_empty())
	state = day7_res["state"] as Dictionary
	_assert_firm("PURE_farm_day7_firm_no_overdraft", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 0, 10, 10, 0, 1, 6)
	_assert_wallet("PURE_farm_day7_wallet_unchanged", state, 1, 10, 10, 0)
	_assert_conserved("PURE_farm_day7_conserved", gold, prev_day7, day7_res, gold)

	var poor_refill_snap := _make_snapshot(7, 9, ration, sites, people)
	var poor_refill := _step_checked("PURE_farm_refill_insufficient_gold", state, poor_refill_snap, {"kind": "refill", "key": FARM_KEY})
	_assert_fails_clean("PURE_farm_refill_insufficient_gold", poor_refill, state)

	var refill_snap := _make_snapshot(7, gold, ration, sites, people)
	var refill_res := _step_checked("PURE_farm_refill_ok", state, refill_snap, {"kind": "refill", "key": FARM_KEY})
	_assert_eq("PURE_farm_refill_ok", bool(refill_res["ok"]), true)
	_assert_eq("PURE_farm_refill_gold_delta", int(refill_res["gold_delta"]), -10)
	_assert_eq("PURE_farm_refill_ration_delta", int(refill_res["ration_delta"]), 0)
	_assert_true("PURE_farm_refill_meals_empty", (refill_res["meals"] as Dictionary).is_empty())
	var prev_refill: Dictionary = state
	state = refill_res["state"] as Dictionary
	gold += int(refill_res["gold_delta"])
	_assert_eq("PURE_farm_refill_gold10", gold, 10)
	_assert_firm("PURE_farm_refill_firm", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 10, 20, 10, 0, 1, 6)
	_assert_wallet("PURE_farm_refill_wallet", state, 1, 10, 10, 0)
	_assert_conserved("PURE_farm_refill_conserved", 20, prev_refill, refill_res, gold)

	var refill_again_snap := _make_snapshot(7, gold, ration, sites, people)
	var refill_again := _step_checked("PURE_farm_refill_again_rejected", state, refill_again_snap, {"kind": "refill", "key": FARM_KEY})
	_assert_fails_clean("PURE_farm_refill_again_rejected", refill_again, state)
	_assert_eq("PURE_farm_refill_again_gold_unchanged", gold, 10)
	_assert_conserved("PURE_farm_refill_again_conserved", gold, state, refill_again, gold)

	var reopen_snap := _make_snapshot(7, gold, ration, sites, people)
	var reopen_res := _step_checked("PURE_farm_reopen_rejected", state, reopen_snap, {"kind": "open", "key": FARM_KEY})
	_assert_fails_clean("PURE_farm_reopen_rejected", reopen_res, state)
	_assert_conserved("PURE_farm_reopen_conserved", gold, state, reopen_res, gold)


func _run_pure_close_and_event_tests() -> void:
	var sites := [_make_site(FARM_KEY, "farm", 1)]
	var people := [_make_person(1, "h1", false)]
	var state: Dictionary = LedgerApi.economy_default()
	var gold := 30
	var ration := 4
	var snap1 := _make_snapshot(1, gold, ration, sites, people)
	var open_res := _step_checked("PURE_close_setup_open", state, snap1, {"kind": "open", "key": FARM_KEY})
	state = open_res["state"] as Dictionary
	gold += int(open_res["gold_delta"])
	var snap2 := _make_snapshot(2, gold, ration, sites, people)
	var close_res := _step_checked("PURE_close_farm", state, snap2, {"kind": "close", "key": FARM_KEY})
	_assert_eq("PURE_close_farm_ok", bool(close_res["ok"]), true)
	_assert_eq("PURE_close_farm_gold_delta", int(close_res["gold_delta"]), 10)
	_assert_eq("PURE_close_farm_ration_delta", int(close_res["ration_delta"]), 0)
	_assert_true("PURE_close_farm_meals_empty", (close_res["meals"] as Dictionary).is_empty())
	var closed: Dictionary = close_res["state"] as Dictionary
	_assert_eq("PURE_close_farm_firm_removed", (closed["firms"] as Dictionary).size(), 0)
	_assert_eq("PURE_close_farm_no_wage", _wallet_earned(closed, 1), 0)
	_assert_eq("PURE_close_farm_last_day_unchanged", int(closed["last_day"]), 0)
	_assert_conserved("PURE_close_farm_conserved", gold, state, close_res, gold + 10)
	var close_again := _step_checked("PURE_close_repeat_rejected", closed, snap2, {"kind": "close", "key": FARM_KEY})
	_assert_fails_clean("PURE_close_repeat_rejected", close_again, closed)
	_assert_eq("PURE_close_repeat_gold_unchanged", gold + 10, 30)
	var close_unknown := _step_checked("PURE_close_unknown_rejected", LedgerApi.economy_default(), snap2, {"kind": "close", "key": FARM_KEY})
	_assert_fails_clean("PURE_close_unknown_rejected", close_unknown, LedgerApi.economy_default())

	# Close after one settled day refunds the remaining reduced balance and keeps wallet separate.
	var partial_state: Dictionary = LedgerApi.economy_default()
	var partial_gold := 30
	var partial_open := _step_checked("PURE_close_partial_open", partial_state, snap1, {"kind": "open", "key": FARM_KEY})
	partial_state = partial_open["state"] as Dictionary
	partial_gold += int(partial_open["gold_delta"])
	var partial_day := _step_checked("PURE_close_partial_day2", partial_state, snap2, {"kind": "day"})
	partial_state = partial_day["state"] as Dictionary
	var partial_close := _step_checked("PURE_close_partial_close", partial_state, snap2, {"kind": "close", "key": FARM_KEY})
	_assert_eq("PURE_close_partial_ok", bool(partial_close["ok"]), true)
	_assert_eq("PURE_close_partial_gold_delta", int(partial_close["gold_delta"]), 8)
	_assert_eq("PURE_close_partial_ration_delta", int(partial_close["ration_delta"]), 0)
	_assert_true("PURE_close_partial_meals_empty", (partial_close["meals"] as Dictionary).is_empty())
	var partial_closed: Dictionary = partial_close["state"] as Dictionary
	_assert_eq("PURE_close_partial_firms_empty", (partial_closed["firms"] as Dictionary).size(), 0)
	_assert_wallet("PURE_close_partial_wallet_kept", partial_closed, 1, 2, 2, 0)
	_assert_conserved("PURE_close_partial_conserved", partial_gold, partial_state, partial_close, partial_gold + 8)

	# Events retain only the newest 20 dated amount strings.
	var event_state: Dictionary = LedgerApi.economy_default()
	var event_gold := 30
	var event_snap := _make_snapshot(1, event_gold, ration, sites, people)
	for i in range(12):
		var open_i: Dictionary = LedgerApi.economy_step(event_state, event_snap, {"kind": "open", "key": FARM_KEY})
		if not bool(open_i.get("ok", false)):
			_assert_eq("PURE_events_loop_open_%d" % i, bool(open_i.get("ok", false)), true)
			break
		event_state = open_i["state"] as Dictionary
		var close_i: Dictionary = LedgerApi.economy_step(event_state, event_snap, {"kind": "close", "key": FARM_KEY})
		if not bool(close_i.get("ok", false)):
			_assert_eq("PURE_events_loop_close_%d" % i, bool(close_i.get("ok", false)), true)
			break
		event_state = close_i["state"] as Dictionary
	_assert_eq("PURE_events_cap_20", (event_state.get("events", []) as Array).size(), 20)
	_assert_true("PURE_events_strings", _all_strings(event_state.get("events", [])))
	var all_dated := true
	var all_amounts := true
	for ev_v in (event_state.get("events", []) as Array):
		var ev_text: String = str(ev_v)
		if not ev_text.contains("第1天"):
			all_dated = false
		if not ev_text.contains("金") or not ev_text.contains("10"):
			all_amounts = false
	_assert_true("PURE_events_have_dates", all_dated)
	_assert_true("PURE_events_have_amounts", all_amounts)


func _run_pure_manual_and_refund_tests() -> void:
	var sites_manual := [_make_site(FARM_KEY, "farm", 1), _make_site(BAKERY_KEY, "bakery", 4)]
	var people_manual := [_make_person(1, "h1", false)]
	var state: Dictionary = LedgerApi.economy_default()
	var gold := 30
	var ration := 4
	var snap1 := _make_snapshot(1, gold, ration, sites_manual, people_manual)
	var open_res := _step_checked("PURE_manual_open", state, snap1, {"kind": "open", "key": FARM_KEY})
	state = open_res["state"] as Dictionary
	gold += int(open_res["gold_delta"])
	var moved_sites := [_make_site(FARM_KEY, "farm", 0), _make_site(BAKERY_KEY, "bakery", 1)]
	var snap2 := _make_snapshot(2, gold, ration, moved_sites, people_manual)
	var day2_res := _step_checked("PURE_manual_moved_day2", state, snap2, {"kind": "day"})
	_assert_eq("PURE_manual_moved_day2_ok", bool(day2_res["ok"]), true)
	_assert_firm("PURE_manual_moved_old_firm_no_wage", (day2_res["state"]["firms"] as Dictionary)[FARM_KEY] as Dictionary, 10, 10, 0, 0, 0, 1)
	_assert_eq("PURE_manual_moved_wallet0", _wallet_balance(day2_res["state"] as Dictionary, 1), 0)
	_assert_eq("PURE_manual_moved_gold_delta0", int(day2_res["gold_delta"]), 0)
	_assert_conserved("PURE_manual_moved_conserved", gold, state, day2_res, gold)
	state = day2_res["state"] as Dictionary
	var back_sites := [_make_site(FARM_KEY, "farm", 1), _make_site(BAKERY_KEY, "bakery", 0)]
	var snap3 := _make_snapshot(3, gold, ration, back_sites, people_manual)
	var day3_res := _step_checked("PURE_manual_back_day3", state, snap3, {"kind": "day"})
	_assert_firm("PURE_manual_back_firm_paid", (day3_res["state"]["firms"] as Dictionary)[FARM_KEY] as Dictionary, 8, 10, 2, 0, 1, 3)
	_assert_wallet("PURE_manual_back_wallet", day3_res["state"] as Dictionary, 1, 2, 2, 0)
	_assert_conserved("PURE_manual_back_conserved", gold, state, day3_res, gold)

	# Firm disappears: next daily settlement refunds the full firm balance once.
	var vanish_state: Dictionary = LedgerApi.economy_default()
	var vanish_gold := 30
	var vanish_open := _step_checked("PURE_vanish_open", vanish_state, snap1, {"kind": "open", "key": FARM_KEY})
	vanish_state = vanish_open["state"] as Dictionary
	vanish_gold += int(vanish_open["gold_delta"])
	var vanish_snap := _make_snapshot(2, vanish_gold, ration, [], people_manual)
	var vanish_day := _step_checked("PURE_vanish_day2", vanish_state, vanish_snap, {"kind": "day"})
	_assert_eq("PURE_vanish_day_ok", bool(vanish_day["ok"]), true)
	_assert_eq("PURE_vanish_gold_delta", int(vanish_day["gold_delta"]), 10)
	_assert_eq("PURE_vanish_firms_empty", (vanish_day["state"]["firms"] as Dictionary).size(), 0)
	_assert_eq("PURE_vanish_no_wage", _wallet_balance(vanish_day["state"] as Dictionary, 1), 0)
	_assert_eq("PURE_vanish_last_day2", int(vanish_day["state"]["last_day"]), 2)
	_assert_conserved("PURE_vanish_conserved", vanish_gold, vanish_state, vanish_day, vanish_gold + 10)

	# Resident dies: next daily settlement refunds the wallet balance once.
	var death_state: Dictionary = LedgerApi.economy_default()
	var death_gold := 30
	var death_sites_local := [_make_site(FARM_KEY, "farm", 1)]
	var death_snap1 := _make_snapshot(1, death_gold, ration, death_sites_local, people_manual)
	var death_open := _step_checked("PURE_death_open", death_state, death_snap1, {"kind": "open", "key": FARM_KEY})
	death_state = death_open["state"] as Dictionary
	death_gold += int(death_open["gold_delta"])
	var death_snap2 := _make_snapshot(2, death_gold, ration, death_sites_local, people_manual)
	var death_day2 := _step_checked("PURE_death_day2", death_state, death_snap2, {"kind": "day"})
	# open day2 wage to build a wallet balance; farm site still has resident 1.
	_assert_eq("PURE_death_day2_ok", bool(death_day2["ok"]), true)
	death_state = death_day2["state"] as Dictionary
	_assert_wallet("PURE_death_wallet_before", death_state, 1, 2, 2, 0)
	var dead_snap := _make_snapshot(3, death_gold, ration, [_make_site(FARM_KEY, "farm", 0)], [])
	var death_day3 := _step_checked("PURE_death_day3_refund", death_state, dead_snap, {"kind": "day"})
	_assert_eq("PURE_death_day3_ok", bool(death_day3["ok"]), true)
	_assert_eq("PURE_death_day3_gold_delta", int(death_day3["gold_delta"]), 2)
	_assert_eq("PURE_death_wallets_empty", (death_day3["state"]["wallets"] as Dictionary).size(), 0)
	_assert_eq("PURE_death_firm_balance_kept", int((death_day3["state"]["firms"] as Dictionary)[FARM_KEY]["balance"]), 8)
	_assert_firm("PURE_death_firm_no_extra_wage", (death_day3["state"]["firms"] as Dictionary)[FARM_KEY] as Dictionary, 8, 10, 2, 0, 0, 2)
	_assert_conserved("PURE_death_conserved", death_gold, death_state, death_day3, death_gold + 2)


func _run_pure_household_bakery_tests() -> void:
	var people := [
		_make_person(1, "h1", false),
		_make_person(2, "h1", false),
		_make_person(3, "h1", true),
		_make_person(4, "h2", false),
	]
	var sites := [
		_make_site(FARM_KEY, "farm", 1),
		_make_site(MINE_KEY, "iron_mine", 4),
		_make_site(BAKERY_KEY, "bakery", 2),
	]
	var state: Dictionary = LedgerApi.economy_default()
	var gold := 50
	var ration := 3
	var open_keys: Array = [FARM_KEY, MINE_KEY, BAKERY_KEY]
	for i in range(open_keys.size()):
		var key: String = str(open_keys[i])
		var snap_open := _make_snapshot(1, gold, ration, sites, people)
		var prev_open: Dictionary = state
		var open_res := _step_checked("PURE_bakery_three_open_%d" % i, prev_open, snap_open, {"kind": "open", "key": key})
		_assert_eq("PURE_bakery_three_open_%d_ok" % i, bool(open_res["ok"]), true)
		_assert_eq("PURE_bakery_three_open_%d_gold_delta" % i, int(open_res["gold_delta"]), -10)
		state = open_res["state"] as Dictionary
		_assert_conserved("PURE_bakery_three_open_%d_conserved" % i, gold, prev_open, open_res, gold - 10)
		gold += int(open_res["gold_delta"])
	_assert_eq("PURE_bakery_three_open_gold20", gold, 20)
	_assert_firm("PURE_bakery_three_farm_open", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 10, 10, 0, 0, 1, 1)
	_assert_firm("PURE_bakery_three_mine_open", (state["firms"] as Dictionary)[MINE_KEY] as Dictionary, 10, 10, 0, 0, 4, 1)
	_assert_firm("PURE_bakery_three_bakery_open", (state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 10, 10, 0, 0, 2, 1)

	var prev_day2: Dictionary = state
	var snap2 := _make_snapshot(2, gold, ration, sites, people)
	var day2 := _step_checked("PURE_bakery_three_day2", prev_day2, snap2, {"kind": "day"})
	_assert_eq("PURE_bakery_three_day2_ok", bool(day2["ok"]), true)
	_assert_eq("PURE_bakery_three_day2_gold_delta", int(day2["gold_delta"]), 2)
	_assert_eq("PURE_bakery_three_day2_ration_delta", int(day2["ration_delta"]), -2)
	var meals2: Dictionary = day2["meals"] as Dictionary
	_assert_eq("PURE_bakery_three_day2_meals_size", meals2.size(), 2)
	_assert_eq("PURE_bakery_three_day2_h2_once", int(meals2.get("4", 0)), 1)
	_assert_eq("PURE_bakery_three_day2_h1_once", int(meals2.get("1", 0)) + int(meals2.get("2", 0)) + int(meals2.get("3", 0)), 1)
	for meal_key in meals2.keys():
		_assert_eq("PURE_bakery_three_day2_meal_value_%s" % str(meal_key), int(meals2[meal_key]), 1)
	state = day2["state"] as Dictionary
	gold += int(day2["gold_delta"])
	ration += int(day2["ration_delta"])
	_assert_eq("PURE_bakery_three_day2_gold22", gold, 22)
	_assert_eq("PURE_bakery_three_day2_ration1", ration, 1)
	_assert_firm("PURE_bakery_three_day2_farm", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 8, 10, 2, 0, 1, 2)
	_assert_firm("PURE_bakery_three_day2_mine", (state["firms"] as Dictionary)[MINE_KEY] as Dictionary, 8, 10, 2, 0, 4, 2)
	_assert_firm("PURE_bakery_three_day2_bakery", (state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 10, 10, 2, 2, 2, 2)
	_assert_eq("PURE_bakery_three_day2_h1_balance2", _wallet_sum_field(state, [1, 2, 3], "balance"), 2)
	_assert_eq("PURE_bakery_three_day2_h1_spent2", _wallet_sum_field(state, [1, 2, 3], "spent"), 2)
	_assert_eq("PURE_bakery_three_day2_total_balance2", _wallet_sum_field(state, [1, 2, 3, 4], "balance"), 2)
	_assert_eq("PURE_bakery_three_day2_total_earned6", _wallet_sum_field(state, [1, 2, 3, 4], "earned"), 6)
	_assert_eq("PURE_bakery_three_day2_total_spent4", _wallet_sum_field(state, [1, 2, 3, 4], "spent"), 4)
	_assert_conserved("PURE_bakery_three_day2_conserved", gold - int(day2["gold_delta"]), prev_day2, day2, gold)

	var prev_day3: Dictionary = state
	var snap3 := _make_snapshot(3, gold, ration, sites, people)
	var day3 := _step_checked("PURE_bakery_three_day3_limited_stock", prev_day3, snap3, {"kind": "day"})
	_assert_eq("PURE_bakery_three_day3_ok", bool(day3["ok"]), true)
	_assert_eq("PURE_bakery_three_day3_gold_delta", int(day3["gold_delta"]), 1)
	_assert_eq("PURE_bakery_three_day3_ration_delta", int(day3["ration_delta"]), -1)
	_assert_eq("PURE_bakery_three_day3_meals_size", (day3["meals"] as Dictionary).size(), 1)
	_assert_eq("PURE_bakery_three_day3_meal_h1", int((day3["meals"] as Dictionary).get("1", 0)), 1)
	_assert_eq("PURE_bakery_three_day3_h2_no_buy", int((day3["meals"] as Dictionary).get("4", 0)), 0)
	state = day3["state"] as Dictionary
	gold += int(day3["gold_delta"])
	ration += int(day3["ration_delta"])
	_assert_eq("PURE_bakery_three_day3_gold23", gold, 23)
	_assert_eq("PURE_bakery_three_day3_ration0", ration, 0)
	_assert_firm("PURE_bakery_three_day3_farm", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 6, 10, 4, 0, 1, 3)
	_assert_firm("PURE_bakery_three_day3_mine", (state["firms"] as Dictionary)[MINE_KEY] as Dictionary, 6, 10, 4, 0, 4, 3)
	_assert_firm("PURE_bakery_three_day3_bakery", (state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 9, 10, 4, 3, 2, 3)
	_assert_eq("PURE_bakery_three_day3_total_balance6", _wallet_sum_field(state, [1, 2, 3, 4], "balance"), 6)
	_assert_wallet("PURE_bakery_three_day3_h2_wallet", state, 4, 2, 4, 2)
	_assert_conserved("PURE_bakery_three_day3_conserved", gold - int(day3["gold_delta"]), prev_day3, day3, gold)

	var prev_day4: Dictionary = state
	var snap4 := _make_snapshot(4, gold, ration, sites, people)
	var day4 := _step_checked("PURE_bakery_three_day4_no_stock", prev_day4, snap4, {"kind": "day"})
	_assert_eq("PURE_bakery_three_day4_ok", bool(day4["ok"]), true)
	_assert_eq("PURE_bakery_three_day4_gold_delta", int(day4["gold_delta"]), 0)
	_assert_eq("PURE_bakery_three_day4_ration_delta", int(day4["ration_delta"]), 0)
	_assert_true("PURE_bakery_three_day4_meals_empty", (day4["meals"] as Dictionary).is_empty())
	state = day4["state"] as Dictionary
	_assert_firm("PURE_bakery_three_day4_farm", (state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 4, 10, 6, 0, 1, 4)
	_assert_firm("PURE_bakery_three_day4_mine", (state["firms"] as Dictionary)[MINE_KEY] as Dictionary, 4, 10, 6, 0, 4, 4)
	_assert_firm("PURE_bakery_three_day4_bakery", (state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 7, 10, 6, 3, 2, 4)
	_assert_eq("PURE_bakery_three_day4_total_balance12", _wallet_sum_field(state, [1, 2, 3, 4], "balance"), 12)
	_assert_conserved("PURE_bakery_three_day4_conserved", gold, prev_day4, day4, gold)

	# Initial stock 4: day 2 leaves 2; day 3 sells 2 more so both households buy.
	var four_state: Dictionary = LedgerApi.economy_default()
	var four_gold := 50
	var four_ration := 4
	for i in range(open_keys.size()):
		var key_f: String = str(open_keys[i])
		var snap_four_open := _make_snapshot(1, four_gold, four_ration, sites, people)
		var prev_four_open: Dictionary = four_state
		var open_four := _step_checked("PURE_bakery_four_open_%d" % i, prev_four_open, snap_four_open, {"kind": "open", "key": key_f})
		_assert_eq("PURE_bakery_four_open_%d_ok" % i, bool(open_four["ok"]), true)
		_assert_eq("PURE_bakery_four_open_%d_gold_delta" % i, int(open_four["gold_delta"]), -10)
		four_state = open_four["state"] as Dictionary
		_assert_conserved("PURE_bakery_four_open_%d_conserved" % i, four_gold, prev_four_open, open_four, four_gold - 10)
		four_gold += int(open_four["gold_delta"])
	_assert_eq("PURE_bakery_four_open_gold20", four_gold, 20)
	var four_prev2: Dictionary = four_state
	var four_snap2 := _make_snapshot(2, four_gold, four_ration, sites, people)
	var four_day2 := _step_checked("PURE_bakery_four_day2", four_prev2, four_snap2, {"kind": "day"})
	_assert_eq("PURE_bakery_four_day2_ok", bool(four_day2["ok"]), true)
	_assert_eq("PURE_bakery_four_day2_gold_delta", int(four_day2["gold_delta"]), 2)
	_assert_eq("PURE_bakery_four_day2_ration_delta", int(four_day2["ration_delta"]), -2)
	var four_meals2: Dictionary = four_day2["meals"] as Dictionary
	_assert_eq("PURE_bakery_four_day2_meals_size", four_meals2.size(), 2)
	_assert_eq("PURE_bakery_four_day2_h2_once", int(four_meals2.get("4", 0)), 1)
	_assert_eq("PURE_bakery_four_day2_h1_once", int(four_meals2.get("1", 0)) + int(four_meals2.get("2", 0)) + int(four_meals2.get("3", 0)), 1)
	four_state = four_day2["state"] as Dictionary
	four_gold += int(four_day2["gold_delta"])
	four_ration += int(four_day2["ration_delta"])
	_assert_eq("PURE_bakery_four_day2_gold22", four_gold, 22)
	_assert_eq("PURE_bakery_four_day2_ration2", four_ration, 2)
	_assert_firm("PURE_bakery_four_day2_farm", (four_state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 8, 10, 2, 0, 1, 2)
	_assert_firm("PURE_bakery_four_day2_mine", (four_state["firms"] as Dictionary)[MINE_KEY] as Dictionary, 8, 10, 2, 0, 4, 2)
	_assert_firm("PURE_bakery_four_day2_bakery", (four_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 10, 10, 2, 2, 2, 2)
	_assert_eq("PURE_bakery_four_day2_total_balance2", _wallet_sum_field(four_state, [1, 2, 3, 4], "balance"), 2)
	_assert_conserved("PURE_bakery_four_day2_conserved", 20, four_prev2, four_day2, four_gold)

	var four_prev3: Dictionary = four_state
	var four_snap3 := _make_snapshot(3, four_gold, four_ration, sites, people)
	var four_day3 := _step_checked("PURE_bakery_four_day3", four_prev3, four_snap3, {"kind": "day"})
	_assert_eq("PURE_bakery_four_day3_ok", bool(four_day3["ok"]), true)
	_assert_eq("PURE_bakery_four_day3_gold_delta", int(four_day3["gold_delta"]), 2)
	_assert_eq("PURE_bakery_four_day3_ration_delta", int(four_day3["ration_delta"]), -2)
	var four_meals3: Dictionary = four_day3["meals"] as Dictionary
	_assert_eq("PURE_bakery_four_day3_meals_size", four_meals3.size(), 2)
	_assert_eq("PURE_bakery_four_day3_h1_ate", int(four_meals3.get("1", 0)), 1)
	_assert_eq("PURE_bakery_four_day3_h2_ate", int(four_meals3.get("4", 0)), 1)
	four_state = four_day3["state"] as Dictionary
	four_gold += int(four_day3["gold_delta"])
	four_ration += int(four_day3["ration_delta"])
	_assert_eq("PURE_bakery_four_day3_gold24", four_gold, 24)
	_assert_eq("PURE_bakery_four_day3_ration0", four_ration, 0)
	_assert_firm("PURE_bakery_four_day3_farm", (four_state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 6, 10, 4, 0, 1, 3)
	_assert_firm("PURE_bakery_four_day3_mine", (four_state["firms"] as Dictionary)[MINE_KEY] as Dictionary, 6, 10, 4, 0, 4, 3)
	_assert_firm("PURE_bakery_four_day3_bakery", (four_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 10, 10, 4, 4, 2, 3)
	_assert_wallet("PURE_bakery_four_day3_wallet1", four_state, 1, 0, 4, 4)
	_assert_wallet("PURE_bakery_four_day3_wallet2", four_state, 2, 4, 4, 0)
	_assert_wallet("PURE_bakery_four_day3_wallet4", four_state, 4, 0, 4, 4)
	_assert_eq("PURE_bakery_four_day3_total_balance4", _wallet_sum_field(four_state, [1, 2, 3, 4], "balance"), 4)
	_assert_eq("PURE_bakery_four_day3_total_spent8", _wallet_sum_field(four_state, [1, 2, 3, 4], "spent"), 8)
	_assert_conserved("PURE_bakery_four_day3_conserved", 22, four_prev3, four_day3, four_gold)

	# Outpost resident with empty house keeps wallet balance and buys no bread; local house still buys one.
	var out_sites_local := [_make_site(FARM_KEY, "farm", 1), _make_site(BAKERY_KEY, "bakery", 2)]
	var out_people_local := [_make_person(1, "h1", false), _make_person(2, "h2", false)]
	var out_state: Dictionary = LedgerApi.economy_default()
	var out_gold := 30
	var out_ration := 0
	for i in range(2):
		var key_o: String = FARM_KEY if i == 0 else BAKERY_KEY
		var out_open_snap := _make_snapshot(1, out_gold, out_ration, out_sites_local, out_people_local)
		var out_open := _step_checked("PURE_outpost_open_%d" % i, out_state, out_open_snap, {"kind": "open", "key": key_o})
		_assert_eq("PURE_outpost_open_%d_ok" % i, bool(out_open["ok"]), true)
		out_state = out_open["state"] as Dictionary
		out_gold += int(out_open["gold_delta"])
	_assert_eq("PURE_outpost_open_gold10", out_gold, 10)
	var out_prev2: Dictionary = out_state
	var out_snap2 := _make_snapshot(2, out_gold, 0, out_sites_local, out_people_local)
	var out_day2 := _step_checked("PURE_outpost_day2_no_bread_stock", out_prev2, out_snap2, {"kind": "day"})
	_assert_eq("PURE_outpost_day2_gold_delta", int(out_day2["gold_delta"]), 0)
	_assert_eq("PURE_outpost_day2_ration_delta", int(out_day2["ration_delta"]), 0)
	_assert_true("PURE_outpost_day2_meals_empty", (out_day2["meals"] as Dictionary).is_empty())
	out_state = out_day2["state"] as Dictionary
	out_gold += int(out_day2["gold_delta"])
	out_ration += int(out_day2["ration_delta"])
	_assert_wallet("PURE_outpost_day2_wallet1", out_state, 1, 2, 2, 0)
	_assert_wallet("PURE_outpost_day2_wallet2", out_state, 2, 2, 2, 0)
	_assert_firm("PURE_outpost_day2_farm", (out_state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 8, 10, 2, 0, 1, 2)
	_assert_firm("PURE_outpost_day2_bakery", (out_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 8, 10, 2, 0, 2, 2)
	_assert_conserved("PURE_outpost_day2_conserved", 10, out_prev2, out_day2, out_gold)
	var out_people_split := [_make_person(1, "h1", false), _make_person(2, "", false)]
	var out_sites_split := [_make_site(FARM_KEY, "farm", 1), _make_site(BAKERY_KEY, "bakery", 0)]
	var out_prev3: Dictionary = out_state
	var out_snap3 := _make_snapshot(3, out_gold, 5, out_sites_split, out_people_split)
	var out_day3 := _step_checked("PURE_outpost_day3", out_prev3, out_snap3, {"kind": "day"})
	_assert_eq("PURE_outpost_day3_gold_delta", int(out_day3["gold_delta"]), 1)
	_assert_eq("PURE_outpost_day3_ration_delta", int(out_day3["ration_delta"]), -1)
	_assert_eq("PURE_outpost_day3_meals_size", (out_day3["meals"] as Dictionary).size(), 1)
	_assert_eq("PURE_outpost_day3_local_ate", int((out_day3["meals"] as Dictionary).get("1", 0)), 1)
	out_state = out_day3["state"] as Dictionary
	out_gold += int(out_day3["gold_delta"])
	out_ration += int(out_day3["ration_delta"])
	_assert_wallet("PURE_outpost_day3_local_wallet", out_state, 1, 2, 4, 2)
	_assert_eq("PURE_outpost_day3_outpost_wallet_kept2", _wallet_balance(out_state, 2), 2)
	_assert_eq("PURE_outpost_day3_outpost_spent0", _wallet_spent(out_state, 2), 0)
	_assert_wallet("PURE_outpost_day3_outpost_wallet", out_state, 2, 2, 2, 0)
	_assert_firm("PURE_outpost_day3_farm", (out_state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 6, 10, 4, 0, 1, 3)
	_assert_firm("PURE_outpost_day3_bakery", (out_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 9, 10, 2, 1, 0, 2)
	_assert_conserved("PURE_outpost_day3_conserved", 10, out_prev3, out_day3, out_gold)

	# Household with no wallet cannot buy; only the funded household buys one loaf.
	var poor_state: Dictionary = LedgerApi.economy_default()
	var poor_gold := 30
	var poor_ration := 5
	var poor_sites := [_make_site(BAKERY_KEY, "bakery", 2)]
	var poor_people := [_make_person(2, "h2", false), _make_person(4, "h3", false)]
	var poor_snap1 := _make_snapshot(1, poor_gold, poor_ration, poor_sites, poor_people)
	var poor_open := _step_checked("PURE_bakery_poor_open", poor_state, poor_snap1, {"kind": "open", "key": BAKERY_KEY})
	_assert_eq("PURE_bakery_poor_open_ok", bool(poor_open["ok"]), true)
	poor_state = poor_open["state"] as Dictionary
	poor_gold += int(poor_open["gold_delta"])
	var poor_prev2: Dictionary = poor_state
	var poor_snap2 := _make_snapshot(2, poor_gold, poor_ration, poor_sites, poor_people)
	var poor_day2 := _step_checked("PURE_bakery_poor_day2", poor_prev2, poor_snap2, {"kind": "day"})
	_assert_eq("PURE_bakery_poor_day2_gold_delta", int(poor_day2["gold_delta"]), 1)
	_assert_eq("PURE_bakery_poor_day2_ration_delta", int(poor_day2["ration_delta"]), -1)
	_assert_eq("PURE_bakery_poor_day2_meals_size", (poor_day2["meals"] as Dictionary).size(), 1)
	_assert_eq("PURE_bakery_poor_day2_payer2", int((poor_day2["meals"] as Dictionary).get("2", 0)), 1)
	_assert_wallet("PURE_bakery_poor_day2_wallet2", poor_day2["state"] as Dictionary, 2, 0, 2, 2)
	_assert_eq("PURE_bakery_poor_day2_wallet4_not_negative", _wallet_balance(poor_day2["state"] as Dictionary, 4), 0)
	_assert_conserved("PURE_bakery_poor_day2_conserved", poor_gold, poor_prev2, poor_day2, poor_gold + 1)


func _run_pure_reserve_tests() -> void:
	var sites: Array = []
	var people := [
		_make_person(1, "h1", false),
		_make_person(3, "h1", true),
		_make_person(4, "", false),
		_make_person(5, "h5", false),
	]
	var state: Dictionary = LedgerApi.economy_default()
	var gold := 30
	var ration := 5
	var snap1 := _make_snapshot(1, gold, ration, sites, people)
	var b0: Dictionary = _budget_checked("PURE_reserve_budget_initial", state, snap1, 1)
	_assert_eq("PURE_reserve_budget_initial_reserve0", int(b0["reserve"]), 0)
	_assert_eq("PURE_reserve_budget_initial_house_reserve0", int(b0["house_reserve"]), 0)
	_assert_eq("PURE_reserve_budget_initial_house_balance0", int(b0["house_balance"]), 0)
	_assert_eq("PURE_reserve_budget_initial_available0", int(b0["available"]), 0)

	var reserve_res := _step_checked("PURE_reserve_no_job_adult_set2", state, snap1, {"kind": "reserve", "rid": 1, "amount": 2})
	_assert_eq("PURE_reserve_no_job_ok", bool(reserve_res["ok"]), true)
	_assert_eq("PURE_reserve_no_job_gold_delta0", int(reserve_res["gold_delta"]), 0)
	_assert_eq("PURE_reserve_no_job_ration_delta0", int(reserve_res["ration_delta"]), 0)
	_assert_true("PURE_reserve_no_job_meals_empty", (reserve_res["meals"] as Dictionary).is_empty())
	state = reserve_res["state"] as Dictionary
	_assert_wallet("PURE_reserve_no_job_wallet", state, 1, 0, 0, 0, 2)
	_assert_conserved("PURE_reserve_no_job_conserved", gold, LedgerApi.economy_default(), reserve_res, gold)
	var b1: Dictionary = _budget_checked("PURE_reserve_budget_after2", state, snap1, 1)
	_assert_eq("PURE_reserve_budget_after2_reserve2", int(b1["reserve"]), 2)
	_assert_eq("PURE_reserve_budget_after2_house_reserve2", int(b1["house_reserve"]), 2)
	_assert_eq("PURE_reserve_budget_after2_house_balance0", int(b1["house_balance"]), 0)
	_assert_eq("PURE_reserve_budget_after2_available0", int(b1["available"]), 0)

	var reserve4_res := _step_checked("PURE_reserve_adult_set4", state, snap1, {"kind": "reserve", "rid": 1, "amount": 4})
	_assert_eq("PURE_reserve_set4_ok", bool(reserve4_res["ok"]), true)
	state = reserve4_res["state"] as Dictionary
	_assert_wallet("PURE_reserve_set4_wallet", state, 1, 0, 0, 0, 4)
	var b4: Dictionary = _budget_checked("PURE_reserve_budget_after4", state, snap1, 1)
	_assert_eq("PURE_reserve_budget_after4_reserve4", int(b4["reserve"]), 4)
	_assert_eq("PURE_reserve_budget_after4_house_reserve4", int(b4["house_reserve"]), 4)
	_assert_eq("PURE_reserve_budget_after4_available0", int(b4["available"]), 0)

	var reserve0_res := _step_checked("PURE_reserve_adult_clear0", state, snap1, {"kind": "reserve", "rid": 1, "amount": 0})
	_assert_eq("PURE_reserve_clear0_ok", bool(reserve0_res["ok"]), true)
	state = reserve0_res["state"] as Dictionary
	_assert_wallet("PURE_reserve_clear0_wallet", state, 1, 0, 0, 0, 0)
	var b_clear: Dictionary = _budget_checked("PURE_reserve_budget_cleared", state, snap1, 1)
	_assert_eq("PURE_reserve_budget_cleared_reserve0", int(b_clear["reserve"]), 0)
	_assert_eq("PURE_reserve_budget_cleared_house_reserve0", int(b_clear["house_reserve"]), 0)

	var second_adult_res := _step_checked("PURE_reserve_second_jobless_adult", state, snap1, {"kind": "reserve", "rid": 5, "amount": 2})
	_assert_eq("PURE_reserve_second_adult_ok", bool(second_adult_res["ok"]), true)
	_assert_wallet("PURE_reserve_second_adult_wallet", second_adult_res["state"] as Dictionary, 5, 0, 0, 0, 2)
	state = second_adult_res["state"] as Dictionary

	var bad_amounts: Array = [1, 3, -2, 5, "2"]
	for i in range(bad_amounts.size()):
		var bad_cmd := {"kind": "reserve", "rid": 1, "amount": bad_amounts[i]}
		var bad_res := _step_checked("PURE_reserve_bad_amount_%d" % i, state, snap1, bad_cmd)
		_assert_fails_clean("PURE_reserve_bad_amount_%d" % i, bad_res, state)
	var child_res := _step_checked("PURE_reserve_child_rejected", state, snap1, {"kind": "reserve", "rid": 3, "amount": 2})
	_assert_fails_clean("PURE_reserve_child_rejected", child_res, state)
	var outpost_res := _step_checked("PURE_reserve_outpost_rejected", state, snap1, {"kind": "reserve", "rid": 4, "amount": 2})
	_assert_fails_clean("PURE_reserve_outpost_rejected", outpost_res, state)
	var missing_res := _step_checked("PURE_reserve_missing_rejected", state, snap1, {"kind": "reserve", "rid": 99, "amount": 2})
	_assert_fails_clean("PURE_reserve_missing_rejected", missing_res, state)
	_assert_eq("PURE_reserve_illegal_next_id_positive", int(state.get("next_id", 0)) > 0, true)
	_assert_eq("PURE_reserve_illegal_balance_sum0", _state_balance_sum(state), 0)
	_assert_eq("PURE_reserve_illegal_no_wallet_child", _wallet_of(state, 3).size(), 0)
	_assert_eq("PURE_reserve_illegal_no_wallet_outpost", _wallet_of(state, 4).size(), 0)

	# Reserve 4 blocks a 2-gold wallet from buying; removing reserve restores buying; reaching 6 unlocks buying.
	var spend_sites := [_make_site(FARM_KEY, "farm", 1), _make_site(BAKERY_KEY, "bakery", 2)]
	var spend_people := [_make_person(1, "h1", false), _make_person(2, "h2", false)]
	var spend_state: Dictionary = LedgerApi.economy_default()
	var spend_gold := 50
	var spend_ration := 5
	for i in range(2):
		var key_s: String = FARM_KEY if i == 0 else BAKERY_KEY
		var open_snap := _make_snapshot(1, spend_gold, spend_ration, spend_sites, spend_people)
		var open_r := _step_checked("PURE_reserve_spend_open_%d" % i, spend_state, open_snap, {"kind": "open", "key": key_s})
		_assert_eq("PURE_reserve_spend_open_%d_ok" % i, bool(open_r["ok"]), true)
		spend_state = open_r["state"] as Dictionary
		spend_gold += int(open_r["gold_delta"])
	_assert_eq("PURE_reserve_spend_gold30", spend_gold, 30)
	var set_r1 := _step_checked("PURE_reserve_spend_set_r1_4", spend_state, _make_snapshot(1, spend_gold, spend_ration, spend_sites, spend_people), {"kind": "reserve", "rid": 1, "amount": 4})
	_assert_eq("PURE_reserve_spend_set_r1_ok", bool(set_r1["ok"]), true)
	spend_state = set_r1["state"] as Dictionary
	var set_r2 := _step_checked("PURE_reserve_spend_set_r2_4", spend_state, _make_snapshot(1, spend_gold, spend_ration, spend_sites, spend_people), {"kind": "reserve", "rid": 2, "amount": 4})
	_assert_eq("PURE_reserve_spend_set_r2_ok", bool(set_r2["ok"]), true)
	spend_state = set_r2["state"] as Dictionary
	var snap_spend1 := _make_snapshot(1, spend_gold, spend_ration, spend_sites, spend_people)
	var bs1: Dictionary = _budget_checked("PURE_reserve_spend_budget_r1_day1", spend_state, snap_spend1, 1)
	_assert_eq("PURE_reserve_spend_budget_r1_day1_reserve4", int(bs1["reserve"]), 4)
	_assert_eq("PURE_reserve_spend_budget_r1_day1_house_reserve4", int(bs1["house_reserve"]), 4)

	var spend_prev2: Dictionary = spend_state
	var snap_spend2 := _make_snapshot(2, spend_gold, spend_ration, spend_sites, spend_people)
	var spend_day2 := _step_checked("PURE_reserve_spend_day2_blocked", spend_prev2, snap_spend2, {"kind": "day"})
	_assert_eq("PURE_reserve_spend_day2_ok", bool(spend_day2["ok"]), true)
	_assert_eq("PURE_reserve_spend_day2_gold_delta0", int(spend_day2["gold_delta"]), 0)
	_assert_eq("PURE_reserve_spend_day2_ration_delta0", int(spend_day2["ration_delta"]), 0)
	_assert_true("PURE_reserve_spend_day2_meals_empty", (spend_day2["meals"] as Dictionary).is_empty())
	spend_state = spend_day2["state"] as Dictionary
	_assert_wallet("PURE_reserve_spend_day2_wallet1_balance2", spend_state, 1, 2, 2, 0, 4)
	_assert_wallet("PURE_reserve_spend_day2_wallet2_balance2", spend_state, 2, 2, 2, 0, 4)
	_assert_firm("PURE_reserve_spend_day2_farm", (spend_state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 8, 10, 2, 0, 1, 2)
	_assert_firm("PURE_reserve_spend_day2_bakery", (spend_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 8, 10, 2, 0, 2, 2)
	_assert_conserved("PURE_reserve_spend_day2_conserved", spend_gold, spend_prev2, spend_day2, spend_gold)
	var bs2: Dictionary = _budget_checked("PURE_reserve_spend_budget_r1_day2", spend_state, snap_spend2, 1)
	_assert_eq("PURE_reserve_spend_budget_r1_day2_house_balance2", int(bs2["house_balance"]), 2)
	_assert_eq("PURE_reserve_spend_budget_r1_day2_house_reserve4", int(bs2["house_reserve"]), 4)
	_assert_eq("PURE_reserve_spend_budget_r1_day2_available0", int(bs2["available"]), 0)

	var clear_r1 := _step_checked("PURE_reserve_spend_clear_r1", spend_state, snap_spend2, {"kind": "reserve", "rid": 1, "amount": 0})
	_assert_eq("PURE_reserve_spend_clear_r1_ok", bool(clear_r1["ok"]), true)
	spend_state = clear_r1["state"] as Dictionary
	_assert_wallet("PURE_reserve_spend_clear_r1_wallet_kept", spend_state, 1, 2, 2, 0, 0)
	var bs_cleared: Dictionary = _budget_checked("PURE_reserve_spend_budget_r1_cleared", spend_state, snap_spend2, 1)
	_assert_eq("PURE_reserve_spend_budget_r1_cleared_reserve0", int(bs_cleared["reserve"]), 0)
	_assert_eq("PURE_reserve_spend_budget_r1_cleared_house_reserve0", int(bs_cleared["house_reserve"]), 0)
	_assert_eq("PURE_reserve_spend_budget_r1_cleared_available2", int(bs_cleared["available"]), 2)

	var spend_prev3: Dictionary = spend_state
	var snap_spend3 := _make_snapshot(3, spend_gold, spend_ration, spend_sites, spend_people)
	var spend_day3 := _step_checked("PURE_reserve_spend_day3_cleared_buys", spend_prev3, snap_spend3, {"kind": "day"})
	_assert_eq("PURE_reserve_spend_day3_ok", bool(spend_day3["ok"]), true)
	_assert_eq("PURE_reserve_spend_day3_gold_delta1", int(spend_day3["gold_delta"]), 1)
	_assert_eq("PURE_reserve_spend_day3_ration_delta_1", int(spend_day3["ration_delta"]), -1)
	_assert_eq("PURE_reserve_spend_day3_meals_size1", (spend_day3["meals"] as Dictionary).size(), 1)
	_assert_eq("PURE_reserve_spend_day3_meals_r1", int((spend_day3["meals"] as Dictionary).get("1", 0)), 1)
	spend_state = spend_day3["state"] as Dictionary
	spend_gold += int(spend_day3["gold_delta"])
	spend_ration += int(spend_day3["ration_delta"])
	_assert_wallet("PURE_reserve_spend_day3_wallet1", spend_state, 1, 2, 4, 2, 0)
	_assert_wallet("PURE_reserve_spend_day3_wallet2_blocked4", spend_state, 2, 4, 4, 0, 4)
	_assert_conserved("PURE_reserve_spend_day3_conserved", 30, spend_prev3, spend_day3, spend_gold)
	var bs3: Dictionary = _budget_checked("PURE_reserve_spend_budget_r2_day3", spend_state, snap_spend3, 2)
	_assert_eq("PURE_reserve_spend_budget_r2_day3_house_balance4", int(bs3["house_balance"]), 4)
	_assert_eq("PURE_reserve_spend_budget_r2_day3_house_reserve4", int(bs3["house_reserve"]), 4)
	_assert_eq("PURE_reserve_spend_budget_r2_day3_available0", int(bs3["available"]), 0)

	var spend_prev4: Dictionary = spend_state
	var snap_spend4 := _make_snapshot(4, spend_gold, spend_ration, spend_sites, spend_people)
	var spend_day4 := _step_checked("PURE_reserve_spend_day4_reaches6_buys", spend_prev4, snap_spend4, {"kind": "day"})
	_assert_eq("PURE_reserve_spend_day4_ok", bool(spend_day4["ok"]), true)
	_assert_eq("PURE_reserve_spend_day4_gold_delta2", int(spend_day4["gold_delta"]), 2)
	_assert_eq("PURE_reserve_spend_day4_ration_delta_2", int(spend_day4["ration_delta"]), -2)
	_assert_eq("PURE_reserve_spend_day4_meals_size2", (spend_day4["meals"] as Dictionary).size(), 2)
	_assert_eq("PURE_reserve_spend_day4_r2_ate", int((spend_day4["meals"] as Dictionary).get("2", 0)), 1)
	spend_state = spend_day4["state"] as Dictionary
	spend_gold += int(spend_day4["gold_delta"])
	spend_ration += int(spend_day4["ration_delta"])
	_assert_wallet("PURE_reserve_spend_day4_wallet1", spend_state, 1, 2, 6, 4, 0)
	_assert_wallet("PURE_reserve_spend_day4_wallet2", spend_state, 2, 4, 6, 2, 4)
	_assert_firm("PURE_reserve_spend_day4_farm", (spend_state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 4, 10, 6, 0, 1, 4)
	_assert_firm("PURE_reserve_spend_day4_bakery", (spend_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 7, 10, 6, 3, 2, 4)
	_assert_conserved("PURE_reserve_spend_day4_conserved", 31, spend_prev4, spend_day4, spend_gold)
	var bs4: Dictionary = _budget_checked("PURE_reserve_spend_budget_r2_day4", spend_state, snap_spend4, 2)
	_assert_eq("PURE_reserve_spend_budget_r2_day4_reserve4", int(bs4["reserve"]), 4)
	_assert_eq("PURE_reserve_spend_budget_r2_day4_house_balance4", int(bs4["house_balance"]), 4)
	_assert_eq("PURE_reserve_spend_budget_r2_day4_house_reserve4", int(bs4["house_reserve"]), 4)
	_assert_eq("PURE_reserve_spend_budget_r2_day4_available0", int(bs4["available"]), 0)

	# Same-household reserves and balances combine; one member can pay after household budget permits.
	var merge_sites := [_make_site(FARM_KEY, "farm", 1), _make_site(BAKERY_KEY, "bakery", 2)]
	var merge_people := [_make_person(1, "h1", false), _make_person(2, "h1", false)]
	var merge_state: Dictionary = LedgerApi.economy_default()
	var merge_gold := 40
	var merge_ration := 5
	for i in range(2):
		var key_m: String = FARM_KEY if i == 0 else BAKERY_KEY
		var open_m := _step_checked("PURE_reserve_merge_open_%d" % i, merge_state, _make_snapshot(1, merge_gold, merge_ration, merge_sites, merge_people), {"kind": "open", "key": key_m})
		_assert_eq("PURE_reserve_merge_open_%d_ok" % i, bool(open_m["ok"]), true)
		merge_state = open_m["state"] as Dictionary
		merge_gold += int(open_m["gold_delta"])
	var merge_r1 := _step_checked("PURE_reserve_merge_set_r1", merge_state, _make_snapshot(1, merge_gold, merge_ration, merge_sites, merge_people), {"kind": "reserve", "rid": 1, "amount": 2})
	merge_state = merge_r1["state"] as Dictionary
	var merge_r2 := _step_checked("PURE_reserve_merge_set_r2", merge_state, _make_snapshot(1, merge_gold, merge_ration, merge_sites, merge_people), {"kind": "reserve", "rid": 2, "amount": 2})
	merge_state = merge_r2["state"] as Dictionary
	var bm1: Dictionary = _budget_checked("PURE_reserve_merge_budget_day1", merge_state, _make_snapshot(1, merge_gold, merge_ration, merge_sites, merge_people), 1)
	_assert_eq("PURE_reserve_merge_day1_reserve2", int(bm1["reserve"]), 2)
	_assert_eq("PURE_reserve_merge_day1_house_reserve4", int(bm1["house_reserve"]), 4)
	var merge_prev2: Dictionary = merge_state
	var merge_snap2 := _make_snapshot(2, merge_gold, merge_ration, merge_sites, merge_people)
	var merge_day2 := _step_checked("PURE_reserve_merge_day2_blocked", merge_prev2, merge_snap2, {"kind": "day"})
	_assert_eq("PURE_reserve_merge_day2_ok", bool(merge_day2["ok"]), true)
	_assert_eq("PURE_reserve_merge_day2_gold_delta0", int(merge_day2["gold_delta"]), 0)
	_assert_eq("PURE_reserve_merge_day2_ration_delta0", int(merge_day2["ration_delta"]), 0)
	_assert_true("PURE_reserve_merge_day2_meals_empty", (merge_day2["meals"] as Dictionary).is_empty())
	merge_state = merge_day2["state"] as Dictionary
	_assert_wallet("PURE_reserve_merge_day2_wallet1", merge_state, 1, 2, 2, 0, 2)
	_assert_wallet("PURE_reserve_merge_day2_wallet2", merge_state, 2, 2, 2, 0, 2)
	var bm2: Dictionary = _budget_checked("PURE_reserve_merge_budget_day2", merge_state, merge_snap2, 1)
	_assert_eq("PURE_reserve_merge_day2_house_balance4", int(bm2["house_balance"]), 4)
	_assert_eq("PURE_reserve_merge_day2_house_reserve4", int(bm2["house_reserve"]), 4)
	_assert_eq("PURE_reserve_merge_day2_available0", int(bm2["available"]), 0)
	_assert_conserved("PURE_reserve_merge_day2_conserved", merge_gold, merge_prev2, merge_day2, merge_gold)

	var merge_prev3: Dictionary = merge_state
	var merge_snap3 := _make_snapshot(3, merge_gold, merge_ration, merge_sites, merge_people)
	var merge_day3 := _step_checked("PURE_reserve_merge_day3_buys_once", merge_prev3, merge_snap3, {"kind": "day"})
	_assert_eq("PURE_reserve_merge_day3_ok", bool(merge_day3["ok"]), true)
	_assert_eq("PURE_reserve_merge_day3_gold_delta1", int(merge_day3["gold_delta"]), 1)
	_assert_eq("PURE_reserve_merge_day3_ration_delta_1", int(merge_day3["ration_delta"]), -1)
	_assert_eq("PURE_reserve_merge_day3_meals_size1", (merge_day3["meals"] as Dictionary).size(), 1)
	merge_state = merge_day3["state"] as Dictionary
	merge_gold += int(merge_day3["gold_delta"])
	merge_ration += int(merge_day3["ration_delta"])
	_assert_wallet("PURE_reserve_merge_day3_wallet1", merge_state, 1, 2, 4, 2, 2)
	_assert_wallet("PURE_reserve_merge_day3_wallet2", merge_state, 2, 4, 4, 0, 2)
	_assert_firm("PURE_reserve_merge_day3_farm", (merge_state["firms"] as Dictionary)[FARM_KEY] as Dictionary, 6, 10, 4, 0, 1, 3)
	_assert_firm("PURE_reserve_merge_day3_bakery", (merge_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary, 7, 10, 4, 1, 2, 3)
	var bm3_a: Dictionary = _budget_checked("PURE_reserve_merge_budget_day3_r1", merge_state, merge_snap3, 1)
	var bm3_b: Dictionary = _budget_checked("PURE_reserve_merge_budget_day3_r2", merge_state, merge_snap3, 2)
	_assert_eq("PURE_reserve_merge_day3_r1_house_reserve4", int(bm3_a["house_reserve"]), 4)
	_assert_eq("PURE_reserve_merge_day3_r2_house_reserve4", int(bm3_b["house_reserve"]), 4)
	_assert_eq("PURE_reserve_merge_day3_r1_house_balance6", int(bm3_a["house_balance"]), 6)
	_assert_eq("PURE_reserve_merge_day3_r2_house_balance6", int(bm3_b["house_balance"]), 6)
	_assert_eq("PURE_reserve_merge_day3_r1_available2", int(bm3_a["available"]), 2)
	_assert_eq("PURE_reserve_merge_day3_r2_available2", int(bm3_b["available"]), 2)
	_assert_conserved("PURE_reserve_merge_day3_conserved", 20, merge_prev3, merge_day3, merge_gold)


# ---------------------------------------------------------------------------
# Controller helpers
# ---------------------------------------------------------------------------

func _make_ctrl(packed: PackedScene, save_dict: Dictionary = {}, headless_before_add: bool = false) -> Node:
	if save_dict.is_empty():
		GameData.pending_load_save = false
		GameData.cached_save_data = {}
	else:
		var parsed: Variant = JSON.parse_string(JSON.stringify(save_dict))
		GameData.cached_save_data = parsed as Dictionary if parsed is Dictionary else {}
		GameData.pending_load_save = true
	var ctrl: Node = packed.instantiate()
	if headless_before_add:
		ctrl.is_headless_sim = true
	add_child(ctrl)
	ctrl.time_scale = 0.0
	return ctrl


func _setup_economy_ctrl(packed: PackedScene, gold: int, ration: int, day: int) -> Node:
	var ctrl: Node = _make_ctrl(packed)
	ctrl.time_scale = 0.0
	ctrl.resources["gold"] = gold
	ctrl.resources["ration"] = ration
	ctrl.total_days_survived = day
	ctrl.day_in_season = day
	ctrl.event_state["last_day"] = day
	ctrl.economy_state = LedgerApi.economy_default()
	ctrl.life_state = {}
	ctrl.hud_layer.visible = false
	return ctrl


func _prepare_resident(v: Node2D, trait_id: String, talent_id: String) -> void:
	v.trait_id = trait_id
	v.talent_id = talent_id
	for key in v.job_xp.keys():
		v.job_xp[key] = 0
	v.energy = 100.0
	v.hunger = 100.0
	v.thirst = 100.0
	v.is_sick = false
	v.is_hiding = false
	v.is_dead = false
	v.hp = float(v.max_hp)
	v.state = v.State.IDLE
	v.birth_day = -1


func _roundtrip_save(ctrl: Node) -> Dictionary:
	var out_dict: Dictionary = ctrl._build_save_dict()
	var parsed: Variant = JSON.parse_string(JSON.stringify(out_dict))
	return parsed as Dictionary if parsed is Dictionary else {}


func _read_fixture_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var txt := f.get_as_text()
	f.close()
	return txt


func _advance_to_day(ctrl: Node, day: int) -> bool:
	ctrl.total_days_survived = day
	ctrl.day_in_season = day
	return bool(ctrl._on_new_day_settled())


func _ctrl_total_money(ctrl: Node) -> int:
	var total := int(ctrl.resources.get("gold", 0))
	var state_v: Variant = ctrl.get("economy_state")
	if state_v is Dictionary:
		total += _state_balance_sum(state_v as Dictionary)
	return total


func _assert_ctrl_state_shape(label: String, ctrl: Node) -> void:
	var state_v: Variant = ctrl.economy_state
	if not (state_v is Dictionary):
		_assert_true("%s_state_dict" % label, false, "type=%s" % str(typeof(state_v)))
		return
	_assert_economy_state_shape(label, state_v as Dictionary)


func _assert_view_shape(label: String, view: Dictionary) -> void:
	var keys: Array[String] = [
		"job_name", "firm_key", "opened", "can_open", "can_refill", "reason",
		"capital", "balance", "earned", "spent", "house_balance", "events",
		"open_cost", "wage", "price", "reserve", "house_reserve", "available", "can_set_reserve",
	]
	var has_all := true
	for key in keys:
		if not view.has(key):
			has_all = false
	var types_ok: bool = (
		view.get("job_name") is String and view.get("firm_key") is String and view.get("reason") is String
		and view.get("opened") is bool and view.get("can_open") is bool and view.get("can_refill") is bool
		and view.get("capital") is int and view.get("balance") is int and view.get("earned") is int
		and view.get("spent") is int and view.get("house_balance") is int
		and view.get("open_cost") is int and view.get("wage") is int and view.get("price") is int
		and view.get("reserve") is int and view.get("house_reserve") is int
		and view.get("available") is int and view.get("can_set_reserve") is bool
		and view.get("events") is Array and _all_strings(view.get("events"))
	)
	_assert_true("%s_shape" % label, has_all and types_ok, "keys=%s" % str(view.keys()))
	_assert_eq("%s_open_cost10" % label, int(view.get("open_cost", -1)), 10)
	_assert_eq("%s_wage2" % label, int(view.get("wage", -1)), 2)
	_assert_eq("%s_price2" % label, int(view.get("price", -1)), 2)


func _assert_ctrl_firm(label: String, ctrl: Node, key: String, balance: int, funded: int, paid: int, sales: int, worker: int, last_wage_day: int) -> void:
	var state_v: Variant = ctrl.economy_state
	var firms_v: Variant = state_v.get("firms", {}) if state_v is Dictionary else {}
	if not (firms_v is Dictionary) or not (firms_v as Dictionary).has(key):
		_assert_true("%s_exists" % label, false, "firms=%s" % str(firms_v))
		return
	var firm_v: Variant = (firms_v as Dictionary)[key]
	if not (firm_v is Dictionary):
		_assert_true("%s_dict" % label, false, "firm=%s" % str(firm_v))
		return
	_assert_firm(label, firm_v as Dictionary, balance, funded, paid, sales, worker, last_wage_day)


# ---------------------------------------------------------------------------
# Controller integration tests
# ---------------------------------------------------------------------------

func _run_controller_open_query_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_open_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_open_farm_spawned", farm_bid != -1, "bid=%d" % farm_bid)
	var assign_res: Dictionary = ctrl.assign_villager_to_building(1, farm_bid, true)
	_assert_eq("CTRL_open_assign_farm_ok", bool(assign_res.get("ok", false)), true)
	_assert_eq("CTRL_open_v1_job_farm", str(v1.job_type), "farm")

	_assert_ctrl_state_shape("CTRL_open_fresh", ctrl)
	_assert_eq("CTRL_open_fresh_last_day0", int(ctrl.economy_state.get("last_day", -1)), 0)
	var state_before: Dictionary = ctrl.economy_state.duplicate(true)
	var gold_before: int = int(ctrl.resources["gold"])
	var ration_before: int = int(ctrl.resources["ration"])
	var q0: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_open_query_fresh", q0)
	_assert_eq("CTRL_open_query_fresh_job", str(q0.get("job_name", "")), str(ProfessionRules.JOB_NAMES["farm"]))
	_assert_eq("CTRL_open_query_fresh_firm_key", str(q0.get("firm_key", "")), FARM_KEY)
	_assert_eq("CTRL_open_query_fresh_opened", bool(q0.get("opened", true)), false)
	_assert_eq("CTRL_open_query_fresh_can_open", bool(q0.get("can_open", false)), true)
	_assert_eq("CTRL_open_query_fresh_can_refill", bool(q0.get("can_refill", true)), false)
	_assert_eq("CTRL_open_query_fresh_capital", int(q0.get("capital", -1)), 0)
	_assert_eq("CTRL_open_query_fresh_balance", int(q0.get("balance", -1)), 0)
	_assert_eq("CTRL_open_query_fresh_earned", int(q0.get("earned", -1)), 0)
	_assert_eq("CTRL_open_query_fresh_spent", int(q0.get("spent", -1)), 0)
	_assert_eq("CTRL_open_query_fresh_house_balance", int(q0.get("house_balance", -1)), 0)
	_assert_eq("CTRL_open_query_fresh_events_empty", (q0.get("events", []) as Array).size(), 0)
	_assert_eq("CTRL_open_query_fresh_state_readonly", ctrl.economy_state, state_before)
	_assert_eq("CTRL_open_query_fresh_gold_readonly", int(ctrl.resources["gold"]), gold_before)
	_assert_eq("CTRL_open_query_fresh_ration_readonly", int(ctrl.resources["ration"]), ration_before)

	q0["balance"] = 999
	q0["opened"] = true
	(q0["events"] as Array).append("tampered")
	var q0b: Dictionary = ctrl.get_resident_economy(1)
	_assert_eq("CTRL_open_query_detached_balance", int(q0b.get("balance", -1)), 0)
	_assert_eq("CTRL_open_query_detached_opened", bool(q0b.get("opened", true)), false)
	_assert_eq("CTRL_open_query_detached_events", (q0b.get("events", []) as Array).size(), 0)
	_assert_eq("CTRL_open_query_tamper_state_unchanged", ctrl.economy_state, state_before)

	var open_res: Dictionary = ctrl.open_resident_business(1)
	_assert_true("CTRL_open_result_keys", open_res.has("ok") and open_res["ok"] is bool and open_res.has("reason") and open_res["reason"] is String, str(open_res))
	_assert_eq("CTRL_open_ok", bool(open_res.get("ok", false)), true)
	_assert_eq("CTRL_open_gold20", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_open_ration_unchanged", int(ctrl.resources["ration"]), 5)
	_assert_eq("CTRL_open_total_conserved", _ctrl_total_money(ctrl), 30)
	_assert_ctrl_state_shape("CTRL_open_state_shape", ctrl)
	_assert_ctrl_firm("CTRL_open_firm", ctrl, FARM_KEY, 10, 10, 0, 0, 1, 1)
	var q1: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_open_query_opened", q1)
	_assert_eq("CTRL_open_query_opened_job", str(q1.get("job_name", "")), str(ProfessionRules.JOB_NAMES["farm"]))
	_assert_eq("CTRL_open_query_opened_firm_key", str(q1.get("firm_key", "")), FARM_KEY)
	_assert_eq("CTRL_open_query_opened_true", bool(q1.get("opened", false)), true)
	_assert_eq("CTRL_open_query_opened_can_open_false", bool(q1.get("can_open", true)), false)
	_assert_eq("CTRL_open_query_opened_can_refill_false", bool(q1.get("can_refill", true)), false)
	_assert_eq("CTRL_open_query_opened_capital10", int(q1.get("capital", -1)), 10)
	_assert_eq("CTRL_open_query_opened_balance0", int(q1.get("balance", -1)), 0)
	_assert_eq("CTRL_open_query_opened_earned0", int(q1.get("earned", -1)), 0)
	_assert_eq("CTRL_open_query_opened_house_balance0", int(q1.get("house_balance", -1)), 0)
	_assert_eq("CTRL_open_query_opened_events_present", (q1.get("events", []) as Array).size() > 0, true)
	_assert_eq("CTRL_open_query_readonly_again", ctrl.economy_state, ctrl.economy_state.duplicate(true))

	var state_after_open: Dictionary = ctrl.economy_state.duplicate(true)
	var dup_res: Dictionary = ctrl.open_resident_business(1)
	_assert_eq("CTRL_open_duplicate_rejected", bool(dup_res.get("ok", true)), false)
	_assert_true("CTRL_open_duplicate_reason", str(dup_res.get("reason", "")).length() > 0)
	_assert_eq("CTRL_open_duplicate_state_unchanged", ctrl.economy_state, state_after_open)
	_assert_eq("CTRL_open_duplicate_gold_unchanged", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_open_duplicate_total_conserved", _ctrl_total_money(ctrl), 30)

	var child: Node2D = ctrl._spawn_villager("TestChild", ctrl.get_town_center_pos(), "industrious", 0, 0, "green_thumb", {}, int(ctrl.total_days_survived))
	_assert_eq("CTRL_open_child_is_child", child.is_child(), true)
	var child_rid: int = int(child.resident_id)
	var child_view: Dictionary = ctrl.get_resident_economy(child_rid)
	_assert_view_shape("CTRL_open_child_view", child_view)
	_assert_eq("CTRL_open_child_opened_false", bool(child_view.get("opened", true)), false)
	_assert_eq("CTRL_open_child_can_open_false", bool(child_view.get("can_open", true)), false)
	_assert_eq("CTRL_open_child_can_refill_false", bool(child_view.get("can_refill", true)), false)
	_assert_true("CTRL_open_child_reason", str(child_view.get("reason", "")).length() > 0)
	var child_open: Dictionary = ctrl.open_resident_business(child_rid)
	_assert_eq("CTRL_open_child_business_rejected", bool(child_open.get("ok", true)), false)
	_assert_true("CTRL_open_child_business_reason", str(child_open.get("reason", "")).length() > 0)
	var child_refill: Dictionary = ctrl.refill_resident_business(child_rid)
	_assert_eq("CTRL_open_child_refill_rejected", bool(child_refill.get("ok", true)), false)
	_assert_eq("CTRL_open_child_no_state_change", ctrl.economy_state, state_after_open)
	_assert_eq("CTRL_open_child_no_gold_change", int(ctrl.resources["gold"]), 20)

	var missing_view: Dictionary = ctrl.get_resident_economy(99999)
	_assert_view_shape("CTRL_open_missing_view", missing_view)
	_assert_eq("CTRL_open_missing_can_open_false", bool(missing_view.get("can_open", true)), false)
	_assert_eq("CTRL_open_missing_can_refill_false", bool(missing_view.get("can_refill", true)), false)
	_assert_true("CTRL_open_missing_reason", str(missing_view.get("reason", "")).length() > 0)
	var missing_open: Dictionary = ctrl.open_resident_business(99999)
	_assert_eq("CTRL_open_missing_business_rejected", bool(missing_open.get("ok", true)), false)
	_assert_true("CTRL_open_missing_business_reason", str(missing_open.get("reason", "")).length() > 0)
	var missing_refill: Dictionary = ctrl.refill_resident_business(99999)
	_assert_eq("CTRL_open_missing_refill_rejected", bool(missing_refill.get("ok", true)), false)
	_assert_eq("CTRL_open_missing_no_state_change", ctrl.economy_state, state_after_open)
	_assert_eq("CTRL_open_missing_no_gold_change", int(ctrl.resources["gold"]), 20)
	ctrl.queue_free()
	await get_tree().process_frame

	# Insufficient treasury and exact 10 gold opening use the existing bakery job entry.
	var ctrl2: Node = _setup_economy_ctrl(packed, 9, 3, 1)
	var v2: Node2D = ctrl2.get_villager_by_resident_id(2)
	_assert_true("CTRL_open_low_setup_v2", v2 != null)
	if v2 == null:
		ctrl2.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v2, "sweet_tooth", "artisan")
	var bakery_bid: int = ctrl2._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_open_low_bakery_spawned", bakery_bid != -1)
	_assert_eq("CTRL_open_low_assign_ok", bool(ctrl2.assign_villager_to_building(2, bakery_bid, true).get("ok", false)), true)
	var low_view: Dictionary = ctrl2.get_resident_economy(2)
	_assert_view_shape("CTRL_open_low_view", low_view)
	_assert_eq("CTRL_open_low_job", str(low_view.get("job_name", "")), str(GameData.BUILDINGS["bakery"]["name"]))
	_assert_eq("CTRL_open_low_firm_key", str(low_view.get("firm_key", "")), BAKERY_KEY)
	_assert_eq("CTRL_open_low_can_open_false", bool(low_view.get("can_open", true)), false)
	_assert_true("CTRL_open_low_reason", str(low_view.get("reason", "")).length() > 0)
	var low_state: Dictionary = ctrl2.economy_state.duplicate(true)
	var low_open: Dictionary = ctrl2.open_resident_business(2)
	_assert_eq("CTRL_open_low_rejected", bool(low_open.get("ok", true)), false)
	_assert_true("CTRL_open_low_open_reason", str(low_open.get("reason", "")).length() > 0)
	_assert_eq("CTRL_open_low_gold_kept9", int(ctrl2.resources["gold"]), 9)
	_assert_eq("CTRL_open_low_state_unchanged", ctrl2.economy_state, low_state)
	ctrl2.resources["gold"] = 10
	_assert_eq("CTRL_open_exact_query_can_open", bool(ctrl2.get_resident_economy(2).get("can_open", false)), true)
	var exact_open: Dictionary = ctrl2.open_resident_business(2)
	_assert_eq("CTRL_open_exact_ok", bool(exact_open.get("ok", false)), true)
	_assert_eq("CTRL_open_exact_gold0", int(ctrl2.resources["gold"]), 0)
	_assert_ctrl_firm("CTRL_open_exact_bakery_firm", ctrl2, BAKERY_KEY, 10, 10, 0, 0, 2, 1)
	_assert_eq("CTRL_open_exact_total_conserved", _ctrl_total_money(ctrl2), 10)
	_assert_eq("CTRL_open_exact_duplicate_rejected", bool(ctrl2.open_resident_business(2).get("ok", true)), false)
	_assert_eq("CTRL_open_exact_duplicate_gold0", int(ctrl2.resources["gold"]), 0)
	ctrl2.queue_free()
	await get_tree().process_frame


func _run_controller_day_and_manual_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_day_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_day_farm_spawned", farm_bid != -1)
	_assert_eq("CTRL_day_assign_ok", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_day_open_ok", bool(ctrl.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_day_open_gold20", int(ctrl.resources["gold"]), 20)

	var changed_day2: bool = _advance_to_day(ctrl, 2)
	_assert_eq("CTRL_day2_changed", changed_day2, true)
	_assert_true("CTRL_day2_order_has_resident_life", ctrl.last_day_settlement_order.has("resident_life"), str(ctrl.last_day_settlement_order))
	_assert_true("CTRL_day2_order_has_town_economy", ctrl.last_day_settlement_order.has("town_economy"), str(ctrl.last_day_settlement_order))
	var idx_life: int = ctrl.last_day_settlement_order.find("resident_life")
	var idx_econ: int = ctrl.last_day_settlement_order.find("town_economy")
	_assert_true("CTRL_day2_economy_after_life", idx_life >= 0 and idx_econ > idx_life, "life=%d economy=%d" % [idx_life, idx_econ])
	_assert_ctrl_firm("CTRL_day2_farm_firm", ctrl, FARM_KEY, 8, 10, 2, 0, 1, 2)
	var state2: Dictionary = ctrl.economy_state
	_assert_wallet("CTRL_day2_wallet", state2, 1, 2, 2, 0)
	_assert_eq("CTRL_day2_last_day2", int(state2.get("last_day", -1)), 2)
	_assert_eq("CTRL_day2_gold20", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_day2_ration5", int(ctrl.resources["ration"]), 5)
	_assert_eq("CTRL_day2_total_conserved", _ctrl_total_money(ctrl), 30)
	var q2: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_day2_query", q2)
	_assert_eq("CTRL_day2_query_opened", bool(q2.get("opened", false)), true)
	_assert_eq("CTRL_day2_query_capital8", int(q2.get("capital", -1)), 8)
	_assert_eq("CTRL_day2_query_balance2", int(q2.get("balance", -1)), 2)
	_assert_eq("CTRL_day2_query_earned2", int(q2.get("earned", -1)), 2)
	_assert_eq("CTRL_day2_query_spent0", int(q2.get("spent", -1)), 0)
	_assert_eq("CTRL_day2_query_house_balance2", int(q2.get("house_balance", -1)), 2)
	_assert_eq("CTRL_day2_query_can_refill_false", bool(q2.get("can_refill", true)), false)

	var state2_copy: Dictionary = ctrl.economy_state.duplicate(true)
	var changed_day2_repeat: bool = _advance_to_day(ctrl, 2)
	_assert_eq("CTRL_day2_repeat_changed_false", changed_day2_repeat, false)
	_assert_eq("CTRL_day2_repeat_state_unchanged", ctrl.economy_state, state2_copy)
	_assert_eq("CTRL_day2_repeat_gold_unchanged", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_day2_repeat_ration_unchanged", int(ctrl.resources["ration"]), 5)

	_assert_eq("CTRL_day3_changed", _advance_to_day(ctrl, 3), true)
	_assert_ctrl_firm("CTRL_day3_farm_firm", ctrl, FARM_KEY, 6, 10, 4, 0, 1, 3)
	_assert_wallet("CTRL_day3_wallet", ctrl.economy_state, 1, 4, 4, 0)
	_assert_eq("CTRL_day3_gold20", int(ctrl.resources["gold"]), 20)
	_assert_eq("CTRL_day3_total_conserved", _ctrl_total_money(ctrl), 30)
	var q3: Dictionary = ctrl.get_resident_economy(1)
	_assert_eq("CTRL_day3_query_capital6", int(q3.get("capital", -1)), 6)
	_assert_eq("CTRL_day3_query_balance4", int(q3.get("balance", -1)), 4)
	_assert_eq("CTRL_day3_query_house_balance4", int(q3.get("house_balance", -1)), 4)
	ctrl.queue_free()
	await get_tree().process_frame

	# Manual reassignment moves the firm view to the new job and stops the old site's wage.
	var ctrl_m: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var vm: Node2D = ctrl_m.get_villager_by_resident_id(1)
	_assert_true("CTRL_manual_setup_v1", vm != null)
	if vm == null:
		ctrl_m.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(vm, "industrious", "green_thumb")
	# Explicitly leave no other adult who could auto-fill the farm slot after the reassignment.
	for old_v in ctrl_m.villagers.duplicate():
		if int(old_v.resident_id) != 1:
			ctrl_m.villagers.erase(old_v)
			old_v.queue_free()
	var farm_bid_m: int = ctrl_m._spawn_building("farm", Vector2i(4, 2), true)
	var bakery_bid_m: int = ctrl_m._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_manual_buildings_spawned", farm_bid_m != -1 and bakery_bid_m != -1)
	_assert_eq("CTRL_manual_assign_farm", bool(ctrl_m.assign_villager_to_building(1, farm_bid_m, true).get("ok", false)), true)
	_assert_eq("CTRL_manual_open_farm", bool(ctrl_m.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_manual_gold20", int(ctrl_m.resources["gold"]), 20)
	var move_res: Dictionary = ctrl_m.assign_villager_to_building(1, bakery_bid_m, true)
	_assert_eq("CTRL_manual_move_bakery_ok", bool(move_res.get("ok", false)), true)
	_assert_eq("CTRL_manual_v1_job_bakery", str(vm.job_type), "bakery")
	var q_moved: Dictionary = ctrl_m.get_resident_economy(1)
	_assert_view_shape("CTRL_manual_moved_query", q_moved)
	_assert_eq("CTRL_manual_moved_job_name", str(q_moved.get("job_name", "")), str(GameData.BUILDINGS["bakery"]["name"]))
	_assert_eq("CTRL_manual_moved_firm_key", str(q_moved.get("firm_key", "")), BAKERY_KEY)
	_assert_eq("CTRL_manual_moved_opened_false", bool(q_moved.get("opened", true)), false)
	_assert_eq("CTRL_manual_moved_can_open_true", bool(q_moved.get("can_open", false)), true)
	_assert_eq("CTRL_manual_moved_capital0", int(q_moved.get("capital", -1)), 0)
	_assert_eq("CTRL_manual_moved_balance0", int(q_moved.get("balance", -1)), 0)
	_assert_true("CTRL_manual_old_firm_retained", (ctrl_m.economy_state.get("firms", {}) as Dictionary).has(FARM_KEY))
	_assert_eq("CTRL_manual_moved_day2_changed", _advance_to_day(ctrl_m, 2), true)
	var old_firm: Dictionary = (ctrl_m.economy_state.get("firms", {}) as Dictionary).get(FARM_KEY, {}) as Dictionary
	_assert_eq("CTRL_manual_moved_day2_old_balance10", int(old_firm.get("balance", -1)), 10)
	_assert_eq("CTRL_manual_moved_day2_old_paid0", int(old_firm.get("paid", -1)), 0)
	_assert_eq("CTRL_manual_moved_day2_wallet0", _wallet_balance(ctrl_m.economy_state, 1), 0)
	_assert_eq("CTRL_manual_moved_day2_gold20", int(ctrl_m.resources["gold"]), 20)
	_assert_eq("CTRL_manual_moved_day2_total_conserved", _ctrl_total_money(ctrl_m), 30)
	var move_back: Dictionary = ctrl_m.assign_villager_to_building(1, farm_bid_m, true)
	_assert_eq("CTRL_manual_move_back_ok", bool(move_back.get("ok", false)), true)
	_assert_eq("CTRL_manual_v1_job_farm", str(vm.job_type), "farm")
	var q_back: Dictionary = ctrl_m.get_resident_economy(1)
	_assert_eq("CTRL_manual_back_job", str(q_back.get("job_name", "")), str(ProfessionRules.JOB_NAMES["farm"]))
	_assert_eq("CTRL_manual_back_firm_key", str(q_back.get("firm_key", "")), FARM_KEY)
	_assert_eq("CTRL_manual_back_opened_true", bool(q_back.get("opened", false)), true)
	_assert_eq("CTRL_manual_back_capital10", int(q_back.get("capital", -1)), 10)
	_assert_eq("CTRL_manual_back_day3_changed", _advance_to_day(ctrl_m, 3), true)
	_assert_ctrl_firm("CTRL_manual_back_day3_firm", ctrl_m, FARM_KEY, 8, 10, 2, 0, 1, 3)
	_assert_wallet("CTRL_manual_back_day3_wallet", ctrl_m.economy_state, 1, 2, 2, 0)
	_assert_eq("CTRL_manual_back_day3_total_conserved", _ctrl_total_money(ctrl_m), 30)
	ctrl_m.queue_free()
	await get_tree().process_frame

	# Auto-fill: moving the founder away assigns the only available adult to the empty farm slot.
	var ctrl_a: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	for old_v in ctrl_a.villagers.duplicate():
		if int(old_v.resident_id) != 1 and int(old_v.resident_id) != 2:
			ctrl_a.villagers.erase(old_v)
			old_v.queue_free()
	var va1: Node2D = ctrl_a.get_villager_by_resident_id(1)
	var va2: Node2D = ctrl_a.get_villager_by_resident_id(2)
	_assert_true("CTRL_manual_fill_setup_v1v2", va1 != null and va2 != null)
	if va1 == null or va2 == null:
		ctrl_a.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(va1, "industrious", "green_thumb")
	_prepare_resident(va2, "industrious", "green_thumb")
	var farm_bid_a: int = ctrl_a._spawn_building("farm", Vector2i(4, 2), true)
	var bakery_bid_a: int = ctrl_a._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_manual_fill_buildings_spawned", farm_bid_a != -1 and bakery_bid_a != -1)
	_assert_eq("CTRL_manual_fill_assign_farm", bool(ctrl_a.assign_villager_to_building(1, farm_bid_a, true).get("ok", false)), true)
	_assert_eq("CTRL_manual_fill_open_farm", bool(ctrl_a.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_manual_fill_gold20", int(ctrl_a.resources["gold"]), 20)
	var fill_move: Dictionary = ctrl_a.assign_villager_to_building(1, bakery_bid_a, true)
	_assert_eq("CTRL_manual_fill_move_ok", bool(fill_move.get("ok", false)), true)
	_assert_eq("CTRL_manual_fill_moved_job_bakery", str(va1.job_type), "bakery")
	_assert_eq("CTRL_manual_fill_filler_job_farm", str(va2.job_type), "farm")
	_assert_eq("CTRL_manual_fill_filler_bid", int(va2.job_building_id), farm_bid_a)
	var filler_worker: Node2D = ctrl_a.get_building_worker(farm_bid_a)
	_assert_eq("CTRL_manual_fill_filler_worker_id", int(filler_worker.resident_id) if filler_worker != null else -1, 2)
	_assert_eq("CTRL_manual_fill_day2_changed", _advance_to_day(ctrl_a, 2), true)
	_assert_ctrl_firm("CTRL_manual_fill_day2_farm", ctrl_a, FARM_KEY, 8, 10, 2, 0, 2, 2)
	_assert_wallet("CTRL_manual_fill_day2_filler_wallet", ctrl_a.economy_state, 2, 2, 2, 0)
	_assert_wallet("CTRL_manual_fill_day2_moved_wallet0", ctrl_a.economy_state, 1, 0, 0, 0)
	_assert_eq("CTRL_manual_fill_day2_gold20", int(ctrl_a.resources["gold"]), 20)
	_assert_eq("CTRL_manual_fill_day2_total_conserved", _ctrl_total_money(ctrl_a), 30)
	var q_fill_moved: Dictionary = ctrl_a.get_resident_economy(1)
	_assert_view_shape("CTRL_manual_fill_moved_query", q_fill_moved)
	_assert_eq("CTRL_manual_fill_moved_opened_false", bool(q_fill_moved.get("opened", true)), false)
	_assert_eq("CTRL_manual_fill_moved_balance0", int(q_fill_moved.get("balance", -1)), 0)
	_assert_eq("CTRL_manual_fill_moved_earned0", int(q_fill_moved.get("earned", -1)), 0)
	var q_fill_filler: Dictionary = ctrl_a.get_resident_economy(2)
	_assert_view_shape("CTRL_manual_fill_filler_query", q_fill_filler)
	_assert_eq("CTRL_manual_fill_filler_job_name", str(q_fill_filler.get("job_name", "")), str(ProfessionRules.JOB_NAMES["farm"]))
	_assert_eq("CTRL_manual_fill_filler_firm_key", str(q_fill_filler.get("firm_key", "")), FARM_KEY)
	_assert_eq("CTRL_manual_fill_filler_opened_true", bool(q_fill_filler.get("opened", false)), true)
	_assert_eq("CTRL_manual_fill_filler_capital8", int(q_fill_filler.get("capital", -1)), 8)
	_assert_eq("CTRL_manual_fill_filler_balance2", int(q_fill_filler.get("balance", -1)), 2)
	_assert_eq("CTRL_manual_fill_filler_earned2", int(q_fill_filler.get("earned", -1)), 2)
	_assert_eq("CTRL_manual_fill_filler_house_balance2", int(q_fill_filler.get("house_balance", -1)), 2)
	ctrl_a.queue_free()
	await get_tree().process_frame


func _run_controller_unopened_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_unopened_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_unopened_farm_spawned", farm_bid != -1)
	_assert_eq("CTRL_unopened_assign_ok", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	var state_before: Dictionary = ctrl.economy_state.duplicate(true)
	var q_before: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_unopened_query", q_before)
	_assert_eq("CTRL_unopened_can_open", bool(q_before.get("can_open", false)), true)
	_assert_eq("CTRL_unopened_events_empty", (q_before.get("events", []) as Array).size(), 0)
	_assert_eq("CTRL_unopened_query_state_unchanged", ctrl.economy_state, state_before)
	_assert_eq("CTRL_unopened_query_gold_unchanged", int(ctrl.resources["gold"]), 30)
	_assert_eq("CTRL_unopened_query_ration_unchanged", int(ctrl.resources["ration"]), 5)

	_advance_to_day(ctrl, 2)
	_assert_eq("CTRL_unopened_day_state_unchanged", ctrl.economy_state, state_before)
	_assert_eq("CTRL_unopened_day_gold_unchanged", int(ctrl.resources["gold"]), 30)
	_assert_eq("CTRL_unopened_day_ration_unchanged", int(ctrl.resources["ration"]), 5)
	_assert_eq("CTRL_unopened_day_firms_empty", (ctrl.economy_state.get("firms", {}) as Dictionary).size(), 0)
	var q_after: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_unopened_query_after_day", q_after)
	_assert_eq("CTRL_unopened_after_day_balance0", int(q_after.get("balance", -1)), 0)
	_assert_eq("CTRL_unopened_after_day_earned0", int(q_after.get("earned", -1)), 0)
	_assert_eq("CTRL_unopened_after_day_spent0", int(q_after.get("spent", -1)), 0)
	_assert_eq("CTRL_unopened_after_day_events_empty", (q_after.get("events", []) as Array).size(), 0)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_controller_family_bakery_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	var v2: Node2D = ctrl.get_villager_by_resident_id(2)
	_assert_true("CTRL_family_setup_v1v2", v1 != null and v2 != null)
	if v1 == null or v2 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	_prepare_resident(v2, "sweet_tooth", "artisan")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	var bakery_bid: int = ctrl._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_family_buildings_spawned", farm_bid != -1 and bakery_bid != -1)
	_assert_eq("CTRL_family_assign_v1_farm", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_family_assign_v2_bakery", bool(ctrl.assign_villager_to_building(2, bakery_bid, true).get("ok", false)), true)
	var child: Node2D = ctrl._spawn_villager("家庭童", ctrl.get_town_center_pos(), "cheerful", 0, 0, "artisan", {}, 1)
	var child_rid: int = int(child.resident_id)
	_assert_eq("CTRL_family_child_is_child", child.is_child(), true)
	var fam: Dictionary = ctrl.family_state
	fam["partners"] = {"1": 2, "2": 1}
	fam["parents"] = {str(child_rid): [1, 2]}
	fam["children"] = {"1:2": [child_rid]}
	ctrl.family_state = fam
	_assert_eq("CTRL_family_open_farm", bool(ctrl.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_family_open_bakery", bool(ctrl.open_resident_business(2).get("ok", false)), true)
	_assert_eq("CTRL_family_gold10_after_opens", int(ctrl.resources["gold"]), 10)
	_assert_eq("CTRL_family_total30_after_opens", _ctrl_total_money(ctrl), 30)

	v1.hunger = 50.0
	v2.hunger = 50.0
	child.hunger = 50.0
	var h1_before: float = float(v1.hunger)
	var h2_before: float = float(v2.hunger)
	var hc_before: float = float(child.hunger)
	_assert_eq("CTRL_family_day2_changed", _advance_to_day(ctrl, 2), true)
	_assert_ctrl_firm("CTRL_family_day2_farm", ctrl, FARM_KEY, 8, 10, 2, 0, 1, 2)
	_assert_ctrl_firm("CTRL_family_day2_bakery", ctrl, BAKERY_KEY, 9, 10, 2, 1, 2, 2)
	var state2: Dictionary = ctrl.economy_state
	_assert_eq("CTRL_family_day2_gold11", int(ctrl.resources["gold"]), 11)
	_assert_eq("CTRL_family_day2_ration4", int(ctrl.resources["ration"]), 4)
	_assert_eq("CTRL_family_day2_total_conserved", _ctrl_total_money(ctrl), 30)
	_assert_eq("CTRL_family_day2_house_earned4", _wallet_sum_field(state2, [1, 2, child_rid], "earned"), 4)
	_assert_eq("CTRL_family_day2_house_spent2", _wallet_sum_field(state2, [1, 2, child_rid], "spent"), 2)
	_assert_eq("CTRL_family_day2_house_balance2", _wallet_sum_field(state2, [1, 2, child_rid], "balance"), 2)
	_assert_eq("CTRL_family_day2_child_wallet0", _wallet_balance(state2, child_rid), 0)
	_assert_eq("CTRL_family_day2_one_bread_only", int(((state2["firms"] as Dictionary)[BAKERY_KEY] as Dictionary).get("sales", -1)), 1)
	var fed_count := 0
	if float(v1.hunger) > h1_before:
		fed_count += 1
	if float(v2.hunger) > h2_before:
		fed_count += 1
	if float(child.hunger) > hc_before:
		fed_count += 1
	_assert_eq("CTRL_family_day2_exactly_one_member_fed", fed_count, 1)
	_assert_true("CTRL_family_day2_hunger_capped", float(v1.hunger) <= 100.0 and float(v2.hunger) <= 100.0 and float(child.hunger) <= 100.0, "h=%.1f/%.1f/%.1f" % [float(v1.hunger), float(v2.hunger), float(child.hunger)])
	var q_f1: Dictionary = ctrl.get_resident_economy(1)
	var q_f2: Dictionary = ctrl.get_resident_economy(2)
	_assert_view_shape("CTRL_family_day2_query1", q_f1)
	_assert_view_shape("CTRL_family_day2_query2", q_f2)
	_assert_eq("CTRL_family_day2_query1_house_balance2", int(q_f1.get("house_balance", -1)), 2)
	_assert_eq("CTRL_family_day2_query2_house_balance2", int(q_f2.get("house_balance", -1)), 2)
	_assert_eq("CTRL_family_day2_total_balance2", int(q_f1.get("balance", -1)) + int(q_f2.get("balance", -1)), 2)

	_assert_eq("CTRL_family_day3_changed", _advance_to_day(ctrl, 3), true)
	_assert_ctrl_firm("CTRL_family_day3_bakery", ctrl, BAKERY_KEY, 8, 10, 4, 2, 2, 3)
	_assert_eq("CTRL_family_day3_sales2", int(((ctrl.economy_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary).get("sales", -1)), 2)
	_assert_eq("CTRL_family_day3_ration3", int(ctrl.resources["ration"]), 3)
	_assert_eq("CTRL_family_day3_gold12", int(ctrl.resources["gold"]), 12)
	_assert_eq("CTRL_family_day3_house_spent4", _wallet_sum_field(ctrl.economy_state, [1, 2, child_rid], "spent"), 4)
	_assert_eq("CTRL_family_day3_house_balance4", _wallet_sum_field(ctrl.economy_state, [1, 2, child_rid], "balance"), 4)
	_assert_eq("CTRL_family_day3_total_conserved", _ctrl_total_money(ctrl), 30)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_controller_no_stock_and_refill_tests(packed: PackedScene) -> void:
	# No ration stock blocks bread sales while wages still settle.
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 0, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	var v2: Node2D = ctrl.get_villager_by_resident_id(2)
	_assert_true("CTRL_stock_setup_v1v2", v1 != null and v2 != null)
	if v1 == null or v2 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	_prepare_resident(v2, "sweet_tooth", "artisan")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	var bakery_bid: int = ctrl._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_stock_buildings_spawned", farm_bid != -1 and bakery_bid != -1)
	_assert_eq("CTRL_stock_assign_v1", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_stock_assign_v2", bool(ctrl.assign_villager_to_building(2, bakery_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_stock_open_farm", bool(ctrl.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_stock_open_bakery", bool(ctrl.open_resident_business(2).get("ok", false)), true)
	_assert_eq("CTRL_stock_gold10_after_opens", int(ctrl.resources["gold"]), 10)

	_assert_eq("CTRL_stock_day2_changed", _advance_to_day(ctrl, 2), true)
	_assert_ctrl_firm("CTRL_stock_day2_farm", ctrl, FARM_KEY, 8, 10, 2, 0, 1, 2)
	_assert_ctrl_firm("CTRL_stock_day2_bakery", ctrl, BAKERY_KEY, 8, 10, 2, 0, 2, 2)
	_assert_wallet("CTRL_stock_day2_wallet1", ctrl.economy_state, 1, 2, 2, 0)
	_assert_wallet("CTRL_stock_day2_wallet2", ctrl.economy_state, 2, 2, 2, 0)
	_assert_eq("CTRL_stock_day2_gold10", int(ctrl.resources["gold"]), 10)
	_assert_eq("CTRL_stock_day2_ration0", int(ctrl.resources["ration"]), 0)
	_assert_eq("CTRL_stock_day2_total_conserved", _ctrl_total_money(ctrl), 30)
	var q2: Dictionary = ctrl.get_resident_economy(2)
	_assert_view_shape("CTRL_stock_day2_query", q2)
	_assert_eq("CTRL_stock_day2_query_capital8", int(q2.get("capital", -1)), 8)
	_assert_eq("CTRL_stock_day2_query_balance2", int(q2.get("balance", -1)), 2)
	_assert_eq("CTRL_stock_day2_query_house_balance2", int(q2.get("house_balance", -1)), 2)

	ctrl.resources["ration"] = 1
	_assert_eq("CTRL_stock_day3_changed", _advance_to_day(ctrl, 3), true)
	_assert_ctrl_firm("CTRL_stock_day3_farm", ctrl, FARM_KEY, 6, 10, 4, 0, 1, 3)
	_assert_ctrl_firm("CTRL_stock_day3_bakery", ctrl, BAKERY_KEY, 7, 10, 4, 1, 2, 3)
	_assert_eq("CTRL_stock_day3_gold11", int(ctrl.resources["gold"]), 11)
	_assert_eq("CTRL_stock_day3_ration0", int(ctrl.resources["ration"]), 0)
	_assert_eq("CTRL_stock_day3_wallet_total6", _wallet_sum_field(ctrl.economy_state, [1, 2], "balance"), 6)
	_assert_eq("CTRL_stock_day3_spent_total2", _wallet_sum_field(ctrl.economy_state, [1, 2], "spent"), 2)
	_assert_eq("CTRL_stock_day3_total_conserved", _ctrl_total_money(ctrl), 30)
	ctrl.queue_free()
	await get_tree().process_frame

	# Five wages drain the farm to zero; the sixth day pays no wage and never overdraws; refill is once.
	var ctrl_r: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var vr: Node2D = ctrl_r.get_villager_by_resident_id(1)
	_assert_true("CTRL_refill_setup_v1", vr != null)
	if vr == null:
		ctrl_r.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(vr, "industrious", "green_thumb")
	var farm_bid_r: int = ctrl_r._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_refill_farm_spawned", farm_bid_r != -1)
	_assert_eq("CTRL_refill_assign_farm", bool(ctrl_r.assign_villager_to_building(1, farm_bid_r, true).get("ok", false)), true)
	_assert_eq("CTRL_refill_open_ok", bool(ctrl_r.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_refill_gold20_after_open", int(ctrl_r.resources["gold"]), 20)
	var early_refill: Dictionary = ctrl_r.refill_resident_business(1)
	_assert_eq("CTRL_refill_early_rejected", bool(early_refill.get("ok", true)), false)
	_assert_true("CTRL_refill_early_reason", str(early_refill.get("reason", "")).length() > 0)
	_assert_eq("CTRL_refill_early_gold_unchanged", int(ctrl_r.resources["gold"]), 20)
	_assert_eq("CTRL_refill_early_can_refill_false", bool(ctrl_r.get_resident_economy(1).get("can_refill", true)), false)

	for day_num in range(2, 7):
		_assert_eq("CTRL_refill_day%d_changed" % day_num, _advance_to_day(ctrl_r, day_num), true)
	_assert_ctrl_firm("CTRL_refill_day6_firm_zero", ctrl_r, FARM_KEY, 0, 10, 10, 0, 1, 6)
	_assert_wallet("CTRL_refill_day6_wallet10", ctrl_r.economy_state, 1, 10, 10, 0)
	_assert_eq("CTRL_refill_day6_gold20", int(ctrl_r.resources["gold"]), 20)
	_assert_eq("CTRL_refill_day6_total_conserved", _ctrl_total_money(ctrl_r), 30)

	_assert_eq("CTRL_refill_day7_changed", _advance_to_day(ctrl_r, 7), true)
	_assert_ctrl_firm("CTRL_refill_day7_no_overdraft", ctrl_r, FARM_KEY, 0, 10, 10, 0, 1, 6)
	_assert_wallet("CTRL_refill_day7_wallet10", ctrl_r.economy_state, 1, 10, 10, 0)
	_assert_eq("CTRL_refill_day7_gold20", int(ctrl_r.resources["gold"]), 20)
	_assert_eq("CTRL_refill_day7_ration5", int(ctrl_r.resources["ration"]), 5)
	_assert_eq("CTRL_refill_day7_total_conserved", _ctrl_total_money(ctrl_r), 30)
	var q_unpaid: Dictionary = ctrl_r.get_resident_economy(1)
	_assert_view_shape("CTRL_refill_unpaid_query", q_unpaid)
	_assert_eq("CTRL_refill_unpaid_opened", bool(q_unpaid.get("opened", false)), true)
	_assert_eq("CTRL_refill_unpaid_capital0", int(q_unpaid.get("capital", -1)), 0)
	_assert_eq("CTRL_refill_unpaid_balance10", int(q_unpaid.get("balance", -1)), 10)
	_assert_eq("CTRL_refill_unpaid_can_refill_true", bool(q_unpaid.get("can_refill", false)), true)
	_assert_eq("CTRL_refill_unpaid_can_open_false", bool(q_unpaid.get("can_open", true)), false)
	_assert_true("CTRL_refill_unpaid_reason", str(q_unpaid.get("reason", "")).length() > 0)

	var refill_res: Dictionary = ctrl_r.refill_resident_business(1)
	_assert_true("CTRL_refill_result_keys", refill_res.has("ok") and refill_res["ok"] is bool and refill_res.has("reason") and refill_res["reason"] is String, str(refill_res))
	_assert_eq("CTRL_refill_ok", bool(refill_res.get("ok", false)), true)
	_assert_eq("CTRL_refill_gold10", int(ctrl_r.resources["gold"]), 10)
	_assert_eq("CTRL_refill_ration5", int(ctrl_r.resources["ration"]), 5)
	_assert_eq("CTRL_refill_total_conserved", _ctrl_total_money(ctrl_r), 30)
	_assert_ctrl_firm("CTRL_refill_firm_funded20", ctrl_r, FARM_KEY, 10, 20, 10, 0, 1, 6)
	_assert_wallet("CTRL_refill_wallet10_kept", ctrl_r.economy_state, 1, 10, 10, 0)
	var q_refilled: Dictionary = ctrl_r.get_resident_economy(1)
	_assert_view_shape("CTRL_refill_query_after", q_refilled)
	_assert_eq("CTRL_refill_query_capital10", int(q_refilled.get("capital", -1)), 10)
	_assert_eq("CTRL_refill_query_can_refill_false", bool(q_refilled.get("can_refill", true)), false)
	_assert_eq("CTRL_refill_query_balance10", int(q_refilled.get("balance", -1)), 10)
	_assert_eq("CTRL_refill_query_house_balance10", int(q_refilled.get("house_balance", -1)), 10)

	var state_before_repeat_refill: Dictionary = ctrl_r.economy_state.duplicate(true)
	var refill_again: Dictionary = ctrl_r.refill_resident_business(1)
	_assert_eq("CTRL_refill_repeat_rejected", bool(refill_again.get("ok", true)), false)
	_assert_true("CTRL_refill_repeat_reason", str(refill_again.get("reason", "")).length() > 0)
	_assert_eq("CTRL_refill_repeat_gold_unchanged", int(ctrl_r.resources["gold"]), 10)
	_assert_eq("CTRL_refill_repeat_state_unchanged", ctrl_r.economy_state, state_before_repeat_refill)
	var reopen_res: Dictionary = ctrl_r.open_resident_business(1)
	_assert_eq("CTRL_refill_reopen_rejected", bool(reopen_res.get("ok", true)), false)
	_assert_true("CTRL_refill_reopen_reason", str(reopen_res.get("reason", "")).length() > 0)
	_assert_eq("CTRL_refill_reopen_gold_unchanged", int(ctrl_r.resources["gold"]), 10)
	_assert_eq("CTRL_refill_reopen_total_conserved", _ctrl_total_money(ctrl_r), 30)
	ctrl_r.queue_free()
	await get_tree().process_frame


func _run_controller_demolish_and_damage_tests(packed: PackedScene) -> void:
	# Same-day demolition closes the firm, refunds once (separate from normal material recovery);
	# rebuilding the same type on the same cell must start unopened.
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_demolish_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "sweet_tooth", "artisan")
	var bakery_bid: int = ctrl._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_demolish_bakery_spawned", bakery_bid != -1)
	_assert_eq("CTRL_demolish_assign", bool(ctrl.assign_villager_to_building(1, bakery_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_demolish_open_ok", bool(ctrl.open_resident_business(1).get("ok", false)), true)
	_assert_ctrl_firm("CTRL_demolish_firm_initial", ctrl, BAKERY_KEY, 10, 10, 0, 0, 1, 1)
	var gold_before_demolish: int = int(ctrl.resources["gold"])
	_assert_eq("CTRL_demolish_gold20", gold_before_demolish, 20)
	var bdef: Dictionary = GameData.BUILDINGS["bakery"] as Dictionary
	var bcost: Dictionary = bdef.get("cost", {}) as Dictionary
	var material_gold: int = int(floor(float(bcost.get("gold", 0)) * 0.5))
	_assert_true("CTRL_demolish_material_gold_positive", material_gold > 0, "material_gold=%d" % material_gold)
	ctrl._demolish_building(bakery_bid)
	_assert_eq("CTRL_demolish_building_gone", ctrl.buildings.has(bakery_bid), false)
	_assert_eq("CTRL_demolish_firms_empty", (ctrl.economy_state.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("CTRL_demolish_gold_refund_plus_material", int(ctrl.resources["gold"]), gold_before_demolish + material_gold + 10)
	_assert_wallet("CTRL_demolish_wallet0", ctrl.economy_state, 1, 0, 0, 0)
	var state_after_demolish: Dictionary = ctrl.economy_state.duplicate(true)
	var gold_after_demolish: int = int(ctrl.resources["gold"])
	var events_after_demolish: int = (state_after_demolish.get("events", []) as Array).size()
	_assert_eq("CTRL_demolish_event_refund_logged", events_after_demolish, 2)
	ctrl._demolish_building(bakery_bid)
	_assert_eq("CTRL_demolish_repeat_gold_unchanged", int(ctrl.resources["gold"]), gold_after_demolish)
	_assert_eq("CTRL_demolish_repeat_state_unchanged", ctrl.economy_state, state_after_demolish)
	_assert_eq("CTRL_demolish_repeat_event_count", (ctrl.economy_state.get("events", []) as Array).size(), events_after_demolish)

	var rebuilt_bid: int = ctrl._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_demolish_rebuilt_spawned", rebuilt_bid != -1 and rebuilt_bid != bakery_bid, "old=%d new=%d" % [bakery_bid, rebuilt_bid])
	_assert_eq("CTRL_demolish_rebuilt_assign_ok", bool(ctrl.assign_villager_to_building(1, rebuilt_bid, true).get("ok", false)), true)
	var q_rebuilt: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_demolish_rebuilt_query", q_rebuilt)
	_assert_eq("CTRL_demolish_rebuilt_job", str(q_rebuilt.get("job_name", "")), str(GameData.BUILDINGS["bakery"]["name"]))
	_assert_eq("CTRL_demolish_rebuilt_firm_key", str(q_rebuilt.get("firm_key", "")), BAKERY_KEY)
	_assert_eq("CTRL_demolish_rebuilt_opened_false", bool(q_rebuilt.get("opened", true)), false)
	_assert_eq("CTRL_demolish_rebuilt_can_open_true", bool(q_rebuilt.get("can_open", false)), true)
	_assert_eq("CTRL_demolish_rebuilt_capital0", int(q_rebuilt.get("capital", -1)), 0)
	_assert_eq("CTRL_demolish_rebuilt_balance0", int(q_rebuilt.get("balance", -1)), 0)
	_assert_eq("CTRL_demolish_rebuilt_firms_empty", (ctrl.economy_state.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("CTRL_demolish_rebuilt_gold_unchanged", int(ctrl.resources["gold"]), gold_after_demolish)
	_assert_eq("CTRL_demolish_rebuilt_state_unchanged", ctrl.economy_state, state_after_demolish)
	_advance_to_day(ctrl, 2)
	_assert_eq("CTRL_demolish_rebuild_next_day_no_second_refund", int(ctrl.resources["gold"]), gold_after_demolish)
	_assert_eq("CTRL_demolish_rebuild_next_day_firms_empty", (ctrl.economy_state.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("CTRL_demolish_rebuild_next_day_state_unchanged", ctrl.economy_state, state_after_demolish)
	ctrl.queue_free()
	await get_tree().process_frame

	# damage_building destruction removes the site, refunds the firm balance once, and never repeats.
	var ctrl_d: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var vd: Node2D = ctrl_d.get_villager_by_resident_id(1)
	_assert_true("CTRL_damage_setup_v1", vd != null)
	if vd == null:
		ctrl_d.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(vd, "industrious", "green_thumb")
	var farm_bid_d: int = ctrl_d._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_damage_farm_spawned", farm_bid_d != -1)
	_assert_eq("CTRL_damage_assign", bool(ctrl_d.assign_villager_to_building(1, farm_bid_d, true).get("ok", false)), true)
	_assert_eq("CTRL_damage_open_ok", bool(ctrl_d.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_damage_gold20", int(ctrl_d.resources["gold"]), 20)
	_assert_ctrl_firm("CTRL_damage_firm_initial", ctrl_d, FARM_KEY, 10, 10, 0, 0, 1, 1)
	ctrl_d.damage_building(farm_bid_d, 99999.0)
	_assert_eq("CTRL_damage_building_gone", ctrl_d.buildings.has(farm_bid_d), false)
	_assert_eq("CTRL_damage_firms_empty", (ctrl_d.economy_state.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("CTRL_damage_gold30_refund", int(ctrl_d.resources["gold"]), 30)
	_assert_eq("CTRL_damage_ration5", int(ctrl_d.resources["ration"]), 5)
	_assert_eq("CTRL_damage_total_conserved", _ctrl_total_money(ctrl_d), 30)
	_assert_wallet("CTRL_damage_wallet0", ctrl_d.economy_state, 1, 0, 0, 0)
	var damage_state: Dictionary = ctrl_d.economy_state.duplicate(true)
	var damage_gold: int = int(ctrl_d.resources["gold"])
	var damage_events: int = (damage_state.get("events", []) as Array).size()
	_assert_eq("CTRL_damage_event_refund_logged", damage_events, 2)
	var q_damaged: Dictionary = ctrl_d.get_resident_economy(1)
	_assert_view_shape("CTRL_damage_query", q_damaged)
	_assert_eq("CTRL_damage_query_opened_false", bool(q_damaged.get("opened", true)), false)
	_assert_eq("CTRL_damage_query_can_open_false", bool(q_damaged.get("can_open", true)), false)
	_assert_eq("CTRL_damage_query_balance0", int(q_damaged.get("balance", -1)), 0)
	_assert_eq("CTRL_damage_query_events_logged", (q_damaged.get("events", []) as Array).size(), 2)

	ctrl_d.damage_building(farm_bid_d, 50.0)
	_assert_eq("CTRL_damage_repeat_gold_unchanged", int(ctrl_d.resources["gold"]), damage_gold)
	_assert_eq("CTRL_damage_repeat_state_unchanged", ctrl_d.economy_state, damage_state)
	ctrl_d.damage_building(farm_bid_d, 50.0)
	_assert_eq("CTRL_damage_repeat2_state_unchanged", ctrl_d.economy_state, damage_state)
	_advance_to_day(ctrl_d, 2)
	_assert_eq("CTRL_damage_next_day_gold_unchanged", int(ctrl_d.resources["gold"]), damage_gold)
	_assert_eq("CTRL_damage_next_day_firms_empty", (ctrl_d.economy_state.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("CTRL_damage_next_day_state_unchanged", ctrl_d.economy_state, damage_state)
	ctrl_d.queue_free()
	await get_tree().process_frame


func _run_controller_save_reload_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_save_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_save_farm_spawned", farm_bid != -1)
	_assert_eq("CTRL_save_assign", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_save_open", bool(ctrl.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_save_day2_changed", _advance_to_day(ctrl, 2), true)
	_assert_eq("CTRL_save_gold20", int(ctrl.resources["gold"]), 20)
	var state_before_save: Dictionary = ctrl.economy_state.duplicate(true)
	var save1: Dictionary = _roundtrip_save(ctrl)
	var exts1_v: Variant = save1.get("extensions", {})
	_assert_true("CTRL_save_extensions_dict", exts1_v is Dictionary)
	var exts1: Dictionary = exts1_v as Dictionary
	_assert_true("CTRL_save_has_town_economy", exts1.has("town_economy") and exts1["town_economy"] is Dictionary, str(exts1.keys()))
	var saved_eco: Dictionary = exts1.get("town_economy", {}) as Dictionary
	_assert_eq("CTRL_save_saved_last_day", int(saved_eco.get("last_day", -1)), 2)
	_assert_true("CTRL_save_saved_firm", (saved_eco.get("firms", {}) as Dictionary).has(FARM_KEY))
	_assert_eq("CTRL_save_saved_firm_balance", int(((saved_eco.get("firms", {}) as Dictionary).get(FARM_KEY, {}) as Dictionary).get("balance", -1)), 8)
	_assert_eq("CTRL_save_saved_wallet_balance", int(((saved_eco.get("wallets", {}) as Dictionary).get("1", {}) as Dictionary).get("balance", -1)), 2)
	ctrl.queue_free()
	await get_tree().process_frame

	var ctrl2: Node = _make_ctrl(packed, save1)
	ctrl2.time_scale = 0.0
	ctrl2.hud_layer.visible = false
	_assert_eq("CTRL_save_reload_days2", int(ctrl2.total_days_survived), 2)
	_assert_eq("CTRL_save_reload_gold20", int(ctrl2.resources["gold"]), 20)
	_assert_eq("CTRL_save_reload_ration5", int(ctrl2.resources["ration"]), 5)
	_assert_ctrl_state_shape("CTRL_save_reload_state_shape", ctrl2)
	_assert_eq("CTRL_save_reload_state_equals", ctrl2.economy_state, state_before_save)
	_assert_ctrl_firm("CTRL_save_reload_firm", ctrl2, FARM_KEY, 8, 10, 2, 0, 1, 2)
	_assert_wallet("CTRL_save_reload_wallet", ctrl2.economy_state, 1, 2, 2, 0)
	var q_r: Dictionary = ctrl2.get_resident_economy(1)
	_assert_view_shape("CTRL_save_reload_query", q_r)
	_assert_eq("CTRL_save_reload_query_opened", bool(q_r.get("opened", false)), true)
	_assert_eq("CTRL_save_reload_query_capital8", int(q_r.get("capital", -1)), 8)
	_assert_eq("CTRL_save_reload_query_balance2", int(q_r.get("balance", -1)), 2)
	_assert_eq("CTRL_save_reload_query_earned2", int(q_r.get("earned", -1)), 2)
	_assert_eq("CTRL_save_reload_query_spent0", int(q_r.get("spent", -1)), 0)
	_assert_eq("CTRL_save_reload_query_house_balance2", int(q_r.get("house_balance", -1)), 2)
	_assert_eq("CTRL_save_reload_total_conserved", _ctrl_total_money(ctrl2), 30)
	var reload_state_copy: Dictionary = ctrl2.economy_state.duplicate(true)
	var reload_same_day: bool = _advance_to_day(ctrl2, 2)
	_assert_eq("CTRL_save_reload_same_day_no_settle", reload_same_day, false)
	_assert_eq("CTRL_save_reload_same_day_state_unchanged", ctrl2.economy_state, reload_state_copy)
	_assert_eq("CTRL_save_reload_same_day_gold_unchanged", int(ctrl2.resources["gold"]), 20)
	var save2: Dictionary = _roundtrip_save(ctrl2)
	var exts2: Dictionary = save2.get("extensions", {}) as Dictionary
	var saved_eco2: Dictionary = exts2.get("town_economy", {}) as Dictionary
	_assert_eq("CTRL_save_reload_save_idempotent_last_day", int(saved_eco2.get("last_day", -1)), 2)
	_assert_eq("CTRL_save_reload_save_idempotent_firm_balance", int(((saved_eco2.get("firms", {}) as Dictionary).get(FARM_KEY, {}) as Dictionary).get("balance", -1)), 8)
	_assert_eq("CTRL_save_reload_save_idempotent_wallet_balance", int(((saved_eco2.get("wallets", {}) as Dictionary).get("1", {}) as Dictionary).get("balance", -1)), 2)
	ctrl2.queue_free()
	await get_tree().process_frame

	var ctrl3: Node = _make_ctrl(packed, save2)
	ctrl3.time_scale = 0.0
	ctrl3.hud_layer.visible = false
	_assert_ctrl_state_shape("CTRL_save_reload2_shape", ctrl3)
	_assert_eq("CTRL_save_reload2_state_equals", ctrl3.economy_state, state_before_save)
	_assert_eq("CTRL_save_reload2_gold20", int(ctrl3.resources["gold"]), 20)
	_assert_eq("CTRL_save_reload2_day3_changed", _advance_to_day(ctrl3, 3), true)
	_assert_ctrl_firm("CTRL_save_reload2_day3_firm", ctrl3, FARM_KEY, 6, 10, 4, 0, 1, 3)
	_assert_wallet("CTRL_save_reload2_day3_wallet", ctrl3.economy_state, 1, 4, 4, 0)
	_assert_eq("CTRL_save_reload2_day3_total_conserved", _ctrl_total_money(ctrl3), 30)
	ctrl3.queue_free()
	await get_tree().process_frame


func _run_controller_legacy_tests(packed: PackedScene) -> void:
	await _run_one_legacy_economy(packed, V8_FIXTURE, "CTRL_legacy_v8", 145)
	await _run_one_legacy_economy(packed, V7_FIXTURE, "CTRL_legacy_v7", 88)


func _run_one_legacy_economy(packed: PackedScene, fixture_path: String, label: String, expected_gold: int) -> void:
	var text: String = _read_fixture_text(fixture_path)
	_assert_true("%s_fixture_read" % label, not text.is_empty(), fixture_path)
	if text.is_empty():
		return
	var data: Dictionary = JSON.parse_string(text) as Dictionary
	var ctrl: Node = _make_ctrl(packed, data)
	ctrl.time_scale = 0.0
	ctrl.hud_layer.visible = false
	_assert_ctrl_state_shape("%s_state_shape" % label, ctrl)
	_assert_eq("%s_old_save_not_blocked" % label, bool(ctrl.save_overwrite_blocked), false)
	var old_save_res: Dictionary = await ctrl._save_checkpoint()
	_assert_eq("%s_old_save_manual_ok" % label, bool(old_save_res.get("ok", false)), true)
	var old_disk_res: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_true("%s_old_save_written" % label, old_disk_res.has("data") and int((old_disk_res["data"] as Dictionary).get("resources", {}).get("gold", -1)) == expected_gold, str(old_disk_res.keys()))
	_assert_eq("%s_last_day0" % label, int(ctrl.economy_state.get("last_day", -1)), 0)
	_assert_eq("%s_firms_empty" % label, (ctrl.economy_state.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("%s_wallets_empty" % label, (ctrl.economy_state.get("wallets", {}) as Dictionary).size(), 0)
	_assert_eq("%s_events_empty" % label, (ctrl.economy_state.get("events", []) as Array).size(), 0)
	_assert_eq("%s_gold_initial" % label, int(ctrl.resources["gold"]), expected_gold)
	var ration_initial: int = int(ctrl.resources["ration"])
	var state_before: Dictionary = ctrl.economy_state.duplicate(true)
	var q_old: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("%s_query" % label, q_old)
	_assert_eq("%s_query_opened_false" % label, bool(q_old.get("opened", true)), false)
	_assert_eq("%s_query_balance0" % label, int(q_old.get("balance", -1)), 0)
	_assert_eq("%s_query_earned0" % label, int(q_old.get("earned", -1)), 0)
	_assert_eq("%s_query_spent0" % label, int(q_old.get("spent", -1)), 0)
	_assert_eq("%s_query_events_empty" % label, (q_old.get("events", []) as Array).size(), 0)
	_assert_eq("%s_query_state_readonly" % label, ctrl.economy_state, state_before)
	_assert_eq("%s_query_gold_readonly" % label, int(ctrl.resources["gold"]), expected_gold)
	_assert_eq("%s_query_ration_readonly" % label, int(ctrl.resources["ration"]), ration_initial)
	var open_old: Dictionary = ctrl.open_resident_business(1)
	_assert_eq("%s_unopened_open_rejected" % label, bool(open_old.get("ok", true)), false)
	_assert_true("%s_unopened_open_reason" % label, str(open_old.get("reason", "")).length() > 0)
	var refill_old: Dictionary = ctrl.refill_resident_business(1)
	_assert_eq("%s_unopened_refill_rejected" % label, bool(refill_old.get("ok", true)), false)
	_assert_eq("%s_unopened_state_unchanged" % label, ctrl.economy_state, state_before)
	_assert_eq("%s_unopened_gold_unchanged" % label, int(ctrl.resources["gold"]), expected_gold)
	_assert_eq("%s_unopened_ration_unchanged" % label, int(ctrl.resources["ration"]), ration_initial)

	var next_day: int = int(ctrl.total_days_survived)
	for _skip_i in range(2):
		next_day += 1
		ctrl.total_days_survived = next_day
		ctrl.day_in_season = int(ctrl.day_in_season) + 1
		ctrl._on_new_day_settled()
		_assert_eq("%s_old_save_day%d_state_unchanged" % [label, _skip_i], ctrl.economy_state, state_before)
		_assert_eq("%s_old_save_day%d_gold_unchanged" % [label, _skip_i], int(ctrl.resources["gold"]), expected_gold)
		_assert_eq("%s_old_save_day%d_ration_unchanged" % [label, _skip_i], int(ctrl.resources["ration"]), ration_initial)
		_assert_eq("%s_old_save_day%d_firms_empty" % [label, _skip_i], (ctrl.economy_state.get("firms", {}) as Dictionary).size(), 0)
		_assert_eq("%s_old_save_day%d_wallets_empty" % [label, _skip_i], (ctrl.economy_state.get("wallets", {}) as Dictionary).size(), 0)
		_assert_eq("%s_old_save_day%d_events_empty" % [label, _skip_i], (ctrl.economy_state.get("events", []) as Array).size(), 0)

	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("%s_v1_found" % label, v1 != null)
	if v1 != null:
		_prepare_resident(v1, "industrious", "green_thumb")
		var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
		_assert_true("%s_farm_spawned" % label, farm_bid != -1)
		var assign_old: Dictionary = ctrl.assign_villager_to_building(1, farm_bid, true)
		_assert_eq("%s_assign_new_farm_ok" % label, bool(assign_old.get("ok", false)), true)
		var q_ready: Dictionary = ctrl.get_resident_economy(1)
		_assert_eq("%s_query_ready_can_open" % label, bool(q_ready.get("can_open", false)), true)
		var open_new: Dictionary = ctrl.open_resident_business(1)
		_assert_eq("%s_manual_open_ok" % label, bool(open_new.get("ok", false)), true)
		_assert_eq("%s_manual_open_gold_minus10" % label, int(ctrl.resources["gold"]), expected_gold - 10)
		_assert_eq("%s_manual_open_conserved" % label, _ctrl_total_money(ctrl), expected_gold)
		_assert_ctrl_firm("%s_manual_open_firm" % label, ctrl, FARM_KEY, 10, 10, 0, 0, 1, next_day)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_controller_invalid_save_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_bad_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_bad_farm_spawned", farm_bid != -1)
	_assert_eq("CTRL_bad_assign", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_bad_open", bool(ctrl.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_bad_gold20_after_open", int(ctrl.resources["gold"]), 20)
	var save_bad: Dictionary = _roundtrip_save(ctrl)
	ctrl.queue_free()
	await get_tree().process_frame

	var exts: Dictionary = save_bad.get("extensions", {}) as Dictionary
	exts["town_economy"] = {
		"last_day": 999,
		"next_id": -4,
		"firms": {
			FARM_KEY: {"balance": -9, "funded": 10, "paid": 0, "sales": 0, "worker": 1, "last_wage_day": 1},
			"warehouse@1,1": {"balance": 10, "funded": 10, "paid": 0, "sales": 0, "worker": 2, "last_wage_day": 1},
			"bakery@6,2": "not-a-dict",
		},
		"wallets": {
			"0": {"balance": 1, "earned": 1, "spent": 0},
			"abc": {"balance": 0, "earned": 0, "spent": 0},
			"3": {"balance": -5, "earned": -5, "spent": 0},
		},
		"events": ["bad", 17, null],
	}
	save_bad["extensions"] = exts
	var malformed_copy: Dictionary = exts.duplicate(true)
	_assert_eq("CTRL_bad_save_prepare_gold", int((save_bad["resources"] as Dictionary).get("gold", -1)), 20)

	var ctrl_bad: Node = _make_ctrl(packed, save_bad)
	ctrl_bad.time_scale = 0.0
	ctrl_bad.hud_layer.visible = false
	_assert_eq("CTRL_bad_save_gold_unchanged", int(ctrl_bad.resources["gold"]), 20)
	_assert_eq("CTRL_bad_save_ration5", int(ctrl_bad.resources["ration"]), 5)
	_assert_eq("CTRL_bad_save_blocks_overwrite", bool(ctrl_bad.save_overwrite_blocked), true)
	_assert_ctrl_state_shape("CTRL_bad_save_state_shape", ctrl_bad)
	var st_v: Variant = ctrl_bad.economy_state
	var st: Dictionary = st_v as Dictionary if st_v is Dictionary else {}
	_assert_true("CTRL_bad_save_last_day_bounded", int(st.get("last_day", 999)) >= 0 and int(st.get("last_day", 999)) <= int(ctrl_bad.total_days_survived), "last_day=%s days=%d" % [str(st.get("last_day", "?")), int(ctrl_bad.total_days_survived)])
	var bad_firms_v: Variant = st.get("firms", {})
	var bad_firms: Dictionary = bad_firms_v as Dictionary if bad_firms_v is Dictionary else {}
	_assert_true("CTRL_bad_save_unknown_job_dropped", not bad_firms.has("warehouse@1,1"))
	_assert_true("CTRL_bad_save_bad_type_dropped", not bad_firms.has("bakery@6,2"))
	_assert_true("CTRL_bad_save_negative_firm_dropped", not bad_firms.has(FARM_KEY) or int((bad_firms[FARM_KEY] as Dictionary).get("balance", -1)) >= 0)
	for firm_v in bad_firms.values():
		_assert_true("CTRL_bad_save_firm_nonnegative", firm_v is Dictionary and int((firm_v as Dictionary).get("balance", -1)) >= 0, str(firm_v))
	var bad_wallets_v: Variant = st.get("wallets", {})
	var bad_wallets: Dictionary = bad_wallets_v as Dictionary if bad_wallets_v is Dictionary else {}
	_assert_true("CTRL_bad_save_wallet_zero_dropped", not bad_wallets.has("0"))
	_assert_true("CTRL_bad_save_wallet_text_dropped", not bad_wallets.has("abc"))
	_assert_true("CTRL_bad_save_wallet_negative_dropped", not bad_wallets.has("3") or int((bad_wallets["3"] as Dictionary).get("balance", -1)) >= 0)
	for wallet_v in bad_wallets.values():
		_assert_true("CTRL_bad_save_wallet_nonnegative", wallet_v is Dictionary and int((wallet_v as Dictionary).get("balance", -1)) >= 0, str(wallet_v))
	_assert_true("CTRL_bad_save_event_bad_dropped", not (st.get("events", []) as Array).has("bad"))
	_assert_true("CTRL_bad_save_events_clean", _all_strings(st.get("events", [])))
	_assert_eq("CTRL_bad_save_save_dict_unchanged", exts.get("town_economy"), malformed_copy.get("town_economy"))
	var bad_state_before_query: Dictionary = ctrl_bad.economy_state.duplicate(true)
	var q_bad: Dictionary = ctrl_bad.get_resident_economy(1)
	_assert_view_shape("CTRL_bad_save_query", q_bad)
	_assert_eq("CTRL_bad_save_query_readonly", ctrl_bad.economy_state, bad_state_before_query)
	_assert_eq("CTRL_bad_save_query_gold_readonly", int(ctrl_bad.resources["gold"]), 20)
	_advance_to_day(ctrl_bad, 2)
	_assert_eq("CTRL_bad_save_day_gold_unchanged", int(ctrl_bad.resources["gold"]), 20)
	_assert_eq("CTRL_bad_save_day_ration_unchanged", int(ctrl_bad.resources["ration"]), 5)
	_assert_ctrl_state_shape("CTRL_bad_save_day_state_shape", ctrl_bad)
	_assert_eq("CTRL_bad_save_day_total_conserved", _ctrl_total_money(ctrl_bad), 20)
	ctrl_bad.queue_free()
	await get_tree().process_frame

	var save_text_bad: Dictionary = save_bad.duplicate(true)
	(save_text_bad["extensions"] as Dictionary)["town_economy"] = "corrupt"
	var ctrl_text_bad: Node = _make_ctrl(packed, save_text_bad)
	ctrl_text_bad.time_scale = 0.0
	ctrl_text_bad.hud_layer.visible = false
	_assert_eq("CTRL_bad_text_gold_unchanged", int(ctrl_text_bad.resources["gold"]), 20)
	_assert_eq("CTRL_bad_text_blocks_overwrite", bool(ctrl_text_bad.save_overwrite_blocked), true)
	_assert_ctrl_state_shape("CTRL_bad_text_state_shape", ctrl_text_bad)
	_assert_eq("CTRL_bad_text_last_day0", int(ctrl_text_bad.economy_state.get("last_day", -1)), 0)
	_assert_eq("CTRL_bad_text_firms_empty", (ctrl_text_bad.economy_state.get("firms", {}) as Dictionary).size(), 0)
	_assert_eq("CTRL_bad_text_wallets_empty", (ctrl_text_bad.economy_state.get("wallets", {}) as Dictionary).size(), 0)
	_assert_eq("CTRL_bad_text_events_empty", (ctrl_text_bad.economy_state.get("events", []) as Array).size(), 0)
	var q_text_bad: Dictionary = ctrl_text_bad.get_resident_economy(1)
	_assert_view_shape("CTRL_bad_text_query", q_text_bad)
	_assert_eq("CTRL_bad_text_query_gold_readonly", int(ctrl_text_bad.resources["gold"]), 20)
	ctrl_text_bad.queue_free()
	await get_tree().process_frame


func _run_controller_bad_save_protection_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_bad_ghost_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_bad_ghost_farm_spawned", farm_bid != -1)
	_assert_eq("CTRL_bad_ghost_assign", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	_assert_eq("CTRL_bad_ghost_open", bool(ctrl.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_bad_ghost_gold20", int(ctrl.resources["gold"]), 20)
	var valid_save: Dictionary = _roundtrip_save(ctrl)
	ctrl.queue_free()
	await get_tree().process_frame

	var ghost_save: Dictionary = valid_save.duplicate(true)
	var ghost_exts: Dictionary = ghost_save.get("extensions", {}) as Dictionary
	var ghost_eco: Dictionary = ghost_exts.get("town_economy", {}) as Dictionary
	var ghost_firms: Dictionary = ghost_eco.get("firms", {}) as Dictionary
	ghost_firms["farm@9,9"] = {"balance": 10, "funded": 10, "paid": 0, "sales": 0, "worker": 1, "last_wage_day": 1}
	ghost_eco["firms"] = ghost_firms
	ghost_exts["town_economy"] = ghost_eco
	ghost_save["extensions"] = ghost_exts

	await PillowfortStorage.clear()
	var seed_res: Dictionary = await PillowfortStorage.set_value(GameData.SAVE_KEY, {"schemaVersion": 8, "world_seed": 1, "resources": {"gold": 777}})
	_assert_true("CTRL_bad_ghost_seed_stored", bool(seed_res.get("ok", true)), str(seed_res))
	var baseline: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	var baseline_data: Dictionary = baseline.get("data", {}) as Dictionary
	_assert_eq("CTRL_bad_ghost_baseline_gold", int((baseline_data.get("resources", {}) as Dictionary).get("gold", -1)), 777)
	var baseline_hash: String = JSON.stringify(baseline_data).sha256_text()

	var ctrl_ghost: Node = _make_ctrl(packed, ghost_save)
	ctrl_ghost.time_scale = 0.0
	ctrl_ghost.hud_layer.visible = false
	_assert_eq("CTRL_bad_ghost_gold20", int(ctrl_ghost.resources["gold"]), 20)
	_assert_eq("CTRL_bad_ghost_blocks_overwrite", bool(ctrl_ghost.save_overwrite_blocked), true)
	_assert_ctrl_state_shape("CTRL_bad_ghost_state_shape", ctrl_ghost)
	var loaded_firms: Dictionary = ctrl_ghost.economy_state.get("firms", {}) as Dictionary
	_assert_true("CTRL_bad_ghost_positive_firm_dropped", not loaded_firms.has("farm@9,9"), str(loaded_firms.keys()))
	_assert_true("CTRL_bad_ghost_real_firm_kept", loaded_firms.has(FARM_KEY), str(loaded_firms.keys()))
	if loaded_firms.has(FARM_KEY):
		_assert_firm("CTRL_bad_ghost_real_firm_intact", loaded_firms[FARM_KEY] as Dictionary, 10, 10, 0, 0, 1, 1)

	ctrl_ghost.resources["gold"] = 999
	var manual_res: Dictionary = await ctrl_ghost._save_checkpoint()
	_assert_eq("CTRL_bad_ghost_manual_save_rejected", bool(manual_res.get("ok", true)), false)
	_assert_true("CTRL_bad_ghost_manual_error_text", str(manual_res.get("error", "")).length() > 0)
	var disk_after_manual: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("CTRL_bad_ghost_manual_disk_unchanged", JSON.stringify(disk_after_manual.get("data", {})).sha256_text(), baseline_hash)

	PillowfortStorage._process(16.0)
	await get_tree().process_frame
	var disk_after_auto: Dictionary = await PillowfortStorage.get_value(GameData.SAVE_KEY, {})
	_assert_eq("CTRL_bad_ghost_auto_disk_unchanged", JSON.stringify(disk_after_auto.get("data", {})).sha256_text(), baseline_hash)
	_assert_eq("CTRL_bad_ghost_auto_reports_failure", bool(ctrl_ghost.last_save_result.get("ok", true)), false)
	ctrl_ghost.queue_free()
	await get_tree().process_frame


func _run_controller_study_grant_independence_tests(packed: PackedScene) -> void:
	var ctrl: Node = _setup_economy_ctrl(packed, 40, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_independent_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	v1.job_xp["farm"] = 15
	var farm_bid: int = ctrl._spawn_building("farm", Vector2i(4, 2), true)
	_assert_true("CTRL_independent_farm_spawned", farm_bid != -1)
	_assert_eq("CTRL_independent_assign", bool(ctrl.assign_villager_to_building(1, farm_bid, true).get("ok", false)), true)
	var grant_res: Dictionary = ctrl.grant_resident_fund(1)
	_assert_eq("CTRL_independent_grant_ok", bool(grant_res.get("ok", false)), true)
	_assert_eq("CTRL_independent_grant_gold35", int(ctrl.resources["gold"]), 35)
	_assert_eq("CTRL_independent_life_coins5", int(ctrl.get_resident_life(1).get("coins", 0)), 5)
	_assert_eq("CTRL_independent_economy_wallet0_after_grant", _wallet_balance(ctrl.economy_state, 1), 0)
	_assert_eq("CTRL_independent_economy_events_empty_after_grant", (ctrl.economy_state.get("events", []) as Array).size(), 0)
	var open_res: Dictionary = ctrl.open_resident_business(1)
	_assert_eq("CTRL_independent_open_ok", bool(open_res.get("ok", false)), true)
	_assert_eq("CTRL_independent_open_gold25", int(ctrl.resources["gold"]), 25)
	_assert_eq("CTRL_independent_life_coins5_after_open", int(ctrl.get_resident_life(1).get("coins", 0)), 5)
	_assert_eq("CTRL_independent_economy_wallet0_after_open", _wallet_balance(ctrl.economy_state, 1), 0)
	_assert_ctrl_firm("CTRL_independent_firm", ctrl, FARM_KEY, 10, 10, 0, 0, 1, 1)
	_assert_eq("CTRL_independent_day2_changed", _advance_to_day(ctrl, 2), true)
	_assert_wallet("CTRL_independent_day2_wallet", ctrl.economy_state, 1, 2, 2, 0)
	_assert_eq("CTRL_independent_day2_life_coins5", int(ctrl.get_resident_life(1).get("coins", 0)), 5)
	_assert_eq("CTRL_independent_day2_life_received5", int(ctrl.get_resident_life(1).get("received", 0)), 5)
	_assert_eq("CTRL_independent_day2_life_spent0", int(ctrl.get_resident_life(1).get("spent", 0)), 0)
	_assert_eq("CTRL_independent_day2_gold25", int(ctrl.resources["gold"]), 25)
	var q_econ: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_independent_day2_query", q_econ)
	_assert_eq("CTRL_independent_day2_query_balance2", int(q_econ.get("balance", -1)), 2)
	_assert_eq("CTRL_independent_day2_query_earned2", int(q_econ.get("earned", -1)), 2)
	_assert_eq("CTRL_independent_day2_query_spent0", int(q_econ.get("spent", -1)), 0)
	_assert_eq("CTRL_independent_day2_query_house_balance2", int(q_econ.get("house_balance", -1)), 2)
	_assert_eq("CTRL_independent_day2_economy_wallet_separate", int((ctrl.life_state.get("1", {}) as Dictionary).get("coins", -1)), 5)
	ctrl.queue_free()
	await get_tree().process_frame


func _run_controller_reserve_tests(packed: PackedScene) -> void:
	# No-job adult can set reserve 0/2/4 without moving money; illegal amounts, child and missing are rejected.
	var ctrl: Node = _setup_economy_ctrl(packed, 30, 5, 1)
	var v1: Node2D = ctrl.get_villager_by_resident_id(1)
	_assert_true("CTRL_reserve_setup_v1", v1 != null)
	if v1 == null:
		ctrl.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(v1, "industrious", "green_thumb")
	var state_before: Dictionary = ctrl.economy_state.duplicate(true)
	var q0: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_reserve_no_job_query", q0)
	_assert_eq("CTRL_reserve_no_job_job_empty", str(q0.get("job_name", "x")), "")
	_assert_eq("CTRL_reserve_no_job_opened_false", bool(q0.get("opened", true)), false)
	_assert_eq("CTRL_reserve_no_job_can_open_false", bool(q0.get("can_open", true)), false)
	_assert_eq("CTRL_reserve_no_job_can_set_true", bool(q0.get("can_set_reserve", false)), true)
	_assert_eq("CTRL_reserve_no_job_reserve0", int(q0.get("reserve", -1)), 0)
	_assert_eq("CTRL_reserve_no_job_house_reserve0", int(q0.get("house_reserve", -1)), 0)
	_assert_eq("CTRL_reserve_no_job_house_balance0", int(q0.get("house_balance", -1)), 0)
	_assert_eq("CTRL_reserve_no_job_available0", int(q0.get("available", -1)), 0)
	_assert_eq("CTRL_reserve_no_job_query_params_readonly_state", ctrl.economy_state, state_before)
	_assert_eq("CTRL_reserve_no_job_query_params_readonly_gold", int(ctrl.resources["gold"]), 30)
	_assert_eq("CTRL_reserve_no_job_query_params_readonly_ration", int(ctrl.resources["ration"]), 5)

	var set2: Dictionary = ctrl.set_resident_reserve(1, 2)
	_assert_true("CTRL_reserve_set2_result_keys", set2.has("ok") and set2["ok"] is bool and set2.has("reason") and set2["reason"] is String, str(set2))
	_assert_eq("CTRL_reserve_set2_ok", bool(set2.get("ok", false)), true)
	_assert_eq("CTRL_reserve_set2_gold_unchanged", int(ctrl.resources["gold"]), 30)
	_assert_eq("CTRL_reserve_set2_ration_unchanged", int(ctrl.resources["ration"]), 5)
	_assert_eq("CTRL_reserve_set2_total_conserved", _ctrl_total_money(ctrl), 30)
	_assert_wallet("CTRL_reserve_set2_wallet", ctrl.economy_state, 1, 0, 0, 0, 2)
	var q_set2: Dictionary = ctrl.get_resident_economy(1)
	_assert_view_shape("CTRL_reserve_set2_query", q_set2)
	_assert_eq("CTRL_reserve_set2_query_reserve2", int(q_set2.get("reserve", -1)), 2)
	_assert_eq("CTRL_reserve_set2_query_house_reserve2", int(q_set2.get("house_reserve", -1)), 2)
	_assert_eq("CTRL_reserve_set2_query_house_balance0", int(q_set2.get("house_balance", -1)), 0)
	_assert_eq("CTRL_reserve_set2_query_available0", int(q_set2.get("available", -1)), 0)
	_assert_eq("CTRL_reserve_set2_query_balance0", int(q_set2.get("balance", -1)), 0)
	_assert_eq("CTRL_reserve_set2_query_earned0", int(q_set2.get("earned", -1)), 0)
	_assert_eq("CTRL_reserve_set2_query_spent0", int(q_set2.get("spent", -1)), 0)
	_assert_eq("CTRL_reserve_set2_query_can_set_true", bool(q_set2.get("can_set_reserve", false)), true)
	var state_after_set2: Dictionary = ctrl.economy_state.duplicate(true)
	var gold_after_set2: int = int(ctrl.resources["gold"])
	var ration_after_set2: int = int(ctrl.resources["ration"])

	var bad_amounts: Array = [1, 3, -2, 5]
	for i in range(bad_amounts.size()):
		var bad_amt: int = int(bad_amounts[i])
		var bad_res: Dictionary = ctrl.set_resident_reserve(1, bad_amt)
		var bad_label := "CTRL_reserve_bad_amount_%d" % i
		_assert_eq("%s_rejected" % bad_label, bool(bad_res.get("ok", true)), false)
		_assert_true("%s_reason" % bad_label, str(bad_res.get("reason", "")).length() > 0)
		_assert_eq("%s_state_unchanged" % bad_label, ctrl.economy_state, state_after_set2)
		_assert_eq("%s_gold_unchanged" % bad_label, int(ctrl.resources["gold"]), gold_after_set2)
		_assert_eq("%s_ration_unchanged" % bad_label, int(ctrl.resources["ration"]), ration_after_set2)

	var child: Node2D = ctrl._spawn_villager("储备童", ctrl.get_town_center_pos(), "cheerful", 0, 0, "artisan", {}, 1)
	var child_rid: int = int(child.resident_id)
	_assert_eq("CTRL_reserve_child_is_child", child.is_child(), true)
	var child_view: Dictionary = ctrl.get_resident_economy(child_rid)
	_assert_view_shape("CTRL_reserve_child_query", child_view)
	_assert_eq("CTRL_reserve_child_can_set_false", bool(child_view.get("can_set_reserve", true)), false)
	_assert_eq("CTRL_reserve_child_reserve0", int(child_view.get("reserve", -1)), 0)
	var child_set: Dictionary = ctrl.set_resident_reserve(child_rid, 2)
	_assert_eq("CTRL_reserve_child_set_rejected", bool(child_set.get("ok", true)), false)
	_assert_true("CTRL_reserve_child_set_reason", str(child_set.get("reason", "")).length() > 0)
	_assert_eq("CTRL_reserve_child_set_state_unchanged", ctrl.economy_state, state_after_set2)
	_assert_eq("CTRL_reserve_child_set_gold_unchanged", int(ctrl.resources["gold"]), gold_after_set2)
	_assert_eq("CTRL_reserve_child_set_ration_unchanged", int(ctrl.resources["ration"]), ration_after_set2)

	var missing_view: Dictionary = ctrl.get_resident_economy(99999)
	_assert_view_shape("CTRL_reserve_missing_query", missing_view)
	_assert_eq("CTRL_reserve_missing_can_set_false", bool(missing_view.get("can_set_reserve", true)), false)
	var missing_set: Dictionary = ctrl.set_resident_reserve(99999, 2)
	_assert_eq("CTRL_reserve_missing_set_rejected", bool(missing_set.get("ok", true)), false)
	_assert_true("CTRL_reserve_missing_set_reason", str(missing_set.get("reason", "")).length() > 0)
	_assert_eq("CTRL_reserve_missing_set_state_unchanged", ctrl.economy_state, state_after_set2)
	_assert_eq("CTRL_reserve_missing_set_gold_unchanged", int(ctrl.resources["gold"]), gold_after_set2)

	var set4: Dictionary = ctrl.set_resident_reserve(1, 4)
	_assert_eq("CTRL_reserve_set4_ok", bool(set4.get("ok", false)), true)
	_assert_wallet("CTRL_reserve_set4_wallet", ctrl.economy_state, 1, 0, 0, 0, 4)
	_assert_eq("CTRL_reserve_set4_gold_unchanged", int(ctrl.resources["gold"]), 30)
	_assert_eq("CTRL_reserve_set4_ration_unchanged", int(ctrl.resources["ration"]), 5)
	_assert_eq("CTRL_reserve_set4_query_reserve4", int(ctrl.get_resident_economy(1).get("reserve", -1)), 4)
	var set0: Dictionary = ctrl.set_resident_reserve(1, 0)
	_assert_eq("CTRL_reserve_set0_ok", bool(set0.get("ok", false)), true)
	_assert_eq("CTRL_reserve_set0_wallet_balance0", _wallet_balance(ctrl.economy_state, 1), 0)
	_assert_eq("CTRL_reserve_set0_wallet_reserve0", _wallet_reserve(ctrl.economy_state, 1), 0)
	_assert_eq("CTRL_reserve_set0_gold_unchanged", int(ctrl.resources["gold"]), 30)
	_assert_eq("CTRL_reserve_set0_total_conserved", _ctrl_total_money(ctrl), 30)
	ctrl.queue_free()
	await get_tree().process_frame

	# Real outpost resident cannot set reserve.
	var co: Node = _make_ctrl(packed)
	co.time_scale = 0.0
	co.hud_layer.visible = false
	co.resources["wood"] = 500
	co.resources["stone"] = 500
	co.resources["food"] = 500
	co.resources["water"] = 500
	co.resources["gold"] = 500
	co.noble_rank_index = 2
	Diplomacy.mark_met(co.diplomacy_state, "ridge", 1, false)
	var out_a: Node2D = co._spawn_villager("分镇甲", co.get_town_center_pos(), "industrious", 0, 0, "green_thumb")
	var out_b: Node2D = co._spawn_villager("分镇乙", co.get_town_center_pos(), "sweet_tooth", 0, 0, "artisan")
	var out_res: Dictionary = co.found_outpost("北境分镇", "farm_outpost", [int(out_a.resident_id), int(out_b.resident_id)])
	_assert_eq("CTRL_reserve_outpost_founded", bool(out_res.get("ok", false)), true, str(out_res))
	if bool(out_res.get("ok", false)):
		var out_rid: int = int(((co.outpost_state.get("residents", []) as Array)[0] as Dictionary)["resident_id"])
		var out_view: Dictionary = co.get_resident_economy(out_rid)
		_assert_view_shape("CTRL_reserve_outpost_query", out_view)
		_assert_eq("CTRL_reserve_outpost_can_set_false", bool(out_view.get("can_set_reserve", true)), false)
		_assert_eq("CTRL_reserve_outpost_reserve0", int(out_view.get("reserve", -1)), 0)
		var out_state: Dictionary = co.economy_state.duplicate(true)
		var out_gold: int = int(co.resources["gold"])
		var out_ration: int = int(co.resources["ration"])
		var out_set: Dictionary = co.set_resident_reserve(out_rid, 2)
		_assert_eq("CTRL_reserve_outpost_set_rejected", bool(out_set.get("ok", true)), false)
		_assert_true("CTRL_reserve_outpost_set_reason", str(out_set.get("reason", "")).length() > 0)
		_assert_eq("CTRL_reserve_outpost_set_state_unchanged", co.economy_state, out_state)
		_assert_eq("CTRL_reserve_outpost_set_gold_unchanged", int(co.resources["gold"]), out_gold)
		_assert_eq("CTRL_reserve_outpost_set_ration_unchanged", int(co.resources["ration"]), out_ration)
	co.queue_free()
	await get_tree().process_frame

	# Same-household reserves combine, block bread, then allow one loaf after enough balance; save/load preserves them.
	var ctrl_f: Node = _setup_economy_ctrl(packed, 40, 5, 1)
	var f1: Node2D = ctrl_f.get_villager_by_resident_id(1)
	var f2: Node2D = ctrl_f.get_villager_by_resident_id(2)
	_assert_true("CTRL_reserve_family_setup_v1v2", f1 != null and f2 != null)
	if f1 == null or f2 == null:
		ctrl_f.queue_free()
		await get_tree().process_frame
		return
	_prepare_resident(f1, "industrious", "green_thumb")
	_prepare_resident(f2, "sweet_tooth", "artisan")
	var farm_bid_f: int = ctrl_f._spawn_building("farm", Vector2i(4, 2), true)
	var bakery_bid_f: int = ctrl_f._spawn_building("bakery", Vector2i(6, 2), true)
	_assert_true("CTRL_reserve_family_buildings_spawned", farm_bid_f != -1 and bakery_bid_f != -1)
	_assert_eq("CTRL_reserve_family_assign1", bool(ctrl_f.assign_villager_to_building(1, farm_bid_f, true).get("ok", false)), true)
	_assert_eq("CTRL_reserve_family_assign2", bool(ctrl_f.assign_villager_to_building(2, bakery_bid_f, true).get("ok", false)), true)
	var fam_f: Dictionary = ctrl_f.family_state
	fam_f["partners"] = {"1": 2, "2": 1}
	ctrl_f.family_state = fam_f
	_assert_eq("CTRL_reserve_family_open_farm", bool(ctrl_f.open_resident_business(1).get("ok", false)), true)
	_assert_eq("CTRL_reserve_family_open_bakery", bool(ctrl_f.open_resident_business(2).get("ok", false)), true)
	_assert_eq("CTRL_reserve_family_gold20_after_opens", int(ctrl_f.resources["gold"]), 20)
	_assert_eq("CTRL_reserve_family_set_r1_2", bool(ctrl_f.set_resident_reserve(1, 2).get("ok", false)), true)
	_assert_eq("CTRL_reserve_family_set_r2_2", bool(ctrl_f.set_resident_reserve(2, 2).get("ok", false)), true)
	_assert_eq("CTRL_reserve_family_set_gold20_unchanged", int(ctrl_f.resources["gold"]), 20)
	_assert_eq("CTRL_reserve_family_set_ration5_unchanged", int(ctrl_f.resources["ration"]), 5)
	_assert_eq("CTRL_reserve_family_set_total_conserved", _ctrl_total_money(ctrl_f), 40)
	var qr1: Dictionary = ctrl_f.get_resident_economy(1)
	var qr2: Dictionary = ctrl_f.get_resident_economy(2)
	_assert_view_shape("CTRL_reserve_family_day1_query1", qr1)
	_assert_view_shape("CTRL_reserve_family_day1_query2", qr2)
	_assert_eq("CTRL_reserve_family_day1_r1_reserve2", int(qr1.get("reserve", -1)), 2)
	_assert_eq("CTRL_reserve_family_day1_r2_reserve2", int(qr2.get("reserve", -1)), 2)
	_assert_eq("CTRL_reserve_family_day1_r1_house_reserve4", int(qr1.get("house_reserve", -1)), 4)
	_assert_eq("CTRL_reserve_family_day1_r2_house_reserve4", int(qr2.get("house_reserve", -1)), 4)
	_assert_eq("CTRL_reserve_family_day1_house_balance0", int(qr1.get("house_balance", -1)), 0)
	_assert_eq("CTRL_reserve_family_day1_available0", int(qr1.get("available", -1)), 0)

	_assert_eq("CTRL_reserve_family_day2_changed", _advance_to_day(ctrl_f, 2), true)
	_assert_wallet("CTRL_reserve_family_day2_wallet1", ctrl_f.economy_state, 1, 2, 2, 0, 2)
	_assert_wallet("CTRL_reserve_family_day2_wallet2", ctrl_f.economy_state, 2, 2, 2, 0, 2)
	_assert_eq("CTRL_reserve_family_day2_gold20_unchanged", int(ctrl_f.resources["gold"]), 20)
	_assert_eq("CTRL_reserve_family_day2_ration5_unchanged", int(ctrl_f.resources["ration"]), 5)
	_assert_eq("CTRL_reserve_family_day2_bakery_sales0", int(((ctrl_f.economy_state["firms"] as Dictionary)[BAKERY_KEY] as Dictionary).get("sales", -1)), 0)
	_assert_eq("CTRL_reserve_family_day2_total_conserved", _ctrl_total_money(ctrl_f), 40)
	var qd2: Dictionary = ctrl_f.get_resident_economy(1)
	_assert_view_shape("CTRL_reserve_family_day2_query", qd2)
	_assert_eq("CTRL_reserve_family_day2_house_reserve4", int(qd2.get("house_reserve", -1)), 4)
	_assert_eq("CTRL_reserve_family_day2_house_balance4", int(qd2.get("house_balance", -1)), 4)
	_assert_eq("CTRL_reserve_family_day2_available0", int(qd2.get("available", -1)), 0)

	_assert_eq("CTRL_reserve_family_day3_changed", _advance_to_day(ctrl_f, 3), true)
	_assert_wallet("CTRL_reserve_family_day3_wallet1", ctrl_f.economy_state, 1, 2, 4, 2, 2)
	_assert_wallet("CTRL_reserve_family_day3_wallet2", ctrl_f.economy_state, 2, 4, 4, 0, 2)
	_assert_ctrl_firm("CTRL_reserve_family_day3_farm", ctrl_f, FARM_KEY, 6, 10, 4, 0, 1, 3)
	_assert_ctrl_firm("CTRL_reserve_family_day3_bakery", ctrl_f, BAKERY_KEY, 7, 10, 4, 1, 2, 3)
	_assert_eq("CTRL_reserve_family_day3_gold21", int(ctrl_f.resources["gold"]), 21)
	_assert_eq("CTRL_reserve_family_day3_ration4", int(ctrl_f.resources["ration"]), 4)
	_assert_eq("CTRL_reserve_family_day3_total_conserved", _ctrl_total_money(ctrl_f), 40)
	var qr3_1: Dictionary = ctrl_f.get_resident_economy(1)
	var qr3_2: Dictionary = ctrl_f.get_resident_economy(2)
	_assert_eq("CTRL_reserve_family_day3_q1_house_reserve4", int(qr3_1.get("house_reserve", -1)), 4)
	_assert_eq("CTRL_reserve_family_day3_q1_house_balance6", int(qr3_1.get("house_balance", -1)), 6)
	_assert_eq("CTRL_reserve_family_day3_q1_available2", int(qr3_1.get("available", -1)), 2)
	_assert_eq("CTRL_reserve_family_day3_q2_house_reserve4", int(qr3_2.get("house_reserve", -1)), 4)
	_assert_eq("CTRL_reserve_family_day3_q2_house_balance6", int(qr3_2.get("house_balance", -1)), 6)
	_assert_eq("CTRL_reserve_family_day3_q2_available2", int(qr3_2.get("available", -1)), 2)

	var save_reserves: Dictionary = _roundtrip_save(ctrl_f)
	var saved_exts: Dictionary = save_reserves.get("extensions", {}) as Dictionary
	var saved_eco_r: Dictionary = saved_exts.get("town_economy", {}) as Dictionary
	var saved_wallets_r: Dictionary = saved_eco_r.get("wallets", {}) as Dictionary
	_assert_eq("CTRL_reserve_family_saved_r1_reserve", int(((saved_wallets_r.get("1", {}) as Dictionary)).get("reserve", -1)), 2)
	_assert_eq("CTRL_reserve_family_saved_r2_reserve", int(((saved_wallets_r.get("2", {}) as Dictionary)).get("reserve", -1)), 2)
	ctrl_f.queue_free()
	await get_tree().process_frame

	var ctrl_fr: Node = _make_ctrl(packed, save_reserves)
	ctrl_fr.time_scale = 0.0
	ctrl_fr.hud_layer.visible = false
	_assert_ctrl_state_shape("CTRL_reserve_family_reload_state_shape", ctrl_fr)
	_assert_eq("CTRL_reserve_family_reload_days3", int(ctrl_fr.total_days_survived), 3)
	_assert_eq("CTRL_reserve_family_reload_gold21", int(ctrl_fr.resources["gold"]), 21)
	_assert_eq("CTRL_reserve_family_reload_ration4", int(ctrl_fr.resources["ration"]), 4)
	_assert_wallet("CTRL_reserve_family_reload_wallet1", ctrl_fr.economy_state, 1, 2, 4, 2, 2)
	_assert_wallet("CTRL_reserve_family_reload_wallet2", ctrl_fr.economy_state, 2, 4, 4, 0, 2)
	var qrl1: Dictionary = ctrl_fr.get_resident_economy(1)
	var qrl2: Dictionary = ctrl_fr.get_resident_economy(2)
	_assert_view_shape("CTRL_reserve_family_reload_query1", qrl1)
	_assert_view_shape("CTRL_reserve_family_reload_query2", qrl2)
	_assert_eq("CTRL_reserve_family_reload_q1_reserve2", int(qrl1.get("reserve", -1)), 2)
	_assert_eq("CTRL_reserve_family_reload_q1_house_reserve4", int(qrl1.get("house_reserve", -1)), 4)
	_assert_eq("CTRL_reserve_family_reload_q1_house_balance6", int(qrl1.get("house_balance", -1)), 6)
	_assert_eq("CTRL_reserve_family_reload_q1_available2", int(qrl1.get("available", -1)), 2)
	_assert_eq("CTRL_reserve_family_reload_q2_reserve2", int(qrl2.get("reserve", -1)), 2)
	_assert_eq("CTRL_reserve_family_reload_q2_house_reserve4", int(qrl2.get("house_reserve", -1)), 4)
	_assert_eq("CTRL_reserve_family_reload_q2_house_balance6", int(qrl2.get("house_balance", -1)), 6)
	_assert_eq("CTRL_reserve_family_reload_q2_available2", int(qrl2.get("available", -1)), 2)
	_assert_eq("CTRL_reserve_family_reload_same_day_no_settle", _advance_to_day(ctrl_fr, 3), false)
	_assert_eq("CTRL_reserve_family_reload_day4_changed", _advance_to_day(ctrl_fr, 4), true)
	_assert_wallet("CTRL_reserve_family_reload_day4_wallet1", ctrl_fr.economy_state, 1, 2, 6, 4, 2)
	_assert_wallet("CTRL_reserve_family_reload_day4_wallet2", ctrl_fr.economy_state, 2, 6, 6, 0, 2)
	_assert_ctrl_firm("CTRL_reserve_family_reload_day4_farm", ctrl_fr, FARM_KEY, 4, 10, 6, 0, 1, 4)
	_assert_ctrl_firm("CTRL_reserve_family_reload_day4_bakery", ctrl_fr, BAKERY_KEY, 6, 10, 6, 2, 2, 4)
	_assert_eq("CTRL_reserve_family_reload_day4_gold22", int(ctrl_fr.resources["gold"]), 22)
	_assert_eq("CTRL_reserve_family_reload_day4_ration3", int(ctrl_fr.resources["ration"]), 3)
	_assert_eq("CTRL_reserve_family_reload_day4_total_conserved", _ctrl_total_money(ctrl_fr), 40)
	var qr4: Dictionary = ctrl_fr.get_resident_economy(1)
	_assert_view_shape("CTRL_reserve_family_reload_day4_query", qr4)
	_assert_eq("CTRL_reserve_family_reload_day4_house_balance8", int(qr4.get("house_balance", -1)), 8)
	_assert_eq("CTRL_reserve_family_reload_day4_available4", int(qr4.get("available", -1)), 4)
	ctrl_fr.queue_free()
	await get_tree().process_frame
