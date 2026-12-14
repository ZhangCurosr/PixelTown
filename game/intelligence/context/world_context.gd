## Godot 4.5+ · res://tests/test_ai_context_e2e.tscn
## Strict whitelist world/diplomacy context builder excluding secrets, other household accounts, and full saves.
extends RefCounted

const ALLOWED_WORLD_FIELDS: Array[String] = [
	"day",
	"season_name",
	"weather",
	"population",
	"public_resources",
	"public_announcements",
]


static func build_world_context(raw_world: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for field in ALLOWED_WORLD_FIELDS:
		if raw_world.has(field):
			var v: Variant = raw_world[field]
			out[field] = (v as Dictionary).duplicate(true) if v is Dictionary else ((v as Array).duplicate(true) if v is Array else v)
	return out
