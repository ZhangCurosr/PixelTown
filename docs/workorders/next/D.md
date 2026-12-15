# D · 世界离开界面仍然运转

[共同验收](README.md)。已有 C 下文件保留场景适配职责。新模块只收本单需要的数据和回调。每单都交一个无画面的规则样本，再走一次真实场景。

|单号|交给验收人的最小样本|
|---|---|
|17|一级 `windmill`，各倍率为 1，计时 5 秒再走 1 秒。`food` 从 3 到 0，`flour` 从 0 到 3。只有 2 食物时两项不变，旧计时仍归零。满仓另录原料消耗和经验|
|18|离屏前把工人号、家庭号、工位、携带 4 木材写成一行。交货后库存只加 4，携带归零。再读档走一帧不再增加。关闭其他木材来源|
|19|固定种子 20261214，按真实区块宽度 W 取横坐标 −1、0、W−1、W。对比来回前后格坐标、地形、占用者和剩余资源。空格也记录|
|20|冬季首日比较 `golden_wheat` 和 `frost_radish`。关闭自动换种，确保有空仓。前者计时停住，后者继续。换季通知只发一次|
|21|木材倍率 1、库存 0、金币 16。买一批后木材 15、金币 0。另起快照卖 15 木材得 11 金币。满仓仍扣款是原入口风险，先复现并单列规则决定|
|22|同一发现号重复到达两次。记录地点、历史、待领、已领四项。腾出仓位后领取一次，再载入不能重复发放。缺失的原始进度字段单列|
|23|同一指令表推进 5 天。按日输出稳定编号排序的摘要。忽略界面节点和现实时间。发现差异先报首个不同的日、字段、旧值和新值|

### ARCH-17　建筑和生产

前置 ARCH-15、16。核对 `C/construction.gd`、`production.gd`、`farming.gd`、`assignments.gd`、`neighborhood.gd`。先抽一条小麦到面粉的配方。以建筑实例、时长、季节和加成为输入，返回进度、实际产出和停工原因。适配器渲染徽标，库存走 ARCH-11。

验　工人、邻里、政策三项倍率分别启用再一起启用。面板与真实计时一致。查原料不足、满仓、冬季停产、拆除再建、读档后首帧。跑 `python tools/run_scenes.py people neighborhood policy building_visuals`。

### ARCH-18　居民和家庭

前置 ARCH-15、16。以 `villager.gd`、`C/residents.gd`、`families.gd`、`assignments.gd`、`outpost.gd` 为入口。先分离身份、亲缘、职业、任务和携带物。视图只呈现动作。用稳定居民号连接家庭与工作地，离屏不注销居民。

验　指定一人带 4 木材移出镜头再读档。核对交货一次、亲缘不丢、岗位不重复。离镇和接回检查同一居民号；失效亲缘不能指向新居民。跑 `python tools/run_scenes.py people households outpost`。

### ARCH-19　地图与区块

前置 ARCH-15、16。拆 `C/terrain.gd`、`chunks.gd`、`resource_views.gd` 与 `world_renderer.gd` 的计算和挂载。保留坐标换算、占地约定、地图种子和生成顺序。渲染缓存失效不能重新生成资源数量。

验　取负坐标、原点和区块接缝各一格。来回缩放、离开两圈再回城，核对相同地形、挖过的资源、桥和遗迹编号。记录节点和内存走势。跑 `python tools/run_scenes.py surfaces landmarks neighborhood`。

### ARCH-20　天气与季节

前置 ARCH-19。`C/calendar.gd`、`weather.gd`、`farming.gd` 与 `world_overlay.gd` 分工。天气强度和剩余时间来自模拟，粒子和颜色由画面读取。把换季通知交给作物和节日，原更新顺序写入测试。

验　冬季前一帧存档。跨季检查应季与非应季作物、节日、天气倒计时。关粒子后重复，生产结果一致。暂停 10 秒不改变模拟天气。跑 `python tools/run_scenes.py festivals policy`。

### ARCH-21　贸易与市场

前置 ARCH-17、18。取 `C/market.gd` 中 `get_market_quote`、`market_buy_item`、`market_sell_item`、`complete_caravan_order`。报价包含品种、数量、价格和有效期。成交复查价格与存量。商队节点离场只通知界面，不能替换交易记录。

验　核对商业倍率与取整。预览后商队离开、仓库变满、同一订单连点、存读后再次点击分别检查余额与订单数。跑 `python tools/run_scenes.py policy diplomacy events`，另补真实买卖样本。

### ARCH-22　探索与历史

前置 ARCH-18、19。对照 `C/expedition.gd`、`landmarks.gd`、`cave.gd`、`museum.gd` 和 `events.gd`。把探索进度、发现来源、未领奖励和历史事件用稳定编号连接。先固化现状，旧档缺失的远征进度恢复另列行为变更。

验　在分岔选择前、发现后、领奖前各存一次。重复进入地点、满仓再领、捐赠后重载，核对地点、历史和奖励数量。跑 `python tools/run_scenes.py landmarks cave museum events`。

### ARCH-23　分离世界推进和界面

前置 ARCH-17 至 ARCH-22。把 `_process` 的模拟顺序交给每局调度。`C/hud_build.gd`、`hud_panels.gd`、`hud_status.gd`、`hud_refresh.gd`、`dialogs.gd` 和 `inspector.gd` 只展示或发指令。按实际调用者逐个收窄 `scene_state.gd` 回调，不一次撤掉兼容入口。

验　相同存档和输入分别在无视图对局与主场景推进一季，比较库存、生产、居民和事件。打开与关闭面板不多结一次。主菜单开两局，排查重复订阅。全量测试，加开窗拖图、自动存档与继续。
