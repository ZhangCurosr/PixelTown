# Usage: godot --headless --path game res://tests/test_ai_news_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-11 Frontier Morning Post (public event selection, yield-up revenue-down
# relative % and raw values, missing financial report omits profit, facts/commentary separation,
# cached issue_no non-re-request offline parity, biographies, town chronicle reuse, and archive size).
extends Node

const NewspaperTask = preload("res://intelligence/tasks/newspaper.gd")
const ReflectionTask = preload("res://intelligence/tasks/reflection.gd")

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
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var c0: Node = packed.instantiate()
	add_child(c0)
	c0.time_scale = 0.0

	# 1. Harvest up +50% (1000->1500) while revenue drops -10% (3000->2700), WITHOUT financial report
	var call_counter := {"count": 0}
	var comment_fn := func(_p: Dictionary) -> String:
		call_counter["count"] = int(call_counter["count"]) + 1
		return "丰收导致粮价回落，仍需警惕现金流波动。"
	var facts_in := {
		"day": 15,
		"season_name": "秋季",
		"town_name": "无尽边境镇",
		"financial_report_available": false,
		"market_metrics": {
			"item_name": "金穗麦",
			"prev_yield": 1000,
			"cur_yield": 1500,
			"prev_revenue": 3000,
			"cur_revenue": 2700,
			"source_tx_ids": ["TX-000012"],
		},
		"events": [
			{"source_id": "evt_pub_harvest", "audience": "public", "summary": "秋季小麦增产入仓"},
			{"source_id": "evt_priv_secret", "audience": "private", "summary": "老林的私人密谈"},
		],
	}

	var iss1 := NewspaperTask.publish_or_get_issue(c0.ai_press_state, 1, facts_in, comment_fn)
	_assert_eq("LLM11_issue1_ok", bool(iss1["ok"]), true)
	_assert_eq("LLM11_model_called_once", int(call_counter["count"]), 1)
	_assert_true("LLM11_facts_has_raw_and_rel", str(iss1["facts_column"]).contains("1000→1500") and str(iss1["facts_column"]).contains("+50.0%") and str(iss1["facts_column"]).contains("3000→2700") and str(iss1["facts_column"]).contains("-10.0%"))
	_assert_eq("LLM11_private_event_excluded", str(iss1["facts_column"]).contains("私人密谈"), false)
	_assert_eq("LLM11_missing_fin_no_profit_published", bool(iss1["profit_published"]), false)
	_assert_true("LLM11_missing_fin_notice", str(iss1["facts_column"]).contains("暂不刊登利润"))
	_assert_true("LLM11_commentary_separated_labeled", str(iss1["commentary_column"]).begins_with("[记者评论]"))

	# Re-open same issue_no -> MUST NOT re-request model, returns exact same text!
	var iss1_reopen := NewspaperTask.publish_or_get_issue(c0.ai_press_state, 1, facts_in, comment_fn)
	_assert_eq("LLM11_reopen_no_second_model_call", int(call_counter["count"]), 1)
	_assert_eq("LLM11_reopen_reused_flag", bool(iss1_reopen["reused_archive"]), true)
	_assert_eq("LLM11_reopen_text_identical", str(iss1_reopen["facts_column"]), str(iss1["facts_column"]))

	# 2. Biography & Town Chronicle reuse published issues cleanly
	ReflectionTask.record_experience(c0.ai_memory_state, 1, "阿木", {
		"event_id": "evt_bridge_01", "day": 6, "witnessed": true, "source_type": "firsthand", "source_id": "evt_bridge_01", "important": true, "summary": "修建首座石桥",
	})
	var bio := NewspaperTask.compile_biography(c0.ai_press_state, 1, "阿木", c0.ai_memory_state, c0.family_state)
	_assert_true("LLM11_bio_includes_actual_exp", str(bio["text"]).contains("修建首座石桥"))
	c0.history_state["entries"] = [{"source_key": "landmark:lm_1", "kind": "landmark", "source_id": "lm_1", "day": 4, "summary": "发现古驿站"}]
	var chron := NewspaperTask.compile_town_chronicle(c0.ai_press_state, c0.history_state)
	_assert_eq("LLM11_chronicle_reuses_issue_1", chron["reused_issue_nos"], [1])
	_assert_true("LLM11_chronicle_contains_history", str(chron["text"]).contains("发现古驿站"))

	# 2a. Acceptance sample: yield 100->120 (+20%), revenue 500->480 (-4%).
	var sample_facts := {
		"day": 14,
		"season_name": "秋季",
		"financial_report_available": false,
		"market_metrics": {
			"item_name": "金穗麦",
			"prev_yield": 100,
			"cur_yield": 120,
			"prev_revenue": 500,
			"cur_revenue": 480,
		},
	}
	var iss_sample := NewspaperTask.publish_or_get_issue(c0.ai_press_state, 4, sample_facts)
	_assert_true("LLM11_sample_yield_plus20", str(iss_sample["facts_column"]).contains("100→120（+20.0%）"))
	_assert_true("LLM11_sample_revenue_minus4", str(iss_sample["facts_column"]).contains("500→480 金币（-4.0%）"))

	# 2b. Zero baseline MUST report absolute change only (no fake +12000%).
	var zero_facts := {
		"day": 16,
		"season_name": "秋季",
		"town_name": "无尽边境镇",
		"financial_report_available": false,
		"market_metrics": {
			"item_name": "金穗麦",
			"prev_yield": 0,
			"cur_yield": 120,
			"prev_revenue": 0,
			"cur_revenue": 480,
			"source_tx_ids": ["TX-000013"],
		},
	}
	var iss_zero := NewspaperTask.publish_or_get_issue(c0.ai_press_state, 2, zero_facts)
	_assert_true("LLM11_zero_baseline_absolute_yield", str(iss_zero["facts_column"]).contains("0→120") and str(iss_zero["facts_column"]).contains("仅报绝对变化 +120") and not str(iss_zero["facts_column"]).contains("12000"))
	_assert_true("LLM11_zero_baseline_absolute_revenue", str(iss_zero["facts_column"]).contains("0→480") and str(iss_zero["facts_column"]).contains("仅报绝对变化 +480") and not str(iss_zero["facts_column"]).contains("48000"))
	_assert_true("LLM11_zero_baseline_no_percent", not str(iss_zero["facts_column"]).contains("+100.0%") and not str(iss_zero["facts_column"]).contains("%"))

	# 2c. Missing trade records must say unknown instead of implying zero.
	var missing_facts := {"day": 17, "season_name": "冬季", "financial_report_available": false}
	var iss_missing := NewspaperTask.publish_or_get_issue(c0.ai_press_state, 3, missing_facts)
	_assert_true("LLM11_missing_trade_metrics_unknown", str(iss_missing["facts_column"]).contains("本期未收到产量与成交记录") and str(iss_missing["facts_column"]).contains("未知"))

	# 3. Long-term archive volume check (simulate 30 issues -> capped at 24 & stays well under 64 KiB Web budget!)
	for extra_i in range(2, 32):
		NewspaperTask.publish_or_get_issue(c0.ai_press_state, extra_i, facts_in)
	var arch_bytes: int = NewspaperTask.estimate_archive_bytes(c0.ai_press_state)
	print("LLM11_ARCHIVE_BYTES | issues_kept=%d | bytes=%d" % [(c0.ai_press_state["issue_order"] as Array).size(), arch_bytes])
	_assert_eq("LLM11_issues_capped_at_24", (c0.ai_press_state["issue_order"] as Array).size(), NewspaperTask.ARCHIVE_ISSUES_CAP)
	_assert_true("LLM11_archive_under_32kib", arch_bytes < 32768, "bytes=%d" % arch_bytes)

	# 4. Save & reload offline -> read old archived issue #10 -> identical text without re-request!
	var iss10_pre: Dictionary = NewspaperTask.publish_or_get_issue(c0.ai_press_state, 10, facts_in)
	var snap11: Dictionary = JSON.parse_string(JSON.stringify(c0._build_save_dict())) as Dictionary
	c0.queue_free()
	await get_tree().process_frame

	GameData.cached_save_data = snap11
	GameData.pending_load_save = true
	var c_rel: Node = packed.instantiate()
	add_child(c_rel)
	GameData.pending_load_save = false
	c_rel.time_scale = 0.0
	var iss10_offline := NewspaperTask.publish_or_get_issue(c_rel.ai_press_state, 10, {}, comment_fn)
	_assert_eq("LLM11_offline_reload_no_model_call", int(call_counter["count"]), 1)
	_assert_eq("LLM11_offline_reload_exact_text", str(iss10_offline["facts_column"]), str(iss10_pre["facts_column"]))
	_assert_eq("LLM11_offline_reload_exact_commentary", str(iss10_offline["commentary_column"]), str(iss10_pre["commentary_column"]))

	c_rel.queue_free()
	await get_tree().process_frame

	SfxManager.set_muted(true)
	SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame
	if _failures.is_empty():
		print("ALL_AI_NEWS_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
