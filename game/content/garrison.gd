## Godot 4.5+ · res://scenes/main.tscn
## Static garrison definitions for GameData. No session state or file I/O.
extends RefCounted

const HERO_NAME: String = "艾伦"

const HERO_TITLE: String = "边境队长"

const HERO_MAX_LEVEL: int = 10

const GARRISON_MAX_LEVEL: int = 10

const HERO_WEAPONS: Array[Dictionary] = [
	{
		"tier": 0,
		"name": "精铁长剑",
		"atk_bonus": 0.0,
		"armor_pen": 0.0,
		"atk_speed_bonus": 0.0,
		"cleave_radius": 0.0,
		"cost": {},
		"desc": "边境拓荒队的制式长剑，坚固可靠。",
		"tint": Color(1.0, 1.0, 1.0, 1.0),
	},
	{
		"tier": 1,
		"name": "精钢阔剑",
		"atk_bonus": 12.0,
		"armor_pen": 0.25,
		"atk_speed_bonus": 0.06,
		"cleave_radius": 0.0,
		"cost": {"iron": 4, "tools": 2, "gold": 35},
		"desc": "铁匠铺淬火锻打的精钢阔剑：攻击 +12，破甲 25%，攻速 +6%。",
		"tint": Color(0.86, 0.96, 1.05, 1.0),
	},
	{
		"tier": 2,
		"name": "符文战刃",
		"atk_bonus": 26.0,
		"armor_pen": 0.55,
		"atk_speed_bonus": 0.14,
		"cleave_radius": 42.0,
		"cost": {"iron": 8, "tools": 4, "gold": 75},
		"desc": "铭刻边境符文的蓝光战刃：攻击 +26，破甲 55%，攻速 +14%，普攻附带小范围顺劈。",
		"tint": Color(0.75, 0.95, 1.15, 1.0),
	},
	{
		"tier": 3,
		"name": "圣银巨剑",
		"atk_bonus": 46.0,
		"armor_pen": 1.0,
		"atk_speed_bonus": 0.22,
		"cleave_radius": 68.0,
		"cost": {"iron": 14, "tools": 8, "gold": 130, "blueprint": 1},
		"desc": "传奇圣银巨剑：攻击 +46，完全无视护甲，攻速 +22%，普攻释放圣银剑气顺劈周围敌军！",
		"tint": Color(1.12, 1.04, 0.80, 1.0),
	},
]

const HERO_ARMORS: Array[Dictionary] = [
	{
		"tier": 0,
		"name": "旅人皮甲",
		"hp_bonus": 0.0,
		"damage_reduction": 0.12,
		"regen_bonus": 0.0,
		"cost": {},
		"desc": "轻便耐穿的边境皮甲，减伤 12%。",
	},
	{
		"tier": 1,
		"name": "锁子战甲",
		"hp_bonus": 75.0,
		"damage_reduction": 0.24,
		"regen_bonus": 2.0,
		"cost": {"iron": 4, "tools": 2, "gold": 35},
		"desc": "密织精铁锁环甲：生命 +75，减伤 24%，战后回血 +2/秒。",
	},
	{
		"tier": 2,
		"name": "精钢重铠",
		"hp_bonus": 165.0,
		"damage_reduction": 0.36,
		"regen_bonus": 4.5,
		"cost": {"iron": 8, "tools": 4, "gold": 75},
		"desc": "铁匠铺锻造的精钢全身铠：生命 +165，减伤 36%，回血 +4.5/秒。",
	},
	{
		"tier": 3,
		"name": "守护者板甲",
		"hp_bonus": 290.0,
		"damage_reduction": 0.48,
		"regen_bonus": 8.0,
		"cost": {"iron": 14, "tools": 8, "gold": 130, "blueprint": 1},
		"desc": "边境守护者的荣耀板甲：生命 +290，减伤 48%，回血 +8/秒！",
	},
]

const GUARD_GEAR_TIERS: Array[Dictionary] = [
	{
		"tier": 0,
		"name": "民兵铁矛",
		"hp_mult": 1.0,
		"atk_mult": 1.0,
		"damage_reduction": 0.10,
		"cost": {},
		"desc": "兵营卫兵的初始制式铁矛与木盾。",
		"tint": Color(1.0, 1.0, 1.0, 1.0),
	},
	{
		"tier": 1,
		"name": "精铁长戟",
		"hp_mult": 1.28,
		"atk_mult": 1.28,
		"damage_reduction": 0.22,
		"cost": {"iron": 5, "tools": 2, "gold": 40},
		"desc": "全体兵营卫兵装备精铁长戟与链甲：生命 +28%，攻击 +28%，减伤 22%。",
		"tint": Color(0.88, 0.96, 1.06, 1.0),
	},
	{
		"tier": 2,
		"name": "精钢连甲",
		"hp_mult": 1.62,
		"atk_mult": 1.60,
		"damage_reduction": 0.34,
		"cost": {"iron": 10, "tools": 5, "gold": 85},
		"desc": "全体兵营卫兵换装精钢连甲与重戟：生命 +62%，攻击 +60%，减伤 34%。",
		"tint": Color(0.82, 0.94, 1.14, 1.0),
	},
	{
		"tier": 3,
		"name": "边境禁卫套",
		"hp_mult": 2.05,
		"atk_mult": 2.00,
		"damage_reduction": 0.45,
		"cost": {"iron": 16, "tools": 9, "gold": 145, "blueprint": 1},
		"desc": "传奇边境禁卫全套军备：全体卫兵生命 +105%，攻击 +100%，减伤 45%！",
		"tint": Color(1.10, 1.02, 0.82, 1.0),
	},
]

const HERO_ABILITIES: Dictionary = {
	"whirlwind": {
		"id": "whirlwind",
		"name": "旋风斩",
		"hotkey": "Q",
		"cooldown": 14.0,
		"radius": 140.0,
		"stun_duration": 1.4,
		"icon": "res://assets/sprites/icon_skill_whirlwind.png",
		"desc": "围绕队长艾伦发动强力旋风剑斩，对周围敌军造成高额范围破甲伤害，并将其击退与眩晕 1.4 秒！",
	},
	"warcry": {
		"id": "warcry",
		"name": "战吼鼓舞",
		"hotkey": "E",
		"cooldown": 22.0,
		"duration": 10.0,
		"heal_ratio": 0.35,
		"buff_mult": 1.35,
		"icon": "res://assets/sprites/icon_skill_warcry.png",
		"desc": "吹响边境号角：立即回复队长 35% 生命（并治疗周围卫兵），10 秒内大幅提升队长、全体卫兵与防御塔 35% 攻速与攻击力！",
	},
}
