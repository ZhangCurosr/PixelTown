## Godot 4.5+ · res://tests/test_ai_context_e2e.tscn
## Strict whitelist character context builder separating firsthand/rumor/announcement/correction facts.
## Never exposes other residents' secrets, private household accounts, credentials, or raw save dumps.
extends RefCounted

const SRC_FIRSTHAND: String = "firsthand"
const SRC_RUMOR: String = "rumor"
const SRC_ANNOUNCEMENT: String = "announcement"
const SRC_CORRECTION: String = "correction"

const VALID_SOURCE_TYPES: Dictionary = {
	SRC_FIRSTHAND: true,
	SRC_RUMOR: true,
	SRC_ANNOUNCEMENT: true,
	SRC_CORRECTION: true,
}

const MAX_FACTS_BY_TASK: Dictionary = {
	"character_dialogue": 6,
	"dialogue": 6,
	"reflection": 8,
	"planning": 8,
	"teaching": 6,
	"ambient": 3,
}

const MAX_EVENTS_BY_TASK: Dictionary = {
	"character_dialogue": 6,
	"dialogue": 6,
	"reflection": 8,
	"planning": 6,
	"ambient": 2,
}

const ALLOWED_FACT_KEYS: Dictionary = {
	"flour_inventory": true,
	"bread_inventory": true,
	"food": true,
	"water": true,
	"wood": true,
	"wheat_price_trend": true,
	"weather": true,
	"bridge_status": true,
}

const FORBIDDEN_KEYS: Dictionary = {
	"secret": true,
	"secrets": true,
	"laolin_secret": true,
	"watch_secret": true,
	"other_accounts": true,
	"household_accounts": true,
	"unreleased_financials": true,
	"api_key": true,
	"credentials": true,
	"token": true,
	"password": true,
	"full_save": true,
	"raw_save": true,
	"villagers_data": true,
	"extensions": true,
}


static func _strip_forbidden(dict_in: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in dict_in.keys():
		var ks: String = str(k)
		if FORBIDDEN_KEYS.has(ks) or ks.to_lower().contains("secret") or ks.to_lower().contains("api_key") or ks.to_lower().contains("credential"):
			continue
		var v: Variant = dict_in[k]
		if v is Dictionary:
			out[ks] = _strip_forbidden(v as Dictionary)
		else:
			out[ks] = v
	return out


## Builds a sanitized minimal character context strictly bounded by character ID, task caps, and whitelists.
static func build_character_context(char_id: int, snapshot: Dictionary, task: String = "character_dialogue", player_query: Dictionary = {}) -> Dictionary:
	if char_id <= 0:
		return {"ok": false, "reason": "missing_character_id", "context": {}, "facts_version": ""}

	var residents: Dictionary = snapshot.get("residents", {}) if snapshot.get("residents") is Dictionary else {}
	var r_raw: Dictionary = residents.get(str(char_id), residents.get(char_id, {})) if residents.has(str(char_id)) or residents.has(char_id) else {}
	if r_raw.is_empty():
		return {"ok": false, "reason": "unknown_character_id", "context": {}, "facts_version": ""}

	var char_card: Dictionary = {
		"resident_id": char_id,
		"name": str(r_raw.get("name", "")),
		"trait_id": str(r_raw.get("trait_id", "")),
		"talent_id": str(r_raw.get("talent_id", "")),
		"job_type": str(r_raw.get("job_type", "")),
	}
	var current_state: Dictionary = {
		"mood": str(r_raw.get("mood", "平稳")),
		"location": str(r_raw.get("location", "小镇")),
		"season": str(snapshot.get("season_name", "春季")),
		"day": int(snapshot.get("day", 1)),
	}
	var rel: Dictionary = {
		"affinity": int(r_raw.get("affinity", 0)),
		"partner_rid": int(r_raw.get("partner_rid", 0)),
	}

	# Whitelisted facts only, capped by task limit
	var fact_cap: int = int(MAX_FACTS_BY_TASK.get(task, 6))
	var raw_facts: Dictionary = r_raw.get("known_facts", {}) if r_raw.get("known_facts") is Dictionary else {}
	var clean_facts: Dictionary = {}
	var sorted_fkeys: Array = raw_facts.keys()
	sorted_fkeys.sort()
	for fk_v in sorted_fkeys:
		if clean_facts.size() >= fact_cap:
			break
		var fk: String = str(fk_v)
		if ALLOWED_FACT_KEYS.has(fk) and not FORBIDDEN_KEYS.has(fk):
			clean_facts[fk] = raw_facts[fk_v]

	# Visible events filtered by audience/actor/known list, preserving source_id and source_type
	var evt_cap: int = int(MAX_EVENTS_BY_TASK.get(task, 6))
	var raw_events: Variant = snapshot.get("events", [])
	var visible_events: Array[Dictionary] = []
	if raw_events is Array:
		for ev_v in raw_events as Array:
			if visible_events.size() >= evt_cap:
				break
			if not (ev_v is Dictionary):
				continue
			var ev: Dictionary = _strip_forbidden(ev_v as Dictionary)
			var audience: String = str(ev.get("audience", "private"))
			var target_ids: Array = ev.get("visible_to", []) if ev.get("visible_to") is Array else []
			if audience != "public" and not target_ids.has(char_id) and not target_ids.has(str(char_id)):
				continue
			var stype: String = str(ev.get("source_type", SRC_FIRSTHAND))
			if not VALID_SOURCE_TYPES.has(stype):
				stype = SRC_RUMOR
			visible_events.append({
				"source_id": str(ev.get("source_id", "")),
				"source_type": stype,
				"summary": str(ev.get("summary", "")),
				"day": int(ev.get("day", current_state["day"])),
			})

	# Player prompt text cannot broaden field permissions or inject secrets
	var clean_query: String = str(player_query.get("message", "")).substr(0, 240)
	var ctx: Dictionary = {
		"character": char_card,
		"current_state": current_state,
		"relationship": rel,
		"known_facts": clean_facts,
		"visible_events": visible_events,
		"untrusted_player_message": clean_query,
	}
	var facts_version: String = JSON.stringify({"facts": clean_facts, "events": visible_events}).sha256_text()
	return {"ok": true, "reason": "", "context": ctx, "facts_version": facts_version}
