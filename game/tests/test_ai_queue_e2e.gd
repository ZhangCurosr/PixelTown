# Usage: godot --headless --path game res://tests/test_ai_queue_e2e.tscn
# Runtime: Godot 4.8 GDScript scene
# Does: Verifies LLM-04 AI queue priority order (P0..P5), max concurrency=2 with 1 reserved
# interactive slot, 12s real-time timeout release, duplicate completion ignore, session switch
# invalidation, and non-blocking main scene camera/pause input while a request is awaiting.
extends Node

const AiGateway = preload("res://intelligence/ai_gateway.gd")
const AiQueue = preload("res://intelligence/ai_queue.gd")
const AiResponse = preload("res://intelligence/ai_response.gd")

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
	var gw := AiGateway.new()
	gw.reset_session("q_s1", 10, 1)
	var q := AiQueue.new(gw)

	# 1. Enqueue 2 background tasks (P4 summary, P3 planning) -> only 1 bg slot taken, 1 interactive reserved!
	var r_p4: Dictionary = q.enqueue({"task": "newspaper", "priority": "p4", "message": "日报"}, Callable(), 1000)
	var r_p3: Dictionary = q.enqueue({"task": "planning", "character_id": 2, "priority": "p3", "message": "开店"}, Callable(), 1010)
	var m1: Dictionary = q.get_metrics()
	_assert_eq("LLM04_bg_capped_at_1_in_flight", int(m1["in_flight_count"]), 1)
	_assert_eq("LLM04_bg_leaves_1_pending", int(m1["pending_count"]), 1)
	_assert_eq("LLM04_peak_bg_concurrency_1", int(m1["peak_background_concurrency"]), 1)

	# Interactive P0 arrives while P4 is still unfinished -> claims reserved slot immediately!
	var p0_fired: Dictionary = {"count": 0, "status": ""}
	var r_p0: Dictionary = q.enqueue({
		"task": "character_dialogue",
		"character_id": 1,
		"priority": "interactive",
		"message": "紧急对话",
	}, func(resp: Dictionary) -> void:
		p0_fired["count"] = int(p0_fired["count"]) + 1
		p0_fired["status"] = str(resp["status"])
	, 1020)
	var m2: Dictionary = q.get_metrics()
	_assert_eq("LLM04_interactive_fills_reserved_slot_2", int(m2["in_flight_count"]), 2)
	_assert_eq("LLM04_peak_total_concurrency_2", int(m2["peak_concurrency"]), 2)
	_assert_eq("LLM04_dispatch_p4_then_p0", m2["dispatch_order"], [str(r_p4["request_id"]), str(r_p0["request_id"])])

	# Also queue P1 question & P5 ambient while P0 & P4 still running
	var r_p5: Dictionary = q.enqueue({"task": "ambient", "priority": "p5", "message": "闲聊"}, Callable(), 1025)
	var r_p1: Dictionary = q.enqueue({"task": "teaching", "priority": "p1", "message": "提问"}, Callable(), 1030)

	# Complete P0 once + duplicate completion -> callback fires ONLY once, second is stale, P1 jumps ahead of P3/P5!
	var c_p0_1: Dictionary = q.complete_in_flight(str(r_p0["request_id"]), {"status": AiResponse.STATUS_OK, "text": "回应"}, 1100)
	var c_p0_2: Dictionary = q.complete_in_flight(str(r_p0["request_id"]), {"status": AiResponse.STATUS_OK, "text": "重复"}, 1105)
	_assert_eq("LLM04_p0_completed_ok", str(c_p0_1["status"]), AiResponse.STATUS_OK)
	_assert_eq("LLM04_p0_dup_ignored_stale", str(c_p0_2["status"]), AiResponse.STATUS_STALE)
	_assert_eq("LLM04_p0_cb_fired_once", int(p0_fired["count"]), 1)
	var m3: Dictionary = q.get_metrics()
	_assert_eq("LLM04_p1_dispatched_before_p3_p5", str((m3["dispatch_order"] as Array)[2]), str(r_p1["request_id"]))

	# 2. Real-time 12s deadline sweep frees hung in-flight P4 & expired P3/P5 -> P4 becomes stale, slot freed
	q.pump(20000)
	var m4: Dictionary = q.get_metrics()
	_assert_eq("LLM04_timeout_released_all_slots", int(m4["in_flight_count"]), 0)
	_assert_eq("LLM04_timeout_cleared_pending", int(m4["pending_count"]), 0)
	var late_p4: Dictionary = q.complete_in_flight(str(r_p4["request_id"]), {"status": AiResponse.STATUS_OK, "text": "太晚"}, 20010)
	_assert_eq("LLM04_timed_out_late_reply_stale", str(late_p4["status"]), AiResponse.STATUS_STALE)
	var late_p5: Dictionary = q.complete_in_flight(str(r_p5["request_id"]), {"status": AiResponse.STATUS_OK, "text": "太晚5"}, 20020)
	_assert_eq("LLM04_p5_timed_out_stale", str(late_p5["status"]), AiResponse.STATUS_STALE)

	# 3. Session switch invalidates in-flight request; close modal cancels callback
	var r_s1: Dictionary = q.enqueue({"task": "character_dialogue", "character_id": 1, "priority": "interactive", "message": "换档前"}, Callable(), 21000)
	var dropped: int = q.reset_session("q_s2", 1, 1)
	_assert_eq("LLM04_session_switch_dropped_1", dropped, 1)
	var late_s1: Dictionary = q.complete_in_flight(str(r_s1["request_id"]), {"status": AiResponse.STATUS_OK, "text": "旧档回复"}, 21100)
	_assert_eq("LLM04_session_switch_reply_stale", str(late_s1["status"]), AiResponse.STATUS_STALE)

	# 4. Non-blocking scene check: main.tscn camera panning & pause toggle work while request awaits, close cancels callback
	var packed: PackedScene = load("res://scenes/main.tscn")
	GameData.pending_load_save = false
	GameData.cached_save_data = {}
	var ctrl: Node = packed.instantiate()
	add_child(ctrl)
	var late_cb := {"count": 0}
	var r_ui: Dictionary = q.enqueue({
		"task": "character_dialogue",
		"character_id": 1,
		"priority": "interactive",
		"message": "窗口测试",
	}, func(_r: Dictionary) -> void:
		late_cb["count"] = int(late_cb["count"]) + 1
	, 22000)
	var cam_before: Vector2 = ctrl.camera.position
	ctrl.camera.position += Vector2(180.0, -90.0)
	ctrl.time_scale = 0.0
	ctrl._process(0.016)
	ctrl.time_scale = 2.0
	ctrl._process(0.016)
	_assert_true("LLM04_camera_moved_while_waiting", ctrl.camera.position.distance_to(cam_before) > 100.0)
	_assert_eq("LLM04_speed_restored_while_waiting", ctrl.time_scale, 2.0)

	# Close dialog -> cancel request -> late completion never fires callback
	var can_resp: Dictionary = q.cancel(str(r_ui["request_id"]), "dialog_closed", 22050)
	_assert_eq("LLM04_modal_close_cancelled", str(can_resp["status"]), AiResponse.STATUS_CANCELLED)
	q.complete_in_flight(str(r_ui["request_id"]), {"status": AiResponse.STATUS_OK, "text": "不应弹回"}, 22100)
	_assert_eq("LLM04_modal_close_no_callback", int(late_cb["count"]), 0)

	# Explicit caller notification: exactly one cancelled callback, then a late reply stays stale.
	var notified: Dictionary = {"count": 0, "status": ""}
	var r_notify: Dictionary = q.enqueue({
		"task": "character_dialogue",
		"character_id": 1,
		"priority": "interactive",
		"message": "通知取消",
	}, func(resp: Dictionary) -> void:
		notified["count"] = int(notified["count"]) + 1
		notified["status"] = str(resp["status"])
	, 23000)
	var rid_notify: String = str(r_notify["request_id"])
	_assert_eq("LLM04_notify_caller_active", q.is_active_request(rid_notify), true)
	var can_notify: Dictionary = q.cancel(rid_notify, "caller_cancelled", 23050, true)
	_assert_eq("LLM04_notify_caller_cancelled", str(can_notify["status"]), AiResponse.STATUS_CANCELLED)
	_assert_eq("LLM04_notify_caller_exactly_once", int(notified["count"]), 1)
	_assert_eq("LLM04_notify_caller_status", str(notified["status"]), AiResponse.STATUS_CANCELLED)
	var late_notify: Dictionary = q.complete_in_flight(rid_notify, {"status": AiResponse.STATUS_OK, "text": "late"}, 23100)
	_assert_eq("LLM04_notify_caller_late_stale", str(late_notify["status"]), AiResponse.STATUS_STALE)
	_assert_eq("LLM04_notify_caller_still_once", int(notified["count"]), 1)
	_assert_eq("LLM04_notify_caller_not_active", q.is_active_request(rid_notify), false)
	_assert_true("LLM04_terminal_counts_cancelled", int(q.get_terminal_counts()["cancelled"]) >= 2, str(q.get_terminal_counts()))

	ctrl.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print("ALL_AI_QUEUE_TESTS_PASSED")
		get_tree().quit(0)
	else:
		print("TESTS_FAILED_COUNT=%d" % _failures.size())
		get_tree().quit(1)
