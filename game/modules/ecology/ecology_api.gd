## Godot 4.5+ · res://tests/test_festivals_e2e.tscn
## Pure weather intensity, countdown timers, and seasonal transition rules.
## Presentation (world_overlay) reads snapshots; calendar ticks simulation timers.
extends RefCounted

const BLIZZARD_DEFAULT_DURATION: float = 22.0
const DROUGHT_MAX_REF: float = 22.0

const SEASON_TRANSITION_ORDER: Array[String] = [
	"weather_fade",
	"milestones",
	"crops",
	"market",
	"blizzard",
	"daily_events_and_festivals",
]


## Steps simulation-time weather & celebration countdowns; paused (sim_dt <= 0) freezes all timers.
static func step_weather_timers(
	celebration_timer: float,
	drought_timer: float,
	blizzard_timer: float,
	sim_dt: float
) -> Dictionary:
	if sim_dt <= 0.0:
		return {
			"celebration_timer": celebration_timer,
			"drought_timer": drought_timer,
			"blizzard_timer": blizzard_timer,
		}
	return {
		"celebration_timer": maxf(0.0, celebration_timer - sim_dt),
		"drought_timer": maxf(0.0, drought_timer - sim_dt),
		"blizzard_timer": maxf(0.0, blizzard_timer - sim_dt),
	}


## Returns read-only weather intensity and remaining duration snapshot for views/overlays.
static func make_weather_snapshot(
	season_index: int,
	weather_type: String,
	daily_weather_id: String,
	fade_alpha: float,
	drought_timer: float,
	blizzard_timer: float,
	particles_enabled: bool = true
) -> Dictionary:
	var d_rem: float = maxf(0.0, drought_timer)
	var b_rem: float = maxf(0.0, blizzard_timer)
	var d_int: float = clampf(d_rem / DROUGHT_MAX_REF, 0.0, 1.0) if d_rem > 0.0 else 0.0
	var b_int: float = clampf(b_rem / BLIZZARD_DEFAULT_DURATION, 0.0, 1.0) if b_rem > 0.0 else 0.0
	return {
		"season_index": season_index,
		"weather_type": weather_type,
		"daily_weather_id": daily_weather_id,
		"fade_alpha": clampf(fade_alpha, 0.0, 1.0),
		"drought_remaining": d_rem,
		"blizzard_remaining": b_rem,
		"drought_intensity": d_int,
		"blizzard_intensity": b_int,
		"weather_intensity": maxf(d_int, b_int),
		"particles_enabled": particles_enabled,
	}


## Applies winter blizzard start on season transition into Winter (season_index == 3).
static func trigger_season_weather(season_index: int, cur_blizzard: float) -> float:
	if season_index == 3:
		return BLIZZARD_DEFAULT_DURATION
	return cur_blizzard
