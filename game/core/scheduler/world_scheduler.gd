## Godot 4.5+ · Per-session world simulation step scheduler decoupled from UI/rendering
extends RefCounted

const PHASE_ORDER: Array[String] = [
	"calendar",
	"welfare",
	"taxes",
	"buildings",
	"residents",
	"research",
	"hero",
	"projectiles",
	"vfx",
	"expedition",
	"caravan",
	"events",
	"weather",
	"animals",
]

var _phases: Dictionary = {}
var last_executed_order: Array[String] = []
var last_timings_us: Dictionary = {}
var total_steps: int = 0


## Clears all registered phase callbacks and execution counters for a fresh/loaded session.
func reset() -> void:
	_phases.clear()
	last_executed_order.clear()
	last_timings_us.clear()
	total_steps = 0


## Registers the simulation callback (Callable taking sim_dt: float) for a named phase.
func register_phase(phase_name: String, cb: Callable) -> void:
	if cb.is_valid():
		_phases[phase_name] = cb


## Executes one simulation tick across registered phases in canonical PHASE_ORDER.
func run_step(sim_dt: float, measure_perf: bool = false) -> Dictionary:
	last_executed_order.clear()
	if measure_perf:
		last_timings_us.clear()
	if sim_dt <= 0.0:
		return {"steps": total_steps, "order": [], "timings_us": {}}

	for pname in PHASE_ORDER:
		var cb_v: Variant = _phases.get(pname)
		if cb_v is Callable and (cb_v as Callable).is_valid():
			var t0: int = Time.get_ticks_usec() if measure_perf else 0
			(cb_v as Callable).call(sim_dt)
			last_executed_order.append(pname)
			if measure_perf:
				last_timings_us[pname] = Time.get_ticks_usec() - t0
	total_steps += 1
	return {
		"steps": total_steps,
		"order": last_executed_order.duplicate(),
		"timings_us": last_timings_us.duplicate(),
	}
