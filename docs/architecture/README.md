# 小镇怎样长期更新 · 架构设计稿

首批拆分见[当前代码地图](current.md)。实际派工按[第二阶段任务卡](../workorders/next/README.md)走。下文保留原讨论的快照与目标。

[文档首页](../README.md) · [代码原貌](../01-architecture.md) · [模型接口与玩法](ai.md) · [48 项任务与验收](roadmap.md) · [本机实测](../performance.md)

**推荐模块化单体。** 一个 Godot 项目、一套离线可玩的世界模拟。按玩法划分数据和写入权限。画面读取模拟结果。大模型只提交建议。先用政策系统走完一次迁移，再沿用验证过的做法。目录、接口和预算都属于提案。

判断设计是否管用，可以试三件事。添加水稻，只改作物数据和图。换聊天模型，只改服务配置或适配器。玩家更新游戏后，原来的家谱、股份和镇志仍能读。每次派工记录改了几个模块、改了哪些公共入口、旧档能否继续玩。

## 一、为什么现在拆

|源码快照|`game/scripts/game_controller.gd` 行数|顶层 `func` 数|
|---|---:|---:|
|提交 `a0887e3`|7,369|231|
|讨论时的开发副本|10,342|336|
|归档时工作区，HEAD 为 `b9f9579`|11,703|387|

第二次比第一次多 40.3% 的行、45.5% 的函数。按文本行和行首 `func ` 统计。讨论时主控制器约 399 KB。其余较大的脚本有 `game_data` 56 KB、`world_renderer` 46 KB、`pastoral_modal` 34 KB、`villager` 32 KB、`noble_rank_modal` 27 KB、`villager_appearance` 25 KB。

讨论时，按 `controller.成员名` 去重，村民直接访问 37 项，地图渲染 32 项，世界特效与英雄驻防界面各 24 项，商队市场 15 项，英雄 14 项，田园界面 13 项。统计没覆盖别名、动态调用和间接依赖。ARCH-01 要另建实际引用图。

`choose_town_policy()` 同时初始化、验资格、扣金币、改政策、刷新 HUD 和两个面板、存档、拼提示。加议会时很容易再添一个面板调用。`_process()` 还管镜头、区块、模拟和定时刷新。多个执行者都改同一文件，合并时很难看出谁改了结算顺序。

|路线|开发难度 / 后期维护成本|模拟性能潜力 / 并行开发|取舍|
|---|---|---|---|
|集中式控制器|低 / 很高|中 / 较差|原入口留作迁移桥梁，新增规则另找归属|
|传统面向对象|中 / 中|中 / 一般|适合单个角色的动作。跨行业共享规则时容易长出复杂继承关系|
|全量实体组件系统（ECS）|高 / 较高|高 / 较高|同类数据可批量算。现有节点、存档和调试手段都要重做|
|模块化单体、数据驱动，局部批量计算|中 / 较低|高 / 高|保留 Godot 与 GDScript，逐个迁移。代价是要维护公共接口与兼容入口|

上表是工程判断。四条路线没有做对照跑分。先定位耗时，再决定是否让局部 ECS 或 C++ GDExtension 接手。

## 二、谁可以调用谁

```mermaid
flowchart TD
    View[表现层 · 界面与世界] --> App[操作层 · 指令和查询]
    App --> Clock[模拟核心 · 时间与调度]
    App --> Play[玩法公开入口]
    Play --> Clock
    Play --> Data[内容定义]
    View --> Data
    App --> Ports[存档与模型接口]
    Infra[基础设施 · 存储与网络] --> Ports
    Boot[启动装配] --> App
    Boot --> Infra
```

箭头表示源码引用。启动时 `bootstrap` 把具体存储和模型服务交给对局。调度器按注册顺序调用玩法回调，核心不导入具体玩法。每局创建一套状态，退局时取消请求、解除订阅并释放视图。平行实验各开独立对局，避免共用全局单例。

|六部分|负责的事|边界|
|---|---|---|
|表现|界面、角色、地图、动画、声音|读查询结果，发指令，不写库存|
|操作|对局、指令、查询、跨模块操作|协调一次交易和保存时机，不画图|
|模拟核心|时钟、调度、编号、随机、事件、空间索引|不认识面包房和具体剧情|
|玩法|各自的规则、状态、对外入口|只写自己负责的数据，不拿整个控制器|
|内容|物品、配方、事件、人物、美术、翻译|定义与运行状态分开，同一配方可供多座工坊读|
|基础设施|存档、迁移、日志、性能分析、平台与服务适配|不决定婚姻、价格和政策|

### 目标目录，随需求逐步建立

```text
game/
  app/            bootstrap.gd  game_session.gd  game_commands.gd  game_queries.gd
  core/           clock/ scheduler/ events/ random/ identity/ spatial/
  modules/
    inventory/ buildings/ production/ agriculture/ logistics/
    population/ households/ intelligence/ relationships/
    economy/ finance/ governance/ diplomacy/
    ecology/ geography/ exploration/ technology/ history/ education/
  intelligence/   可替换的语言模型服务，详见 ai.md
  content/        items/ buildings/ recipes/ characters/ species/ companies/
                  events/ quests/ localization/ prompts/
  presentation/   world/ entities/ animation/ effects/ audio/ ui/
  infrastructure/ persistence/ migrations/ diagnostics/ platform/
  assets/ tests/ perf/
tools/            content_validator/ dependency_checker/ balance_simulator/ save_inspector/
docs/             architecture/ design/ workorders/ decisions/
```

`modules/intelligence/` 负责离线智能体，`game/intelligence/` 接模型请求。二者通过操作层交换数据。现有 `scripts/`、`scenes/` 和 `pillowfort/` 逐步接入。迁移时核对场景路径和资源 UID，避免一次搬完整棵目录。

### 一个模块怎样交给另一个人

农业模块可拆为 `agriculture_api.gd`（公开入口）、`_state`（农田与进度）、`_rules`（产量公式）、`_system`（推进时间）、`_events`（播种与收获事实）、`_save`（读写本模块数据）。文件名前缀同为 `agriculture`。小模块可先合并。`tests/` 覆盖生长、收获、存读三类场景。

|入口草案|调用方得到什么|
|---|---|
|`get_crop_status(field_id)`|只读的作物编号、生长进度、缺水状态|
|`can_plant(field_id, crop_id)`|当前能否播种和具体原因，预览不占用种子|
|`plant(field_id, crop_id)`|执行时重查地块和种子，成功后返回播种记录|
|`harvest(field_id)`|返回实际入库量和剩余量，重复请求不能多收一次|
|`get_expected_yield(field_id)`|带天气假设的预估产量，不能提前记入库存|

执行者先约定输入、输出、单位、失败原因、状态归属和稳定编号。查询别泄露可修改的内部字典。农业、人物关系、银行、农业界面、生态可各派一人。公共接口和启动装配由集成人维护。两单都要改同一入口时，先合接口再分派。

## 三、增加内容时改哪里

下面两段是定义格式示意。编号和数值暂定。现有 `bakery` 等编号需有明确映射，不能直接批量改名。

```json
{
  "id": "core:bakery", "name_key": "building.bakery.name",
  "category": "production", "size": [2, 2],
  "construction_cost": {"core:wood": 30, "core:stone": 15},
  "workers": 2, "recipes": ["core:bread", "core:honey_bread"],
  "tags": ["food", "food_production", "commercial", "indoor"]
}
```

```json
{
  "id": "core:honey_bread",
  "inputs": {"core:flour": 2, "core:honey": 1},
  "outputs": {"core:honey_bread": 3},
  "duration_seconds": 12, "required_skill": "baking", "required_level": 2
}
```

物品和配方各有一张编号表。食品补贴查 `food_production` 标签，奶酪、蜂蜜、鱼类加工和巧克力工坊可共用。水稻沿用原生长规则时，只填生长周期、耗水、季节和美术，再补测试。遇到全新的灌溉机制才改农业规则。

建筑、科技、技能可选 JSON 或 Godot Resource。物品、配方和剧情可用 JSON，长对话可用结构化文本。平衡表用 CSV。美术动画用 Resource 和 Scene。复杂计算留在 GDScript。存档独立版本化。加载时统一检查重号、缺图、无效引用、数值范围和翻译键。海洋文明、魔法学院、工业革命、现代金融、东方文明、神话生物等扩展包先走数据注册，暂缓任意脚本模组。

## 四、一次操作怎样改变世界

玩家、教程、自动化测试和本地 AI 走同一入口。外部模型先走[建议校验](ai.md)。查询只读，指令提出请求，事件记录已经发生的事实。

```text
BuildBuilding(操作者, core:bakery, 格坐标 32/48, 请求编号)
  → 核对土地、科技、木材和石材
  → 一次提交占地、建筑编号 1082、木材 −30、石材 −15
  → 返回结果，发布 BuildingCompleted（实际完工时）
  → 界面、成就、历史各自更新，存档由对局安排
```

施工需要时间时先记开工，等施工结束再报完工。跨模块操作先核对全部写入条件，再在同一模拟步骤提交。期间不等待网络。失败时整笔不生效。重发同一请求返回原结果。库存只由库存模块扣一次，界面和统计订阅者不能再扣。事件记编号、发生时间、主体和结果。按阶段依次派发，限制递归，超限留待后续并记录。每帧位置变化直接批量更新。

其他指令包括 `AssignWorker`、`TransferGoods`、`ChoosePolicy`、`PlaceOrder`、`StartResearch`、`AcceptQuest`、`CreateCompany`。`GoodsTransferred` 表示货物已转移。其他事实包括 `WeatherChanged`、`SoilMoistureChanged`、`CropHarvested`、`MarketTradeExecuted`、`CompanyReportPublished`、`ResidentMigrated`、`PolicyChanged`。

**干旱例子**　天气改变土壤水分，农业据实算收成。供应减少后，买卖双方可能推高粮价。企业更新成本，家庭调整消费。投资者读公开报表再改估值。历史与教学模块可回查收成和交易。天气模块不直接写股价。若商人进口补足缺口，价格也可能不涨。

**政策试点**　保留原 `choose_town_policy()` 调用入口，内部委托给新模块。`TownPolicy` 继续验条件。库存执行扣款。政策写入后，面板订阅变化。新旧入口共用同一份状态。失败时切回原入口，沿用旧存档格式。切回前核对没有两个执行者同时结算。

## 五、世界怎样脱离画面运行

`ResidentState` 保存编号、姓名、年龄、职业、家庭、现金、健康、饥饿、记忆、位置与任务。`ResidentSystem` 决定吃饭、工作、路线、工资、关系与经验。`ResidentView` 只显示外观、动作、气泡和声音。镜头移走时可复用节点。人物、货物和未完任务继续存在。

本地智能体依次用感知、需求、性格、记忆、关系筛选信息。效用评分选目标，GOAP 规划复杂步骤，状态机执行动作。结果回到经验和决策解释。商人看行情和风险，企业做资源规划，银行估计信用，动物只需感知和简单行动，文明保留外交与长期目标。详见[居民决策](../design/06-agents.md)。

经济模块负责账本、商品、劳动、企业和统计。金融模块再接银行、交易所、保险、债券和外汇。例子中小雪向河谷面包房买 2 个面包，每个 3 金币。交易 100835 只结算 6 金币一次。家庭支出、企业收入、价格、税收、CPI、教学和历史共读记录。长期明细分段保存，常用统计分期汇总。详见[金融设计](../design/05-finance.md)。

### 时间、顺序与本机预算

现实时间管输入、镜头、加载和界面。模拟时间管移动、生产、需求与天气。日历管工资、季节、年龄和财报。暂停后仍能看报表。远近五级、紧急检查 0.2–0.5 模拟秒、普通决策 1–3 模拟秒、按日或季度结算见[性能文档](../performance.md)。

先保留 `_on_new_day_settled()` 的实际顺序。未来工资、消费和报表分阶段推进。可以跨帧算中间结果，日结完成后再公开。未到账工资不能先消费。存档取最近完整步骤，三倍速跨日不漏账。按地图、天气、居民、经济、剧情分开随机数流，存种子和进度。增加小动物不应改变天气序列。

|60 FPS 初步试算|每帧毫秒|
|---|---:|
|世界绘制与提交|4.00|
|移动与寻路|2.50|
|AI 决策|2.00|
|建筑生产|1.50|
|经济金融|1.50|
|界面|1.00|
|其他|1.00|
|预留|3.17|
|合计|16.67|

CPU、GPU 会并行工作。表中份额只供规划，测量时分别计时。百人三倍速首轮平均 54.28 FPS，人口从 100 降到 76。先查慢帧，再定新增系统预算。千人、万人世界还没有实测依据。

## 六、让玩家能带着老城继续更新

归档时 `_build_extensions_save_dict()` 集中写各模块。`_hydrate_people_state_from_data()` 还会重置节日、政策、家庭、收藏、导演、外交、洞穴和分镇状态。加载顺序可能影响结果，尚未证明发生丢档。`_save_checkpoint()` 没检查 `PillowfortStorage.set_value()` 的返回值。本地写盘与平台异步返回都要检查 `ok` 和 `error`。

迁移初期保留 `GameData.SAVE_KEY`、`schemaVersion` 和 `extensions`。当前写出版本至少为 8，保留读到的更高版本号。每个模块只写自己的子键，未知同级键原样保留。以下仅示意未来模块分版本，不能直接作为当前存档写入。

```json
{
  "schema_version": 9, "game_version": "0.5.0", "world_seed": 123456,
  "modules": {
    "population": {"version": 3, "data": {}},
    "agriculture": {"version": 2, "data": {}},
    "finance": {"version": 1, "data": {}}
  }
}
```

1. 先保留原档副本，检查格式、内容包和各模块版本。遇到无法理解的新格式，停止覆盖原档。
2. 在副本中逐版迁移。例如只把金融从 2 升到 3。缺键补默认值，损坏数据单独报告。旧编号保留映射。
3. 先恢复每个模块自己的数据，再按稳定编号连接家庭、企业、货物和任务。不要保存节点、回调和临时对象编号。
4. 检查引用与余额，成功后再进入对局。加载不发奖、不扣款、不自动回写。写盘失败时提示玩家。后续可加滚动备份、检查器和修复工具。

回归覆盖旧档、新档、未知扩展、迁移失败、写盘失败、连续两次重载和跨模块引用。验证真实退出后继续游戏。只在内存里转一次字典还不够。

## 七、怎样知道架构真的有帮助

检查普通物品和同类建筑能否只加内容。开新界面不改模拟公式。金融更新不改农业内部。经济能无画面运行。各模块无新增循环依赖。主控制器最终只负责启动、连接和对局管理。不要按行数机械拆文件。

长期实验可用 50 组种子，各从 20 人、500 金币开始，模拟 100 年。观察城镇存活、人口、缺粮、企业破产、通胀、贫富差距与生态。另复制同一世界比较税收、教育、贸易保护、自由贸易和生态政策。每次只改一个条件。录像、撤销和历史分支还需记录操作顺序、随机状态、内容版本和已采纳的模型结果。
