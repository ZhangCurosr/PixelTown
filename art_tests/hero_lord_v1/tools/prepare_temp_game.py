#!/usr/bin/env python3
"""准备一份临时游戏副本，换入候选英雄，并改成独立项目名，避免碰正式存档。

运行环境：Python 3.10+，需要 pillow（只用来打印换入图的尺寸）。
做什么：把 game/ 复制到临时目录（跳过 .godot），改 project.godot 的项目名，覆盖 unit_hero.png。
不做什么：不启动游戏、不删原目录、不改正式 game/ 和正式存档。
读写：读 --game 和 --hero，写 --dest；--dest 已存在时直接报错退出。
用法：
    python art_tests/hero_lord_v1/tools/prepare_temp_game.py --game game --hero art_tests/hero_lord_v1/final/04_lord_blue_v2.png --dest C:/Temp/pixeltown_check/game
"""

from __future__ import annotations

import argparse
import re
import shutil
from pathlib import Path

from PIL import Image

PROJECT_NAME = "PixelTown Art Check"


def prepare(game_dir: Path, hero: Path, dest: Path) -> None:
    """复制游戏目录，改项目名，换英雄图。"""
    if dest.exists():
        raise FileExistsError(f"目标已存在，先换个目录或自己删：{dest}")
    shutil.copytree(game_dir, dest, ignore=shutil.ignore_patterns(".godot"))

    project = dest / "project.godot"
    text = project.read_text(encoding="utf-8")
    new_text = re.sub(r'config/name="[^"]*"', f'config/name="{PROJECT_NAME}"', text, count=1)
    if new_text == text:
        raise ValueError("project.godot 里没找到 config/name")
    project.write_text(new_text, encoding="utf-8")

    target = dest / "assets" / "sprites" / "unit_hero.png"
    shutil.copyfile(hero, target)
    print(f"项目名: {PROJECT_NAME}")
    print(f"英雄图: {Image.open(target).size}")


def main() -> None:
    """读命令行参数并准备副本。"""
    parser = argparse.ArgumentParser()
    parser.add_argument("--game", type=Path, required=True, help="正式游戏目录，如 game/")
    parser.add_argument("--hero", type=Path, required=True, help="要换入的候选 PNG")
    parser.add_argument("--dest", type=Path, required=True, help="临时游戏目录，必须不存在")
    args = parser.parse_args()
    prepare(args.game, args.hero, args.dest)
    print(f"下一步: godot --headless --path {args.dest} --import")


if __name__ == "__main__":
    main()
