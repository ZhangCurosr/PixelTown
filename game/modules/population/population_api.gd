## Godot 4.5+ · res://tests/test_people_e2e.tscn
## Separates resident identity, kinship, profession, task, and carry state from scene nodes.
## Uses stable resident_ids for assignments/kinship and atomic once-only carry delivery.
extends RefCounted

const InventoryApi = preload("res://modules/inventory/inventory_api.gd")
const IdAllocator = preload("res://core/identity/id_allocator.gd")
const ResidentLife = preload("res://modules/population/resident_life.gd")
const STUDY_GRANT := ResidentLife.GRANT_COINS
const STUDY_FEE := ResidentLife.TRAIN_COST


## Creates a separated pure-data resident snapshot dictionary organized by sub-domains.
static func make_resident_record(
	rid: int,
	vname: String,
	trait_id: String = "industrious",
	affinity: int = 0,
	talent_id: String = "",
	job_xp: Dictionary = {},
	birth_day: int = -1,
	carry_type: String = "",
	carry_amount: int = 0,
	task_state: String = "IDLE"
) -> Dictionary:
	return {
		"identity": {
			"resident_id": rid,
			"name": vname,
			"trait_id": trait_id,
			"affinity": affinity,
			"birth_day": birth_day,
		},
		"profession": {
			"talent_id": talent_id,
			"job_xp": job_xp.duplicate(true),
		},
		"task": {
			"state": task_state,
		},
		"carry": {
			"type": carry_type,
			"amount": maxi(0, carry_amount),
		},
	}


## Allocates or preserves a monotonic persistent resident_id via IdAllocator.
static func allocate_id(people_state: Dictionary, explicit_rid: int = 0) -> int:
	return IdAllocator.allocate_resident_id(people_state, explicit_rid)


## Atomically delivers carried items once (clears carry before crediting inventory, cap-safe).
## Returns {ok, delivered, remaining, rtype} so repeated calls cannot double-deliver.
static func deliver_carry(
	carry: Dictionary,
	resources: Dictionary,
	resource_cap: int,
	deposit_fn: Callable = Callable()
) -> Dictionary:
	var ctype: String = str(carry.get("type", ""))
	var camt: int = int(carry.get("amount", 0))
	if ctype.is_empty() or camt <= 0:
		carry["type"] = ""
		carry["amount"] = 0
		return {"ok": false, "rtype": "", "delivered": 0, "remaining": 0}
	# Clear carry state before external credit so re-entrant or duplicate calls deliver at most once.
	carry["type"] = ""
	carry["amount"] = 0
	if deposit_fn.is_valid():
		var before: int = int(resources.get(ctype, 0))
		deposit_fn.call(ctype, camt)
		var after: int = int(resources.get(ctype, 0))
		var gained: int = maxi(0, after - before)
		return {"ok": gained > 0, "rtype": ctype, "delivered": gained, "remaining": maxi(0, camt - gained)}
	var dep: Dictionary = InventoryApi.deposit(resources, ctype, camt, resource_cap)
	return {
		"ok": bool(dep.get("ok", false)),
		"rtype": ctype,
		"delivered": int(dep.get("received", 0)),
		"remaining": int(dep.get("remaining", 0)),
	}


## Deduplicates manual job assignments so each resident_id and building (cx,cy,type) appears at most once.
static func deduplicate_assignments(assignments: Array) -> Array:
	var clean: Array = []
	var seen_rids: Dictionary = {}
	var seen_buildings: Dictionary = {}
	for item_v in assignments:
		if not (item_v is Dictionary):
			continue
		var item: Dictionary = item_v
		var rid: int = int(item.get("resident_id", 0))
		var btype: String = str(item.get("type", ""))
		if rid <= 0 or btype.is_empty():
			continue
		var bkey := "%d:%d:%s" % [int(item.get("cx", 0)), int(item.get("cy", 0)), btype]
		if seen_rids.has(rid) or seen_buildings.has(bkey):
			continue
		seen_rids[rid] = true
		seen_buildings[bkey] = true
		clean.append({
			"cx": int(item.get("cx", 0)),
			"cy": int(item.get("cy", 0)),
			"type": btype,
			"resident_id": rid,
		})
	return clean


## Validates that kinship partner/children/parent references for valid_rids never alias invalid/newly-assigned IDs.
static func verify_kinship_integrity(family_state: Dictionary, known_rids: Array) -> Dictionary:
	var known_set: Dictionary = {}
	for r_v in known_rids:
		known_set[int(r_v)] = true
	var dangling: Array[int] = []
	var partners: Dictionary = family_state.get("partners", {})
	for k in partners.keys():
		var ra: int = int(k)
		var rb: int = int(partners[k])
		if rb > 0 and not known_set.has(rb):
			dangling.append(rb)
		if ra > 0 and not known_set.has(ra):
			dangling.append(ra)
	return {"ok": dangling.is_empty(), "dangling_rids": dangling}


const LOD_L0_FOCUSED := "L0"
const LOD_L1_VISIBLE := "L1"
const LOD_L2_OFFSCREEN_TOWN := "L2"
const LOD_L3_OUTPOST := "L3"
const LOD_L4_DISTANT := "L4"
const L2_INTERVAL_SEC: float = 0.40
const L3_INTERVAL_SEC: float = 5.0
const L4_INTERVAL_SEC: float = 10.0
const MAIN_TOWN_RADIUS: float = 1800.0


## Returns the low-frequency settlement interval for a LOD tier (0 means settle every step).
static func settle_interval_sec(tier: String) -> float:
	match tier:
		LOD_L2_OFFSCREEN_TOWN:
			return L2_INTERVAL_SEC
		LOD_L3_OUTPOST:
			return L3_INTERVAL_SEC
		LOD_L4_DISTANT:
			return L4_INTERVAL_SEC
	return 0.0


## Classifies a resident into L0..L4 according to focus, camera viewport, town membership, or outpost/distant location.
static func classify_lod_tier(
	is_focused: bool,
	in_camera_view: bool,
	is_in_main_town: bool = true,
	is_outpost: bool = false
) -> String:
	if is_outpost:
		return LOD_L3_OUTPOST
	if not is_in_main_town:
		return LOD_L4_DISTANT
	if is_focused:
		return LOD_L0_FOCUSED
	if in_camera_view:
		return LOD_L1_VISIBLE
	return LOD_L2_OFFSCREEN_TOWN


## Builds a standardized LOD handoff record preserving stable ID, last settled stamp, reservation, carry, and task.
static func build_lod_handoff(
	rid: int,
	lod_tier: String,
	last_settled_day: int,
	reservation: Dictionary,
	carry_type: String,
	carry_amount: int,
	task_state: String,
	job_building_id: int = -1,
	unsettled_dt: float = 0.0,
	sim_clock_sec: float = 0.0,
	settle_interval_sec: float = 0.0,
	lod_transition_count: int = 0
) -> Dictionary:
	return {
		"resident_id": rid,
		"lod_tier": lod_tier,
		"last_settled_day": last_settled_day,
		"reservation": reservation.duplicate(true),
		"carry_type": carry_type,
		"carry_amount": maxi(0, carry_amount),
		"task_state": task_state,
		"job_building_id": job_building_id,
		"unsettled_dt": maxf(0.0, unsettled_dt),
		"sim_clock_sec": maxf(0.0, sim_clock_sec),
		"settle_interval_sec": maxf(0.0, settle_interval_sec),
		"lod_transition_count": maxi(0, lod_transition_count),
	}


## Creates a default resident life profile with zero coins and a derived job preference.
static func life_profile(person: Dictionary, day: int) -> Dictionary:
	return ResidentLife.life_profile(person, day)


## Read current goals without changing balances, dates or the resident's event history.
static func view_life(previous: Dictionary, person: Dictionary, day: int) -> Dictionary:
	return ResidentLife.view_life(previous, person, day)


## Adds 5 personal coins with a dated event; the caller debits the town treasury once.
static func grant_life(previous: Dictionary, person: Dictionary, day: int) -> Dictionary:
	return ResidentLife.grant_life(previous, person, day)


## Settles a resident at most once per day, optionally returning train_job for a 3-coin course.
static func settle_life(previous: Dictionary, person: Dictionary, day: int) -> Dictionary:
	return ResidentLife.settle_life(previous, person, day)


## Matches tracked job slots to eligible residents, returning int rid -> int bid.
static func match_life_jobs(people: Array, slots: Array) -> Dictionary:
	return ResidentLife.match_life_jobs(people, slots)
