# 排错和坑

> 基于提交：`745cce3`（2026-12-13）。读者：遇到问题的人。读完能回答：常见的报错是哪一层的问题、怎么修；哪些源码行为和直觉不符。

这份文档按「现象 → 原因 → 怎么修」组织，报错原文照抄。先看快速定位表；表里没有的，去 [03-modules.md](03-modules.md) 查对应模块，去 [02-pipeline.md](02-pipeline.md) 看这个阶段本该做什么。

## 快速定位表

| 现象 | 多半是哪一层 | 去看哪一节 |
| --- | --- | --- |
| 命令行退出码 1，`ObjectDB instances were leaked` | 引擎退出清理 | 无界面启动退出码是 1 |
| `Identifier not found: GameData` / `PillowfortStorage` / `PillowfortGamepad` | 静态检查没加载自动加载 | 单独检查脚本报找不到单例 |
| 继续按钮灰着，写着「暂无存档」 | 存档文件或读取 | 继续存档按钮不可点 |
| 点了地面没建起来，只弹「此处无法建造或资源不足」 | 放置判定 | 建造点不下去 |
| 资源数字不涨，采集动作有特效 | 资源上限 | 采集了但资源不增加 |
| 冬天麦田不产粮，状态写「休眠冻停」 | 季节作物 | 冬季麦田停摆 |
| 读档后没有敌袭倒计时、天气没了、探险没了 | 存档范围 | 读档后状态回退 |
| 按 B 打开的是建造抽屉，不是委托页 | 快捷键冲突 | 快捷键互相遮挡 |

## 无界面启动退出码是 1

现象：

```
Godot Engine v4.8.stable.official.6b1d9928d - https://godotengine.org
WARNING: 2 ObjectDB instances were leaked at exit (run with `--verbose` for details).
ERROR: 1 resources still in use at exit (run with `--verbose` for details).
```

原因：游戏正常启动后又正常退出，四个自动加载（`GameData`、`SfxManager`、`PillowfortStorage`、`PillowfortGamepad`）在退出时还持有资源，4.8 把它们记成泄漏和「仍在使用的资源」。控制器 `_exit_tree` 只退订自动存档（`game_controller.gd:343-345`），没有释放贴图缓存 `_res_tex_cache`、`_bld_tex_cache` 和 `_res_atlas_tex`，所以退出时资源计数不为零。

怎么修：不影响运行，可以不管。要让退出码变 0，在 `game_controller.gd` 的 `_exit_tree` 里清空这些缓存并把 `_res_atlas_tex` 置 null；先用 `--verbose` 确认泄漏的确实是这两三个对象，再改。

## 单独检查脚本报找不到单例

现象：

```bash
godot --headless --path game --check-only --script res://scripts/game_controller.gd
```

输出：

```
SCRIPT ERROR: Compile Error: Identifier not found: GameData
ERROR: Failed to load script "res://scripts/villager.gd" with error "Compilation failed".
SCRIPT ERROR: Compile Error: Identifier not found: PillowfortStorage
SCRIPT ERROR: Compile Error: Identifier not found: PillowfortGamepad
```

原因：`--check-only --script` 只编译指定的一个脚本，不按 `project.godot` 注册自动加载，所以 `GameData`、`PillowfortStorage`、`PillowfortGamepad` 这些全局名都不存在。这是工具用法造成的假错，不是代码坏了。

怎么修：不要用 `--check-only` 检查依赖单例的脚本。改用 `godot --headless --path game --quit-after 5` 跑一遍项目，真正的编译错误会以 `SCRIPT ERROR` 出现在这里。只检查不依赖单例的文件（例如 `ui_theme.gd`、`wall_visual.gd`）时，`--check-only` 仍可用。

## 继续存档按钮不可点

现象：标题画面右下「继续存档」是灰的，文字为「暂无存档」。

原因：`title_screen.gd:117-128` 的 `_check_save_async` 调 `GameData.check_has_save()`，后者用 `PillowfortStorage.get_value(SAVE_KEY, null)` 读键 `frontier_town_save_v2`（`game_data.gd:1273-1278`）。返回的 `ok` 为假、`data` 不是字典、或者字典为空，都会让按钮保持禁用。桌面端文件不存在、JSON 损坏、或者键名写错，都走这条。文件损坏时 `storage.gd:237-242` 只 `push_warning`，然后按空存档算。

怎么修：

1. 确认存档文件在 `user://pillowfort_storage.json`，Windows 上是 `%APPDATA%\Godot\app_userdata\像素边境小镇\pillowfort_storage.json`。
2. 用文本编辑器打开，确认里面有一个顶层键 `frontier_town_save_v2`，值是对象。
3. 文件是空或损坏就删掉它，重新开始一局；游戏跑满 15 秒会自动写出第一份存档。
4. 刚开新局、还没到 15 秒就退回标题画面时，按钮也会是灰的，这是正常现象。

## 建造点不下去

现象：选了建筑，点地面没反应，顶部弹「此处无法建造或资源不足！」。

原因：`_handle_world_click` 先调 `can_place_building(btype, cell)`（`game_controller.gd:1896`），它依次判四件事：科技解锁 `is_building_unlocked`、领地里 `is_cell_unlocked`、不是河道 `get_terrain_at(cell) != 1`、格子没被占用 `occupancy`，最后才看资源（`game_controller.gd:1388-1404`）。任何一条不过都返回 false，界面不给具体原因。

怎么修：

1. 看格子是不是在雾里。领地由 `territory_zones` 的圆决定，初始半径 385 像素，扩地要建「拓荒界碑」，每级再加 110（`game_controller.gd:1273-1277`）。
2. 看格子是不是水。地形 1 是河道，任何建筑都不能放，资源也不会刷在上面。
3. 看格子有没有东西。`occupancy` 正值是建筑，负值是资源；先拆或先采空。
4. 建筑要科技解锁时（`workshop`、`ballista`、`radiant_tower`），面板上会显示锁，去研究院研发对应科技。
5. 资源够不够看 `has_enough_resources`，扣的是 `BUILDINGS[btype]["cost"]`，不是升级价。

## 采集了但资源不增加

现象：点树有砍伐动画和音效，顶部也飘了 `+2 木材`（文字由 `get_resource_name` 拼出），但左上角数字不动。

原因：`add_resource` 对除 `gold` 和 `blueprint` 以外的资源都做 `mini(resource_cap, cur + amount)`（`game_controller.gd:1602-1609`）。`resource_cap` 初值 250，靠仓库和爵位抬高（`_recalc_caps`）。资源满了以后，采集、生产、订单奖励都会被截断，飘字照样显示。

怎么修：建储物仓库，每级加 150 再乘 1.40（有 `tech_automation` 时）；或升爵位，`NOBLE_RANKS` 每阶给 `storage_bonus`。想确认上限，看 `resource_cap` 的当前值，或者在 HUD 的仓库弹层里看哪几项贴顶。

## 冬季麦田停摆

现象：进入冬季，麦田状态写「休眠冻停：【金穗麦】不耐严冬」，产量为 0。

原因：`_tick_buildings` 对农田先查 `GameData.is_crop_suited_for_season(cid, 3)`。作物不在当季列表里时，冬季直接 `continue`，跳过整段生产（`game_controller.gd:2501-2504`）；其他季节则把速度乘 0.35，产量再乘 0.5。自动应季打开时，换季会改成 `frost_radish`，它冬季不受冻产惩罚（`game_data.gd:1363-1376`）。

怎么修：

1. 点麦田，在检视面板里点「自动应季:开」，换季自动切当季作物。
2. 手动种的话，冬天选「寒霜萝卜」。
3. 想冬天也高产，就提前囤面包：面包房吃的是 `flour` 和 `water`，不吃麦田的季节产量。
4. 灌溉能救干旱减产，救不了冬季休眠；`eff_season_mult` 只在 `frost_radish` 且冬季时被改成 1.0。

## 读档后状态回退

现象：读档回到第 3 天早上，但敌袭倒计时从 64 秒重新开始、天气粒子重新生成、正在跑的探险消失、英雄站在城镇中心。

原因：`_build_save_dict` 只写 40 个顶层键（`game_controller.gd:4900-4941`），下面这些没写：`day_progress`、`next_wave_timer`、`weather_particles`、`active_expedition`、英雄与村民坐标、`resource_nodes`、`chunks` 的采集状态、建筑的 `prod_timer` 和 `status_note`。

怎么修：这是按设计取舍的结果，不是 bug。要保留探险进度，就在 `_build_save_dict` 里加 `active_expedition`，再在 `_hydrate_from_save` 里恢复；要保留波次倒计时，同理加 `next_wave_timer`。加字段时记得升 `schemaVersion`，并给缺字段的旧档写默认值，否则读旧档会拿到 `null`。`_hydrate_from_save` 会重建噪声、建筑和村民，但不会恢复 `active_spawn_queue`，所以读档那一刻场上是空的。职业也不进存档，读档后由 `_sync_villager_jobs` 按建筑重新分配。

## 快捷键互相遮挡

现象：按 B 期望打开委托页，实际打开的是建造抽屉；想用 B 打开第二个 tab 永远打不开。

原因：`_unhandled_input` 里 `KEY_B` 出现两次。前一条在 `game_controller.gd:1754-1756` 切换建造抽屉，后一条在 1767 行想打开田园面板的委托 tab。`match` 命中第一条就执行，后面同值的分支走不到。

怎么修：委托页改用按钮点（底部「委托」按钮走 `_open_pastoral_modal(1)`），或者把后一条改成别的键（例如 `KEY_N`，代码里还没有这个分支）。<!-- repo-docs:allow KEY_N --> 改完要把前一条注释里的提示文字一起更新，`_update_build_active_chip` 里的「[B]换建筑」也提到 B。

## 村民没有职业前缀，衣服也没变

现象：建了伐木场、农田，村民名字还是「阿木」，帽子和工具也没变化。

原因：职业是控制器按建筑统一分的，不是村民自己找的。`_sync_villager_jobs` 只在 `_jobs_dirty` 为真时跑，而 `_jobs_dirty` 由 `_index_building_add`、`_index_building_remove`、`_spawn_villager` 置真。工作位按 `VillagerAppearance.JOB_ASSIGN_PRIORITY` 取，`house` 和 `campfire` 不在名单里；建筑数少于村民数时，多出来的人保持拓荒民。外观还要 `BUILDING_PROFESSIONS` 里有同名键，没有就静默退回 `PIONEER_PRESETS`。

怎么修：

1. 确认建筑类型键和 `BUILDING_PROFESSIONS` 的键完全一致，例如 `lumber_camp` 不能写成 `lumber`。
2. 确认这种建筑在 `JOB_ASSIGN_PRIORITY` 里；不在就永远分不到人。
3. 看 `villager.gd` 的 `job_type` 是否为空；为空说明没分到工作位。
4. 衣服颜色来自 shader，如果整件衣服颜色不对但帽子对了，检查 `apply_to_material` 的 4 个参数是否都传了，`remap_strength` 是否被改成 0。

## 和直觉不符的地方

- **幸福度变量叫 `morale`**。HUD 上的「幸 80%」、税收倍率 `get_happiness_tax_mult`、工作倍率 `get_happiness_work_mult` 读的都是 `morale`（`game_controller.gd:2074-2081`）。搜 `happiness` 只能搜到 `happiness_breakdown` 和面板函数。
- **村民躲藏只免疫一种伤害**。`villager.gd:220` 用 `cause == "被荒野敌袭重伤"` 判断，敌人打的是这个字符串；饿死、冻伤、生病照常掉血。改敌人的伤害文案会让躲藏失效。
- **资源上限不管金币和蓝图**。`gold` 和 `blueprint` 在 `add_resource` 里直接加，不受 `resource_cap` 约束。订单奖励和击杀奖励都靠这条才能攒起来。
- **退出时不强制存档**。`game_controller._exit_tree` 只退订回调；真正的兜底在 `storage.gd:62-65` 的 `_notification`，它监听窗口关闭和切后台。直接杀进程不会有最后一次存档。
- **点一下资源不只是采集**。`_handle_world_click` 先翻转 `priority` 再顺手采 2 份（`game_controller.gd:1938-1949`），所以点一下会同时改优先级和加资源。
- **英雄会掉血，但没人直接调它的受伤函数**。野怪用 `has_method("take_damage")` 动态调用（`wildlife.gd:269-270`），静态搜 `hero.take_damage` 找不到调用点，容易误判成英雄无敌。
- **游戏结束只看村民**。`on_villager_died` 在 `villagers` 空了才 `_trigger_game_over`（`game_controller.gd:3547-3555`），士气掉到 0、建筑全毁都不结束。

## 待核实

- 「退出时不强制存档」是按代码推的，没有在真实关窗时比对文件时间。
- 4.8 下退出告警的对象数量（2 个实例、1 个资源）会随场景变化，别的机器上可能不同。

## 相关文档

- [文档首页](README.md)
- [模块和接口手册](03-modules.md)
- [运行和开发](04-running.md)
