## Godot 4.5+ · res://tests/test_save_compat_e2e.tscn
## Pure data content pack manifest validator, topological loader, and missing/version-mismatch save recovery check.
## Disallows script execution inside packs and never mutates save payloads on disk.
extends RefCounted

const ContentRegistry = preload("res://content/content_registry.gd")

const BASE_PACK_ID: String = "base"
const BASE_PACK_VERSION: int = 1
const ENGINE_SCHEMA_VERSION: int = 8


static func make_base_manifest() -> Dictionary:
	return {
		"id": BASE_PACK_ID,
		"version": BASE_PACK_VERSION,
		"compat_range": [7, ENGINE_SCHEMA_VERSION],
		"dependencies": [],
		"data": ContentRegistry.build_base_bundle(),
	}


static func _add_err(errors: Array[Dictionary], pack_id: String, field: String, code: String, msg: String) -> void:
	errors.append({
		"pack_id": pack_id,
		"field": field,
		"code": code,
		"message": msg,
	})


static func _has_script_payload(node: Variant) -> bool:
	if node is Dictionary:
		var d: Dictionary = node as Dictionary
		for k in d.keys():
			var ks: String = str(k).to_lower()
			if ks == "script" or ks == "scripts" or ks == "code":
				return true
			if _has_script_payload(d[k]):
				return true
	elif node is Array:
		for item in node as Array:
			if _has_script_payload(item):
				return true
	return false


## Validates a pack set for script bans, duplicate IDs, compat_range, missing/cyclic dependencies, and asset paths.
static func validate_pack_set(packs: Array, engine_version: int = ENGINE_SCHEMA_VERSION, res_exists_fn: Callable = Callable()) -> Dictionary:
	var errors: Array[Dictionary] = []
	var by_id: Dictionary = {}

	for p_v in packs:
		if not (p_v is Dictionary):
			_add_err(errors, "", "manifest", "invalid_manifest", "内容包清单格式无效")
			continue
		var p: Dictionary = p_v as Dictionary
		var pid: String = str(p.get("id", "")).strip_edges()
		if pid.is_empty():
			_add_err(errors, "", "id", "missing_pack_id", "内容包缺少 id 字段")
			continue
		if by_id.has(pid):
			_add_err(errors, pid, "id", "duplicate_pack_id", "内容包编号重复: %s" % pid)
			continue
		if _has_script_payload(p):
			_add_err(errors, pid, "scripts", "script_execution_disabled", "纯数据包禁止包含脚本: %s" % pid)
		var ver: int = int(p.get("version", 0))
		if ver <= 0:
			_add_err(errors, pid, "version", "invalid_version", "内容包版本必须为正整数: %s" % pid)
		var compat: Variant = p.get("compat_range", [])
		if not (compat is Array) or (compat as Array).size() < 2:
			_add_err(errors, pid, "compat_range", "invalid_compat_range", "内容包缺少兼容范围 compat_range: %s" % pid)
		else:
			var min_v: int = int((compat as Array)[0])
			var max_v: int = int((compat as Array)[1])
			if engine_version < min_v or engine_version > max_v:
				_add_err(errors, pid, "compat_range", "incompatible_engine_version", "内容包 %s 仅兼容 %d..%d，当前为 %d" % [pid, min_v, max_v, engine_version])
		by_id[pid] = p

	# Missing dependency checks
	for pid in by_id.keys():
		var p: Dictionary = by_id[pid]
		var deps: Variant = p.get("dependencies", [])
		if deps is Array:
			for dep_v in deps as Array:
				var dep_id: String = str(dep_v).strip_edges()
				if not by_id.has(dep_id):
					_add_err(errors, pid, "dependencies", "missing_dependency", "内容包 %s 缺少依赖包: %s" % [pid, dep_id])

	# Cycle detection via DFS
	var visit_state: Dictionary = {} # pid -> 0 unvisited, 1 visiting, 2 visited
	var load_order: Array[String] = []
	var dfs_result: Dictionary = {"cycle": false}
	for pid in by_id.keys():
		if int(visit_state.get(pid, 0)) == 0:
			_dfs_deps(str(pid), by_id, visit_state, load_order, errors, dfs_result)

	# Content & resource path validation inside each pack
	for pid in by_id.keys():
		var p: Dictionary = by_id[pid]
		var data_v: Variant = p.get("data", {})
		if data_v is Dictionary and not (data_v as Dictionary).is_empty():
			var b_res: Dictionary = ContentRegistry.validate_bundle(data_v as Dictionary, res_exists_fn)
			if not bool(b_res.get("ok", false)):
				for b_err in b_res.get("errors", []):
					if b_err is Dictionary:
						_add_err(errors, pid, str(b_err.get("field", "data")), str(b_err.get("code", "invalid_resource")), str(b_err.get("message", "")))

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"load_order": load_order,
		"packs_by_id": by_id,
	}


static func _dfs_deps(pid: String, by_id: Dictionary, visit_state: Dictionary, load_order: Array[String], errors: Array[Dictionary], dfs_result: Dictionary) -> void:
	visit_state[pid] = 1
	var p: Dictionary = by_id.get(pid, {})
	var deps: Variant = p.get("dependencies", [])
	if deps is Array:
		for dep_v in deps as Array:
			var dep_id: String = str(dep_v).strip_edges()
			if not by_id.has(dep_id):
				continue
			var st: int = int(visit_state.get(dep_id, 0))
			if st == 1:
				if not bool(dfs_result["cycle"]):
					dfs_result["cycle"] = true
					_add_err(errors, pid, "dependencies", "cyclic_dependency", "内容包存在循环依赖: %s <-> %s" % [pid, dep_id])
			elif st == 0:
				_dfs_deps(dep_id, by_id, visit_state, load_order, errors, dfs_result)
	visit_state[pid] = 2
	load_order.append(pid)


static func export_active_pack_refs(active_packs: Array) -> Array[Dictionary]:
	if active_packs.is_empty():
		return [{"id": BASE_PACK_ID, "version": BASE_PACK_VERSION, "max_version": BASE_PACK_VERSION}]
	var out: Array[Dictionary] = []
	for p_v in active_packs:
		if p_v is Dictionary:
			var p: Dictionary = p_v as Dictionary
			var pid: String = str(p.get("id", "")).strip_edges()
			var pver: int = maxi(1, int(p.get("version", 1)))
			if not pid.is_empty():
				out.append({
					"id": pid,
					"version": pver,
					"max_version": maxi(pver, int(p.get("max_version", pver))),
				})
	if out.is_empty():
		out.append({"id": BASE_PACK_ID, "version": BASE_PACK_VERSION, "max_version": BASE_PACK_VERSION})
	return out


## Checks whether save's required content_packs can load under active_packs without data loss.
static func check_save_pack_requirements(save_data: Dictionary, active_packs: Array) -> Dictionary:
	var installed: Dictionary = {}
	if active_packs.is_empty():
		var base := make_base_manifest()
		installed[BASE_PACK_ID] = base
	else:
		for p_v in active_packs:
			if p_v is Dictionary:
				var p: Dictionary = p_v as Dictionary
				var pid: String = str(p.get("id", "")).strip_edges()
				if not pid.is_empty():
					installed[pid] = p
	if not installed.has(BASE_PACK_ID):
		installed[BASE_PACK_ID] = make_base_manifest()

	var exts: Dictionary = save_data.get("extensions", {}) if save_data.get("extensions") is Dictionary else {}
	var req_list: Variant = exts.get("content_packs", [{"id": BASE_PACK_ID, "version": BASE_PACK_VERSION, "max_version": BASE_PACK_VERSION}])
	if not (req_list is Array) or (req_list as Array).is_empty():
		return {"ok": true, "reason": "", "missing": [], "incompatible": [], "error": ""}

	var missing: Array[Dictionary] = []
	var incompatible: Array[Dictionary] = []
	var save_schema: int = int(save_data.get("schemaVersion", ENGINE_SCHEMA_VERSION))

	for r_v in req_list as Array:
		if not (r_v is Dictionary):
			continue
		var req: Dictionary = r_v as Dictionary
		var pid: String = str(req.get("id", "")).strip_edges()
		if pid.is_empty():
			continue
		var req_ver: int = maxi(1, int(req.get("version", 1)))
		var max_ver: int = maxi(req_ver, int(req.get("max_version", req_ver)))
		if not installed.has(pid):
			missing.append({"id": pid, "required_version": req_ver, "reason": "missing_pack"})
			continue
		var pack: Dictionary = installed[pid]
		var inst_ver: int = maxi(1, int(pack.get("version", 1)))
		if inst_ver < req_ver:
			incompatible.append({"id": pid, "required_version": req_ver, "installed_version": inst_ver, "reason": "pack_version_too_low"})
		elif inst_ver > max_ver:
			incompatible.append({"id": pid, "required_version": req_ver, "max_version": max_ver, "installed_version": inst_ver, "reason": "pack_version_too_high"})
		var compat: Variant = pack.get("compat_range", [7, ENGINE_SCHEMA_VERSION])
		if compat is Array and (compat as Array).size() >= 2:
			var cmin: int = int((compat as Array)[0])
			var cmax: int = int((compat as Array)[1])
			if save_schema < cmin or save_schema > cmax:
				incompatible.append({"id": pid, "save_schema": save_schema, "compat_range": [cmin, cmax], "reason": "pack_schema_incompatible"})

	if missing.is_empty() and incompatible.is_empty():
		return {"ok": true, "reason": "", "missing": [], "incompatible": [], "error": ""}

	var parts: Array[String] = []
	for m in missing:
		parts.append("缺失内容包 %s(v%d)" % [str(m["id"]), int(m["required_version"])])
	for inc in incompatible:
		parts.append("内容包不兼容 %s(%s)" % [str(inc["id"]), str(inc["reason"])])
	var primary_reason := "missing_content_packs" if not missing.is_empty() else str(incompatible[0].get("reason", "incompatible_content_packs"))
	return {
		"ok": false,
		"reason": primary_reason,
		"missing": missing,
		"incompatible": incompatible,
		"error": "内容包未就绪，已保留原档：%s" % "、".join(parts),
	}
