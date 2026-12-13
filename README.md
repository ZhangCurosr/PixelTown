# 像素边境小镇（PixelTown）

一款用 Godot 做的 2D 像素风边境小镇经营游戏：在荒野上采集、建房、
养镇民、扩领地，四季轮换，夜里挡怪潮，还要跟流浪商队做生意。

## 玩法

- 砍木、采石、挖矿，建房、建农场和工坊（建筑种类以 `game/scripts/game_data.gd` 的 `BUILDINGS` 为准）。
- 镇民要吃喝和保暖，冬天没暖意会冻伤，幸福低了士气掉。
- 商队按时到小镇集市，订单和市场价格随季节和行情波动。
- 夜里怪潮攻镇，守卫和英雄迎战，墙和防御塔顶在前面。
- 存够声望晋升军阶，领地跟着变大，往外解锁资源点。

## 运行

需要 Godot 4.5 或更新版本。项目按 4.5.2 建，本机 Godot 4.8.stable
导入和主场景 120 帧跑过，退出码 0。用编辑器打开 `game/` 文件夹
点运行也行。命令行：

```powershell
godot --headless --path game --import
godot --path game
```

`game/project.godot` 里主场景定为标题画面（`scenes/title_screen.tscn`），
窗口 1280×720，渲染走 gl_compatibility。

## 操作

| 键 | 作用 |
| --- | --- |
| WASD / 方向键 | 移动镜头 |
| 鼠标左键 | 选建筑、放建筑、拆建筑（拆除模式退 50% 造价） |
| B | 开关底部建造抽屉 |
| R | 贵族军阶面板 |
| M | 商队市场面板 |
| T | 科技树面板 |
| G | 英雄驻防面板 |
| V | 田园面板 |
| Q / E | 英雄旋风斩 / 战吼 |
| 空格 | 暂停或恢复时间 |
| 1 / 2 / 3 | 时间倍速 1× / 2× / 3× |
| H | 镜头回城中心 |
| Esc | 依次关弹出层、抽屉、选中建筑，最后是暂停菜单 |

## 存档

桌面端存档写成本机 JSON（`user://pillowfort_storage.json`），
由 `game/pillowfort/storage.gd` 每 10 秒自动存一次，关窗口时再落一次盘。

## 目录

```
game/
  project.godot      项目配置（标题画面入口、自动加载四个单例）
  scenes/            主场景、标题画面、实体场景
  scripts/           游戏逻辑（控制器、数据、单位、弹窗、界面主题）
  pillowfort/        存档和手柄
  assets/            像素图、音效、字体
ART_STYLE_GUIDE.md   美术风格卡：重画和新增图先看这页
```

## 开发

- 改图前先看 `ART_STYLE_GUIDE.md`：基准图、色板值、尺寸和验收三步写在里面。
- 仓库里没有自动测试套件。改完跑一遍上面的导入命令，再开主场景看一遍。
- `.godot/` 和 `builds/` 已经在 `.gitignore` 里，导出产物别提交。

## 许可

仓库还没有根目录 LICENSE。字体许可在 `game/assets/fonts/OFL.txt`，
第三方包清单在 `game/LICENSES.txt`。补 LICENSE 之前，别默认可以商用复刻。
