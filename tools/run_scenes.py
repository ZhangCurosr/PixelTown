#!/usr/bin/env python3
"""python tools/run_scenes.py [policy events ...] [--json SUMMARY.json] [--game DIR]

Environment: Python 3.11+, Godot 4.8 on PATH.
Does: Run repository test scenes in an isolated uniquely named project copy, verify
user-data isolation, classify legacy exit cleanup warnings separately from new errors,
and emit both console results and a machine-readable JSON summary.
Does not: Import resources inside the player's game/ directory or read player saves.
Reads: <game>/project.godot and <game>/tests/test_*_e2e.tscn.
Writes: Isolated temporary project copy, per-scene logs, summary.json (and optional --json).
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

DEFAULT_GAME = Path(__file__).resolve().parents[1] / 'game'
FRAME_LIMIT = '1800'
GODOT = shutil.which('godot')
MISSING_BASE = "ERROR: BuildingVisuals: missing level-1 base sprite at 'res://assets/sprites/bld_house.png'"
EXIT_RES_RE = re.compile(r'^ERROR: (\d+) resources still in use at exit \(run with --verbose for details\)\.$')
ERROR_LINE_RE = re.compile(r'^(?:ERROR:|SCRIPT ERROR:|Parse Error:|FAIL \|)')

# Recorded AudioStream exit-cleanup limits when SfxManager autoload is active.
# Most scenes leak 1 (bgm_frontier.mp3); households clicks a UI button just before quit (2).
KNOWN_EXIT_RESOURCE_COUNTS = {
    'households': 2,
}


def _godot_user_data_dir(project_name: str) -> Path:
    """Compute the platform-specific Godot user:// directory for project_name."""
    if sys.platform == 'win32':
        base = Path(os.environ.get('APPDATA', str(Path.home() / 'AppData' / 'Roaming')))
        return base / 'Godot' / 'app_userdata' / project_name
    if sys.platform == 'darwin':
        return Path.home() / 'Library' / 'Application Support' / 'Godot' / 'app_userdata' / project_name
    base = Path(os.environ.get('XDG_DATA_HOME', str(Path.home() / '.local' / 'share')))
    return base / 'godot' / 'app_userdata' / project_name


def run(game: Path, label: str, *args: str) -> tuple[int, str, Path, float]:
    """Run Godot headless and retain stdout/stderr, exit code, log path and duration."""
    log_path = game / f'{label}.log'
    start = time.perf_counter()
    with log_path.open('wb') as output:
        result = subprocess.run(
            [GODOT, '--headless', '--path', str(game), *args],
            stdout=output,
            stderr=subprocess.STDOUT,
            check=False,
        )
    elapsed = round(time.perf_counter() - start, 3)
    return result.returncode, log_path.read_text(encoding='utf8', errors='replace'), log_path, elapsed


def _classify_diagnostics(name: str, log: str, has_sfx_autoload: bool) -> tuple[list[str], list[str], list[str]]:
    """Split log errors into known exit-cleanup warnings, expected negative checks, and new errors."""
    exit_warnings: list[str] = []
    expected_negative: list[str] = []
    new_errors: list[str] = []
    known_limit = KNOWN_EXIT_RESOURCE_COUNTS.get(name, 1 if has_sfx_autoload else 0)
    allow_missing_base = name == 'building_visuals' and 'PASS | 04A_missing_lv1_returns_empty' in log

    for line in log.splitlines():
        if not ERROR_LINE_RE.search(line):
            continue
        m_exit = EXIT_RES_RE.match(line)
        if m_exit and int(m_exit.group(1)) <= known_limit:
            exit_warnings.append(line)
            continue
        if allow_missing_base and line == MISSING_BASE:
            expected_negative.append(line)
            continue
        new_errors.append(line)
    return exit_warnings, expected_negative, new_errors


def _prepare_isolated_copy(source_game: Path) -> tuple[Path, str, Path]:
    """Copy game/ to a uniquely named directory so user:// never touches player data."""
    project_text = (source_game / 'project.godot').read_text(encoding='utf8')
    orig_match = re.search(r'(?m)^config/name="([^"]*)"', project_text)
    orig_name = orig_match.group(1) if orig_match else 'PixelTown'

    isolated = Path(tempfile.mkdtemp(prefix='PixelTown-tests-'))
    shutil.copytree(source_game, isolated, dirs_exist_ok=True, ignore=shutil.ignore_patterns('.godot'))
    project = isolated / 'project.godot'
    text, count = re.subn(
        r'(?m)^config/name=.*$',
        f'config/name="{isolated.name}"',
        project.read_text(encoding='utf8'),
    )
    if count != 1 or 'config/use_custom_user_dir=true' in text:
        raise SystemExit('Cannot isolate user data')
    project.write_text(text, encoding='utf8')

    player_dir = _godot_user_data_dir(orig_name)
    test_dir = _godot_user_data_dir(isolated.name)
    if test_dir.resolve() == player_dir.resolve():
        raise SystemExit(f'Isolation check failed: {test_dir} == {player_dir}')
    return isolated, isolated.name, test_dir


def _run_one_scene(isolated: Path, name: str, scene: Path, has_sfx_autoload: bool) -> dict:
    """Execute one test scene and collect timing, assertion counts and failure reasons."""
    code, log, log_path, elapsed = run(isolated, scene.stem, '--quit-after', FRAME_LIMIT, f'res://tests/{scene.name}')
    pass_count = sum(1 for line in log.splitlines() if line.startswith('PASS |'))
    fail_count = sum(1 for line in log.splitlines() if line.startswith('FAIL |'))
    marker_match = re.search(r'^(ALL_\w+_TESTS_PASSED)\b', log, re.M)
    marker = marker_match.group(1) if marker_match else ''
    exit_warnings, expected_negative, new_errors = _classify_diagnostics(name, log, has_sfx_autoload)
    passed = (code == 0) and bool(marker) and fail_count == 0 and not new_errors
    return {
        'name': name,
        'scene': f'res://tests/{scene.name}',
        'passed': passed,
        'exit_code': code,
        'duration_sec': elapsed,
        'pass_count': pass_count,
        'fail_count': fail_count,
        'completion_marker': marker,
        'exit_warnings': exit_warnings,
        'expected_negative_errors': expected_negative,
        'new_errors': new_errors,
        'log_path': str(log_path),
    }


def main(argv: list[str]) -> int:
    """Import once in an isolated copy, run selected scenes, and output summary + exit code."""
    ap = argparse.ArgumentParser(description='Run PixelTown e2e test scenes in an isolated copy.')
    ap.add_argument('names', nargs='*', help='Scene short names (default: all test_*_e2e.tscn)')
    ap.add_argument('--game', type=Path, default=DEFAULT_GAME, help='Path to Godot project (default: game/)')
    ap.add_argument('--json', type=Path, default=None, help='Optional output path for JSON summary')
    ns = ap.parse_args(argv)

    if not GODOT:
        raise SystemExit('Godot not found on PATH')
    source_game = ns.game.resolve()
    scenes = {p.stem[5:-4]: p for p in sorted((source_game / 'tests').glob('test_*_e2e.tscn'))}
    if not scenes:
        raise SystemExit(f'No test_*_e2e.tscn scenes found in {source_game / "tests"}')
    unknown = sorted(set(ns.names) - scenes.keys())
    if unknown:
        raise SystemExit(f'Unknown scene(s): {unknown}; expected subset of {list(scenes)}')

    isolated, proj_name, user_data_dir = _prepare_isolated_copy(source_game)
    print(f'isolated={isolated} user_data_dir={user_data_dir}', flush=True)

    # The first import generates the font cache referenced by the project theme.
    code, log, _, _ = run(isolated, 'import', '--import')
    if code or 'ERROR:' in log:
        code, log, _, _ = run(isolated, 'reimport', '--import')
        if code or 'ERROR:' in log:
            raise SystemExit(f'Import failed. See {isolated / "reimport.log"}')

    has_sfx_autoload = 'SfxManager=' in (isolated / 'project.godot').read_text(encoding='utf8')
    targets = list(ns.names) if ns.names else list(scenes.keys())
    results = [_run_one_scene(isolated, name, scenes[name], has_sfx_autoload) for name in targets]
    failed = [r['name'] for r in results if not r['passed']]

    for r in results:
        status = 'PASS' if r['passed'] else 'FAIL'
        print(
            f"{r['name']} {status} exit={r['exit_code']} time={r['duration_sec']:.3f}s "
            f"pass={r['pass_count']} fail={r['fail_count']} "
            f"exit_warn={len(r['exit_warnings'])} new_err={len(r['new_errors'])} log={r['log_path']}",
            flush=True,
        )

    summary = {
        'source_game': str(source_game),
        'isolated_dir': str(isolated),
        'project_name': proj_name,
        'user_data_dir': str(user_data_dir),
        'total_scenes': len(results),
        'passed_count': len(results) - len(failed),
        'failed_count': len(failed),
        'failed_scenes': failed,
        'total_pass_assertions': sum(r['pass_count'] for r in results),
        'total_fail_assertions': sum(r['fail_count'] for r in results),
        'total_duration_sec': round(sum(r['duration_sec'] for r in results), 3),
        'results': results,
    }
    summary_text = json.dumps(summary, ensure_ascii=False, indent=2) + '\n'
    (isolated / 'summary.json').write_text(summary_text, encoding='utf8')
    if ns.json is not None:
        ns.json.parent.mkdir(parents=True, exist_ok=True)
        ns.json.write_text(summary_text, encoding='utf8')

    print(
        f"SUMMARY total={summary['total_scenes']} passed={summary['passed_count']} "
        f"failed={summary['failed_count']} assertions_pass={summary['total_pass_assertions']} "
        f"duration={summary['total_duration_sec']:.3f}s summary={isolated / 'summary.json'}",
        flush=True,
    )
    return int(bool(failed))


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

