# Usage: godot --headless --path game res://tests/test_town_journal_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies the 1280x720 HUD "镇务" entry, J/button open guards, full-screen modal / mouse
# blocking / Esc close, four tabs that fit the card (post, memories, classroom, advisor desk),
# live-data newspaper publication, family memory backfill, frozen teaching answer, and saved archive.
extends Node

const InputOps = preload("res://scripts/controller/input.gd")
const LedgerApi = preload("res://modules/finance/ledger_api.gd")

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
	await get_tree().process_frame
	await get_tree().process_frame

	# 1. HUD entry is present and reachable at the configured 1280x720 viewport.
	var vp_size: Vector2 = c0.get_viewport().get_visible_rect().size
	var cfg_w: int = int(ProjectSettings.get_setting("display/window/size/viewport_width"))
	var cfg_h: int = int(ProjectSettings.get_setting("display/window/size/viewport_height"))
	_assert_true("JOURNAL_project_viewport_1280x720", cfg_w == 1280 and cfg_h == 720, "%dx%d" % [cfg_w, cfg_h])
	var journal_btn: Button = c0.find_child("TownJournalButton", true, false) as Button
	_assert_true("JOURNAL_hud_button_exists", journal_btn != null)
	if journal_btn != null:
		var rect: Rect2 = journal_btn.get_global_rect()
		_assert_true("JOURNAL_hud_button_reachable", journal_btn.is_visible_in_tree() and rect.position.y >= vp_size.y - 80.0 and rect.end.x <= vp_size.x and rect.end.y <= vp_size.y, "%s vp=%s" % [str(rect), str(vp_size)])

	# 2. Seed real ledger rows and one household memory before opening.
	var today: int = int(c0.total_days_survived)
	var sale: Dictionary = LedgerApi.record_committed_entry(c0.finance_ledger, {
		"request_id": "journal_sale_1", "day": today, "buyer": "caravan_market", "seller": "town",
		"item_id": "wood", "qty": 4, "unit": "批", "unit_price": 5.0, "total": 20, "fee": 0,
	})
	var buy: Dictionary = LedgerApi.record_committed_entry(c0.finance_ledger, {
		"request_id": "journal_buy_1", "day": today, "buyer": "town", "seller": "caravan_market",
		"item_id": "food", "qty": 2, "unit": "批", "unit_price": 5.0, "total": 10, "fee": 0,
	})
	Households.append_memory(c0.family_state, 1, 3, "friend", 2, "小雪")

	# 3. Open through the real button signal.
	if journal_btn != null:
		journal_btn.pressed.emit()
	await get_tree().process_frame
	var journal: Variant = c0.get_meta("town_journal_modal", null)
	_assert_true("JOURNAL_modal_built", journal != null)
	if journal == null:
		await _finish()
		return
	_assert_eq("JOURNAL_modal_opened_by_button", journal.is_open(), true)
	_assert_eq("JOURNAL_modal_blocks_mouse", journal.modal_root.mouse_filter, Control.MOUSE_FILTER_STOP)
	var screen: Rect2 = journal.modal_root.get_global_rect()
	_assert_true("JOURNAL_modal_fullscreen", screen.size.x >= vp_size.x - 1.0 and screen.size.y >= vp_size.y - 1.0, "%s vp=%s" % [str(screen), str(vp_size)])
	_assert_true("JOURNAL_card_fits_1280x720", journal.card.size.x <= 1280.0 and journal.card.size.y <= 720.0, str(journal.card.size))
	_assert_eq("JOURNAL_four_tabs", journal.tab_buttons.size(), 4)
	_assert_true("JOURNAL_advisor_tab_present", str(journal.tab_buttons[3].text).contains("镇务顾问"))
	var content_panel: Control = journal.content_by_tab[0].get_parent().get_parent() as Control
	for i in range(4):
		journal.switch_tab(i)
		await get_tree().process_frame
		var page: Control = journal.content_by_tab[i]
		var page_rect: Rect2 = page.get_global_rect()
		_assert_true("JOURNAL_tab_%d_visible" % i, page.is_visible_in_tree())
		_assert_true(
			"JOURNAL_tab_%d_fits_card" % i,
			content_panel.get_global_rect().encloses(page_rect) and journal.card.get_global_rect().encloses(page_rect),
			str(page_rect)
		)
	journal.switch_tab(0)
	await get_tree().process_frame

	# 4. World click while the modal is open must not reach the town.
	var cam_before: Vector2 = c0.camera.position
	var sel_before: int = int(c0.selected_building_id)
	InputOps._handle_world_click(c0, c0.get_town_center_pos())
	_assert_eq("JOURNAL_world_click_blocked_camera", c0.camera.position, cam_before)
	_assert_eq("JOURNAL_world_click_blocked_selection", int(c0.selected_building_id), sel_before)

	# 5. Memories tab backfills the real household memory with the agreed family ID.
	journal.switch_tab(1)
	journal.refresh_memory()
	var recent1: Array = c0.ai_memory_state["recent_by_rid"]["1"]
	var family_ok: bool = false
	for entry_v in recent1:
		if entry_v is Dictionary and str((entry_v as Dictionary).get("event_id", "")) == "family:1:3:friend:2":
			family_ok = true
	_assert_true("JOURNAL_family_memory_backfilled", family_ok)
	_assert_true("JOURNAL_memory_detail_lists_source", str(journal.mem_detail_lbl.text).contains("来源:family:1:3:friend:2"))

	# 6. Morning post publishes real facts once and reuses the exact archived text.
	journal.switch_tab(0)
	journal._publish_current_issue()
	var issue_no: int = int(c0.total_days_survived)
	var press: Dictionary = c0.ai_press_state
	_assert_true("JOURNAL_issue_cached", (press["issues"] as Dictionary).has(str(issue_no)))
	var facts_first: String = str((press["issues"] as Dictionary)[str(issue_no)]["facts_column"])
	var comment_first: String = str((press["issues"] as Dictionary)[str(issue_no)]["commentary_column"])
	var order_first: int = (press["issue_order"] as Array).size()
	_assert_true("JOURNAL_issue_uses_live_day", facts_first.contains("总第 %d 天" % issue_no))
	_assert_true("JOURNAL_issue_has_trade_source", facts_first.contains("TX-") or facts_first.contains("本期未收到"))
	_assert_true("JOURNAL_commentary_separate", comment_first.begins_with("[记者评论]"))
	journal._publish_current_issue()
	var facts_second: String = str((press["issues"] as Dictionary)[str(issue_no)]["facts_column"])
	var order_second: int = (press["issue_order"] as Array).size()
	_assert_eq("JOURNAL_reopen_exact_text", facts_second, facts_first)
	_assert_eq("JOURNAL_reopen_no_duplicate", order_second, order_first)
	journal._generate_biography()
	_assert_true("JOURNAL_biography_from_live_memory", str(journal.news_extra_lbl.text).contains("人物小传") and str(journal.news_extra_lbl.text).contains("成为好友"))

	# 7. Classroom computes from ledger, freezes the question version, and keeps opening cash unknown.
	journal.switch_tab(2)
	journal.refresh_teaching()
	_assert_eq("JOURNAL_report_ok", bool(journal._report_snapshot.get("ok", false)), true)
	_assert_eq("JOURNAL_report_profit_10", int(journal._report_snapshot.get("profit", 0)), 10)
	_assert_eq("JOURNAL_report_source_sale", str(journal._report_snapshot["source_tx_ids"][0]), str(sale["tx_id"]))
	_assert_eq("JOURNAL_report_source_buy", str(journal._report_snapshot["source_tx_ids"][1]), str(buy["tx_id"]))
	journal._on_teach_action()
	var frozen_ver: int = int(journal._lesson.get("report_version", 0))
	_assert_eq("JOURNAL_lesson_predict_stage", str(journal._lesson.get("stage", "")), "predict")
	_assert_true("JOURNAL_lesson_prompt_has_live_inputs", str(journal._lesson.get("prediction_prompt", "")).contains("交易净结余（现金口径） 10"))
	# Refresh the live report after opening the question; frozen lesson must not drift.
	LedgerApi.record_committed_entry(c0.finance_ledger, {
		"request_id": "journal_sale_2", "day": today, "buyer": "caravan_market", "seller": "town",
		"item_id": "wood", "qty": 1, "unit": "批", "unit_price": 5.0, "total": 5, "fee": 0,
	})
	journal.refresh_teaching()
	_assert_eq("JOURNAL_lesson_version_frozen", int(journal._lesson.get("report_version", 0)), frozen_ver)
	journal.teach_prediction_edit.text = "账面盈利但现金可能吃紧"
	journal._on_teach_action()
	_assert_eq("JOURNAL_lesson_revealed", str(journal._lesson.get("stage", "")), "revealed")
	_assert_true("JOURNAL_lesson_explanation_has_counterexample", str(journal._lesson.get("explanation", "")).contains("反例"))
	_assert_true("JOURNAL_lesson_refuses_ending_cash", str(journal._lesson.get("explanation", "")).contains("缺少期初现金"))

	# 8. Advisor tab accepts the formal panel content and cancels on close.
	journal.switch_tab(3)
	journal._build_advisor()
	_assert_eq("JOURNAL_advisor_build_called", journal._advisor_built, true)
	_assert_true("JOURNAL_advisor_uses_vbox", journal.advisor_box is VBoxContainer)
	_assert_true("JOURNAL_advisor_builds_content", journal.advisor_box.get_child_count() > 0)
	_assert_true(
		"JOURNAL_advisor_note_ready",
		not str(journal.advisor_note_lbl.text).is_empty()
			and not str(journal.advisor_note_lbl.text).contains("town_advisor")
			and not str(journal.advisor_note_lbl.text).contains("同组")
	)

	# 9. J toggles the panel; it must not stack over pause or another modal.
	var j := InputEventKey.new()
	j.keycode = KEY_J
	j.pressed = true
	c0._unhandled_input(j)
	_assert_eq("JOURNAL_j_closes", journal.is_open(), false)
	get_tree().paused = true
	c0._unhandled_input(j)
	_assert_eq("JOURNAL_j_blocked_while_paused", journal.is_open(), false)
	if journal_btn != null:
		journal_btn.pressed.emit()
	_assert_eq("JOURNAL_button_blocked_while_paused", journal.is_open(), false)
	get_tree().paused = false
	c0._toggle_tech_tree_modal()
	_assert_eq("JOURNAL_other_modal_open_for_guard", c0.tech_tree_modal.is_open(), true)
	c0._unhandled_input(j)
	_assert_eq("JOURNAL_j_blocked_by_other_modal", journal.is_open(), false)
	if journal_btn != null:
		journal_btn.pressed.emit()
	_assert_eq("JOURNAL_button_blocked_by_other_modal", journal.is_open(), false)
	c0._toggle_tech_tree_modal()
	_assert_eq("JOURNAL_other_modal_closed_for_guard", c0.tech_tree_modal.is_open(), false)
	c0._unhandled_input(j)
	_assert_eq("JOURNAL_j_opens", journal.is_open(), true)

	# 10. Esc closes only this panel and arms the same-frame click-through guard.
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	c0._unhandled_input(esc)
	_assert_eq("JOURNAL_esc_closes", journal.is_open(), false)
	_assert_eq("JOURNAL_advisor_cancel_called", journal._advisor_built, false)
	_assert_eq("JOURNAL_close_arms_click_guard", int(c0._modal_closed_frame), Engine.get_process_frames())

	# 11. The save payload keeps the issued text and family reflection exactly.
	# Full second-scene reload parity for these states lives in ai_news / ai_memory.
	var snap: Dictionary = JSON.parse_string(JSON.stringify(c0._build_save_dict())) as Dictionary
	var exts: Dictionary = snap.get("extensions", {}) if snap.get("extensions") is Dictionary else {}
	var press_snap: Dictionary = exts.get("ai_press", {}) if exts.get("ai_press") is Dictionary else {}
	_assert_true("JOURNAL_save_issue_kept", (press_snap.get("issues", {}) as Dictionary).has(str(issue_no)))
	_assert_eq("JOURNAL_save_text_exact", str((press_snap.get("issues", {}) as Dictionary)[str(issue_no)]["facts_column"]), facts_first)
	var mem_snap: Dictionary = exts.get("ai_memory", {}) if exts.get("ai_memory") is Dictionary else {}
	var recent_snap: Array = (mem_snap.get("recent_by_rid", {}) as Dictionary).get("1", [])
	var save_family_ok: bool = false
	for entry_v in recent_snap:
		if entry_v is Dictionary and str((entry_v as Dictionary).get("event_id", "")) == "family:1:3:friend:2":
			save_family_ok = true
	_assert_true("JOURNAL_save_family_event_kept", save_family_ok)
	c0.queue_free()
	await get_tree().process_frame
	await _finish()


func _finish() -> void:
	SfxManager.set_muted(true)
	SfxManager.stop_all()
	for _i in range(5):
		await get_tree().process_frame
	# Give the audio thread time to release stopped playbacks before ResourceCache clears.
	await get_tree().create_timer(0.2).timeout
	await get_tree().process_frame
	if _failures.is_empty():
		print("ALL_TOWN_JOURNAL_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
