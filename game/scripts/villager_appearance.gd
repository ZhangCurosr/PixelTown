# Godot 4.8 GDScript module (no external dependencies)
# Purpose: Maps every PixelTown building type (and unassigned pioneers) to a distinct
# villager appearance (GPU palette-swap shader + crisp pixel-art hat crest & tool badge).
# Does not handle AI or simulation state; read/write pure in-memory Texture2D/Shader caches.
class_name VillagerAppearance
extends RefCounted

const _OUTLINE := Color(0.17, 0.11, 0.08, 1.0)
const _TRANSPARENT := Color(0.0, 0.0, 0.0, 0.0)

const _SHADER_CODE := """
shader_type canvas_item;

uniform vec4 shirt_col : source_color = vec4(0.09, 0.56, 0.32, 1.0);
uniform vec4 vest_col : source_color = vec4(0.45, 0.26, 0.14, 1.0);
uniform vec4 hat_col : source_color = vec4(0.82, 0.62, 0.34, 1.0);
uniform vec4 band_col : source_color = vec4(0.24, 0.48, 0.78, 1.0);
uniform float remap_strength = 1.0;

varying vec4 v_modulate;

void vertex() {
	v_modulate = COLOR;
}

vec3 remap_preserve_luma(vec3 src, vec3 target, float base_luma) {
	float luma = dot(src, vec3(0.299, 0.587, 0.114));
	float scale = clamp(luma / max(base_luma, 0.08), 0.36, 1.42);
	return clamp(target * scale, vec3(0.0), vec3(1.0));
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	if (tex.a < 0.05 || remap_strength <= 0.01) {
		COLOR = tex * v_modulate;
	} else {
		vec3 c = tex.rgb;
		float maxc = max(c.r, max(c.g, c.b));
		float minc = min(c.r, min(c.g, c.b));
		float sat = maxc - minc;
		float local_y = fract(UV.y * 5.0);
		vec3 out_rgb = c;

		// Preserve dark pixel outlines (#2B1C14) and pure eye whites
		if (maxc > 0.16 && sat > 0.07) {
			// 1. Emerald green tunic -> profession shirt color
			if (c.g > c.r + 0.07 && c.g > c.b + 0.03) {
				out_rgb = remap_preserve_luma(c, shirt_col.rgb, 0.38);
			}
			// 2. Blue hatband -> profession accent ribbon
			else if (c.b > c.r + 0.09 && c.b >= c.g - 0.02 && local_y < 0.28) {
				out_rgb = remap_preserve_luma(c, band_col.rgb, 0.44);
			}
			// 3. Straw hat crown & brim (strictly above forehead/eyes; excludes rosy skin)
			else if (local_y < 0.265 && c.r > 0.34 && c.g > 0.22 && (c.r - c.b) > 0.14) {
				bool is_face = (c.r > 0.68 && c.g > 0.40 && c.b > 0.26 && local_y > 0.20);
				if (!is_face) {
					out_rgb = remap_preserve_luma(c, hat_col.rgb, 0.58);
				}
			}
			// 4. Warm brown vest & trousers (below face, excluding rosy peach skin)
			else if (local_y > 0.37 && local_y < 0.84 && c.r > 0.18 && (c.r - c.b) > 0.08) {
				bool is_skin = (c.r > 0.68 && c.g > 0.42 && c.b > 0.28);
				if (!is_skin && c.r < 0.66 && c.g < 0.46) {
					out_rgb = remap_preserve_luma(c, vest_col.rgb, 0.28);
				}
			}
		}
		COLOR = vec4(mix(c, out_rgb, remap_strength), tex.a) * v_modulate;
	}
}
"""

# 6 varied starter outfits so initial unassigned villagers look distinct from second 1
const PIONEER_PRESETS: Array[Dictionary] = [
	{
		"title": "拓荒民",
		"shirt": Color(0.24, 0.50, 0.84),
		"vest": Color(0.46, 0.30, 0.18),
		"hat": Color(0.76, 0.58, 0.36),
		"band": Color(0.92, 0.34, 0.24),
		"hat_style": "kerchief",
		"tool": "satchel",
	},
	{
		"title": "拓荒民",
		"shirt": Color(0.86, 0.54, 0.20),
		"vest": Color(0.32, 0.44, 0.24),
		"hat": Color(0.92, 0.76, 0.38),
		"band": Color(0.26, 0.64, 0.36),
		"hat_style": "wheat_stalk",
		"tool": "basket",
	},
	{
		"title": "拓荒民",
		"shirt": Color(0.78, 0.28, 0.36),
		"vest": Color(0.36, 0.26, 0.24),
		"hat": Color(0.82, 0.62, 0.42),
		"band": Color(0.96, 0.80, 0.32),
		"hat_style": "feather_plume",
		"tool": "flask",
	},
	{
		"title": "拓荒民",
		"shirt": Color(0.22, 0.66, 0.58),
		"vest": Color(0.54, 0.34, 0.18),
		"hat": Color(0.64, 0.52, 0.36),
		"band": Color(0.92, 0.60, 0.22),
		"hat_style": "straw_leaf",
		"tool": "compass",
	},
	{
		"title": "拓荒民",
		"shirt": Color(0.64, 0.40, 0.72),
		"vest": Color(0.44, 0.28, 0.24),
		"hat": Color(0.88, 0.72, 0.48),
		"band": Color(0.86, 0.32, 0.46),
		"hat_style": "headband",
		"tool": "basket",
	},
	{
		"title": "拓荒民",
		"shirt": Color(0.16, 0.62, 0.36),
		"vest": Color(0.52, 0.32, 0.16),
		"hat": Color(0.86, 0.68, 0.36),
		"band": Color(0.26, 0.52, 0.84),
		"hat_style": "straw_leaf",
		"tool": "satchel",
	},
]

# Every buildable / functional building maps to a distinct profession visual
const BUILDING_PROFESSIONS: Dictionary = {
	"lumber_camp": {
		"title": "伐木工",
		"shirt": Color(0.76, 0.22, 0.18),
		"vest": Color(0.36, 0.22, 0.14),
		"hat": Color(0.54, 0.24, 0.16),
		"band": Color(0.90, 0.78, 0.56),
		"hat_style": "lumber_cap",
		"tool": "axe",
		"accent": Color(0.88, 0.34, 0.24),
	},
	"farm": {
		"title": "农夫",
		"shirt": Color(0.82, 0.66, 0.22),
		"vest": Color(0.34, 0.48, 0.24),
		"hat": Color(0.92, 0.76, 0.36),
		"band": Color(0.72, 0.28, 0.18),
		"hat_style": "wheat_stalk",
		"tool": "sickle",
		"accent": Color(0.95, 0.80, 0.30),
	},
	"sprinkler": {
		"title": "灌渠匠",
		"shirt": Color(0.22, 0.62, 0.76),
		"vest": Color(0.52, 0.38, 0.20),
		"hat": Color(0.64, 0.52, 0.34),
		"band": Color(0.44, 0.88, 0.96),
		"hat_style": "goggles",
		"tool": "wrench",
		"accent": Color(0.42, 0.88, 0.98),
	},
	"well": {
		"title": "汲水工",
		"shirt": Color(0.24, 0.56, 0.82),
		"vest": Color(0.24, 0.34, 0.50),
		"hat": Color(0.50, 0.68, 0.82),
		"band": Color(0.88, 0.94, 0.98),
		"hat_style": "kerchief",
		"tool": "bucket",
		"accent": Color(0.45, 0.82, 1.0),
	},
	"quarry": {
		"title": "采石匠",
		"shirt": Color(0.56, 0.54, 0.48),
		"vest": Color(0.44, 0.34, 0.24),
		"hat": Color(0.44, 0.42, 0.40),
		"band": Color(0.82, 0.62, 0.30),
		"hat_style": "headband",
		"tool": "sledge",
		"accent": Color(0.76, 0.74, 0.68),
	},
	"iron_mine": {
		"title": "矿工",
		"shirt": Color(0.28, 0.34, 0.42),
		"vest": Color(0.48, 0.32, 0.18),
		"hat": Color(0.36, 0.42, 0.50),
		"band": Color(0.96, 0.78, 0.24),
		"hat_style": "miner_lamp",
		"tool": "pickaxe",
		"accent": Color(0.68, 0.78, 0.88),
	},
	"sheep_farm": {
		"title": "牧羊人",
		"shirt": Color(0.88, 0.86, 0.78),
		"vest": Color(0.36, 0.50, 0.32),
		"hat": Color(0.92, 0.90, 0.84),
		"band": Color(0.52, 0.38, 0.24),
		"hat_style": "wool_puff",
		"tool": "crook",
		"accent": Color(0.94, 0.92, 0.82),
	},
	"orchard": {
		"title": "果农",
		"shirt": Color(0.44, 0.68, 0.26),
		"vest": Color(0.58, 0.36, 0.20),
		"hat": Color(0.76, 0.66, 0.34),
		"band": Color(0.86, 0.24, 0.22),
		"hat_style": "leaf_apple",
		"tool": "apple_basket",
		"accent": Color(0.92, 0.40, 0.34),
	},
	"windmill": {
		"title": "磨坊主",
		"shirt": Color(0.86, 0.82, 0.70),
		"vest": Color(0.58, 0.46, 0.30),
		"hat": Color(0.92, 0.88, 0.78),
		"band": Color(0.76, 0.58, 0.30),
		"hat_style": "wheat_stalk",
		"tool": "flour_sack",
		"accent": Color(0.94, 0.88, 0.72),
	},
	"bakery": {
		"title": "面包师",
		"shirt": Color(0.94, 0.92, 0.86),
		"vest": Color(0.72, 0.46, 0.24),
		"hat": Color(0.96, 0.95, 0.92),
		"band": Color(0.86, 0.52, 0.22),
		"hat_style": "chef_toque",
		"tool": "baguette",
		"accent": Color(0.98, 0.78, 0.42),
	},
	"weaving_mill": {
		"title": "织布匠",
		"shirt": Color(0.36, 0.50, 0.78),
		"vest": Color(0.52, 0.34, 0.44),
		"hat": Color(0.72, 0.66, 0.82),
		"band": Color(0.92, 0.76, 0.38),
		"hat_style": "kerchief",
		"tool": "shuttle",
		"accent": Color(0.62, 0.74, 0.96),
	},
	"tailor": {
		"title": "裁缝师",
		"shirt": Color(0.62, 0.28, 0.54),
		"vest": Color(0.40, 0.20, 0.36),
		"hat": Color(0.70, 0.30, 0.52),
		"band": Color(0.96, 0.80, 0.36),
		"hat_style": "feather_plume",
		"tool": "shears",
		"accent": Color(0.86, 0.52, 0.80),
	},
	"brewery": {
		"title": "酿酒师",
		"shirt": Color(0.64, 0.24, 0.26),
		"vest": Color(0.42, 0.26, 0.16),
		"hat": Color(0.56, 0.36, 0.20),
		"band": Color(0.94, 0.72, 0.24),
		"hat_style": "kerchief",
		"tool": "ale_mug",
		"accent": Color(0.92, 0.66, 0.28),
	},
	"smelter": {
		"title": "熔炼工",
		"shirt": Color(0.28, 0.24, 0.26),
		"vest": Color(0.56, 0.22, 0.16),
		"hat": Color(0.34, 0.28, 0.26),
		"band": Color(0.98, 0.48, 0.16),
		"hat_style": "goggles",
		"tool": "tongs",
		"accent": Color(1.0, 0.54, 0.22),
	},
	"blacksmith": {
		"title": "铁匠",
		"shirt": Color(0.32, 0.28, 0.28),
		"vest": Color(0.22, 0.18, 0.18),
		"hat": Color(0.38, 0.34, 0.34),
		"band": Color(0.86, 0.24, 0.18),
		"hat_style": "headband",
		"tool": "anvil_hammer",
		"accent": Color(0.92, 0.48, 0.32),
	},
	"workshop": {
		"title": "齿轮技师",
		"shirt": Color(0.20, 0.46, 0.72),
		"vest": Color(0.62, 0.44, 0.18),
		"hat": Color(0.46, 0.36, 0.26),
		"band": Color(0.94, 0.74, 0.26),
		"hat_style": "goggles",
		"tool": "wrench",
		"accent": Color(0.94, 0.76, 0.34),
	},
	"house": {
		"title": "家政民",
		"shirt": Color(0.76, 0.48, 0.32),
		"vest": Color(0.48, 0.34, 0.24),
		"hat": Color(0.86, 0.72, 0.46),
		"band": Color(0.84, 0.42, 0.34),
		"hat_style": "straw_leaf",
		"tool": "basket",
		"accent": Color(0.92, 0.74, 0.52),
	},
	"warehouse": {
		"title": "仓管员",
		"shirt": Color(0.66, 0.52, 0.32),
		"vest": Color(0.30, 0.42, 0.28),
		"hat": Color(0.56, 0.42, 0.26),
		"band": Color(0.86, 0.72, 0.34),
		"hat_style": "headband",
		"tool": "ledger",
		"accent": Color(0.84, 0.70, 0.44),
	},
	"campfire": {
		"title": "守火人",
		"shirt": Color(0.78, 0.40, 0.20),
		"vest": Color(0.44, 0.26, 0.16),
		"hat": Color(0.66, 0.44, 0.26),
		"band": Color(0.98, 0.72, 0.24),
		"hat_style": "headband",
		"tool": "flask",
		"accent": Color(1.0, 0.64, 0.28),
	},
	"clinic": {
		"title": "药师",
		"shirt": Color(0.84, 0.94, 0.88),
		"vest": Color(0.24, 0.52, 0.38),
		"hat": Color(0.95, 0.96, 0.94),
		"band": Color(0.86, 0.22, 0.22),
		"hat_style": "medic_cross",
		"tool": "herb_vial",
		"accent": Color(0.54, 0.94, 0.70),
	},
	"tavern": {
		"title": "酒馆掌柜",
		"shirt": Color(0.90, 0.84, 0.72),
		"vest": Color(0.62, 0.36, 0.18),
		"hat": Color(0.48, 0.30, 0.18),
		"band": Color(0.88, 0.26, 0.22),
		"hat_style": "feather_plume",
		"tool": "ale_mug",
		"accent": Color(0.96, 0.74, 0.36),
	},
	"church": {
		"title": "圣堂牧师",
		"shirt": Color(0.92, 0.90, 0.84),
		"vest": Color(0.48, 0.28, 0.62),
		"hat": Color(0.94, 0.90, 0.78),
		"band": Color(0.96, 0.80, 0.30),
		"hat_style": "priest_mitre",
		"tool": "staff",
		"accent": Color(0.98, 0.88, 0.48),
	},
	"market": {
		"title": "集市商贩",
		"shirt": Color(0.18, 0.60, 0.46),
		"vest": Color(0.74, 0.54, 0.18),
		"hat": Color(0.24, 0.52, 0.40),
		"band": Color(0.98, 0.82, 0.28),
		"hat_style": "feather_plume",
		"tool": "coin_scale",
		"accent": Color(1.0, 0.84, 0.34),
	},
	"academy": {
		"title": "研究院学者",
		"shirt": Color(0.20, 0.34, 0.66),
		"vest": Color(0.16, 0.24, 0.48),
		"hat": Color(0.18, 0.28, 0.56),
		"band": Color(0.94, 0.78, 0.30),
		"hat_style": "scholar_tassel",
		"tool": "scroll",
		"accent": Color(0.56, 0.76, 1.0),
	},
	"expedition_guild": {
		"title": "探险家",
		"shirt": Color(0.66, 0.58, 0.36),
		"vest": Color(0.42, 0.28, 0.16),
		"hat": Color(0.48, 0.34, 0.20),
		"band": Color(0.84, 0.36, 0.20),
		"hat_style": "feather_plume",
		"tool": "compass",
		"accent": Color(0.92, 0.72, 0.40),
	},
	"notice_board": {
		"title": "镇务书记",
		"shirt": Color(0.48, 0.56, 0.38),
		"vest": Color(0.44, 0.32, 0.20),
		"hat": Color(0.62, 0.50, 0.34),
		"band": Color(0.84, 0.70, 0.32),
		"hat_style": "scholar_tassel",
		"tool": "ledger",
		"accent": Color(0.88, 0.82, 0.54),
	},
	"barracks": {
		"title": "军需匠",
		"shirt": Color(0.22, 0.36, 0.64),
		"vest": Color(0.44, 0.46, 0.52),
		"hat": Color(0.56, 0.60, 0.66),
		"band": Color(0.86, 0.22, 0.20),
		"hat_style": "steel_crest",
		"tool": "spear_shield",
		"accent": Color(0.64, 0.76, 0.96),
	},
	"watchtower": {
		"title": "瞭望哨兵",
		"shirt": Color(0.26, 0.46, 0.34),
		"vest": Color(0.46, 0.34, 0.22),
		"hat": Color(0.52, 0.56, 0.62),
		"band": Color(0.88, 0.66, 0.24),
		"hat_style": "steel_crest",
		"tool": "spear_shield",
		"accent": Color(0.62, 0.84, 0.58),
	},
	"ballista": {
		"title": "炮械工",
		"shirt": Color(0.54, 0.30, 0.22),
		"vest": Color(0.36, 0.36, 0.40),
		"hat": Color(0.46, 0.46, 0.52),
		"band": Color(0.94, 0.58, 0.20),
		"hat_style": "goggles",
		"tool": "anvil_hammer",
		"accent": Color(0.94, 0.60, 0.34),
	},
	"frost_tower": {
		"title": "冰霜术士",
		"shirt": Color(0.34, 0.68, 0.88),
		"vest": Color(0.22, 0.40, 0.64),
		"hat": Color(0.58, 0.82, 0.96),
		"band": Color(0.92, 0.98, 1.0),
		"hat_style": "crystal_crown",
		"tool": "rune_wand",
		"accent": Color(0.58, 0.90, 1.0),
	},
	"radiant_tower": {
		"title": "圣光祭司",
		"shirt": Color(0.94, 0.84, 0.44),
		"vest": Color(0.76, 0.52, 0.18),
		"hat": Color(0.98, 0.90, 0.56),
		"band": Color(1.0, 0.96, 0.82),
		"hat_style": "priest_mitre",
		"tool": "staff",
		"accent": Color(1.0, 0.90, 0.48),
	},
	"repair_pylon": {
		"title": "符文修缮师",
		"shirt": Color(0.24, 0.66, 0.64),
		"vest": Color(0.52, 0.38, 0.22),
		"hat": Color(0.30, 0.56, 0.58),
		"band": Color(0.46, 0.96, 0.86),
		"hat_style": "crystal_crown",
		"tool": "rune_wand",
		"accent": Color(0.46, 0.96, 0.86),
	},
	"beacon": {
		"title": "拓荒守碑人",
		"shirt": Color(0.26, 0.58, 0.62),
		"vest": Color(0.64, 0.48, 0.24),
		"hat": Color(0.78, 0.70, 0.54),
		"band": Color(0.34, 0.90, 0.86),
		"hat_style": "crystal_crown",
		"tool": "rune_wand",
		"accent": Color(0.42, 0.94, 0.90),
	},
	"wall": {
		"title": "筑城瓦匠",
		"shirt": Color(0.58, 0.52, 0.46),
		"vest": Color(0.38, 0.32, 0.28),
		"hat": Color(0.50, 0.46, 0.42),
		"band": Color(0.84, 0.50, 0.24),
		"hat_style": "headband",
		"tool": "sledge",
		"accent": Color(0.80, 0.72, 0.62),
	},
}

# Priority order when auto-assigning villagers to built structures (most visible craft & civic jobs first)
const JOB_ASSIGN_PRIORITY: Array[String] = [
	"lumber_camp", "farm", "well", "quarry", "iron_mine", "bakery", "blacksmith",
	"orchard", "sheep_farm", "windmill", "smelter", "weaving_mill", "tailor",
	"brewery", "clinic", "tavern", "church", "market", "academy", "workshop",
	"expedition_guild", "barracks", "sprinkler", "repair_pylon", "watchtower",
	"ballista", "frost_tower", "radiant_tower", "beacon", "warehouse", "notice_board",
]

static var _shader: Shader = null
static var _hat_tex_cache: Dictionary = {}
static var _tool_tex_cache: Dictionary = {}
static var _custom_tex_cache: Dictionary = {}


static func get_custom_sprite_texture(job_type: String, variant_idx: int = 0) -> Texture2D:
	var key := job_type if (not job_type.is_empty() and BUILDING_PROFESSIONS.has(job_type)) else ("pioneer_%d" % (absi(variant_idx) % 4))
	if _custom_tex_cache.has(key):
		return _custom_tex_cache[key]
	var path := "res://assets/sprites/villagers/vil_%s.png" % key
	var tex: Texture2D = load(path) if ResourceLoader.exists(path) else null
	_custom_tex_cache[key] = tex
	return tex


static func get_profile(job_type: String, villager_name: String, variant_idx: int = -1) -> Dictionary:
	if not job_type.is_empty() and BUILDING_PROFESSIONS.has(job_type):
		return BUILDING_PROFESSIONS[job_type]
	var idx := (variant_idx if variant_idx >= 0 else absi(villager_name.hash())) % PIONEER_PRESETS.size()
	return PIONEER_PRESETS[idx]


static func get_job_title(job_type: String, villager_name: String) -> String:
	var prof := get_profile(job_type, villager_name)
	return str(prof.get("title", "拓荒民"))


static func get_shared_shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = _SHADER_CODE
	return _shader


static func apply_to_material(mat: ShaderMaterial, job_type: String, villager_name: String, variant_idx: int = -1) -> void:
	var prof := get_profile(job_type, villager_name, variant_idx)
	mat.set_shader_parameter("shirt_col", prof["shirt"])
	mat.set_shader_parameter("vest_col", prof["vest"])
	mat.set_shader_parameter("hat_col", prof["hat"])
	mat.set_shader_parameter("band_col", prof["band"])
	mat.set_shader_parameter("remap_strength", 1.0)


static func get_hat_texture(hat_style: String, band_col: Color) -> Texture2D:
	var key := "%s_%s" % [hat_style, band_col.to_html(false)]
	if _hat_tex_cache.has(key):
		return _hat_tex_cache[key]
	var tex := _build_hat_texture(hat_style, band_col)
	_hat_tex_cache[key] = tex
	return tex


static func get_tool_texture(tool_id: String) -> Texture2D:
	if _tool_tex_cache.has(tool_id):
		return _tool_tex_cache[tool_id]
	var tex := _build_tool_texture(tool_id)
	_tool_tex_cache[tool_id] = tex
	return tex


static func _px(img: Image, x: int, y: int, col: Color) -> void:
	if x >= 0 and x < img.get_width() and y >= 0 and y < img.get_height():
		img.set_pixel(x, y, col)


static func _rect(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	for dy in range(h):
		for dx in range(w):
			_px(img, x + dx, y + dy, col)


static func _outline_image(img: Image) -> void:
	var w := img.get_width()
	var h := img.get_height()
	var pts: Array[Vector2i] = []
	for y in range(h):
		for x in range(w):
			if img.get_pixel(x, y).a > 0.1:
				continue
			var adj := (
				(x > 0 and img.get_pixel(x - 1, y).a > 0.1)
				or (x < w - 1 and img.get_pixel(x + 1, y).a > 0.1)
				or (y > 0 and img.get_pixel(x, y - 1).a > 0.1)
				or (y < h - 1 and img.get_pixel(x, y + 1).a > 0.1)
			)
			if adj:
				pts.append(Vector2i(x, y))
	for p in pts:
		img.set_pixel(p.x, p.y, _OUTLINE)


static func _build_hat_texture(style: String, band_col: Color) -> ImageTexture:
	var img := Image.create(18, 12, false, Image.FORMAT_RGBA8)
	img.fill(_TRANSPARENT)
	var hi := Color(1.0, 0.98, 0.90)
	var gold := Color(0.96, 0.78, 0.28)
	var gold_d := Color(0.72, 0.50, 0.16)

	match style:
		"chef_toque":
			# Tall puffy white baker chef hat rising cleanly above hat brim
			_rect(img, 5, 2, 8, 7, Color(0.96, 0.95, 0.92))
			_rect(img, 4, 3, 10, 4, Color(0.99, 0.98, 0.96))
			_rect(img, 6, 1, 6, 2, hi)
			_rect(img, 5, 8, 8, 2, Color(0.86, 0.84, 0.80))
		"miner_lamp":
			# Bright golden headlamp clipped to front of iron miner helmet
			_rect(img, 7, 4, 4, 4, gold_d)
			_rect(img, 8, 5, 2, 2, Color(1.0, 0.96, 0.48))
			_px(img, 8, 5, Color(1.0, 1.0, 0.92))
		"priest_mitre":
			# Gold-trimmed pointed mitre crown with tiny cross
			_rect(img, 6, 4, 6, 5, Color(0.95, 0.92, 0.84))
			_rect(img, 7, 2, 4, 2, Color(0.95, 0.92, 0.84))
			_rect(img, 8, 1, 2, 1, gold)
			_rect(img, 8, 3, 2, 5, gold)
			_rect(img, 7, 5, 4, 1, gold)
			_rect(img, 6, 8, 6, 2, band_col)
		"feather_plume":
			# Curved jaunty feather tucked into right side of hat
			_px(img, 11, 8, band_col)
			_rect(img, 11, 5, 2, 3, band_col)
			_rect(img, 12, 3, 2, 3, band_col.lightened(0.22))
			_rect(img, 13, 2, 2, 2, hi)
		"medic_cross":
			# Clean white medic badge with crisp red cross
			_rect(img, 6, 3, 6, 6, Color(0.96, 0.97, 0.95))
			_rect(img, 8, 4, 2, 4, Color(0.88, 0.18, 0.18))
			_rect(img, 7, 5, 4, 2, Color(0.88, 0.18, 0.18))
		"goggles":
			# Twin brass-rimmed craftsman goggles perched on forehead/cap
			_rect(img, 5, 5, 3, 3, gold)
			_rect(img, 10, 5, 3, 3, gold)
			_px(img, 6, 6, Color(0.56, 0.90, 0.98))
			_px(img, 11, 6, Color(0.56, 0.90, 0.98))
			_rect(img, 8, 6, 2, 1, gold_d)
		"wheat_stalk":
			# Golden wheat ear tucked into hatband
			_px(img, 11, 8, Color(0.74, 0.56, 0.20))
			_rect(img, 12, 5, 2, 3, gold)
			_rect(img, 13, 3, 2, 3, Color(1.0, 0.90, 0.42))
		"leaf_apple":
			# Sprouting green leaf & tiny red berry on orchard hat
			_rect(img, 10, 6, 3, 2, Color(0.32, 0.72, 0.26))
			_px(img, 12, 5, Color(0.48, 0.86, 0.34))
			_rect(img, 8, 6, 2, 2, Color(0.90, 0.20, 0.20))
		"wool_puff":
			# Fluffy cream wool pom-pom & trim on shepherd cap
			_rect(img, 6, 2, 6, 4, Color(0.95, 0.93, 0.86))
			_rect(img, 7, 1, 4, 2, hi)
		"scholar_tassel":
			# Flat mortarboard cap top with hanging gold tassel
			_rect(img, 4, 4, 10, 2, Color(0.18, 0.28, 0.56))
			_rect(img, 6, 3, 6, 1, Color(0.28, 0.42, 0.74))
			_rect(img, 13, 5, 1, 4, gold)
			_px(img, 13, 9, Color(1.0, 0.90, 0.48))
		"lumber_cap":
			# Warm fur trim crest on lumberjack cap
			_rect(img, 5, 4, 8, 3, Color(0.76, 0.22, 0.18))
			_rect(img, 5, 7, 8, 2, Color(0.90, 0.82, 0.68))
		"steel_crest":
			# Steel helm ridge + red military plume
			_rect(img, 7, 1, 4, 4, Color(0.88, 0.20, 0.18))
			_rect(img, 6, 4, 6, 4, Color(0.70, 0.74, 0.80))
			_rect(img, 7, 5, 2, 2, hi)
		"crystal_crown":
			# Glowing sky-cyan crystal crest mounted on bronze circlet
			_rect(img, 6, 7, 6, 2, gold_d)
			_rect(img, 8, 3, 2, 4, Color(0.36, 0.90, 0.98))
			_px(img, 8, 4, Color(0.84, 0.99, 1.0))
		"headband":
			# Tied artisan sweatband knot on side
			_rect(img, 5, 7, 8, 2, band_col)
			_px(img, 13, 7, band_col.lightened(0.15))
			_px(img, 14, 8, band_col)
		"kerchief":
			# Knotted cloth kerchief tails at side
			_rect(img, 11, 6, 3, 2, band_col)
			_px(img, 13, 8, band_col.lightened(0.12))
			_px(img, 14, 7, band_col)
		_:
			# Subtle green leaf tucked on starter straw hat
			_rect(img, 11, 6, 2, 2, Color(0.38, 0.74, 0.28))
			_px(img, 13, 5, Color(0.56, 0.88, 0.36))

	_outline_image(img)
	return ImageTexture.create_from_image(img)


static func _build_tool_texture(tool_id: String) -> ImageTexture:
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(_TRANSPARENT)
	var wood := Color(0.64, 0.40, 0.20)
	var wood_d := Color(0.44, 0.26, 0.12)
	var steel := Color(0.74, 0.80, 0.86)
	var steel_h := Color(0.92, 0.96, 1.0)
	var gold := Color(0.95, 0.78, 0.28)
	var cream := Color(0.95, 0.92, 0.82)

	match tool_id:
		"axe":
			_rect(img, 6, 3, 2, 9, wood)
			_rect(img, 8, 3, 3, 4, steel)
			_rect(img, 10, 3, 1, 4, steel_h)
		"sickle":
			_rect(img, 5, 8, 2, 4, wood)
			_rect(img, 6, 3, 4, 2, steel)
			_rect(img, 9, 4, 2, 3, steel_h)
			_rect(img, 7, 7, 2, 1, steel)
		"bucket":
			_rect(img, 4, 5, 6, 6, wood)
			_rect(img, 4, 7, 6, 1, steel)
			_rect(img, 5, 5, 4, 2, Color(0.36, 0.80, 0.96))
			_rect(img, 5, 3, 4, 1, steel)
		"sledge":
			_rect(img, 6, 5, 2, 7, wood)
			_rect(img, 3, 3, 8, 3, Color(0.58, 0.58, 0.62))
			_rect(img, 4, 3, 6, 1, steel)
		"pickaxe":
			_rect(img, 6, 5, 2, 7, wood)
			_rect(img, 3, 3, 8, 2, steel)
			_px(img, 2, 4, steel_h)
			_px(img, 11, 4, steel_h)
		"crook":
			_rect(img, 6, 3, 2, 9, wood)
			_rect(img, 7, 2, 3, 2, wood)
			_px(img, 9, 4, wood_d)
		"apple_basket":
			_rect(img, 3, 6, 8, 5, wood)
			_rect(img, 4, 4, 2, 2, Color(0.90, 0.22, 0.20))
			_rect(img, 7, 4, 2, 2, Color(0.94, 0.30, 0.22))
			_px(img, 6, 3, Color(0.38, 0.76, 0.28))
		"flour_sack":
			_rect(img, 4, 5, 6, 6, cream)
			_rect(img, 5, 3, 4, 2, Color(0.86, 0.80, 0.66))
			_rect(img, 4, 5, 6, 1, gold)
		"baguette":
			_rect(img, 3, 7, 8, 3, Color(0.86, 0.58, 0.22))
			_rect(img, 4, 6, 6, 2, Color(0.96, 0.76, 0.38))
			_px(img, 5, 7, wood_d)
			_px(img, 8, 7, wood_d)
		"shuttle":
			_rect(img, 3, 5, 8, 4, wood)
			_rect(img, 5, 6, 4, 2, Color(0.46, 0.68, 0.96))
		"shears":
			_rect(img, 4, 3, 2, 5, steel)
			_rect(img, 7, 3, 2, 5, steel_h)
			_rect(img, 5, 7, 3, 2, gold)
			_rect(img, 4, 9, 2, 2, gold)
			_rect(img, 7, 9, 2, 2, gold)
		"ale_mug":
			_rect(img, 4, 5, 5, 6, wood)
			_rect(img, 9, 6, 2, 4, wood_d)
			_rect(img, 4, 3, 5, 2, Color(0.98, 0.96, 0.90))
		"tongs":
			_rect(img, 6, 5, 2, 7, Color(0.40, 0.42, 0.46))
			_rect(img, 4, 3, 2, 3, steel)
			_rect(img, 8, 3, 2, 3, steel)
			_rect(img, 6, 3, 2, 2, Color(1.0, 0.46, 0.14))
		"anvil_hammer":
			_rect(img, 6, 5, 2, 7, wood)
			_rect(img, 3, 3, 7, 3, Color(0.38, 0.40, 0.46))
			_rect(img, 4, 3, 5, 1, steel)
		"wrench":
			_rect(img, 6, 5, 2, 7, gold)
			_rect(img, 4, 2, 6, 3, gold)
			_px(img, 6, 2, _TRANSPARENT)
			_px(img, 7, 2, _TRANSPARENT)
		"ledger":
			_rect(img, 4, 3, 6, 8, Color(0.56, 0.30, 0.18))
			_rect(img, 5, 4, 4, 6, cream)
			_rect(img, 6, 5, 2, 1, wood_d)
			_rect(img, 6, 7, 2, 1, wood_d)
		"herb_vial":
			_rect(img, 5, 5, 4, 6, Color(0.32, 0.84, 0.50))
			_rect(img, 6, 3, 2, 2, cream)
			_px(img, 6, 6, Color(0.76, 1.0, 0.84))
		"staff":
			_rect(img, 6, 4, 2, 8, wood)
			_rect(img, 5, 2, 4, 3, gold)
			_px(img, 6, 1, Color(1.0, 0.96, 0.72))
		"coin_scale":
			_rect(img, 6, 3, 2, 8, gold)
			_rect(img, 3, 4, 8, 1, gold)
			_rect(img, 2, 6, 3, 2, Color(1.0, 0.88, 0.36))
			_rect(img, 9, 6, 3, 2, Color(1.0, 0.88, 0.36))
		"scroll":
			_rect(img, 4, 3, 6, 8, cream)
			_rect(img, 3, 3, 8, 2, Color(0.28, 0.46, 0.82))
			_rect(img, 3, 9, 8, 2, Color(0.28, 0.46, 0.82))
		"compass":
			_rect(img, 4, 4, 6, 6, gold)
			_rect(img, 5, 5, 4, 4, cream)
			_px(img, 7, 6, Color(0.88, 0.20, 0.20))
			_px(img, 6, 7, Color(0.22, 0.42, 0.78))
		"spear_shield":
			_rect(img, 8, 2, 2, 10, wood)
			_rect(img, 8, 1, 2, 2, steel_h)
			_rect(img, 3, 5, 5, 5, Color(0.24, 0.44, 0.76))
			_px(img, 5, 7, gold)
		"rune_wand":
			_rect(img, 6, 5, 2, 7, wood)
			_rect(img, 5, 2, 4, 3, Color(0.36, 0.92, 0.98))
			_px(img, 6, 3, Color(0.86, 1.0, 1.0))
		"satchel":
			_rect(img, 4, 5, 6, 6, wood)
			_rect(img, 4, 5, 6, 2, wood_d)
			_px(img, 6, 7, gold)
		"basket":
			_rect(img, 3, 6, 8, 5, Color(0.80, 0.62, 0.32))
			_rect(img, 4, 4, 6, 2, Color(0.40, 0.74, 0.30))
		"flask":
			_rect(img, 5, 5, 4, 6, Color(0.34, 0.62, 0.84))
			_rect(img, 6, 3, 2, 2, wood)
		_:
			# Classic wooden mallet
			_rect(img, 6, 5, 2, 7, wood)
			_rect(img, 4, 3, 6, 3, Color(0.76, 0.50, 0.24))

	_outline_image(img)
	return ImageTexture.create_from_image(img)
