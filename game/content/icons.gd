## Godot 4.5+ · res://scenes/main.tscn
## Shared resource names and icons for GameData and policy rules. No state or I/O.
extends RefCounted

const _RESOURCE_ICON_PATHS: Dictionary = {
	"wood": "res://assets/sprites/icon_wood.png",
	"stone": "res://assets/sprites/icon_stone.png",
	"ore": "res://assets/sprites/icon_ore.png",
	"iron": "res://assets/sprites/icon_iron.png",
	"tools": "res://assets/sprites/icon_tools.png",
	"food": "res://assets/sprites/icon_food.png",
	"flour": "res://assets/sprites/icon_flour.png",
	"ration": "res://assets/sprites/icon_ration.png",
	"water": "res://assets/sprites/icon_water.png",
	"gold": "res://assets/sprites/icon_gold.png",
	"blueprint": "res://assets/sprites/icon_blueprint.png",
	"wool": "res://assets/sprites/icon_wool.png",
	"cloth": "res://assets/sprites/icon_cloth.png",
	"clothes": "res://assets/sprites/icon_clothes.png",
	"fruit": "res://assets/sprites/icon_fruit.png",
	"ale": "res://assets/sprites/icon_ale.png",
}


## Resolve resource labels without loading the game or its storage service.
static func get_resource_name(res_id: String) -> String:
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
