#!/usr/bin/env python3
"""python tools/run_fast_sim.py [--seeds 101,102] [--days 5] [--out-dir DIR] [--save FILE] [--commands FILE] [--checkpoint-day N] [--resume]

Environment: Python 3.11+, Godot 4.8 on PATH.
Does: Run game/perf/fast_sim.tscn in an isolated temp project copy, support resume after interruption,
verify zero mutation to player user-data/game directories, and report measured single-day cost plus
estimated (not measured) 50-seed x 100-year batch duration.
Does not: Modify game/ or touch player saves.
Failure exit codes: 1 on Godot launch/simulation error, 2 on invalid arguments.
Example:
  python tools/run_fast_sim.py --seeds 771122 --days 5 --checkpoint-day 2 --out-dir ./sim_out
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DAYS_PER_YEAR = 20
DEFAULT_GAME = Path(__file__).resolve().parents[1] / "game"


def _godot_user_data_dir(project_name: str) -> Path:
    """Compute platform Godot user:// directory without touching the real PixelTown directory."""
    if sys.platform == "win32":
        base = Path(os.environ.get("APPDATA", str(Path.home() / "AppData" / "Roaming")))
        return base / "Godot" / "app_userdata" / project_name
    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / "Godot" / "app_userdata" / project_name
    base = Path(os.environ.get("XDG_DATA_HOME", str(Path.home() / ".local" / "share")))
    return base / "godot" / "app_userdata" / project_name


def _snapshot_tree(path: Path) -> dict[str, tuple[int, int]]:
    """Capture mtime_ns/size pairs for isolation verification."""
    if not path.exists():
        return {}
    return {
        p.relative_to(path).as_posix(): (p.stat().st_mtime_ns, p.stat().st_size)
        for p in sorted(path.rglob("*"))
        if p.is_file()
    }


def _build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description="Run isolated headless fast world simulation")
    ap.add_argument("--game", type=Path, default=DEFAULT_GAME)
    ap.add_argument("--seeds", default="202612")
    ap.add_argument("--days", type=int, default=5)
    ap.add_argument("--out-dir", type=Path, required=True)
    ap.add_argument("--save", type=Path, default=None)
    ap.add_argument("--commands", type=Path, default=None)
    ap.add_argument("--checkpoint-day", type=int, default=0)
    ap.add_argument("--resume", action="store_true")
    return ap


def main() -> int:
    """Execute isolated headless simulation runs and report per-day cost; call from CLI."""
    args = _build_parser().parse_args()
    if args.days < 1:
        print("ERROR: --days must be >= 1", file=sys.stderr)
        return 2
    godot = shutil.which("godot")
    if not godot:
        print("ERROR: godot not found on PATH", file=sys.stderr)
        return 1
    args.out_dir.mkdir(parents=True, exist_ok=True)
    player_dir = _godot_user_data_dir("PixelTown")
    before_player = _snapshot_tree(player_dir)

    with tempfile.TemporaryDirectory(prefix="PixelTown-fastsim-") as td:
        iso = Path(td) / "game"
        shutil.copytree(args.game, iso, ignore=shutil.ignore_patterns(".godot"))
        proj = iso / "project.godot"
        proj_txt = proj.read_text(encoding="utf-8")
        iso_name = f"PixelTown-fastsim-{os.getpid()}"
        proj.write_text(re.sub(r'config/name="[^"]+"', f'config/name="{iso_name}"', proj_txt, count=1), encoding="utf-8")

        imp = subprocess.run([godot, "--headless", "--path", str(iso), "--import", "--quit"], capture_output=True, text=True)
        if imp.returncode != 0:
            print(imp.stdout, imp.stderr, file=sys.stderr)
            return 1

        sim_args = [
            godot,
            "--headless",
            "--path",
            str(iso),
            "res://perf/fast_sim.tscn",
            "--",
            f"--seeds={args.seeds}",
            f"--days={args.days}",
            f"--out-dir={args.out_dir.resolve().as_posix()}",
        ]
        if args.checkpoint_day > 0:
            sim_args.append(f"--checkpoint-day={args.checkpoint_day}")
        if args.save is not None:
            sim_args.append(f"--save={args.save.resolve().as_posix()}")
        if args.commands is not None:
            sim_args.append(f"--commands={args.commands.resolve().as_posix()}")
        if args.resume:
            sim_args.append("--resume")

        res = subprocess.run(sim_args, capture_output=True, text=True)
        iso_user = _godot_user_data_dir(iso_name)
        if iso_user.exists():
            shutil.rmtree(iso_user, ignore_errors=True)
        for line in res.stdout.splitlines():
            if "FAST_SIM" in line or "ERROR:" in line:
                print(line)
        if res.returncode != 0:
            print(res.stderr, file=sys.stderr)
            return 1

    after_player = _snapshot_tree(player_dir)
    if before_player != after_player:
        print("ERROR: Player user-data directory changed during isolated run!", file=sys.stderr)
        return 1

    sum_path = args.out_dir / "summary.json"
    if sum_path.exists():
        summary = json.loads(sum_path.read_text(encoding="utf-8"))
        runs = summary.get("runs", [])
        if runs:
            avg_single_day_ms = sum(float(r.get("single_day_ms", 0.0)) for r in runs) / len(runs)
            est_50x100y_sec = (avg_single_day_ms / 1000.0) * (50 * 100 * DAYS_PER_YEAR)
            print(
                f"FAST_SIM_COST | measured_single_day_ms={avg_single_day_ms:.3f} | "
                f"ESTIMATE_50seeds_100years_sec={est_50x100y_sec:.1f} (estimated, NOT measured)"
            )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
