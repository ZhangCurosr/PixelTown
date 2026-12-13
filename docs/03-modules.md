# 模块和接口手册

> 基于提交：`745cce3`（2026-12-13）。读者：准备写代码、要查方法签名的人（和 AI）。读完能回答：每个核心模块的构造方式、方法、参数默认值、返回值和行为要点。

这份文档是查表用的：每个脚本一节，先一句职责，再给构造方式和对外方法表，最后写这个模块和直觉不符的地方。要理解它们怎么串起来，先读 [02-pipeline.md](02-pipeline.md)。

## game_data.gd（自动加载单例，纯数据表）

职责：放全部静态玩法表，并把几个查表动作包成函数。没有一局游戏的状态，`selected_difficulty` 和 `cached_save_data` 是例外。

```gdscript
# project.godot：GameData="*res://scripts/game_data.gd"
extends Node
```

| 方法 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `get_difficulty_cfg()` | 无 | `Dictionary` | 按 `selected_difficulty` 夹到 0~2 后取 `DIFFICULTIES` |
| `get_upgrade_cost(btype, current_level)` | `current_level` 是当前等级 | `Dictionary` | 满 3 级返回 `{}`；1→2 乘 1.35 再补金 16 铁 2，2→3 乘 2.1 再补金 36 铁 4 蓝图 1 |
| `get_resource_name(res_id)` / `get_resource_short(res_id)` | 资源键 | `String` | 16 种资源的中文名与单字简称，未知键原样返回 |
| `get_resource_icon(res_id)` | 资源键 | `Texture2D` 或 `null` | 第一次读盘后进 `_icon_cache` |
| `get_item_name` / `get_item_icon` | 物品键 | `String` / `Texture2D` | 先查 `SEASONAL_CROPS`，再退回资源表 |
| `get_techs_by_branch(branch_id)` | `"economy"` 或 `"defense"` | `Array[Dictionary]` | 按 `tier` 升序排好 |
| `can_start_research` 的邻居 | 见 `game_controller.gd` | — | 前置判断在控制器，不在数据表 |
| `get_hero_xp_needed(level)` | 等级 | `int` | `60+(lv-1)*45+(lv-1)^2*15`，满级返回 0 |
| `get_garrison_xp_needed(level)` | 等级 | `int` | `50+(lv-1)*40+(lv-1)^2*12` |
| `get_hero_weapon_def(tier)` / `get_hero_armor_def(tier)` / `get_guard_gear_def(tier)` | 档位 | `Dictionary` | 越界自动夹到 0~3 |
| `get_noble_rank_def(idx)` | 爵位下标 | `Dictionary` | 6 阶，越界夹取 |
| `get_trait_by_id(tid)` | 性格 id | `Dictionary` | 找不到时返回第一个性格，不报错 |
| `get_gift_reaction(tid, item_id)` | 性格 id、物品 | `Dictionary` | 最爱 +38、喜欢 +22、其他 +10，带一句台词和颜色 |
| `get_dynamic_market_item(item_id)` | 物品键 | `Dictionary` | 14 种行情物品，找不到返回 `{}` |
| `check_has_save()` | 无 | `bool`（协程） | `await PillowfortStorage.get_value`，结果存进 `cached_save_data` |
| `create_ui_theme()` | 无 | `Theme` | 只转调 `UITheme.build_theme()` |

表里没有的东西也值得知道：`TILE_SIZE=48`、`CHUNK_SIZE=12`、`SAVE_KEY`、`BEST_KEY`、`SEASONAL_CROPS` 6 种、`VILLAGER_TRAITS` 6 种、`CARAVAN_ORDER_TEMPLATES` 10 条、`DYNAMIC_MARKET_ITEMS` 14 条、`NOBLE_RANKS` 6 阶、`TECHNOLOGIES` 10 项、`ENEMY_DEFS` 5 种。

数据表清单：

| 常量 | 条数 | 读它的地方 |
| --- | --- | --- |
| `DIFFICULTIES` | 3 | `get_difficulty_cfg`、`_start_fresh_settlement`、`_build_wave_plan` |
| `TAX_RATES` | 3 | `_tick_taxes`、`_refresh_hud` |
| `CATEGORIES` | 4 | `_refresh_build_bar` 的建造分类 |
| `SEASONS` | 4 | `_tick_time_and_seasons`、`world_renderer`、`villager._tick_needs` |
| `MILESTONES` | 8 | `_check_milestones`、`_update_milestone_ui` |
| `EXPEDITIONS` | 4 | `_build_expedition_modal`、`_launch_expedition` |
| `TECH_BRANCHES` | 2 | `TechTreeModal.build` |
| `SEASONAL_CROP_ORDER` | 6 | 委托池、作物仓、`_generate_one_commission` |
| `BOND_TITLES` / `GIFT_ITEM_IDS` | 6 / 11 | 生日面板与送礼 |
| `HERO_WEAPONS` / `HERO_ARMORS` / `GUARD_GEAR_TIERS` | 各 4 | 锻造与属性刷新 |
| `HERO_ABILITIES` | 2 | 旋风斩与战吼的冷却和倍率 |
| `MARKET_TRADES` | 7 | 固定兑换，与动态行情并存 |
| `SEASON_MARKET_HINTS` | 4 | 商队集市顶部的季节提示 |

和直觉不符的地方：`BEST_KEY` 声明之后没人用。`get_upgrade_cost` 给石墙单开一套价（1→2 石 6 木 2 金 4，2→3 石 10 铁 1 金 8），其余建筑都按 `cost` 乘倍数。`get_trait_by_id` 传错 id 会静默返回第一个性格，调错看不出来。

## game_controller.gd（对局控制器）

职责：持有全部可写状态，每帧驱动模拟，建 HUD，收输入，负责存档与读档。它是主场景根节点 `Main` 的脚本（`game/scenes/main.tscn:7`），6998 行。

```gdscript
# scenes/main.tscn 根节点挂这个脚本
extends Node2D
```

关键状态字段（完整清单见 [01-architecture.md](01-architecture.md)）：

| 字段 | 类型和初值 | 说明 |
| --- | --- | --- |
| `resources` | `Dictionary`，16 个键 | 木 52、石 36、矿 12、粮 36、水 32、金 40、蓝图 1、衣物 4、酒 2 |
| `resource_cap` | `int`，250 | `_recalc_caps` 按爵位和仓库重算 |
| `morale` | `float`，80.0 | 幸福度，也是 `_refresh_hud` 里那个「幸 %d%%」 |
| `time_scale` | `float`，1.0 | 0 暂停、1/2/3 倍速，乘进所有实体的 `dt` |
| `season_index` | `int`，0 | 0 春、1 夏、2 秋、3 冬 |
| `day_progress` | `float`，0.0 | 0~1，超过 0.72 判为夜里 |
| `wave_number` | `int`，0 | 已触发的波数 |
| `next_wave_timer` | `float`，64.0 | 下一波倒计时 |
| `buildings` / `resource_nodes` / `occupancy` / `chunks` | `Dictionary` | 见结构文档 |
| `enemies` / `guards` / `villagers` / `pushcarts` | `Array[Node2D]` | 场上实体，死亡时被 `erase` |
| `hero_level` / `garrison_level` / `hero_weapon_tier` 等 | `int`，1 或 0 | 英雄等级、经验、武器与护甲档位、驻军等级 |

对外方法按用途分组：

| 分组 | 方法 | 参数和默认值 | 返回 | 要点 |
| --- | --- | --- | --- | --- |
| 建造 | `can_place_building(btype, cell)` | — | `bool` | 依次判科技解锁、领地、河道、占用、资源 |
| 建造 | `_spawn_building(btype, cell, free_placement=false, init_level=1, batch_mode=false)` | `free_placement` 跳过扣费 | `int` | 返回 id，失败 -1；读档时用它重建 |
| 经济 | `add_resource(rtype, amount, world_pos=Vector2.ZERO)` | `amount<=0` 直接返回 | `void` | 金和蓝图不封顶，其余封到 `resource_cap` |
| 经济 | `has_enough_resources(cost)` / `_consume_resources(cost)` | — | `bool` | 后者先查再扣 |
| 查询 | `find_nearest_enemy(from_pos, max_range)` | — | `Node2D` 或 `null` | 遍历 `enemies` |
| 查询 | `find_priority_enemy(from_pos, max_range, target_mode=0)` | 0 最近、1 重甲、2 攻城 | `Node2D` 或 `null` | 打分：血量×2.5、攻城加 500 |
| 查询 | `find_nearest_guard(from_pos, max_range)` | — | `Node2D` 或 `null` | 先算英雄，再算卫兵；敌人靠它打到英雄 |
| 查询 | `find_nearest_shelter(from_pos, threat_pos=Vector2.ZERO)` | — | `Dictionary` | 跳过防御建筑和起火建筑，偏爱离威胁远的 |
| 采集 | `harvest_resource_node(rid, amount)` | — | `Dictionary` | 返回 `{type, amount}`；采空后删节点 |
| 战斗 | `damage_building(bid, dmg)` | — | `void` | 血量归零删建筑、扣士气 6 |
| 战斗 | `cast_hero_whirlwind()` / `cast_hero_warcry()` | — | `bool` | CD 14 / 22 秒，战吼持续 10 秒 |
| 科技 | `can_start_research(tech_id)` | — | `Dictionary` | `ok` 加 `short_reason` |
| 科技 | `start_research(tech_id)` / `cancel_research()` | — | `bool` / `void` | 取消退 50% 资源 |
| 爵位 | `get_prestige_breakdown()` / `can_promote_rank()` / `promote_noble_rank()` | — | `Dictionary` / `Dictionary` / `bool` | 声望五项相加 |
| 存读档 | `_build_save_dict()` / `_hydrate_from_save(data)` | — | `Dictionary` / `void` | 40 个顶层键 |
| 存档 | `_save_checkpoint()` | — | `void` | 立刻 `set_value`，不 await |
| 界面 | `show_alert(msg, col=Color(1.0,0.92,0.65), duration=4.0)` | — | `void` | 顶部横幅，自动隐藏 |

其余常用方法：

| 方法 | 参数和默认值 | 返回 | 要点 |
| --- | --- | --- | --- |
| `_start_fresh_settlement()` | 无 | `void` | 重置资源、领地圆、初始建筑和 4 名村民，只在开新局时调 |
| `_recalc_caps()` | 无 | `void` | 按爵位 `storage_bonus` 和仓库等级重算 `resource_cap` |
| `get_pop_cap()` | 无 | `int` | 基础 4，加爵位、民居等级和 `tech_frontier_prosperity` |
| `_compute_terrain_type(cell)` | 格子 | `int` | 用四个噪声算 0~5 的地形编号 |
| `get_terrain_at(cell)` | 格子 | `int` | 已生成读 `chunks`，未生成现场算 |
| `adjust_morale(delta_val)` | 增量 | `void` | 夹在 0~100，负数是扣士气 |
| `set_farm_crop(bid, crop_id, manual_pick=true)` | — | `void` | 手动改种会把 `auto_crop` 关掉 |
| `toggle_farm_auto_crop(bid)` | — | `void` | 打开时立刻换成当季默认作物 |
| `get_item_count(item_id)` | — | `int` | 先查 `specialty_crops`，再查 `resources` |
| `consume_item(item_id, amount)` | — | `bool` | 不够返回 false，够了两边都扣 |
| `give_gift_to_villager(v, item_id)` | — | `Dictionary` | 每日 2 份，返回 `tier`、`points`、`label`、`quote` |
| `complete_commission(comm_id)` | 委托 id | `bool` | 扣物资、给金币与好感、补一条新委托 |
| `complete_caravan_order(order_id)` | 订单 id | `bool` | 交付后加 `earned_prestige`，全单清空再 +15 |
| `market_buy_item(item_id)` / `market_sell_item(item_id)` | — | `bool` | 按 `get_market_quote` 的买卖价，每次推移倍率 ±0.05 |
| `get_market_quote(item_id)` | — | `Dictionary` | 返回 `unit_qty`、`buy_price`、`sell_price`、`mult`、`trend` |
| `_launch_expedition(exp_def)` / `_complete_expedition()` | 探险定义 | `void` | 派最多 2 名村民，失败战利品 ×0.65 |
| `_check_milestones()` | 无 | `void` | 按建筑数和 `raids_repelled` 判 8 个里程碑 |
| `_tick_events(dt)` / `_tick_projectiles(dt)` / `_tick_weather(dt)` | 帧时间 | `void` | 出兵队列、弹道、天气粒子 |
| `_commit_wall_batch(cells)` | 格子数组 | `void` | 批量建墙，最多 40 格 |
| `_refresh_wall_connections_around(cell)` | 格子 | `void` | 刷自身和四个正邻格的 `update_wall` |
| `_toggle_tech_tree_modal(focus_tech_id="")` / `_toggle_noble_rank_modal()` | — | `void` | 打开前先关其他弹窗 |
| `_refresh_build_bar()` / `_update_milestone_ui()` | 无 | `void` | 建造栏和里程碑文字按状态重建 |
| `_trigger_campfire_celebration(msg)` / `_trigger_game_over()` | 文案 | `void` | 前者给 12 秒生产加成，后者把 `time_scale` 置 0 |
| `_is_river_cell(cell)` / `_is_pond_cell(cell)` | 格子 | `bool` | 主河按 42 格一条排布，池塘按 24 格宏块哈希选点 |
| `_pick_clustered_resource(cell, btype, dist_center, rng)` | 格子、地形、距离、随机源 | `Dictionary` | 按森林与矿脉噪声成片选资源，返回 `{type, amount}` 或 `{}` |
| `_spawn_starter_clusters()` | 无 | `void` | 在河对岸放橡树与浆果，侧翼放石铁金，保证开局有资源 |
| `_sync_villager_jobs()` | 无 | `void` | 按 `JOB_ASSIGN_PRIORITY` 把村民分到工作建筑，`_jobs_dirty` 置真时跑 |
| `find_best_resource_node_id(from_pos, pref_type="")` | 起点、偏好资源 | `int` | 优先节点有平方距离折扣；`pref_type` 只找指定资源 |

性能索引与缓存字段（改寻路、渲染或存档前先看这些）：

| 字段 | 初值 | 说明 |
| --- | --- | --- |
| `next_entity_id` | 1 | 建筑和资源共用的自增 id |
| `buildings_by_type` | `{}` | 类型到 id 数组，`get_buildings_of_type` 只读它 |
| `chunk_resource_ids` | `{}` | 区块到资源 id 数组，卸货和卸载显示时用 |
| `_active_res_chunks` | `{}` | 当前挂了显示对象的区块 |
| `_unlocked_res_ids` / `_unlocked_res_dirty` | `[]` / true | 领地里可采的节点缓存，扩地后置脏 |
| `_last_vis_chunk_rect` | `Rect2i(999999, ...)` | 上次可见区块范围，没变就不重挂 |
| `_res_tex_cache` / `_bld_tex_cache` | `{}` | 资源与建筑贴图的路径缓存 |
| `_res_atlas_regions` / `_res_atlas_tex` | `{}` / null | 六种资源拼成一张图集，减少 draw call |
| `_pending_chunks` | `[]` | 等生成的地形块队列 |
| `_irrigation_dirty` / `_jobs_dirty` | true / true | 灌溉和职业分配的脏标记 |
| `_DEFENSE_BUILDING_SET` / `_PRIORITY_SHELTER_SET` | 7 键 / 9 键 | 躲藏时不选的防御建筑，和优先选的民生建筑 |

存档字典的 40 个顶层键（`_build_save_dict` 写出，`_hydrate_from_save` 读回）：

| 键 | 类型 | 说明 |
| --- | --- | --- |
| `schemaVersion` / `world_seed` | int / int | 存档版本（只写不读）与地图种子 |
| `difficulty` / `morale` | int / float | 难度档位与幸福度 |
| `resources` / `specialty_crops` | Dictionary | 16 种资源与 6 种季节作物库存 |
| `tax_rate_index` / `wave_number` | int | 税率档位与已触发波数 |
| `year` / `season_index` | int | 年份与季节 |
| `day_in_season` / `total_days_survived` | int | 当季第几天与总天数 |
| `villager_count` / `villagers_data` | int / Array | 人口数与村民明细（名字、性格、好感、今日送礼） |
| `active_commissions` / `next_commission_id` | Array / int | 当前委托与下一个编号 |
| `noble_rank_index` / `earned_prestige` | int | 爵位与订单声望 |
| `caravan_active` / `caravan_timer` | bool / float | 商队是否在场与倒计时 |
| `caravan_visit_count` / `next_caravan_order_id` | int | 来访次数与订单编号 |
| `caravan_orders` | Array | 本轮订单 |
| `market_price_mults` / `market_price_trends` | Dictionary | 行情倍率与涨跌方向 |
| `market_supply_shift` | Dictionary | 买卖造成的供给偏移 |
| `raids_repelled` / `villagers_lost` | int | 击退波数与阵亡人数 |
| `expeditions_completed` / `completed_milestones` | int / Dictionary | 完成探险数与里程碑 |
| `researched_techs` / `active_research` | Dictionary | 已完成科技与当前研发 |
| `hero_level` / `hero_xp` | int | 英雄等级与经验 |
| `hero_weapon_tier` / `hero_armor_tier` | int | 武器与护甲档位 |
| `garrison_level` / `garrison_xp` | int | 驻军等级与经验 |
| `guard_gear_tier` / `buildings` | int / Array | 卫兵军备档位与全部建筑 |
| `has_warmth_coverage(wpos)` / `has_house_nearby(wpos)` | 世界坐标 | `bool` | 冬季保暖与休息加成，村民每 0.4 秒查一次 |
| `get_nearest_dropoff_pos(from_pos)` / `get_home_rest_pos(from_pos)` | 世界坐标 | `Vector2` | 卸货点和休息点，依次找仓库、篝火、民居 |
| `pick_random_production_building()` | 无 | `Dictionary` | 推车挑目标，只认有 `produce_type` 的建筑 |
| `is_building_irrigated(wpos)` / `get_farm_irrigation_summary()` | 世界坐标 / 无 | `bool` / `Dictionary` | 洒水器覆盖判定与农田统计 |
| `_count_buildings(btype)` | 建筑类型 | `int` | 查 `buildings_by_type`，弹窗也直接用 |

输入判断集中在 `_unhandled_input`：Esc 逐层关窗、B 建造抽屉、R 爵位、M 集市、T 科技、G 英雄、V 镇民名录、Q/E 技能、Space 暂停、1/2/3 倍速、H 回城。滚轮缩放夹在 0.50~1.65。

和直觉不符的地方有四处。第一，`morale` 就是界面上的「幸福度」，没有单独的 happiness 变量。第二，`_ready` 里先 `_build_hud()` 再决定读档还是开新局，所以 HUD 早于 `buildings` 存在，任何 HUD 逻辑都不能假设建筑已生成（`game_controller.gd:321-327`）。第三，`_exit_tree` 只退订自动存档，不强制存一次（`game_controller.gd:343-345`）；真正的退出兜底在 `storage.gd` 的 `_notification`。第四，很多「私有」方法被别的类调用：`_format_cost_short`、`_format_cost_full`、`_spawn_floating_text`、`_count_buildings` 都被弹窗或渲染层直接用，改名要全仓库搜。

## villager.gd（村民）

职责：一个村民的全部行为，包括需求衰减、自动进食、逃跑躲藏、采集搬运、修缮灭火、疗伤休息和庆典；还负责把工作建筑换成一整套职业外观。13 个状态写在 `enum State`。

```gdscript
# scenes/entities/villager.tscn 根节点挂这个脚本
extends Node2D
func setup(p_controller: Node, p_name: String, start_pos: Vector2, p_trait_id: String = "", p_affinity: int = 0) -> void
```

| 方法 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `setup` | 特质为空时按名字哈希选 | `void` | 把五项需求随机到 74~100，`hp = max_hp` |
| `get_bond_level()` | — | `int` | `affinity` 除以 100 后取整，0~5 级 |
| `get_bond_speed_mult()` | — | `float` | `1 + 等级*0.06` |
| `get_bond_crit_chance()` | — | `float` | `等级*0.05`，暴击多带 2 单位 |
| `add_affinity(points)` | — | `bool` | 返回是否升级 |
| `start_celebration(campfire_pos, duration=8.0)` | 唯一调用点传 6.5 | `void` | 体力 +40、娱乐 +28、信仰 +12 |
| `send_on_expedition()` | — | `void` | 隐藏并转 `ON_EXPEDITION` |
| `return_from_expedition(spawn_pos)` | — | `void` | 体力回满，饥饿和口渴置 80 |
| `take_damage(amount, cause="重伤", flash=true)` | `cause` 参与免伤判断 | `void` | 躲藏时只免「被荒野敌袭重伤」这一种 |
| `contains_world_point(wpos)` | — | `bool` | 命中半径 26，躲藏和探险中返回 false |
| `assign_job(bid, btype)` | 建筑 id、建筑类型 | `void` | 换工作建筑时刷外观和名字前缀，同建筑同类型直接返回 |
| `get_job_title()` | 无 | `String` | 转调 `VillagerAppearance.get_job_title` |
| `_refresh_appearance()` | 无 | `void` | 给 shader 换 4 个颜色，再换帽子和工具贴图 |

`_pick_next_task` 的优先级固定：威胁 → 士气低于 30 罢工 → 生病或重伤去医馆 → 灭火 → 修建筑 → 体力低于 24 休息 → 采集 → 巡逻。采集每 4 单位耗 `1.55 / (gather * bond)` 秒，然后自动送最近卸货点。

内部方法和常量（读状态机时用）：

| 状态 | 什么时候进 | 什么时候出 |
| --- | --- | --- |
| `IDLE` / `MOVING` | `_pick_next_task` 选到巡逻，或任务结束 | `idle_timer` 到 0 再选任务 |
| `GATHERING` | 附近有资源节点 | 采到货转 `HAULING`，节点空转 `IDLE` |
| `HAULING` | 采集成功，或躲藏结束时有货 | 到达卸货点 `add_resource` 后转 `IDLE` |
| `EXTINGUISHING` | 有建筑起火且水够 | 火灭或建筑消失 |
| `REPAIRING` | 无敌人、有受损建筑、木材够 | 修到 98% 或材料不够 |
| `FLEEING` / `HIDING` | 360 像素内有敌人或警报 | 威胁消失，转 `_exit_hiding_to_work` |
| `RESTING` | 体力低于 24 | 体力 92%、血量 80% 以上 |
| `HEALING` | 生病或血量低于 55%，且有医馆 | 血量 95% 以上 |
| `CELEBRATING` | 篝火庆典、击退、晋升、灭火 | `celebration_timer` 归零 |
| `STRIKING` | 士气低于 30 且 45% 概率 | 5~9 秒后或士气回到 38 |
| `ON_EXPEDITION` | 被 `send_on_expedition` 派走 | `return_from_expedition` 召回 |

内部方法和常量（读状态机时用）：

| 名字 | 参数和默认值 | 返回 | 要点 |
| --- | --- | --- | --- |
| `_tick_needs(dt)` | 模拟时间 | `void` | 扣饥饿、口渴、衣物、娱乐、信仰，结算自动进食与冻伤 |
| `_tick_ai(dt)` | 模拟时间 | `void` | 先查威胁，再按 `state` 走 `match` |
| `_start_fleeing(near_enemy=null)` | 敌人节点 | `void` | 调 `find_nearest_shelter`，转 `FLEEING` |
| `_enter_hiding()` / `_reveal_from_hiding()` | 无 | `void` | 隐藏或恢复 `sprite`、`shadow`、`name_label`、`hp_bar_bg` |
| `_exit_hiding_to_work()` | 无 | `void` | 有货转 `HAULING`，否则转 `IDLE` |
| `_move_towards(dest, dt)` | 目标点 | `void` | 单步不超过 `move_speed * dt`，按 x 翻转 `sprite` |
| `_animate(dt, is_moving)` | — | `void` | 走路按 `WALK_FPS` 推帧，静止回第 0 帧 |
| `_set_status(txt, col=Color(0.96,0.94,0.85))` | 文案、颜色 | `void` | 写 `status_label`，同文同色不重写 |
| `_update_carry_visual()` / `_update_hp_visual()` | 无 | `void` | 背上的货图标与头顶血条 |
| `WALK_FRAMES` / `WALK_FPS` | `[2..13]` / 11.0 | `const` | 行走图取第 2~13 帧 |
| `SHEET_COLS` / `SHEET_ROWS` | 6 / 5 | `const` | `game/assets/sprites/villager_walk_6x5.png` 的切图参数 |

和直觉不符的地方：吃饭喝水不是状态，写在 `_tick_needs` 里直接改 `controller.resources`，不经过 `consume_item`。村民从不攻击敌人，威胁判断只看 360 像素内的敌人和 `controller.is_threat_active()`。`is_dead` 不写存档，读档时死掉的村民自然消失。职业不写存档，读档后由 `_sync_villager_jobs` 按当前建筑重新分配，所以读档可能换人上班。帽子在躲藏时隐藏，工具在背包图标出现时隐藏（`villager.gd:172-185`）。

## villager_appearance.gd（职业外观）

职责：把「这个村民在哪座建筑上班」变成一个像素外观。用一张共享 shader 把走路图的衣服、背心、帽带换色，再叠一张程序化画的帽子图和一张工具图。没有状态，所有结果都在静态缓存里。

```gdscript
class_name VillagerAppearance
extends RefCounted
```

| 方法 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `get_profile(job_type, villager_name, variant_idx=-1)` | 职业键、名字、变体序号 | `Dictionary` | 有职业就取 `BUILDING_PROFESSIONS`，否则按变体或名字哈希取 `PIONEER_PRESETS` |
| `get_job_title(job_type, villager_name)` | — | `String` | 职业名，例如伐木工、农夫、灌渠匠；没有职业返回「拓荒民」 |
| `get_shared_shader()` | 无 | `Shader` | 第一次调用时建 `_shader`，之后所有人共用 |
| `apply_to_material(mat, job_type, villager_name, variant_idx=-1)` | — | `void` | 写 4 个颜色参数和 `remap_strength = 1.0` |
| `get_hat_texture(hat_style, band_col)` | 帽式、帽带颜色 | `Texture2D` | 按 `"帽式_颜色"` 缓存，第一次现画 |
| `get_tool_texture(tool_id)` | 工具键 | `Texture2D` | 按工具键缓存，第一次现画 |
| `_build_hat_texture(style, band_col)` / `_build_tool_texture(tool_id)` | — | `ImageTexture` | 逐像素画，帽子约 16×12，工具约 12×12 |
| `_px` / `_rect` / `_outline_image` | 图、坐标、颜色 | `void` / `Image` | 画点、画矩形、按轮廓加 1 像素描边 |

静态缓存：`_shader` 共享 shader 对象，`_hat_tex_cache` 按帽式加颜色缓存帽子图，`_tool_tex_cache` 按工具 id 缓存工具图；`_SHADER_CODE` 是整段片元代码，`_OUTLINE` 和 `_TRANSPARENT` 是描边色与透明色。

常量：`PIONEER_PRESETS` 6 套拓荒民配色，`BUILDING_PROFESSIONS` 34 条（每种可建建筑一条，含 `house`、`campfire` 这类民生建筑），`JOB_ASSIGN_PRIORITY` 31 个键（只排真正派活的生产、加工、民生和防御建筑，不含 `house` 和 `campfire`）。

帽式有 `kerchief`、`wheat_stalk`、`feather_plume`、`straw_leaf`、`headband`、`lumber_cap`、`goggles`、`crystal_crown`；工具 id 有 `satchel`、`basket`、`flask`、`compass`、`axe`、`sickle`、`wrench`、`rune_wand`、`sledge`。两者在 `_build_hat_texture` 和 `_build_tool_texture` 里各有一段 `match`。

和直觉不符的地方：职业只改外观和名字前缀，不影响速度、产量或任何数值。帽子和工具纹理是运行时逐像素画的，没有对应的 png 文件，想改样式要改 `_build_hat_texture` 里的画法。`get_profile` 传了不认识的职业键不会报错，会悄悄退回拓荒民配色。

## hero.gd 与 guard.gd（英雄和卫兵）

职责：自动索敌、追击、攻击、脱战回血、巡逻。两者都是 `Node2D`，靠 `controller` 引用取数值。

```gdscript
func setup(p_controller: Node, start_pos: Vector2) -> void                    # hero.gd
func setup(p_controller: Node, barracks_id: int, barracks_pos: Vector2, barracks_level: int = 1) -> void  # guard.gd
```

| 方法 | 归属 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- | --- |
| `refresh_stats(full_heal=false)` | hero | — | `void` | 从 `controller.get_hero_stats()` 重取；不传 true 时按旧比例留血 |
| `refresh_progression_stats(full_heal=false)` | guard | — | `void` | 从 `controller.get_guard_stats(home_level)` 重取 |
| `heal(amount)` | 两者 | — | `void` | 上限 `max_hp`，英雄倒地时不生效 |
| `revive_at(pos)` | hero | — | `void` | 清倒地、回满、重置巡逻 |
| `trigger_whirlwind_visual()` | hero | — | `void` | 只放特效，伤害在控制器里算 |
| `take_damage(amount, cause="")` | 两者 | 英雄忽略 `cause` | `void` | 英雄按 `damage_reduction` 减伤，卫兵再叠加武器加成 |
| `contains_world_point(wpos)` | hero | — | `bool` | 点击命中判定 |

公开字段（改数值或读状态时用）：

| 字段 | 归属 | 初值 | 说明 |
| --- | --- | --- | --- |
| `home_pos` / `patrol_pos` | hero | `Vector2.ZERO` | 兵营位置与当前巡逻点 |
| `target_enemy` | hero | `null` | 当前追击的敌人，失效就清空 |
| `attack_timer` | 两者 | 0.0 | 攻击冷却计时 |
| `is_downed` | hero | `false` | 倒地标记，倒地后 20 秒复活 |
| `home_building_id` | guard | `-1` | 所属兵营 id，兵营没了就失去归属 |
| `barracks_level_cached` | guard | `1` | 兵营等级缓存，变化时重算属性 |
| `damage_reduction` | 两者 | 0.12 / 0.10 | 英雄来自护甲，卫兵来自军备 |
| `armor_pen` / `cleave_radius` / `regen_bonus` | hero | 0.0 | 破甲、顺劈半径、脱战回血加成 |
| `move_speed` / `max_hp` / `attack_damage` / `attack_interval` | 两者 | 见 `@export` | 由 `refresh_stats` 覆盖 |

英雄的攻击间隔从 `get_hero_stats()` 来，1 级约 0.64 秒，每级减 0.024 秒，下限 0.38；武器攻速再除。卫兵攻击间隔写死 0.72 秒，有 `tools` 时伤害乘 1.30、减伤加 0.12（上限 0.62）。两者的索敌顺序都是先 `find_priority_enemy(..., 2)` 优先攻城兵，再找最近的。

和直觉不符的地方：英雄不是无敌的。`wildlife.gd:217` 调 `controller.find_nearest_guard`，这个函数先返回英雄（`game_controller.gd:3819`），敌人再用 `has_method("take_damage")` 动态调用，所以英雄会掉血、会倒地。英雄倒地后 20 秒在兵营或城镇中心复活。

## wildlife.gd（敌人）

职责：按数据表生成一种野兽，索敌、移动、攻击单位或建筑，结算减速、眩晕、护甲和精英加成。

```gdscript
func setup(p_controller: Node, p_species: String, start_pos: Vector2, hp_scale: float = 1.0, dmg_scale: float = -1.0, p_elite: bool = false) -> void
```

| 方法 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `setup` | `dmg_scale < 0` 时改用 `hp_scale` | `void` | 从 `ENEMY_DEFS` 取 6 项数值；精英血 ×1.38、攻 ×1.15、速 ×1.05、护甲 +0.08 |
| `apply_slow(duration, factor=0.48)` | — | `void` | 取更长的时长和更低的倍率 |
| `apply_stun(duration, knockback_vec=Vector2.ZERO)` | — | `void` | 眩晕期间不移动不攻击 |
| `take_damage(amount, dmg_type="normal", armor_pen=0.0)` | 类型有 `arrow`/`hero`/`pierce`/`frost`/`explosive`/`radiant` | `void` | 箭矢按护甲减伤，穿甲科技把护甲减半；减速中且有寒霜科技再 ×1.20 |

索敌每 0.22~0.34 秒重选一次：非攻城单位先找 92 像素内的卫兵或英雄，再按 `prefers_villagers` 找 210 或 62 像素内的村民；没有单位就打最近的建筑。攻击单位时停在 30 像素，攻击建筑时用 `attack_range`。

和直觉不符的地方：护甲只对 `arrow` 和 `hero` 两种伤害生效，炮塔的 `explosive`、冰塔的 `frost`、圣光的 `radiant` 都无视护甲，这是「重甲怕炮」的实现方式。`_cached_target_unit` 判断村民是否躲藏用 `get("is_hiding")`，卫兵没有这个字段，取到 null 后按未躲藏算。

## pushcart.gd（工坊推车）

职责：自动工坊每级派 1 辆推车，在生产建筑和工坊之间往返，回来时把货交给资源池。`@export var move_speed: float = 98.0`，其余状态是 `going_out`、`cargo_type`、`cargo_amount`、`wait_timer` 四个字段。

```gdscript
func setup(p_controller: Node, workshop_pos: Vector2) -> void
```

| 方法 | 参数 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `setup` | `workshop_pos` | `void` | 出生点在工坊附近 ±20 / ±16 像素，初始 `cargo_type = "wood"`、`cargo_amount = 4` |
| `_pick_destination()` | 无 | `void` | 调 `controller.pick_random_production_building()`，载货 `3 + 建筑等级`；没有生产建筑时回工坊附近，带 3 份木 |
| `_process(delta)` | — | `void` | `dt = delta * controller.time_scale`；走到 10 像素内停 `wait_timer = 0.65` 秒；回程到达时 `controller.add_resource(cargo_type, cargo_amount, position)` 再挑下一站 |

推车不占人口、不参战、不受敌人攻击。和直觉不符的地方：推车运的货是凭空的，不从目标建筑的库存里扣，只按目标建筑的 `produce_type` 选货物类型。

## world_renderer.gd（地形与雾渲染）

职责：把 `chunks`、`territory_zones`、`buildings` 画成地形、雾、灌溉范围和建造预览。没有子节点，全部在 `_draw` 里现画。

```gdscript
extends Node2D
var controller: Node = null
```

| 方法 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `_bake_terrain_chunk(cpos, s_idx, is_drought)` | 块坐标、季节、旱灾 | `Dictionary` | 返回 `{tex, anim_cells}`；纯草地返回 `tex=null`，直接透出底图 |
| `_bake_water_tile(img, px, py, c, r, s_idx, is_drought)` | — | `void` | 按到岸边的距离分 7 条色带，冬季和旱灾各有一套水色 |
| `_water_edge_dist(lx, ly, s, nb)` | 局部坐标、格宽、邻域 | `float` | 算到岸边的像素距离，圆角半径 6.5 |
| `_bake_riverbank_detail(img, px, py, c, r, th, s_idx)` | — | `bool` | 在岸上撒湿泥、卵石和芦苇，返回是否画了东西 |
| `_bake_plaza_tile(img, px, py, c, r, th, s_idx)` | — | `void` | 广场四套铺石，秋加橙点、冬加雪痕 |
| `_bake_fog_chunk(cpos, t_ver)` | 块坐标、领地版本 | `Dictionary` | 三种模式：全解锁 0、全未解锁 1、部分解锁 2 |
| `_draw()` | 无 | `void` | 五层：草地底图 → 地形块与动画 → 洒水器与农田 → 雾 → 选中高亮与预览 |
| `_draw_wall_batch_preview(ts)` | 格宽 | `void` | 拖拽建墙时画绿/橙/红三态和造价气泡 |
| `_draw_wall_preview_cell_connectors(cell, valid_preview_set, ts, is_valid)` | — | `void` | 给每格画十字接线柱 |
| `_tile_hash(c, r)` | 格坐标 | `int` | 确定性哈希，保证同一格每帧纹理相同 |

三个缓存：`_terrain_chunk_cache`、`_fog_chunk_cache`、`_preview_tex_cache`。地形缓存在季节或旱灾变化时整块清空；雾缓存在 `territory_version` 变化时清空；预览贴图缓存永不清理。每帧最多新烘焙 4 块，缓存少于 25 块时不限速。

world_renderer 的常量与状态字段：`_BAKE_TILE_PX`、`_SHIMMER_REDRAW_INTERVAL`、`_MAX_BAKES_PER_FRAME`、`_terrain_cache_season`、`_terrain_cache_drought`、`_fog_cache_version`、`_last_cam_pos`、`_last_cam_zoom`、`_last_hover_cell`、`_last_ground_mod`、`_shimmer_accum`。

和直觉不符的地方：烘焙图里一格只画 24 像素，世界矩形是 576 像素，等于放大 2 倍，所以像素纹理会有轻微模糊，靠 `project.godot` 的最近邻过滤补救。缓存没有按距离淘汰，逛得越远字典越大。控制器不通知渲染层，只改 `territory_version`，渲染层下一帧比对才发现变化。

## world_overlay.gd 与 wall_visual.gd（特效和城墙）

职责：`world_overlay` 画天气、昼夜灯光、烟、洒水、爱心、商队光效、敌袭箭头、修复与圣光光束、弹道和爆炸环；`wall_visual` 按 4 位邻居掩码画一段城墙。

```gdscript
extends Node2D   # world_overlay.gd，挂在 main.tscn 的 Effects 节点
func update_wall(p_mask: int, p_level: int = 1) -> void   # wall_visual.gd，动态挂到墙节点
```

| 方法 | 归属 | 参数 | 返回 | 行为要点 |
| --- | --- | --- | --- | --- |
| `_draw()` | overlay | — | `void` | 依次画灯光、烟、洒水、爱心、商队、威胁箭头、光束、弹道、天气、冬季边框 |
| `_process(delta)` | overlay | — | `void` | 有特效时每帧重画，否则每 0.033 秒重画 |
| `update_wall(mask, level=1)` | wall | 掩码 0~15 | `void` | 北 1、东 2、南 4、西 8；等级夹到 1~3 |
| `_draw()` | wall | — | `void` | 影子 → 北臂 → 东西臂 → 中枢 → 南臂，保证纵深 |
| `_draw_horizontal_segment` / `_draw_vertical_segment` / `_draw_bastion_hub` | wall | 起止坐标 | `void` | 三段石体加灰缝；1 级木栅，2 级石垛口，3 级金饰 |

和直觉不符的地方：城墙的掩码编码在 `game_controller.gd:1414` 和 `wall_visual.gd:4` 各写了一遍，改位序要同时改两处。`wall_visual` 的 `neighbor_mask` 和 `wall_level` 是公开字段，但外部只通过 `update_wall` 写。特效层的重绘频率跟着弹道走，战斗密集时接近满帧。

## ui_theme.gd（界面主题）

职责：把 25 张 UI 贴图和颜色组装成一套 `Theme`，再给单个面板和按钮套样式。全部是静态方法，不实例化。

```gdscript
class_name UITheme
extends RefCounted
```

| 方法 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `build_theme()` | 无 | `Theme` | 建 PanelContainer、Button 四态、Label、ProgressBar、滚动条 |
| `style_panel(panel, variant)` | 14 个 variant | `void` | 只收 PanelContainer；按 meta `_ui_variant` 去重 |
| `style_button(btn, variant)` | 20 个 variant | `void` | 先清 `modulate`，再换三态纹理与字体色 |
| `style_title_label(lbl, size, color, outline=4)` | — | `void` | 标题用，带阴影 |
| `make_divider()` | 无 | `TextureRect` | 一条装饰分隔线 |

`style_panel` 的 variant：`hud_island`、`hud_drawer`、`hud_alert`、`hud_chip`、`title`、`topbar`、`dock`、`modal`、`stone`、`tooltip`、`card`、`pill`、`alert`、`ribbon`。`style_button` 的 variant：`hud_btn`、`hud_btn_active`、`hud_btn_primary`、`hud_btn_danger`、`hud_ghost`、`hud_card`、`hud_card_selected`、`primary`、`gold`、`danger`、`pill_active`、`pill_inactive`、`tab_active`、`tab_inactive`、`compact`、`compact_active`、`compact_danger`、`close`、`card`、`card_selected`。

内部成员和辅助方法：

| 名字 | 类型 | 说明 |
| --- | --- | --- |
| `TEX_PANEL_WOOD` / `TEX_PANEL_STONE` / `TEX_PANEL_CARD` | `String` | 三张面板九宫格图，都在 `res://assets/ui/` |
| `TEX_PANEL_ALERT` / `TEX_PANEL_PILL` / `TEX_RIBBON` | `String` | 警示框、胶囊、标题缎带 |
| `TEX_DIVIDER` / `TEX_PB_BG` / `TEX_PB_FILL` | `String` | 分隔线与进度条底/填充 |
| `_tex_cache` / `_sb_cache` / `_empty_sb` | `Dictionary` / `StyleBoxEmpty` | 贴图、StyleBox、空样式三份缓存 |
| `_load_tex(path)` | `static` | 按路径缓存 `load()` |
| `_make_tex_sb(path, margin_h, margin_v, pad_l, pad_t, pad_r, pad_b)` | `static` | 九宫格 StyleBox，拉伸模式固定 `AXIS_STRETCH_MODE_STRETCH` |
| `_make_flat_sb(bg, border, border_w, radius, pad_l, pad_t, pad_r, pad_b, shadow_sz=0)` | `static` | 平涂 StyleBox，`shadow_sz>0` 才有阴影 |
| `_get_empty_sb()` | `static` | 共享一个空 StyleBox |

和直觉不符的地方：去重靠 meta `_ui_variant`，样式换过一次后传同一个 variant 不会重建，所以别指望调完属性再 `style_button(btn, "primary")` 能刷新。`hud_btn` 一族走平涂 `StyleBoxFlat`，带纹理的 `primary`/`gold`/`danger` 走九宫格。`topbar`、`dock`、`tooltip`、`close` 四个分支在仓库里没有调用点。

## 五个弹窗类（科技树 / 英雄驻军 / 田园 / 爵位 / 商队集市）

职责：各自负责一个全屏弹窗，控制器持有实例，`build` 一次，之后按需要 `open`、`refresh`、`close`。它们都 `extends RefCounted`，根节点是一个全屏 `ColorRect`。

```gdscript
class_name TechTreeModal   # 其余四个同理
extends RefCounted
func build(p_controller: Node, modal_layer: CanvasLayer, ui_theme: Theme) -> void
func open(focus_tech_id: String = "") -> void   # 科技树；其余 open() 无参或带 tab
func close() -> void
func refresh() -> void
func is_open() -> bool
```

| 类 | 文件 | tab 或分区 | 调控制器的方法 | 备注 |
| --- | --- | --- | --- | --- |
| `TechTreeModal` | `tech_tree_modal.gd` | 两条分支栏加底部详情 | `start_research`、`cancel_research`、`can_start_research`、`get_academy_total_levels` | 卡片按 `TECHNOLOGIES` 建，状态四种 |
| `HeroGarrisonModal` | `hero_garrison_modal.gd` | 左英雄、右三张锻造卡 | `forge_upgrade`、`cast_hero_whirlwind`、`cast_hero_warcry`、`focus_camera_on_hero` | 按钮拿不到条件时文字直接变原因 |
| `PastoralModal` | `pastoral_modal.gd` | 镇民名录 / 委托告示 / 四季作物仓 | `give_gift_to_villager`、`complete_commission`、`refresh_commissions_paid`、`sell_specialty_crop` | 送礼每日 2 份，刷新委托 5 金币 |
| `NobleRankModal` | `noble_rank_modal.gd` | 当前爵位 / 下一阶 / 晋升阶梯 | `get_prestige_breakdown`、`can_promote_rank`、`promote_noble_rank` | 阶梯带缓存，爵位不变不重建 |
| `CaravanMarketModal` | `caravan_market_modal.gd` | 商队订单 / 动态行情 | `complete_caravan_order`、`market_buy_item`、`market_sell_item`、`get_market_quote` | 商队不在时默认开行情页 |

另外三个弹窗直接写在控制器里：`_build_expedition_modal`、`_build_pause_modal`、`_build_help_modal`，还有结束画面的 `_build_game_over_modal`。

各弹窗的内部方法（改界面时定位用）：

| 类 | 方法 | 说明 |
| --- | --- | --- |
| `TechTreeModal` | `_add_tech_node_card(parent_vb, tdef)` | 造一张科技卡，卡片本身是 `Button`，子控件全设 `MOUSE_FILTER_IGNORE` |
| `TechTreeModal` | `branch_containers`、`tech_card_buttons`、`tech_card_badges`、`tech_card_bars` | 四本字典按科技 id 缓存控件，`refresh` 只改文字 |
| `HeroGarrisonModal` | `_make_ability_card(ab_def, is_whirlwind)` | 技能卡，读 `HERO_ABILITIES` 的 `icon`、`hotkey`、`cooldown` |
| `PastoralModal` | `_switch_tab(idx)` | 切 tab，只改 `visible` 和按钮样式，末尾 `refresh` |
| `PastoralModal` | `_refresh_roster_tab()` / `_refresh_commissions_tab()` / `_refresh_granary_tab()` | 三个 tab 各自刷新 |
| `PastoralModal` | `_make_hearts_str(bond_lv)` | 把 0~5 级画成 `♥` 与 `♡` |
| `NobleRankModal` | `_last_ladder_rank` | 阶梯缓存，爵位没变就不重建 |
| `CaravanMarketModal` | `_refresh_caravan_tab()` / `_refresh_market_tab()` | 订单与行情两个 tab |
| `CaravanMarketModal` | `_ensure_market_rows_built()` / `_market_row_refs` | 行情行只建一次，之后改价格文字 |
| `CaravanMarketModal` | `_last_caravan_sig` | 订单签名，没变就跳过重建 |

和直觉不符的地方：`refresh` 开头普遍有 `not modal_root.visible` 就返回，关着窗调它什么也不做。科技树横幅的进度条只写 `value`，从没设 `max_value`，靠默认 100 当百分比。田园面板的出售按钮按 `min(3, 库存)` 显示金额，回调却固定传 3，库存少于 3 时实际卖出的数量和文案一致（函数内部再夹一次）。`PastoralModal.open` 没判 `modal_root` 是否为空，其余四个都判了。

## storage.gd（存档桥）

职责：给游戏一个「按 key 存取 JSON」的接口。桌面端写本地文件，Web 端转给宿主页面的 `pillowfortGodotBridge`。

```gdscript
# project.godot：PillowfortStorage="*res://pillowfort/storage.gd"
extends Node
const _LOCAL_STORAGE_PATH := "user://pillowfort_storage.json"
```

| 方法 | 参数和默认值 | 返回 | 行为要点 |
| --- | --- | --- | --- |
| `get_value(key, default_value=null)` | — | `{"ok","data","error"}` | 键不存在时 `data` 是默认值 |
| `set_value(key, value)` | — | 同上 | 桌面端写盘，Web 端 `await` 桥接回调 |
| `delete_key(key)` / `clear()` | — | 同上 | 只动指定键或全部清空 |
| `keys()` | — | `{"ok","data": Array}` | 列出键名 |
| `on_auto_save(callback, options={})` | `intervalMs` 默认 10000、最小 1000、0 关闭；`key` 可指定单键 | `Callable`（退订） | 回调返回 `{key: value}` 字典，或 `null` 跳过 |
| `_write_local_store()` | 无 | `bool` | `JSON.stringify` 整个 `_local_store` 覆盖写 |

桌面端路径固定在 `user://pillowfort_storage.json`，Windows 上落在 `%APPDATA%\Godot\app_userdata\像素边境小镇\`。Web 端有宿主限制：单键 64 KB、最多 64 个键、每人 256 KB。两个常量决定路径和默认间隔：`_LOCAL_STORAGE_PATH`、`_DEFAULT_AUTOSAVE_INTERVAL_MS`（10000），最短间隔由 `_MIN_AUTOSAVE_INTERVAL_MS`（1000）兜底。

内部成员（排查存档问题时用）：

| 名字 | 类型 | 说明 |
| --- | --- | --- |
| `_bridge` / `_bridge_checked` | `JavaScriptObject` / `bool` | 宿主桥接对象，只查一次，查过就记住 |
| `_pending_callbacks` / `_next_request_id` | `Dictionary` / `int` | Web 端按请求 id 等回调 |
| `_auto_save_callbacks` | `Dictionary` | Web 端自动存档订阅，退出时逐个退订 |
| `_local_store` / `_local_loaded` | `Dictionary` / `bool` | 桌面端整份 JSON 的内存镜像 |
| `_local_auto_save_entries` | `Dictionary` | 本地自动存档条目，按 `interval_sec` 累计 |
| `_call_bridge(method, args)` | 方法 | 发 `storageCall` 并等回调，整个流程是协程 |
| `_parse_result(raw)` | 方法 | 把宿主返回的字符串解析成 `{ok, data, error}` |
| `_ensure_local_store_loaded()` | 方法 | 第一次访问时读文件，坏 JSON 只告警 |
| `_flush_all_local_auto_saves(reason)` | 方法 | 关窗、切后台、退出时把全部自动存档跑一次 |

和直觉不符的地方：`_normalize_json_value` 用 `JSON.stringify` 再 `parse_string` 走一遍，`Vector2` 这类类型会被转成字符串，所以存档里坐标都拆成 `cx`/`cy` 两个整数。`set_value` 在 Web 端是协程，但 `_save_checkpoint` 调它时不 `await`，桥接失败也没人看返回值。窗口关闭和切到后台时，`_notification` 会把所有本地自动存档立刻跑一次（`storage.gd:62-65`）。

## sfx_manager.gd 与 gamepad.gd（音效和触屏手柄）

职责：`SfxManager` 管 1 首 BGM、10 个音效和静音开关；`PillowfortGamepad` 在 Web 端把虚拟手柄配置交给宿主页面。

```gdscript
# 两个都是自动加载单例
func play_sfx(sfx_name: String, pitch_jitter: float = 0.08, vol_offset: float = 0.0) -> void
func set_muted(value: bool) -> void
func set_controls(controls: Dictionary = {}, on_look: Callable = Callable()) -> void
func clear_controls() -> void
```

| 项 | 值 | 说明 |
| --- | --- | --- |
| 音效名 | `click`、`build`、`demolish`、`chop`、`mine`、`resource`、`alarm`、`splash`、`arrow`、`celebrate` | 对应 `res://assets/audio/sfx_*.wav` |
| BGM | `res://assets/audio/bgm_frontier.mp3` | 音量 -11 dB，循环 |
| 音效池 | 8 个 `AudioStreamPlayer` | 轮转使用，每个 -6 dB |
| 变调 | 默认 ±8% | 避免同一声重复时发木 |
| 静音入口 | 标题画面按钮、游戏内快捷菜单 | `muted` 不存档，重启回到有声 |
| 手柄按键 | `dpad`、`a`、`b`、`x`、`y`、`zoom` | 值可以是 `true`、短标签或 `{label,key}` 字典 |

和直觉不符的地方：`gamepad.set_controls` 全仓库没有调用，只有 `clear_controls` 在标题画面和主场景 `_ready` 里调，所以 Web 端的虚拟手柄从未显示过；`_get_bridge` 只在 `OS.has_feature("web")` 时返回对象，桌面端所有调用都是空操作。`mine` 音效只由 `game_controller.gd:1948` 在点矿石类资源时播放，点树和浆果播 `chop`。

`SfxManager` 的内部成员：`SFX_PATHS`（10 条路径）、`_bgm_player`、`_sfx_players`（8 个播放器）、`_sfx_cache`、`_sfx_index`、`_bgm_started`，另外 `_input` 和 `_deferred_start_bgm` 负责绕过浏览器的自动播放限制。`PillowfortGamepad` 的内部成员只有 `_look_callback` 和 `_BRIDGE_GLOBAL`。

## 待核实

- `hero.take_damage` 的调用路径是静态看出来的（`wildlife.gd:270` 的 `has_method` 动态调用），没有在实机看英雄掉血。
- `storage.gd` 在 Web 端的协程行为和宿主限制没有实机验证，本机只有桌面端。

## 相关文档

- [文档首页](README.md)
- [整体结构、数据和配置](01-architecture.md)
- [排错和坑](05-troubleshooting.md)
