## Godot 4.5+ · Application layer unified command dispatcher
extends RefCounted

const GameSession = preload("res://app/game_session.gd")


## Unified entrypoint for ChoosePolicy shared by UI buttons, AI, tests, and legacy facades.
static func choose_policy(
	session: GameSession,
	actor: String,
	request_id: String,
	route_id: String,
	step: String = "commit"
) -> Dictionary:
	if session == null:
		return {"ok": false, "reason": "missing_session", "error": "缺少对局会话"}
	return session.dispatch_choose_policy(actor, request_id, route_id, step)


## Returns a read-only deep-copied policy snapshot for the given session.
static func query_policy(session: GameSession) -> Dictionary:
	if session == null:
		return {}
	return session.query_policy_snapshot()
