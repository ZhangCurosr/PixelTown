## Godot 4.5+ · res://tests/test_museum_e2e.tscn
## Unified exploration, discovery, cave, museum, and chronicle history ledger indexed by stable IDs.
extends RefCounted

const HISTORY_CAP: int = 128


static func make_default_state() -> Dictionary:
	return {
		"entries": [],
		"seen_keys": {},
	}


static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	var seen: Dictionary = {}
	if raw.get("entries") is Array:
		var clean: Array[Dictionary] = []
		for item_v in raw["entries"]:
			if not (item_v is Dictionary):
				continue
			var item: Dictionary = item_v
			var skey: String = str(item.get("source_key", ""))
			if skey.is_empty() or seen.has(skey):
				continue
			seen[skey] = true
			clean.append({
				"source_key": skey,
				"kind": str(item.get("kind", "discovery")),
				"source_id": str(item.get("source_id", "")),
				"day": maxi(1, int(item.get("day", 1))),
				"summary": str(item.get("summary", "")),
				"reward_id": str(item.get("reward_id", "")),
			})
		while clean.size() > HISTORY_CAP:
			var removed: Dictionary = clean.pop_front()
			seen.erase(str(removed.get("source_key", "")))
		out["entries"] = clean
	if raw.get("seen_keys") is Dictionary:
		for k in (raw["seen_keys"] as Dictionary).keys():
			seen[str(k)] = true
	out["seen_keys"] = seen
	return out


## Records a deduplicated chronicle discovery/reward/donation event by stable source_kind + source_id.
static func record_discovery(
	history_state: Dictionary,
	source_kind: String,
	source_id: String,
	day_num: int,
	summary: String,
	reward_id: String = ""
) -> bool:
	if history_state.is_empty():
		history_state["entries"] = []
		history_state["seen_keys"] = {}
	var skey := "%s:%s" % [source_kind, source_id]
	var seen: Dictionary = history_state.get("seen_keys", {})
	if seen.has(skey):
		return false
	seen[skey] = true
	history_state["seen_keys"] = seen
	var entries: Array = history_state.get("entries", [])
	entries.append({
		"source_key": skey,
		"kind": source_kind,
		"source_id": source_id,
		"day": maxi(1, day_num),
		"summary": summary,
		"reward_id": reward_id,
	})
	while entries.size() > HISTORY_CAP:
		var old_e: Variant = entries.pop_front()
		if old_e is Dictionary:
			seen.erase(str((old_e as Dictionary).get("source_key", "")))
	history_state["entries"] = entries
	return true


## Returns a read-only deep copy of all recorded chronicle entries.
static func get_entries_snapshot(history_state: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e_v in history_state.get("entries", []):
		if e_v is Dictionary:
			out.append((e_v as Dictionary).duplicate(true))
	return out
