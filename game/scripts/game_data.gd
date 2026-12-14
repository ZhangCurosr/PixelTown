extends Node

const TILE_SIZE: int = 48
const CHUNK_SIZE: int = 12 # 12x12 tiles = 576x576 px per procedural chunk

const SAVE_KEY: String = "frontier_town_save_v2"
const BEST_KEY: String = "frontier_town_best_v2"

var pending_load_save: bool = false
var cached_save_data: Dictionary = {}
var selected_difficulty: int = 1 # 0=休闲, 1=标准生存(默认), 2=严酷荒野

const DIFFICULTIES: Array[Dictionary] = [
	{
		"id": 0,
		"name": "休闲拓荒",
		"desc": "消耗较缓，敌袭较弱，适合轻松建造与体验生产链。",
		"drain_mult": 0.72,
		"raid_mult": 0.72,
		"disaster_mult": 0.65,
		"start_bonus": 1.35,
	},
	{
		"id": 1,
		"name": "边境生存",
		"desc": "标准挑战：平衡粮水、面粉烘焙、炼铁锻造、金币税收与战术塔防！",
		"drain_mult": 1.0,
		"raid_mult": 1.0,
		"disaster_mult": 1.0,
		"start_bonus": 1.0,
	},
	{
		"id": 2,
		"name": "严酷荒野",
		"desc": "高难度：严冬暴雪、干旱火灾、士气罢工与攻城兽潮接踵而至！",
		"drain_mult": 1.30,
		"raid_mult": 1.38,
		"disaster_mult": 1.35,
		"start_bonus": 0.85,
	},
]

const TAX_RATES: Array[Dictionary] = [
	{"id": 0, "name": "轻税", "gold_mult": 0.60, "morale_delta": 1.6, "desc": "税收-40%，持续提升士气"},
	{"id": 1, "name": "平税", "gold_mult": 1.00, "morale_delta": 0.0, "desc": "标准税收与士气平衡"},
	{"id": 2, "name": "重税", "gold_mult": 1.65, "morale_delta": -2.4, "desc": "税收+65%，但会降低士气"},
]

const CATEGORIES: Array[Dictionary] = [
	{"id": "gather", "name": "采集"},
	{"id": "industry", "name": "加工"},
	{"id": "town", "name": "民生"},
	{"id": "defense", "name": "防御"},
]

const BUILDINGS: Dictionary = {
	# --- 采集 (Gather) ---
	"lumber_camp": {
		"id": "lumber_camp",
		"name": "伐木场",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_lumber.png",
		"cost": {"wood": 14},
		"max_hp": 95,
		"produce_type": "wood",
		"produce_amount": 4,
		"produce_interval": 6.0,
		"desc": "自动产出木材，靠近森林树群时额外增产 +50%。",
	},
	"farm": {
		"id": "farm",
		"name": "麦田",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_farm.png",
		"cost": {"wood": 12, "water": 6},
		"max_hp": 85,
		"produce_type": "food",
		"produce_amount": 5,
		"produce_interval": 5.8,
		"desc": "种植四季特色作物并产出小麦！点击可切换作物（默认自动应季）；受【自动洒水器】灌溉时生长与产量 +35%！",
	},
	"sprinkler": {
		"id": "sprinkler",
		"name": "自动洒水器",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_sprinkler.png",
		"cost": {"wood": 14, "stone": 12, "water": 10, "gold": 12},
		"max_hp": 115,
		"radius": 165.0,
		"desc": "自动旋转洒水灌溉周边麦田与果园：作物生长速度 +35%、收获产量 +35% 并免疫干旱减产！升级可大幅扩大灌溉范围。",
	},
	"well": {
		"id": "well",
		"name": "清泉水井",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_well.png",
		"cost": {"wood": 10, "stone": 12},
		"max_hp": 120,
		"produce_type": "water",
		"produce_amount": 5,
		"produce_interval": 5.4,
		"radius": 220.0,
		"desc": "持续产水供村民饮用、灌溉麦田、烘焙面包与灭火。升级后可抗旱！",
	},
	"quarry": {
		"id": "quarry",
		"name": "采石场",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_quarry.png",
		"cost": {"wood": 16, "stone": 8},
		"max_hp": 130,
		"produce_type": "stone",
		"produce_amount": 4,
		"produce_interval": 6.2,
		"desc": "自动开采石料并附带少量铁矿；建在岩石高地或晶石遗迹产出 +50%！",
	},
	"iron_mine": {
		"id": "iron_mine",
		"name": "铁矿井",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_iron_mine.png",
		"cost": {"wood": 22, "stone": 18, "gold": 12},
		"max_hp": 155,
		"produce_type": "ore",
		"produce_amount": 5,
		"produce_interval": 6.5,
		"desc": "深井开采大量铁矿！建在岩石高地/焦岩荒原产出 +50% 并伴生金币！",
	},
	"sheep_farm": {
		"id": "sheep_farm",
		"name": "牧羊场",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_sheep_farm.png",
		"cost": {"wood": 18, "food": 8},
		"max_hp": 100,
		"produce_type": "wool",
		"produce_amount": 3,
		"produce_interval": 6.4,
		"desc": "纺织链起点：放牧绵羊稳定产出【羊毛】，建在绿地草场增产 +30%，供织布坊加工。",
	},
	"orchard": {
		"id": "orchard",
		"name": "果园",
		"category": "gather",
		"sprite": "res://assets/sprites/bld_orchard.png",
		"cost": {"wood": 16, "water": 8, "gold": 8},
		"max_hp": 95,
		"produce_type": "fruit",
		"produce_amount": 4,
		"produce_interval": 6.0,
		"desc": "酿造链起点：种植葡萄与浆果产出【鲜果】！靠近河道/水井 +30%，金秋丰收，供酿酒坊酿造美酒。",
	},

	# --- 加工 (Industry) ---
	"windmill": {
		"id": "windmill",
		"name": "风车磨坊",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_windmill.png",
		"cost": {"wood": 22, "stone": 14, "gold": 10},
		"max_hp": 125,
		"radius": 220.0,
		"input_cost": {"food": 3},
		"produce_type": "flour",
		"produce_amount": 3,
		"produce_interval": 6.0,
		"desc": "加工链1：将【3小麦】磨成【3面粉】，同时令周围麦田增产 +25%！",
	},
	"bakery": {
		"id": "bakery",
		"name": "面包房",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_bakery.png",
		"cost": {"wood": 20, "stone": 16, "gold": 10},
		"max_hp": 120,
		"input_cost": {"flour": 2, "water": 2},
		"produce_type": "ration",
		"produce_amount": 4,
		"produce_interval": 6.5,
		"desc": "加工链2：将【2面粉+2水】烘焙为【4精制面包】！缺面粉时可用4小麦低效应急。",
	},
	"weaving_mill": {
		"id": "weaving_mill",
		"name": "织布坊",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_weaving_mill.png",
		"cost": {"wood": 22, "stone": 12, "gold": 12},
		"max_hp": 125,
		"input_cost": {"wool": 3},
		"produce_type": "cloth",
		"produce_amount": 2,
		"produce_interval": 6.4,
		"desc": "纺织链1：将【3羊毛】织成【2布匹】，输送给裁缝铺缝制御寒衣物。",
	},
	"tailor": {
		"id": "tailor",
		"name": "裁缝铺",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_tailor.png",
		"cost": {"wood": 22, "stone": 14, "gold": 16},
		"max_hp": 130,
		"input_cost": {"cloth": 2},
		"produce_type": "clothes",
		"produce_amount": 2,
		"produce_interval": 6.8,
		"desc": "纺织链2：将【2布匹】缝制为【2御寒衣物】！满足镇民衣物需求，大幅降低冬季冻伤与粮薪消耗！",
	},
	"brewery": {
		"id": "brewery",
		"name": "酿酒坊",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_brewery.png",
		"cost": {"wood": 24, "stone": 16, "gold": 14},
		"max_hp": 135,
		"input_cost": {"fruit": 3, "water": 2},
		"produce_type": "ale",
		"produce_amount": 3,
		"produce_interval": 6.6,
		"desc": "酿造链：将【3鲜果+2水】酿造为【3麦酒/果酒】供酒馆消费！缺鲜果时可用4小麦低效酿造。",
	},
	"smelter": {
		"id": "smelter",
		"name": "炼铁炉",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_smelter.png",
		"cost": {"wood": 20, "stone": 24, "ore": 8},
		"max_hp": 165,
		"input_cost": {"ore": 3, "wood": 2},
		"produce_type": "iron",
		"produce_amount": 2,
		"produce_interval": 7.0,
		"desc": "冶炼链1：将【3铁矿+2木材】熔炼为【2精铁锭】，并加速全镇采集 +15%/级！",
	},
	"blacksmith": {
		"id": "blacksmith",
		"name": "铁匠铺",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_blacksmith.png",
		"cost": {"wood": 24, "stone": 22, "iron": 4, "gold": 18},
		"max_hp": 175,
		"input_cost": {"iron": 2, "wood": 2, "gold": 6},
		"produce_type": "tools",
		"produce_amount": 2,
		"produce_interval": 8.0,
		"desc": "冶炼链2：锻造【精良工具/武器】！提升全镇采集、防御塔伤害(+15%/级)与卫兵战力！",
	},
	"workshop": {
		"id": "workshop",
		"name": "自动工坊",
		"category": "industry",
		"sprite": "res://assets/sprites/bld_workshop.png",
		"cost": {"wood": 28, "stone": 24, "iron": 3, "gold": 25, "blueprint": 1},
		"max_hp": 165,
		"requires_tech": "tech_automation",
		"desc": "【科技解锁：齿轮自动化】每级派出 1 辆自动推车巡回搬运物资，大幅提升全镇物流与生产效率！",
	},

	# --- 民生 (Town) ---
	"dirt_road": {
		"id": "dirt_road",
		"name": "乡间土路",
		"category": "town",
		"sprite": "res://assets/sprites/icon_dirt_road.png",
		"cost": {"wood": 1},
		"is_road": true,
		"road_tier": 1,
		"desc": "左键拖拽批量铺路！走在土路上移速 +35%，临路民居/集市/酒馆收益 +8%，可升级为青石板路。",
	},
	"stone_road": {
		"id": "stone_road",
		"name": "青石板路",
		"category": "town",
		"sprite": "res://assets/sprites/icon_stone_road.png",
		"cost": {"stone": 1, "gold": 1},
		"is_road": true,
		"road_tier": 2,
		"desc": "左键拖拽铺设（可直接覆盖升级土路）！走在青石板路上移速 +55%，临路民居/集市/酒馆收益 +15%。",
	},
	"house": {
		"id": "house",
		"name": "温暖民居",
		"category": "town",
		"sprite": "res://assets/sprites/bld_house.png",
		"cost": {"wood": 16, "stone": 6},
		"max_hp": 105,
		"pop_cap": 2,
		"desc": "人口上限 +2/级，冬季保暖，并按税率与幸福度定期缴纳金币税收。",
	},
	"warehouse": {
		"id": "warehouse",
		"name": "储物仓库",
		"category": "town",
		"sprite": "res://assets/sprites/bld_warehouse.png",
		"cost": {"wood": 22, "stone": 12},
		"max_hp": 155,
		"storage_cap": 150,
		"desc": "全资源上限 +150/级，就近卸货点大幅缩短村民搬运往返路程。",
	},
	"campfire": {
		"id": "campfire",
		"name": "篝火广场",
		"category": "town",
		"sprite": "res://assets/sprites/bld_campfire.png",
		"cost": {"wood": 14, "stone": 10},
		"max_hp": 125,
		"radius": 280.0,
		"desc": "冬季驱寒防冻伤、稳定幸福度，击退兽潮或灭火后举办庆功篝火会。",
	},
	"clinic": {
		"id": "clinic",
		"name": "草药医馆",
		"category": "town",
		"sprite": "res://assets/sprites/bld_clinic.png",
		"cost": {"wood": 22, "stone": 14, "water": 10, "gold": 12},
		"max_hp": 120,
		"radius": 320.0,
		"desc": "快速救治受伤、冻伤或饥渴濒危的村民，显著降低人员伤亡！",
	},
	"tavern": {
		"id": "tavern",
		"name": "边境酒馆",
		"category": "town",
		"sprite": "res://assets/sprites/bld_tavern.png",
		"cost": {"wood": 26, "stone": 18, "iron": 2, "gold": 16},
		"max_hp": 150,
		"radius": 320.0,
		"desc": "满足镇民【娱乐】需求！优先消耗【2麦酒】大幅提升娱乐度与幸福度并赚取高额金币；缺酒时可用粮水应急。",
	},
	"church": {
		"id": "church",
		"name": "圣钟教堂",
		"category": "town",
		"sprite": "res://assets/sprites/bld_church.png",
		"cost": {"wood": 26, "stone": 24, "gold": 20},
		"max_hp": 175,
		"radius": 360.0,
		"desc": "满足镇民【祈祷/信仰】需求！每级庇佑 6 名镇民，持续提升信仰与幸福度，抚平灾后恐慌并增进干劲！",
	},
	"market": {
		"id": "market",
		"name": "边境集市",
		"category": "town",
		"sprite": "res://assets/sprites/bld_market.png",
		"cost": {"wood": 24, "stone": 16, "gold": 14},
		"max_hp": 140,
		"desc": "持续产生商队金币税收！点击可开启【金币贸易行】买卖各类物资与蓝图。",
	},
	"academy": {
		"id": "academy",
		"name": "研究院",
		"category": "town",
		"sprite": "res://assets/sprites/bld_academy.png",
		"cost": {"wood": 26, "stone": 22, "gold": 20},
		"max_hp": 165,
		"desc": "开启小镇【科技研发树】！研发生产与防御科技并解锁高级建筑；多建或升级研究院可加速研发(+35%/级)。",
	},
	"expedition_guild": {
		"id": "expedition_guild",
		"name": "探险营地",
		"category": "town",
		"sprite": "res://assets/sprites/bld_expedition.png",
		"cost": {"wood": 26, "stone": 20, "gold": 15},
		"max_hp": 145,
		"desc": "点击派遣探险小队深入未知遗迹，带回稀有蓝图、金币、精铁与新村民！",
	},
	"notice_board": {
		"id": "notice_board",
		"name": "镇民告示牌",
		"category": "town",
		"sprite": "res://assets/sprites/bld_notice_board.png",
		"cost": {"wood": 14, "stone": 6},
		"max_hp": 120,
		"desc": "张贴轮换的【镇民委托】！交付四季作物或精制物资可赚取金币、大幅提升镇民好感度与全镇幸福度。",
	},

	# --- 防御 (Defense) ---
	"wall": {
		"id": "wall",
		"name": "石墙",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_wall.png",
		"cost": {"wood": 1, "stone": 3},
		"max_hp": 320,
		"desc": "低成本坚固城防屏障，相邻自动连接成连续城墙！按住左键拖拽可批量预览并一键建造整排城墙。",
	},
	"watchtower": {
		"id": "watchtower",
		"name": "箭塔",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_watchtower.png",
		"cost": {"wood": 20, "stone": 18, "gold": 12},
		"max_hp": 160,
		"radius": 280.0,
		"damage": 18,
		"fire_interval": 0.85,
		"is_turret": true,
		"desc": "高速单体连射！克制高速掠夺者与霜狼，可在检视面板切换集火优先级。",
	},
	"ballista": {
		"id": "ballista",
		"name": "迫击炮塔",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_ballista.png",
		"cost": {"wood": 24, "stone": 28, "iron": 4, "gold": 26},
		"max_hp": 220,
		"radius": 365.0,
		"damage": 46,
		"splash_radius": 86.0,
		"fire_interval": 2.25,
		"is_turret": true,
		"requires_tech": "tech_siege_artillery",
		"desc": "【科技解锁：重型火炮学】超远射程重型范围轰击！无视护甲，毁灭重甲魔像与密集兽群！",
	},
	"frost_tower": {
		"id": "frost_tower",
		"name": "冰霜塔",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_frost_tower.png",
		"cost": {"wood": 18, "stone": 22, "iron": 2, "gold": 22},
		"max_hp": 170,
		"radius": 265.0,
		"damage": 10,
		"splash_radius": 78.0,
		"fire_interval": 1.35,
		"is_turret": true,
		"desc": "发射范围寒霜射线，令敌人减速 50% 持续 3.2 秒！完美配合迫击炮塔集火。",
	},
	"radiant_tower": {
		"id": "radiant_tower",
		"name": "圣光哨塔",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_radiant_tower.png",
		"cost": {"wood": 22, "stone": 30, "iron": 6, "tools": 2, "gold": 40},
		"max_hp": 240,
		"radius": 330.0,
		"damage": 34,
		"fire_interval": 1.05,
		"is_turret": true,
		"requires_tech": "tech_radiant_beacon",
		"desc": "【科技解锁：圣光棱镜】同时向至多 2 名敌军发射穿透圣光束，无视护甲并对重甲/攻城兵造成额外 35% 伤害！",
	},
	"repair_pylon": {
		"id": "repair_pylon",
		"name": "修理站",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_repair_pylon.png",
		"cost": {"wood": 20, "stone": 20, "iron": 3, "gold": 24},
		"max_hp": 185,
		"radius": 240.0,
		"desc": "战术支援塔：战时自动发射翡翠光束，免费持续修复周围石墙与防御塔！",
	},
	"barracks": {
		"id": "barracks",
		"name": "边境兵营",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_barracks.png",
		"cost": {"wood": 26, "stone": 24, "iron": 4, "gold": 28},
		"max_hp": 240,
		"radius": 320.0,
		"desc": "每级常驻 1 名【边境卫兵】巡逻迎敌，优先拦截攻城爆破兵！配备武器后战力飙升。",
	},
	"beacon": {
		"id": "beacon",
		"name": "拓荒界碑",
		"category": "defense",
		"sprite": "res://assets/sprites/bld_beacon.png",
		"cost": {"wood": 24, "stone": 22, "gold": 20, "blueprint": 1},
		"max_hp": 170,
		"radius": 320.0,
		"desc": "向无尽荒野扩张领地！驱散迷雾解锁新区块的金矿、晶石遗迹与铁矿脉。",
	},
}

const SEASONS: Array[Dictionary] = [
	{
		"id": "spring",
		"name": "春季",
		"subtitle": "万物复苏",
		"tint": Color(1.02, 1.03, 0.96, 1.0),
		"ground_mod": Color(0.94, 1.08, 0.90, 1.0),
		"crop_mult": 1.2,
		"fire_risk": 0.25,
		"food_drain": 1.0,
		"thirst_drain": 1.0,
		"weather": "petals",
		"weather_tag": "落樱微风",
		"tip": "春季麦田增产 +20%，抓紧建风车磨坊、面包房与基础箭塔防线！",
	},
	{
		"id": "summer",
		"name": "夏季",
		"subtitle": "炽热晴风",
		"tint": Color(1.08, 1.01, 0.86, 1.0),
		"ground_mod": Color(1.08, 1.05, 0.78, 1.0),
		"crop_mult": 1.05,
		"fire_risk": 1.25,
		"food_drain": 1.05,
		"thirst_drain": 1.48,
		"weather": "sunmotes",
		"weather_tag": "暖风流萤",
		"tip": "夏季酷热易旱！饮水消耗大增，警惕炎魔猎犬纵火与旱灾！",
	},
	{
		"id": "autumn",
		"name": "秋季",
		"subtitle": "金秋落叶",
		"tint": Color(1.08, 0.94, 0.80, 1.0),
		"ground_mod": Color(1.18, 0.90, 0.66, 1.0),
		"crop_mult": 1.35,
		"fire_risk": 0.45,
		"food_drain": 1.1,
		"thirst_drain": 1.0,
		"weather": "leaves",
		"weather_tag": "枫叶飘零",
		"tip": "秋季丰收 +35%！储备面包与精良武器，部署冰霜塔与迫击炮迎战严冬。",
	},
	{
		"id": "winter",
		"name": "冬季",
		"subtitle": "暴雪寒夜",
		"tint": Color(0.84, 0.92, 1.12, 1.0),
		"ground_mod": Color(0.88, 0.97, 1.16, 1.0),
		"crop_mult": 0.28,
		"fire_risk": 0.15,
		"food_drain": 1.50,
		"thirst_drain": 0.9,
		"weather": "snow",
		"weather_tag": "飞雪严寒",
		"tip": "冬季麦田冻产 -72%！靠面包房囤粮与篝火保暖，警惕霜狼与攻城兵！",
	},
]

const MARKET_TRADES: Array[Dictionary] = [
	{
		"id": "sell_wood_gold",
		"title": "出售原木换金币",
		"give": {"wood": 30},
		"get": {"gold": 22},
		"desc": "向商队出售富余原木，快速补充城防与升级金币。",
	},
	{
		"id": "sell_stone_gold",
		"title": "出售石料换金币",
		"give": {"stone": 26},
		"get": {"gold": 24},
		"desc": "商队高价收购精切石料，换取金币。",
	},
	{
		"id": "buy_food_water",
		"title": "金币急购粮水",
		"give": {"gold": 18},
		"get": {"food": 20, "water": 18},
		"desc": "旱灾/严冬救命补给！用金币购入小麦与清泉。",
	},
	{
		"id": "buy_ore_iron",
		"title": "金币购铁矿与精铁",
		"give": {"gold": 28},
		"get": {"ore": 16, "iron": 4},
		"desc": "从行商处购入优质铁矿与锻造精铁锭。",
	},
	{
		"id": "buy_tools",
		"title": "金币购精良武器",
		"give": {"gold": 32},
		"get": {"tools": 4, "ration": 8},
		"desc": "直接采购铁匠铺级精良武器与军用干粮！",
	},
	{
		"id": "buy_clothes_ale",
		"title": "金币购衣物与美酒",
		"give": {"gold": 26},
		"get": {"clothes": 6, "ale": 6},
		"desc": "向行商采买御寒冬衣与陈酿麦酒，迅速安抚镇民提升幸福度！",
	},
	{
		"id": "buy_blueprint",
		"title": "重金购古代蓝图",
		"give": {"gold": 55, "iron": 3},
		"get": {"blueprint": 1},
		"desc": "从远方学者手中购得稀有古代建筑蓝图。",
	},
]

const EXPEDITIONS: Array[Dictionary] = [
	{
		"id": "emerald_woods",
		"name": "翠微密林",
		"desc": "探索无尽林海深处，搜寻遗落蓝图、金币与铁矿脉。",
		"duration": 22.0,
		"cost_food": 14,
		"cost_water": 10,
		"risk": "低风险",
		"rewards": {"wood": 42, "food": 24, "gold": 28, "blueprint": 1},
		"villager_chance": 0.45,
	},
	{
		"id": "crystal_cavern",
		"name": "晶脉洞窟",
		"desc": "深入地下荧光晶石洞窟，开采铁矿、金矿与古代工坊蓝图。",
		"duration": 30.0,
		"cost_food": 20,
		"cost_water": 16,
		"risk": "中风险",
		"rewards": {"stone": 50, "ore": 26, "iron": 4, "gold": 42, "blueprint": 2},
		"villager_chance": 0.45,
	},
	{
		"id": "misty_valley",
		"name": "迷雾深谷",
		"desc": "穿越雾气弥漫的古老河谷，营救流落旅人并获取大量补给。",
		"duration": 36.0,
		"cost_food": 24,
		"cost_water": 18,
		"risk": "中风险",
		"rewards": {"wood": 38, "ration": 16, "water": 28, "gold": 36, "blueprint": 2},
		"villager_chance": 0.85,
	},
	{
		"id": "starlight_ruins",
		"name": "星辉地宫",
		"desc": "挑战深层地底古代遗迹，带回海量稀世蓝图、金币与精良武器！",
		"duration": 44.0,
		"cost_food": 32,
		"cost_water": 24,
		"risk": "高风险",
		"rewards": {"ore": 36, "iron": 8, "tools": 6, "gold": 75, "blueprint": 4},
		"villager_chance": 0.65,
	},
]

const MILESTONES: Array[Dictionary] = [
	{
		"id": "m_survival_base",
		"title": "绝境立足",
		"desc": "建造 1 座温暖民居、1 座麦田与 1 座清泉水井",
		"reward_text": "+25 木材, +20 金币, +8 面包",
		"reward": {"wood": 25, "gold": 20, "ration": 8},
	},
	{
		"id": "m_food_chain",
		"title": "磨坊飘香",
		"desc": "打通粮食链：建造【风车磨坊】与【面包房】",
		"reward_text": "+12 面粉, +25 金币, +1 新村民",
		"reward": {"flour": 12, "gold": 25, "new_villager": 1},
	},
	{
		"id": "m_happy_town",
		"title": "安居乐业",
		"desc": "满足镇民生活需求：建造【裁缝铺】、【边境酒馆】或【圣钟教堂】任意 2 座",
		"reward_text": "+8 御寒衣物, +8 麦酒, +30 金币",
		"reward": {"clothes": 8, "ale": 8, "gold": 30},
	},
	{
		"id": "m_academy",
		"title": "格物致知",
		"desc": "建造【研究院】并在科技树中完成至少 1 项科技研发",
		"reward_text": "+30 金币, +18 石料, +1 蓝图",
		"reward": {"gold": 30, "stone": 18, "blueprint": 1},
	},
	{
		"id": "m_defense_line",
		"title": "战术防线",
		"desc": "建造 1 座箭塔、1 座冰霜塔或修理站，以及至少 2 段石墙",
		"reward_text": "+24 石料, +30 金币, +1 蓝图",
		"reward": {"stone": 24, "gold": 30, "blueprint": 1},
	},
	{
		"id": "m_iron_age",
		"title": "钢铁军工",
		"desc": "打通冶炼链：建造【炼铁炉】与【铁匠铺】锻造精良武器",
		"reward_text": "+8 精铁, +6 武器, +35 金币",
		"reward": {"iron": 8, "tools": 6, "gold": 35},
	},
	{
		"id": "m_expand",
		"title": "无界拓荒",
		"desc": "建造【拓荒界碑】扩张无尽领地并建造【边境兵营】",
		"reward_text": "+2 稀有蓝图, +50 金币, +1 新村民",
		"reward": {"blueprint": 2, "gold": 50, "new_villager": 1},
	},
	{
		"id": "m_frontier_city",
		"title": "边境雄城",
		"desc": "建造【迫击炮塔】与【自动工坊】并击退至少 4 波兽潮",
		"reward_text": "+80 金币, +40 全基础资源, +3 蓝图",
		"reward": {"gold": 80, "wood": 40, "stone": 40, "food": 40, "water": 40, "blueprint": 3},
	},
]

const TECH_BRANCHES: Array[Dictionary] = [
	{
		"id": "economy",
		"name": "生产与民生科技",
		"subtitle": "农水效率 · 精密冶炼 · 自动工坊",
		"color": Color(0.55, 0.96, 0.68),
	},
	{
		"id": "defense",
		"name": "防御与军事科技",
		"subtitle": "坚壁清野 · 寒霜破甲 · 终极圣光塔",
		"color": Color(0.60, 0.88, 1.0),
	},
]

const TECHNOLOGIES: Dictionary = {
	# --- 生产与民生分支 (Economy & Production) ---
	"tech_irrigation": {
		"id": "tech_irrigation",
		"name": "节水灌溉",
		"branch": "economy",
		"tier": 1,
		"icon": "res://assets/sprites/bld_well.png",
		"prereqs": [],
		"cost": {"wood": 18, "stone": 14, "gold": 20},
		"duration": 18.0,
		"short_effect": "麦田/水井产率 +25%，水井免疫干旱减产",
		"desc": "铺设地下陶管与蓄水渠道：麦田产量 +25%，清泉水井产水 +25%，且炎夏干旱期间水井不再减产。",
	},
	"tech_efficiency": {
		"id": "tech_efficiency",
		"name": "精耕细作",
		"branch": "economy",
		"tier": 1,
		"icon": "res://assets/sprites/bld_farm.png",
		"prereqs": [],
		"cost": {"wood": 20, "food": 16, "gold": 22},
		"duration": 20.0,
		"short_effect": "采集与加工速度 +25%，村民移速 +12%",
		"desc": "标准化农具与工坊流水工序：全镇采集与建筑加工速度 +25%，村民日常移动速度 +12%。",
	},
	"tech_metallurgy": {
		"id": "tech_metallurgy",
		"name": "精密锻造",
		"branch": "economy",
		"tier": 2,
		"icon": "res://assets/sprites/bld_blacksmith.png",
		"prereqs": ["tech_efficiency"],
		"cost": {"stone": 24, "ore": 16, "iron": 4, "gold": 32},
		"duration": 26.0,
		"short_effect": "炼铁炉/铁匠铺产出 +35%，精铁工具加成翻倍",
		"desc": "改良鼓风高炉与淬火工艺：炼铁炉与铁匠铺产出 +35%，库存精铁与武器带来的全镇采集速度加成翻倍。",
	},
	"tech_automation": {
		"id": "tech_automation",
		"name": "齿轮自动化",
		"branch": "economy",
		"tier": 3,
		"icon": "res://assets/sprites/bld_workshop.png",
		"prereqs": ["tech_metallurgy", "tech_irrigation"],
		"cost": {"wood": 30, "stone": 26, "iron": 6, "gold": 45, "blueprint": 1},
		"duration": 32.0,
		"unlocks_building": "workshop",
		"short_effect": "解锁【自动工坊】，仓库容量 +40%，税收 +20%",
		"desc": "解锁高级建筑【自动工坊】（派出自动推车巡回搬运）；同时令所有储物仓库容量 +40%，税收与商队金币 +20%。",
	},
	"tech_frontier_prosperity": {
		"id": "tech_frontier_prosperity",
		"name": "边疆繁荣典章",
		"branch": "economy",
		"tier": 4,
		"icon": "res://assets/sprites/icon_gold.png",
		"prereqs": ["tech_automation"],
		"cost": {"iron": 8, "tools": 6, "ration": 16, "gold": 75, "blueprint": 1},
		"duration": 40.0,
		"short_effect": "全镇产速与金币再 +20%，民居人口上限 +1",
		"desc": "建立完善的边疆行会法典：全镇所有建筑生产速度与税收金币再 +20%，每座温暖民居额外提供 +1 人口上限。",
	},

	# --- 防御与军事分支 (Defense & Military) ---
	"tech_masonry": {
		"id": "tech_masonry",
		"name": "城墙加固",
		"branch": "defense",
		"tier": 1,
		"icon": "res://assets/sprites/bld_wall.png",
		"prereqs": [],
		"cost": {"stone": 22, "wood": 16, "gold": 20},
		"duration": 18.0,
		"short_effect": "全建筑耐久 +30%，修理站 +35% 并缓慢自修",
		"desc": "采用灰浆榫卯与包铁石砖：石墙与全镇建筑最大耐久 +30%，修理站治疗量 +35%，受损建筑脱火后自动缓慢修复。",
	},
	"tech_piercing_arrows": {
		"id": "tech_piercing_arrows",
		"name": "穿甲箭矢",
		"branch": "defense",
		"tier": 1,
		"icon": "res://assets/sprites/bld_watchtower.png",
		"prereqs": [],
		"cost": {"wood": 18, "ore": 14, "gold": 24},
		"duration": 20.0,
		"short_effect": "全防御塔伤害 +25%，箭矢无视 50% 护甲",
		"desc": "锻造三棱钢簇破甲箭：所有防御塔伤害提升 +25%，箭塔箭矢无视重甲敌人 50% 的物理护甲减免。",
	},
	"tech_frost_spread": {
		"id": "tech_frost_spread",
		"name": "寒霜蔓延",
		"branch": "defense",
		"tier": 2,
		"icon": "res://assets/sprites/bld_frost_tower.png",
		"prereqs": ["tech_piercing_arrows"],
		"cost": {"stone": 22, "iron": 4, "water": 20, "gold": 34},
		"duration": 26.0,
		"short_effect": "冰霜范围 +35%、减速 5 秒，受冻敌易伤 +20%",
		"desc": "强化冰晶共鸣阵列：冰霜塔溅射范围 +35%，减速时间延长至 5.0 秒，且处于减速状态的敌人受到 +20% 额外伤害。",
	},
	"tech_siege_artillery": {
		"id": "tech_siege_artillery",
		"name": "重型火炮学",
		"branch": "defense",
		"tier": 3,
		"icon": "res://assets/sprites/bld_ballista.png",
		"prereqs": ["tech_masonry", "tech_piercing_arrows"],
		"cost": {"stone": 28, "iron": 6, "tools": 2, "gold": 42},
		"duration": 30.0,
		"unlocks_building": "ballista",
		"short_effect": "解锁【迫击炮塔】，塔射程 +18%，箭塔双矢齐射",
		"desc": "解锁高级建筑【迫击炮塔】（重型破甲范围轰击）；所有防御塔射程 +18%，且箭塔每次开火额外齐射 1 支箭矢！",
	},
	"tech_radiant_beacon": {
		"id": "tech_radiant_beacon",
		"name": "圣光棱镜",
		"branch": "defense",
		"tier": 4,
		"icon": "res://assets/sprites/bld_radiant_tower.png",
		"prereqs": ["tech_frost_spread", "tech_siege_artillery"],
		"cost": {"stone": 32, "iron": 8, "tools": 6, "gold": 70, "blueprint": 1},
		"duration": 38.0,
		"unlocks_building": "radiant_tower",
		"short_effect": "解锁【圣光哨塔】(双目标穿透光束)，卫兵战力 +30%",
		"desc": "解锁终极防御建筑【圣光哨塔】（同时向至多 2 名敌军发射破甲穿透圣光束）；同时令所有边境卫兵生命与攻击力 +30%。",
	},
}

const VILLAGER_NAMES: Array[String] = [
	"阿木", "小禾", "石头", "晴儿", "铁柱", "翠花",
	"明朗", "琥珀", "青松", "溪月", "山风", "星语",
	"云舒", "林深", "暖阳", "麦穗", "寒锋", "凌霜",
]

const ENEMY_DEFS: Dictionary = {
	"boar": {
		"id": "boar",
		"name": "棘鬃野猪",
		"short": "野猪",
		"role": "轻装前锋",
		"hp": 52.0,
		"speed": 56.0,
		"damage": 10.0,
		"armor": 0.0,
		"attack_range": 36.0,
		"attack_cooldown": 1.15,
		"prefers_villagers": false,
		"is_ranged_siege": false,
		"ignite_chance": 0.0,
		"gold": 6,
		"bonus_res": "food",
		"bonus_amt": 8,
		"sprite": "res://assets/sprites/wildlife_boar.png",
		"walk_sheet": "res://assets/sprites/wildlife_boar_walk_5x5.png",
		"sheet_cols": 5,
		"sheet_rows": 5,
		"walk_start": 2,
		"walk_end": 19,
		"walk_fps": 11.0,
		"cell_h": 360.0,
		"opaque_h": 220.0,
		"target_h": 36.0,
	},
	"frostwolf": {
		"id": "frostwolf",
		"name": "霜牙猎狼",
		"short": "霜狼",
		"role": "高速突袭",
		"hp": 46.0,
		"speed": 78.0,
		"damage": 11.0,
		"armor": 0.0,
		"attack_range": 34.0,
		"attack_cooldown": 1.0,
		"prefers_villagers": true,
		"is_ranged_siege": false,
		"ignite_chance": 0.0,
		"gold": 8,
		"bonus_res": "food",
		"bonus_amt": 10,
		"sprite": "res://assets/sprites/wildlife_frostwolf.png",
		"walk_sheet": "res://assets/sprites/wildlife_frostwolf_walk_5x5.png",
		"sheet_cols": 5,
		"sheet_rows": 5,
		"walk_start": 2,
		"walk_end": 19,
		"walk_fps": 12.0,
		"cell_h": 374.0,
		"opaque_h": 166.0,
		"target_h": 34.0,
	},
	"ember_hound": {
		"id": "ember_hound",
		"name": "炽焰猎犬",
		"short": "焰犬",
		"role": "纵火突击",
		"hp": 68.0,
		"speed": 66.0,
		"damage": 13.0,
		"armor": 0.0,
		"attack_range": 36.0,
		"attack_cooldown": 1.1,
		"prefers_villagers": false,
		"is_ranged_siege": false,
		"ignite_chance": 0.28,
		"gold": 11,
		"bonus_res": "iron",
		"bonus_amt": 1,
		"sprite": "res://assets/sprites/wildlife_emberhound.png",
		"walk_sheet": "res://assets/sprites/wildlife_emberhound_walk_6x5.png",
		"sheet_cols": 6,
		"sheet_rows": 5,
		"walk_start": 2,
		"walk_end": 21,
		"walk_fps": 12.0,
		"cell_h": 232.0,
		"opaque_h": 109.0,
		"target_h": 38.0,
	},
	"beetle": {
		"id": "beetle",
		"name": "晶甲重虫",
		"short": "重甲",
		"role": "重甲盾卫",
		"hp": 125.0,
		"speed": 38.0,
		"damage": 18.0,
		"armor": 0.38,
		"attack_range": 38.0,
		"attack_cooldown": 1.35,
		"prefers_villagers": false,
		"is_ranged_siege": false,
		"ignite_chance": 0.0,
		"gold": 14,
		"bonus_res": "ore",
		"bonus_amt": 10,
		"sprite": "res://assets/sprites/wildlife_beetle.png",
		"walk_sheet": "res://assets/sprites/wildlife_beetle_walk_5x5.png",
		"sheet_cols": 5,
		"sheet_rows": 5,
		"walk_start": 2,
		"walk_end": 18,
		"walk_fps": 9.0,
		"cell_h": 301.0,
		"opaque_h": 223.0,
		"target_h": 46.0,
	},
	"siege_bomber": {
		"id": "siege_bomber",
		"name": "爆破攻城手",
		"short": "爆破",
		"role": "远程攻城",
		"hp": 78.0,
		"speed": 46.0,
		"damage": 21.0,
		"armor": 0.0,
		"attack_range": 185.0,
		"attack_cooldown": 2.6,
		"prefers_villagers": false,
		"is_ranged_siege": true,
		"ignite_chance": 0.16,
		"gold": 16,
		"bonus_res": "ore",
		"bonus_amt": 8,
		"sprite": "res://assets/sprites/enemy_siege.png",
		"walk_sheet": "res://assets/sprites/enemy_siege_walk_6x5.png",
		"sheet_cols": 6,
		"sheet_rows": 5,
		"walk_start": 2,
		"walk_end": 21,
		"walk_fps": 11.0,
		"cell_h": 261.0,
		"opaque_h": 248.0,
		"target_h": 44.0,
	},
}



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


# --- Pastoral Feature 1: Seasonal Specialty Crops ---

const SEASONAL_CROP_ORDER: Array[String] = [
	"golden_wheat",
	"dewberry",
	"sun_melon",
	"amber_pumpkin",
	"frostleaf_yam",
	"frost_radish",
]

const SEASONAL_CROPS: Dictionary = {
	"golden_wheat": {
		"id": "golden_wheat",
		"name": "金穗麦",
		"seasons": [0, 1],
		"season_label": "春·夏",
		"icon": "res://assets/sprites/icon_crop_wheat.png",
		"color": Color(0.98, 0.84, 0.28, 1.0),
		"food_mult": 1.18,
		"crop_yield": 3,
		"sell_gold": 5,
		"bonus_res": "",
		"bonus_amt": 0,
		"desc": "春夏季高产主粮，稳定供应小麦与面粉链，亦可作为镇民礼物或委托物资。",
	},
	"dewberry": {
		"id": "dewberry",
		"name": "甜露莓",
		"seasons": [0],
		"season_label": "春季",
		"icon": "res://assets/sprites/icon_crop_dewberry.png",
		"color": Color(0.90, 0.36, 0.68, 1.0),
		"food_mult": 0.85,
		"crop_yield": 3,
		"sell_gold": 7,
		"bonus_res": "fruit",
		"bonus_amt": 2,
		"desc": "春季清甜浆果，收获时额外产出【2鲜果】供酿酒，极受喜爱甜食的镇民欢迎！",
	},
	"sun_melon": {
		"id": "sun_melon",
		"name": "烈阳瓜",
		"seasons": [1],
		"season_label": "夏季",
		"icon": "res://assets/sprites/icon_crop_sunmelon.png",
		"color": Color(1.0, 0.68, 0.18, 1.0),
		"food_mult": 0.92,
		"crop_yield": 3,
		"sell_gold": 8,
		"bonus_res": "water",
		"bonus_amt": 3,
		"desc": "盛夏多汁甘瓜，收获时附带【3水源】消暑解渴，商队收购价高！",
	},
	"amber_pumpkin": {
		"id": "amber_pumpkin",
		"name": "琥珀南瓜",
		"seasons": [2],
		"season_label": "秋季",
		"icon": "res://assets/sprites/icon_crop_pumpkin.png",
		"color": Color(0.96, 0.52, 0.14, 1.0),
		"food_mult": 1.22,
		"crop_yield": 3,
		"sell_gold": 9,
		"bonus_res": "gold",
		"bonus_amt": 3,
		"desc": "金秋丰收硕果，饱腹高产且收获附带【3金币】，秋日委托热门佳品！",
	},
	"frostleaf_yam": {
		"id": "frostleaf_yam",
		"name": "霜叶薯",
		"seasons": [2],
		"season_label": "秋季",
		"icon": "res://assets/sprites/icon_crop_yam.png",
		"color": Color(0.70, 0.44, 0.80, 1.0),
		"food_mult": 1.08,
		"crop_yield": 4,
		"sell_gold": 7,
		"bonus_res": "",
		"bonus_amt": 0,
		"desc": "晚秋耐寒块茎，单次收获份量丰沛（4份），最适合批量送礼与备荒。",
	},
	"frost_radish": {
		"id": "frost_radish",
		"name": "寒霜萝卜",
		"seasons": [3],
		"season_label": "冬季",
		"icon": "res://assets/sprites/icon_crop_radish.png",
		"color": Color(0.62, 0.88, 1.0, 1.0),
		"food_mult": 1.0,
		"crop_yield": 3,
		"sell_gold": 9,
		"bonus_res": "",
		"bonus_amt": 0,
		"desc": "严冬抗冻根茎良种！无视冬季冻产惩罚，暴雪中仍能稳健产出粮食与萝卜！",
	},
}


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
	return get_resource_name(item_id)


func get_item_icon(item_id: String) -> Texture2D:
	if _icon_cache.has(item_id):
		return _icon_cache[item_id]
	if SEASONAL_CROPS.has(item_id):
		var tex: Texture2D = load(str(SEASONAL_CROPS[item_id]["icon"]))
		_icon_cache[item_id] = tex
		return tex
	return get_resource_icon(item_id)


# --- Pastoral Feature 2: Villager Traits, Bonds, Gifting & Commissions ---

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

const NOBLE_RANKS: Array[Dictionary] = [
	{
		"index": 0,
		"title": "开拓村长",
		"badge_color": Color(0.76, 0.86, 0.72),
		"req_prestige": 0,
		"req_pop": 0,
		"req_morale": 0,
		"radius_bonus": 0.0,
		"pop_cap_bonus": 0,
		"storage_bonus": 0,
		"prod_mult": 0.0,
		"tax_mult": 0.0,
		"reward_gold": 0,
		"reward_blueprint": 0,
		"desc": "边境拓荒聚落的初始领主，带领第一批镇民在荒野立稳脚跟。",
	},
	{
		"index": 1,
		"title": "边境骑士",
		"badge_color": Color(0.58, 0.90, 1.0),
		"req_prestige": 120,
		"req_pop": 6,
		"req_morale": 65,
		"radius_bonus": 72.0,
		"pop_cap_bonus": 2,
		"storage_bonus": 60,
		"prod_mult": 0.08,
		"tax_mult": 0.12,
		"reward_gold": 80,
		"reward_blueprint": 1,
		"desc": "受封边境骑士！拓宽领地疆界，吸纳更多流民并提升全镇产率与税收。",
	},
	{
		"index": 2,
		"title": "领地男爵",
		"badge_color": Color(0.54, 0.98, 0.68),
		"req_prestige": 280,
		"req_pop": 9,
		"req_morale": 70,
		"radius_bonus": 150.0,
		"pop_cap_bonus": 4,
		"storage_bonus": 140,
		"prod_mult": 0.16,
		"tax_mult": 0.24,
		"reward_gold": 150,
		"reward_blueprint": 1,
		"desc": "正式册封为领地男爵！城邦声名远播，大幅扩张领地半径并强化商税。",
	},
	{
		"index": 3,
		"title": "繁星子爵",
		"badge_color": Color(0.84, 0.68, 1.0),
		"req_prestige": 520,
		"req_pop": 13,
		"req_morale": 75,
		"radius_bonus": 235.0,
		"pop_cap_bonus": 6,
		"storage_bonus": 240,
		"prod_mult": 0.25,
		"tax_mult": 0.36,
		"reward_gold": 240,
		"reward_blueprint": 2,
		"desc": "边境商路皆闻繁星子爵之名！工坊产出与国库税收显著跃升。",
	},
	{
		"index": 4,
		"title": "边境伯爵",
		"badge_color": Color(1.0, 0.72, 0.36),
		"req_prestige": 840,
		"req_pop": 17,
		"req_morale": 80,
		"radius_bonus": 330.0,
		"pop_cap_bonus": 9,
		"storage_bonus": 360,
		"prod_mult": 0.35,
		"tax_mult": 0.50,
		"reward_gold": 360,
		"reward_blueprint": 2,
		"desc": "执掌一方疆土的边境伯爵！广袤领地可容纳宏伟城防与工业集群。",
	},
	{
		"index": 5,
		"title": "黄金公爵",
		"badge_color": Color(1.0, 0.92, 0.42),
		"req_prestige": 1250,
		"req_pop": 22,
		"req_morale": 85,
		"radius_bonus": 440.0,
		"pop_cap_bonus": 12,
		"storage_bonus": 520,
		"prod_mult": 0.48,
		"tax_mult": 0.68,
		"reward_gold": 550,
		"reward_blueprint": 3,
		"desc": "至高无上的边境黄金公爵！万邦商队云集，领地繁荣达到巅峰！",
	},
]


func get_noble_rank_def(rank_idx: int) -> Dictionary:
	return NOBLE_RANKS[clampi(rank_idx, 0, NOBLE_RANKS.size() - 1)]


# --- Dynamic Market & Wandering Caravan Orders System ---

const SEASON_MARKET_HINTS: Array[String] = [
	"春季行情：木材、小麦需求回暖，鲜果与御寒衣物价格偏低，适合逢低囤货。",
	"夏季行情：炽热易旱！水源与麦酒紧俏高价，原木与小麦供给充足。",
	"秋季行情：丰收季小麦、面粉、鲜果低价丰沛！冬衣与精铁开始走高。",
	"冬季行情：暴雪严寒！御寒衣物、面包、木材大幅涨价，正是高价出货良机！",
]

const DYNAMIC_MARKET_ITEMS: Array[Dictionary] = [
	{
		"id": "wood",
		"unit_qty": 15,
		"base_buy": 16,
		"base_sell": 11,
		"season_bias": [1.05, 0.92, 0.95, 1.25],
	},
	{
		"id": "stone",
		"unit_qty": 12,
		"base_buy": 18,
		"base_sell": 12,
		"season_bias": [1.05, 1.00, 1.08, 0.94],
	},
	{
		"id": "food",
		"unit_qty": 12,
		"base_buy": 16,
		"base_sell": 10,
		"season_bias": [0.95, 1.02, 0.80, 1.32],
	},
	{
		"id": "water",
		"unit_qty": 12,
		"base_buy": 15,
		"base_sell": 9,
		"season_bias": [0.92, 1.38, 0.96, 0.88],
	},
	{
		"id": "flour",
		"unit_qty": 8,
		"base_buy": 20,
		"base_sell": 14,
		"season_bias": [1.00, 1.04, 0.86, 1.26],
	},
	{
		"id": "ration",
		"unit_qty": 6,
		"base_buy": 26,
		"base_sell": 18,
		"season_bias": [0.98, 1.05, 0.90, 1.34],
	},
	{
		"id": "wool",
		"unit_qty": 8,
		"base_buy": 20,
		"base_sell": 14,
		"season_bias": [0.88, 0.84, 1.14, 1.28],
	},
	{
		"id": "clothes",
		"unit_qty": 4,
		"base_buy": 32,
		"base_sell": 23,
		"season_bias": [0.86, 0.82, 1.16, 1.42],
	},
	{
		"id": "fruit",
		"unit_qty": 8,
		"base_buy": 18,
		"base_sell": 12,
		"season_bias": [1.05, 1.14, 0.80, 1.20],
	},
	{
		"id": "ale",
		"unit_qty": 5,
		"base_buy": 28,
		"base_sell": 20,
		"season_bias": [0.98, 1.24, 0.94, 1.15],
	},
	{
		"id": "ore",
		"unit_qty": 10,
		"base_buy": 22,
		"base_sell": 15,
		"season_bias": [1.00, 1.06, 1.10, 0.96],
	},
	{
		"id": "iron",
		"unit_qty": 3,
		"base_buy": 34,
		"base_sell": 24,
		"season_bias": [1.02, 1.05, 1.12, 1.06],
	},
	{
		"id": "tools",
		"unit_qty": 2,
		"base_buy": 38,
		"base_sell": 27,
		"season_bias": [1.04, 1.02, 1.08, 1.16],
	},
	{
		"id": "blueprint",
		"unit_qty": 1,
		"base_buy": 68,
		"base_sell": 0,
		"season_bias": [1.00, 1.00, 1.00, 1.00],
	},
]


func get_dynamic_market_item(item_id: String) -> Dictionary:
	for it in DYNAMIC_MARKET_ITEMS:
		if str(it["id"]) == item_id:
			return it
	return {}


const CARAVAN_ORDER_TEMPLATES: Array[Dictionary] = [
	{
		"id": "ord_timber_stone",
		"title": "边城修缮大单",
		"seasons": [0, 1, 2, 3],
		"min_rank": 0,
		"req": {"wood": 30, "stone": 24},
		"reward_gold": 125,
		"reward_prestige": 24,
		"desc": "邻郡要塞急需大批量原木与石料加固城墙，商队愿高价现结。",
	},
	{
		"id": "ord_spring_grain",
		"title": "春耕粮草补给",
		"seasons": [0, 1],
		"min_rank": 0,
		"req": {"food": 24, "water": 20},
		"reward_gold": 115,
		"reward_prestige": 22,
		"desc": "行商车队即将穿越荒原，高价采购新鲜小麦与饮用清泉。",
	},
	{
		"id": "ord_summer_cool",
		"title": "盛夏解暑商运",
		"seasons": [1],
		"min_rank": 0,
		"req": {"water": 28, "ale": 5},
		"reward_gold": 165,
		"reward_prestige": 30,
		"desc": "酷暑难耐，商队急购清泉与冰爽麦酒运往南方商港！",
	},
	{
		"id": "ord_bakery_batch",
		"title": "旅团干粮急单",
		"seasons": [0, 1, 2, 3],
		"min_rank": 0,
		"req": {"ration": 10, "flour": 8},
		"reward_gold": 175,
		"reward_prestige": 30,
		"desc": "远行商团点名收购精制面包与优质面粉作为长途口粮。",
	},
	{
		"id": "ord_winter_warmth",
		"title": "寒潮御寒急需",
		"seasons": [2, 3],
		"min_rank": 0,
		"req": {"ration": 12, "clothes": 6},
		"reward_gold": 255,
		"reward_prestige": 38,
		"desc": "北方暴雪封路，商队悬赏重金收购精制面包与御寒冬衣！",
	},
	{
		"id": "ord_autumn_feast",
		"title": "金秋酒宴订单",
		"seasons": [2],
		"min_rank": 0,
		"req": {"ale": 8, "fruit": 12},
		"reward_gold": 195,
		"reward_prestige": 32,
		"desc": "秋收庆典在即，周边领主托商队大量采买鲜果与醇香麦酒。",
	},
	{
		"id": "ord_iron_guild",
		"title": "矿业行会采购",
		"seasons": [0, 1, 2, 3],
		"min_rank": 0,
		"req": {"ore": 18, "iron": 4},
		"reward_gold": 185,
		"reward_prestige": 32,
		"desc": "王都锻造行会高价收购边境铁矿与精炼铁锭。",
	},
	{
		"id": "ord_wool_textile",
		"title": "织造商团订单",
		"seasons": [0, 2, 3],
		"min_rank": 0,
		"req": {"wool": 12, "clothes": 5},
		"reward_gold": 210,
		"reward_prestige": 34,
		"desc": "纺织商队慕名而来，收购高品质羊毛与成品御寒衣物。",
	},
	{
		"id": "ord_frontier_arms",
		"title": "商路护卫军备",
		"seasons": [0, 1, 2, 3],
		"min_rank": 1,
		"req": {"iron": 6, "tools": 4},
		"reward_gold": 280,
		"reward_prestige": 44,
		"desc": "大型商队雇佣护卫队，重金采购精铁锭与铁匠铺精良武器！",
	},
	{
		"id": "ord_royal_banquet",
		"title": "王室盛典贡品",
		"seasons": [0, 1, 2, 3],
		"min_rank": 2,
		"req": {"ration": 14, "ale": 8, "clothes": 6},
		"reward_gold": 360,
		"reward_prestige": 55,
		"desc": "王都特使随商队亲临采购盛典物资，交付可获巨额金币与显赫声望！",
	},
]


