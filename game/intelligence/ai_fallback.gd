## Godot 4.5+ · res://tests/test_ai_offline_e2e.tscn
## Single-attempt fallback coordinator: classifies failures into 4 offline modes, settles request_id once,
## and guarantees old fallen-back requests are never resent upon reconnect.
extends RefCounted

const AiResponse = preload("res://intelligence/ai_response.gd")
const OfflineProvider = preload("res://intelligence/providers/offline_provider.gd")

var is_online: bool = false
var _settled_ids: Dictionary = {} # request_id -> fallback response
var _resend_queue: Array[Dictionary] = [] # intentionally always empty for settled fallback items


func set_online(online: bool) -> int:
	is_online = online
	# Never replay old settled/fallback requests when reconnecting
	_resend_queue.clear()
	return 0


func is_settled(request_id: String) -> bool:
	return _settled_ids.has(request_id)


func get_pending_resend_count() -> int:
	return _resend_queue.size()


## Settles a failed/offline/timed-out request once using OfflineProvider and marks request_id terminal.
func handle_fallback(req: Dictionary, fallback_reason: String, minimal_ctx: Dictionary = {}) -> Dictionary:
	var req_id: String = str(req.get("request_id", ""))
	if _settled_ids.has(req_id):
		return AiResponse.make_response(req_id, AiResponse.STATUS_STALE, "", [], "already_settled_do_not_resend")

	var task: String = str(req.get("task", "character_dialogue"))
	var local: Dictionary = OfflineProvider.resolve_local(task, minimal_ctx, fallback_reason)
	var resp: Dictionary = AiResponse.make_response(
		req_id,
		AiResponse.STATUS_FALLBACK,
		str(local["text"]),
		local.get("candidates", []),
		fallback_reason,
		{
			"provider_id": "offline",
			"model_id": "local-rules-v1",
			"usage": {"known": true, "prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0},
		}
	)
	resp["fallback_mode"] = str(local["mode"])
	resp["fallback_reason"] = fallback_reason
	resp["skipped"] = bool(local.get("skipped", false))
	_settled_ids[req_id] = resp
	return resp.duplicate(true)
