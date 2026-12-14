## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: calendar. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const SimClock = preload("res://core/clock/sim_clock.gd")


static func _tick_time_and_seasons(scene: TownScene, dt: float) -> void:
	if scene.celebration_buff_timer > 0.0:
		scene.celebration_buff_timer = maxf(0.0, scene.celebration_buff_timer - dt)
	if scene.drought_timer > 0.0:
		scene.drought_timer = maxf(0.0, scene.drought_timer - dt)
	if scene.blizzard_timer > 0.0:
		scene.blizzard_timer = maxf(0.0, scene.blizzard_timer - dt)

	var projected_progress: float = scene.day_progress + (dt / scene.SECONDS_PER_DAY if scene.SECONDS_PER_DAY > 0.0 else 0.0)
	# Nighttime skirmish pressure (only after Wave 1 is cleared so early game stays fair)
	if projected_progress > 0.72 and not scene._night_raid_checked:
		scene._night_raid_checked = true
		if scene.wave_number >= 1 and scene.total_days_survived >= 3 and scene.enemies.is_empty() and scene.active_spawn_queue.is_empty() and scene.raid_warning_timer <= 0.0:
			var diff_r: float = float(GameData.get_difficulty_cfg()["raid_mult"])
			if scene.next_wave_timer > 10.0 and scene.next_wave_timer <= 28.0 and randf() < 0.30 * diff_r:
				scene.next_wave_timer = minf(scene.next_wave_timer, 10.0)
				scene.pending_night_raid = true
				scene._prepare_upcoming_wave_preview()
				scene.show_alert("夜幕降临，荒野传来嚎叫！第 %d 波夜袭即将提前逼近！" % (scene.wave_number + 1), Color(0.75, 0.78, 1.0), 4.5)

	var cal_res: Dictionary = SimClock.advance_calendar({
		"year": scene.year,
		"season_index": scene.season_index,
		"day_in_season": scene.day_in_season,
		"total_days_survived": scene.total_days_survived,
		"day_progress": scene.day_progress,
	}, dt, scene.SECONDS_PER_DAY, scene.DAYS_PER_SEASON)
	var next_cal: Dictionary = cal_res["state"]
	var crossed: Array = cal_res["crossed_days"]
	scene.day_progress = float(next_cal["day_progress"])

	for step_v in crossed:
		var step: Dictionary = step_v
		scene._night_raid_checked = false
		scene.day_in_season = int(step["day_in_season"])
		scene.total_days_survived = int(step["total_days_survived"])
		scene.season_index = int(step["season_index"])
		scene.year = int(step["year"])
		scene._respawn_wild_resources(5)
		scene._on_new_day_pastoral()
		scene._refresh_market_prices(true)

		var season_changed: bool = bool(step["season_changed"])
		if season_changed:
			scene.weather_fade_alpha = 0.05
			if bool(step["new_year"]):
				scene._check_milestones()
			scene._on_season_changed_crops()
			scene._refresh_market_prices(true)
			if not scene.caravan_active and scene.caravan_timer > 10.0:
				scene.caravan_timer = 8.0
			var sdata: Dictionary = GameData.SEASONS[scene.season_index]
			scene.show_alert("季节更替：【%s · %s】— %s" % [sdata["name"], sdata["subtitle"], sdata["tip"]], Color(0.98, 0.84, 0.42), 6.5)
			if scene.season_index == 3:
				scene.blizzard_timer = 22.0
			scene._respawn_wild_resources(10)
			if scene.enemies.is_empty() and scene.active_spawn_queue.is_empty() and scene.raid_warning_timer <= 0.0:
				scene._prepare_upcoming_wave_preview()
		elif scene.day_in_season == 4 and scene.enemies.is_empty() and scene.active_spawn_queue.is_empty() and scene.raid_warning_timer <= 0.0:
			scene._prepare_upcoming_wave_preview()

		var events_dirty: bool = scene._on_new_day_settled()
		if season_changed or events_dirty:
			scene._save_checkpoint()

	# Smooth day/night + seasonal tint
	var target_s_tint: Color = GameData.SEASONS[scene.season_index]["tint"]
	scene._smooth_season_tint = scene._smooth_season_tint.lerp(target_s_tint, minf(1.0, dt * 1.8))
	var s_tint: Color = scene._smooth_season_tint
	var night_factor := 0.0
	if scene.day_progress > 0.70:
		night_factor = sin(((scene.day_progress - 0.70) / 0.30) * PI) * 0.42
	var final_tint := Color(
		s_tint.r * (1.0 - night_factor * 0.65),
		s_tint.g * (1.0 - night_factor * 0.55),
		s_tint.b * (1.0 - night_factor * 0.22),
		1.0
	)
	scene.day_modulate.color = final_tint

	# Population growth when houses have room, food/water/morale are healthy
	if scene.villagers.size() < scene.get_pop_cap() and (int(scene.resources["food"]) + int(scene.resources["ration"]) * 2) >= 24 and int(scene.resources["water"]) >= 16 and scene.morale >= 65.0:
		scene.villager_growth_timer += dt
		if scene.villager_growth_timer >= 28.0:
			scene.villager_growth_timer = 0.0
			var vname := GameData.VILLAGER_NAMES[(scene.villagers.size() + scene.villagers_lost) % GameData.VILLAGER_NAMES.size()]
			scene._spawn_villager(vname, scene.get_town_center_pos() + Vector2(randf_range(-40, 40), randf_range(-40, 40)))
			scene.show_alert("新伙伴【%s】慕名加入小镇！当前人口 %d/%d" % [vname, scene.villagers.size(), scene.get_pop_cap()], Color(0.45, 0.95, 0.62), 4.5)
			SfxManager.play_sfx("celebrate")
