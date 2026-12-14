# Usage: var q := Outpost.get_founding_quote(...)
# Runtime: Godot 4.8 GDScript (pure static outpost founding rules, consumption/production & ledger).
# Does: Defines farm_outpost & mine_outpost routes, read-only founding quotes, strict adult eligibility filtering,
# daily food/water consumption before production with halt-on-shortage, and bounded (20) accounting ledger.
# Does not: Mutate scene tree villagers directly or bypass controller resources.
class_name Outpost
extends RefCounted

const UNLOCK_RANK_INDEX: int = 2
const MIN_MAIN_ADULTS_TO_FOUND: int = 4
const MIN_MAIN_ADULTS_LEFT: int = 2
const MAX_OUTPOST_POP: int = 4
const MIN_OUTPOST_POP_LEFT: int = 1
const NAME_MAX_LEN: int = 10
const STOCK_CAP: int = 100
const LEDGER_CAP: int = 20

const BUILD_COST: Dictionary = {"wood": 30, "stone": 20}
const INIT_TRANSFER: Dictionary = {"food": 20, "water": 20}

const ROUTES: Dictionary = {
	"farm_outpost": {
		"id": "farm_outpost",
		"name": "农庄分镇",
		"short_name": "农庄",
		"prod_item": "food",
		"prod_per_person": 3,
		"desc": "每人每日消耗 1 小麦、1 清水，稳定产出 3 小麦。",
	},
	"mine_outpost": {
		"id": "mine_outpost",
		"name": "矿镇分镇",
		"short_name": "矿镇",
		"prod_item": "ore",
		"prod_per_person": 2,
		"desc": "每人每日消耗 1 小麦、1 清水，稳定采出 2 铁矿。",
	},
}


## Creates a fresh un-founded extensions.outpost dictionary.
static func make_default_state() -> Dictionary:
	return {
		"exists": false,
		"outpost_id": 1,
		"name": "",
		"route": "",
		"founded_day": 0,
		"last_settled_day": 0,
		"stock": {"wood": 0, "stone": 0, "food": 0, "water": 0, "ore": 0},
		"residents": [],
		"next_shipment_id": 1,
		"shipments": [],
		"ledger": [],
		"last_daily_note": "",
	}


## Sanitizes loaded extensions.outpost dictionary after JSON roundtrips.
static func sanitize_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = make_default_state()
	out["exists"] = bool(raw.get("exists", false))
	out["outpost_id"] = maxi(1, int(raw.get("outpost_id", 1)))
	out["name"] = str(raw.get("name", ""))
	var rt: String = str(raw.get("route", ""))
	out["route"] = rt if ROUTES.has(rt) else ""
	out["founded_day"] = maxi(0, int(raw.get("founded_day", 0)))
	out["last_settled_day"] = maxi(0, int(raw.get("last_settled_day", 0)))
	out["last_daily_note"] = str(raw.get("last_daily_note", ""))
	out["next_shipment_id"] = maxi(1, int(raw.get("next_shipment_id", 1)))

	if raw.get("stock") is Dictionary:
		var st: Dictionary = out["stock"]
		for k in st.keys():
			st[k] = clampi(int((raw["stock"] as Dictionary).get(k, 0)), 0, STOCK_CAP)
		out["stock"] = st

	if raw.get("residents") is Array:
		var rclean: Array = []
		for r in raw["residents"]:
			if r is Dictionary:
				var xp_clean: Dictionary = {}
				if (r as Dictionary).get("job_xp") is Dictionary:
					for jk in ((r as Dictionary)["job_xp"] as Dictionary).keys():
						xp_clean[str(jk)] = maxi(0, int(((r as Dictionary)["job_xp"] as Dictionary)[jk]))
				rclean.append({
					"resident_id": int((r as Dictionary).get("resident_id", 0)),
					"name": str((r as Dictionary).get("name", "")),
					"trait_id": str((r as Dictionary).get("trait_id", "")),
					"talent_id": str((r as Dictionary).get("talent_id", "")),
					"affinity": clampi(int((r as Dictionary).get("affinity", 0)), 0, 500),
					"gifts_today": clampi(int((r as Dictionary).get("gifts_today", 0)), 0, 2),
					"job_xp": xp_clean,
					"birth_day": int((r as Dictionary).get("birth_day", -1)),
					"appearance_variant": int((r as Dictionary).get("appearance_variant", 0)),
					"moved_day": int((r as Dictionary).get("moved_day", 1)),
				})
		out["residents"] = rclean

	if raw.get("shipments") is Array:
		var sclean: Array = []
		for b in raw["shipments"]:
			if b is Dictionary:
				sclean.append({
					"id": maxi(1, int((b as Dictionary).get("id", 1))),
					"origin": str((b as Dictionary).get("origin", "main")),
					"dir": str((b as Dictionary).get("dir", "to_main")),
					"item": str((b as Dictionary).get("item", "")),
					"qty": clampi(int((b as Dictionary).get("qty", 1)), 1, ShipmentRules.MAX_QTY),
					"send_day": maxi(1, int((b as Dictionary).get("send_day", 1))),
					"arrive_day": maxi(1, int((b as Dictionary).get("arrive_day", 1))),
					"status": str((b as Dictionary).get("status", "in_transit")),
					"returned": bool((b as Dictionary).get("returned", false)),
				})
		out["shipments"] = sclean

	if raw.get("ledger") is Array:
		var lclean: Array = []
		for item in raw["ledger"]:
			if item is Dictionary:
				lclean.append((item as Dictionary).duplicate(true))
		while lclean.size() > LEDGER_CAP:
			lclean.remove_at(0)
		out["ledger"] = lclean
	return out


## Read-only founding quote evaluating rank, met neighbors, adults, costs, and initial transfer without mutating inputs.
static func get_founding_quote(outpost_state: Dictionary, main_resources: Dictionary, noble_rank_idx: int, met_factions_count: int, total_in_town_adults: int, eligible_count: int) -> Dictionary:
	var reasons: Array[String] = []
	if bool(outpost_state.get("exists", false)):
		reasons.append("当前已有分镇，暂仅开放一座分镇")
	if noble_rank_idx < UNLOCK_RANK_INDEX:
		reasons.append("爵位需达到下标 %d（边境男爵）" % UNLOCK_RANK_INDEX)
	if met_factions_count < 1:
		reasons.append("需先在邻邦外交结识至少 1 家聚落")
	if total_in_town_adults < MIN_MAIN_ADULTS_TO_FOUND:
		reasons.append("主镇在镇成年人需至少 %d 名（现有 %d）" % [MIN_MAIN_ADULTS_TO_FOUND, total_in_town_adults])
	if eligible_count < 2:
		reasons.append("符合派遣条件的独立成年人不足 2 名（需无伴侣、无未成年子女、未远征/躲藏/带货）")

	var shortages: Dictionary = {}
	var total_needed: Dictionary = {}
	for k in BUILD_COST.keys():
		total_needed[str(k)] = int(total_needed.get(str(k), 0)) + int(BUILD_COST[k])
	for k in INIT_TRANSFER.keys():
		total_needed[str(k)] = int(total_needed.get(str(k), 0)) + int(INIT_TRANSFER[k])
	for rk in total_needed.keys():
		var need: int = int(total_needed[rk])
		var have: int = int(main_resources.get(str(rk), 0))
		if have < need:
			shortages[str(rk)] = need - have
			reasons.append("%s不足（需 %d，现有 %d）" % [GameData.get_resource_name(str(rk)), need, have])

	return {
		"ok": reasons.is_empty(),
		"reasons": reasons,
		"build_cost": BUILD_COST.duplicate(),
		"init_transfer": INIT_TRANSFER.duplicate(),
		"total_cost": total_needed,
		"shortages": shortages,
	}


## Settles one day of outpost food/water consumption BEFORE production; halts all work if food or water is short.
static func settle_daily(state: Dictionary, cur_day: int) -> Dictionary:
	if not bool(state.get("exists", false)):
		return {"settled": false, "halted": false}
	if cur_day <= int(state.get("last_settled_day", 0)) or cur_day <= int(state.get("founded_day", 0)):
		return {"settled": false, "halted": false}
	state["last_settled_day"] = cur_day

	var residents: Array = state.get("residents", [])
	var pop: int = residents.size()
	if pop <= 0:
		state["last_daily_note"] = "第 %d 天：分镇空置无开销与产出" % cur_day
		return {"settled": true, "halted": false, "consumed": {}, "produced": {}, "overflow": {}}

	var stock: Dictionary = state.get("stock", {})
	var cur_f: int = int(stock.get("food", 0))
	var cur_w: int = int(stock.get("water", 0))
	if cur_f < pop or cur_w < pop:
		var gaps: Array[String] = []
		if cur_f < pop:
			gaps.append("缺小麦 %d" % (pop - cur_f))
		if cur_w < pop:
			gaps.append("缺清水 %d" % (pop - cur_w))
		var note: String = "口粮短缺全镇停工（%s），未扣部分口粮" % "、".join(gaps)
		state["last_daily_note"] = note
		append_ledger(state, cur_day, "halt", note, {})
		return {"settled": true, "halted": true, "gaps": gaps, "consumed": {}, "produced": {}, "overflow": {}}

	stock["food"] = cur_f - pop
	stock["water"] = cur_w - pop
	var consumed: Dictionary = {"food": pop, "water": pop}

	var rdef: Dictionary = ROUTES.get(str(state.get("route", "farm_outpost")), ROUTES["farm_outpost"])
	var pitem: String = str(rdef["prod_item"])
	var raw_prod: int = int(rdef["prod_per_person"]) * pop
	var before_p: int = int(stock.get(pitem, 0))
	var add_p: int = mini(raw_prod, maxi(0, STOCK_CAP - before_p))
	var overflow_p: int = raw_prod - add_p
	stock[pitem] = before_p + add_p
	state["stock"] = stock

	var ov_txt: String = ("（满仓溢出 %d 未入库）" % overflow_p) if overflow_p > 0 else ""
	var prod_name: String = GameData.get_resource_name(pitem)
	var note_ok: String = "消耗 %d 小麦、%d 清水；实产 +%d %s%s" % [pop, pop, add_p, prod_name, ov_txt]
	state["last_daily_note"] = note_ok
	append_ledger(state, cur_day, "daily", note_ok, {"food": -pop, "water": -pop, pitem: add_p})
	return {
		"settled": true,
		"halted": false,
		"consumed": consumed,
		"produced": {pitem: add_p},
		"overflow": {pitem: overflow_p} if overflow_p > 0 else {},
	}


## Appends one entry to the bounded (LEDGER_CAP = 20) outpost accounting log.
static func append_ledger(state: Dictionary, day_num: int, kind: String, detail: String, deltas: Dictionary) -> void:
	var ledger: Array = state.get("ledger", [])
	ledger.append({
		"day": day_num,
		"kind": kind,
		"detail": detail,
		"deltas": deltas.duplicate(),
	})
	while ledger.size() > LEDGER_CAP:
		ledger.remove_at(0)
	state["ledger"] = ledger
