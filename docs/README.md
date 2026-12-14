# 文档首页

当前代码先看[控制器拆分地图](architecture/current.md)。接后续开发看[第二阶段任务卡和工单](workorders/next/README.md)。

想看玩法方向，读[六轮策划讨论](design/README.md)。要分派开发，读[15 张任务卡与 70 张工单](workorders/README.md)。下面的代码说明按原提交记录。

改村民、地图、界面或经济模拟前，先查[本机流畅度与实测记录](performance.md)。

规划后续开发，读[目标架构与迁移设计](architecture/README.md)、[可替换的大模型接口](architecture/ai.md)和[30 项架构任务与 18 项模型任务](architecture/roadmap.md)。这些是设计稿。下方旧版代码说明单独保留。

> 代码说明对应提交 `745cce3`（2026-12-13）。初次接手项目时，可以从这里了解玩法、阅读顺序和源码位置。

这是《像素边境小镇》的代码文档。它是一款 Godot 4 单机像素经营加塔防游戏：带四个村民在无尽边境开荒，种四季作物、接商队订单、升爵位、建塔防兽潮。这份首页给全貌和能力边界；要动手改代码，按下面的文档地图往后读。

## 项目一览

游戏用 Godot 4 和 GDScript 写成，单机运行。标准局有 4 名村民、52 木材、36 石料和 42 金币。旧版首页写的 40 金币是变量初值。新局由 `_start_fresh_settlement` 重新赋值。玩家靠采集、加工、税收和订单发展小镇，同时抵御兽潮。工程入口在 `game/project.godot`。

最短的验证命令（无界面跑 5 帧，看脚本能不能编译、主场景能不能起）：

```bash
godot --headless --path game --quit-after 5
```

已运行。输出 `Godot Engine v4.8.stable.official`，退出码 1，带两条 `ObjectDB instances were leaked` / `resources still in use` 告警，没有脚本错误。要看画面用 `godot --path game`（没有运行，需要图形会话）。

产物：`user://pillowfort_storage.json` 是存档（运行时生成），`game/.godot/` 是导入缓存（不进版本库）。最重要的三个文件是 `game/scripts/game_controller.gd`（全部状态和每帧逻辑）、`game/scripts/game_data.gd`（所有数值表）、`game/scripts/villager.gd`（村民 AI）。

## 能做什么、不能做什么

| 能力 | 能不能用 | 代码位置和说明 |
| --- | --- | --- |
| 单人经营：采集、加工链、税收、幸福度 | 能用 | `game_controller.gd` 的 `_tick_buildings`、`_tick_taxes`、`_tick_happiness` |
| 四季与作物：春夏秋冬、6 种季节作物、灌溉 | 能用 | `game_data.gd` 的 `SEASONS`、`SEASONAL_CROPS`，`_recompute_irrigation` |
| 塔防：5 种敌人、4 类塔、城墙批量建造 | 能用 | `_build_wave_plan`、`_get_wall_mask`、`wall_visual.gd` |
| 三档难度 | 能用 | `DIFFICULTIES`，标题画面可选，开局读 `start_bonus` |
| 存档与继续 | 能用（桌面端） | `storage.gd` 写 `user://pillowfort_storage.json`，每 15 秒自动存 |
| 商队、探险、爵位、镇民羁绊 | 能用 | `_tick_caravan`、`_launch_expedition`、`promote_noble_rank`、`give_gift_to_villager` |
| 村民职业外观：按工作建筑换装、换帽子和工具 | 能用 | `villager_appearance.gd`、`_sync_villager_jobs`、`assign_job` |
| 音效与 BGM | 能用 | `SfxManager.play_sfx`，10 个音效加 1 首 BGM |
| 触屏虚拟手柄 | 代码在但默认不用 | `gamepad.gd` 的 `set_controls` 全仓库没有调用，Web 端覆盖层不会出现 |
| 最高分记录 | 不能 | `game_data.gd:7` 的 `BEST_KEY` 只有声明，没有读写 |
| 多人或联网 | 不能 | 没有任何网络代码，`enemies`、`buildings` 都是本机内存 |
| 自定义按键 | 不能 | 只有四个 `cam_*` 动作在输入映射里，其余键写死在 `_unhandled_input` |
| 自动测试或 CI | 不能 | 没有测试目录，没有 `gdunit`，没有 CI 配置 |

**最容易误以为能做的是触屏手柄和最高分**：`project.godot` 里写着 `mobile_ready=true`，`gamepad.gd` 也有完整的 `set_controls` 接口，但这个函数从没被调用；`BEST_KEY` 这个名字也容易让人以为有排行榜。

## 核心概念

| 概念 | 通俗解释 | 源码出处 |
| --- | --- | --- |
| 自动加载单例 | 四个全局对象，切场景不销毁。`GameData` 放数值表，`SfxManager` 放音效，`PillowfortStorage` 管存档，`PillowfortGamepad` 管 Web 手柄 | `project.godot:10-15` |
| `chunks` | 一张地图分成 12×12 格的块，键是块坐标，值是 144 个地形编号。只存种子，走哪生成哪 | `game_controller.gd:132`、`_generate_chunk` |
| `occupancy` | 一张「这个格子有没有东西」的表：正数是建筑 id，负数是资源 id | `game_controller.gd:133` |
| 领地圆 | 能建造的范围，初始半径 385 像素，建界碑或升爵位会变大；圆外是雾，不能建 | `territory_zones`、`is_cell_unlocked` |
| 职业外观 | 村民在哪座建筑上班，就穿哪套配色、戴哪顶帽子。只改外观和名字前缀，不改数值 | `BUILDING_PROFESSIONS`、`_sync_villager_jobs` |
| 河流与池塘 | 地形 1 既包括按 42 格排布的主河，也包括 24 格宏块里随机放的池塘，都不能建造 | `_is_river_cell`、`_is_pond_cell` |
| 波次计划 | 一份兵种清单，含种类、出场延迟、血量倍率、伤害倍率。前 4 波手写，第 5 波起按公式生成 | `_build_wave_plan`、`upcoming_wave_plan` |
| `morale` | 就是界面上的「幸福度」，0~100。它同时决定工作速度、税收和能否晋升爵位 | `game_controller.gd:44`、`get_happiness_work_mult` |
| 季节作物 | 6 种作物各自适配的季节，非应季减产，冬季某些作物直接停产 | `SEASONAL_CROPS`、`is_crop_suited_for_season` |
| 羁绊 | 和村民的好感度，100 点一颗心，最多 5 颗。每颗心加 6% 移速和 5% 采集暴击 | `villager.gd:133-149` |
| 声望 | 晋升爵位的分数，由人口、建筑、幸福、守城、订单五项相加 | `get_prestige_breakdown` |
| 存档键 | 固定字符串 `frontier_town_save_v2`，桌面端存在一个 JSON 文件的顶层 | `game_data.gd:6`、`storage.gd:15` |

## 一张图看懂

```mermaid
flowchart LR
    T["title_screen.gd<br/>难度 + 查存档"] --> M["main.tscn<br/>game_controller.gd"]
    M --> D["GameData<br/>数值表"]
    M --> E["Entities<br/>村民（含职业外观）/ 英雄 / 卫兵 / 敌人"]
    M --> R["WorldRenderer + Effects<br/>地形 / 雾 / 天气"]
    M --> U["HUD + 五个弹窗"]
    E -->|读写资源与查询| M
    R -.每帧回读状态.-> M
    M --> S["storage.gd<br/>user://pillowfort_storage.json"]
```

从标题画面选难度、查有没有存档，切到主场景。`game_controller.gd` 是唯一的中心：它生成地图、持有资源和建筑、每帧驱动模拟，再把状态分给三块——实体自己跑 AI 但回来调控制器，渲染层只读不写，界面层点按钮调控制器。数值和按钮文字从自动加载的 `GameData` 取，存档由控制器攒好一个字典，交给 `storage.gd` 写文件。标题画面的难度按钮和主场景的 HUD 都走 `UITheme`。

## 文档地图

| 文档 | 什么时候读 | 主要内容 |
| --- | --- | --- |
| [01-architecture.md](01-architecture.md) | 第一次读代码，想知道东西放在哪 | 分层图、目录注释、五类核心数据结构的字段表、配置表、没接线的功能 |
| [02-pipeline.md](02-pipeline.md) | 要改玩法节奏、查某个数值是谁改的 | 从标题画面到存档的六个阶段、村民任务链、生产与敌袭流程、一个采集例子 |
| [03-modules.md](03-modules.md) | 要改某个脚本、查方法签名和默认值 | 14 个模块的职责、构造方式、方法表、和直觉不符的地方 |
| [04-running.md](04-running.md) | 要把工程跑起来、加第一个功能 | 环境、命令（标了跑没跑）、没有测试怎么验证、加建筑的六步 |
| [05-troubleshooting.md](05-troubleshooting.md) | 报错、按钮不可点、建造失败 | 八类现象的定位表、九个具体问题、七条反直觉行为 |
| [10-capabilities.md](10-capabilities.md) | 想把某块能力搬到别的项目 | 五个能力的入口、依赖、绑定点和毛病 |

## 零上下文 AI 的阅读顺序

1. 先读这份首页的「能做什么、不能做什么」，确认你要改的功能真的存在，避免设计出依赖 `set_controls` 或 `BEST_KEY` 的方案。
2. 再读 [01-architecture.md](01-architecture.md) 的「核心数据结构」，记住 `buildings`、`occupancy`、`chunks`、存档字典的键名，后面所有文档都用这些名字。
3. 然后读 [02-pipeline.md](02-pipeline.md)，跟一遍一帧里 `_process` 调了哪些 `_tick_*`，知道改数值该落在哪个函数。
4. 动手前查 [03-modules.md](03-modules.md) 对应模块的方法表和「和直觉不符」，尤其是弹窗刷新早退和资源上限。
5. 最后按 [04-running.md](04-running.md) 跑一次无界面启动，确认改动没把编译搞坏。
6. 遇到报错去 [05-troubleshooting.md](05-troubleshooting.md)，先看是不是 `--check-only` 的假错或 `KEY_B` 冲突。

## 代码核验小抄

- 入口场景：`game/scenes/title_screen.tscn`，脚本 `game/scripts/title_screen.gd` 的 `_ready` 和 `_on_new_game`。
- 对局入口：`game/scenes/main.tscn`，脚本 `game/scripts/game_controller.gd` 的 `_ready`、`_process`。
- 数值表：`game/scripts/game_data.gd` 的 `BUILDINGS`、`TECHNOLOGIES`、`ENEMY_DEFS`、`NOBLE_RANKS`。
- 数据结构：`game_controller.gd` 的 `buildings`、`resource_nodes`、`occupancy`、`chunks`；存档在 `_build_save_dict` 和 `_hydrate_from_save`。
- 村民状态机：`game/scripts/villager.gd` 的 `enum State`、`_tick_needs`、`_tick_ai`、`_pick_next_task`。
- 渲染：`game/scripts/world_renderer.gd` 的 `_bake_terrain_chunk`、`_bake_fog_chunk`、`_draw`。
- 存档：`game/pillowfort/storage.gd` 的 `get_value`、`set_value`、`on_auto_save`。
- 配置：`game/project.godot` 的 `[application]`、`[autoload]`、`[display]`、`[input]`。

## 阅读约定

路径都相对仓库根目录，代码块第一行如果是路径也照这个约定。代码里的历史命名照原样写，例如幸福度变量叫 `morale`、界面上的「幸」是它的缩写、`Pillowfort*` 是引擎宿主的前缀、`ballista` 实际是迫击炮塔、`watchtower` 是箭塔。文档里说「默认不用」指代码在但主流程不调用，说「未核实」指只从代码推断、没有实机跑过。

这份文档按「中」规模写七份：脚本摸底只认 Python 和 JS，把 GDScript 算成 0 个模块，所以它按 1.5 万行建议「小」。这里选「中」，因为 `game_controller.gd` 有 6998 行、五个弹窗各 400~600 行，合成三份会查不动。

## 文档对应的版本和更新办法

<!-- repo-docs:auto repo-info -->
| 项 | 值 |
| --- | --- |
| 仓库编号 | `ZhangCurosr--PixelTown` |
| 远端地址 | `git@github.com:ZhangCurosr/PixelTown.git` |
| 代码说明对应的提交 | `745cce3`（2026-12-13） |
| 文件数 | 328 |
| 语言 | Markdown 3739 行 |
<!-- /repo-docs:auto -->

代码改了以后，运行 repo-docs 的 `docdoc.py update-plan` 拿到要改的清单，改完依次跑 `refresh`、`stamp`、`check`。

## 待核实

- 写文档期间仓库被另一个进程连续提交并重写历史（`7103c01` → `51695d1` → `745cce3`），文档按 `745cce3` 的工作区写；少数行号可能已随之后的改动漂移，名字和数值都按代码核对过。
- 提交 `51695d1` 里 `_sync_villager_jobs` 有一整段重复粘贴，导致 `game_controller.gd` 编译失败（`Parse Error: There is already a variable named "alive"`）。重复块已在 `745cce3` 删掉，无界面启动通过。
- 界面和实机玩法没有在图形环境跑过，只验证了无界面启动。

## 相关文档

- [整体结构、数据和配置](01-architecture.md)
- [主要流程和数据流](02-pipeline.md)
- [模块和接口手册](03-modules.md)
- [运行和开发](04-running.md)
- [排错和坑](05-troubleshooting.md)
- [能力清单和移植说明](10-capabilities.md)
