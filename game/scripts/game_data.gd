## Godot 4.5+ · res://scripts/game_data.gd
## Autoload: expose content constants, cached icons, pending save selection, and the
## runtime content-pack registry loaded from res://content_packs/ and user://content_packs/.
## Reads pack JSON at startup, validates it through content/pack_loader.gd, and keeps the
## base catalog when a pack is rejected so an existing save is never overwritten by a
## partial registry. Never writes saves or pack files.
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

signal content_pack_load_failed(result: Dictionary)
signal content_pack_load_succeeded(result: Dictionary)

const CONTENT_PACK_DIRS: Array[String] = ["res://content_packs", "user://content_packs"]
const CONTENT_PACK_EXTENSION: String = ".json"

var last_content_pack_load: Dictionary = {}
var content_pack_notice: String = ""
var _content_pack_banner: CanvasLayer = null
var _content_pack_label: Label = null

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
	return IconsCatalog.get_resource_name(res_id)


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


# --- Pastoral Feature 1: Seasonal Specialty Crops & Content Packs ---

var SEASONAL_CROP_ORDER: Array[String] = CropsCatalog.SEASONAL_CROP_ORDER.duplicate()

var SEASONAL_CROPS: Dictionary = CropsCatalog.SEASONAL_CROPS.duplicate(true)
var active_content_packs: Array[Dictionary] = []
var active_content_items: Dictionary = {}


func _ready() -> void:
	reload_content_packs()


## Loads every pure-data pack from res://content_packs/ and user://content_packs/.
## Returns {ok, error, errors, files, loaded_ids, load_order}. On failure the base
## catalog stays active, a notice is shown, and no save or pack file is touched.
func reload_content_packs(dirs: Array = []) -> Dictionary:
	var scan: Dictionary = _scan_content_pack_files(dirs)
	if not bool(scan.get("ok", false)):
		return _fail_content_pack_load(scan.get("errors", []), scan.get("files", []))
	var val: Dictionary = register_content_packs(scan.get("packs", []))
	if not bool(val.get("ok", false)):
		return _fail_content_pack_load(val.get("errors", []), scan.get("files", []))
	var loaded_ids: Array[String] = []
	for p in active_content_packs:
		loaded_ids.append(str(p.get("id", "")))
	var result: Dictionary = {
		"ok": true,
		"error": "",
		"errors": [],
		"files": scan.get("files", []).duplicate(),
		"loaded_ids": loaded_ids,
		"load_order": (val.get("load_order", []) as Array).duplicate(),
	}
	last_content_pack_load = result.duplicate(true)
	content_pack_notice = ""
	_hide_content_pack_notice()
	content_pack_load_succeeded.emit(result.duplicate(true))
	return result


func _scan_content_pack_files(dirs: Array) -> Dictionary:
	var scan: Dictionary = {"ok": true, "packs": [], "files": [], "errors": []}
	var search_dirs: Array = CONTENT_PACK_DIRS if dirs.is_empty() else dirs
	var paths: Array[String] = []
	var seen: Dictionary = {}
	for dir_v in search_dirs:
		var dir_path: String = str(dir_v)
		var dir: DirAccess = DirAccess.open(dir_path)
		if dir == null:
			continue
		dir.list_dir_begin()
		var fname: String = dir.get_next()
		while fname != "":
			if not dir.current_is_dir() and not fname.begins_with(".") and fname.to_lower().ends_with(CONTENT_PACK_EXTENSION):
				var full_path: String = dir_path.path_join(fname)
				if not seen.has(full_path):
					seen[full_path] = true
					paths.append(full_path)
			fname = dir.get_next()
		dir.list_dir_end()
	paths.sort()
	for path in paths:
		var parsed: Dictionary = _read_content_pack_file(path)
		scan["files"].append(path)
		if bool(parsed.get("ok", false)):
			scan["packs"].append(parsed["pack"])
		else:
			scan["ok"] = false
			scan["errors"].append(parsed["error"])
	return scan


func _read_content_pack_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": {"file": path, "field": "manifest", "code": "unreadable_pack_file", "message": "内容包文件无法读取"}}
	var text: String = FileAccess.get_file_as_string(path)
	var json: JSON = JSON.new()
	var parse_err: int = json.parse(text)
	if parse_err != OK:
		return {
			"ok": false,
			"error": {
				"file": path,
				"field": "manifest",
				"code": "invalid_json",
				"line": json.get_error_line(),
				"message": "JSON 解析失败（第 %d 行）：%s" % [json.get_error_line(), json.get_error_message()],
			},
		}
	if not (json.data is Dictionary):
		return {"ok": false, "error": {"file": path, "field": "manifest", "code": "invalid_manifest", "message": "内容包根节点必须是对象"}}
	var pack: Dictionary = json.data as Dictionary
	pack["_source_file"] = path
	return {"ok": true, "pack": pack}


func _fail_content_pack_load(errors: Array, files: Array) -> Dictionary:
	_activate_base_content()
	var lines: Array[String] = []
	for err_v in errors:
		if err_v is Dictionary:
			lines.append(_format_content_pack_error(err_v as Dictionary))
	if lines.is_empty():
		lines.append("- 未知内容包错误")
	var detail: String = "\n".join(lines)
	var notice: String = "内容包加载失败，已保留基础内容与原档：\n%s" % detail
	var result: Dictionary = {
		"ok": false,
		"error": notice,
		"errors": errors.duplicate(true),
		"files": files.duplicate(),
		"loaded_ids": ["base"],
		"load_order": ["base"],
	}
	last_content_pack_load = result.duplicate(true)
	content_pack_notice = notice
	_show_content_pack_notice(notice)
	push_warning("CONTENT_PACK_LOAD_FAILED | %s" % detail.replace("\n", " | "))
	content_pack_load_failed.emit(result.duplicate(true))
	return result


func _format_content_pack_error(err: Dictionary) -> String:
	var source: String = str(err.get("file", err.get("source", err.get("pack_id", "?"))))
	return "- %s [%s] %s（%s）" % [source, str(err.get("field", "")), str(err.get("message", "")), str(err.get("code", ""))]


func _activate_base_content() -> void:
	reset_custom_crops()
	active_content_packs.append(PackLoader.make_base_manifest())


func get_content_pack_status() -> Dictionary:
	return last_content_pack_load.duplicate(true)


func get_content_pack_notice() -> String:
	return content_pack_notice


func has_content_pack_notice() -> bool:
	return not content_pack_notice.is_empty()


func is_content_pack_notice_visible() -> bool:
	return _content_pack_banner != null and is_instance_valid(_content_pack_banner) and _content_pack_banner.visible


func dismiss_content_pack_notice() -> void:
	_hide_content_pack_notice()
	content_pack_notice = ""


func _show_content_pack_notice(text: String) -> void:
	if text.is_empty():
		return
	if _content_pack_banner != null and is_instance_valid(_content_pack_banner):
		if _content_pack_label != null and is_instance_valid(_content_pack_label):
			_content_pack_label.text = text
		_content_pack_banner.visible = true
		return
	var layer := CanvasLayer.new()
	layer.name = "ContentPackNotice"
	layer.layer = 128
	var panel := PanelContainer.new()
	panel.theme = create_ui_theme()
	panel.position = Vector2(16.0, 16.0)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(820.0, 0.0)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_color_override("font_color", Color(1.0, 0.90, 0.60))
	var dismiss := Button.new()
	dismiss.text = "知道了"
	dismiss.pressed.connect(dismiss_content_pack_notice)
	row.add_child(label)
	row.add_child(dismiss)
	margin.add_child(row)
	panel.add_child(margin)
	layer.add_child(panel)
	add_child(layer)
	_content_pack_banner = layer
	_content_pack_label = label


func _hide_content_pack_notice() -> void:
	if _content_pack_banner != null and is_instance_valid(_content_pack_banner):
		_content_pack_banner.visible = false


## Registers a validated crop definition into the runtime registry without adding special production branches.
func register_crop_def(crop_def: Dictionary, source_file: String = "test_pack") -> Dictionary:
	var cid: String = str(crop_def.get("id", "")).strip_edges()
	if SEASONAL_CROPS.has(cid):
		return {"ok": false, "errors": [{"file": source_file, "field": "id", "id": cid, "code": "duplicate_id", "message": "作物编号重复: %s" % cid}]}
	var val: Dictionary = ContentRegistry.validate_crop(crop_def, source_file)
	if not bool(val.get("ok", false)):
		return val
	var normalized: Dictionary = _normalize_crop_def(crop_def, source_file)
	SEASONAL_CROPS[cid] = normalized
	if not SEASONAL_CROP_ORDER.has(cid):
		SEASONAL_CROP_ORDER.append(cid)
	_icon_cache.erase(cid)
	return {"ok": true, "errors": [], "id": cid}


func _normalize_crop_def(crop_def: Dictionary, source_file: String) -> Dictionary:
	var normalized: Dictionary = crop_def.duplicate(true)
	var cid: String = str(normalized.get("id", "")).strip_edges()
	normalized["id"] = cid
	var seasons_in: Array = normalized.get("seasons", [])
	var seasons_out: Array = []
	for s_v in seasons_in:
		seasons_out.append(clampi(int(s_v), 0, 3))
	normalized["seasons"] = seasons_out
	if not normalized.has("season_label"):
		var first_s: int = int(seasons_out[0]) if not seasons_out.is_empty() else 0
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
	normalized["_source_file"] = source_file
	return normalized


## Resets runtime crops, items and loaded optional content packs back to base catalog.
func reset_custom_crops() -> void:
	SEASONAL_CROP_ORDER = CropsCatalog.SEASONAL_CROP_ORDER.duplicate()
	SEASONAL_CROPS = CropsCatalog.SEASONAL_CROPS.duplicate(true)
	active_content_items.clear()
	active_content_packs.clear()
	_icon_cache.clear()


## Registers a validated pure-data content pack set atomically. Base is always included.
## On any error the previous crop/item/pack registry is left untouched.
func register_content_packs(packs: Array) -> Dictionary:
	var ordered: Array = []
	var has_base: bool = false
	for p_v in packs:
		if p_v is Dictionary and str((p_v as Dictionary).get("id", "")) == PackLoader.BASE_PACK_ID:
			has_base = true
	if has_base:
		for p_v in packs:
			if p_v is Dictionary and str((p_v as Dictionary).get("id", "")) == PackLoader.BASE_PACK_ID:
				ordered.append(p_v)
		for p_v in packs:
			if not (p_v is Dictionary) or str((p_v as Dictionary).get("id", "")) != PackLoader.BASE_PACK_ID:
				ordered.append(p_v)
	else:
		ordered.append(PackLoader.make_base_manifest())
		for p_v in packs:
			ordered.append(p_v)
	var val: Dictionary = PackLoader.validate_pack_set(ordered)
	if not bool(val.get("ok", false)):
		return val
	var new_crops: Dictionary = CropsCatalog.SEASONAL_CROPS.duplicate(true)
	var new_order: Array[String] = CropsCatalog.SEASONAL_CROP_ORDER.duplicate()
	var new_items: Dictionary = {}
	var new_active: Array[Dictionary] = []
	for pid in val.get("load_order", []):
		var p: Dictionary = (val["packs_by_id"] as Dictionary)[pid]
		new_active.append(p.duplicate(true))
		var data_d: Dictionary = p.get("data", {}) if p.get("data") is Dictionary else {}
		if data_d.get("crops") is Array:
			for c_v in data_d["crops"] as Array:
				if c_v is Dictionary:
					var cid: String = str((c_v as Dictionary).get("id", "")).strip_edges()
					if cid.is_empty():
						continue
					new_crops[cid] = _normalize_crop_def(c_v as Dictionary, pid)
					if not new_order.has(cid):
						new_order.append(cid)
		if data_d.get("items") is Array:
			for i_v in data_d["items"] as Array:
				if i_v is Dictionary:
					var iid: String = str((i_v as Dictionary).get("id", "")).strip_edges()
					if not iid.is_empty():
						new_items[iid] = (i_v as Dictionary).duplicate(true)
	SEASONAL_CROPS = new_crops
	SEASONAL_CROP_ORDER = new_order
	active_content_items = new_items
	active_content_packs = new_active
	_icon_cache.clear()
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
	if active_content_items.has(item_id):
		return str((active_content_items[item_id] as Dictionary).get("name", item_id))
	return get_resource_name(item_id)


func get_item_icon(item_id: String) -> Texture2D:
	if _icon_cache.has(item_id):
		return _icon_cache[item_id]
	if SEASONAL_CROPS.has(item_id):
		var tex: Texture2D = load(str(SEASONAL_CROPS[item_id]["icon"]))
		_icon_cache[item_id] = tex
		return tex
	if active_content_items.has(item_id):
		var icon_path: String = str((active_content_items[item_id] as Dictionary).get("icon", ""))
		if not icon_path.is_empty():
			var pack_tex: Texture2D = load(icon_path)
			_icon_cache[item_id] = pack_tex
			return pack_tex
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
