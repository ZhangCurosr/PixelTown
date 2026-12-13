extends Node2D
# 独立预览：把候选精灵和现有角色按脚本里的真实绘制高度摆在草地上，截一张 1280×720 实机比例图。
# 只读 art_tests/hero_lord_v1 和游戏素材，不写游戏目录。

const ROOT := "res://.."
const SPRITES := ROOT + "/../../game/assets/sprites/"
const CANDIDATES := ROOT + "/final/"

const ENTRIES := [
	{"label": "villager 38px", "path": SPRITES + "villager_walk_6x5.png", "height": 38.0, "frame": true},
	{"label": "guard 42px", "path": SPRITES + "unit_guard.png", "height": 42.0, "frame": false},
	{"label": "current hero 48px", "path": SPRITES + "unit_hero.png", "height": 48.0, "frame": false},
	{"label": "lord blue v1 48px", "path": CANDIDATES + "01_lord_blue.png", "height": 48.0, "frame": false},
	{"label": "lord blue v2 48px", "path": CANDIDATES + "04_lord_blue_v2.png", "height": 48.0, "frame": false},
	{"label": "lord blue v3 48px", "path": CANDIDATES + "06_lord_blue_v3.png", "height": 48.0, "frame": false},
	{"label": "lord plate 48px", "path": CANDIDATES + "02_lord_plate.png", "height": 48.0, "frame": false},
	{"label": "lord charge 48px", "path": CANDIDATES + "03_lord_charge.png", "height": 48.0, "frame": false},
]

const GRASS := ROOT + "/../../game/assets/backgrounds/tile_grass.png"
const BASELINE_Y := 470.0
const START_X := 120.0
const STEP_X := 145.0


func _ready() -> void:
	_add_ground()
	_add_shadow_strip()
	for i in range(ENTRIES.size()):
		_add_entry(ENTRIES[i], Vector2(START_X + STEP_X * i, BASELINE_Y))
	_add_portrait(Vector2(1070, 120))
	_add_caption()
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var image := get_viewport().get_texture().get_image()
	var out := ProjectSettings.globalize_path("res://") + "/../sheets/preview_ingame.png"
	var err := image.save_png(out)
	if err != OK:
		push_error("save_png failed: %s" % err)
	print("saved preview: ", out, " size=", image.get_size())
	get_tree().quit()


func _load_texture(path: String) -> Texture2D:
	var image := Image.load_from_file(ProjectSettings.globalize_path(path))
	if image == null or image.is_empty():
		push_error("cannot load " + path)
		return null
	return ImageTexture.create_from_image(image)


func _add_ground() -> void:
	var tex := _load_texture(GRASS)
	if tex == null:
		return
	var rect := TextureRect.new()
	rect.texture = tex
	rect.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	rect.stretch_mode = TextureRect.STRETCH_TILE
	rect.size = Vector2(1280, 560)
	rect.position = Vector2(0, 120)
	rect.modulate = Color(1, 1, 1, 1)
	add_child(rect)


func _add_shadow_strip() -> void:
	var shadow := ColorRect.new()
	shadow.color = Color(0.16, 0.12, 0.08, 0.35)
	shadow.size = Vector2(1280, 90)
	shadow.position = Vector2(0, 500)
	add_child(shadow)


func _add_entry(entry: Dictionary, pos: Vector2) -> void:
	var tex := _load_texture(str(entry["path"]))
	if tex == null:
		return
	var sprite := Sprite2D.new()
	sprite.texture = tex
	if bool(entry["frame"]):
		sprite.hframes = 6
		sprite.vframes = 5
		sprite.frame = 0
	var target := float(entry["height"])
	var scale_factor := target / float(tex.get_height())
	sprite.scale = Vector2(scale_factor, scale_factor)
	sprite.position = pos
	add_child(sprite)

	var label := Label.new()
	label.text = str(entry["label"])
	label.position = pos + Vector2(-72, 34)
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.72))
	label.add_theme_color_override("font_outline_color", Color(0.1, 0.06, 0.03))
	label.add_theme_constant_override("outline_size", 4)
	add_child(label)

	var ring := Line2D.new()
	ring.points = PackedVector2Array([pos + Vector2(-34, 0), pos + Vector2(34, 0)])
	ring.width = 1.0
	ring.default_color = Color(1, 0.85, 0.45, 0.35)
	add_child(ring)


func _add_portrait(at: Vector2) -> void:
	var tex := _load_texture(CANDIDATES + "05_lord_portrait.png")
	if tex == null:
		return
	var panel := ColorRect.new()
	panel.color = Color(0.11, 0.085, 0.06, 0.85)
	panel.size = Vector2(168, 196)
	panel.position = at
	add_child(panel)
	var sprite := Sprite2D.new()
	sprite.texture = tex
	var s := 176.0 / float(tex.get_height())
	sprite.scale = Vector2(s, s)
	sprite.position = at + Vector2(84, 100)
	add_child(sprite)
	var label := Label.new()
	label.text = "portrait 64x72 slot preview"
	label.position = at + Vector2(0, -22)
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.72))
	add_child(label)


func _add_caption() -> void:
	var label := Label.new()
	label.text = "PixelTown hero candidates - real in-game draw heights on grass tile, nearest filter, 1x"
	label.position = Vector2(24, 24)
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.72))
	label.add_theme_color_override("font_outline_color", Color(0.1, 0.06, 0.03))
	label.add_theme_constant_override("outline_size", 5)
	add_child(label)
