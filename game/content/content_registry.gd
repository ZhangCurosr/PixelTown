## Godot 4.5+ · res://tests/test_building_visuals_e2e.tscn
## Static content registry & validator linking buildings, items, recipes, crops, sprites, and names.
## Reuses original IDs verbatim and rejects duplicates, missing sprites, broken recipe refs, or negative durations.
extends RefCounted

const BuildingsCatalog = preload("res://content/buildings.gd")
const IconsCatalog = preload("res://content/icons.gd")
const CropsCatalog = preload("res://content/crops.gd")
const TownCatalog = preload("res://content/town.gd")


static func _default_res_exists(path: String) -> bool:
	if path.is_empty():
		return false
	return ResourceLoader.exists(path) or FileAccess.file_exists(path)


static func _add_err(errors: Array[Dictionary], file: String, field: String, id_val: String, code: String, msg: String) -> void:
	errors.append({
		"file": file,
		"field": field,
		"id": id_val,
		"code": code,
		"message": "%s (%s#%s: %s)" % [msg, file, field, id_val],
	})


## Builds the canonical base registry snapshot preserving all original building/item/crop IDs.
static func build_base_bundle() -> Dictionary:
	var buildings: Array[Dictionary] = []
	for bid in BuildingsCatalog.BUILDINGS.keys():
		var bdef: Dictionary = (BuildingsCatalog.BUILDINGS[bid] as Dictionary).duplicate(true)
		bdef["_source_file"] = "res://content/buildings.gd"
		if not bdef.has("id"):
			bdef["id"] = str(bid)
		buildings.append(bdef)

	var items: Array[Dictionary] = []
	for rk in IconsCatalog._RESOURCE_ICON_PATHS.keys():
		items.append({
			"id": str(rk),
			"name": str(rk),
			"icon": str(IconsCatalog._RESOURCE_ICON_PATHS[rk]),
			"_source_file": "res://content/icons.gd",
		})

	var crops: Array[Dictionary] = []
	for cid in CropsCatalog.SEASONAL_CROP_ORDER:
		var cdef: Dictionary = (CropsCatalog.SEASONAL_CROPS[cid] as Dictionary).duplicate(true)
		cdef["_source_file"] = "res://content/crops.gd"
		crops.append(cdef)

	var recipes: Array[Dictionary] = []
	for bid in BuildingsCatalog.BUILDINGS.keys():
		var bdef: Dictionary = BuildingsCatalog.BUILDINGS[bid]
		if bdef.has("produce_type"):
			recipes.append({
				"id": "recipe_%s" % str(bid),
				"building_id": str(bid),
				"inputs": (bdef.get("input_cost", {}) as Dictionary).duplicate(true),
				"output": str(bdef["produce_type"]),
				"duration": float(bdef.get("produce_interval", 6.0)),
				"_source_file": "res://content/buildings.gd",
			})

	return {
		"buildings": buildings,
		"items": items,
		"crops": crops,
		"recipes": recipes,
	}


## Validates a single crop definition before runtime test registration.
static func validate_crop(crop_def: Dictionary, source_file: String = "test_pack", res_exists_fn: Callable = Callable()) -> Dictionary:
	var checker: Callable = res_exists_fn if res_exists_fn.is_valid() else _default_res_exists
	var errors: Array[Dictionary] = []
	var cid: String = str(crop_def.get("id", "")).strip_edges()
	var sfile: String = str(crop_def.get("_source_file", source_file))
	if cid.is_empty():
		_add_err(errors, sfile, "id", cid, "missing_id", "作物缺少编号")
	if str(crop_def.get("name", "")).strip_edges().is_empty():
		_add_err(errors, sfile, "name", cid, "missing_name", "作物缺少名称或翻译键")
	var icon_p: String = str(crop_def.get("icon", ""))
	if icon_p.is_empty() or not bool(checker.call(icon_p)):
		_add_err(errors, sfile, "icon", cid, "missing_sprite", "作物贴图路径缺失: %s" % icon_p)
	var seasons_arr: Variant = crop_def.get("seasons", [])
	if not (seasons_arr is Array) or (seasons_arr as Array).is_empty():
		_add_err(errors, sfile, "seasons", cid, "invalid_seasons", "作物缺少适种季节")
	else:
		var seen_seasons: Dictionary = {}
		for s_v in seasons_arr as Array:
			if not ((s_v is int) or (s_v is float)):
				_add_err(errors, sfile, "seasons", cid, "invalid_seasons", "作物季节必须是 0..3 的整数: %s" % str(s_v))
				continue
			var s_i: int = int(s_v)
			if s_i < 0 or s_i > 3:
				_add_err(errors, sfile, "seasons", cid, "invalid_seasons", "作物季节超出范围 0..3: %d" % s_i)
			elif seen_seasons.has(s_i):
				_add_err(errors, sfile, "seasons", cid, "duplicate_season", "作物季节重复: %d" % s_i)
			else:
				seen_seasons[s_i] = true
	if float(crop_def.get("food_mult", 1.0)) <= 0.0:
		_add_err(errors, sfile, "food_mult", cid, "negative_duration", "作物产量倍率必须大于 0")
	if crop_def.has("crop_yield") and int(crop_def["crop_yield"]) <= 0:
		_add_err(errors, sfile, "crop_yield", cid, "invalid_crop_yield", "作物单次产量必须大于 0")
	if crop_def.has("sell_gold") and int(crop_def["sell_gold"]) < 0:
		_add_err(errors, sfile, "sell_gold", cid, "invalid_gold_price", "作物售价不能为负")
	if crop_def.has("gold_price") and int(crop_def["gold_price"]) < 0:
		_add_err(errors, sfile, "gold_price", cid, "invalid_gold_price", "作物采购价不能为负")
	if crop_def.has("bonus_amt") and int(crop_def["bonus_amt"]) < 0:
		_add_err(errors, sfile, "bonus_amt", cid, "invalid_bonus", "作物副产物数量不能为负")
	return {"ok": errors.is_empty(), "errors": errors}


## Validates a content bundle across duplicate IDs, missing sprites, broken recipe refs, and negative durations.
static func validate_bundle(bundle: Dictionary, res_exists_fn: Callable = Callable()) -> Dictionary:
	var checker: Callable = res_exists_fn if res_exists_fn.is_valid() else _default_res_exists
	var errors: Array[Dictionary] = []

	var bundle_source: String = str(bundle.get("_source_file", "bundle"))
	var bld_ids: Dictionary = {}
	for b_v in bundle.get("buildings", []):
		if not (b_v is Dictionary):
			_add_err(errors, bundle_source, "buildings", "", "invalid_record", "建筑记录必须是对象")
			continue
		var b: Dictionary = b_v
		var bid: String = str(b.get("id", "")).strip_edges()
		var sfile: String = str(b.get("_source_file", "buildings"))
		if bid.is_empty():
			_add_err(errors, sfile, "id", bid, "missing_id", "建筑缺少编号")
		elif bld_ids.has(bid):
			_add_err(errors, sfile, "id", bid, "duplicate_id", "建筑编号重复")
		else:
			bld_ids[bid] = b
		if str(b.get("name", "")).strip_edges().is_empty():
			_add_err(errors, sfile, "name", bid, "missing_name", "建筑缺少名称或翻译键")
		var spr: String = str(b.get("sprite", ""))
		if spr.is_empty() or not bool(checker.call(spr)):
			_add_err(errors, sfile, "sprite", bid, "missing_sprite", "建筑贴图不存在: %s" % spr)
		if b.has("produce_interval") and float(b["produce_interval"]) <= 0.0:
			_add_err(errors, sfile, "produce_interval", bid, "negative_duration", "生产耗时必须大于 0")

	var item_ids: Dictionary = {}
	for i_v in bundle.get("items", []):
		if not (i_v is Dictionary):
			_add_err(errors, bundle_source, "items", "", "invalid_record", "物品记录必须是对象")
			continue
		var it: Dictionary = i_v
		var iid: String = str(it.get("id", "")).strip_edges()
		var sfile: String = str(it.get("_source_file", "items"))
		if iid.is_empty():
			_add_err(errors, sfile, "id", iid, "missing_id", "物品缺少编号")
		elif item_ids.has(iid):
			_add_err(errors, sfile, "id", iid, "duplicate_id", "物品编号重复")
		else:
			item_ids[iid] = it
		if str(it.get("name", "")).strip_edges().is_empty():
			_add_err(errors, sfile, "name", iid, "missing_name", "物品缺少名称或翻译键")
		var icon_p: String = str(it.get("icon", ""))
		if icon_p.is_empty() or not bool(checker.call(icon_p)):
			_add_err(errors, sfile, "icon", iid, "missing_sprite", "物品图标不存在: %s" % icon_p)

	var crop_ids: Dictionary = {}
	for c_v in bundle.get("crops", []):
		if not (c_v is Dictionary):
			_add_err(errors, bundle_source, "crops", "", "invalid_record", "作物记录必须是对象")
			continue
		var cp: Dictionary = c_v
		var cid: String = str(cp.get("id", "")).strip_edges()
		var sfile: String = str(cp.get("_source_file", "crops"))
		if crop_ids.has(cid):
			_add_err(errors, sfile, "id", cid, "duplicate_id", "作物编号重复")
		else:
			crop_ids[cid] = cp
		var cres: Dictionary = validate_crop(cp, sfile, checker)
		for err in cres.get("errors", []):
			errors.append(err)
		var b_res: String = str(cp.get("bonus_res", ""))
		if not b_res.is_empty() and not item_ids.has(b_res):
			_add_err(errors, sfile, "bonus_res", cid, "missing_recipe_ref", "作物副产物引用未定义物品: %s" % b_res)

	var rec_ids: Dictionary = {}
	for r_v in bundle.get("recipes", []):
		if not (r_v is Dictionary):
			_add_err(errors, bundle_source, "recipes", "", "invalid_record", "配方记录必须是对象")
			continue
		var rc: Dictionary = r_v
		var rid: String = str(rc.get("id", "")).strip_edges()
		var sfile: String = str(rc.get("_source_file", "recipes"))
		if rid.is_empty():
			_add_err(errors, sfile, "id", rid, "missing_id", "配方缺少编号")
		elif rec_ids.has(rid):
			_add_err(errors, sfile, "id", rid, "duplicate_id", "配方编号重复")
		else:
			rec_ids[rid] = rc
		var b_ref: String = str(rc.get("building_id", ""))
		if b_ref.is_empty() or not bld_ids.has(b_ref):
			_add_err(errors, sfile, "building_id", rid, "missing_recipe_ref", "配方引用未知建筑: %s" % b_ref)
		var out_item: String = str(rc.get("output", ""))
		if out_item.is_empty() or (not item_ids.has(out_item) and not crop_ids.has(out_item)):
			_add_err(errors, sfile, "output", rid, "missing_recipe_ref", "配方产物未登记: %s" % out_item)
		var inputs: Variant = rc.get("inputs", {})
		if not (inputs is Dictionary):
			_add_err(errors, sfile, "inputs", rid, "invalid_inputs", "配方原料必须是对象")
		else:
			for ik in (inputs as Dictionary).keys():
				var ikey: String = str(ik)
				if not item_ids.has(ikey) and not crop_ids.has(ikey):
					_add_err(errors, sfile, "inputs.%s" % ikey, rid, "missing_recipe_ref", "配方原料未登记: %s" % ikey)
		if float(rc.get("duration", 0.0)) <= 0.0:
			_add_err(errors, sfile, "duration", rid, "negative_duration", "配方耗时必须大于 0")

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"counts": {
			"buildings": bld_ids.size(),
			"items": item_ids.size(),
			"crops": crop_ids.size(),
			"recipes": rec_ids.size(),
		},
	}
