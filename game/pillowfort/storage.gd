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

const _BRIDGE_GLOBAL := "pillowfortGodotBridge"
const _LOCAL_STORAGE_PATH := "user://pillowfort_storage.json"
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
var force_write_error: String = ""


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
	if not force_write_error.is_empty():
		return {"ok": false, "data": null, "error": force_write_error}
	var bridge := _get_bridge()
	if bridge == null:
		_ensure_local_store_loaded()
		var prev_has := _local_store.has(key)
		var prev_val: Variant = _local_store.get(key, null)
		_local_store[key] = _normalize_json_value(value)
		var ok := _write_local_store()
		if not ok:
			if prev_has:
				_local_store[key] = prev_val
			else:
				_local_store.erase(key)
		return {
			"ok": ok,
			"data": value if ok else null,
			"error": "" if ok else "Failed to write local storage file",
		}
	return await _call_bridge("set", {"key": key, "value": value})


## Deletes a single stored key.
func delete_key(key: String) -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		_ensure_local_store_loaded()
		_local_store.erase(key)
		var ok := _write_local_store()
		return {
			"ok": ok,
			"data": null,
			"error": "" if ok else "Failed to write local storage file",
		}
	return await _call_bridge("delete", {"key": key})


## Clears all stored keys for this player and game.
func clear() -> Dictionary:
	var bridge := _get_bridge()
	if bridge == null:
		_local_loaded = true
		_local_store.clear()
		var ok := _write_local_store()
		return {
			"ok": ok,
			"data": null,
			"error": "" if ok else "Failed to write local storage file",
		}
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
## Returns a `Callable` that unsubscribes the listener.
func on_auto_save(callback: Callable, options: Dictionary = {}) -> Callable:
	if not callback.is_valid():
		return func() -> void: pass
	var bridge := _get_bridge()
	if bridge == null:
		return _register_local_auto_save(callback, options)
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


func _register_local_auto_save(callback: Callable, options: Dictionary) -> Callable:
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
	var single_key: String = str(entry["key"])
	_ensure_local_store_loaded()
	if not single_key.is_empty():
		_local_store[single_key] = _normalize_json_value(payload)
		_write_local_store()
		return
	if not (payload is Dictionary) or (payload as Dictionary).is_empty():
		return
	for k in (payload as Dictionary).keys():
		_local_store[str(k)] = _normalize_json_value((payload as Dictionary)[k])
	_write_local_store()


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
		_local_store = {}
		return
	var raw := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(raw) if not raw.is_empty() else null
	if parsed is Dictionary:
		_local_store = parsed
	else:
		push_warning("PillowfortStorage: ignoring corrupted JSON in %s" % _LOCAL_STORAGE_PATH)
		_local_store = {}


func _write_local_store() -> bool:
	var f := FileAccess.open(_LOCAL_STORAGE_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("PillowfortStorage: failed to write %s (err=%d)" % [_LOCAL_STORAGE_PATH, FileAccess.get_open_error()])
		return false
	f.store_string(JSON.stringify(_local_store))
	f.close()
	return true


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
