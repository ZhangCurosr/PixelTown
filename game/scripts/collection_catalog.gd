# Usage: var res := CollectionCatalog.grant(collection_state, "sign", 1, cur_day)
# Runtime: Godot 4.8 GDScript (pure static collection catalog, harvest drop counters, and set reward rules).
# Does: Defines 2 collectible sets (homeland, nature) of 3 unique items each, manages bag/donated/claimed state
# independently of resource_cap, accumulates harvest yields per 12 units, and preserves unknown keys across saves.
# Does not: Deduct or grant settlement gold/blueprints directly or open scene UI nodes.
class_name CollectionCatalog
extends RefCounted

const SELL_PRICE_GOLD: int = 5
const HARVEST_THRESHOLD: int = 12

const ITEM_ORDER: Array[String] = ["sign", "rope", "lamp", "resin", "cluster", "pit"]
const UNDERGROUND_ORDER: Array[String] = ["fossil"]
const SET_ORDER: Array[String] = ["homeland", "nature"]

const ITEMS: Dictionary = {
	"sign": {
		"id": "sign",
		"name": "旧门牌",
		"set_id": "homeland",
		"source_hint": "雾中旧村地标结算",
		"icon_path": "res://assets/sprites/col_sign.png",
		"lore": "旧日林间木屋的铜饰门牌，背面还刻着先驱者的门牌号。",
	},
	"rope": {
		"id": "rope",
		"name": "井绳",
		"set_id": "homeland",
		"source_hint": "荒野古井地标结算",
		"icon_path": "res://assets/sprites/col_rope.png",
		"lore": "浸过井水却依然坚韧的麻绳，绳头铜环已磨得温润发亮。",
	},
	"lamp": {
		"id": "lamp",
		"name": "矿灯",
		"set_id": "homeland",
		"source_hint": "废弃矿洞勘查",
		"icon_path": "res://assets/sprites/col_lamp.png",
		"lore": "老式黄铜矿灯，灯罩玻璃虽蒙尘仍能点亮温黄火光。",
	},
	"resin": {
		"id": "resin",
		"name": "树脂",
		"set_id": "nature",
		"source_hint": "累计实际采木每满 12 单位",
		"icon_path": "res://assets/sprites/col_resin.png",
		"lore": "老松干裂处凝结出的半透明琥珀，封着一枚完整细叶。",
	},
	"cluster": {
		"id": "cluster",
		"name": "晶簇",
		"set_id": "nature",
		"source_hint": "累计实际采晶石每满 12 单位",
		"icon_path": "res://assets/sprites/col_cluster.png",
		"lore": "多面共生的青碧晶簇，在室内微光下会折射出清透光晕。",
	},
	"pit": {
		"id": "pit",
		"name": "果核",
		"set_id": "nature",
		"source_hint": "累计实际采浆果每满 12 单位",
		"icon_path": "res://assets/sprites/col_pit.png",
		"lore": "古林野果中罕见抽芽的饱满果核，纹路紧致如木雕。",
	},
	"fossil": {
		"id": "fossil",
		"name": "远古化石",
		"set_id": "underground",
		"source_hint": "矿洞探险抵达「化石滩」",
		"icon_path": "res://assets/sprites/col_fossil.png",
		"lore": "深埋暗河岩层下的古生物菊石印痕，纹路细密完好。",
	},
}

const UNDERGROUND_INFO: Dictionary = {
	"id": "underground",
	"name": "地下发现",
}

const SETS: Dictionary = {
	"homeland": {
		"id": "homeland",
		"name": "乡土记忆",
		"items": ["sign", "rope", "lamp"],
		"reward": {"blueprint": 1},
		"reward_label": "1 张蓝图",
		"plaque": "乡土拾遗铭牌",
	},
	"nature": {
		"id": "nature",
		"name": "自然风物",
		"items": ["resin", "cluster", "pit"],
		"reward": {"gold": 20},
		"reward_label": "20 金币",
		"plaque": "自然博物铭牌",
	},
}

const LANDMARK_DROPS: Dictionary = {
	"old_village": "sign",
	"ancient_well": "rope",
	"mine_shaft": "lamp",
}

const HARVEST_DROPS: Dictionary = {
	"wood": "resin",
	"crystal": "cluster",
	"berry": "pit",
}


## Returns true if item_id is registered in the catalog.
static func is_valid_id(item_id: String) -> bool:
	return ITEMS.has(item_id)


## Creates an empty extensions.collection save state.
static func make_default_state() -> Dictionary:
	return {
		"bag": {},
		"discovered_day": {},
		"donated": {},
		"claimed_sets": {},
		"harvest_progress": {},
		"migrated_landmarks": {},
	}


## Sanitizes loaded collection dictionary while explicitly preserving unknown keys to avoid downgrade data loss.
static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	for dict_k in ["bag", "discovered_day", "harvest_progress"]:
		if raw.get(dict_k) is Dictionary:
			var clean_i: Dictionary = {}
			for k in (raw[dict_k] as Dictionary).keys():
				var v: int = int((raw[dict_k] as Dictionary)[k])
				if v > 0:
					clean_i[str(k)] = v
			out[dict_k] = clean_i
	for bool_k in ["donated", "claimed_sets", "migrated_landmarks"]:
		if raw.get(bool_k) is Dictionary:
			var clean_b: Dictionary = {}
			for k in (raw[bool_k] as Dictionary).keys():
				if bool((raw[bool_k] as Dictionary)[k]):
					clean_b[str(k)] = true
			out[bool_k] = clean_b
	return out


## Grants qty copies of item_id into bag, recording first discovery day without overwriting an existing one.
static func grant(state: Dictionary, item_id: String, qty: int, cur_day: int) -> Dictionary:
	if not is_valid_id(item_id) or qty <= 0:
		return {"ok": false, "reason": "未知或无效的藏品编号", "granted": 0, "first_discovery": false}
	var bag: Dictionary = state.get("bag", {})
	var ddays: Dictionary = state.get("discovered_day", {})
	var donated: Dictionary = state.get("donated", {})
	var first_time: bool = (int(bag.get(item_id, 0)) <= 0) and (not bool(donated.get(item_id, false))) and (not ddays.has(item_id))
	bag[item_id] = int(bag.get(item_id, 0)) + qty
	if not ddays.has(item_id):
		ddays[item_id] = maxi(1, cur_day)
	state["bag"] = bag
	state["discovered_day"] = ddays
	return {"ok": true, "reason": "", "granted": qty, "first_discovery": first_time, "new_qty": int(bag[item_id])}


## Permanently donates 1 copy of item_id from bag to showcase; rejects unknown, empty bag, or already-donated items.
static func donate(state: Dictionary, item_id: String) -> Dictionary:
	if not is_valid_id(item_id):
		return {"ok": false, "reason": "未知藏品编号"}
	var donated: Dictionary = state.get("donated", {})
	if bool(donated.get(item_id, false)):
		return {"ok": false, "reason": "该藏品已在展柜永久展出"}
	var bag: Dictionary = state.get("bag", {})
	var have: int = int(bag.get(item_id, 0))
	if have <= 0:
		return {"ok": false, "reason": "背包中没有该藏品"}
	if have <= 1:
		bag.erase(item_id)
	else:
		bag[item_id] = have - 1
	donated[item_id] = true
	state["bag"] = bag
	state["donated"] = donated
	return {"ok": true, "reason": "", "remaining": int(bag.get(item_id, 0))}


## Sells 1 extra bag copy for SELL_PRICE_GOLD after the item has already been donated to the showcase.
static func sell_extra(state: Dictionary, item_id: String) -> Dictionary:
	if not is_valid_id(item_id):
		return {"ok": false, "reason": "未知藏品编号"}
	var donated: Dictionary = state.get("donated", {})
	if not bool(donated.get(item_id, false)):
		return {"ok": false, "reason": "需先捐赠展出首件后才能出售多余件"}
	var bag: Dictionary = state.get("bag", {})
	var have: int = int(bag.get(item_id, 0))
	if have <= 0:
		return {"ok": false, "reason": "背包中没有多余藏品可出售"}
	if have <= 1:
		bag.erase(item_id)
	else:
		bag[item_id] = have - 1
	state["bag"] = bag
	return {"ok": true, "reason": "", "gold": SELL_PRICE_GOLD, "remaining": int(bag.get(item_id, 0))}


## Accumulates actual harvested units for node_type and grants 1 collectible per HARVEST_THRESHOLD units.
static func record_harvest(state: Dictionary, node_type: String, actual_taken: int, cur_day: int) -> Array[String]:
	var drops: Array[String] = []
	if actual_taken <= 0 or not HARVEST_DROPS.has(node_type):
		return drops
	var prog: Dictionary = state.get("harvest_progress", {})
	var total: int = int(prog.get(node_type, 0)) + actual_taken
	var gained: int = total / HARVEST_THRESHOLD
	var rem: int = total % HARVEST_THRESHOLD
	if rem > 0:
		prog[node_type] = rem
	else:
		prog.erase(node_type)
	state["harvest_progress"] = prog
	if gained > 0:
		var drop_id: String = str(HARVEST_DROPS[node_type])
		var res: Dictionary = grant(state, drop_id, gained, cur_day)
		if bool(res.get("ok", false)):
			for _i in range(gained):
				drops.append(drop_id)
	return drops


## Counts how many of the 6 catalog items are currently exhibited in the showcase.
static func get_donated_count(state: Dictionary) -> int:
	var donated: Dictionary = state.get("donated", {})
	var cnt: int = 0
	for id_str in ITEM_ORDER:
		if bool(donated.get(id_str, false)):
			cnt += 1
	return cnt


## Counts total spare items sitting in the collectible bag.
static func get_total_bag_count(state: Dictionary) -> int:
	var bag: Dictionary = state.get("bag", {})
	var total: int = 0
	for k in bag.keys():
		total += maxi(0, int(bag[k]))
	return total


## Returns true if all 3 distinct items in set_id are donated.
static func is_set_complete(state: Dictionary, set_id: String) -> bool:
	if not SETS.has(set_id):
		return false
	var donated: Dictionary = state.get("donated", {})
	var items: Array = (SETS[set_id] as Dictionary).get("items", [])
	for id_v in items:
		if not bool(donated.get(str(id_v), false)):
			return false
	return not items.is_empty()


## Marks set_id reward claimed once all 3 distinct items are exhibited; returns reward dictionary.
static func claim_set_reward(state: Dictionary, set_id: String) -> Dictionary:
	if not SETS.has(set_id):
		return {"ok": false, "reason": "未知套装编号"}
	if not is_set_complete(state, set_id):
		return {"ok": false, "reason": "套装尚未集齐全部 3 件展品"}
	var claimed: Dictionary = state.get("claimed_sets", {})
	if bool(claimed.get(set_id, false)):
		return {"ok": false, "reason": "该套装奖励已领取"}
	claimed[set_id] = true
	state["claimed_sets"] = claimed
	var reward: Dictionary = ((SETS[set_id] as Dictionary).get("reward", {}) as Dictionary).duplicate()
	return {"ok": true, "reason": "", "reward": reward, "plaque": str((SETS[set_id] as Dictionary).get("plaque", ""))}
