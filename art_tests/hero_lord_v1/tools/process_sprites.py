#!/usr/bin/env python3
"""把 magpie 生成的白色底精灵图裁成游戏可用的透明像素素材。

运行环境：Python 3.10+，需要 pillow（pip install pillow）。
做什么：从纯白底图抠出主体，去白边，紧裁留 2px 边距，等比缩到指定高度，存 RGBA PNG。
不做什么：不重绘、不调色、不改游戏内文件，只读 raw/ 写 final/。
读写：读 raw/<名字>.png 或指定文件，写 final/<名字>.png。
用法：
    python art_tests/hero_lord_v1/tools/process_sprites.py --input raw/a.png --output final/a.png --height 256
    python art_tests/hero_lord_v1/tools/process_sprites.py --batch raw final --height 256
"""

from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image

BACKGROUND_TOLERANCE = 26
EDGE_MARGIN = 2


def _touches_transparency(pixels, x: int, y: int, width: int, height: int) -> bool:
    """判断这个像素是否紧贴一个完全透明的像素。"""
    for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
        if 0 <= nx < width and 0 <= ny < height and pixels[nx, ny][3] == 0:
            return True
    return False


def remove_white_background(img: Image.Image) -> Image.Image:
    """从四边向内泛洪，把接近白色的连通区域变透明，保留主体内部的白。"""
    rgba = img.convert("RGBA")
    width, height = rgba.size
    pixels = rgba.load()
    visited = bytearray(width * height)
    stack: list[tuple[int, int]] = []

    for x in range(width):
        stack.append((x, 0))
        stack.append((x, height - 1))
    for y in range(height):
        stack.append((0, y))
        stack.append((width - 1, y))

    while stack:
        x, y = stack.pop()
        if x < 0 or y < 0 or x >= width or y >= height:
            continue
        index = y * width + x
        if visited[index]:
            continue
        visited[index] = 1
        r, g, b, a = pixels[x, y]
        if a == 0:
            continue
        if min(r, g, b) < 255 - BACKGROUND_TOLERANCE:
            continue
        pixels[x, y] = (r, g, b, 0)
        stack.extend(((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)))

    return rgba


def cleanup_white_fringe(img: Image.Image) -> Image.Image:
    """删掉紧贴透明区、亮度高于 214 的残白像素，避免缩放后出现白边。"""
    rgba = img.copy()
    pixels = rgba.load()
    width, height = rgba.size
    for y in range(height):
        for x in range(width):
            r, g, b, a = pixels[x, y]
            if a == 0:
                continue
            if min(r, g, b) > 214 and _touches_transparency(pixels, x, y, width, height):
                pixels[x, y] = (r, g, b, 0)
    return rgba


def trim_to_content(img: Image.Image) -> Image.Image:
    """按不透明像素紧裁，去掉四周空白。"""
    bbox = img.getbbox()
    if bbox is None:
        raise ValueError("图片里没有不透明像素，抠底失败")
    return img.crop(bbox)


def process(src: Path, dst: Path, height: int) -> None:
    """把一张白底原图裁成透明 PNG，内容高为 height 减 4px，四边各留 2px。"""
    img = Image.open(src)
    img = remove_white_background(img)
    img = cleanup_white_fringe(img)
    img = trim_to_content(img)

    inner_height = height - EDGE_MARGIN * 2
    scale = inner_height / img.height
    target_width = max(1, round(img.width * scale))
    resized = img.resize((target_width, inner_height), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (target_width + EDGE_MARGIN * 2, height), (0, 0, 0, 0))
    canvas.paste(resized, (EDGE_MARGIN, EDGE_MARGIN), resized)

    # 缩放后把几乎透明的边缘像素清掉，保证 Alpha 干净。
    pixels = canvas.load()
    for y in range(canvas.height):
        for x in range(canvas.width):
            r, g, b, a = pixels[x, y]
            if a < 24:
                pixels[x, y] = (0, 0, 0, 0)

    dst.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(dst)
    print(f"{src.name} -> {dst}  size={canvas.size}  alpha_bbox={canvas.getchannel('A').getbbox()}")


def main() -> None:
    """读命令行参数，处理单张图或整个目录。"""
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--height", type=int, default=256)
    parser.add_argument("--batch", nargs=2, metavar=("SRC_DIR", "DST_DIR"))
    args = parser.parse_args()

    if args.batch:
        src_dir, dst_dir = Path(args.batch[0]), Path(args.batch[1])
        for src in sorted(src_dir.glob("*.png")):
            process(src, dst_dir / src.name, args.height)
        return

    if not args.input or not args.output:
        parser.error("--input 和 --output 必须同时给出，或用 --batch")
    process(args.input, args.output, args.height)


if __name__ == "__main__":
    main()
