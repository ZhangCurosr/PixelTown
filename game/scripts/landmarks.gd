# Usage: var cand := Landmarks.get_chunk_candidate_slots(world_seed, cpos, GameData.CHUNK_SIZE)
# Runtime: Godot 4.8 GDScript (pure static rules & deterministic coordinate hashing; no scene dependencies).
# Does: Generates deterministic per-chunk landmark candidates, first-ring old village positions, type metadata, and choice previews.
# Does not: Mutate world chunks, occupancy maps, or player inventory directly.
class_name Landmarks
extends RefCounted

const CHUNK_SPAWN_CHANCE: float = 0.25
const CANDIDATE_SLOTS_PER_CHUNK: int = 12
const PLAZA_CLEAR_RADIUS: float = 4.5
const FIRST_RING_MIN_DIST: int = 9
const FIRST_RING_MAX_DIST: int = 14
const FIRST_RING_FALLBACK_DIST: int = 18

const TYPE_ORDER: Array[String] = ["old_village", "ancient_well", "mine_shaft"]

const CATALOG: Dictionary = {
	"old_village": {
		"name": "雾中旧村",
		"summary": "废弃在雾线外的老旧木屋群，木梁尚算完整，或许还能修整复用。",
		"sprite": "res://assets/sprites/bld_house.png",
		"outcomes": {
			"ruins": {"label": "旧村残垣", "desc": "已拆取可用木石建材，仅余断壁残垣作为地标。"},
			"outpost": {"label": "边境驿站", "desc": "已修缮为边境驿站，守望来往行旅，次日将有信使寄来回礼。"},
		},
		"actions": [
			{
				"id": "salvage",
				"label": "拆取建材",
				"desc": "拆下可用的木材与石料（+12 木材、+6 石料），旧村化为残垣。",
				"cost": {},
				"reward": {"wood": 12, "stone": 6},
				"outcome": "ruins",
			},
			{
				"id": "repair",
				"label": "修复为驿站",
				"desc": "投入 10 木材、6 石料修整旧屋为边境驿站，次日触发一封回礼来信。",
				"cost": {"wood": 10, "stone": 6},
				"reward": {},
				"outcome": "outpost",
				"followup_event": "thanks",
			},
		],
	},
	"ancient_well": {
		"name": "荒野古井",
		"summary": "苔藓石砌的老井，井水清冽，井栏旁刻着古镇匠人的印记。",
		"sprite": "res://assets/sprites/bld_well.png",
		"outcomes": {
			"water_taken": {"label": "干涸古井", "desc": "已汲取井中积水（+8 水源），泉眼一时难以再蓄。"},
			"blueprint_taken": {"label": "祈愿古井", "desc": "以金币敬奉古井匠魂，获赠 1 张遗失的建筑蓝图。"},
		},
		"actions": [
			{
				"id": "draw_water",
				"label": "取水（+8 水源）",
				"desc": "一次性提取井内清泉（+8 水源），之后不可再献金币求图。",
				"cost": {},
				"reward": {"water": 8},
				"outcome": "water_taken",
			},
			{
				"id": "offer_gold",
				"label": "投币求图（-2 金币）",
				"desc": "投入 2 金币换取 1 张蓝图，之后不可再从古井取水。",
				"cost": {"gold": 2},
				"reward": {"blueprint": 1},
				"outcome": "blueprint_taken",
			},
		],
	},
	"mine_shaft": {
		"name": "废弃矿洞",
		"summary": "岩壁间半掩的旧日采矿坑道，矿灯架上还留着尚未采尽的富矿露头。",
		"sprite": "res://assets/sprites/bld_iron_mine.png",
		"outcomes": {
			"surveyed": {"label": "已勘查矿洞", "desc": "矿脉坑道已完成勘查，已采集露出地表的 3 单位铁矿。"},
		},
		"actions": [
			{
				"id": "survey",
				"label": "勘查矿洞（+3 铁矿）",
				"desc": "记录矿脉勘查档案并采出 3 铁矿，供后续拓展利用。",
				"cost": {},
				"reward": {"ore": 3},
				"outcome": "surveyed",
			},
		],
	},
}


## Returns true if ltype is one of the supported landmark types.
static func is_valid_type(ltype: String) -> bool:
	return CATALOG.has(ltype)


## Builds a deterministic signed-safe 63-bit chunk hash from world_seed and coordinates.
static func chunk_seed(world_seed: int, cx: int, cy: int) -> int:
	var m: int = 0x7FFFFFFFFFFFFFFF
	var a: int = (world_seed * 83492791) & m
	var b: int = (cx * 73856093) & m
	var c: int = (cy * 19349663) & m
	# Distinguish signs & axis swaps explicitly
	var sign_bits: int = ((1 if cx < 0 else 0) << 1) | (1 if cy < 0 else 0)
	var h: int = (a ^ b ^ (c * 3 + 17) ^ (sign_bits * 2654435761)) & m
	h = ((h ^ (h >> 30)) * 0x2545F4914F6CDD1D) & m
	h = ((h ^ (h >> 27)) * 0x1B8735932B592117) & m
	return (h ^ (h >> 31)) & m


## Formats a canonical landmark ID using chunk coordinates and global cell coordinates.
static func make_landmark_id(cpos: Vector2i, cell: Vector2i) -> String:
	return "%d,%d:%d,%d" % [cpos.x, cpos.y, cell.x, cell.y]


## Returns true when cell lies inside the central town plaza exclusion zone.
static func is_plaza_cell(cell: Vector2i) -> bool:
	return Vector2(float(cell.x), float(cell.y)).length() < PLAZA_CLEAR_RADIUS


## Returns the human-readable title of a landmark given its current outcome.
static func get_display_name(ltype: String, outcome: String = "") -> String:
	var def: Dictionary = CATALOG.get(ltype, {})
	if def.is_empty():
		return ltype
	if not outcome.is_empty():
		var outs: Dictionary = def.get("outcomes", {})
		if outs.has(outcome):
			return str((outs[outcome] as Dictionary).get("label", def.get("name", ltype)))
	return str(def.get("name", ltype))


## Returns deterministic chunk candidate metadata or {} when chunk stays empty or is the center chunk.
static func get_chunk_candidate_slots(world_seed: int, cpos: Vector2i, chunk_size: int = 12) -> Dictionary:
	if cpos == Vector2i.ZERO or chunk_size <= 0:
		return {}
	var rng := RandomNumberGenerator.new()
	rng.seed = chunk_seed(world_seed, cpos.x, cpos.y)
	if rng.randf() >= CHUNK_SPAWN_CHANCE:
		return {}

	var ltype: String = TYPE_ORDER[rng.randi_range(0, TYPE_ORDER.size() - 1)]
	var total: int = chunk_size * chunk_size
	var indices: Array[int] = []
	indices.resize(total)
	for i in range(total):
		indices[i] = i

	var want: int = mini(CANDIDATE_SLOTS_PER_CHUNK, total)
	var cells: Array[Vector2i] = []
	for k in range(want):
		var pick_idx: int = rng.randi_range(k, total - 1)
		var chosen: int = indices[pick_idx]
		indices[pick_idx] = indices[k]
		indices[k] = chosen
		var lx: int = chosen % chunk_size
		var ly: int = int(chosen / chunk_size)
		cells.append(Vector2i(cpos.x * chunk_size + lx, cpos.y * chunk_size + ly))

	return {"type": ltype, "cells": cells}


## Returns deterministically ordered candidate cells in [min_dist..max_dist], then (max_dist..fallback_max_dist].
static func get_first_village_candidate_cells(
	world_seed: int,
	min_dist: int = FIRST_RING_MIN_DIST,
	max_dist: int = FIRST_RING_MAX_DIST,
	fallback_max_dist: int = FIRST_RING_FALLBACK_DIST
) -> Array[Vector2i]:
	var primary: Array[Vector2i] = []
	var secondary: Array[Vector2i] = []
	for y in range(-fallback_max_dist, fallback_max_dist + 1):
		for x in range(-fallback_max_dist, fallback_max_dist + 1):
			var c := Vector2i(x, y)
			var d: float = Vector2(float(x), float(y)).length()
			if d >= float(min_dist) and d <= float(max_dist):
				primary.append(c)
			elif d > float(max_dist) and d <= float(fallback_max_dist):
				secondary.append(c)

	var rng := RandomNumberGenerator.new()
	rng.seed = chunk_seed(world_seed, 4099, -4099)
	_shuffle_cells(primary, rng)
	_shuffle_cells(secondary, rng)

	var combined: Array[Vector2i] = []
	combined.append_array(primary)
	combined.append_array(secondary)
	return combined


static func _shuffle_cells(arr: Array[Vector2i], rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: Vector2i = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


## Evaluates available actions and exact resource shortages for a landmark given snapshot resources.
static func build_action_states(landmark: Dictionary, resources: Dictionary) -> Array[Dictionary]:
	var ltype: String = str(landmark.get("type", ""))
	var outcome: String = str(landmark.get("outcome", ""))
	var def: Dictionary = CATALOG.get(ltype, {})
	var resolved: bool = not outcome.is_empty()
	var out: Array[Dictionary] = []

	for act in def.get("actions", []):
		if not (act is Dictionary):
			continue
		var cost: Dictionary = act.get("cost", {})
		var missing: Dictionary = {}
		for rk in cost.keys():
			var need: int = int(cost[rk])
			var have: int = int(resources.get(str(rk), 0))
			if have < need:
				missing[str(rk)] = need - have

		var enabled: bool = not resolved and missing.is_empty()
		var reason: String = ""
		if resolved:
			reason = "已完成抉择"
		elif not missing.is_empty():
			var parts: Array[String] = []
			for mk in missing.keys():
				parts.append("缺 %d %s" % [int(missing[mk]), GameData.get_resource_name(str(mk))])
			reason = "、".join(parts)

		out.append({
			"id": str(act.get("id", "")),
			"label": str(act.get("label", "")),
			"desc": str(act.get("desc", "")),
			"cost": cost.duplicate(),
			"reward": (act.get("reward", {}) as Dictionary).duplicate(),
			"outcome": str(act.get("outcome", "")),
			"followup_event": str(act.get("followup_event", "")),
			"enabled": enabled,
			"missing": missing,
			"reason": reason,
		})
	return out
