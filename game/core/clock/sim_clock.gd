## Godot 4.5+ · res://tests/test_festivals_e2e.tscn
## Pure simulation clock separating real frame delta from scaled simulation time and day/season rollovers.
## No scene, UI, storage or gameplay module dependencies.
extends RefCounted

const SECONDS_PER_DAY: float = 28.0
const DAYS_PER_SEASON: int = 5
const _ROLLOVER_EPS: float = 1e-9


## Converts real-time delta and speed multiplier into simulation seconds (0 when paused).
static func compute_sim_dt(real_delta: float, time_scale: float) -> float:
	if real_delta <= 0.0 or time_scale <= 0.0:
		return 0.0
	return real_delta * time_scale


## Advances calendar state by sim_dt (already scaled) and emits each crossed day boundary in order.
static func advance_calendar(
	state: Dictionary,
	sim_dt: float,
	seconds_per_day: float = SECONDS_PER_DAY,
	days_per_season: int = DAYS_PER_SEASON
) -> Dictionary:
	var year: int = maxi(1, int(state.get("year", 1)))
	var season_index: int = clampi(int(state.get("season_index", 0)), 0, 3)
	var day_in_season: int = clampi(int(state.get("day_in_season", 1)), 1, days_per_season)
	var total_days: int = maxi(1, int(state.get("total_days_survived", 1)))
	var day_progress: float = maxf(0.0, float(state.get("day_progress", 0.0)))

	var crossed: Array[Dictionary] = []
	if sim_dt > 0.0 and seconds_per_day > 0.0:
		day_progress += sim_dt / seconds_per_day
		while day_progress >= 1.0 - _ROLLOVER_EPS:
			day_progress = maxf(0.0, day_progress - 1.0)
			day_in_season += 1
			total_days += 1
			var season_changed: bool = day_in_season > days_per_season
			var new_year: bool = false
			if season_changed:
				day_in_season = 1
				season_index = (season_index + 1) % 4
				if season_index == 0:
					year += 1
					new_year = true
			crossed.append({
				"total_days_survived": total_days,
				"day_in_season": day_in_season,
				"season_index": season_index,
				"year": year,
				"season_changed": season_changed,
				"new_year": new_year,
			})

	return {
		"sim_dt": maxf(0.0, sim_dt),
		"crossed_days": crossed,
		"state": {
			"year": year,
			"season_index": season_index,
			"day_in_season": day_in_season,
			"total_days_survived": total_days,
			"day_progress": day_progress,
		},
	}
