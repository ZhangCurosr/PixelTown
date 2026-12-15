# Usage: BuildingVisuals.resolve_sprite_path("house", 3)
# Runtime: Godot 4.8 GDScript (relies on GameData.BUILDINGS).
# Does: Resolves level-specific building sprite paths (lv3 -> lv2 -> lv1 fallback) without preloading missing files,
# computes consistent Sprite2D scaling and bottom-aligned offset, and caches resolved paths.
# Does not: Load wall visuals (wall_visual.gd handles walls) or mutate building simulation state.
class_name BuildingVisuals
extends RefCounted

const TARGET_TYPES: Dictionary = {
	"house": true,
	"warehouse": true,
	"bakery": true,
	"market": true,
}

static var _path_cache: Dictionary = {} # "btype:lv" -> String


## Clears the resolved path cache (for tests or hot-reloads).
static func clear_cache() -> void:
	_path_cache.clear()


## Inserts _lv2 or _lv3 before the file extension of base_path.
static func build_level_path(base_path: String, level: int) -> String:
	if level <= 1 or base_path.is_empty():
		return base_path
	var dot_idx: int = base_path.rfind(".")
	if dot_idx == -1:
		return "%s_lv%d" % [base_path, level]
	return "%s_lv%d%s" % [base_path.substr(0, dot_idx), level, base_path.substr(dot_idx)]


## Resolves the best existing sprite path for btype at level (level -> level-1 -> ... -> 1).
## Logs an explicit error and returns "" if the level-1 base sprite itself does not exist.
static func resolve_sprite_path(btype: String, level: int, exists_fn: Callable = Callable()) -> String:
	var use_custom_exists: bool = exists_fn.is_valid()
	var lv: int = clampi(level, 1, 3)
	var bdef: Dictionary = GameData.BUILDINGS.get(btype, {})
	var base_path: String = str(bdef.get("sprite", ""))
	if base_path.is_empty():
		push_error("BuildingVisuals: missing base sprite config for building type '%s'" % btype)
		return ""
	var base_ok: bool = bool(exists_fn.call(base_path)) if use_custom_exists else ResourceLoader.exists(base_path)
	if not base_ok:
		push_error("BuildingVisuals: missing level-1 base sprite at '%s'" % base_path)
		return ""
	if not TARGET_TYPES.has(btype) or lv <= 1:
		return base_path

	var ckey: String = "%s:%d:%s" % [btype, lv, base_path]
	if not use_custom_exists and _path_cache.has(ckey):
		return str(_path_cache[ckey])

	var resolved: String = base_path
	var try_lv: int = lv
	while try_lv >= 2:
		var cand: String = build_level_path(base_path, try_lv)
		var cand_ok: bool = bool(exists_fn.call(cand)) if use_custom_exists else ResourceLoader.exists(cand)
		if cand_ok:
			resolved = cand
			break
		try_lv -= 1

	if not use_custom_exists:
		_path_cache[ckey] = resolved
	return resolved


## Returns the target display height in pixels for btype (preserving original GameController sizes).
static func get_target_height(btype: String) -> float:
	if btype in ["watchtower", "beacon", "ballista", "frost_tower", "radiant_tower", "repair_pylon", "windmill", "church"]:
		return 66.0
	if btype == "academy":
		return 62.0
	if btype in ["farm", "sheep_farm", "orchard"]:
		return 48.0
	if btype in ["sprinkler", "notice_board"]:
		return 52.0
	return 56.0


## Applies the resolved level sprite to spr while keeping display height and ground-foot anchor invariant.
static func apply_sprite_to_node(spr: Sprite2D, btype: String, level: int, tex_cache: Dictionary) -> String:
	if spr == null or btype == "wall":
		return ""
	var path: String = resolve_sprite_path(btype, level)
	if path.is_empty():
		return ""
	var tex: Texture2D = null
	if tex_cache.has(path):
		tex = tex_cache[path]
	else:
		tex = load(path)
		tex_cache[path] = tex
	spr.texture = tex
	if tex != null:
		var th: float = get_target_height(btype)
		var h: float = maxf(1.0, float(tex.get_height()))
		var s: float = th / h
		spr.scale = Vector2(s, s)
		spr.offset = Vector2(0.0, -h * 0.14)
	return path
