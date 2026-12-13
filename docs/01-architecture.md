# 整体结构、数据和配置

> 基于提交：`745cce3`（2026-12-13）。读者：要读懂或修改代码的人（和 AI）。读完能回答：分几层、每层有哪些文件、核心数据长什么样、配置怎么生效、哪些功能在代码里但没接上。

这是一款 Godot 4 单机像素经营加塔防游戏。这份文档讲代码分成哪几层、状态存在哪里、哪些常量决定玩法。第一次打开仓库、准备加建筑或改数值时先读它；具体函数签名在 [03-modules.md](03-modules.md)，一局的执行顺序在 [02-pipeline.md](02-pipeline.md)。

## 全景图

```mermaid
flowchart TB
    subgraph 数据表
        GD["game_data.gd<br/>BUILDINGS / TECHNOLOGIES / ENEMY_DEFS / NOBLE_RANKS"]
    end
    subgraph 控制器
        GC["game_controller.gd<br/>resources / buildings / occupancy / chunks / enemies"]
    end
    subgraph 实体
        V["villager.gd<br/>State 状态机 + 职业外观"]
        VA["villager_appearance.gd<br/>调色板 / 帽子 / 工具"]
        HG["hero.gd / guard.gd"]
        W["wildlife.gd"]
        C["pushcart.gd"]
    end
    subgraph 渲染
        R["world_renderer.gd<br/>地形 / 雾 / 建造预览"]
        O["world_overlay.gd<br/>天气 / 光束 / 弹道"]
        WV["wall_visual.gd<br/>城墙位掩码"]
    end
    subgraph 界面
        HUD["_build_hud 代码建 HUD"]
        M["五个 modal 类"]
        T["title_screen.gd"]
    end
    subgraph 基础设施
        S["storage.gd"]
        SFX["sfx_manager.gd"]
    end
    GD --> GC
    GC --> V
    GC --> HG
    GC --> W
    GC --> C
    V -->|读 controller 字段| GC
    V --> VA
    HG -->|读 controller 字段| GC
    W -->|find_nearest_guard| GC
    R -.每帧读字段.-> GC
    O -.每帧读字段.-> GC
    GC --> WV
    M -->|调方法| GC
    T --> GD
    HUD --> GC
    S --> GD
```

分法是「谁持有状态」：`game_controller.gd` 单独持有全部可写状态，其余脚本要么从 `GameData` 读静态表，要么拿着 `controller` 引用回读。实体脚本自己跑 `_process`，但它们改资源、扣耐久都调控制器的方法，不直接改字典。渲染层是只读的，每帧比对控制器字段决定要不要重画，控制器不主动通知它。

**关键理解**：`game_data.gd` 是自动加载单例，只放 `const` 表和几个查表函数，没有一局游戏的状态；改表不会影响已经开工的局面，只影响之后新建的实体。`entities` 和 `world_renderer` 的绘制顺序不是靠 `z_index` 排的，而是靠 `main.tscn` 里 `Entities` 的 `y_sort_enabled` 和 `WorldRenderer` 的 `z_index=-100` 分层。

## 目录和文件

<!-- repo-docs:auto tree -->
```
art_tests/  # 5 个文件，0 行
  villager_forms_v1/  # 5 个文件，0 行
docs/  # 13 个文件，3356 行
game/  # 307 个文件，22578 行
  assets/  # 256 个文件，5144 行
  pillowfort/  # 4 个文件，383 行
  scenes/  # 7 个文件，305 行
  scripts/  # 38 个文件，16399 行
.gitignore
ART_STYLE_GUIDE.md
README.md
```
<!-- /repo-docs:auto -->

```
game/
├── project.godot              # 主场景、四个 autoload、分辨率、输入映射
├── scenes/
│   ├── title_screen.tscn      # 标题画面，挂 title_screen.gd
│   ├── main.tscn              # 对局场景：Main / WorldRenderer / Entities / Effects
│   └── entities/              # 五个薄场景，只摆 Shadow 与 Sprite2D 等空壳节点
│       ├── villager.tscn      # 挂 villager.gd
│       ├── hero.tscn          # 挂 hero.gd
│       ├── guard.tscn         # 挂 guard.gd
│       ├── wildlife.tscn      # 挂 wildlife.gd
│       └── pushcart.tscn      # 挂 pushcart.gd
├── scripts/
│   ├── game_controller.gd     # 7369 行：全部状态、每帧 tick、HUD 与弹窗构建
│   ├── game_data.gd           # 1847 行：建筑 / 科技 / 敌人 / 爵位 / 行情等 const 表
│   ├── villager.gd            # 856 行：13 个状态的村民 AI、需求与职业外观
│   ├── villager_appearance.gd # 795 行：职业调色板、帽子与工具图标，全部现画
│   ├── hero.gd / guard.gd     # 267 / 187 行：自动索敌与巡逻
│   ├── wildlife.gd            # 286 行：敌人索敌、护甲、减速与眩晕
│   ├── pushcart.gd            # 70 行：工坊推车的往返搬运
│   ├── world_renderer.gd      # 774 行：地形与雾的烘焙、河岸细节、建造预览
│   ├── world_overlay.gd       # 306 行：天气、灯光、光束、弹道、爱心
│   ├── wall_visual.gd         # 224 行：按 4 位邻居掩码画城墙
│   ├── ui_theme.gd            # 416 行：StyleBox 与按钮样式
│   ├── title_screen.gd        # 152 行：难度选择、存档检查、切场景
│   ├── sfx_manager.gd         # 90 行：音效表与 BGM
│   ├── *_modal.gd             # 科技树 / 英雄驻军 / 田园 / 爵位 / 商队集市
│   └── ...
├── pillowfort/
│   ├── storage.gd             # 306 行：桌面 JSON 存档与 Web 桥接
│   └── gamepad.gd             # 71 行：Web 手柄桥接
├── assets/
│   ├── sprites/               # 建筑 35 张（含未用的 bld_fountain.png）、图标 26 张
│   ├── backgrounds/           # tile_grass.png 草地底图、title_bg.png
│   ├── fonts/                 # Noto Sans / Silkscreen，default_font.tres 把全局字体定成它
│   └── audio/                 # 1 首 BGM、10 个 sfx_*.wav
└── LICENSES.txt
```

`scenes/entities/*.tscn` 只放三个到五个空节点，贴图和血条都由脚本 `_ready` 或 `setup` 挂上去。改实体外观先看脚本，不要先改场景。`docs/` 是本套文档，`ART_STYLE_GUIDE.md` 是美术基准，两者都不参与运行。

## 分层和依赖

<!-- repo-docs:auto deps -->
```mermaid
flowchart LR
```

箭头 A → B 表示 A 引用了 B，线上的数字是引用的次数。由脚本按静态引用生成。
<!-- /repo-docs:auto -->

<!-- repo-docs:auto modules -->
| 模块 | 代码行数 | 被几个模块引用 | `TODO`/`FIXME` |
| --- | --- | --- | --- |
<!-- /repo-docs:auto -->

脚本摸不出 GDScript 的引用关系，下表是人工读 import 和调用整理出来的方向。

| 从 | 依赖 | 依赖方式 | 改它会影响谁 |
| --- | --- | --- | --- |
| `game_controller.gd` | `GameData`、`SfxManager`、`PillowfortStorage`、`PillowfortGamepad` | 全局名直接调 | 四个单例改接口，控制器全部编译不过 |
| `game_controller.gd` | 五个 `*_modal.gd`、`ui_theme.gd`、`wall_visual.gd` | `preload` 或全局类名 | 改 `build()` 签名要同步改 `_build_hud` |
| `villager.gd`、`hero.gd`、`guard.gd`、`wildlife.gd`、`pushcart.gd` | 控制器的方法与字段 | `controller` 引用，鸭子类型 | 改控制器里任何 `find_*` / `add_resource` 都要看这五个文件 |
| `villager.gd` | `villager_appearance.gd` | 全局类名调静态方法 | 调色板加一套职业，村民名字前缀和服装一起变 |
| `world_renderer.gd`、`world_overlay.gd` | 控制器的字段与 `get_*` | 每帧回读 | 改字段名会让渲染层静默失效（`get` 取不到就是 null） |
| `game_data.gd` ↔ `PillowfortStorage` | `check_has_save` 里 `await PillowfortStorage.get_value` | 全局名 | 存储接口变化只坏标题画面的继续按钮 |
| `title_screen.gd` | `GameData`、`UITheme`、`SfxManager` | 全局名 | 难度表加一档，标题画面自动多一个按钮 |

三条后果值得记住。第一，控制器和实体之间没有接口类，只有约定：实体调用 `controller.find_priority_enemy`、`controller.add_resource` 这类方法，名字拼错要到运行时报错。第二，`game_data.gd` 依赖 `PillowfortStorage`，所以单独对它跑 `--check-only` 会报 `Identifier not found: PillowfortStorage`，这是自动加载只在运行时注册造成的假错。第三，渲染层和控制器的耦合是单向读取，改 `buildings` 字典的键名不会报错，只会让某层画不出来。

## 核心数据结构

### 建筑字典 buildings（`game_controller.gd:1534`）

一局里每座建筑是 `buildings[id]` 的一个字典，`id` 来自自增的 `next_entity_id`。`occupancy[cell]` 存同一个正数，用来做格子占用判断。

| 字段 | 类型和默认值 | 含义和来源 |
| --- | --- | --- |
| `id` | `int` | 自增主键，`_spawn_building` 分配 |
| `type` | `String` | `GameData.BUILDINGS` 的键，例如 `farm`、`watchtower` |
| `level` | `int`，1 | 建筑等级，`clampi(init_level, 1, 3)` |
| `cell` | `Vector2i` | 格子坐标，`occupancy` 的键 |
| `world_pos` | `Vector2` | 格心世界坐标，`_cell_to_world` 算出 |
| `hp` / `max_hp` | `float` | 初始 `max_hp * (1+(lv-1)*0.55)`，有 `tech_masonry` 再乘 1.30 |
| `on_fire` | `bool`，false | 起火标记，`ignite_building` 置真 |
| `prod_timer` | `float`，0.0 | 生产或开火倒计时 |
| `target_mode` | `int`，0 | 塔的集火策略：0 最近、1 重甲、2 攻城 |
| `crop_id` | `String`，本季默认作物 | 只有农田用，`set_farm_crop` 改 |
| `auto_crop` | `bool`，true | 换季时是否自动改种 |
| `is_irrigated` | `bool`，false | 洒水器覆盖结果，`_recompute_irrigation` 写 |
| `status_note` | `String` | 检视面板那一行文字，`_tick_buildings` 每轮覆盖 |
| `node` / `sprite` / `flame` / `hp_bg` / `hp_fill` / `lv_label` / `crop_badge` / `wall_visual` | `Node` 或 `null` | 指向场景里的显示对象，删建筑时一起释放 |

`max_hp` 的计算写在 `_spawn_building` 和 `_upgrade_selected_building` 两处，升级时要按新等级重算再回满血（`game_controller.gd:1981-1983`）。改公式要同时改这两处，漏一处会出现升级后血量不变。

### 资源节点字典 resource_nodes（`game_controller.gd:1405`）

| 字段 | 类型和默认值 | 含义和来源 |
| --- | --- | --- |
| `id` | `int` | 自增主键，与建筑的 id 共用 `next_entity_id` |
| `type` | `String` | `wood`、`stone`、`ore`、`gold_ore`、`crystal`、`berry` |
| `cell` / `chunk` / `world_pos` | `Vector2i`、`Vector2i`、`Vector2` | 格子、所在区块、格心坐标 |
| `amount` / `max_amount` | `int` | 剩余量与初始量，木 22~34、铁 22~34、金 20~32、晶石 24~36、浆果 16~26 |
| `priority` | `bool`，false | 点一下资源点切换，优先节点在寻路时有 1,960,000 的平方距离折扣 |
| `node` / `sprite` / `prio_label` | `Node` 或 `null` | 可见时挂上的 Sprite2D 与「★优先」标签 |

`occupancy[cell]` 存 `-id` 表示资源。采空后三个字典一起删，漏删会让格子永远不可建（`game_controller.gd:3744-3752`）。

### 区块与占用 chunks / occupancy（`game_controller.gd:132`）

`chunks` 的键是 `Vector2i` 区块坐标，值是长度 144 的 `PackedInt32Array`，按 `ly*12+lx` 存地形编号。`occupancy` 的键是格子坐标，正值是建筑 id，负值是资源节点 id。

```gdscript
# 地形编号（_compute_terrain_type 的返回值）
0 草甸/森林   1 河流   2 岩石高地
3 城镇泥地    4 晶石遗迹   5 焦岩荒原
```

地形不写进存档，读档时用 `world_seed` 重算；资源、建筑、村民才进存档。所以改噪声频率或阈值会让旧存档的村庄落在新地形上，可能压河或压山。

### 存档字典（`game_controller.gd:5269`）

| 键 | 类型 | 谁读 |
| --- | --- | --- |
| `schemaVersion` | `int`，7 | 只写不读，目前没有版本迁移分支 |
| `world_seed` | `int` | `_hydrate_from_save` 重建噪声 |
| `difficulty` | `int` | 覆盖 `GameData.selected_difficulty` |
| `resources` / `specialty_crops` | `Dictionary` | 按现有键逐个取回，缺的保留初始值 |
| `buildings` | `Array[Dictionary]` | 每项含 `type`、`level`、`cx`、`cy`、`hp`、`target_mode` 六个键，农田多两个作物键（运行时生成） |
| `villagers_data` | `Array[Dictionary]` | 每项含名字、性格、好感和今日送礼次数四个键（运行时生成） |
| `caravan_orders` / `market_*` | `Array` / `Dictionary` | 商队订单与行情倍率 |
| `hero_*` / `garrison_*` / `guard_gear_tier` | `int` | 英雄等级、经验、装备档位 |
| `researched_techs` / `active_research` | `Dictionary` | 科技进度，未知 id 会被丢掉 |

存档共 40 个顶层键。没存的运行时状态包括 `day_progress`、`next_wave_timer`、天气粒子、正在跑的探险、英雄与村民坐标、地图上采过的资源。

### 波次计划（`game_controller.gd:3693`）

`_build_wave_plan` 返回的字典直接塞进 `upcoming_wave_plan`，预警和出兵都读它。

| 字段 | 类型 | 含义 |
| --- | --- | --- |
| `wave` / `title` / `summary` | `int` / `String` / `String` | 波号、标题、`霜狼×3 野猪×2` 这样的摘要 |
| `hp_scale` / `dmg_scale` | `float` | 血量与伤害倍率，伤害涨得比血量慢 |
| `units` | `Array[Dictionary]` | 每只含种类、延迟、是否侧翼、是否精英四个键（运行时生成） |
| `has_flank` | `bool` | 是否从两个方向夹击 |
| `is_night` / `is_seasonal` | `bool` | 夜间与季节性加成的标记 |

## 配置

| 配置项 | 来源和默认值 | 用途 |
| --- | --- | --- |
| 启动场景 | `project.godot:7` 的主场景键，值是 `res://scenes/title_screen.tscn` | 启动先到标题画面 |
| 四个 `autoload` | `project.godot:10-15` | `PillowfortGamepad`、`PillowfortStorage`、`GameData`、`SfxManager` |
| 窗口 | `project.godot:19-22`，1280×720，`canvas_items` + `expand` | 缩放方式，放大窗口看到更多地图 |
| 全局字体 | `project.godot:26`，`res://assets/fonts/default_font.tres` | 中文显示，去掉会变方框 |
| 渲染 | `project.godot:67-71`，`gl_compatibility`，`default_texture_filter=0` | 像素风最近邻采样 |
| 引擎版本 | `project.godot:64-65`，`godot_version="4.5.2-stable"`、`mobile_ready=true` | 出包目标，实际用 4.8 也能跑 |
| `TILE_SIZE` / `CHUNK_SIZE` | `game_data.gd:3-4`，48 / 12 | 一格 48 像素、一块 12×12 格 |
| `SECONDS_PER_DAY` / `DAYS_PER_SEASON` | `game_controller.gd:59-60`，28 / 5 | 一季 140 秒，一年 560 秒 |
| `SAVE_KEY` / `BEST_KEY` | `game_data.gd:6-7` | 存档键 `frontier_town_save_v2`；`BEST_KEY` 没用上 |
| `selected_difficulty` | `game_data.gd:11`，1 | 0 休闲、1 标准、2 严酷，标题画面可改 |
| 自动存档间隔 | `game_controller.gd:4945-4949`，`intervalMs: 15000` | 15 秒一存；`storage.gd` 自己的默认是 10000 |
| 输入映射 | `project.godot:35-60` | 只有 `cam_up` / `cam_down` / `cam_left` / `cam_right` 四个动作，其余键写死在 `_unhandled_input` |
| 难度倍率 | `game_data.gd:13-41` | `drain_mult` / `raid_mult` / `disaster_mult` / `start_bonus` 四组数 |

这些值都写死在代码里，没有外部配置文件。换分辨率、改一天多长、调难度都要改源码再重跑。存档位置不可配：桌面端固定 `user://pillowfort_storage.json`（`storage.gd:15`），Web 端固定桥接名 `pillowfortGodotBridge`（`storage.gd:14`）。

## 存在但未接线

| 东西 | 在哪 | 为什么说没接上 |
| --- | --- | --- |
| 最佳记录键 | `game_data.gd:7` `BEST_KEY` | 全仓库只有声明，没有任何读写；结束界面不记最高分 |
| 喷泉贴图 | `game/assets/sprites/bld_fountain.png` | 没有任何 `BUILDINGS` 条目或脚本引用它 |
| 村民立绘 | `game/assets/sprites/villager.png` | 村民实际用 `game/assets/sprites/villager_walk_6x5.png`，这张静态图没人读 |
| 英雄按钮 | `game_controller.gd:233` `hero_btn` | 声明了、`_refresh_hud` 里判空后改文字，但 `_build_hud` 从没创建它，永远走 null 分支（6131 行显式置 null） |
| 田园面板第 2 个 tab 的快捷键 | `game_controller.gd:1767` | `KEY_B` 在 1754 行已经先命中建造抽屉，第二段 `KEY_B → _open_pastoral_modal(1)` 走不到；委托 tab 还能点按钮打开 |
| 村民预警冷却 | `villager.gd:56` `_warn_cooldown` | 只在 307-308 行递减，没有任何地方把它设成非零 |
| 庇护所名字 | `villager.gd:49` `shelter_name` | 只在逃跑和庆典里写入或清空，没有任何读取 |
| 庆典默认时长 | `villager.gd:170` 的 `duration = 8.0` | 唯一调用点 `_trigger_campfire_celebration` 显式传 6.5，默认值用不到 |

## 关键的设计取舍

1. **地形只存种子，不存格子**。好处是存档小、地图无限；代价是改 `_compute_terrain_type` 的阈值会让旧档的村庄站在新地形上，可能落在河里。做地图相关改动前要先接受旧档会变形。
2. **数据表和逻辑分开**。`game_data.gd` 只放 `const`，加一座建筑是加一个字典条目，不用动 `_tick_buildings`。代价是字段没有类型检查，拼错 `produce_type` 要到生产时才看出不对。
3. **渲染层拉状态，控制器不推送**。控制器只改 `territory_version` 这类版本号，渲染层每帧比对后自己重画。好处是控制器不用认识渲染层；代价是忘记递增版本号就会出现「建了界碑但雾不散」。目前 `_mark_territory_dirty` 是唯一递增入口（`game_controller.gd:747-749`）。
4. **村民不参战**。`villager.gd:441` 的注释写明普通村民从不打敌人，威胁一来就躲；防守交给英雄、卫兵和四类塔。这样村民的 AI 简单，代价是玩家必须提前布防，村民不会自救。
5. **HUD 用代码建**。`_build_hud` 有 1000 多行，`.tscn` 里只有两个 Control 场景。好处是主题、字体、布局一处改处处生效；代价是改界面要去 5000 行以后的代码里找。

## 待核实

- 写这份文档时仓库刚经历一轮地形重做和村民外观功能，文档按提交 `51695d1` 的工作区写；`game_controller.gd` 里一段重复粘贴的 `_sync_villager_jobs` 副本导致编译失败，我已删掉重复块并跑通无界面启动。
- 第 2 波起季节性编队的实际手感没有实机核对，数值来自 `_build_wave_plan`。

## 相关文档

- [文档首页](README.md)
- [主要流程和数据流](02-pipeline.md)
- [模块和接口手册](03-modules.md)
