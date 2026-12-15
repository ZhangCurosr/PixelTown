## Godot 4.5+ · Per-domain seeded RNG streams with JSON-safe lossless state persistence
extends RefCounted

const STREAM_SALTS: Dictionary = {
	"map": 100003,
	"weather": 200003,
	"residents": 300007,
	"economy": 400009,
	"story": 500009,
	"pets": 600011,
}

var world_seed: int = 202612
var _streams: Dictionary = {}
var _calls: Dictionary = {}


static func _derive_stream_seed(p_world_seed: int, stream_name: String) -> int:
	var salt: int = int(STREAM_SALTS.get(stream_name, 700001 + abs(stream_name.hash())))
	# SplitMix-style integer mixing keeping positive signed 64-bit value
	var mixed: int = ((p_world_seed * 6364136223846793005) ^ (salt * 1442695040888963407)) & 0x7FFFFFFFFFFFFFFF
	if mixed == 0:
		mixed = salt
	return mixed


func init_from_world_seed(p_world_seed: int) -> void:
	world_seed = p_world_seed
	_streams.clear()
	_calls.clear()
	for sname in STREAM_SALTS.keys():
		_ensure_stream(str(sname))


func _ensure_stream(stream_name: String) -> RandomNumberGenerator:
	if _streams.has(stream_name):
		return _streams[stream_name] as RandomNumberGenerator
	var rng := RandomNumberGenerator.new()
	rng.seed = _derive_stream_seed(world_seed, stream_name)
	_streams[stream_name] = rng
	_calls[stream_name] = 0
	return rng


func randf_stream(stream_name: String) -> float:
	var rng := _ensure_stream(stream_name)
	_calls[stream_name] = int(_calls.get(stream_name, 0)) + 1
	return rng.randf()


func randf_range_stream(stream_name: String, from_val: float, to_val: float) -> float:
	var rng := _ensure_stream(stream_name)
	_calls[stream_name] = int(_calls.get(stream_name, 0)) + 1
	return rng.randf_range(from_val, to_val)


func randi_range_stream(stream_name: String, from_val: int, to_val: int) -> int:
	var rng := _ensure_stream(stream_name)
	_calls[stream_name] = int(_calls.get(stream_name, 0)) + 1
	return rng.randi_range(from_val, to_val)


func get_call_count(stream_name: String) -> int:
	return int(_calls.get(stream_name, 0))


## Exports every stream's exact 64-bit state split into JSON-safe 32-bit halves + call counter.
func export_state() -> Dictionary:
	var out: Dictionary = {
		"world_seed": world_seed,
		"streams": {},
	}
	var smap: Dictionary = out["streams"]
	var names: Array = _streams.keys()
	names.sort()
	for sname_v in names:
		var sname: String = str(sname_v)
		var rng: RandomNumberGenerator = _streams[sname]
		var st: int = rng.state
		smap[sname] = {
			"seed": rng.seed,
			"lo": int(st & 0xFFFFFFFF),
			"hi": int((st >> 32) & 0xFFFFFFFF),
			"calls": int(_calls.get(sname, 0)),
		}
	return out


## Restores independent stream states from save data; falls back cleanly to world_seed streams for legacy saves.
func import_state(raw: Dictionary, fallback_world_seed: int) -> void:
	init_from_world_seed(fallback_world_seed)
	if raw.is_empty() or not (raw.get("streams") is Dictionary):
		return
	var smap: Dictionary = raw["streams"]
	for sname_v in smap.keys():
		var sname: String = str(sname_v)
		var entry: Variant = smap[sname_v]
		if not (entry is Dictionary):
			continue
		var ed: Dictionary = entry
		var rng := _ensure_stream(sname)
		if ed.has("seed"):
			rng.seed = int(ed["seed"])
		if ed.has("lo") and ed.has("hi"):
			var lo: int = int(ed["lo"]) & 0xFFFFFFFF
			var hi: int = int(ed["hi"]) & 0xFFFFFFFF
			rng.state = (hi << 32) | lo
		_calls[sname] = maxi(0, int(ed.get("calls", 0)))
