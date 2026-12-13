# 主要流程和数据流

> 基于提交：`745cce3`（2026-12-13）。读者：要改功能、找某个产物是谁生成的人。读完能回答：一次运行经过哪几个阶段，每个阶段读什么、调用什么、写什么。

这份文档按时间顺序讲一局游戏从哪里开始、每帧做什么、什么时候存档。改生产数值、改敌袭节奏、改村民行为、查存档字段时读它；只想查方法签名去看 [03-modules.md](03-modules.md)。

## 总览

```mermaid
flowchart TD
    A["title_screen.gd _ready"] --> B{"GameData.check_has_save()"}
    B -->|有存档| C["pending_load_save = true"]
    B -->|无存档| D["继续按钮 disabled"]
    C --> E["change_scene_to_file main.tscn"]
    D --> E
    E --> F["game_controller.gd _ready"]
    F --> G{"_hydrate_from_save 或 _start_fresh_settlement"}
    G --> H["_process 每帧"]
    H --> I["_tick_time_and_seasons"]
    H --> J["_tick_buildings"]
    H --> K["_tick_events"]
    H --> L["_tick_caravan / _tick_expedition"]
    H --> M["_refresh_hud 每 0.2 秒"]
    K --> N["_trigger_raid_warning"]
    N --> O["_launch_pending_wave"]
    O --> P["_spawn_queued_enemy"]
```

整局游戏只有一个循环：`game_controller.gd` 的 `_process` 每帧调一串 `_tick_*`，`villager.gd`、`wildlife.gd`、`hero.gd`、`guard.gd` 各自在自己的 `_process` 里跑 AI，`world_renderer.gd` 只负责把状态画出来。控制器是唯一改 `resources`、`buildings`、`occupancy` 的地方，实体脚本通过 `controller` 引用向它要数据、让它扣资源。

| 阶段 | 入口 | 输入 | 输出 |
| --- | --- | --- | --- |
| 标题画面 | `title_screen.gd:18` `_ready` | `GameData.DIFFICULTIES`、`GameData.check_has_save()` | `GameData.selected_difficulty`、`GameData.pending_load_save` |
| 开局 | `game_controller.gd:315` `_ready` | 上一步的两个字段、`GameData.cached_save_data` | 场景树、初始建筑与村民 |
| 世界生成 | `game_controller.gd:422` `_generate_chunk` | `world_seed`、四个 `FastNoiseLite` | `chunks`、`resource_nodes`、`occupancy` |
| 模拟 | `game_controller.gd:1656` `_process` | `delta`、`time_scale` | `resources`、`morale`、`buildings` 的 `prod_timer` |
| 敌袭 | `game_controller.gd:3414` `_trigger_raid_warning` | `wave_number`、`season_index`、难度 | `active_spawn_queue`、`enemies` |
| 存档 | `game_controller.gd:4866` `_build_save_dict` | 上面所有状态 | `user://pillowfort_storage.json` |

## 从标题画面进入主场景

为什么要有这一步：难度和读档意图必须在主场景创建前定下来，因为 `_start_fresh_settlement` 会按 `GameData.selected_difficulty` 乘初始资源，随后生成的建筑和村民又依赖地形种子。把这两个值放在自动加载的 `GameData` 上，切场景时不会丢。

输入是 `GameData.DIFFICULTIES` 三档配置和存档键 `frontier_town_save_v2`。

1. 标题画面建界面主题，把主卡片、丝带、提示胶囊分别套上 `title`、`ribbon`、`pill` 样式（`title_screen.gd:24-29`）。
2. 动态建难度选择器，三个按钮分别写 `DIFFICULTIES` 里的 `name`，点击时只改 `GameData.selected_difficulty`（`title_screen.gd:60-105`）。
3. 异步查存档：`await GameData.check_has_save()` 把结果缓存进 `GameData.cached_save_data`，有存档就把「继续存档」按钮点亮（`title_screen.gd:117-128`，`game_data.gd:1273-1278`）。
4. 新游戏把 `pending_load_save` 置 `false`，继续游戏置 `true`，两者都切到 `res://scenes/main.tscn`（`title_screen.gd:131-140`）。
5. 主场景 `_ready` 先建 HUD，再按 `pending_load_save` 决定走 `_hydrate_from_save` 还是 `_start_fresh_settlement`（`game_controller.gd:315-327`）。

输出是一个可玩的场景。出错时没有兜底：`check_has_save` 遇到损坏 JSON 只 `push_warning`，然后当成没有存档（`storage.gd:237-242`）。新游戏不清旧存档，15 秒后的第一次自动存档会覆盖它。

## 程序化世界生成

地形不存进存档，只存 `world_seed`，每次读档用同一个种子重算。这样存档小，代价是改噪声参数会改变旧存档的地图。

输入是 `world_seed`、`CHUNK_SIZE`（12）和 `TILE_SIZE`（48）。

1. `_init_noise` 用种子派生六个噪声：高程、湿度、河道、魔法、森林密度、矿脉，频率分别 0.026、0.024、0.042、0.032、0.105、0.155，种子依次 +0、+1337、+4242、+9001、+5511、+7733（`game_controller.gd:377-413`）。
2. 同一处用 `hash(Vector2i(world_seed, 314159))` 随机出主河方向：角度在 0.45~1.25 或 -1.25~-0.45 之间；垂直偏移 5.8~6.6（河更竖时）或 6.4~7.6，正负随机；再存两段相位和 `_river_m0` 基准（`game_controller.gd:415-426`）。
3. `_is_river_cell` 把格子投到河道方向 `u` 和垂直方向 `v`，主河每隔 42 格一条，河心叠三段蜿蜒（4·sin + 2.1·sin + 2.4·噪声），半宽 1.12~1.78 格；起点广场附近把河心推离中心 5.9 格，保证开局不被河切断。外圈另有间隔 54 格的支流（`game_controller.gd:439-473`）。
4. `_is_pond_cell` 把地图切成 24 格见方的宏块，按哈希 48% 的宏块放一个椭圆池塘，半径 2.1~3.3 格，高程高于 0.16 的山顶不放（`game_controller.gd:476-501`）。
5. `_compute_terrain_type` 先算广场边缘 `3.55 + 0.32*湿度噪声`，再判河与池塘返回 1；魔法噪声 >0.34 且离中心 >10.5 返回 4；高程 >0.24、湿度 <-0.14 且离中心 >12.5 返回 5；高程 >0.20 且离中心 >7.2 返回 2；其余是 0（`game_controller.gd:504-522`）。
6. `_generate_chunk` 逐格定地形，再调 `_pick_clustered_resource` 按森林和矿脉噪声成片放资源：密林 48% 出木材、林缘出浆果、矿脉噪声高的地方成片出石/铁/金，越远数量越多（最多 ×1.65）（`game_controller.gd:689-719`、`535-675`）。
7. 开局额外调 `_spawn_starter_clusters`：在河的对面放 5 棵橡树加 2 丛浆果，在侧翼放 2 石 2 铁 1 金，保证第一分钟有活干（`game_controller.gd:4286-4320`）。
8. 每帧最多生成 2 个 chunk，超出的进 `_pending_chunks`；相机每 0.18 秒检查周围半径 2 的 chunk（`game_controller.gd:722-744`、`1956-1961`）。
9. 资源节点的显示对象按相机可见区块挂载和卸载，`_sync_visible_resource_chunks` 保留外扩 1 格的滞后边距，避免来回抖动（`game_controller.gd:1398-1444`）。

输出是 `chunks`（每块 `PackedInt32Array`）、`resource_nodes`（字典）、`chunk_resource_ids`（块到节点 id 的索引）。资源被采完后从两个字典里删掉，`occupancy` 同时清空（`game_controller.gd:4044-4053`）。

## 村民的需求和任务选择

村民是主要的生产力，也是唯一会死的人口。设计上把「维持生命」和「选活」分开：`_tick_needs` 只改数值，`_tick_ai` 只改状态。

输入是 `GameData.SEASONS`、难度 `drain_mult`、当前资源库存，以及 `job_building_id` 指向的工作建筑。

1. 每帧按季节和难度扣饥饿 `1.25*food_drain*drain_mult`、口渴 `1.45*thirst_drain*drain_mult`；干旱再乘 1.45（`villager.gd:351-363`）。
2. 饥饿低于 38 自动吃 1 个面包（+72）或 2 个小麦（+46），口渴低于 38 自动喝 2 水源，衣物低于 42 自动穿 1 件衣物（`villager.gd:376-398`）。
3. 饥饿或口渴归零后每秒掉 3.4 / 4.2 点生命，同时持续扣士气（`villager.gd:400-412`）。
4. 冬季没有篝火、酒馆或民居保暖时，每 0.4 秒重查一次覆盖，无暖可取的村民每秒掉 0.45 或 1.8 点生命（有衣物更少），并按概率生病（`villager.gd:414-428`）。
5. 有敌人或警报时，不管当前在干什么都切断去 `_start_fleeing`；`find_nearest_shelter` 会避开围墙、箭塔和兵营，优先民居、篝火、仓库，并挑离威胁更远的一座（`villager.gd:507-511`，`game_controller.gd:4187-4226`）。
6. 安全后按固定优先级选下一件事：罢工（士气<30 且 45% 概率）→ 去医馆 → 灭火 → 修建筑 → 休息（体力<24）→ 采集 → 巡逻（`villager.gd:729-799`）。
7. 工作分配不在村民里做：控制器每次建筑增减把 `_jobs_dirty` 置真，`_sync_villager_jobs` 按 `VillagerAppearance.JOB_ASSIGN_PRIORITY` 排工作位，一个工作位只给一名村民，剩下的人当拓荒民（`game_controller.gd:773-829`）。

输出是 `state`（13 个枚举值之一）、`carry_type`/`carry_amount`，以及 `job_type` 和外观。采集一次拿 4 单位，走到最近卸货点后 `add_resource`；羁绊等级每级给 6% 移速和 5% 采集暴击，暴击多带 2 单位（`villager.gd:662-710`，`188-204`）。职业只改外观和名字前缀，不改任何工作数值（`villager.gd:159-185`）。

## 建筑生产与资源结算

所有建筑共用一个循环，靠 `GameData.BUILDINGS` 的字段分流。这样加一座新生产建筑只改数据表，不用动 `_tick_buildings`。

输入是 `buildings` 里的 `prod_timer`、`level`、`crop_id`，以及士气、爵位、科技带来的倍率。

1. `_tick_buildings` 先算全局倍率：士气工作倍率、爵位 `prod_mult`、`tech_efficiency` +0.25、`tech_frontier_prosperity` +0.20（`game_controller.gd:2287-2302`）。
2. 着火的建筑跳过生产，每 1.1 秒扣 6.5 耐久，12% 概率向 72 像素内的邻居蔓延（`game_controller.gd:2317-2327`，`2980-2986`）。
3. 四类塔按 `fire_interval` 累加 `prod_timer`，到点用 `find_priority_enemy` 选目标，再发箭、投石、冰霜或圣光束（`game_controller.gd:2352-2375`）。
4. 修理站每 0.75 秒修 `1+lv` 座建筑；兵营每 16 秒补 1 名卫兵；酒馆每 8.5 秒优先耗 2 麦酒；教堂每 8 秒庇佑 `6*lv` 人（`game_controller.gd:2378-2465`）。
5. 生产建筑把 `dt` 乘上全部倍率加进 `prod_timer`，到 `produce_interval` 时检查原料、结算产量、写 `status_note`（`game_controller.gd:2487-2617`）。
6. 麦田另外按季节、作物、灌溉、近水、近风车、科技逐项乘产量，并把季节作物记进 `specialty_crops`（`game_controller.gd:2545-2572`）。

输出是 `resources` 里对应键的增量、`specialty_crops`、以及 `status_note` 这段给检视面板看的文字。产量受资源上限约束，`gold` 和 `blueprint` 例外（`game_controller.gd:1602-1609`）。

## 敌袭波次

波次表按「前 4 波手写、之后公式化」分开。前 4 波要让新玩家看懂每种敌人，后面的波次只在数量、血量、伤害上随时间和人数放大。

输入是 `wave_number`、`season_index`、`day_in_season`、难度 `raid_mult`、村民数量。

1. 没事时 `next_wave_timer` 倒计时，归零就进 `_trigger_raid_warning`；有敌或预警中不计时（`game_controller.gd:3145-3155`）。
2. `_build_wave_plan` 生成标题、`hp_scale`、`dmg_scale` 和逐只的 `units`；第 5 波起总数 `3.6 + wave*0.82 + 村民数*0.15` 乘 `raid_mult`，夹在 5~14 只（`game_controller.gd:3266-3405`）。
3. 预警阶段选出生角度和距离：至少是最大领地半径外 90 像素，侧翼再加 1.35 弧度；7.5 秒后 `_launch_pending_wave`（`game_controller.gd:3414-3451`）。
4. `_launch_pending_wave` 把每只敌人的延迟、血量倍率、伤害倍率装进 `active_spawn_queue`，延迟为 0 的立刻生成（`game_controller.gd:3454-3501`）。
5. 敌人全清后累加 `raids_repelled`，把下一次倒计时设为 `clampf(58/diff - wave*1.1, 34, 66)`，再触发篝火庆典（`game_controller.gd:3531-3544`）。

输出是 `enemies` 数组和 `raid_warning_timer`。夜里（`day_progress>0.72`）有 30%×难度 的概率提前逼近，条件是已经打过第 1 波、活过 3 天、场上无敌人（`game_controller.gd:2214-2224`）。

## 商队、探险与爵位

这三件事共用「领地声望」这条线：商队订单给 `earned_prestige`，声望加人口、建筑、幸福度、防守四项合起来决定能否晋升爵位。晋升后再解锁更大的领地和更高的资源上限，形成扩张循环。

1. `_tick_caravan` 每帧扣 `caravan_timer`，到点来访或离开；停留 75 秒，间隔 55 秒（`game_controller.gd:4504-4531`）。
2. `_generate_caravan_orders` 按季节和爵位过滤模板，张数为 3（爵位≥1 或来过 2 次）或 2（`game_controller.gd:4464-4501`）。
3. 探险营地点开 `_build_expedition_modal`，派最多 2 名村民，成功率按风险 0.92/0.82/0.70 加英雄加成（`game_controller.gd:4616-4663`）。
4. 探险结束按 `loot_mult` 发奖，失败乘 0.65，还可能带回 1 名新村民（`game_controller.gd:4684-4722`）。
5. `get_prestige_breakdown` 汇总村民、建筑、幸福、防守、订单五项，`can_promote_rank` 逐条比对下一级的声望、人口和士气门槛（`game_controller.gd:4253-4289`）。

输出是 `caravan_orders`、`active_expedition`、`noble_rank_index`。晋升会立刻改领地半径并调 `_recalc_caps`，所以资源上限和可建范围在同一帧变大（`game_controller.gd:4292-4318`）。

## 一个例子走一遍

挑一次普通的采集搬运：`阿木`在草甸上找木材。以下是按代码构造的中间状态，没有运行。

第 1 步，`_pick_next_task` 调 `find_best_resource_node_id`。优先节点有 1,960,000 的平方距离折扣，所以被点过「★优先」的树会排到最前（`game_controller.gd:3912-3930`）。

```json
{
  "id": 41,
  "type": "wood",
  "cell": "Vector2i(7, -3)",
  "world_pos": "Vector2(360, -168)",
  "amount": 28,
  "max_amount": 28,
  "priority": true,
  "node": "Sprite2D#4412"
}
```

第 2 步，村民走到 32 像素内，`work_timer` 累到 `1.55 / 采集倍率` 秒后调 `harvest_resource_node(41, 4)`。木材按原样返回，节点数量从 28 变 24（`villager.gd:603-638`，`game_controller.gd:3720-3753`）。

```json
{"type": "wood", "amount": 4}
```

第 3 步，村民背上 4 木材走向 `get_nearest_dropoff_pos`，到达 28 像素内调 `add_resource("wood", 4, position)`，资源从 52 变 56；如果上限是 250，超过就截断（`villager.gd:590-601`，`game_controller.gd:1602-1609`）。

第 4 步，自动存档把整个局面写成一个 JSON。下面是 `_build_save_dict` 的片段，省略了 30 多个键，只留和这次采集有关的（`game_controller.gd:4866-4941`）。

```json
{
  "schemaVersion": 7,
  "world_seed": 483921,
  "difficulty": 1,
  "resources": {"wood": 56, "stone": 36, "food": 34, "water": 30, "gold": 42},
  "buildings": [{"type": "campfire", "level": 1, "cx": 0, "cy": 0, "hp": 125.0, "target_mode": 0}],
  "villagers_data": [{"name": "阿木", "trait_id": "industrious", "affinity": 0, "gifts_today": 0}],
  "total_days_survived": 1
}
```

## 中间产物

| 产物 | 生成者 | 谁读 | 什么时候生成 |
| --- | --- | --- | --- |
| `user://pillowfort_storage.json`（运行时生成） | `PillowfortStorage._write_local_store` | `get_value`、`check_has_save` | 每次 `set_value`、自动存档到点、窗口关闭 |
| 存档键 `frontier_town_save_v2` | `_build_save_dict` | `_hydrate_from_save` | 每 15 秒、里程碑、晋升、研发、锻造、委托交付 |
| `chunks` / `resource_nodes` | `_generate_chunk` | `get_terrain_at`、`find_best_resource_node_id` | 相机移动时，每块只生成一次 |
| `buildings` / `occupancy` | `_spawn_building` | 生产、寻路、寻敌、存档 | 放置、升级、读档、拆除 |
| `active_spawn_queue` | `_launch_pending_wave` | `_tick_events` | 每次敌袭预警结束时 |
| 内存里的贴图缓存 | `_get_cached_tex`、`_build_resource_atlas` | 建筑和资源的 `Sprite2D` | 第一次用到这张图时 |

`user://` 在 Windows 上落在 `%APPDATA%\Godot\app_userdata\像素边境小镇\`，文件名固定为那个 JSON 文件（`storage.gd:15`）。Web 导出时改为走 `pillowfortGodotBridge` 的 `storageCall`，本地文件不再写入（`storage.gd:269-295`）。

## 断点续跑和重跑

游戏没有「重跑某个阶段」的入口，只有重新开始和继续存档两种。继续存档靠 `GameData.cached_save_data` 判断，读完就清空 `pending_load_save`（`game_controller.gd:323-325`）。想从头来，在标题画面点「开始新游戏」，旧存档会在 15 秒后被覆盖；想彻底清掉，删掉存档文件或调 `PillowfortStorage.clear()`（`storage.gd:120-131`）。

没存的东西：`day_progress`、`next_wave_timer`、天气粒子、正在跑的探险、英雄坐标、村民坐标、地图上采过的资源。读档后这些都回到初始值，所以读档会额外拿到一次「当天开头」的状态（`game_controller.gd:5327-5470`）。

## 不同入口的差异

只有两个场景入口。`res://scenes/title_screen.tscn` 是工程设置里的主场景，走完难度选择和存档检查再切主场景（`project.godot:7`）。直接运行 `res://scenes/main.tscn` 会跳过标题画面，`GameData.pending_load_save` 保持 `false`，一定开新局；调试图省一步时可以用，代价是难度固定在默认的第 1 档。

## 待核实

- 第 2 波在夏季改成焰犬、第 5 波起的编队权重是按代码读出来的，未在实机跑完整 10 波核对。

## 相关文档

- [文档首页](README.md)
- [整体结构、数据和配置](01-architecture.md)
- [模块和接口手册](03-modules.md)
