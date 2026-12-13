# 运行和开发

> 基于提交：`745cce3`（2026-12-13）。读者：要把它跑起来或参与开发的人。读完能回答：怎么装、怎么配置、怎么运行和测试、怎么加一个新功能。

这是一款 Godot 4 工程，没有构建脚本、没有测试框架、没有导出预设。这份文档给出本机实际跑过的命令、哪些步骤没有验证，以及加一座建筑要改哪几处。第一次拿到仓库时按顺序读。

## 环境

| 项 | 要求 | 依据 |
| --- | --- | --- |
| 操作系统 | Windows 10/11、Linux、macOS 都行 | 代码里没有平台相关路径，`storage.gd` 用 `user://` |
| 引擎 | Godot 4.5.2 或更新的 4.x | `game/project.godot:65` 写 `godot_version="4.5.2-stable"`，`project.godot:6` 写 `features=PackedStringArray("4.5")` |
| 命令行 | 把 Godot 可执行文件加进系统环境变量，命令名用 `godot`；本机是 4.8 | `godot --version` 输出 4.8.stable.official（已运行） |
| 其它工具 | 无 | 没有 package.json、requirements.txt、Makefile、CI 配置 |
| 中文字体 | 仓库自带 `game/assets/fonts/NotoSansCJK-Regular.otf` | `project.godot:26` 的 `default_font.tres` 引用它 |

Git LFS 不需要：所有贴图和音频都是普通文件，`.gitignore` 只排除 `.godot/`、`builds/` 和压缩包。

## 配置和密钥

这个工程没有环境变量、没有密钥、没有 `.env`。所有配置在 `game/project.godot` 里，改完要重开工程。

| 配置 | 位置 | 说明 |
| --- | --- | --- |
| 主场景 | `game/project.godot:7` | 标题画面 `res://scenes/title_screen.tscn` |
| 自动加载 | `game/project.godot:10-15` | `PillowfortGamepad`、`PillowfortStorage`、`GameData`、`SfxManager` 四个名字不能改，脚本里按名字调用 |
| 分辨率与缩放 | `game/project.godot:19-22` | 1280×720，`canvas_items` 加 `expand` |
| 渲染 | `game/project.godot:67-71` | `gl_compatibility`，`default_texture_filter=0`（最近邻） |
| 输入 | `game/project.godot:35-60` | 只有 `cam_up`、`cam_down`、`cam_left`、`cam_right`；其余快捷键写死在 `game_controller.gd` 的 `_unhandled_input` |
| 存档位置 | `game/pillowfort/storage.gd:15` | 桌面端固定 `user://pillowfort_storage.json`，不可配 |
| Web 桥接 | `game/pillowfort/storage.gd:14` | 固定全局名 `pillowfortGodotBridge`，由宿主页面提供 |

存档在 Windows 上落在 `%APPDATA%\Godot\app_userdata\像素边境小镇\`，其中 `pillowfort_storage.json` 是运行时生成。想清档就删这个文件。

Web 导出要注意：仓库里没有导出预设文件，要自己建；`storage.gd` 和 `gamepad.gd` 只有在 `OS.has_feature("web")` 且页面提供 `pillowfortGodotBridge` 时才走桥接，没有宿主页面时存档只在内存里，刷新页面就丢。

## 运行

没有依赖安装这一步，拉下仓库就能开。

1. 打开编辑器（改了脚本、想看场景树时用）：

```bash
godot -e --path game
```

没有运行：本机是无图形会话，只跑了下面的无界面命令。

2. 直接启动游戏（从标题画面开始）：

```bash
godot --path game
```

没有运行：需要图形界面。启动后点「开始新游戏」，难度默认「边境生存」。

3. 无界面冒烟测试（验证脚本能编译、主场景能起来）：

```bash
godot --headless --path game --quit-after 5
```

已运行。输出 `Godot Engine v4.8.stable.official`，之后两条告警：`WARNING: 2 ObjectDB instances were leaked at exit` 和 `ERROR: 1 resources still in use at exit`，退出码 1。没有脚本报错，游戏能启动；这两条是 4.8 退出时的资源清理提示，不影响运行。

4. 直接进对局（跳过标题画面，难度固定默认第 1 档）：

```bash
godot --headless --path game res://scenes/main.tscn --quit-after 60
```

已运行。和上一步一样只有两条退出告警，没有 `SCRIPT ERROR`，说明 `_ready`、开局建筑、村民生成都能走完。

5. 换过贴图或新加资源后刷新导入缓存：

```bash
godot --headless --path game --import
```

已运行。最后一行是 `update_scripts_classes ... DONE`，没有报错。新图片要等这一步跑完才会出现在 `game/.godot/imported/`。

6. 实机截图（美术规范要求的验收步骤）：

```bash
godot --path game res://scenes/main.tscn --write-movie shot.png --quit-after 6
```

没有运行（需要图形会话和 `--write-movie` 的输出目录）。命令来自 `ART_STYLE_GUIDE.md`，跑完打开 shot.png（运行时生成）核对白边、穿帮和缩放。

## 测试

无：全仓库没有代码测试目录、没有 `gdunit` 或 `gut` 插件、没有 CI 配置。`art_tests/` 里是美术验收截图，不是自动测试。

怎么查的：按 `test`、`spec`、`gdunit` 搜文件名和目录名，代码测试为空；导出预设文件也搜不到。现在的验证方式是上面第 3、4 条无界面启动，加上实机里点一遍。冒烟测试抓不到玩法错误，只能抓编译错误和启动崩溃。

## 怎么加一个新功能

以「加一座会产水的风车井」为例，从数据到界面一共六处。不要先写 UI：建造栏是按数据表自动生成的。

1. 在 `game/scripts/game_data.gd` 的 `BUILDINGS` 里加一条，键用 `wind_well`（下面这条是示例，代码里还没有）：<!-- repo-docs:allow wind_well -->

```gdscript
"wind_well": {
    "id": "wind_well",
    "name": "风车井",
    "category": "gather",
    "sprite": "res://assets/sprites/bld_well.png",
    "cost": {"wood": 12, "stone": 10},
    "max_hp": 110,
    "produce_type": "water",
    "produce_amount": 4,
    "produce_interval": 7.0,
    "desc": "测试用的第二座水井。",
},
```

2. 在 `game/assets/sprites/` 下放一张同名贴图（bld_ 前缀、png 后缀是惯例），放完跑一次 `godot --headless --path game --import`。
3. 想让它有专属职业外观，在 `game/scripts/villager_appearance.gd` 的 `BUILDING_PROFESSIONS` 里加同名键 `"wind_well"`，写 `title`、`shirt`、`vest`、`hat`、`band`、`hat_style`、`tool`、`accent` 八项，再把 `"wind_well"` 加进 `JOB_ASSIGN_PRIORITY`。不加就用拓荒民配色，不会报错。
3. 如果引入新资源键（例如 `glass`），要同时改六处：`game_controller.gd` 的 `resources` 初值、`add_resource` 里的颜色分支、`game_data.gd` 的 `get_resource_name`、`get_resource_short`、`_RESOURCE_ICON_PATHS`，以及 HUD 的 `extra_res` 列表。漏一处会出现「资源加进去了但 HUD 不显示」或「显示英文键」。
4. 要科技解锁就在 `TECHNOLOGIES` 里对应条目加 `"unlocks_building": "wind_well"`；不加则一开始就能建。
5. 生产逻辑不用写：只要有 `produce_type`，`_tick_buildings` 的通用分支就会按 `produce_interval` 产资源。要特殊规则（例如靠近水源增产），在那个函数里加 `elif btype == "wind_well":`。
6. 跑 `godot --headless --path game res://scenes/main.tscn --quit-after 60` 确认没报错，再进游戏建一座，点开检视面板看 `status_note` 是否变成「高效运转中」。

加完代码跑一次 `docdoc.py update-plan`，按清单更新文档。

## 运行前检查清单

- Godot 是 4.5 或更新的 4.x；低于 4.5 会因为 `project.godot` 的 `features` 报错。
- `game/.godot/imported/` 为空时先跑一次 `--import`，否则贴图是灰色方块。
- 要保留当前存档就先把 `user://pillowfort_storage.json` 复制到别处；新开局 15 秒后自动覆盖。
- 改了 `project.godot` 的自动加载名字，要同步改所有 `GameData`、`SfxManager`、`PillowfortStorage` 调用。
- 屏幕是 1280×720 以上；窗口最小宽度不够时 HUD 会挤在一起。
- 音频设备存在，否则 `SfxManager` 的 8 个播放器会静默失败。

## 更新文档

代码改了以后，在文档目录里运行 `docdoc.py update-plan` 看要改哪几份，改完依次 `refresh`、`stamp`、`check`。脚本在工具库的 repo-docs skill 下，不在这个仓库里。

## 待核实

- 第 2 条启动游戏和编辑器的命令没有在图形环境跑过，只验证了无界面路径。
- 4.5.2 与 4.8 的显示差异没有对比；本机只装了 4.8。

## 相关文档

- [文档首页](README.md)
- [排错和坑](05-troubleshooting.md)
