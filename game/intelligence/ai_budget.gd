## Godot 4.5+ · res://tests/test_ai_budget_e2e.tscn
## Real-wall-clock hourly request budget (100/hr default + per-task limits, unaffected by 3x game speed).
## Every real attempt, retry, and fallback model switch consumes budget.
extends RefCounted

const WINDOW_MSEC: int = 3600000
const DEFAULT_HOURLY_TOTAL_CAP: int = 100

const DEFAULT_TASK_CAPS: Dictionary = {
	"character_dialogue": 40,
	"dialogue": 40,
	"planning": 15,
	"story": 10,
	"diplomacy": 10,
	"enterprise": 10,
	"teaching": 15,
	"newspaper": 5,
	"summary": 5,
	"ambient": 5,
}

var hourly_total_cap: int = DEFAULT_HOURLY_TOTAL_CAP
var task_caps: Dictionary = DEFAULT_TASK_CAPS.duplicate()
var tier_id: String = "free_100"

var _total_timestamps: Array[int] = []
var _task_timestamps: Dictionary = {} # canonical task -> Array[int]


func set_tier_limits(p_tier: String) -> void:
	tier_id = p_tier
	if p_tier == "offline":
		hourly_total_cap = 0
	elif p_tier == "conservative_30":
		hourly_total_cap = 30
	else:
		hourly_total_cap = DEFAULT_HOURLY_TOTAL_CAP


static func _canonical_task(task: String) -> String:
	match task:
		"dialogue": return "character_dialogue"
		"summary": return "newspaper"
		"enterprise": return "diplomacy"
		_: return task


func _prune(now_msec: int) -> void:
	var cutoff: int = now_msec - WINDOW_MSEC
	while not _total_timestamps.is_empty() and _total_timestamps[0] <= cutoff:
		_total_timestamps.pop_front()
	for tk in _task_timestamps.keys():
		var arr: Array = _task_timestamps[tk]
		while not arr.is_empty() and int(arr[0]) <= cutoff:
			arr.pop_front()


## Checks real-clock hourly total & per-category allowance (completely invariant to game time_scale).
func can_consume(task: String, now_msec: int = -1, override_task_cap: bool = false) -> Dictionary:
	var t_ms: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	_prune(t_ms)
	if hourly_total_cap <= 0:
		return {"ok": false, "reason": "tier_disabled_or_zero_cap", "used_total": _total_timestamps.size(), "cap_total": hourly_total_cap}
	if _total_timestamps.size() >= hourly_total_cap:
		return {"ok": false, "reason": "hourly_total_limit_reached", "used_total": _total_timestamps.size(), "cap_total": hourly_total_cap}
	var ctask: String = _canonical_task(task)
	var t_arr: Array = _task_timestamps.get(ctask, [])
	var t_cap: int = int(task_caps.get(ctask, hourly_total_cap))
	if not override_task_cap and t_arr.size() >= t_cap:
		return {"ok": false, "reason": "hourly_task_limit_reached", "task": ctask, "used_task": t_arr.size(), "cap_task": t_cap}
	return {
		"ok": true,
		"reason": "",
		"used_total": _total_timestamps.size(),
		"cap_total": hourly_total_cap,
		"used_task": t_arr.size(),
		"cap_task": t_cap,
	}


## Consumes 1 unit of real-clock hourly quota (must be called on every real dispatch & retry).
func record_attempt(task: String, now_msec: int = -1, override_task_cap: bool = false) -> Dictionary:
	var t_ms: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	var chk: Dictionary = can_consume(task, t_ms, override_task_cap)
	if not bool(chk.get("ok", false)):
		return chk
	var ctask: String = _canonical_task(task)
	_total_timestamps.append(t_ms)
	var t_arr: Array = _task_timestamps.get(ctask, [])
	t_arr.append(t_ms)
	_task_timestamps[ctask] = t_arr
	return {
		"ok": true,
		"reason": "",
		"used_total": _total_timestamps.size(),
		"remaining_total": maxi(0, hourly_total_cap - _total_timestamps.size()),
		"used_task": t_arr.size(),
		"remaining_task": maxi(0, int(task_caps.get(ctask, hourly_total_cap)) - t_arr.size()),
	}


func get_snapshot(now_msec: int = -1) -> Dictionary:
	var t_ms: int = now_msec if now_msec >= 0 else Time.get_ticks_msec()
	_prune(t_ms)
	return {
		"tier_id": tier_id,
		"hourly_total_cap": hourly_total_cap,
		"used_total": _total_timestamps.size(),
		"remaining_total": maxi(0, hourly_total_cap - _total_timestamps.size()),
	}
