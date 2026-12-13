# 能力清单和移植说明

> 基于提交：`745cce3`（2026-12-13）。读者：想把这里的某个能力搬到别的仓库的人（和 AI）。读完能回答：这个仓库有哪些值得借的能力，每个要一起搬哪些东西、哪里要改。

这个仓库有五个能独立拿走的做法：无限区块世界、双端存档桥、数据驱动内容表、塔防波次编排、纯代码界面主题。每个能力一节，写清入口、思路、要一起搬的文件、和本仓库绑死的地方、已知毛病。搬之前先读 [01-architecture.md](01-architecture.md)，那里有全局的数据结构。

```mermaid
flowchart LR
    subgraph 世界
        A["game_controller.gd<br/>_generate_chunk / is_cell_unlocked"]
        B["world_renderer.gd<br/>_bake_terrain_chunk / _bake_fog_chunk"]
    end
    subgraph 存档
        C["storage.gd<br/>get_value / set_value / on_auto_save"]
        D["game_data.gd<br/>check_has_save"]
    end
    subgraph 内容
        E["game_data.gd<br/>BUILDINGS / TECHNOLOGIES / ENEMY_DEFS"]
    end
    subgraph 战斗
        F["game_controller.gd<br/>_build_wave_plan / _launch_pending_wave"]
        G["wildlife.gd<br/>setup / take_damage"]
    end
    subgraph 界面
        H["ui_theme.gd<br/>build_theme / style_button"]
    end
    A --> B
    C --> D
    E --> A
    E --> F
    F --> G
    H --> F
```

图里五个框就是五个能力，箭头是「搬走时要连带看」的方向：世界生成要连渲染层的烘焙一起搬，内容表被世界和战斗同时读，界面主题只被 HUD 和弹窗用。

## 无限区块程序化世界

### 能力

按种子生成一块 12×12 格的地图，只存种子不存格子，走到哪里生成到哪里；再用「领地圆」决定哪块能建，未解锁的格子蒙一层雾。调用样子：

```gdscript
var cpos := _cell_to_chunk(cell)
if not chunks.has(cpos):
    _generate_chunk(cpos, true)
var terrain: int = get_terrain_at(cell)   # 0 草甸 / 1 河 / 2 岩地 / 3 广场 / 4 遗迹 / 5 荒原
```

### 入口

- `game/scripts/game_controller.gd:422` `_generate_chunk(cpos, spawn_resources=true)`
- `game/scripts/game_controller.gd:482` `_ensure_chunks_around(world_pos, chunk_radius=2, max_per_call=3)`
- `game/scripts/game_controller.gd:439` `_is_river_cell(cell)`
- `game/scripts/game_controller.gd:476` `_is_pond_cell(cell)`
- `game/scripts/game_controller.gd:535` `_pick_clustered_resource(cell, btype, dist_center, rng)`
- `game/scripts/game_controller.gd:1364` `is_cell_unlocked(cell)`
- `game/scripts/world_renderer.gd:318` `_bake_terrain_chunk(cpos, s_idx, is_drought)`
- `game/scripts/world_renderer.gd:419` `_bake_fog_chunk(cpos, t_ver)`

### 怎么做的

三层：六个噪声算地形编号，区块缓存存地形数组，渲染层把区块烘成一张 288×288 的贴图再放大 2 倍铺到 576×576 的世界矩形。河按 42 格一条排布，再叠三段正弦偏移，池塘按 24 格宏块哈希选点，资源用森林和矿脉噪声成片生成。雾单独烘成 12×12 像素的小图，一个像素一格，再叠边界线。细节在 [02-pipeline.md](02-pipeline.md) 的「程序化世界生成」一节。

### 要一起搬的东西

<!-- repo-docs:auto closure game/scripts/game_controller.gd -->
从 `game/scripts/game_controller.gd` 出发，要一起搬 1 个文件，共约 7369 行：

- `game/scripts/game_controller.gd`（入口）

外部包：无
环境变量：无
配置文件名：无
直接测它的测试：没找到
<!-- /repo-docs:auto -->

自动部分按静态引用算，GDScript 的 `preload` 不在它的解析范围里，所以还要手动带上 `game/scripts/world_renderer.gd`（烘焙）、`game_data.gd` 的 `TILE_SIZE` 和 `CHUNK_SIZE`，以及 `main.tscn` 里 `WorldRenderer` 的 `z_index=-100` 和 `Entities` 的 `y_sort_enabled`。

### 和仓库绑在一起的地方

- 地形编号 0~5 同时写在地形计算、烘焙配色、资源生成三处；改一个编号要让三处一致。
- `world_renderer` 直接读控制器字段：`season_index`、`drought_timer`、`territory_version`、`hover_cell`、`selected_build_id`，没有接口。
- 雾的刷新靠 `_mark_territory_dirty` 递增 `territory_version`（`game_controller.gd:507-509`），搬走时要把这个约定一起搬。
- `game/assets/backgrounds/tile_grass.png` 是底图，缺了会用纯色兜底但观感完全不同。

### 好在哪、毛病

好处：存档小、地图无限、按种子可复现。毛病：地形缓存只增不减，逛得越远内存越高；每帧最多烘 4 块，相机快移会看到空块；改噪声参数会让旧存档的村庄压到河里。

### 测试

没有测试。验证方式是无界面启动 `--quit-after 60`，加实机走一段路看雾边和地形接缝。

## 双端存档桥

### 能力

同一套代码在桌面端写 JSON 文件，在 Web 端转给宿主页面存云端；两边都返回统一的 `{ok, data, error}`，再带一个定时自动存档。

```gdscript
var res := await PillowfortStorage.get_value("frontier_town_save_v2", null)
if res["ok"]:
    var save: Dictionary = res["data"]
PillowfortStorage.set_value("frontier_town_save_v2", _build_save_dict())
```

### 入口

- `game/pillowfort/storage.gd:79` `get_value(key, default_value=null)`
- `game/pillowfort/storage.gd:90` `set_value(key, value)`
- `game/pillowfort/storage.gd:148` `on_auto_save(callback, options={})`
- `game/pillowfort/storage.gd:203` `_run_local_auto_save_entry(entry, reason)`
- `game/scripts/game_data.gd:1273` `check_has_save()`
- `game/scripts/game_controller.gd:4944` `_setup_auto_save()`

### 怎么做的

`_get_bridge` 只在 `OS.has_feature("web")` 时取 `pillowfortGodotBridge`，取到就走 `storageCall` 加回调，取不到就走本地文件 `user://pillowfort_storage.json`。写盘前用一次 `JSON.stringify` 加 `parse_string` 把值压成纯 JSON 类型。自动存档在 `_process` 里累计时间，到 `intervalMs` 调回调；窗口关闭和切后台时 `_notification` 把所有存档立刻跑一遍。

### 要一起搬的东西

<!-- repo-docs:auto closure game/pillowfort/storage.gd -->
从 `game/pillowfort/storage.gd` 出发，要一起搬 1 个文件，共约 306 行：

- `game/pillowfort/storage.gd`（入口）

外部包：无
环境变量：无
配置文件名：无
直接测它的测试：没找到
<!-- /repo-docs:auto -->

还要带 `game_data.gd` 的 `SAVE_KEY` 和 `check_has_save`，以及 `title_screen.gd:117-128` 那段「先查存档再点亮继续按钮」的界面逻辑；不搬界面就只剩一个没人调的存储接口。

### 和仓库绑在一起的地方

- 桌面路径和 Web 桥接名都是硬编码常量（`_LOCAL_STORAGE_PATH`、`_BRIDGE_GLOBAL`），换项目要改这两个。
- Web 端有宿主限制：单键 64 KB、最多 64 键、每人 256 KB；超过要自己切键。
- `_save_checkpoint` 调 `set_value` 不 `await`，Web 端失败没有提示。
- 存档内容由业务层决定：`_build_save_dict` 里有 40 个键，存储层不认识它们。

### 好在哪、毛病

好处：业务层只认 `key` 和字典，不关心桌面还是网页；自动存档有窗口关闭兜底。毛病：没有版本迁移，`schemaVersion` 只写不读；损坏 JSON 静默当空档；坐标要拆成整数，因为 `Vector2` 过不了 JSON。

### 测试

没有测试。手动验证：开局等 15 秒，确认 `user://pillowfort_storage.json` 出现且含 `frontier_town_save_v2`；退出重进点继续。

## 数据驱动内容表

### 能力

把建筑、科技、敌人、作物、爵位、行情全部写成 `const` 字典，逻辑只按字段名分支。加一种建筑是加一个条目，不用改生产循环。

```gdscript
var bdef: Dictionary = GameData.BUILDINGS[btype]
if bdef.has("produce_type"):
    _consume_resources(bdef.get("input_cost", {}))
    add_resource(str(bdef["produce_type"]), int(bdef["produce_amount"]))
```

### 入口

- `game/scripts/game_data.gd:56` `BUILDINGS`（30 种建筑）
- `game/scripts/game_data.gd:686` `TECHNOLOGIES`（10 项科技）
- `game/scripts/game_data.gd:821` `ENEMY_DEFS`（5 种敌人）
- `game/scripts/game_data.gd:1522` `NOBLE_RANKS`（6 阶爵位）
- `game/scripts/game_data.gd:1635` `DYNAMIC_MARKET_ITEMS`（14 种行情物品）
- `game/scripts/game_controller.gd:2283` `_tick_buildings(dt)`

### 怎么做的

每条数据自带 `id`、`name`、`cost`、`desc` 等字段，逻辑用 `has()` 和 `get()` 判断可选字段：有 `produce_type` 就走生产，有 `is_turret` 就走开火，有 `requires_tech` 就查科技。查表函数集中在 `game_data.gd` 末尾，例如 `get_techs_by_branch`、`get_upgrade_cost`、`get_gift_reaction`。

### 要一起搬的东西

<!-- repo-docs:auto closure game/scripts/game_data.gd -->
从 `game/scripts/game_data.gd` 出发，要一起搬 1 个文件，共约 1847 行：

- `game/scripts/game_data.gd`（入口）

外部包：无
环境变量：无
配置文件名：无
直接测它的测试：没找到
<!-- /repo-docs:auto -->

还要带 `game_controller.gd` 里读这些字段的四个函数：`_tick_buildings`、`_spawn_building`、`_build_wave_plan`、`_refresh_build_bar`。只搬数据表没有意义，逻辑要一起走。

### 和仓库绑在一起的地方

- 字段名没有类型检查，拼错 `produce_interval` 只会在运行时不产东西。
- 资源名、图标路径、中文简称分散在三张表：`get_resource_name`、`get_resource_short`、`_RESOURCE_ICON_PATHS`。
- 升级价用 `cost` 乘倍数生成，只有石墙例外（`get_upgrade_cost` 里单开一套）。
- 建筑贴图路径写 `res://assets/sprites/bld_*.png`，换项目要改目录。

### 好在哪、毛病

好处：加内容快、数值集中、改平衡不用碰逻辑。毛病：表越来越大（`game_data.gd` 1847 行），字段靠约定；同一个数值可能在表里和逻辑里各写一份（例如农田的近水加成 1.35 写在 `_tick_buildings`，不在表里）。

### 测试

没有测试。加条目后的验证是跑一局，看建造栏是否出现、检视面板是否显示 `desc`、生产是否按 `produce_interval` 走。

## 塔防波次编排

### 能力

按波号、季节、昼夜、玩家人数生成一份兵种清单，前 4 波手写，第 5 波起公式化，再按血量与伤害两条不同的曲线放大，最后带侧翼与精英标记。

```gdscript
var plan := _build_wave_plan(wave_number, is_night, is_seasonal)
print(plan["title"], plan["summary"], plan["total_count"])
```

### 入口

- `game/scripts/game_controller.gd:3266` `_build_wave_plan(next_wave_num, is_night, is_seasonal)`
- `game/scripts/game_controller.gd:3414` `_trigger_raid_warning(is_night)`
- `game/scripts/game_controller.gd:3454` `_launch_pending_wave()`
- `game/scripts/game_controller.gd:3482` `_spawn_queued_enemy(entry)`
- `game/scripts/wildlife.gd:39` `setup(p_controller, p_species, start_pos, hp_scale=1.0, dmg_scale=-1.0, p_elite=false)`

### 怎么做的

`_build_wave_plan` 返回 `{wave, title, hp_scale, dmg_scale, units, has_flank, summary}`，`units` 每项带 `species`、`delay`、`flank`、`elite`。预警 7.5 秒后 `_launch_pending_wave` 把延迟为 0 的立刻生成，其余塞进 `active_spawn_queue`，由 `_tick_events` 逐个放出来。夜间和季节性只加标题、加一只快怪、把延迟乘 0.85。

### 要一起搬的东西

<!-- repo-docs:auto closure game/scripts/game_controller.gd -->
从 `game/scripts/game_controller.gd` 出发，要一起搬 1 个文件，共约 7369 行：

- `game/scripts/game_controller.gd`（入口）

外部包：无
环境变量：无
配置文件名：无
直接测它的测试：没找到
<!-- /repo-docs:auto -->

还要带 `game_data.gd` 的 `ENEMY_DEFS`（兵种数值）、`wildlife.gd`（敌人行为）、`on_enemy_defeated` 和 `_tick_events`（结算与倒计时），以及 `world_overlay.gd:152` 那段屏幕外威胁箭头。

### 和仓库绑在一起的地方

- 兵的强度和季节强绑定：夏季换焰犬、冬季换霜狼，写死在 `_build_wave_plan` 的 `match season_index` 里。
- 出生点按最大领地半径加 90 像素算，依赖 `territory_zones`。
- 波次奖励和 XP 在 `on_enemy_defeated`，不在计划里；只搬计划会打到没有奖励的敌人。
- `raid_mult` 来自 `DIFFICULTIES`，难度表要一起搬。

### 好在哪、毛病

好处：前 4 波可手调，后期自动放大；血量和伤害用两条曲线，后期不会一刀秒人。毛病：编队逻辑 140 行全在一个函数里，加兵种要改多处 `match`；没有波次配置文件，想外部调节只能改代码。

### 测试

没有测试。验证方式：改难度后跑一局到第 5 波，看 `summary` 和实际出现的数量是否一致。

## 纯代码界面主题

### 能力

不依赖 `.tscn` 里的样式，用 9 张九宫格贴图加 20 个按钮 variant、14 个面板 variant 拼出一套主题；换皮只改一张贴图或一个 variant。

```gdscript
var theme := UITheme.build_theme()
panel.theme = theme
UITheme.style_panel(panel, "modal")
UITheme.style_button(btn, "gold")
```

### 入口

- `game/scripts/ui_theme.gd:61` `build_theme()`
- `game/scripts/ui_theme.gd:159` `style_panel(panel, variant)`
- `game/scripts/ui_theme.gd:200` `style_button(btn, variant)`
- `game/scripts/ui_theme.gd:396` `make_divider()`
- `game/scripts/game_data.gd:1269` `create_ui_theme()`

### 怎么做的

`build_theme` 建一个 `Theme`，把 PanelContainer、Button 四态、Label、ProgressBar、滚动条的 StyleBox 一次配好；`style_panel` 和 `style_button` 再按 variant 覆盖单个控件。样式去重靠控件的 meta `_ui_variant`。贴图九宫格边距直接写在 `_make_tex_sb` 的参数里。

### 要一起搬的东西

<!-- repo-docs:auto closure game/scripts/ui_theme.gd -->
从 `game/scripts/ui_theme.gd` 出发，要一起搬 1 个文件，共约 416 行：

- `game/scripts/ui_theme.gd`（入口）

外部包：无
环境变量：无
配置文件名：无
直接测它的测试：没找到
<!-- /repo-docs:auto -->

还要带 `game/assets/ui/` 下 25 张贴图和 `game/assets/fonts/default_font.tres`；少一张会在 `_load_tex` 返回 null，控件变成没有边框。

### 和仓库绑在一起的地方

- 贴图路径全是 `res://assets/ui/` 加固定文件名，换目录要改 `TEX_*` 九个常量。
- 字号按 `DisplayServer.is_touchscreen_available()` 分 17 和 14 两档，触屏判断依赖运行环境。
- `style_panel` 只接受 `PanelContainer`，传 `Panel` 不生效。
- 按钮的 `focus` 样式被设成空，键盘导航看不到焦点。

### 好在哪、毛病

好处：界面全在代码里，改样式不用开编辑器；贴图换一套就换皮。毛病：去重让「同一 variant 二次调整」失效；`topbar`、`dock`、`tooltip`、`close` 四个分支没有调用点；HUD 的样式散在 1000 多行构建代码里，找起来慢。

### 测试

没有测试。验证方式是打开标题画面和五个弹窗，看边框、字体、按钮三态是否正常。

## 程序化职业外观

### 能力

按村民的工作建筑换一整套像素外观：衣服和背心用 shader 换色，帽子和工具用代码现画。加一种建筑只改一条配色，不用画贴图。

```gdscript
var prof := VillagerAppearance.get_profile("lumber_camp", "阿木", 0)
VillagerAppearance.apply_to_material(mat, "lumber_camp", "阿木", 0)
sprite.texture = VillagerAppearance.get_hat_texture("lumber_cap", prof["band"])
```

### 入口

- `game/scripts/villager_appearance.gd:490` `get_profile(job_type, villager_name, variant_idx=-1)`
- `game/scripts/villager_appearance.gd:497` `get_job_title(job_type, villager_name)`
- `game/scripts/villager_appearance.gd:509` `apply_to_material(mat, job_type, villager_name, variant_idx=-1)`
- `game/scripts/villager_appearance.gd:518` `get_hat_texture(hat_style, band_col)`
- `game/scripts/villager_appearance.gd:527` `get_tool_texture(tool_id)`
- `game/scripts/villager.gd:159` `assign_job(bid, btype)`
- `game/scripts/game_controller.gd:773` `_sync_villager_jobs()`

### 怎么做的

`BUILDING_PROFESSIONS` 给 34 种建筑各配一套 `shirt`、`vest`、`hat`、`band` 颜色，加帽子式和工具 id。`apply_to_material` 只写 4 个 shader uniform；shader 在片元阶段按亮度和位置判断哪块是衣服、哪块是背心，再把原图颜色重映射到新配色，保留明暗。帽子和工具是 `get_hat_texture` / `get_tool_texture` 第一次调用时逐像素画出来的 `ImageTexture`，按帽式加颜色、或按工具 id 缓存。

### 要一起搬的东西

<!-- repo-docs:auto closure game/scripts/villager_appearance.gd -->
从 `game/scripts/villager_appearance.gd` 出发，要一起搬 1 个文件，共约 795 行：

- `game/scripts/villager_appearance.gd`（入口）

外部包：无
环境变量：无
配置文件名：无
直接测它的测试：没找到
<!-- /repo-docs:auto -->

还要带 `villager.gd` 的 `_setup_visuals`、`_refresh_appearance`、`assign_job`（挂材质和两个叠加层），以及 `game_controller.gd` 的 `_sync_villager_jobs`（决定谁穿哪套）。只搬这个文件，没人调它。

### 和仓库绑在一起的地方

- shader 认的是 `res://assets/sprites/villager_walk_6x5.png` 的配色和版式，换走路图要重写 shader 里的颜色判断。
- `BUILDING_PROFESSIONS` 的键必须和 `BUILDINGS` 的键一致；写错会静默退回拓荒民。
- 帽子位置写死 `Vector2(0, -32)`，工具写死 `Vector2(12, -13)`（`villager.gd:103-110`），换精灵尺寸要调。
- 职业由建筑决定，不写存档；读档后重新分配，可能换人。

### 好在哪、毛病

好处：34 种职业零贴图，靠一张走路图加 shader 和两个小程序化图标；缓存按颜色和工具 id 复用，几十个村民也只画十几张图。毛病：shader 按颜色区间认衣服，换一套美术资源就可能把脸染成衣服色；帽子和工具是代码画的，想精修得改像素循环；职业只是外观，不和 AI 的生产行为挂钩，砍树的伐木工和采浆果的拓荒民动作一样。

### 测试

没有测试。验证方式：无界面启动确认 shader 能编译，再进游戏建一座伐木场，看村民名字前是否出现「伐木工·」、帽子和工具是否变化。

## 待核实

- 五个能力的「要一起搬的东西」由脚本按静态引用列出，GDScript 的 `preload` 和自动加载名不在解析范围，手动补的文件是我读代码列的。
- 没有把任何一个能力真正搬到别的仓库验证过。

## 相关文档

- [文档首页](README.md)
- [整体结构、数据和配置](01-architecture.md)
- [模块和接口手册](03-modules.md)
