# Usage: ProfessionRules.compute_worker_speed_mult("green_thumb", "farm", 5)
# Runtime: Godot 4.8 GDScript (no external dependencies).
# Does: Defines villager profession talents, mastery ranks (apprentice/journeyman/master),
# deterministic talent rolling by world_seed and resident_id, and production speed multipliers.
# Does not: Hold runtime villager/building state or modify saves directly.
class_name ProfessionRules
extends RefCounted

const TRACKED_JOBS: Array[String] = ["farm", "iron_mine", "bakery"]

const JOB_NAMES: Dictionary = {
	"farm": "农田",
	"iron_mine": "铁矿场",
	"bakery": "面包房",
}

const TALENT_ORDER: Array[String] = ["green_thumb", "ore_sense", "artisan"]

const TALENTS: Dictionary = {
	"green_thumb": {
		"id": "green_thumb",
		"name": "绿手指",
		"job": "farm",
		"job_name": "农田",
		"bonus": 0.15,
	},
	"ore_sense": {
		"id": "ore_sense",
		"name": "识矿",
		"job": "iron_mine",
		"job_name": "铁矿场",
		"bonus": 0.15,
	},
	"artisan": {
		"id": "artisan",
		"name": "巧匠",
		"job": "bakery",
		"job_name": "面包房",
		"bonus": 0.15,
	},
}

const APPRENTICE_BONUS: float = 0.0
const JOURNEYMAN_BATCHES: int = 5
const JOURNEYMAN_BONUS: float = 0.10
const MASTER_BATCHES: int = 15
const MASTER_BONUS: float = 0.20


## Returns true if btype supports manual assignment and mastery tracking.
static func is_tracked_job(btype: String) -> bool:
	return TRACKED_JOBS.has(btype)


## Deterministically rolls a profession talent ID using an isolated RNG seeded by world_seed and resident_id.
static func roll_talent(world_seed: int, resident_id: int) -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(world_seed, resident_id))
	var idx: int = rng.randi_range(0, TALENT_ORDER.size() - 1)
	return TALENT_ORDER[idx]


## Returns a copy of the talent definition dictionary, or an empty dictionary if unknown.
static func get_talent_def(talent_id: String) -> Dictionary:
	if not TALENTS.has(talent_id):
		return {}
	return (TALENTS[talent_id] as Dictionary).duplicate()


## Returns the speed bonus (0.15 or 0.0) granted by talent_id when working at btype.
static func get_talent_bonus(talent_id: String, btype: String) -> float:
	if not TALENTS.has(talent_id):
		return 0.0
	var tdef: Dictionary = TALENTS[talent_id]
	if str(tdef.get("job", "")) == btype:
		return float(tdef.get("bonus", 0.0))
	return 0.0


## Returns mastery rank details for the given completed batch count (0->学徒, 5->熟手, 15->大师).
static func get_mastery_info(batches: int) -> Dictionary:
	var count: int = maxi(0, batches)
	if count >= MASTER_BATCHES:
		return {
			"title": "大师",
			"bonus": MASTER_BONUS,
			"batches": count,
			"next_threshold": -1,
			"to_next": 0,
			"is_max": true,
		}
	if count >= JOURNEYMAN_BATCHES:
		return {
			"title": "熟手",
			"bonus": JOURNEYMAN_BONUS,
			"batches": count,
			"next_threshold": MASTER_BATCHES,
			"to_next": MASTER_BATCHES - count,
			"is_max": false,
		}
	return {
		"title": "学徒",
		"bonus": APPRENTICE_BONUS,
		"batches": count,
		"next_threshold": JOURNEYMAN_BATCHES,
		"to_next": JOURNEYMAN_BATCHES - count,
		"is_max": false,
	}


## Computes the combined production speed multiplier (1 + talent + mastery) for a worker at btype.
static func compute_worker_speed_mult(talent_id: String, btype: String, batches: int) -> float:
	var t_bonus: float = get_talent_bonus(talent_id, btype)
	var m_info: Dictionary = get_mastery_info(batches)
	return 1.0 + t_bonus + float(m_info.get("bonus", 0.0))


## Returns display name for a tracked job type.
static func get_job_display_name(btype: String) -> String:
	return str(JOB_NAMES.get(btype, btype))
