#!/usr/bin/env python3
"""把候选精灵放到实机草地色块上，按游戏内真实高度排版，生成对照图。

运行环境：Python 3.10+，需要 pillow。
做什么：按每个角色在游戏脚本里的绘制高度缩放（整张图再放大 2 倍看细节），脚底齐平。
不做什么：不改游戏文件，不测逻辑，只看比例和描边。
读写：读游戏素材和 final/，写 sheets/。
用法：
    python art_tests/hero_lord_v1/tools/make_sheets.py
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[3]
FINAL = Path(__file__).resolve().parents[1] / "final"
SPRITES = ROOT / "game" / "assets" / "sprites"
OUT = Path(__file__).resolve().parents[1] / "sheets"
GRASS = ROOT / "game" / "assets" / "backgrounds" / "tile_grass.png"
FONT = ROOT / "game" / "assets" / "fonts" / "NotoSansCJK-Regular.otf"

# (显示名, 图片路径, 游戏内绘制高度 px)——高度取自对应脚本里的缩放常量。
ENTRIES = [
    ("村民 38px", SPRITES / "villager_walk_6x5.png", 38),
    ("卫兵 42px", SPRITES / "unit_guard.png", 42),
    ("英雄现状 48px", SPRITES / "unit_hero.png", 48),
    ("蓝色骑士 v1", FINAL / "01_lord_blue.png", 48),
    ("蓝色骑士 v2", FINAL / "04_lord_blue_v2.png", 48),
    ("蓝色骑士 v3", FINAL / "06_lord_blue_v3.png", 48),
    ("重甲骑士 v1", FINAL / "02_lord_plate.png", 48),
    ("冲锋骑士 v1", FINAL / "03_lord_charge.png", 48),
]

ZOOM = 2
GAP = 30
PADDING = 24


def load_scaled(path: Path, height: int) -> Image.Image:
    """读图并按指定显示高度等比缩放；行走表只取第一帧。"""
    img = Image.open(path).convert("RGBA")
    if path.name == "villager_walk_6x5.png":
        frame_w = img.width // 6
        frame_h = img.height // 5
        img = img.crop((0, 0, frame_w, frame_h))
    scale = height / img.height
    width = max(1, round(img.width * scale))
    return img.resize((width, height), Image.Resampling.LANCZOS)


def make_lineup() -> Image.Image:
    """画村民、卫兵、旧英雄和 4 个候选并排的草地对照图。"""
    images = [load_scaled(path, h * ZOOM) for _, path, h in ENTRIES]
    cell_w = max(img.width for img in images) + GAP * ZOOM
    base_h = 96 * ZOOM
    width = PADDING * 2 + cell_w * len(images)
    height = PADDING * 2 + base_h + 26
    canvas = Image.new("RGBA", (width, height), (40, 32, 24, 255))

    grass = Image.open(GRASS).convert("RGBA").resize((width, base_h), Image.Resampling.NEAREST)
    canvas.alpha_composite(grass, (0, PADDING))
    draw = ImageDraw.Draw(canvas)
    font = ImageFont.truetype(str(FONT), 15)
    small = ImageFont.truetype(str(FONT), 13)
    draw.rectangle([0, PADDING, width - 1, PADDING + base_h - 1], outline=(43, 28, 20, 255), width=2)

    baseline = PADDING + base_h - 6
    for index, ((label, _, _), img) in enumerate(zip(ENTRIES, images)):
        cx = PADDING + cell_w * index + (cell_w - GAP * ZOOM) // 2
        canvas.alpha_composite(img, (cx - img.width // 2, baseline - img.height))
        draw.text((PADDING + cell_w * index + 2, 4), label, font=font, fill=(240, 220, 170, 255))

    draw.text((PADDING, height - 20), "草地底色 · 脚底齐平 · 整体 2x 最近邻放大", font=small, fill=(190, 172, 140, 255))
    return canvas


def make_zoom(path: Path, label: str) -> Image.Image:
    """把一张候选图放大 2 倍，配深色底和标题。"""
    img = Image.open(path).convert("RGBA")
    zoomed = img.resize((img.width * 2, img.height * 2), Image.Resampling.NEAREST)
    pad = 20
    canvas = Image.new("RGBA", (zoomed.width + pad * 2, zoomed.height + pad * 2 + 26), (58, 48, 38, 255))
    canvas.alpha_composite(zoomed, (pad, pad + 18))
    ImageDraw.Draw(canvas).text((pad, 4), label, font=ImageFont.truetype(str(FONT), 15), fill=(240, 220, 170, 255))
    return canvas


def make_old_vs_new() -> Image.Image:
    """旧英雄和推荐候选同高对比，4 倍最近邻放大。"""
    entries = [
        ("当前 unit_hero（6 头身）", SPRITES / "unit_hero.png"),
        ("候选 v2（2.7 头身）", FINAL / "04_lord_blue_v2.png"),
    ]
    zoom = 4
    images = [load_scaled(path, 48 * zoom) for _, path in entries]
    pad = 28
    gap = 60
    width = pad * 2 + sum(img.width for img in images) + gap
    height = pad * 2 + 48 * zoom + 26
    canvas = Image.new("RGBA", (width, height), (40, 32, 24, 255))
    draw = ImageDraw.Draw(canvas)
    font = ImageFont.truetype(str(FONT), 15)
    cursor = pad
    baseline = pad + 20 + 48 * zoom
    for (label, _), img in zip(entries, images):
        canvas.alpha_composite(img, (cursor, baseline - img.height))
        draw.text((cursor, 4), label, font=font, fill=(240, 220, 170, 255))
        cursor += img.width + gap
    draw.text((pad, height - 20), "同一 48px 显示高度 · 4x 最近邻放大", font=ImageFont.truetype(str(FONT), 13), fill=(190, 172, 140, 255))
    return canvas


def make_v2_v3() -> Image.Image:
    """把推荐版 v2 和备选 v3 并排放大 2 倍，比较头身比和剑的位置。"""
    entries = [("v2", FINAL / "04_lord_blue_v2.png"), ("v3", FINAL / "06_lord_blue_v3.png")]
    images = [Image.open(path).convert("RGBA") for _, path in entries]
    images = [img.resize((img.width * 2, img.height * 2), Image.Resampling.NEAREST) for img in images]
    pad = 30
    gap = 60
    width = pad * 2 + sum(img.width for img in images) + gap
    height = pad * 2 + max(img.height for img in images) + 10
    canvas = Image.new("RGBA", (width, height), (58, 48, 38, 255))
    draw = ImageDraw.Draw(canvas)
    font = ImageFont.truetype(str(FONT), 15)
    cursor = pad
    for (label, _), img in zip(entries, images):
        canvas.alpha_composite(img, (cursor, 40))
        draw.text((cursor, 10), label, font=font, fill=(240, 220, 170, 255))
        cursor += img.width + gap
    return canvas


def make_raw_contact() -> Image.Image:
    """把 raw/ 里的原图缩成一张总览。"""
    raw = Path(__file__).resolve().parents[1] / "raw"
    files = sorted(raw.glob("*.png"))
    thumb = 240
    pad = 16
    cols = 3
    rows = (len(files) + cols - 1) // cols
    canvas = Image.new("RGBA", (pad + cols * (thumb + pad), pad + rows * (thumb + 26 + pad)), (40, 32, 24, 255))
    draw = ImageDraw.Draw(canvas)
    font = ImageFont.truetype(str(FONT), 13)
    for index, path in enumerate(files):
        col = index % cols
        row = index // cols
        img = Image.open(path).convert("RGBA")
        img.thumbnail((thumb, thumb), Image.Resampling.LANCZOS)
        x = pad + col * (thumb + pad)
        y = pad + row * (thumb + 26 + pad)
        canvas.alpha_composite(img, (x + (thumb - img.width) // 2, y + 20 + (thumb - img.height) // 2))
        draw.text((x, y + 2), path.stem, font=font, fill=(240, 220, 170, 255))
    return canvas


def main() -> None:
    """生成全部对照图。"""
    OUT.mkdir(parents=True, exist_ok=True)
    lineup = make_lineup()
    lineup.save(OUT / "lineup_ingame_scale.png")
    print("lineup:", lineup.size)

    for name in ("01_lord_blue", "02_lord_plate", "03_lord_charge", "04_lord_blue_v2", "05_lord_portrait", "06_lord_blue_v3"):
        sheet = make_zoom(FINAL / f"{name}.png", f"{name} 2x")
        sheet.save(OUT / f"zoom_{name}.png")
        print("zoom:", name, sheet.size)

    comparison = make_old_vs_new()
    comparison.save(OUT / "comparison_old_vs_new.png")
    print("comparison:", comparison.size)

    v2_v3 = make_v2_v3()
    v2_v3.save(OUT / "compare_v2_v3_2x.png")
    print("v2 vs v3:", v2_v3.size)

    contact = make_raw_contact()
    contact.save(OUT / "raw_contact.png")
    print("raw contact:", contact.size)


if __name__ == "__main__":
    main()
