extends Node
## Scaling benchmark for the resource-node search.
##
## It replaces the live map's resource data with a synthetic map of N nodes,
## then compares the current bucketed search with the original linear scan.
## This isolates the algorithm; it is not a full-game frame benchmark.
##
##   godot --headless --path game res://perf/scale_bench.tscn -- \
##       --nodes=200000 --queries=24

var _controller: Node = null
var _nodes := 200000
var _queries := 24


func _ready() -> void:
	_parse_args()
	var packed: PackedScene = load("res://scenes/main.tscn")
	_controller = packed.instantiate()
	add_child(_controller)
	await get_tree().process_frame
	_run()


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			continue
		var body := arg.substr(2)
		var eq := body.find("=")
		var key := body if eq < 0 else body.substr(0, eq)
		var value := "" if eq < 0 else body.substr(eq + 1)
		match key:
			"nodes":
				_nodes = maxi(1000, int(value))
			"queries":
				_queries = maxi(1, int(value))


func _run() -> void:
	var types: Array[String] = ["wood", "stone", "ore", "gold_ore", "crystal", "berry"]
	_controller.resource_nodes.clear()
	_controller._unlocked_res_ids.clear()
	_controller._unlocked_res_chunks.clear()
	_controller._priority_res_ids.clear()
	_controller._res_bounds = Rect2()
	_controller._res_bounds_valid = false
	var span := 12000.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261214
	for i in range(_nodes):
		var wpos := Vector2(rng.randf_range(-span, span), rng.randf_range(-span, span))
		var rn := {
			"id": i + 1,
			"type": types[i % types.size()],
			"world_pos": wpos,
			"priority": false,
		}
		_controller.resource_nodes[i + 1] = rn
		_controller._unlocked_res_ids.append(i + 1)
		_controller._res_spatial_insert(_controller._unlocked_res_chunks, wpos, i + 1)
		if not _controller._res_bounds_valid:
			_controller._res_bounds = Rect2(wpos, Vector2.ZERO)
			_controller._res_bounds_valid = true
		else:
			_controller._res_bounds = _controller._res_bounds.expand(wpos)
	_controller._unlocked_res_dirty = false

	var queries: Array[Vector2] = []
	for q in range(_queries):
		queries.append(Vector2(rng.randf_range(-span, span), rng.randf_range(-span, span)))

	var t0 := Time.get_ticks_usec()
	var linear_checksum := 0.0
	for q in queries:
		linear_checksum += _linear_best(q)
	var linear_usec := Time.get_ticks_usec() - t0

	t0 = Time.get_ticks_usec()
	var bucket_checksum := 0.0
	for q in queries:
		bucket_checksum += _bucket_best(q)
	var bucket_usec := Time.get_ticks_usec() - t0

	print("SCALE nodes=%d queries=%d linear=%.2fms bucket=%.2fms speedup=%.1fx checksum_ok=%s" % [
		_nodes, _queries, float(linear_usec) / 1000.0, float(bucket_usec) / 1000.0,
		float(linear_usec) / maxf(1.0, float(bucket_usec)),
		str(absf(linear_checksum - bucket_checksum) < 0.5),
	])
	get_tree().quit()


func _score(rn: Dictionary, from_pos: Vector2) -> float:
	var score := from_pos.distance_squared_to(rn["world_pos"])
	if bool(rn.get("priority", false)):
		score -= 1960000.0
	return score


func _linear_best(from_pos: Vector2) -> float:
	var best := INF
	for rid in _controller._unlocked_res_ids:
		best = minf(best, _score(_controller.resource_nodes[rid], from_pos))
	return best


func _bucket_best(from_pos: Vector2) -> float:
	var rid: int = _controller.find_best_resource_node_id(from_pos, "")
	if rid == -1:
		return INF
	return _score(_controller.resource_nodes[rid], from_pos)
