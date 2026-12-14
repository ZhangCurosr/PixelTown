## Godot 4.5+ · res://scenes/main.tscn
## Legacy scene operations: policy. State belongs to the active scene only.
extends RefCounted

const TownScene = preload("res://scripts/controller/scene_state.gd")
const Policy = preload("res://modules/governance/policy_api.gd")
const GameSession = preload("res://app/game_session.gd")
const GameCommands = preload("res://app/game_commands.gd")


# --- Town Specialization Policy & Projects (09-A..09-D) ---

static func _make_session_port(scene: TownScene) -> Dictionary:
	return {
		"get_policy_state": func() -> Dictionary: return scene.policy_state,
		"get_noble_rank": func() -> int: return scene.noble_rank_index,
		"get_total_days": func() -> int: return scene.total_days_survived,
		"get_resources": func() -> Dictionary: return scene.resources,
		"debit": scene._consume_resources,
		"ensure_policy_init": func() -> void:
			if scene.policy_state.is_empty():
				scene.policy_state = TownPolicy.make_default_state(),
		"on_committed": func(_res: Dictionary) -> void:
			_refresh_and_save(scene),
	}


static func reset_app_session(scene: TownScene) -> void:
	if scene.app_session == null or not (scene.app_session is GameSession):
		scene.app_session = GameSession.new()
	(scene.app_session as GameSession).reset(_make_session_port(scene))


static func ensure_app_session(scene: TownScene) -> GameSession:
	if scene.app_session == null or not (scene.app_session is GameSession):
		scene.app_session = GameSession.new()
		(scene.app_session as GameSession).reset(_make_session_port(scene))
	return scene.app_session as GameSession


static func init_fresh_policy(scene: TownScene) -> void:
	scene.policy_state = Policy.init_fresh_state()
	reset_app_session(scene)


static func _hydrate_policy_from_data(scene: TownScene, data: Dictionary) -> void:
	var exts: Dictionary = data["extensions"] if data.get("extensions") is Dictionary else {}
	scene.policy_state = Policy.load_from_extensions(exts)
	reset_app_session(scene)


static func _build_policy_save_dict(scene: TownScene) -> Dictionary:
	return Policy.save_to_extensions(scene.policy_state, {}).get("policy", TownPolicy.make_default_state())


## Returns the agriculture policy speed multiplier (1.15 or 1.25) for farms/orchards, else 1.0.
static func get_policy_prod_mult(scene: TownScene, btype: String) -> float:
	if btype != "farm" and btype != "orchard":
		return 1.0
	return TownPolicy.get_route_multiplier(scene.policy_state, "agriculture")


## Returns the active commerce route multiplier (1.0, 1.15, or 1.25).
static func get_policy_commerce_mult(scene: TownScene) -> float:
	return TownPolicy.get_route_multiplier(scene.policy_state, "commerce")


## Returns the active scholarship route multiplier (1.0, 1.15, or 1.25).
static func get_policy_scholarship_mult(scene: TownScene) -> float:
	return TownPolicy.get_route_multiplier(scene.policy_state, "scholarship")


## Computes final rounded caravan order gold with active commerce policy multiplier.
static func get_policy_caravan_gold(scene: TownScene, base_gold: int) -> int:
	return TownPolicy.compute_caravan_gold(base_gold, scene.policy_state)


## Registers a per-session listener called with {route_id, projects, affected} on successful policy change.
static func subscribe_policy_changed(scene: TownScene, cb: Callable) -> Callable:
	if not cb.is_valid():
		return func() -> void: pass
	var lid: int = scene._next_policy_listener_id
	scene._next_policy_listener_id += 1
	scene._policy_listeners[lid] = cb
	return func() -> void:
		if is_instance_valid(scene):
			scene._policy_listeners.erase(lid)


## Releases all per-session policy listeners (called on scene exit).
static func clear_policy_listeners(scene: TownScene) -> void:
	scene._policy_listeners.clear()


## Unified ChoosePolicy entry routed through game/app for UI buttons, AI, tests, and legacy callers.
static func dispatch_choose_policy(
	scene: TownScene,
	actor: String,
	request_id: String,
	route_id: String,
	step: String = "commit"
) -> Dictionary:
	var sess: GameSession = ensure_app_session(scene)
	return GameCommands.choose_policy(sess, actor, request_id, route_id, step)


## Read-only deep-copied policy & resources snapshot from game/app/game_queries.gd.
static func query_policy_snapshot(scene: TownScene) -> Dictionary:
	var sess: GameSession = ensure_app_session(scene)
	return GameCommands.query_policy(sess)


## Selects or switches the settlement specialization route (first pick free; 10-day cooldown & 40 gold to switch).
static func choose_town_policy(scene: TownScene, route_id: String) -> Dictionary:
	var sess: GameSession = ensure_app_session(scene)
	var req_id: String = sess.make_auto_request_id("legacy_choose_policy")
	return GameCommands.choose_policy(sess, "legacy", req_id, route_id, "commit")


## Builds the exclusive permanent town project for route_id once (30 wood, 20 stone, 1 blueprint).
static func build_policy_project(scene: TownScene, route_id: String) -> Dictionary:
	if scene.policy_state.is_empty():
		scene.policy_state = TownPolicy.make_default_state()
	var result := Policy.build(scene.policy_state, route_id, scene.resources, scene._consume_resources)
	if result["ok"]:
		_refresh_and_save(scene)
	return result


static func _make_policy_payload(scene: TownScene) -> Dictionary:
	return {
		"route_id": str(scene.policy_state.get("route_id", "")),
		"projects": (scene.policy_state.get("projects", []) as Array).duplicate(),
		"affected": ["production", "commerce", "scholarship"],
	}


static func _notify_policy_changed(scene: TownScene) -> void:
	if scene._policy_listeners.is_empty():
		return
	var payload := _make_policy_payload(scene)
	for lid in scene._policy_listeners.keys():
		var cb: Variant = scene._policy_listeners.get(lid)
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call(payload)


static func _refresh_and_save(scene: TownScene) -> void:
	# Order: state already updated -> refresh HUD & subscribed open panels -> save checkpoint
	scene._refresh_hud()
	_notify_policy_changed(scene)
	scene._save_checkpoint()
