## Godot 4.5+ · res://tests/test_save_compat_e2e.tscn
## Pure data content pack manifest validator, topological loader, and missing/version-mismatch save recovery check.
## Validates each manifest plus the merged bundle so duplicate IDs across packs are rejected.
## Disallows script execution inside packs, reports the complete dependency ring, and never
## mutates save payloads on disk.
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


static func _add_err(errors: Array[Dictionary], pack_id: String, field: String, code: String, msg: String, source: String = "") -> void:
	errors.append({
		"pack_id": pack_id,
		"source": source if not source.is_empty() else pack_id,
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


## Validates a pack set for script bans, duplicate IDs, compat_range, missing/cyclic dependencies,
## cross-pack ID collisions, and asset paths. Cycles report the full ring (A -> B -> A).
static func validate_pack_set(packs: Array, engine_version: int = ENGINE_SCHEMA_VERSION, res_exists_fn: Callable = Callable()) -> Dictionary:
	var errors: Array[Dictionary] = []
	var by_id: Dictionary = {}
	var sources: Dictionary = {}
	var id_re := RegEx.new()
	id_re.compile("^[a-z0-9][a-z0-9_.-]*$")

	for p_v in packs:
		if not (p_v is Dictionary):
			_add_err(errors, "", "manifest", "invalid_manifest", "内容包清单格式无效")
			continue
		var p: Dictionary = p_v as Dictionary
		var pid: String = str(p.get("id", "")).strip_edges()
		var source: String = str(p.get("_source_file", pid))
		if pid.is_empty():
			_add_err(errors, "", "id", "missing_pack_id", "内容包缺少 id 字段", source)
			continue
		if by_id.has(pid):
			_add_err(errors, pid, "id", "duplicate_pack_id", "内容包编号重复: %s（%s 与 %s）" % [pid, str(sources.get(pid, pid)), source], source)
			continue
		if id_re.search(pid) == null:
			_add_err(errors, pid, "id", "invalid_pack_id", "内容包编号只允许小写字母、数字、下划线、点和短横线: %s" % pid, source)
		if _has_script_payload(p):
			_add_err(errors, pid, "scripts", "script_execution_disabled", "纯数据包禁止包含脚本: %s" % pid, source)
		var ver: int = int(p.get("version", 0))
		if ver <= 0:
			_add_err(errors, pid, "version", "invalid_version", "内容包版本必须为正整数: %s" % pid, source)
		if p.has("max_version") and int(p["max_version"]) < ver:
			_add_err(errors, pid, "max_version", "invalid_max_version", "内容包 max_version 不能小于 version: %s" % pid, source)
		var compat: Variant = p.get("compat_range", [])
		if not (compat is Array) or (compat as Array).size() != 2:
			_add_err(errors, pid, "compat_range", "invalid_compat_range", "内容包缺少兼容范围 compat_range: %s" % pid, source)
		else:
			var min_v: int = int((compat as Array)[0])
			var max_v: int = int((compat as Array)[1])
			if min_v > max_v:
				_add_err(errors, pid, "compat_range", "invalid_compat_range", "内容包兼容范围上下限颠倒: %s" % pid, source)
			elif engine_version < min_v or engine_version > max_v:
				_add_err(errors, pid, "compat_range", "incompatible_engine_version", "内容包 %s 仅兼容 %d..%d，当前为 %d" % [pid, min_v, max_v, engine_version], source)
		by_id[pid] = p
		sources[pid] = source

	# Dependency shape and missing dependency checks.
	for pid in by_id.keys():
		var p: Dictionary = by_id[pid]
		var source: String = str(sources.get(pid, pid))
		var deps: Variant = p.get("dependencies", [])
		if not (deps is Array):
			_add_err(errors, pid, "dependencies", "invalid_dependencies", "内容包 dependencies 必须是数组: %s" % pid, source)
			continue
		var seen_deps: Dictionary = {}
		for dep_v in deps as Array:
			if not (dep_v is String):
				_add_err(errors, pid, "dependencies", "invalid_dependency", "依赖项必须是字符串: %s" % pid, source)
				continue
			var dep_id: String = str(dep_v).strip_edges()
			if dep_id.is_empty():
				_add_err(errors, pid, "dependencies", "invalid_dependency", "依赖项不能为空: %s" % pid, source)
				continue
			if seen_deps.has(dep_id):
				_add_err(errors, pid, "dependencies", "duplicate_dependency", "依赖包重复: %s -> %s" % [pid, dep_id], source)
				continue
			seen_deps[dep_id] = true
			if not by_id.has(dep_id):
				_add_err(errors, pid, "dependencies", "missing_dependency", "内容包 %s 缺少依赖包: %s" % [pid, dep_id], source)

	# Cycle detection via DFS, retaining the whole visiting stack for the reported ring.
	var visit_state: Dictionary = {} # pid -> 0 unvisited, 1 visiting, 2 visited
	var load_order: Array[String] = []
	var stack: Array[String] = []
	var seen_cycles: Dictionary = {}
	for pid in by_id.keys():
		if int(visit_state.get(pid, 0)) == 0:
			_dfs_deps(str(pid), by_id, sources, visit_state, stack, load_order, errors, seen_cycles)

	# Validate the merged bundle so duplicate content IDs across packs are rejected too.
	var merged: Dictionary = {"buildings": [], "items": [], "crops": [], "recipes": []}
	for pid in by_id.keys():
		var p: Dictionary = by_id[pid]
		var source: String = str(sources.get(pid, pid))
		var data_v: Variant = p.get("data", {})
		if not (data_v is Dictionary):
			_add_err(errors, pid, "data", "invalid_pack_data", "内容包 data 必须是对象: %s" % pid, source)
			continue
		var data_d: Dictionary = data_v as Dictionary
		for key in merged.keys():
			if not data_d.has(key):
				continue
			var rows: Variant = data_d[key]
			if not (rows is Array):
				_add_err(errors, pid, key, "invalid_pack_data", "内容包字段必须是数组: %s.%s" % [pid, key], source)
				continue
			for row_v in rows as Array:
				if not (row_v is Dictionary):
					_add_err(errors, pid, key, "invalid_record", "内容包记录必须是对象: %s.%s" % [pid, key], source)
					continue
				var row: Dictionary = (row_v as Dictionary).duplicate(true)
				if pid != BASE_PACK_ID:
					row["_source_file"] = source
				merged[key].append(row)
	var bundle_res: Dictionary = ContentRegistry.validate_bundle(merged, res_exists_fn)
	if not bool(bundle_res.get("ok", false)):
		for b_err in bundle_res.get("errors", []):
			if b_err is Dictionary:
				errors.append(b_err)

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"load_order": load_order,
		"packs_by_id": by_id,
	}


static func _dfs_deps(pid: String, by_id: Dictionary, sources: Dictionary, visit_state: Dictionary, stack: Array[String], load_order: Array[String], errors: Array[Dictionary], seen_cycles: Dictionary) -> void:
	visit_state[pid] = 1
	stack.append(pid)
	var p: Dictionary = by_id.get(pid, {})
	var deps: Variant = p.get("dependencies", [])
	if deps is Array:
		for dep_v in deps as Array:
			if not (dep_v is String):
				continue
			var dep_id: String = str(dep_v).strip_edges()
			if not by_id.has(dep_id):
				continue
			var st: int = int(visit_state.get(dep_id, 0))
			if st == 1:
				var start_i: int = stack.find(dep_id)
				var ring: Array[String] = []
				if start_i >= 0:
					for i in range(start_i, stack.size()):
						ring.append(stack[i])
				ring.append(dep_id)
				var ring_key: String = " -> ".join(PackedStringArray(ring))
				if not seen_cycles.has(ring_key):
					seen_cycles[ring_key] = true
					errors.append({
						"pack_id": pid,
						"source": str(sources.get(pid, pid)),
						"field": "dependencies",
						"code": "cyclic_dependency",
						"cycle": ring,
						"message": "内容包存在循环依赖: %s" % ring_key,
					})
			elif st == 0:
				_dfs_deps(dep_id, by_id, sources, visit_state, stack, load_order, errors, seen_cycles)
	visit_state[pid] = 2
	stack.pop_back()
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
