#!/usr/bin/env python3
"""把英雄半身像裁成界面 64×72 槽位用的小图，检查缩小后脸部是否还清楚。

运行环境：Python 3.10+，需要 pillow。
做什么：取半身像上半段（头、肩、披风），等比缩进 64×72 透明画布，居中。
不做什么：不改游戏界面，不动原始半身像。
读写：读 final/05_lord_portrait.png，写 final/05_lord_portrait_ui_64x72.png 和预览图。
用法：
    python art_tests/hero_lord_v1/tools/make_ui_portrait.py
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

FINAL = Path(__file__).resolve().parents[1] / "final"
SHEETS = Path(__file__).resolve().parents[1] / "sheets"
FONT = Path(__file__).resolve().parents[3] / "game" / "assets" / "fonts" / "NotoSansCJK-Regular.otf"
SLOT = (64, 72)


def main() -> None:
    """裁头像并输出 4 倍预览。"""
    src = Image.open(FINAL / "05_lord_portrait.png").convert("RGBA")
    bbox = src.getbbox()
    left, top, right, bottom = bbox
    crop_bottom = top + round((bottom - top) * 0.74)
    bust = src.crop((left, top, right, crop_bottom))

    scale = min(SLOT[0] / bust.width, SLOT[1] / bust.height)
    size = (max(1, round(bust.width * scale)), max(1, round(bust.height * scale)))
    bust = bust.resize(size, Image.Resampling.LANCZOS)

    icon = Image.new("RGBA", SLOT, (0, 0, 0, 0))
    icon.paste(bust, ((SLOT[0] - size[0]) // 2, (SLOT[1] - size[1]) // 2), bust)
    icon.save(FINAL / "05_lord_portrait_ui_64x72.png")
    print("ui icon:", icon.size, "alpha bbox:", icon.getchannel("A").getbbox())

    zoom = 4
    panel = Image.new("RGBA", (SLOT[0] * zoom + 48, SLOT[1] * zoom + 60), (40, 32, 24, 255))
    panel.alpha_composite(icon.resize((SLOT[0] * zoom, SLOT[1] * zoom), Image.Resampling.NEAREST), (24, 36))
    draw = ImageDraw.Draw(panel)
    draw.text((24, 8), "64×72 界面槽位 · 4x 放大", font=ImageFont.truetype(str(FONT), 14), fill=(240, 220, 170, 255))
    panel.save(SHEETS / "preview_portrait_ui_64x72.png")
    print("preview:", panel.size)


if __name__ == "__main__":
    main()
