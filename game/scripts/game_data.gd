## Godot 4.5+ · res://scenes/main.tscn
## Autoload: expose content constants, cached icons and pending save selection.
extends Node

const TownCatalog = preload("res://content/town.gd")
const BuildingsCatalog = preload("res://content/buildings.gd")
const TradeCatalog = preload("res://content/trade.gd")
const ResearchCatalog = preload("res://content/research.gd")
const PeopleCatalog = preload("res://content/people.gd")
const EncountersCatalog = preload("res://content/encounters.gd")
const GarrisonCatalog = preload("res://content/garrison.gd")
const IconsCatalog = preload("res://content/icons.gd")
const CropsCatalog = preload("res://content/crops.gd")
const RanksCatalog = preload("res://content/ranks.gd")
const ContentRegistry = preload("res://content/content_registry.gd")
const PackLoader = preload("res://content/pack_loader.gd")

const TILE_SIZE: int = 48
const CHUNK_SIZE: int = 12 # 12x12 tiles = 576x576 px per procedural chunk

const SAVE_KEY: String = "frontier_town_save_v2"
const BEST_KEY: String = "frontier_town_best_v2"

var pending_load_save: bool = false
var cached_save_data: Dictionary = {}
var selected_difficulty: int = 1 # 0=休闲, 1=标准生存(默认), 2=严酷荒野
var force_world_seed: int = -1

const DIFFICULTIES: Array[Dictionary] = TownCatalog.DIFFICULTIES

const TAX_RATES: Array[Dictionary] = TownCatalog.TAX_RATES

const CATEGORIES: Array[Dictionary] = TownCatalog.CATEGORIES

const BUILDINGS: Dictionary = BuildingsCatalog.BUILDINGS

const SEASONS: Array[Dictionary] = TownCatalog.SEASONS

const MARKET_TRADES: Array[Dictionary] = TradeCatalog.MARKET_TRADES

const EXPEDITIONS: Array[Dictionary] = TownCatalog.EXPEDITIONS

const MILESTONES: Array[Dictionary] = TownCatalog.MILESTONES

const TECH_BRANCHES: Array[Dictionary] = ResearchCatalog.TECH_BRANCHES

const TECHNOLOGIES: Dictionary = ResearchCatalog.TECHNOLOGIES

const VILLAGER_NAMES: Array[String] = PeopleCatalog.VILLAGER_NAMES

const ENEMY_DEFS: Dictionary = EncountersCatalog.ENEMY_DEFS



const HERO_NAME: String = GarrisonCatalog.HERO_NAME
const HERO_TITLE: String = GarrisonCatalog.HERO_TITLE
const HERO_MAX_LEVEL: int = GarrisonCatalog.HERO_MAX_LEVEL
const GARRISON_MAX_LEVEL: int = GarrisonCatalog.GARRISON_MAX_LEVEL

const HERO_WEAPONS: Array[Dictionary] = GarrisonCatalog.HERO_WEAPONS

const HERO_ARMORS: Array[Dictionary] = GarrisonCatalog.HERO_ARMORS

const GUARD_GEAR_TIERS: Array[Dictionary] = GarrisonCatalog.GUARD_GEAR_TIERS

const HERO_ABILITIES: Dictionary = GarrisonCatalog.HERO_ABILITIES


func get_hero_xp_needed(level: int) -> int:
	if level >= HERO_MAX_LEVEL:
		return 0
	var lv := maxi(1, level)
	return 60 + (lv - 1) * 45 + (lv - 1) * (lv - 1) * 15


func get_garrison_xp_needed(level: int) -> int:
	if level >= GARRISON_MAX_LEVEL:
		return 0
	var lv := maxi(1, level)
	return 50 + (lv - 1) * 40 + (lv - 1) * (lv - 1) * 12


func get_hero_weapon_def(tier: int) -> Dictionary:
	return HERO_WEAPONS[clampi(tier, 0, HERO_WEAPONS.size() - 1)]


func get_hero_armor_def(tier: int) -> Dictionary:
	return HERO_ARMORS[clampi(tier, 0, HERO_ARMORS.size() - 1)]


func get_guard_gear_def(tier: int) -> Dictionary:
	return GUARD_GEAR_TIERS[clampi(tier, 0, GUARD_GEAR_TIERS.size() - 1)]


func get_techs_by_branch(branch_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for t in TECHNOLOGIES.values():
		if str(t["branch"]) == branch_id:
			out.append(t)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["tier"]) < int(b["tier"])
	)
	return out


func get_difficulty_cfg() -> Dictionary:
	var idx := clampi(selected_difficulty, 0, DIFFICULTIES.size() - 1)
	return DIFFICULTIES[idx]


func get_resource_name(res_id: String) -> String:
	match res_id:
		"wood": return "木材"
		"stone": return "石料"
		"ore": return "铁矿"
		"iron": return "精铁"
		"tools": return "武器"
		"food": return "小麦"
		"flour": return "面粉"
		"ration": return "面包"
		"water": return "水源"
		"gold": return "金币"
		"blueprint": return "蓝图"
		"wool": return "羊毛"
		"cloth": return "布匹"
		"clothes": return "衣物"
		"fruit": return "鲜果"
		"ale": return "麦酒"
	return res_id


func get_resource_short(res_id: String) -> String:
	match res_id:
		"wood": return "木"
		"stone": return "石"
		"ore": return "矿"
		"iron": return "铁"
		"tools": return "武"
		"food": return "麦"
		"flour": return "粉"
		"ration": return "包"
		"water": return "水"
		"gold": return "金"
		"blueprint": return "图"
		"wool": return "毛"
		"cloth": return "布"
		"clothes": return "衣"
		"fruit": return "果"
		"ale": return "酒"
	return res_id.left(1)


var _icon_cache: Dictionary = {}

const _RESOURCE_ICON_PATHS: Dictionary = IconsCatalog._RESOURCE_ICON_PATHS


func get_resource_icon(res_id: String) -> Texture2D:
	if _icon_cache.has(res_id):
		return _icon_cache[res_id]
	var path: String = str(_RESOURCE_ICON_PATHS.get(res_id, ""))
	if path.is_empty():
		return null
	var tex: Texture2D = load(path)
	_icon_cache[res_id] = tex
	return tex


func get_upgrade_cost(btype: String, current_level: int) -> Dictionary:
	var bdef: Dictionary = BUILDINGS.get(btype, {})
	if bdef.is_empty() or current_level >= 3:
		return {}
	if btype == "wall":
		if current_level == 1:
			return {"stone": 6, "wood": 2, "gold": 4}
		return {"stone": 10, "iron": 1, "gold": 8}
	var base_cost: Dictionary = bdef.get("cost", {})
	var mult := 1.35 if current_level == 1 else 2.1
	var out: Dictionary = {}
	for k in base_cost.keys():
		if k == "blueprint":
			continue
		out[k] = maxi(4, int(round(float(base_cost[k]) * mult)))
	if current_level == 1:
		out["gold"] = int(out.get("gold", 0)) + 16
		out["iron"] = int(out.get("iron", 0)) + 2
	else:
		out["gold"] = int(out.get("gold", 0)) + 36
		out["iron"] = int(out.get("iron", 0)) + 4
		if bool(bdef.get("is_turret", false)) or btype == "barracks" or btype == "repair_pylon":
			out["tools"] = int(out.get("tools", 0)) + 2
		out["blueprint"] = 1
	return out


func create_ui_theme() -> Theme:
	return UITheme.build_theme()


func check_has_save() -> bool:
	var res: Dictionary = await PillowfortStorage.get_value(SAVE_KEY, null)
	if res.get("ok", false) and res.get("data") is Dictionary:
		cached_save_data = res["data"]
		return not cached_save_data.is_empty()
	return false


# --- Pastoral Feature 1: Seasonal Specialty Crops ---

var SEASONAL_CROP_ORDER: Array[String] = CropsCatalog.SEASONAL_CROP_ORDER.duplicate()

var SEASONAL_CROPS: Dictionary = CropsCatalog.SEASONAL_CROPS.duplicate(true)
var active_content_packs: Array[Dictionary] = []


## Registers a validated crop definition into the runtime registry without adding special production branches.
func register_crop_def(crop_def: Dictionary, source_file: String = "test_pack") -> Dictionary:
	var cid: String = str(crop_def.get("id", "")).strip_edges()
	if SEASONAL_CROPS.has(cid):
		return {"ok": false, "errors": [{"file": source_file, "field": "id", "id": cid, "code": "duplicate_id", "message": "作物编号重复: %s" % cid}]}
	var val: Dictionary = ContentRegistry.validate_crop(crop_def, source_file)
	if not bool(val.get("ok", false)):
		return val
	var normalized: Dictionary = crop_def.duplicate(true)
	if not normalized.has("season_label"):
		var s_arr: Array = normalized.get("seasons", [0])
		var first_s: int = clampi(int(s_arr[0]) if not s_arr.is_empty() else 0, 0, 3)
		normalized["season_label"] = str(SEASONS[first_s]["name"])
	if not normalized.has("sell_gold"):
		normalized["sell_gold"] = maxi(1, int(normalized.get("gold_price", 5)))
	if not normalized.has("crop_yield"):
		normalized["crop_yield"] = 3
	if not normalized.has("food_mult"):
		normalized["food_mult"] = 1.1
	if not normalized.has("color"):
		normalized["color"] = Color(0.75, 0.90, 0.45, 1.0)
	if not normalized.has("bonus_res"):
		normalized["bonus_res"] = ""
	if not normalized.has("bonus_amt"):
		normalized["bonus_amt"] = 0
	if not normalized.has("desc"):
		normalized["desc"] = str(normalized.get("name", cid))
	SEASONAL_CROPS[cid] = normalized
	if not SEASONAL_CROP_ORDER.has(cid):
		SEASONAL_CROP_ORDER.append(cid)
	_icon_cache.erase(cid)
	return {"ok": true, "errors": [], "id": cid}


## Resets runtime crops and loaded optional content packs back to base catalog.
func reset_custom_crops() -> void:
	SEASONAL_CROP_ORDER = CropsCatalog.SEASONAL_CROP_ORDER.duplicate()
	SEASONAL_CROPS = CropsCatalog.SEASONAL_CROPS.duplicate(true)
	active_content_packs.clear()
	_icon_cache.clear()


## Registers a validated pure-data content pack (and its crops if valid).
func register_content_packs(packs: Array) -> Dictionary:
	var val: Dictionary = PackLoader.validate_pack_set(packs)
	if not bool(val.get("ok", false)):
		return val
	reset_custom_crops()
	for pid in val.get("load_order", []):
		var p: Dictionary = (val["packs_by_id"] as Dictionary)[pid]
		active_content_packs.append(p.duplicate(true))
		var data_d: Dictionary = p.get("data", {}) if p.get("data") is Dictionary else {}
		if data_d.get("crops") is Array:
			for c_v in data_d["crops"] as Array:
				if c_v is Dictionary:
					var cid: String = str((c_v as Dictionary).get("id", ""))
					if not cid.is_empty() and not SEASONAL_CROPS.has(cid):
						register_crop_def(c_v as Dictionary, pid)
	return val


func get_default_crop_for_season(s_idx: int) -> String:
	match clampi(s_idx, 0, 3):
		0: return "golden_wheat"
		1: return "sun_melon"
		2: return "amber_pumpkin"
		3: return "frost_radish"
	return "golden_wheat"


func is_crop_suited_for_season(crop_id: String, s_idx: int) -> bool:
	var cdef: Dictionary = SEASONAL_CROPS.get(crop_id, {})
	if cdef.is_empty():
		return false
	var suited: Array = cdef.get("seasons", [])
	return suited.has(s_idx)


func get_item_name(item_id: String) -> String:
	if SEASONAL_CROPS.has(item_id):
		return str(SEASONAL_CROPS[item_id]["name"])
	return get_resource_name(item_id)


func get_item_icon(item_id: String) -> Texture2D:
	if _icon_cache.has(item_id):
		return _icon_cache[item_id]
	if SEASONAL_CROPS.has(item_id):
		var tex: Texture2D = load(str(SEASONAL_CROPS[item_id]["icon"]))
		_icon_cache[item_id] = tex
		return tex
	return get_resource_icon(item_id)


# --- Pastoral Feature 2: Villager Traits, Bonds, Gifting & Commissions ---

const BOND_TITLES: Array[String] = PeopleCatalog.BOND_TITLES

const GIFT_ITEM_IDS: Array[String] = PeopleCatalog.GIFT_ITEM_IDS

const VILLAGER_TRAITS: Array[Dictionary] = PeopleCatalog.VILLAGER_TRAITS


func get_trait_by_id(tid: String) -> Dictionary:
	for tr in VILLAGER_TRAITS:
		if str(tr["id"]) == tid:
			return tr
	return VILLAGER_TRAITS[0]


func get_gift_reaction(tid: String, item_id: String) -> Dictionary:
	var tr: Dictionary = get_trait_by_id(tid)
	var favs: Array = tr.get("favorites", [])
	var likes: Array = tr.get("likes", [])
	if favs.has(item_id):
		return {
			"tier": "favorite",
			"points": 38,
			"label": "挚爱!! (+38好感)",
			"quote": "太惊喜了！这正是我最梦寐以求的心头好！",
			"color": Color(1.0, 0.56, 0.72),
		}
	if likes.has(item_id):
		return {
			"tier": "like",
			"points": 22,
			"label": "喜欢! (+22好感)",
			"quote": "我很喜欢这份心意，谢谢你挂念着大家！",
			"color": Color(0.62, 0.98, 0.72),
		}
	return {
		"tier": "neutral",
		"points": 10,
		"label": "感谢 (+10好感)",
		"quote": "真是一份贴心的礼物，我会好好收下的。",
		"color": Color(0.95, 0.92, 0.72),
	}


# --- Noble Rank & Territory Prestige System ---

const NOBLE_RANKS: Array[Dictionary] = RanksCatalog.NOBLE_RANKS


func get_noble_rank_def(rank_idx: int) -> Dictionary:
	return NOBLE_RANKS[clampi(rank_idx, 0, NOBLE_RANKS.size() - 1)]


# --- Dynamic Market & Wandering Caravan Orders System ---

const SEASON_MARKET_HINTS: Array[String] = TradeCatalog.SEASON_MARKET_HINTS

const DYNAMIC_MARKET_ITEMS: Array[Dictionary] = TradeCatalog.DYNAMIC_MARKET_ITEMS


func get_dynamic_market_item(item_id: String) -> Dictionary:
	for it in DYNAMIC_MARKET_ITEMS:
		if str(it["id"]) == item_id:
			return it
	return {}


const CARAVAN_ORDER_TEMPLATES: Array[Dictionary] = TradeCatalog.CARAVAN_ORDER_TEMPLATES
