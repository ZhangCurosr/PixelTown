## Godot 4.5+ · res://tests/test_save_compat_e2e.tscn
## Pure save migration, future-version protection, building-restore precheck and Web byte-budget checks.
## Does not perform FileAccess or PillowfortStorage writes directly.
extends RefCounted

const CURRENT_SCHEMA_VERSION: int = 8
const MIN_SUPPORTED_SCHEMA_VERSION: int = 7
const WEB_SINGLE_KEY_LIMIT_BYTES: int = 65536 # 64 KiB
const WEB_TOTAL_LIMIT_BYTES: int = 262144 # 256 KiB
const UNRESTORABLE_PREVIEW_LIMIT: int = 6


## Validates and migrates a copied save payload without mutating the caller's input or touching disk.
static func inspect_and_migrate(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {"ok": false, "reason": "corrupted_format", "error": "存档根节点不是有效字典"}
	var raw_dict: Dictionary = raw as Dictionary
	if raw_dict.is_empty():
		return {"ok": false, "reason": "corrupted_empty", "error": "存档内容为空"}
	if not raw_dict.has("schemaVersion"):
		return {"ok": false, "reason": "missing_schema_version", "error": "缺少 schemaVersion 字段"}

	var ver: int = int(raw_dict.get("schemaVersion", 0))
	if ver < MIN_SUPPORTED_SCHEMA_VERSION:
		return {"ok": false, "reason": "unsupported_old_version", "schema_version": ver, "error": "不支持的旧版存档 %d" % ver}
	if ver > CURRENT_SCHEMA_VERSION:
		return {
			"ok": false,
			"reason": "unsupported_future_version",
			"schema_version": ver,
			"error": "存档版本 %d 高于当前支持版本 %d，已拒绝覆盖" % [ver, CURRENT_SCHEMA_VERSION],
		}
	if not (raw_dict.get("resources") is Dictionary) or not (raw_dict.get("buildings") is Array):
		return {"ok": false, "reason": "corrupted_core_fields", "error": "缺少 resources 或 buildings 核心字段"}

	var migrated: Dictionary = raw_dict.duplicate(true)
	if ver < CURRENT_SCHEMA_VERSION:
		migrated["schemaVersion"] = CURRENT_SCHEMA_VERSION
		if not (migrated.get("extensions") is Dictionary):
			migrated["extensions"] = {}
	return {
		"ok": true,
		"source_schema_version": ver,
		"schema_version": int(migrated["schemaVersion"]),
		"data": migrated,
	}


## Prechecks every building record against the content registry before the scene rebuilds it.
## Records that cannot be rebuilt would be dropped on load and then lost by the next save.
## `known_types` is GameData.BUILDINGS; `unrestorable` entries carry type, cx, cy and reason.
static func inspect_save_buildings(buildings: Variant, known_types: Dictionary) -> Dictionary:
	var unrestorable: Array = []
	if not (buildings is Array):
		unrestorable.append(_building_issue(0, "", null, null, "buildings_not_array"))
		return {"ok": false, "unrestorable": unrestorable, "total": 0}
	var records: Array = buildings as Array
	for i in range(records.size()):
		var item: Variant = records[i]
		if not (item is Dictionary):
			unrestorable.append(_building_issue(i, "", null, null, "record_not_dict"))
			continue
		var record: Dictionary = item
		var btype := str(record.get("type", ""))
		var cx: Variant = record.get("cx", null)
		var cy: Variant = record.get("cy", null)
		if btype.is_empty() or not known_types.has(btype):
			unrestorable.append(_building_issue(i, btype, cx, cy, "unknown_type"))
			continue
		if not _is_cell_value(cx) or not _is_cell_value(cy):
			unrestorable.append(_building_issue(i, btype, cx, cy, "bad_cell"))
	return {"ok": unrestorable.is_empty(), "unrestorable": unrestorable, "total": records.size()}


static func _building_issue(index: int, btype: String, cx: Variant, cy: Variant, reason: String) -> Dictionary:
	return {"index": index, "type": btype, "cx": cx, "cy": cy, "reason": reason}


static func _is_cell_value(value: Variant) -> bool:
	if value is int:
		return true
	if value is float:
		return not is_nan(float(value)) and not is_inf(float(value))
	if value is String:
		return (value as String).is_valid_int()
	return false


## Human readable "removed_mill@(100,100)" preview used by alerts and logs.
static func format_unrestorable(items: Array) -> String:
	var parts: Array[String] = []
	var shown: int = mini(items.size(), UNRESTORABLE_PREVIEW_LIMIT)
	for i in range(shown):
		var item: Dictionary = {}
		if items[i] is Dictionary:
			item = items[i]
		var btype := str(item.get("type", ""))
		if btype.is_empty():
			btype = "?"
		var reason := str(item.get("reason", ""))
		var suffix := "" if reason.is_empty() or reason == "unknown_type" else "(%s)" % reason
		parts.append("%s@(%s,%s)%s" % [
			btype,
			_format_cell_value(item.get("cx", "?")),
			_format_cell_value(item.get("cy", "?")),
			suffix,
		])
	if items.size() > shown:
		parts.append("等 %d 条" % items.size())
	return "、".join(parts)


## JSON decodes cell numbers as floats; print 100.0 as "100" in alerts and logs.
static func _format_cell_value(value: Variant) -> String:
	if value is float and is_equal_approx(float(value), round(float(value))):
		return str(int(value))
	return str(value)


## Checks single-key (64 KiB) and total-store (256 KiB) UTF-8 byte limits for Web storage.
static func check_web_payload_budget(_key: String, payload: Variant, other_keys_bytes: int = 0) -> Dictionary:
	return check_web_payload_budget_from_json(JSON.stringify(payload), other_keys_bytes)


## Same check for a caller that already serialized the payload, so the JSON is not built twice.
static func check_web_payload_budget_from_json(encoded: String, other_keys_bytes: int = 0) -> Dictionary:
	var key_bytes: int = encoded.to_utf8_buffer().size()
	var total_bytes: int = key_bytes + maxi(0, other_keys_bytes)
	if key_bytes > WEB_SINGLE_KEY_LIMIT_BYTES:
		return {
			"ok": false,
			"reason": "web_single_key_limit",
			"bytes": key_bytes,
			"total_bytes": total_bytes,
			"single_limit": WEB_SINGLE_KEY_LIMIT_BYTES,
			"total_limit": WEB_TOTAL_LIMIT_BYTES,
		}
	if total_bytes > WEB_TOTAL_LIMIT_BYTES:
		return {
			"ok": false,
			"reason": "web_total_limit",
			"bytes": key_bytes,
			"total_bytes": total_bytes,
			"single_limit": WEB_SINGLE_KEY_LIMIT_BYTES,
			"total_limit": WEB_TOTAL_LIMIT_BYTES,
		}
	return {
		"ok": true,
		"reason": "",
		"bytes": key_bytes,
		"total_bytes": total_bytes,
		"single_limit": WEB_SINGLE_KEY_LIMIT_BYTES,
		"total_limit": WEB_TOTAL_LIMIT_BYTES,
	}
