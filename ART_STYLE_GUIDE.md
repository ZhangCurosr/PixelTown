# 《像素边境小镇》美术风格卡

本规范以已验收的 [bld_house.png](game/assets/sprites/bld_house.png)、[tree_oak.png](game/assets/sprites/tree_oak.png)、[unit_guard.png](game/assets/sprites/unit_guard.png) 和 [tile_grass.png](game/assets/backgrounds/tile_grass.png) 为唯一基准。以后新增或重画任何像素素材，必须先核对本卡。

---

## 1. 整体气质

- **视觉定位**：暖中世纪田园 + 轻奇幻像素风，融合《家园 7》的安居经营感、《星露谷》的柔和阳光色板，以及《泰拉瑞亚》的清晰矿脉与奇幻晶石辨识度。
- **画面主次**：地面草坪与地貌永远退后（低对比、柔和过渡）；建筑、树木、矿石与角色靠暖深棕外描边和左上暖高光跳出画面。

---

## 2. 视角、比例与造型铁律

| 类别 | 视角 | 造型要求 | 明确禁止 |
| --- | --- | --- | --- |
| 地表地砖 | 纯顶视平铺 | 低对比柔和暖色，四边连续无接缝 | 高对比碎噪点、明显 `4×4` 网格块 |
| 建筑与设施 | 2.5D 等距 3/4 俯视 | 暖木梁、赭红瓦、暖灰石砖，窗户带暖黄微光 | 正面纸片贴图、现代灰暗写实军工风 |
| 野外自然物（树/矿/果丛） | 2.5D 3/4 俯视 | 轮廓圆润有机，底部自然收束贴地，树种纯净 | 正方体魔方矿、浮空石柱、橡树长松针、发霉肉团感 |
| 镇民、卫兵、英雄 | 2.5D 3/4 右前视角 | 紧凑 Q 版 `2.5–3` 头身，肢体结实易读 | 写实高瘦纯侧面、光滑矢量无像素感 |
| 界面（HUD） | 轻透悬浮岛 | 深暖木半透明底 + 1–2px 暖金/暗木像素细边 | 全宽厚重黑木墙、大框套小框 |

---

## 3. 光照、描边与色板

- **主光源**：统一从**左上方**打暖日光，受光面偏暖黄绿/暖米色，背光面（右下）偏深绿/暖棕灰。
- **外描边**：统一 1–2px 暖深棕 `#2B1C14`（冷色石矿/晶石可用深冷棕灰 `#24232C`），严禁用模糊柔边或外发光羽化。
- **标准色板**：
  - 暖草坪主绿：`#7CA04E`（柔亮面 `#8DB15C`、柔暗面 `#698C40`）
  - 暖木与树干：`#8C522B`（高光 `#B37443`、暗部 `#57311B`）
  - 暖石与岩石：`#918A7E`（高光 `#B6AFA2`、暗部 `#5D5852`）
  - 铁矿金属蓝灰：`#73879B`（亮面 `#A9BCCF`）
  - 暖金矿脉：`#E5B23E`（高光 `#FFE07D`）
  - 魔法晶石：`#47C9E6`（高光 `#C9FAFF`、底座冷岩 `#4B4A58`，压低荧光刺眼紫）
  - HUD 深木底：`#1C1712`（80%–90% 不透明），细边 `#8F6E40` / 高亮 `#F0C25C`

---

## 4. 文件规格与验收流程

| 资产类型 | 目标尺寸与格式 | 抠底与边缘规则 |
| --- | --- | --- |
| 地表平铺纹理 | `192×192` 不透明 PNG | 四边错位连续修边，无拼缝 |
| 建筑与野外节点 | 高度 `256px`（按比例定宽）透明 PNG | 紧裁留 `2px` 边距，去净白边与内部闭合白洞 |
| 角色单帧立绘 | 高度 `256px` 透明 PNG | 脚底贴近底边居中，透明底无投影 |
| 资源与作物图标 | `32×32` 或 `64×64` 透明 PNG | 粗外框清晰，缩到 `17px` 仍一眼可辨 |

**每次替换或新增图片必须跑完以下 3 步才算交付**：
1. 跑 `godot --headless --path "D:\Code\Game\PixelTown\game" --import` 刷新 `.godot/imported/*.ctex` 缓存。
2. 跑 `godot --path "D:\Code\Game\PixelTown\game" res://scenes/main.tscn --write-movie <截图路径> --quit-after 6` 截实机画面。
3. 亲眼打开实机截图核对无白边、无穿帮、缩放比例协调。

---

## 5. 生图固定提示词模板

新增单张 2.5D 像素物体时，按下面骨架填内容并附上 `game/assets/sprites/bld_house.png` 或 `game/assets/sprites/tree_oak.png` 作参考：

> 2D medieval pixel art game sprite of **[物体描述]**, strictly matching the warm sunlit 2.5D isometric 3/4 top-down pixel art style, crisp dark-brown (`#2B1C14`) pixel outlines, top-left warm daylight shading, and cohesive earthy palette of `bld_house.png` and `tree_oak.png`. Natural grounded base sitting cleanly on flat ground (no floating block, no cube pedestal, no neon glow). Single isolated sprite centered with padding on a pure solid `#FFFFFF` white background, no cast ground shadow, no text, square 1:1.

---

## 6. 资产审查与重绘进度

- **已完成重绘并实机验收**：
  - 世界与建筑（11 项）：`tile_grass.png`、`tree_oak.png`、`unit_guard.png`、`unit_hero.png`（2.7 头身小领主 v2）+ `portrait_hero.png`（64×72 头像）、`rock_ore.png`、`node_iron_ore.png`、`node_gold_ore.png`、`node_crystal.png`、`node_berry.png`、`bld_sprinkler.png`、`bld_beacon.png`（另含程序地形圆角水岸、广场石板与自动拼接土路/石板路）。
  - 建筑职业镇民立绘（38 项）：`game/assets/sprites/villagers/vil_*.png`（34 种建筑专属职业 + 4 套拓荒民，统一紧裁贴地 `256px` 高，采用程序弹跳行走并同步接入镇民名录立绘；未覆盖的新建筑自动回退 Shader 换色）。
- **逐张审查后确认合格、无需重绘**：其余 30 余张中世纪建筑（民居、学院、面包房、铁匠铺、酒坊、熔炉、裁缝铺、织布坊、磨坊、教堂、城墙等）、4 种野怪与攻城车。
- **尺寸锁定（不要随意改图幅）**：6 张行走精灵表（`villager_walk_6x5.png`、`wildlife_*_walk_*.png`、`enemy_siege_walk_6x5.png`）在代码里写死了单帧像素高度，重绘前必须先改对应缩放常量。
