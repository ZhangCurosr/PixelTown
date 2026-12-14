## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: weather. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const EcologyApi = preload("res://modules/ecology/ecology_api.gd")

const SEASON_DAILY_WEATHER_POOLS: Array = [
	["晴暖花风", "微风细雨", "花瓣纷飞", "晨雾清露"],
	["烈日晴空", "夏风暖阳", "午后阵雨", "萤火微凉"],
	["秋高气爽", "落叶轻风", "金秋薄雾", "凉夜霜露"],
	["冬日晴雪", "寒风飞雪", "静雪微晴", "严冬凛风"],
]


## Rolls the deterministic daily weather using only the isolated "weather" RNG stream.
static func roll_daily_weather(scene: TownScene, season_idx: int) -> String:
	var s_idx: int = clampi(season_idx, 0, SEASON_DAILY_WEATHER_POOLS.size() - 1)
	var pool: Array = SEASON_DAILY_WEATHER_POOLS[s_idx]
	var roll: float = scene.rng_streams.randf_stream("weather") if scene.rng_streams != null else 0.0
	var pick_idx: int = clampi(int(floor(roll * float(pool.size()))), 0, pool.size() - 1)
	var picked: String = str(pool[pick_idx])
	scene.daily_weather_id = picked
	scene.weather_history.append(picked)
	while scene.weather_history.size() > 64:
		scene.weather_history.pop_front()
	return picked


# --- Weather Particles (Camera-relative for infinite world) ---

static func _init_weather_particles(scene: TownScene) -> void:
	scene.weather_particles.clear()
	var autumn_palette: Array[Color] = [
		Color(0.98, 0.76, 0.20, 0.88),
		Color(0.95, 0.50, 0.16, 0.90),
		Color(0.86, 0.24, 0.14, 0.88),
		Color(0.76, 0.36, 0.14, 0.86),
	]
	var fx_rng := RandomNumberGenerator.new()
	fx_rng.seed = hash(Vector2i(scene.world_seed, 8887))
	for i in range(96):
		var depth := fx_rng.randf_range(0.55, 1.35)
		scene.weather_particles.append({
			"pos": scene.camera.position + Vector2(fx_rng.randf_range(-740, 740), fx_rng.randf_range(-440, 440)),
			"vel": Vector2(fx_rng.randf_range(-18, 24), fx_rng.randf_range(26, 56)),
			"size": fx_rng.randf_range(2.6, 5.4) * depth,
			"depth": depth,
			"phase": fx_rng.randf_range(0.0, TAU),
			"sway": fx_rng.randf_range(12.0, 28.0),
			"leaf_col": autumn_palette[i % autumn_palette.size()],
			"col": Color(1.0, 0.85, 0.90, 0.72),
		})


static func get_weather_snapshot(scene: TownScene) -> Dictionary:
	var wtype: String = str(GameData.SEASONS[scene.season_index]["weather"])
	return EcologyApi.make_weather_snapshot(
		scene.season_index,
		wtype,
		scene.daily_weather_id,
		scene.weather_fade_alpha,
		scene.drought_timer,
		scene.blizzard_timer,
		scene.weather_particles_enabled
	)


static func _tick_weather(scene: TownScene, dt: float) -> void:
	scene.weather_fade_alpha = minf(1.0, scene.weather_fade_alpha + dt * 0.65)
	if not scene.weather_particles_enabled:
		return
	var cpos := scene.camera.position
	var hw := 780.0 / maxf(0.45, scene.camera.zoom.x)
	var hh := 470.0 / maxf(0.45, scene.camera.zoom.y)
	var wtype: String = str(GameData.SEASONS[scene.season_index]["weather"])
	var t_sec := Time.get_ticks_msec() * 0.001
	var is_dusk := scene.day_progress > 0.60

	for wp in scene.weather_particles:
		var pos: Vector2 = wp["pos"]
		var vel: Vector2 = wp["vel"]
		var depth: float = float(wp.get("depth", 1.0))
		var phase: float = float(wp.get("phase", 0.0))
		var sway: float = float(wp.get("sway", 18.0))

		if scene.drought_timer > 0.0:
			wp["col"] = Color(1.0, 0.60, 0.22, 0.68)
			pos += Vector2(vel.x * 0.5 + sin(t_sec * 2.2 + phase) * 10.0, -vel.y * 0.45) * depth * dt
		elif wtype == "petals":
			wp["col"] = Color(1.0, 0.80, 0.88, 0.76)
			pos += Vector2(vel.x * 0.75 + sin(t_sec * 2.0 + phase) * sway, vel.y * 0.52) * depth * dt
		elif wtype == "sunmotes":
			if is_dusk:
				# Fireflies drifting lazily with gentle figure-8 motion
				wp["col"] = Color(0.92, 1.0, 0.48, 0.88)
				pos += Vector2(sin(t_sec * 1.4 + phase) * 22.0, cos(t_sec * 1.1 + phase) * 16.0 - 6.0) * depth * dt
			else:
				# Warm summer breeze carrying sunlit pollen diagonally
				wp["col"] = Color(1.0, 0.96, 0.68, 0.56)
				pos += Vector2(26.0 + vel.x * 0.35, sin(t_sec * 1.8 + phase) * 12.0 - vel.y * 0.14) * depth * dt
		elif wtype == "leaves":
			# Autumn: diagonal golden/crimson leaves drifting with gentle sway
			wp["col"] = wp.get("leaf_col", Color(0.95, 0.56, 0.22, 0.86))
			var wind_x := 30.0 + sin(t_sec * 1.9 + phase) * sway
			pos += Vector2(vel.x * 0.85 + wind_x, vel.y * 0.82) * depth * dt
		else: # snow
			# Winter: multi-depth crisp pixel snowflakes
			var a_snow := 0.58 if depth < 0.85 else (0.82 if depth < 1.05 else 0.96)
			wp["col"] = Color(0.92, 0.97, 1.0, a_snow)
			var gust := -54.0 if scene.blizzard_timer > 0.0 else (-16.0 + sin(t_sec * 1.6 + phase) * 14.0)
			var fall := vel.y * (1.75 if scene.blizzard_timer > 0.0 else 1.15)
			pos += Vector2(vel.x * 0.5 + gust, fall) * depth * dt

		if pos.y > cpos.y + hh: pos.y = cpos.y - hh
		if pos.y < cpos.y - hh: pos.y = cpos.y + hh
		if pos.x > cpos.x + hw: pos.x = cpos.x - hw
		if pos.x < cpos.x - hw: pos.x = cpos.x + hw
		wp["pos"] = pos
