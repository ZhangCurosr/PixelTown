# 控制器拆分后，改动应该放在哪里

[设计目标](README.md) · [第二阶段派工台](../workorders/next/README.md) · [本机性能](../performance.md)

入口仍是 `game/scenes/main.tscn`。主场景保留一份状态。先按旧函数名查 `game/scripts/game_controller.gd`，转发语句指向具体文件。新玩法直接建立窄接口，参考 `game/modules/governance/policy_api.gd`。不要给新模块传完整场景。

## 居民计划和进修金

`content/profession_rules.gd` 定义岗位、天赋和熟练度。旧路径保留继承入口。
`modules/population/population_api.gd` 接收居民和空岗快照，返回配对或个人计划。
人口模块只算结果。`scripts/controller/building_index.gd` 先保留手动派工，再分配空岗。

`scripts/controller/resident_life.gd` 负责拨款、学费、经验和退款。
玩家按居民编号查询和拨款。换日先由 `resident_life` 结算进修，再由 `town_economy` 结算工资和面包消费。
`extensions.resident_life` 按居民编号保存余额、累计收支、日期和最近六条记录。
分镇调动保留账户。快进和主场景共用日结，读档不重放收支。

## 企业和面包账本

`game/modules/finance/ledger_api.gd` 是公开入口，`town_economy.gd` 留在模块内部。
纯规则不读写场景、界面和存档文件。`game/scripts/controller/town_economy.gd`
向控制器提供快照和提交。`town_economy` 的换日结算排在 `resident_life` 后。
状态存入 `extensions.town_economy`。工资钱包与进修金独立记账。
旧存档不会自动开办企业。

家庭预留按居民 ID 保存个人设置，默认 0，取值 0、2、4 金，重组家庭不改设置。
全户预留额由同户主镇成人的设置相加，买面包校验仍要求单人能付 2 金。
设置不转账，分镇居民不参加主镇家庭消费。

## 当前结构

|原文件|拆分前 `0f77702`|首轮拆分后|保留内容|
|---|---:|---:|---|
|`game_controller.gd`|11,703 行|1,785 行|387 个原函数签名。`_ready`、`_exit_tree`、`_start_fresh_settlement`、`_process` 保留主体，其余 383 个转发|
|`game_data.gd`|1,848 行|313 行|21 个原函数签名，自动加载、图标缓存、难度、读档暂存和 30 个静态定义别名|

`game/scripts/controller/scene_state.gd` 继承 `Node2D`。原字段、`@onready` 和预加载常量仍属同一个场景实例。抽象回调描述旧代码跨文件要调用的入口，具体函数在主脚本。旧逻辑分布在 `game/scripts/controller/` 的职责脚本里，没有给每个模块新建节点、单例或帧循环。这种拆法减少文件冲突，旧逻辑仍共享大量状态。不要把文件级无环解读为运行时已经完全解耦。

```mermaid
flowchart LR
    Main[main.tscn] --> Facade[game_controller.gd]
    Facade --> Base[controller/scene_state.gd]
    Facade --> Legacy[controller 下各职责脚本]
    Legacy --> Base
    Legacy --> Policy[governance/policy_api.gd]
    OldPolicy[scripts/town_policy.gd] --> Policy
    Policy --> Rules[governance/policy_rules.gd]
    Rules --> Labels[content/icons.gd]
    Data[GameData] --> Tables[content 下的静态表]
```

### `game/scripts/controller/` 文件索引

以下省略 `.gd`。跨文件回调要核对原参数、返回类型和默认值。旧接口由主脚本转发，组内调用可直接调用本文件函数。没有外部调用者的辅助函数只留在职责文件里。

|改什么|先查哪些文件|
|---|---|
|场景字段、常量和跨文件回调|`scene_state`|
|噪声、格坐标、地形、区块生成|`terrain`、`chunks`|
|建筑索引、生成与放置预览|`building_index`、`construction`、`placement`|
|资源贴图、采集与位置查询|`resource_views`、`gathering`、`queries`|
|库存、士气、税率与幸福度|`inventory`、`welfare`|
|居民生成、需求与工作决策、岗位、家庭|`residents`、`resident_simulation`、`assignments`、`families`|
|英雄、驻防、遭遇、灾害和特效|`garrison`、`encounters`、`hazards`、`effects`|
|日历、天气、节日|`calendar`、`weather`、`festivals`|
|生产、产量倍率、灌溉、作物、赠礼和委托|`production`、`assignments`、`farming`、`commissions`|
|研究、爵位、政策和里程碑|`research`、`rank`、`policy`、`milestones`|
|商队、外交、分镇运输|`market`、`diplomacy`、`outpost`|
|远征、遗迹、洞穴和藏品|`expedition`、`landmarks`、`cave`、`museum`|
|道路、桥、邻里和宠物|`surfaces`、`neighborhood`、`pets`|
|每日结算、信箱、导演与存读档|`events`、`director`、`persistence`、`resource_snapshot`|
|快速模拟断点|`sim_checkpoint`（只服务 `perf/fast_sim`）|
|输入、建筑检视与通用弹窗|`input`、`inspector`、`dialogs`|
|HUD 装配、面板、状态区和刷新|`hud_build`、`hud_panels`、`hud_status`、`hud_refresh`|

`resident_simulation` 管镇民需求、工作决策、任务租约和搬运；`residents.tick_residents` 按世界秒统一驱动，`villager.sim_step` 只转发，不持节点。`sim_checkpoint` 只给 `perf/fast_sim` 读写断点，常规存档不经过它。`resource_snapshot` 由 `persistence` 在存读档时调用，只存资源节点与区块生成的差异；尚未生成的区块由 `chunks` 延后应用。

### `game/content/` 静态表

`buildings` 管建筑。`town` 管难度、税率、分类、四季、远征和里程碑。`trade` 管贸易、季节提示、行情和订单。`research` 管分支和科技。`people` 管姓名、关系称号、礼物和特质。`encounters` 管敌人。`garrison` 管英雄与驻防。`icons` 管资源图标。`crops` 管作物。`ranks` 管爵位。仍通过 `GameData.BUILDINGS` 等原名读取。修改数值只改源表，避免两份数据漂移。

### `game/app/` 模型运行时

`game/app/ai_runtime.gd` 读 `user://ai_config.json`，查授权、免费价、额度和功能开关，装可取消的远端适配器；失败回退离线。`game_controller`、田园弹窗和设置弹窗只调它；它只写对话任务的适配器状态，不写世界存档。`game/app/ai_config_store.gd` 只读写这份设备配置。

## 模块交接模板（政策试点与库存示例）

### 1. 政策模块交接记录（`M/governance/`）

- **公开入口与实际签名**（[policy_api.gd](../../game/modules/governance/policy_api.gd)）：
  - 预览只读：`TownPolicy.can_choose_route(policy_state, route_id, rank_idx, cur_day, gold)`、`TownPolicy.can_build_project(policy_state, route_id, resources)`、`TownPolicy.get_route_multiplier(policy_state, route_id)`、`TownPolicy.compute_caravan_gold(base_gold, policy_state)`（[town_policy.gd](../../game/scripts/town_policy.gd)）。预览不扣款、不改状态。
  - 初始化与读档：`Policy.init_fresh_state() -> Dictionary`、`Policy.load_from_extensions(extensions: Dictionary) -> Dictionary`、`Policy.save_to_extensions(state: Dictionary, extensions: Dictionary) -> Dictionary`。
  - 提交命令：`Policy.choose(state, route_id, rank, day, gold, debit: Callable) -> Dictionary`、`Policy.build(state, route_id, resources, debit: Callable) -> Dictionary`。
  - 对局订阅与释放（[policy.gd](../../game/scripts/controller/policy.gd)）：`PolicyOps.subscribe_policy_changed(scene, cb) -> Callable`、`PolicyOps.clear_policy_listeners(scene)`（随 `game_controller.gd::_exit_tree` 及弹窗 `tree_exiting` 自动释放）。通知载荷：`{"route_id": String, "projects": Array, "affected": ["production", "commerce", "scholarship"]}`。
- **状态归属与存档键**：状态归对局实例 `scene.policy_state`（[scene_state.gd](../../game/scripts/controller/scene_state.gd)），模块不持有节点。存档只读写 `extensions.policy`（字段 `route_id`、`chosen_day`、`last_switch_day`、`projects`），写入时保留 `extensions` 下其余未知同级键。读档与新局初始化分开，不依赖 `persistence.gd::_hydrate_people_state_from_data` 顺序。
- **调用方与消费方**：命令入口 `game_controller.gd::choose_town_policy` / `build_policy_project` → `controller/policy.gd` → `policy_api.gd`；订阅刷新方为 [noble_rank_modal.gd](../../game/scripts/noble_rank_modal.gd) 与 [caravan_market_modal.gd](../../game/scripts/caravan_market_modal.gd)；只读倍率消费方在 `assignments.gd::production_factors`（检视面板经 `production_info`）、`market.gd::complete_caravan_order`、`research.gd::get_research_speed_mult`。
- **失败行为**：前置条件不足或 `debit` 回调返回 `false` 时，返回 `{"ok": false, "reason": String}`；`policy_state`、库存、HUD 与已建工程保持原状，不发成功通知、不触发 `_save_checkpoint`。
- **依赖方向**　`controller/policy.gd` 和旧入口 `scripts/town_policy.gd` 都指向 `modules/governance/policy_api.gd`。治理模块内保留一份政策规则。治理模块不引用场景、弹窗或存档脚本。
- **怎么跑测试**：
  ```powershell
  uv run --no-project --with gdtoolkit==4.8.0 python tools/check_dependencies.py
  python tools/run_scenes.py policy people save_compat
  ```
- **旧调用兼容**　[policy.gd](../../game/scripts/controller/policy.gd) 与 [game_controller.gd](../../game/scripts/game_controller.gd) 保留 `choose_town_policy`、`build_policy_project`、`_hydrate_policy_from_data`。`TownPolicy` 继承公开入口。切回旧类名仍会执行同一份规则。

### 2. 第二个示例：库存满仓入库（`C/inventory.gd` → `M/inventory/`）

- **预览 vs 提交**：
  - 预览只读：读取 `scene.resources[rtype]` 与 `scene.resource_cap`，计算可入库量 `space = maxi(0, cap - cur)`（金币 `gold` 与蓝图 `blueprint` 不受上限限制）。预览不写 `resources`、不弹飘字、不播音效。
  - 提交写入：先验后写——扣款项必须全部满足才扣除；入库项按上限截断，并把溢出量 `remaining = amount - received` 返还给调用方决定（例如 `events.gd::_flush_pending_event_rewards` 保留到 `pending_rewards`）。
- **交给表现层的字段**：库存模块只返回结果字典 `{"ok": bool, "rtype": String, "requested": int, "received": int, "remaining": int, "after": int, "cap": int}`；由对局适配器（[inventory.gd](../../game/scripts/controller/inventory.gd)）拿着 `rtype`、`received`、`world_pos` 与 `GameData.get_resource_name(rtype)` 触发 `_spawn_floating_text` 和 `SfxManager.play_sfx`。模块本身不碰节点或音效。
- **测试与回退**：按 `python tools/run_scenes.py policy events outpost` 与无界面单测校验容量边界；回退时只需在 `controller/inventory.gd` 的 `has_enough_resources`、`_consume_resources`、`add_resource` 切回原本地逻辑，保持同一时刻只有一处写入 `scene.resources`。

## 两个实际调用例子

**政策切换**　旧入口 `choose_town_policy` → `controller/policy.gd` → `Policy.choose` 更新 `policy_state` → `scene._refresh_hud()` → `_notify_policy_changed` 刷新打开的订阅面板 → `scene._save_checkpoint()`。失败返回 `ok=false` 与 `reason`，不发通知不写盘。

**生产取工人**　岗位同步后，`assignments.index_workers` 按居民列表顺序选每栋首名有效工人。索引只在当前同步生产遍历内有效，不入档。`production.gd` 的生产遍历开头用 `Assignments.get_production_speed_context(scene)` 取一次士气、庆典、爵位和科技倍率；风车和产出类建筑都调 `Assignments.production_factors` 并传同一份上下文，产出类建筑的计时直接乘 `total_mult`。检视面板调 `production_info`，它复用 `production_factors`，再补 `is_manual`、天赋和熟练度的名称/加成等展示字段；`total_mult` 也由 `production_factors` 返回。未来若在遍历中途重新分配工人，要重建索引或推迟改派。

## 验证命令

从仓库根目录运行。Godot 4.8 在 PATH 中。Python 3.11 以上。依赖检查用 `gdtoolkit` 4.8.0。已有该包可直接跑 `python tools/check_dependencies.py`。也可以让 uv 临时提供依赖。

```powershell
uv run --no-project --with gdtoolkit==4.8.0 python tools/test_dependencies.py
uv run --no-project --with gdtoolkit==4.8.0 python tools/test_check_dependencies.py
uv run --no-project --with gdtoolkit==4.8.0 python tools/check_dependencies.py
python tools/run_scenes.py policy people neighborhood
python tools/run_scenes.py
git diff --check
```

先跑隔离反例，再扫真实项目。检查器读项目、脚本、场景和资源。它查静态引用、缺失路径和文件级环。它还追查通往界面、存储和主控制器的间接引用。跨玩法调用只能走登记的公开入口。文件图和模块图各报首个环，修复后重跑。

`tools/legacy_dependencies.txt` 记录尚未拆开的旧调用。每条记录含规则、源文件、目标和调用语句。相同语句出现两次就占两条。插入空行不影响核对。新增调用、改换目标或借用别处的例外都会报错。迁走一处调用后，移除对应记录。旧控制器通往脚本和场景的登记项只豁免模块环检查。文件环仍会报错。动态路径、运行时信号和界面写入还要人工核查。

政策规则从 `content/icons.gd` 读取资源名称。当前路径为 `policy_api.gd → policy_rules.gd → content/icons.gd`。`GameData.get_resource_name` 仍按原签名转发。新增模块入口时，在 `tools/check_dependencies.py` 的 `PUBLIC_MODULE_ENTRIES` 登记完整路径。仅加 `_api.gd` 后缀无法通过检查。

旧版 88 个输入、214 条边。当前 147 个输入、426 条边。两轮各 22 处未解析。当前逐行核对为 21 处贴图和 1 处音频动态加载。运行时实际路径没有逐一追踪。界面识别目前只覆盖 `presentation/` 与 `_modal.gd`，存储识别针对 `pillowfort/storage.gd`。调用回调、直接写文件、修改共享字典和伪装为公开入口的脚本仍需单查。

测试入口把 `game/` 复制到独立临时目录并改项目名，保留每项日志。首轮导入可能需先生成字体缓存。测试成功需对应完成标记、零退出码、没有未预期错误。建筑图像场景故意模拟基础图缺失，只认通过匹配断言的那一条诊断。引擎退出时的单个资源告警保留在日志。不要把短测当成 Web 端、音频、长局或所有交互的验收。

使用[隔离副本](../workorders/README.md)里的 `$testGame` 再跑下列命令。`profile` 以独立的偏好判断校对资源搜索，原工具引用的 `_res_matches_pref` 在拆分前就已缺失。`RES_CHECK` 要看实际检查数与差异数。各 `PHASE` 可能互相包含，不要相加。

```powershell
godot --headless --path $testGame --fixed-fps 60 res://perf/profile.tscn -- --villagers=96 --buildings=120 --iters=120
```

## 本轮核对记录

2026-12-14，Windows 11、Godot 4.8、Radeon 780M。参考版本 `0f77702`。隔离副本按项目名分开。逐条对照源码，保留 387 个控制器函数签名、21 个数据入口签名和 308 条场景字段与常量声明。

用 GDScript 解析器对照 383 个转发函数与迁出主体。略去 `self`、`scene`、点和逗号后，376 个函数的词元一致。其余 7 个涉及 HUD 装配、两个建筑查询、两项生产计算和两条政策命令。词元对照只能辅助审核搬迁范围。

- 开窗从标题发出新局按钮的 `pressed` 信号，再开关建造抽屉。16 秒后查 `user://pillowfort_storage.json`。两个新进程从标题的继续按钮读回种子 280681、版本 8 和插入的未知扩展键。走的是按钮回调，没模拟鼠标命中。
- 在拆分前后副本用同一随机种子开局，去掉扩展并将版本设为 7，构造旧格式样本。再次写出为 8，再连读两次。比较库存、世界种子、政策、存活天数、人物和事件的三组 JSON 摘要，差异为零。未知扩展值 123 两次都保留。没有拿玩家历史存档试验。
- 政策场景单独跑过静态表迁移、政策拆出、完整拆分、HUD 分段和政策窄接口五个节点。性能工具修复后，百人场景 `RES_CHECK` 320 次、差异 0。建筑阶段单次取样从 5.194 毫秒到 3.120 毫秒。两次都是拆分后副本，不能据此推断整帧提速。
- 全量隔离测试的 15 份日志都有完成标记，合计 718 条 `PASS |`。没有脚本异常或失败断言。建筑缺图反例与 7 份日志的退出资源告警单列。核对测试副本与工作区的 GDScript 内容一致。

### 三倍速开窗复测

两份副本仅把新局的 `randomize()` 换成 `seed(20261214)`。仓库保留随机开局。1280×720，关垂直同步，加 `--fixed-fps 60` 固定模拟步长。按基准场景额外加 40 人和 60 栋，或 96 人和 120 栋。预热 120 帧，每轮取 1,200 帧。两版各跑三轮。下表时间为毫秒，各列分别取中位数，最后一列按轮列出次数。

|镇民 / 建筑|版本|FPS|P95|P99|最慢帧中位数|超过 50 毫秒|
|---|---|---:|---:|---:|---:|---|
|44 / 63|拆分前|133.77|10.806|22.317|141.312|1、1、0|
|44 / 63|拆分后含岗位索引|152.91|9.957|19.864|45.616|0、3、0|
|100 / 123|拆分前|66.76|25.249|48.702|140.327|16、10、9|
|100 / 123|拆分后含岗位索引|79.29|21.756|47.123|75.203|4、9、4|

44 人两项分位数的中位数达标，但拆分后第二轮最慢帧仍有 174.978 毫秒。百人 P95、P99 都超过 16.7、33.3 毫秒的目标。各轮首尾人口相同，未逐帧记录最低人口。节点数有波动，不能把差异全归因于拆分。后续先按 ARCH-05 追查慢帧，长局与正常同步另验。

### 行为变更记录（ARCH-22）

- 旧档缺少 `active_expedition` 时，远征列表为空。新档把未结束的远征写入 `extensions.exploration`，保留 `resident_ids` 和剩余时间。`extensions.history` 保存去重后的发现与历史记录。
