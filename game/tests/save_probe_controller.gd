# Usage: test scenes that need to observe every save checkpoint.
# Runtime: Godot 4.8 GDScript (main scene controller subclass).
# Does: records an in-memory snapshot for every _save_checkpoint call, then performs the real save.
# Does not: change gameplay state or skip the storage write.
extends "res://scripts/game_controller.gd"

var save_attempts: int = 0
var save_snapshots: Array[Dictionary] = []


func _save_checkpoint() -> Dictionary:
	save_attempts += 1
	save_snapshots.append(_build_save_dict())
	return await super._save_checkpoint()
