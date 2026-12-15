# 像素边境小镇 · 派工台

**下一轮开发**　看[第二阶段派工台](next/README.md)。下方旧工单的 C 和 D 仍可按原签名调用。改实现先查[文件归属](../architecture/current.md)，不要把逻辑搬回转发函数。

按玩法优先级表拆成 15 张任务卡。每个文件对应一个玩家目标。每个三级标题是一张可单派的工单。源码核对点为 `a0887e3`。卡内新增数值是首轮试玩建议，验收先按这些数值走。

查设计缘由和后续想法，读[策划总览](../design/README.md)。工单描述交付目标。进度请查执行回执和当前代码。

**架构与模型接入**　先读[模块边界](../architecture/README.md)和[模型接口](../architecture/ai.md)。[ARCH 与 LLM 任务草案](../architecture/roadmap.md)另列依赖和验收条件。原有 70 张玩法工单沿用原编号。开始拆分前先建依赖检查。

**本机性能专项**　[PERF-01 至 PERF-04](../performance.md)单独排队。先复现百人负载，再定位慢帧、验证改动、复测长局。要派专项时，把下方示例中的 `01-A` 改成对应的 `PERF` 编号，把 `01.md` 换成 `docs/performance.md`。

## 复制这段给执行者

```text
请在当前 PixelTown 仓库执行 01-A。先读 docs/workorders/README.md 和 01.md。
只做点名的工单。先查前置工单留下的实际接口，再列出要改的文件。
正文中的“验”是必须跑的场景。还要跑派工台规定的共用检查。
涉及运行时的改动按“本机流畅度”验，交改前和改后帧时间。没跑开窗测试就写画面流畅度未验。
缺前置时，列出缺少的符号和工单号，别造替代数据。缺美术时交代缺图清单。
不覆盖我的存档，不删文件，不提交或推送。不要顺带做下张卡。
结束时按派工台的回执格式回复。没亲眼验证的项目保持未验。
```

换任务时同时替换工单号和文件名。卡内按字母顺序做，跨卡前置写在下表。例外写在工单标题。要交付整项时，逐单验收，最后跑任务卡的“整体验收”。不要给新执行者整段聊天记录。

## 派工顺序

|优先级|任务卡|工单|额外前置|第一版交付物|
|---|---|---|---|---|
|P0|[01 随机事件与选择](01.md)|A–E|无|信箱、分支、回访、历史|
|P0|[02 镇民天赋与职业成长](02.md)|A–E|无|固定身份、派工、经验与产速|
|P0|[03 道路、桥梁与装饰](03.md)|A–F|无|铺路、跨河、选路、花坛|
|P0|[04 建筑升级外观](04.md)|A–D|无|三级建筑、缺图回退、实机图|
|P1|[05 地图特殊地点](05.md)|A–E|01-E、03-F|发现、调查、遗址选择|
|P1|[06 四季节日](06.md)|A–D|01-E|四季日历、筹备与庆典|
|P1|[07 动物与宠物](07.md)|A–D|02-E、03-F|野生动物、领养、陪伴|
|P1|[08 建筑邻近效果](08.md)|A–D|03-F|选址收益、冲突、预览|
|P2|[09 城镇发展路线](09.md)|A–D|08-D|三选一政策和专属工程|
|P2|[10 家庭与社交关系](10.md)|A–E|01-E、02-E|友谊、家庭、下一代、记忆|
|P2|[11 博物馆与收藏](11.md)|A–D|05-E|发现、捐赠、陈列与套装|
|P2|[12 世界导演](12.md)|A–D|01-E、06-D|局势选事、休息期、回放|
|P3|[13 其他文明与外交](13.md)|A–E|05-E、12-D|使团、互惠协议与援助|
|P3|[14 地下世界](14.md)|A–E|05-E、11-D|矿洞探索、分岔与撤离|
|P3|[15 多城镇经营](15.md)|A–F|02-E、09-D、10-E、13-E、14-E|建分镇、调人、生产、运输|

**省钱的派法**　先跑 01-A 到 01-E。看到一封信跨天回访后再铺内容。人手多时可分派 02-A、03-A、04-A 的独立部分。凡是动同一个文件的工单都排队。尤其是下列三处。

|交界|先查什么|后续怎么接|
|---|---|---|
|每日结算|`_tick_time_and_seasons` 先调 `_on_new_day_pastoral`，之后才换季|01-B 建一个换季后入口。顺序为人口与到货、节日、回访、普通事件。所有当日变化写完再存。不要在市场刷新处分发，两次刷新会重复发奖。|
|生产速度|`_tick_buildings` 里 `prod_timer` 的生产分支|02、08、09 各提供一个倍率，缺项取 1。原倍率乘三项，乘一次。建筑检视和计时读同一计算结果。|
|地图空格|`occupancy` 正数指建筑，负数指资源|03 定地表查询，05 加地点。建造、预览、野外补点、读档都查同一格。不要借正负号塞新类型。|

## 每张工单都继承的约定

1. 源码路径默认在 `game/scripts/`。下文 C 指 `game_controller.gd`，D 指 `game_data.gd`，V 指 `villager.gd`，R 指 `world_renderer.gd`。文件名带“新增”的是建议名。先搜实际函数名。新规则放同目录小脚本，C 管调用和状态写入。不要新加全局单例。遇到前单已有等价接口就复用，回执写实际名称。
2. 改存档时，沿用 `GameData.SAVE_KEY`。`b9f9579` 已从版本 7 升到 8，写出 `schemaVersion` 时保留更高版本。各卡只写 `extensions` 下自己的子键，未识别的同级键原样带回。旧档缺键才填默认值。新开局清本局扩展。C 的 `_build_save_dict` 和 `_hydrate_from_save` 成对改。加载期间不要发奖、扣款或自动写回。
3. 保存稳定编号和整数格坐标。不要保存节点、运行时建筑编号、`Vector2i` 或回调。字典键用字符串。存档先走真实 JSON 往返，读回数字转成目标类型。随机内容用本局种子和独立随机源，不改全局随机序列。时间按模拟日或模拟秒算，暂停不走，三倍速不多结算。
4. 每次点击先重查资格、数量、容量、实例编号。先算完整变化，再一次写完，最后 `_save_checkpoint()`。材料走 `_consume_resources`，入库走 `add_resource`。承诺给定数量的奖励满仓时保留待领。失败显示具体原因。按钮禁用之外还要挡重复回调。存档失败不能显示已保存。不要把普通界面刷新当成发奖入口。
5. 弹窗照 `pastoral_modal.gd` 的建窗、开关、刷新写。按钮从现有面板进，Esc 先关顶层，点击不穿透到地图。1280×720 下中文不截字。新图按根目录 `ART_STYLE_GUIDE.md` 验。小游戏内的正式入口必须能到达，测试入口只放测试场景。
6. 代码单交可重复的验证步骤。纯逻辑可用独立测试场景调正式函数，给定输入，断言具体值。不要只测复制出来的公式。界面单交真实点击路径和前后截图。涉及存档的单交旧档、新档、重载两次的对照。图像单交文件清单和同倍率对比。任一失败就先修本单。

## 共用检查

在仓库根目录开独立 PowerShell 窗口。复制当前工程，给副本单独的游戏名。Godot 按游戏名区分存档目录。只在副本里跑对局。改完代码重新复制。测旧档时只把测试档副本放进新目录。其他平台可用独立测试账户。

```powershell
$testName = 'PixelTown-Test-' + [guid]::NewGuid().ToString()
$testGame = Join-Path $env:TEMP $testName
Copy-Item -LiteralPath game -Destination $testGame -Recurse -ErrorAction Stop
$config = Join-Path $testGame 'project.godot'
$original = [IO.File]::ReadAllText($config)
$isolated = $original -replace '(?m)^config/name="[^"]*"', ('config/name="' + $testName + '"')
if ($isolated -eq $original) { throw '未找到游戏名' }
[IO.File]::WriteAllText($config, $isolated)
godot --version
godot --headless --path $testGame --import
godot --headless --path $testGame --quit-after 5
$testData = Join-Path $env:APPDATA "Godot\app_userdata\$testName"
if (!(Test-Path $testData)) { throw '未找到独立用户目录，先核对配置' }
godot --headless --path $testGame res://scenes/main.tscn --quit-after 120
godot --path $testGame
git diff --check
git status --short
```

逐条运行。标题画面点开新局，玩够 15 秒，退出再点继续。排查 `SCRIPT ERROR`、缺图和新增退出错误。保留退出码与原始警告，对照改前日志。无界面启动只能证明能启动。

## 本机流畅度

游戏默认配置必须以玩家当前电脑为验收机。先看[本机配置与实测记录](../performance.md)。每次改动游戏运行逻辑或画面，在改前、改后各留一份隔离副本。两轮用同一台电脑、同一 Godot 版本、相同电源模式和显示器。一次只跑一组。关掉其他压测，不要最小化游戏窗口。

沿用上面的 `$testGame`，先测开局，再测增加 40 人、60 栋建筑的城镇。开窗测整帧，最后一条无界面命令只查模拟开销。参数是额外生成数，回执填日志里的实际数量。

```powershell
godot --path $testGame --windowed --resolution 1280x720 --disable-vsync res://perf/bench.tscn -- --frames=1200 --warmup=120 --json=user://start.json
godot --path $testGame --windowed --resolution 1280x720 --disable-vsync res://perf/bench.tscn -- --frames=1200 --warmup=120 --villagers=40 --buildings=60 --json=user://town.json
godot --path $testGame --windowed --resolution 1280x720 --disable-vsync res://perf/bench.tscn -- --frames=1200 --warmup=120 --villagers=40 --buildings=60 --time-scale=3 --json=user://fast.json
godot --headless --path $testGame res://perf/bench.tscn --fixed-fps 60 -- --frames=1200 --warmup=120 --villagers=40 --buildings=60
```

初定目标为 1280×720、60 FPS。开窗测得的 P95 帧时间争取不超过 16.7 毫秒，P99 不超过 33.3 毫秒。超过 50 毫秒的尖峰单列。实测未达标时，报场景、卡顿原因或待查点，别只交平均帧率。正式对局还要开默认同步，复现本单最忙的场景。地图移动、换季、自动存档和新功能各看一次。压测场景关了定时存档，无法代替这一步。

## 工单回执

```text
工单号 / 已验、部分已验或受阻 / 起始提交
改动路径 / 新增接口及参数 / 存档键与默认值
逐条列出输入 → 实际值 → 期望值 → 通过或失败
命令、退出码、日志与截图路径 / 未验项及原因
本机与渲染器 / 分辨率与倍速 / 起始、最低、结束人口与建筑数 / 样本帧数
改前后 FPS、P95、P99、最慢帧、超过 50 毫秒的帧数 / 正式对局卡顿情况
进程工作集与峰值 / 测试时长 / 音频、自动存档和本单新功能是否实际运行 / 未取到的指标写未验
下一张可派工单 / 与其他人有冲突的文件
```

## 你可能没想到的

- 日长只有 28 秒。信件默认排队，允许稍后看。不要每天弹窗打断建造。
- Web 宿主单键上限为 64 KiB。新增长期记录要限长。交付前报完整存档的 UTF-8 字节数。超限时标记 Web 未通过，保留玩家数据。
- 这些工单给出可玩的第一版。每张卡末尾列出后续想法。不要把它们算作本轮验收项。
