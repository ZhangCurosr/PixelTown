## Godot 4.5+ · res://tests/test_ai_diplomacy_e2e.tscn
## Structured diplomacy negotiation draft & pre-confirmation validator restricting clauses to
## existing factions and executable 3-day treaties; non-executable wishes (e.g. trade rights) never sign.
extends RefCounted

const EXECUTABLE_CLAUSES: Dictionary = {
	"three_day_treaty": true,
}

const KNOWN_FACTIONS: Dictionary = {
	"ridge": {
		"name": "山城（苍岩）",
		"give": {"food": 4},
		"take": {"ore": 3},
		"duration_days": 3,
		"min_relation": 20,
	},
	"grove": {
		"name": "林谷（青苔）",
		"give": {"stone": 3},
		"take": {"wood": 5},
		"duration_days": 3,
		"min_relation": 20,
	},
}


## Builds a structured diplomacy proposal listing parties, goods, duration, costs, and invalidation rules.
static func draft_negotiation(
	faction_id: String,
	clause_type: String,
	diplomacy_state: Dictionary,
	town_resources: Dictionary,
	counterparty_agree: bool = true,
	model_tone_fn: Callable = Callable()
) -> Dictionary:
	if not KNOWN_FACTIONS.has(faction_id):
		return {
			"ok": false,
			"executable": false,
			"intent_only": false,
			"reason": "unknown_faction:%s" % faction_id,
			"final_text": "",
		}

	# Non-executable wishes (e.g., trade rights when no mechanic exists) can ONLY express wish, never sign!
	if not EXECUTABLE_CLAUSES.has(clause_type):
		return {
			"ok": true,
			"executable": false,
			"intent_only": true,
			"faction_id": faction_id,
			"clause_type": clause_type,
			"reason": "unsupported_clause_wish_only",
			"final_text": "双方均表达了对【%s】的合作愿望，但当前尚无对应规则，暂不可签署正式条约。" % clause_type,
		}

	var fdef: Dictionary = KNOWN_FACTIONS[faction_id]
	var fac_state: Dictionary = (diplomacy_state.get("factions", {}) as Dictionary).get(faction_id, {})
	var met: bool = bool(fac_state.get("met", false))
	var rel: int = int(fac_state.get("relation", 0))
	var give_d: Dictionary = (fdef["give"] as Dictionary).duplicate(true)
	var take_d: Dictionary = (fdef["take"] as Dictionary).duplicate(true)
	var dur: int = int(fdef["duration_days"])
	var min_rel: int = int(fdef["min_relation"])

	var inv_conds: Array[String] = [
		"not_met",
		"relation_below_%d" % min_rel,
		"shortage_of_daily_goods",
		"session_switched_or_cancelled",
	]

	var missing_stock: bool = false
	for rk in give_d.keys():
		if int(town_resources.get(str(rk), 0)) < int(give_d[rk]):
			missing_stock = true
			break

	var agreed: bool = counterparty_agree and met and rel >= min_rel and not missing_stock
	var final_text: String = ""
	if agreed:
		final_text = "【条约草案】甲方:我方城镇，乙方:%s；期限 %d 日；每日交付 %s 换取 %s。（待玩家确认生效）" % [
			str(fdef["name"]),
			dur,
			JSON.stringify(give_d),
			JSON.stringify(take_d),
		]
		if model_tone_fn.is_valid():
			var extra: String = str(model_tone_fn.call({"faction_id": faction_id, "text": final_text})).strip_edges()
			if not extra.is_empty():
				final_text += "\n" + extra

	return {
		"ok": agreed,
		"executable": true,
		"intent_only": false,
		"counterparty_agreed": agreed,
		"faction_id": faction_id,
		"clause_type": clause_type,
		"parties": ["town", faction_id],
		"goods": {"give": give_d, "take": take_d},
		"duration_days": dur,
		"cost": give_d,
		"min_relation": min_rel,
		"invalidation_conditions": inv_conds,
		"final_text": final_text,
		"reason": "" if agreed else ("not_met" if not met else ("insufficient_relation" if rel < min_rel else ("insufficient_stock" if missing_stock else "counterparty_declined"))),
	}


## Validates draft immediately prior to player commit against current relation, stock, session, and dedup set.
static func validate_confirm(
	draft: Dictionary,
	diplomacy_state: Dictionary,
	town_resources: Dictionary,
	settled_req_ids: Dictionary,
	request_id: String
) -> Dictionary:
	if not request_id.is_empty() and settled_req_ids.has(request_id):
		return {"ok": false, "reason": "duplicate_treaty_request"}
	if not bool(draft.get("executable", false)) or not bool(draft.get("counterparty_agreed", false)):
		return {"ok": false, "reason": str(draft.get("reason", "draft_not_executable"))}
	var fid: String = str(draft.get("faction_id", ""))
	if not KNOWN_FACTIONS.has(fid):
		return {"ok": false, "reason": "unknown_faction"}
	var fac_state: Dictionary = (diplomacy_state.get("factions", {}) as Dictionary).get(fid, {})
	if not bool(fac_state.get("met", false)) or int(fac_state.get("relation", 0)) < int(draft.get("min_relation", 20)):
		return {"ok": false, "reason": "relation_or_contact_changed"}
	var cost: Dictionary = draft.get("cost", {})
	for rk in cost.keys():
		if int(town_resources.get(str(rk), 0)) < int(cost[rk]):
			return {"ok": false, "reason": "insufficient_stock_at_confirm"}
	return {"ok": true, "faction_id": fid, "reason": ""}
