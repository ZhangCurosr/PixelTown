## Godot 4.5+ · res://tests/test_save_compat_e2e.tscn
## Pure save migration, future-version protection, and Web byte-budget checks.
## Does not perform FileAccess or PillowfortStorage writes directly.
extends RefCounted

const CURRENT_SCHEMA_VERSION: int = 8
const MIN_SUPPORTED_SCHEMA_VERSION: int = 7
const WEB_SINGLE_KEY_LIMIT_BYTES: int = 65536 # 64 KiB
const WEB_TOTAL_LIMIT_BYTES: int = 262144 # 256 KiB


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


## Checks single-key (64 KiB) and total-store (256 KiB) UTF-8 byte limits for Web storage.
static func check_web_payload_budget(_key: String, payload: Variant, other_keys_bytes: int = 0) -> Dictionary:
	var encoded: String = JSON.stringify(payload)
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
