## Godot 4.5+ · res://scenes/main.tscn
## Static people definitions for GameData. No session state or file I/O.
extends RefCounted

const VILLAGER_NAMES: Array[String] = [
	"阿木", "小禾", "石头", "晴儿", "铁柱", "翠花",
	"明朗", "琥珀", "青松", "溪月", "山风", "星语",
	"云舒", "林深", "暖阳", "麦穗", "寒锋", "凌霜",
]

const BOND_TITLES: Array[String] = [
	"初识",
	"熟稔",
	"友善",
	"挚友",
	"知己",
	"生死之交",
]

const GIFT_ITEM_IDS: Array[String] = [
	"golden_wheat",
	"dewberry",
	"sun_melon",
	"amber_pumpkin",
	"frostleaf_yam",
	"frost_radish",
	"ration",
	"ale",
	"fruit",
	"clothes",
	"tools",
]

const VILLAGER_TRAITS: Array[Dictionary] = [
	{
		"id": "industrious",
		"name": "勤劳农夫",
		"desc": "踏实肯干，最看重丰收的谷物与温热面包。",
		"favorites": ["amber_pumpkin", "golden_wheat", "ration"],
		"likes": ["frost_radish", "frostleaf_yam", "fruit"],
	},
	{
		"id": "sweet_tooth",
		"name": "甜点爱好者",
		"desc": "性格明快，对清甜浆果与多汁夏瓜毫无抵抗力。",
		"favorites": ["dewberry", "sun_melon", "ration"],
		"likes": ["fruit", "amber_pumpkin", "ale"],
	},
	{
		"id": "gourmet",
		"name": "美食鉴赏家",
		"desc": "热衷品尝美酒佳肴，收礼后干劲十足。",
		"favorites": ["ale", "amber_pumpkin", "sun_melon"],
		"likes": ["ration", "dewberry", "frost_radish"],
	},
	{
		"id": "artisan",
		"name": "巧手工匠",
		"desc": "崇尚精湛技艺，偏爱精良工具与耐存薯类。",
		"favorites": ["tools", "frostleaf_yam", "ale"],
		"likes": ["clothes", "golden_wheat", "ration"],
	},
	{
		"id": "scholar",
		"name": "博物学者",
		"desc": "痴迷观察四季风物，喜爱稀罕季作与暖衣。",
		"favorites": ["dewberry", "frost_radish", "clothes"],
		"likes": ["sun_melon", "frostleaf_yam", "ale"],
	},
	{
		"id": "guardian",
		"name": "热心守望者",
		"desc": "豪爽仗义，偏爱耐寒萝卜、武器与军用面包。",
		"favorites": ["ration", "frost_radish", "tools"],
		"likes": ["ale", "frostleaf_yam", "clothes"],
	},
]
