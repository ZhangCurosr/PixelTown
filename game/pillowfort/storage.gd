extends Node
## Persistent per-player JSON storage (synced into games by Pillowfort).
##
## Registered as the `PillowfortStorage` autoload singleton.
## - On Web (inside Pillowfort): routes calls through `pillowfortGodotBridge`.
## - On Desktop / non-Web: persists JSON locally to `user://pillowfort_storage.json`
##   and runs auto-save timers + window-close flush.
## Limits on Web: <= 64 KB JSON per key, up to 64 keys, <= 256 KB total per player.
##
## Every async method returns a Dictionary:
##   `{ "ok": true, "data": <Variant>, "error": "" }` on success, or
##   `{ "ok": false, "data": null, "error": "<message>" }` on failure.
##
## Local writes are staged in a temp file and only committed to `_local_store` after the
## disk copy was written and read back. A failed write keeps both the file and the
## in-memory cache at the last good value.
##
## Each local save serializes the incoming value once. The whole-store text is built from
## that JSON (plus the already normalized other keys), verified byte for byte on disk, and
## the in-memory cache is parsed from the same JSON instead of a second stringify/parse.
## Local write results also carry `"bytes"`: the UTF-8 size of the value JSON for a single
## key, otherwise the whole-store JSON.

const _BRIDGE_GLOBAL := "pillowfortGodotBridge"
const _LOCAL_STORAGE_PATH := "user://pillowfort_storage.json"
const _LOCAL_STORAGE_TMP_PATH := "user://pillowfort_storage.json.tmp"
const _LOCAL_STORAGE_PREV_PATH := "user://pillowfort_storage.json.prev"
const _LOCAL_STORAGE_BACKUP_PATH := "user://pillowfort_storage.json.corrupt"
const _DEFAULT_AUTOSAVE_INTERVAL_MS := 10000
const _MIN_AUTOSAVE_INTERVAL_MS := 1000

var _bridge: JavaScriptObject
var _bridge_checked := false
var _next_request_id := 1
var _pending_callbacks: Dictionary = {}
var _auto_save_callbacks: Dictionary = {}

var _local_store: Dictionary = {}
var _local_loaded := false
var _next_local_sub_id := 1
var _local_auto_save_entries: Dictionary = {}
var _last_write_error: String = ""
## Test seams: simulate a failed write or a platform that refuses to replace an existing
## file, so the safe-replace fallback can be exercised without a real disk failure.
var force_write_error: String = ""
var force_rename_error: bool = false


class _PendingRequest extends RefCounted:
	signal completed(result: Dictionary)
	var done := false
	var result: Dictionary = {}

	func resolve(res: Dictionary) -> void:
		if done:
			return
		done = true
		result = res
		completed.emit(res)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	if _local_auto_save_entries.is_empty():
		return
	for sub_id in _local_auto_save_entries.keys():
		var entry: Dictionary = _local_auto_save_entries[sub_id]
		var interval_sec: float = float(entry["interval_sec"])
		if interval_sec <= 0.0:
			continue
		entry["elapsed"] = float(entry["elapsed"]) + delta
		if float(entry["elapsed"]) >= interval_sec:
			entry["elapsed"] = 0.0
			_run_local_auto_save_entry(entry, "interval")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED:
		_flush_all_local_auto_saves("window_close")


func _exit_tree() -> void:
	_flush_all_local_auto_saves("exit_tree")
	_local_auto_save_entries.clear()
	var bridge := _get_bridge()
	if bridge != null:
		for sub_id in _auto_save_callbacks.keys():
			bridge.storageUnsubscribeAutoSave(sub_id)
	_auto_save_callbacks.clear()
	_pending_callbacks.clear()


## Reads stored JSON for `key`, returning `default_value` in `data` when unset.
func get_value(key: String, default_value: Variant = null) -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		_ensure_local_store_loaded()
		if not _local_store.has(key):
			return {"ok": true, "data": default_value, "error": ""}
		return {"ok": true, "data": _clone_variant(_local_store[key]), "error": ""}
	return await _call_bridge("get", {"key": key, "defaultValue": default_value})


## Saves JSON-serializable `value` under `key` to host cache + cloud (or local JSON on desktop).
func set_value(key: String, value: Variant) -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		return _commit_encoded_value(key, JSON.stringify(value), value)
	return await _call_bridge("set", {"key": key, "value": value})


## Same as `set_value` for a caller that already holds the JSON of `value` (byte budget,
## checksum). The text is written as-is and parsed once for the cache, so the value is not
## stringified twice. `value` is only forwarded to the Web bridge; it may be null there.
func set_serialized_value(key: String, encoded_json: String, value: Variant = null) -> Dictionary:
	var bridge := _get_bridge()
	if bridge != null:
		var bridge_value: Variant = value
		if bridge_value == null:
			bridge_value = JSON.parse_string(encoded_json)
		return await _call_bridge("set", {"key": key, "value": bridge_value})
	return _commit_encoded_value(key, encoded_json, value)


## Deletes a single stored key.
func delete_key(key: String) -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		_ensure_local_store_loaded()
		var candidate: Dictionary = _local_store.duplicate()
		candidate.erase(key)
		return _commit_store_dict(candidate)
	return await _call_bridge("delete", {"key": key})


## Clears all stored keys for this player and game.
func clear() -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		_ensure_local_store_loaded()
		return _commit_store_dict({})
	return await _call_bridge("clear", {})


## Lists stored keys (`data` is an Array of String).
func keys() -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		_ensure_local_store_loaded()
		return {"ok": true, "data": _local_store.keys(), "error": ""}
	return await _call_bridge("keys", {})


## Runs `callback(reason: String)` synchronously on tab hide/close, host flush,
## and every `intervalMs` (default 10000, min 1000; 0 disables timer).
## Return a Dictionary of `{ key: value }` entries (or a single value when
## `options["key"]` is set), or `null` to skip saving. Must not `await`.
## `result_handler` (desktop only) receives the write result Dictionary so the game can
## report a failed auto-save instead of assuming it was saved.
## Returns a `Callable` that unsubscribes the listener.
func on_auto_save(callback: Callable, options: Dictionary = {}, result_handler: Callable = Callable()) -> Callable:
	if not callback.is_valid():
		return func() -> void: pass
	var bridge := _get_bridge()
	if bridge == null:
		return _register_local_auto_save(callback, options, result_handler)
	var js_cb := JavaScriptBridge.create_callback(func(js_args: Array) -> void:
		if not callback.is_valid():
			return
		var raw_reason: Variant = js_args[0] if js_args.size() > 0 else null
		var reason := str(raw_reason) if raw_reason != null else ""
		var payload: Variant = callback.call(reason)
		if payload == null:
			return
		var json := JSON.stringify(payload)
		if js_args.size() > 1 and js_args[1] != null:
			js_args[1].submit(json)
	)
	var sub_id := int(bridge.storageSubscribeAutoSave(JSON.stringify(options), js_cb))
	if sub_id == 0:
		return func() -> void: pass
	_auto_save_callbacks[sub_id] = js_cb
	return func() -> void:
		if not _auto_save_callbacks.has(sub_id):
			return
		_auto_save_callbacks.erase(sub_id)
		var current_bridge := _get_bridge()
		if current_bridge != null:
			current_bridge.storageUnsubscribeAutoSave(sub_id)


func _register_local_auto_save(callback: Callable, options: Dictionary, result_handler: Callable = Callable()) -> Callable:
	var raw_interval := int(options.get("intervalMs", _DEFAULT_AUTOSAVE_INTERVAL_MS))
	var interval_sec := 0.0
	if raw_interval > 0:
		interval_sec = float(maxi(raw_interval, _MIN_AUTOSAVE_INTERVAL_MS)) / 1000.0
	var sub_id := _next_local_sub_id
	_next_local_sub_id += 1
	_local_auto_save_entries[sub_id] = {
		"callback": callback,
		"key": str(options.get("key", "")),
		"interval_sec": interval_sec,
		"elapsed": 0.0,
		"result_handler": result_handler,
	}
	return func() -> void:
		_local_auto_save_entries.erase(sub_id)


func _flush_all_local_auto_saves(reason: String) -> void:
	if _local_auto_save_entries.is_empty():
		return
	for sub_id in _local_auto_save_entries.keys():
		_run_local_auto_save_entry(_local_auto_save_entries[sub_id], reason)


func _run_local_auto_save_entry(entry: Dictionary, reason: String) -> void:
	var cb: Callable = entry["callback"]
	if not cb.is_valid():
		return
	var payload: Variant = cb.call(reason)
	if payload == null:
		return
	if payload is Dictionary and (payload as Dictionary).is_empty():
		return
	var result: Dictionary = _commit_auto_save_payload(entry, payload, reason)
	if not bool(result["ok"]):
		push_warning("PillowfortStorage: auto-save write failed (%s): %s" % [reason, str(result["error"])])
	_notify_auto_save_result(entry, result)


## Single-key auto-save payloads (the game's checkpoint) take the same one-stringify path
## as `set_value`; only multi-key payloads fall back to the whole-store rewrite.
func _commit_auto_save_payload(entry: Dictionary, payload: Variant, reason: String) -> Dictionary:
	var single_key: String = str(entry["key"])
	var res: Dictionary = {}
	if not single_key.is_empty():
		res = _commit_encoded_value(single_key, JSON.stringify(payload), payload)
	elif payload is Dictionary and (payload as Dictionary).size() == 1:
		var only_key := str((payload as Dictionary).keys()[0])
		var only_value: Variant = (payload as Dictionary)[only_key]
		res = _commit_encoded_value(only_key, JSON.stringify(only_value), only_value)
	else:
		_ensure_local_store_loaded()
		var candidate: Dictionary = _local_store.duplicate()
		for k in (payload as Dictionary).keys():
			candidate[str(k)] = _normalize_json_value((payload as Dictionary)[k])
		res = _commit_store_dict(candidate)
	return {
		"ok": bool(res.get("ok", false)),
		"data": null,
		"error": str(res.get("error", "")),
		"bytes": int(res.get("bytes", 0)),
		"auto": true,
		"reason": reason,
	}


func _notify_auto_save_result(entry: Dictionary, result: Dictionary) -> void:
	var handler: Callable = entry.get("result_handler", Callable())
	if handler.is_valid():
		handler.call(result)


func _ensure_local_store_loaded() -> void:
	if _local_loaded:
		return
	_local_loaded = true
	if not FileAccess.file_exists(_LOCAL_STORAGE_PATH):
		_local_store = {}
		return
	var f := FileAccess.open(_LOCAL_STORAGE_PATH, FileAccess.READ)
	if f == null:
		push_warning("PillowfortStorage: failed to open %s (err=%d)" % [_LOCAL_STORAGE_PATH, FileAccess.get_open_error()])
		if not _recover_local_store_from_prev():
			_local_store = {}
		return
	var raw := f.get_as_text()
	f.close()
	var parsed: Variant = null
	if not raw.is_empty():
		var json := JSON.new()
		if json.parse(raw) == OK:
			parsed = json.data
	if parsed is Dictionary:
		_local_store = parsed
	else:
		push_warning("PillowfortStorage: ignoring corrupted JSON in %s" % _LOCAL_STORAGE_PATH)
		_backup_corrupted_local_store()
		if not _recover_local_store_from_prev():
			_local_store = {}


## Keeps a copy of an unreadable storage file instead of silently overwriting it.
func _backup_corrupted_local_store() -> void:
	var err := DirAccess.copy_absolute(_LOCAL_STORAGE_PATH, _LOCAL_STORAGE_BACKUP_PATH)
	if err != OK:
		push_warning("PillowfortStorage: could not back up corrupted store (err=%d)" % err)


## Uses the pre-replace copy when the live file is unreadable, so a crash in the middle of
## an in-place replace does not leave the player without a save.
func _recover_local_store_from_prev() -> bool:
	var raw := _read_text(_LOCAL_STORAGE_PREV_PATH)
	if raw.is_empty():
		return false
	var json := JSON.new()
	if json.parse(raw) != OK or not (json.data is Dictionary):
		return false
	_local_store = json.data
	push_warning("PillowfortStorage: recovered the store from %s" % _LOCAL_STORAGE_PREV_PATH)
	return true


## Writes one serialized key/value pair: the store text is built from the existing
## normalized keys plus `encoded_json`, verified on disk, and only that key's cache entry is
## parsed from the same JSON. Other keys are left untouched.
func _commit_encoded_value(key: String, encoded_json: String, value: Variant) -> Dictionary:
	var json := JSON.new()
	if json.parse(encoded_json) != OK:
		_last_write_error = "Storage value is not valid JSON: %s" % json.get_error_message()
		push_warning("PillowfortStorage: %s" % _last_write_error)
		return {"ok": false, "data": null, "error": _last_write_error, "bytes": 0}
	var parsed_value: Variant = json.data
	var byte_count: int = encoded_json.to_utf8_buffer().size()
	_ensure_local_store_loaded()
	if not _write_local_store_text(_compose_store_text(key, encoded_json)):
		return {"ok": false, "data": null, "error": _last_write_error, "bytes": byte_count}
	_local_store[key] = parsed_value
	_local_loaded = true
	return {"ok": true, "data": value, "error": "", "bytes": byte_count}


## Builds the whole-store JSON without re-serializing the new value; the other cached keys
## are already JSON-normalized, so one stringify per key is enough.
func _compose_store_text(replaced_key: String, encoded_json: String) -> String:
	var parts: PackedStringArray = []
	for key_v in _local_store.keys():
		var key := str(key_v)
		if key == replaced_key:
			continue
		parts.append("%s:%s" % [JSON.stringify(key), JSON.stringify(_local_store[key_v])])
	parts.append("%s:%s" % [JSON.stringify(replaced_key), encoded_json])
	return "{%s}" % ",".join(parts)


## Whole-store write for delete/clear/multi-key saves: one stringify, verified on disk, and
## the cache is parsed from that same JSON so memory and disk hold identical values.
func _commit_store_dict(candidate: Dictionary) -> Dictionary:
	var encoded := JSON.stringify(candidate)
	var bytes: int = encoded.to_utf8_buffer().size()
	if not _write_local_store_text(encoded):
		return {"ok": false, "data": null, "error": _last_write_error, "bytes": bytes}
	_local_store = JSON.parse_string(encoded) as Dictionary
	_local_loaded = true
	return {"ok": true, "data": null, "error": "", "bytes": bytes}


## Stages already-serialized store text in the temp file, verifies the bytes, then replaces
## the live file. The in-memory cache is only updated by the caller after a successful write.
func _write_local_store_text(encoded: String) -> bool:
	_last_write_error = ""
	if not force_write_error.is_empty():
		_last_write_error = force_write_error
		return false
	var f := FileAccess.open(_LOCAL_STORAGE_TMP_PATH, FileAccess.WRITE_READ)
	if f == null:
		_last_write_error = "Failed to open temp storage file (err=%d)" % FileAccess.get_open_error()
		push_warning("PillowfortStorage: %s" % _last_write_error)
		return false
	f.store_string(encoded)
	f.flush()
	f.seek(0)
	var written_bytes: PackedByteArray = f.get_buffer(f.get_length())
	f.close()
	var expected_bytes: PackedByteArray = encoded.to_utf8_buffer()
	if written_bytes != expected_bytes:
		var written_text: String = written_bytes.get_string_from_utf8()
		_last_write_error = "Storage write verification failed (%d/%d chars)" % [written_text.length(), encoded.length()]
		push_warning("PillowfortStorage: %s" % _last_write_error)
		DirAccess.remove_absolute(_LOCAL_STORAGE_TMP_PATH)
		return false
	if _replace_local_store_file(encoded):
		return true
	push_warning("PillowfortStorage: %s" % _last_write_error)
	return false


## Moves the verified temp file over the live file and never deletes the live copy first.
## When the platform refuses to replace an existing file, the live store is copied to
## `_LOCAL_STORAGE_PREV_PATH`, overwritten in place, read back, and restored from that copy
## if the new bytes do not verify. `encoded` is the verified temp content.
func _replace_local_store_file(encoded: String) -> bool:
	var err: int = ERR_UNAVAILABLE
	if not force_rename_error:
		err = DirAccess.rename_absolute(_LOCAL_STORAGE_TMP_PATH, _LOCAL_STORAGE_PATH)
	if err == OK:
		DirAccess.remove_absolute(_LOCAL_STORAGE_PREV_PATH)
		return true
	if not FileAccess.file_exists(_LOCAL_STORAGE_PATH):
		_last_write_error = "Storage replace failed (err=%d) and no live store exists" % err
		DirAccess.remove_absolute(_LOCAL_STORAGE_TMP_PATH)
		return false
	if not _copy_live_store_to_prev():
		DirAccess.remove_absolute(_LOCAL_STORAGE_TMP_PATH)
		return false
	if not _overwrite_live_store(encoded):
		_restore_previous_store()
		DirAccess.remove_absolute(_LOCAL_STORAGE_TMP_PATH)
		return false
	DirAccess.remove_absolute(_LOCAL_STORAGE_PREV_PATH)
	DirAccess.remove_absolute(_LOCAL_STORAGE_TMP_PATH)
	return true


## Keeps a verified copy of the last good store before an in-place replace touches it.
## A live file that no longer parses is replaced by the in-memory good store instead, so the
## restore step can never put corrupted text back.
func _copy_live_store_to_prev() -> bool:
	var live_text := _read_text(_LOCAL_STORAGE_PATH)
	var live_json := JSON.new()
	var live_is_dict: bool = not live_text.is_empty() and live_json.parse(live_text) == OK and live_json.data is Dictionary
	var previous_text := live_text if live_is_dict else JSON.stringify(_local_store)
	var f := FileAccess.open(_LOCAL_STORAGE_PREV_PATH, FileAccess.WRITE)
	if f == null:
		_last_write_error = "Failed to back up the live store before replace (err=%d); live file untouched" % FileAccess.get_open_error()
		return false
	f.store_string(previous_text)
	f.close()
	if _read_text(_LOCAL_STORAGE_PREV_PATH) != previous_text:
		_last_write_error = "Storage backup copy did not verify; live file untouched"
		return false
	return true


## In-place overwrite, only called when a verified copy of the live store exists.
func _overwrite_live_store(encoded: String) -> bool:
	var f := FileAccess.open(_LOCAL_STORAGE_PATH, FileAccess.WRITE)
	if f == null:
		_last_write_error = "Failed to reopen the live store for replace (err=%d)" % FileAccess.get_open_error()
		return false
	f.store_string(encoded)
	f.close()
	var written := _read_text(_LOCAL_STORAGE_PATH)
	if written == encoded:
		return true
	_last_write_error = "Live store verification failed after replace (%d/%d chars)" % [written.length(), encoded.length()]
	return false


## Puts the pre-replace copy back when an in-place overwrite did not verify.
func _restore_previous_store() -> void:
	var previous := _read_text(_LOCAL_STORAGE_PREV_PATH)
	if previous.is_empty():
		_last_write_error += "; no readable previous copy, live store needs manual recovery"
		return
	var f := FileAccess.open(_LOCAL_STORAGE_PATH, FileAccess.WRITE)
	if f == null:
		_last_write_error += "; restoring the previous copy failed (err=%d)" % FileAccess.get_open_error()
		return
	f.store_string(previous)
	f.close()
	if _read_text(_LOCAL_STORAGE_PATH) != previous:
		_last_write_error += "; restored previous copy did not verify"
		return
	_last_write_error += "; live store restored from the previous copy"


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text := f.get_as_text()
	f.close()
	return text


func _normalize_json_value(value: Variant) -> Variant:
	var encoded := JSON.stringify(value)
	var decoded: Variant = JSON.parse_string(encoded)
	return decoded if decoded != null or value == null else _clone_variant(value)


func _clone_variant(value: Variant) -> Variant:
	if value is Dictionary:
		return (value as Dictionary).duplicate(true)
	if value is Array:
		return (value as Array).duplicate(true)
	return value


func _get_bridge() -> JavaScriptObject:
	if _bridge_checked:
		return _bridge
	_bridge_checked = true
	if OS.has_feature("web"):
		_bridge = JavaScriptBridge.get_interface(_BRIDGE_GLOBAL)
	return _bridge


func _call_bridge(method: String, args: Dictionary) -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		return {"ok": false, "data": null, "error": "Storage bridge unavailable"}
	var req := _PendingRequest.new()
	var req_id := _next_request_id
	_next_request_id += 1
	var cb := JavaScriptBridge.create_callback(func(js_args: Array) -> void:
		_pending_callbacks.erase(req_id)
		var raw_arg: Variant = js_args[0] if js_args.size() > 0 else null
		var raw := str(raw_arg) if raw_arg != null else ""
		req.resolve(_parse_result(raw))
	)
	_pending_callbacks[req_id] = cb
	bridge.storageCall(method, JSON.stringify(args), cb)
	if not req.done:
		await req.completed
	return req.result


func _parse_result(raw: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(raw) if not raw.is_empty() else null
	if parsed is Dictionary:
		return {
			"ok": bool(parsed.get("ok", false)),
			"data": parsed.get("data", null),
			"error": str(parsed.get("error", "")),
		}
	return {"ok": false, "data": null, "error": "Malformed storage bridge response"}
