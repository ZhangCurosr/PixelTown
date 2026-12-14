## Godot 4.5+ · res://tests/test_ai_validation_e2e.tscn
## Sequential proposal validator: request status -> JSON -> task-allowed action -> IDs/facts -> live state -> confirmation.
## Never modifies inventory, gold, stock prices, or buildings directly; emits validated command_spec for GameCommands.
extends RefCounted

const AiResponse = preload("res://intelligence/ai_response.gd")
const ResponseParser = preload("res://intelligence/validation/response_parser.gd")
const FactValidator = preload("res://intelligence/validation/fact_validator.gd")

const TASK_ALLOWED_ACTIONS: Dictionary = {
	"character_dialogue": [],
	"ambient": [],
	"planning": ["propose_goal", "open_branch", "choose_policy"],
	"build_plan": ["place_building", "build_surface"],
	"diplomacy": ["send_envoy", "sign_treaty"],
}

const FORBIDDEN_ACTIONS: Dictionary = {
	"transfer_gold": true,
	"grant_resources": true,
	"set_stock_price": true,
	"grant_reward": true,
	"edit_save": true,
}


## Validates an AI proposal against policy/world invariants without mutating game state.
static func validate_proposal(
	req: Dictionary,
	raw_reply_text: String,
	context: Dictionary,
	live_world: Dictionary,
	settled_req_ids: Dictionary = {},
	confirmed: bool = false
) -> Dictionary:
	var req_id: String = str(req.get("request_id", ""))
	if bool(req.get("cancelled", false)) or str(req.get("status", "")) == AiResponse.STATUS_CANCELLED:
		return {"ok": false, "reason": "request_cancelled", "stage": "precheck", "candidates": [], "requires_confirm": false, "command_spec": {}}
	if settled_req_ids.has(req_id):
		return {"ok": false, "reason": "duplicate_reply", "stage": "precheck", "candidates": [], "requires_confirm": false, "command_spec": {}}

	# 1. JSON check
	var parsed: Dictionary = ResponseParser.parse_proposal(raw_reply_text)
	if not bool(parsed.get("ok", false)):
		return {"ok": false, "reason": str(parsed.get("reason", "invalid_json")), "stage": "parse", "candidates": [], "requires_confirm": false, "command_spec": {}}

	var cand: Dictionary = parsed["candidate"]
	var action: String = str(cand["action"])
	var task: String = str(req.get("task", ""))

	# 2. Task-allowed action & strict dialogue/mutation rejection
	if FORBIDDEN_ACTIONS.has(action):
		return {"ok": false, "reason": "unauthorized_direct_mutation:%s" % action, "stage": "rules", "candidates": [], "requires_confirm": false, "command_spec": {}}
	if not TASK_ALLOWED_ACTIONS.has(task):
		return {"ok": false, "reason": "unknown_task:%s" % task, "stage": "rules", "candidates": [], "requires_confirm": false, "command_spec": {}}
	var allowed: Array = TASK_ALLOWED_ACTIONS[task]
	if allowed.is_empty():
		return {"ok": false, "reason": "dialogue_actions_forbidden", "stage": "rules", "candidates": [], "requires_confirm": false, "command_spec": {}}
	if not allowed.has(action):
		return {"ok": false, "reason": "unknown_or_disallowed_action:%s" % action, "stage": "rules", "candidates": [], "requires_confirm": false, "command_spec": {}}

	# 3. ID & fact provenance verification
	var fchk: Dictionary = FactValidator.validate_facts(cand, context, req)
	if not bool(fchk.get("ok", false)):
		return {"ok": false, "reason": str(fchk.get("reason", "fact_mismatch")), "stage": "facts", "candidates": [], "requires_confirm": false, "command_spec": {}}

	# 4. Target version: a proposal built against another world state is stale even if its JSON is valid.
	var req_target: int = int(req.get("target_version", -1))
	var live_target: int = int(live_world.get("target_version", live_world.get("world_version", -1)))
	if req_target >= 0 and live_target >= 0 and req_target != live_target:
		return {"ok": false, "reason": "target_version_stale", "stage": "target_version", "candidates": [], "requires_confirm": false, "command_spec": {}}

	# 5. Live world state checks (occupancy, balance, rank)
	if cand.has("cell"):
		var cell_v: Variant = cand["cell"]
		var occupied: Dictionary = live_world.get("occupied_cells", {}) if live_world.get("occupied_cells") is Dictionary else {}
		var cell_key: String = str(cell_v)
		if occupied.has(cell_key) or occupied.has(cell_v):
			return {"ok": false, "reason": "target_cell_occupied", "stage": "live_state", "candidates": [], "requires_confirm": false, "command_spec": {}}

	var gold_cost: int = maxi(0, int(cand.get("gold_cost", 0)))
	var cur_gold: int = int(live_world.get("gold", 0))
	if gold_cost > cur_gold:
		return {"ok": false, "reason": "insufficient_gold", "stage": "live_state", "candidates": [], "requires_confirm": false, "command_spec": {}}

	if action == "choose_policy":
		var req_rank: int = int(live_world.get("policy_min_rank", 1))
		if int(live_world.get("noble_rank_index", 0)) < req_rank:
			return {"ok": false, "reason": "insufficient_noble_rank", "stage": "live_state", "candidates": [], "requires_confirm": false, "command_spec": {}}

	var clean_cand: Dictionary = cand.duplicate(true)
	var needs_confirm: bool = action in ["open_branch", "choose_policy", "place_building", "build_surface", "sign_treaty"]
	if needs_confirm and not confirmed:
		return {
			"ok": true,
			"executed": false,
			"reason": "awaiting_player_confirmation",
			"stage": "confirmation",
			"candidates": [clean_cand],
			"requires_confirm": true,
			"command_spec": {},
		}

	var cmd_spec: Dictionary = {
		"cmd": "ChoosePolicy" if action == "choose_policy" else action,
		"request_id": req_id,
		"actor": "ai_char_%d" % int(req.get("character_id", 0)),
		"params": clean_cand.duplicate(true),
	}
	return {
		"ok": true,
		"executed": false,
		"reason": "",
		"stage": "ready",
		"candidates": [clean_cand],
		"requires_confirm": needs_confirm,
		"command_spec": cmd_spec,
	}
