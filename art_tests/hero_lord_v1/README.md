# 英雄重绘候选 `hero_lord_v1`

结论：按 `ART_STYLE_GUIDE.md` 第 6 节唯一剩下的待重绘项，用 magpie image（`codex/gpt-image-2`）生成 5 个 2.5D 小领主候选和 1 张半身像，全部裁成游戏规格。推荐 `final/04_lord_blue_v2.png`，它和 `villager.png`、`unit_guard.png` 同框不违和，实机 48px 高度下脸、盾、红披风都读得清。`final/06_lord_blue_v3.png` 是同设计的矮一号备选，剑离腿更开。

本文件夹是候选，不改 `game/` 里的任何文件。原 `unit_hero.png` 的 Git blob 哈希仍是 `c76353f1f064c70f67635578b10e3b62f216f3a7`。

## 1. 为什么做这一张

风格卡第 6 节写明：只差 `unit_hero.png`，现状是瘦高 6 头身侧面骑士，目标是 2.7 头身 2.5D 领主骑士。`hero.gd:41` 按 `48.0 / tex.get_height()` 缩放，所以画布定 256px 高，实机就显示 48px 高。

## 2. 交付文件

| 文件 | 内容 | 尺寸 |
| --- | --- | --- |
| `final/01_lord_blue.png` | 蓝罩袍 + 红披风 + 鸢盾，剑尖向下 | 163×256 透明 |
| `final/02_lord_plate.png` | 全板甲 + 蓝披风 + 蓝羽盔，双手拄剑 | 143×256 透明 |
| `final/03_lord_charge.png` | 举剑冲锋，盾在前 | 174×256 透明 |
| `final/04_lord_blue_v2.png` | 推荐。01 的改版：罩袍更暖亮、盾小 15%、剑向外偏、肤色更暖 | 155×256 透明 |
| `final/05_lord_portrait.png` | 半身像，可给 64×72 头像槽用 | 205×256 透明 |
| `final/05_lord_portrait_ui_64x72.png` | 半身像裁成界面槽位尺寸 | 64×72 透明 |
| `final/06_lord_blue_v3.png` | 备选。04 的改版：剑尖抬到膝盖高、向左偏，头身比更矮 | 172×256 透明 |
| `raw/*.png` | 模型原图，白底 | 1254×1254 |
| `sheets/lineup_ingame_scale.png` | 村民 38px、卫兵 42px、旧英雄 48px、5 个候选 48px，草地底色，2x | 1136×266 |
| `sheets/comparison_old_vs_new.png` | 旧英雄和候选 v2 同高对比，4x | 349×274 |
| `sheets/compare_v2_v3_2x.png` | 候选 v2 和 v3 并排，2x | 774×582 |
| `sheets/preview_ingame.png` | 独立 Godot 预览工程截图，1x 真实比例 | 1280×720 |
| `sheets/preview_lineup_crop_2x.png` | 上面那张的角色区局部 2x | 2320×380 |
| `sheets/ingame_check_frame.png` | 临时游戏副本里替换英雄后的实机画面 | 1280×720 |
| `sheets/ingame_hero_crop_3x.png` | 上面那张图的英雄局部 3x | 720×480 |
| `sheets/zoom_0*.png` | 每个候选 2x 放大 | — |
| `sheets/raw_contact.png` | 6 张原图缩略总览 | 784×580 |
| `sheets/preview_portrait_ui_64x72.png` | 64×72 头像 4x 预览 | 304×348 |

## 3. 生成方法

工具：magpie image，模型 `codex/gpt-image-2`，单张 1:1、白底、high。

参考图固定 3 张：

- `game/assets/sprites/villager.png`
- `game/assets/sprites/unit_guard.png`
- `game/assets/sprites/bld_house.png`

固定前缀：

> 2D medieval pixel art game sprite, full body, of a frontier lord-knight hero. Compact heroic chibi proportions: total body height about 2.7 head-heights, big head, sturdy short limbs, broad shoulders. 2.5D isometric three-quarter front-right view, standing upright, feet planted together flat on the ground. Crisp 1-2 pixel dark warm brown (#2B1C14) outline, top-left warm daylight, darker warm shadow on the lower-right side, cohesive earthy palette of the reference sprites. Single isolated character centered with generous padding on a pure solid #FFFFFF white background. No cast ground shadow, no floor, no text, no frame, no background scenery, square 1:1.

三个全身提示只换后半段：

| 文件 | 追加描述 |
| --- | --- |
| 01 | 深蓝及膝罩袍、金边、锁甲、钢护肩、红披风、开面盔 + 金冠环 + 红羽；右手长剑垂在身侧，左臂鸢盾 |
| 02 | 暖钢全板甲、金纹、深蓝披风、蓝羽大盔，双手拄剑，无盾 |
| 03 | 跨步举剑，盾前伸，披风飘向侧面 |

`05_lord_portrait.png` 用单独的半身像提示：同一角色只画头肩，同盔、同红羽、同蓝罩袍金边，白底。

两次改版都拿上一版当参考图做编辑：

- `04_lord_blue_v2.png`：以 01 为参考，只改 5 处。罩袍暖亮一级、盾缩 15%、剑向外偏、肤色更暖、钢甲保持暖灰。
- `06_lord_blue_v3.png`：以 04 为参考，只改剑。剑尖抬到膝盖高、向画面左侧偏，离开靴子和罩袍；盾、身体、头不动。

重跑命令写在工具文件头里，入口：

```powershell
python art_tests/hero_lord_v1/tools/process_sprites.py --batch art_tests/hero_lord_v1/raw art_tests/hero_lord_v1/final --height 256
python art_tests/hero_lord_v1/tools/make_sheets.py
python art_tests/hero_lord_v1/tools/verify_sprites.py
python art_tests/hero_lord_v1/tools/make_ui_portrait.py
```

## 4. 生成后做了什么

`tools/process_sprites.py` 按顺序做 5 步：

1. 从图片四边泛洪，把和纯白相差 26 以内的连通区域变透明，主体内部的白不动。
2. 删掉紧贴透明区、亮度高于 214 的残白像素，消白边。
3. 按不透明像素紧裁。
4. 等比缩到内容高 252px，放进 256px 高画布，四边各留 2px。
5. 清掉 Alpha < 24 的边缘像素。

结果和基准图一致：`unit_guard.png` 也是 2px 边距、256px 高。

## 5. 验证

### 5.1 规格检查（实际输出）

```text
文件                      尺寸          边距(左,上,右,下)           白边像素      暖边占比      四角Alpha
-------------------------------------------------------------------------------------
unit_guard.png          (148, 256)  (2, 2, 2, 2)          0         0.01      [0, 0, 0, 0]
villager.png            (154, 256)  (0, 0, 0, 0)          0         0.0       [0, 0, 0, 0]
bld_house.png           (254, 256)  (0, 0, 0, 0)          0         0.09      [0, 0, 0, 0]
01_lord_blue.png        (163, 256)  (2, 2, 2, 2)          0         0.97      [0, 0, 0, 0]
02_lord_plate.png       (143, 256)  (2, 2, 2, 2)          0         0.99      [0, 0, 0, 0]
03_lord_charge.png      (174, 256)  (2, 2, 2, 2)          0         0.25      [0, 0, 0, 0]
04_lord_blue_v2.png     (155, 256)  (2, 2, 2, 2)          0         1.0       [0, 0, 0, 0]
05_lord_portrait.png    (205, 256)  (2, 2, 2, 2)          0         0.99      [0, 0, 0, 0]
06_lord_blue_v3.png     (172, 256)  (2, 2, 2, 2)          0         0.92      [0, 0, 0, 0]
```

- 白边像素全为 0，四角 Alpha 全为 0。
- 每个候选只有 1 个连通块，没有悬浮碎点（`04` 主体 24,881 px，`06` 25,774 px）。
- `03` 的暖边占比 0.25 是被银色剑刃拉低，不是冷色描边。

### 5.2 比例核对

`sheets/lineup_ingame_scale.png`：村民 38px、卫兵 42px、旧英雄 48px、5 个候选 48px 放同一草地。候选头部占比接近村民和卫兵，旧英雄明显更瘦更高。

`sheets/comparison_old_vs_new.png`：同为 48px 显示高度，旧图 6 头身，候选 2.7 头身。

`sheets/compare_v2_v3_2x.png`：v2 腿长一点、剑斜向下；v3 头更大、剑向左抬起。推荐 v2，v3 留给想要更矮更圆的效果时用。

### 5.3 实机画面

1. 独立预览工程 `preview/`：用 `Image.load_from_file` 直接读 PNG，按脚本里的真实高度摆位，最近邻过滤，截 `sheets/preview_ingame.png`。这条命令实际跑过，输出 `size=(1280, 720)`。
2. 真游戏验证：把 `game/` 复制到临时目录，改 `config/name="PixelTown Art Check"` 隔离存档，换入候选 04，跑 `--import`，再跑主场景 6 帧。截图是 `sheets/ingame_check_frame.png`，局部见 `sheets/ingame_hero_crop_3x.png`。英雄在篝火右侧，红羽、蓝罩袍、木盾、红披风都清楚，脚底落在选中圈中心。临时目录用完已删除。

复现真游戏验证：

```powershell
python art_tests/hero_lord_v1/tools/prepare_temp_game.py --game game --hero art_tests/hero_lord_v1/final/04_lord_blue_v2.png --dest C:\Temp\pixeltown_check\game
godot --headless --path C:\Temp\pixeltown_check\game --import
godot --path C:\Temp\pixeltown_check\game res://scenes/main.tscn --write-movie art_tests\hero_lord_v1\sheets\ingame_check.png --quit-after 6
```

## 6. 采纳步骤（要你决定）

1. 备份后，把 `final/04_lord_blue_v2.png` 覆盖到 `game/assets/sprites/unit_hero.png`。
2. 跑 `godot --headless --path game --import`。
3. 跑 `godot --path game res://scenes/main.tscn --write-movie <截图路径>.png --quit-after 6`，亲眼核对。
4. 风格卡第 6 节把待重绘项划掉，补一句已验收。

头像可选：`05_lord_portrait_ui_64x72.png` 要接进 `hero_garrison_modal.gd` 的 64×72 槽位，得改 2 处 `load` 路径。这次没有改代码。

## 7. 没做和限制

- 没有动 `game/` 里的图片、脚本、场景、存档。
- 没做行走帧。英雄在原工程里是单帧，只有旋风斩时整体旋转。
- 没把 04 之外的候选接到游戏里试玩。
- 半身像和 64×72 头像只是候选，代码还没用上。
- 实机验证用的是临时副本，项目名改成 `PixelTown Art Check`，存档写进了单独目录，没碰 `像素边境小镇` 的存档。
