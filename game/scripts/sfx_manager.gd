## Godot 4.8 autoload. Play packaged town audio without changing simulation randomness.
## Reads res://assets/audio on startup and keeps playback settings in memory.
extends Node

var muted: bool = false
var _bgm_player: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []
var _sfx_cache: Dictionary = {}
var _sfx_index: int = 0
var _bgm_started: bool = false
var _pitch_rng := RandomNumberGenerator.new()

const SFX_PATHS: Dictionary = {
	"click": "res://assets/audio/sfx_click.wav",
	"build": "res://assets/audio/sfx_build.wav",
	"demolish": "res://assets/audio/sfx_demolish.wav",
	"chop": "res://assets/audio/sfx_chop.wav",
	"mine": "res://assets/audio/sfx_mine.wav",
	"resource": "res://assets/audio/sfx_resource.wav",
	"alarm": "res://assets/audio/sfx_alarm.wav",
	"splash": "res://assets/audio/sfx_splash.wav",
	"arrow": "res://assets/audio/sfx_arrow.wav",
	"celebrate": "res://assets/audio/sfx_celebrate.wav",
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.volume_db = -11.0
	_bgm_player.autoplay = false
	var bgm_stream: AudioStream = load("res://assets/audio/bgm_frontier.mp3")
	if bgm_stream != null:
		if bgm_stream is AudioStreamMP3:
			(bgm_stream as AudioStreamMP3).loop = true
		_bgm_player.stream = bgm_stream
	add_child(_bgm_player)

	for i in range(8):
		var p := AudioStreamPlayer.new()
		p.volume_db = -6.0
		add_child(p)
		_sfx_players.append(p)

	for key in SFX_PATHS.keys():
		var s: AudioStream = load(SFX_PATHS[key])
		if s != null:
			_sfx_cache[key] = s

	_deferred_start_bgm()


func _deferred_start_bgm() -> void:
	await get_tree().process_frame
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if not is_inside_tree():
		return
	if not muted and _bgm_player.stream != null and not _bgm_player.playing:
		_bgm_player.play()
		_bgm_started = true


func _input(event: InputEvent) -> void:
	if muted:
		return
	if event is InputEventMouseButton or event is InputEventKey or event is InputEventScreenTouch:
		if event.is_pressed():
			if _bgm_player != null and _bgm_player.stream != null and not _bgm_player.playing:
				_bgm_player.play()
				_bgm_started = true


func play_sfx(sfx_name: String, pitch_jitter: float = 0.08, vol_offset: float = 0.0) -> void:
	if muted or not _sfx_cache.has(sfx_name):
		return
	var p: AudioStreamPlayer = _sfx_players[_sfx_index]
	_sfx_index = (_sfx_index + 1) % _sfx_players.size()
	p.stream = _sfx_cache[sfx_name]
	p.pitch_scale = _pitch_rng.randf_range(1.0 - pitch_jitter, 1.0 + pitch_jitter)
	p.volume_db = -6.0 + vol_offset
	p.play()


func set_muted(value: bool) -> void:
	muted = value
	if muted:
		if _bgm_player != null and _bgm_player.playing:
			_bgm_player.stop()
	else:
		if _bgm_player != null and _bgm_player.stream != null:
			_bgm_player.play()


func stop_all() -> void:
	if _bgm_player != null:
		_bgm_player.stop()
		_bgm_player.stream = null
	for p in _sfx_players:
		if is_instance_valid(p):
			p.stop()
			p.stream = null


func _exit_tree() -> void:
	stop_all()
	_sfx_players.clear()
	_sfx_cache.clear()
