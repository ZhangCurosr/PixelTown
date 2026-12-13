#!/usr/bin/env python3
"""按美术风格卡的交付规则检查裁好的精灵图，输出一份可复制的检查报告。

运行环境：Python 3.10+，需要 pillow。
做什么：查尺寸、透明边距、白边、四角透明、外描边冷暖比例。
不做什么：不判断画得好不好看，也不改图。
读写：只读 final/ 和游戏里的基准图，打印报告。
用法：
    python art_tests/hero_lord_v1/tools/verify_sprites.py
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageColor

ROOT = Path(__file__).resolve().parents[3]
FINAL = Path(__file__).resolve().parents[1] / "final"
ANCHORS = [
    ROOT / "game" / "assets" / "sprites" / "unit_guard.png",
    ROOT / "game" / "assets" / "sprites" / "villager.png",
    ROOT / "game" / "assets" / "sprites" / "bld_house.png",
]
NEAR_WHITE = 226
OUTLINE = ImageColor.getrgb("#2B1C14")


def _is_clear(pixels, x: int, y: int, width: int, height: int, threshold: int) -> bool:
    """判断相邻像素是否接近全透明。"""
    if not (0 <= x < width and 0 <= y < height):
        return False
    return pixels[x, y][3] < threshold


def edge_pixels(img: Image.Image) -> list[tuple[int, int, int, int]]:
    """返回紧贴透明区域的一圈不透明像素。"""
    if img.mode != "RGBA":
        img = img.convert("RGBA")
    width, height = img.size
    pixels = img.load()
    edges: list[tuple[int, int, int, int]] = []
    for y in range(height):
        for x in range(width):
            r, g, b, a = pixels[x, y]
            if a < 200:
                continue
            if _is_clear(pixels, x - 1, y, width, height, 40) or _is_clear(pixels, x + 1, y, width, height, 40):
                edges.append((r, g, b, a))
            elif _is_clear(pixels, x, y - 1, width, height, 40) or _is_clear(pixels, x, y + 1, width, height, 40):
                edges.append((r, g, b, a))
    return edges


def inspect(path: Path) -> dict:
    """读一张图，返回尺寸、边距、白边数量和边线颜色统计。"""
    img = Image.open(path).convert("RGBA")
    width, height = img.size
    alpha = img.getchannel("A")
    bbox = alpha.getbbox() or (0, 0, 0, 0)
    left, top, right, bottom = bbox

    near_white = 0
    warm_edge = 0
    edges = edge_pixels(img)
    for r, g, b, _ in edges:
        if min(r, g, b) > NEAR_WHITE:
            near_white += 1
        if r >= g >= b and r - b > 8:
            warm_edge += 1

    pixels = img.load()
    corners = [pixels[0, 0][3], pixels[width - 1, 0][3], pixels[0, height - 1][3], pixels[width - 1, height - 1][3]]

    return {
        "name": path.name,
        "size": (width, height),
        "bbox_margin": (left, top, width - right, height - bottom),
        "near_white_edge": near_white,
        "warm_edge_ratio": round(warm_edge / max(1, len(edges)), 2),
        "corner_alpha": corners,
        "transparent_ratio": round(alpha.histogram()[0] / (width * height), 2),
    }


def main() -> None:
    """检查基准图和所有候选图，按表格打印。"""
    rows = [inspect(anchor) for anchor in ANCHORS]
    for path in sorted(FINAL.glob("*.png")):
        if path.name.endswith("_ui_64x72.png"):
            continue
        rows.append(inspect(path))
    header = f"{'文件':<24}{'尺寸':<12}{'边距(左,上,右,下)':<22}{'白边像素':<10}{'暖边占比':<10}{'四角Alpha'}"
    print(header)
    print("-" * len(header))
    for row in rows:
        print(
            f"{row['name']:<24}{str(row['size']):<12}{str(row['bbox_margin']):<22}"
            f"{row['near_white_edge']:<10}{row['warm_edge_ratio']:<10}{row['corner_alpha']}"
        )
    print()
    print("判定：白边像素应为 0；边距应为 (2, 2, 2, 2)；四角 Alpha 应为 0。")
    print(f"参考描边色 {OUTLINE}，暖边占比越高说明外圈越接近暖深棕描边。")


if __name__ == "__main__":
    main()
