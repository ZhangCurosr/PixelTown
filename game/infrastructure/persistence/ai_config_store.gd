## Godot 4.5+ · res://tests/test_ai_settings_e2e.tscn
## Device-scoped persistence for AI preferences (user://ai_config.json), isolated from world saves.
extends RefCounted

const AiSettings = preload("res://intelligence/ai_settings.gd")

const DEFAULT_CONFIG_PATH: String = "user://ai_config.json"


static func load_config(config_path: String = DEFAULT_CONFIG_PATH) -> Dictionary:
	if config_path.is_empty() or not FileAccess.file_exists(config_path):
		return AiSettings.make_default_config()
	var f := FileAccess.open(config_path, FileAccess.READ)
	if f == null:
		return AiSettings.make_default_config()
	var txt := f.get_as_text()
	f.close()
	var jp := JSON.new()
	if jp.parse(txt) != OK or not (jp.data is Dictionary):
		return AiSettings.make_default_config()
	return AiSettings.sanitize_config(jp.data)


static func save_config(cfg: Dictionary, config_path: String = DEFAULT_CONFIG_PATH) -> Dictionary:
	var clean: Dictionary = AiSettings.sanitize_config(cfg)
	var f := FileAccess.open(config_path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "open_write_failed"}
	f.store_string(JSON.stringify(clean, "\t"))
	f.close()
	return {"ok": true, "config": clean, "path": config_path}
