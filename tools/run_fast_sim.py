#!/usr/bin/env python3
"""python tools/run_fast_sim.py [--seeds 101,102] [--days 5] [--out-dir DIR] [--save FILE] [--commands FILE] [--checkpoint-day N] [--resume] [--godot EXE]

Environment: Python 3.11+, Godot 4.8 on PATH (or pass --godot).
Does: Run game/perf/fast_sim.tscn in an isolated temp project copy, support resume after interruption,
verify zero mutation to the actual project's user-data directory (name read from project.godot),
and report measured single-day cost plus estimated (not measured) 50-seed x 100-year batch duration.
Does not: Modify game/ or touch player saves.
Failure exit codes: 1 on Godot launch/simulation/isolation error, 2 on invalid arguments.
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
    """Compute platform Godot user:// directory without touching the real project directory."""
    if sys.platform == "win32":
        base = Path(os.environ.get("APPDATA", str(Path.home() / "AppData" / "Roaming")))
        return base / "Godot" / "app_userdata" / project_name
    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / "Godot" / "app_userdata" / project_name
    base = Path(os.environ.get("XDG_DATA_HOME", str(Path.home() / ".local" / "share")))
    return base / "godot" / "app_userdata" / project_name


def _read_project_name(project_file: Path) -> str:
    """Read config/name and reject custom user dirs that the isolation check cannot cover."""
    text = project_file.read_text(encoding="utf-8")
    if "config/use_custom_user_dir=true" in text:
        raise SystemExit("Cannot verify isolation for a project with use_custom_user_dir=true")
    match = re.search(r'(?m)^config/name="([^"]*)"', text)
    if match is None:
        raise SystemExit(f"Cannot find config/name in {project_file}")
    return match.group(1)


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
    ap.add_argument("--godot", default="", help="Godot executable (default: godot on PATH)")
    ap.add_argument("--seeds", default="202612")
    ap.add_argument("--days", type=int, default=5)
    ap.add_argument("--out-dir", type=Path, required=True)
    ap.add_argument("--save", type=Path, default=None)
    ap.add_argument("--commands", type=Path, default=None)
    ap.add_argument("--checkpoint-day", type=int, default=0)
    ap.add_argument("--resume", action="store_true")
    return ap


def _run_simulation(args: argparse.Namespace, godot: str, player_dir: Path) -> int:
    """Copy the project, run the simulation and return a process result code."""
    result_code = 1
    isolated_user: Path | None = None
    with tempfile.TemporaryDirectory(prefix="PixelTown-fastsim-") as td:
        iso = Path(td) / "game"
        shutil.copytree(args.game, iso, ignore=shutil.ignore_patterns(".godot"))
        project = iso / "project.godot"
        iso_name = Path(td).name
        if _godot_user_data_dir(iso_name).exists():
            print("ERROR: isolated user directory already exists", file=sys.stderr)
            return 1
        original_text = project.read_text(encoding="utf-8")
        text, count = re.subn(
            r'(?m)^config/name=.*$',
            f'config/name="{iso_name}"',
            original_text,
        )
        if count != 1 or "config/use_custom_user_dir=true" in text:
            print("ERROR: cannot isolate the copied project user data", file=sys.stderr)
            return 2
        project.write_text(text, encoding="utf-8")

        try:
            import_result = subprocess.run(
                [godot, "--headless", "--path", str(iso), "--import", "--quit"],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            if import_result.returncode != 0:
                print(import_result.stdout, import_result.stderr, file=sys.stderr)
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

            sim_result = subprocess.run(
                sim_args,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            log_lines = sim_result.stdout.splitlines()
            print('\n'.join(line for line in log_lines if 'FAST_SIM' in line or 'ERROR:' in line))
            if sim_result.returncode != 0 or 'SCRIPT ERROR:' in sim_result.stdout + sim_result.stderr:
                print(sim_result.stderr, file=sys.stderr)
                return 1
            result_code = 0
        finally:
            isolated_user = _godot_user_data_dir(iso_name)
            if isolated_user.exists() and isolated_user.resolve() != player_dir.resolve():
                shutil.rmtree(isolated_user, ignore_errors=True)
    return result_code


def _validate_inputs(args: argparse.Namespace) -> None:
    """Reject invalid paths and data before Godot can silently start a fresh run."""
    if not re.fullmatch(r'-?\d+(,-?\d+)*', args.seeds):
        raise ValueError('--seeds must contain comma-separated integers')
    if args.save is not None:
        save = json.loads(args.save.read_text(encoding='utf-8'))
        if not isinstance(save, dict) or not save:
            raise ValueError('--save requires a nonempty JSON object')
    if args.commands is not None:
        commands = json.loads(args.commands.read_text(encoding='utf-8'))
        if not isinstance(commands, list) or not all(isinstance(cmd, dict) for cmd in commands):
            raise ValueError('--commands requires a JSON array of objects')


def main() -> int:
    """Execute one isolated headless simulation; call from CLI."""
    args = _build_parser().parse_args()
    if args.days < 1:
        print("ERROR: --days must be >= 1", file=sys.stderr)
        return 2
    godot = args.godot or shutil.which("godot")
    if not godot:
        print("ERROR: godot not found on PATH; pass --godot", file=sys.stderr)
        return 1
    try:
        _validate_inputs(args)
        project_name = _read_project_name(args.game / "project.godot")
    except (OSError, ValueError) as exc:
        print(f"ERROR: invalid input: {exc}", file=sys.stderr)
        return 2
    player_dir = _godot_user_data_dir(project_name)
    before_player = _snapshot_tree(player_dir)
    args.out_dir.mkdir(parents=True, exist_ok=True)

    sum_path = args.out_dir / "summary.json"
    previous = sum_path.stat().st_mtime_ns if sum_path.exists() else None
    result_code = _run_simulation(args, godot, player_dir)
    after_player = _snapshot_tree(player_dir)
    if before_player != after_player:
        print(
            f"ERROR: Player user-data directory changed during isolated run: {player_dir}",
            file=sys.stderr,
        )
        return 1
    print(
        f"FAST_SIM_ISOLATION | project={project_name} | player_dir={player_dir} | unchanged=true"
    )
    if result_code != 0:
        return result_code

    if not sum_path.exists() or sum_path.stat().st_mtime_ns == previous:
        print("ERROR: simulation produced no new summary", file=sys.stderr)
        return 1
    try:
        summary = json.loads(sum_path.read_text(encoding="utf-8"))
        runs = summary["runs"]
        costs = [float(r["single_day_ms"]) for r in runs]
    except (OSError, KeyError, TypeError, ValueError) as exc:
        print(f"ERROR: invalid simulation summary: {exc}", file=sys.stderr)
        return 1
    if not costs:
        return 0 if args.resume else 1
    avg_single_day_ms = sum(costs) / len(costs)
    est_50x100y_sec = (avg_single_day_ms / 1000.0) * (50 * 100 * DAYS_PER_YEAR)
    print(
        f"FAST_SIM_COST | measured_single_day_ms={avg_single_day_ms:.3f} | "
        f"ESTIMATE_50seeds_100years_sec={est_50x100y_sec:.1f} (estimated, NOT measured)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
