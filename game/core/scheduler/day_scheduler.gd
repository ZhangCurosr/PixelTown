## Godot 4.5+ · res://tests/test_events_e2e.tscn
## Pure daily settlement scheduler. Callers register ordered phase callbacks; core never imports gameplay.
## No scene, UI, storage or module dependencies.
extends RefCounted

const DEFAULT_PHASE_ORDER: Array[String] = [
	"pending_rewards",
	"outpost_arrivals",
	"diplomacy_treaty",
	"outpost_daily",
	"families",
	"festivals",
	"followup_events",
	"diplomacy_letters",
	"periodic_events",
	"resident_life",
	"town_economy",
]

var _phases: Array[Dictionary] = []


## Registers an ordered daily settlement phase callback: cb(cur_day: int, results: Dictionary) -> Variant.
func register_phase(phase_id: String, cb: Callable) -> void:
	if phase_id.is_empty() or not cb.is_valid():
		return
	for i in range(_phases.size()):
		if str(_phases[i]["id"]) == phase_id:
			_phases[i]["cb"] = cb
			return
	_phases.append({"id": phase_id, "cb": cb})


## Returns registered phase IDs in execution order.
func get_registered_order() -> Array[String]:
	var out: Array[String] = []
	for entry in _phases:
		out.append(str(entry["id"]))
	return out


## Runs all registered phases once when cur_day > last_day; deduplicates repeat calls for the same day.
func run_day(last_day: int, cur_day: int) -> Dictionary:
	if cur_day <= last_day:
		return {
			"settled": false,
			"last_day": last_day,
			"results": {},
			"order": [],
		}
	var results: Dictionary = {}
	var executed_order: Array[String] = []
	for entry in _phases:
		var pid: String = str(entry["id"])
		var cb: Callable = entry["cb"]
		if cb.is_valid():
			results[pid] = cb.call(cur_day, results)
			executed_order.append(pid)
	return {
		"settled": true,
		"last_day": cur_day,
		"results": results,
		"order": executed_order,
	}
