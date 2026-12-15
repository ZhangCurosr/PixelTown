#!/usr/bin/env python3
"""python tools/run_scenes.py [policy events ...] [--json SUMMARY.json] [--game DIR] [--godot EXE]

Environment: Python 3.11+, Godot 4.8 on PATH (or pass --godot).
Does: Run repository test scenes in an isolated uniquely named project copy, write a
per-scene record before and after every scene, verify user-data isolation, classify
per-scene legacy exit cleanup warnings separately from new errors, and emit both
console results and a machine-readable JSON summary. A wall-clock limit catches stalled frames.
Does not: Import resources inside the player's game/ directory or read player saves.
Reads: <game>/project.godot and <game>/tests/test_*_e2e.tscn.
Writes: Isolated temporary project copy, per-scene logs, scenes.jsonl, summary.json
(and optional --json). The partial summary is rewritten after every completed scene.
"""
import argparse
import datetime
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import traceback
from pathlib import Path

DEFAULT_GAME = Path(__file__).resolve().parents[1] / 'game'
FRAME_LIMIT = '1800'
WALL_LIMIT_SECONDS = 180
GODOT = shutil.which('godot')
MISSING_BASE = "ERROR: BuildingVisuals: missing level-1 base sprite at 'res://assets/sprites/bld_house.png'"
EXIT_RES_RE = re.compile(r'^ERROR: (\d+) resources still in use at exit \(run with --verbose for details\)\.$')
ERROR_LINE_RE = re.compile(r'^(?:ERROR:|SCRIPT ERROR:|Parse Error:|FAIL \|)')
EXPECTED_MISSING_MARKER = 'PASS | 04A_missing_lv1_returns_empty | actual='

# Recorded exit-cleanup counts from the 9471b43 and 4362516 audit runs. A scene not
# listed here, or a higher total, is a new leak and fails the run. Do not add a scene
# without a recorded log showing the same cleanup warning.
KNOWN_EXIT_RESOURCE_COUNTS = {
    'ai_dialogue': 1,
    'ai_diplomacy': 1,
    'ai_offline': 1,
    'ai_settings': 1,
    'arch23_sim_ui': 1,
    'building_visuals': 1,
    'cave': 1,
    'diplomacy': 1,
    'director': 1,
    'events': 1,
    'festivals': 1,
    'households': 1,
    'landmarks': 1,
    'museum': 1,
    'outpost': 1,
    'pets': 1,
    'policy': 1,
    'save_compat': 1,
    'surfaces': 1,
}


def _now() -> str:
    """Return the local time in ISO form for records and summaries."""
    return datetime.datetime.now().astimezone().isoformat(timespec='seconds')


def _godot_user_data_dir(project_name: str) -> Path:
    """Compute the platform-specific Godot user:// directory for project_name."""
    if sys.platform == 'win32':
        base = Path(os.environ.get('APPDATA', str(Path.home() / 'AppData' / 'Roaming')))
        return base / 'Godot' / 'app_userdata' / project_name
    if sys.platform == 'darwin':
        return Path.home() / 'Library' / 'Application Support' / 'Godot' / 'app_userdata' / project_name
    base = Path(os.environ.get('XDG_DATA_HOME', str(Path.home() / '.local' / 'share')))
    return base / 'godot' / 'app_userdata' / project_name


def _write_json_atomic(path: Path, payload: dict) -> None:
    """Write JSON through a temporary sibling so an interrupted write leaves the old file valid."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + '.tmp')
    temporary.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + '\n', encoding='utf8')
    os.replace(temporary, path)


def _append_record(path: Path, record: dict) -> None:
    """Append one flushed JSON line so completed scenes survive a later hard kill."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('a', encoding='utf8') as stream:
        stream.write(json.dumps(record, ensure_ascii=False) + '\n')
        stream.flush()
        os.fsync(stream.fileno())


def run(godot: str, game: Path, label: str, *args: str) -> tuple[int, str, Path, float]:
    """Run Godot headless and retain stdout/stderr, exit code, log path and duration."""
    log_path = game / f'{label}.log'
    start = time.perf_counter()
    with log_path.open('wb') as output:
        result = subprocess.Popen(
            [godot, '--headless', '--path', str(game), *args],
            stdout=output,
            stderr=subprocess.STDOUT,
            start_new_session=sys.platform != 'win32',
        )
        try:
            result.wait(timeout=WALL_LIMIT_SECONDS)
        except subprocess.TimeoutExpired:
            _stop_stalled_engine(result)
            output.write(f'\nERROR: {label} exceeded {WALL_LIMIT_SECONDS}s wall limit\n'.encode())
    elapsed = round(time.perf_counter() - start, 3)
    return result.returncode, log_path.read_text(encoding='utf8', errors='replace'), log_path, elapsed


def _stop_stalled_engine(process: subprocess.Popen) -> None:
    """End only this invocation, including children of Windows command wrappers."""
    if process.poll() is not None:
        return
    if sys.platform == 'win32':
        subprocess.run(['taskkill', '/PID', str(process.pid), '/T', '/F'], check=False)
    else:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            process.wait(timeout=5)
            return
    if process.poll() is None:
        process.kill()
    process.wait(timeout=5)


def _classify_diagnostics(name: str, log: str) -> tuple[list[str], list[str], list[str], int]:
    """Split log errors into recorded exit-cleanup warnings, expected negatives, and new errors."""
    lines = log.splitlines()
    exit_lines: list[str] = []
    exit_total = 0
    missing_lines: list[str] = []
    new_errors: list[str] = []

    for line in lines:
        match_exit = EXIT_RES_RE.match(line)
        if match_exit:
            exit_total += int(match_exit.group(1))
            exit_lines.append(line)
            continue
        if line == MISSING_BASE:
            missing_lines.append(line)
            continue
        if ERROR_LINE_RE.search(line):
            new_errors.append(line)

    allowed_exit = KNOWN_EXIT_RESOURCE_COUNTS.get(name, 0)
    exit_warnings: list[str] = []
    if exit_total > 0:
        if exit_total <= allowed_exit:
            exit_warnings.extend(exit_lines)
        else:
            new_errors.extend(exit_lines)

    expected_negative: list[str] = []
    allow_missing = (
        name == 'building_visuals'
        and EXPECTED_MISSING_MARKER in lines
        and len(missing_lines) == 1
    )
    if missing_lines:
        if allow_missing:
            expected_negative.extend(missing_lines)
        else:
            new_errors.extend(missing_lines)

    return exit_warnings, expected_negative, new_errors, exit_total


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


def _run_one_scene(godot: str, isolated: Path, name: str, scene: Path) -> dict:
    """Execute one test scene and collect timing, assertion counts and failure reasons."""
    code, log, log_path, elapsed = run(
        godot, isolated, scene.stem, '--quit-after', FRAME_LIMIT, f'res://tests/{scene.name}'
    )
    pass_count = sum(1 for line in log.splitlines() if line.startswith('PASS |'))
    fail_count = sum(1 for line in log.splitlines() if line.startswith('FAIL |'))
    marker_match = re.search(r'^(ALL_\w+_TESTS_PASSED)\b', log, re.M)
    marker = marker_match.group(1) if marker_match else ''
    exit_warnings, expected_negative, new_errors, exit_total = _classify_diagnostics(name, log)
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
        'exit_resource_total': exit_total,
        'known_exit_resource_limit': KNOWN_EXIT_RESOURCE_COUNTS.get(name, 0),
        'exit_warnings': exit_warnings,
        'expected_negative_errors': expected_negative,
        'new_errors': new_errors,
        'log_path': str(log_path),
    }


def _failure_record(scene: Path, start: float, exc: BaseException) -> dict:
    """Turn an unexpected runner exception into one failed scene record."""
    return {
        'name': scene.stem[5:-4],
        'scene': f'res://tests/{scene.name}',
        'passed': False,
        'exit_code': None,
        'duration_sec': round(time.perf_counter() - start, 3),
        'pass_count': 0,
        'fail_count': 0,
        'completion_marker': '',
        'exit_resource_total': 0,
        'known_exit_resource_limit': 0,
        'exit_warnings': [],
        'expected_negative_errors': [],
        'new_errors': [f'{type(exc).__name__}: {exc}'],
        'traceback': traceback.format_exc(),
        'log_path': '',
    }


def _build_summary(
    source_game: Path,
    isolated: Path,
    proj_name: str,
    user_data_dir: Path,
    godot: str,
    selected: list[str],
    results: list[dict],
    records_path: Path,
    started_at: str,
    interrupted: bool,
    interrupted_scene: str,
) -> dict:
    """Build the stable summary shape; extra keys only add interruption and record details."""
    failed = [r['name'] for r in results if not r['passed']]
    return {
        'source_game': str(source_game),
        'isolated_dir': str(isolated),
        'project_name': proj_name,
        'user_data_dir': str(user_data_dir),
        'godot': godot,
        'frame_limit': FRAME_LIMIT,
        'selected_scenes': selected,
        'expected_scenes': len(selected),
        'completed_scenes': len(results),
        'interrupted': interrupted,
        'interrupted_scene': interrupted_scene,
        'started_at': started_at,
        'finished_at': _now(),
        'scene_records_path': str(records_path),
        'total_scenes': len(results),
        'passed_count': len(results) - len(failed),
        'failed_count': len(failed),
        'failed_scenes': failed,
        'total_pass_assertions': sum(r['pass_count'] for r in results),
        'total_fail_assertions': sum(r['fail_count'] for r in results),
        'total_duration_sec': round(sum(r['duration_sec'] for r in results), 3),
        'results': results,
    }


def main(argv: list[str]) -> int:
    """Import once in an isolated copy, run selected scenes, and output summary + exit code."""
    ap = argparse.ArgumentParser(description='Run PixelTown e2e test scenes in an isolated copy.')
    ap.add_argument('names', nargs='*', help='Scene short names (default: all test_*_e2e.tscn)')
    ap.add_argument('--game', type=Path, default=DEFAULT_GAME, help='Path to Godot project (default: game/)')
    ap.add_argument('--godot', default='', help='Godot executable (default: godot on PATH)')
    ap.add_argument('--json', type=Path, default=None, help='Optional output path for JSON summary')
    ns = ap.parse_args(argv)

    godot = ns.godot or GODOT
    if not godot:
        raise SystemExit('Godot not found on PATH; pass --godot')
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
    code, log, _, _ = run(godot, isolated, 'import', '--import')
    if code or 'ERROR:' in log:
        code, log, _, _ = run(godot, isolated, 'reimport', '--import')
        if code or 'ERROR:' in log:
            raise SystemExit(f'Import failed. See {isolated / "reimport.log"}')

    targets = list(ns.names) if ns.names else list(scenes.keys())
    started_at = _now()
    summary_path = isolated / 'summary.json'
    records_path = isolated / 'scenes.jsonl'
    results: list[dict] = []
    interrupted = False
    interrupted_scene = ''

    for index, name in enumerate(targets, start=1):
        _append_record(records_path, {
            'event': 'scene_start',
            'index': index,
            'name': name,
            'scene': f'res://tests/{scenes[name].name}',
            'time': _now(),
        })
        print(f'RUN {index}/{len(targets)} {name}', flush=True)
        scene_start = time.perf_counter()
        try:
            result = _run_one_scene(godot, isolated, name, scenes[name])
        except KeyboardInterrupt:
            interrupted = True
            interrupted_scene = name
            _append_record(records_path, {
                'event': 'runner_interrupted',
                'index': index,
                'name': name,
                'time': _now(),
            })
            print(f'{name} INTERRUPTED', flush=True)
            break
        except Exception as exc:  # noqa: BLE001 - one scene must not discard earlier records
            result = _failure_record(scenes[name], scene_start, exc)
            print(f'{name} FAIL runner_error={type(exc).__name__}: {exc}', flush=True)

        results.append(result)
        _append_record(records_path, {'event': 'scene_result', 'index': index, **result})
        summary = _build_summary(
            source_game, isolated, proj_name, user_data_dir, godot,
            targets, results, records_path, started_at, interrupted, interrupted_scene,
        )
        _write_json_atomic(summary_path, summary)
        if ns.json is not None:
            _write_json_atomic(ns.json, summary)
        status = 'PASS' if result['passed'] else 'FAIL'
        print(
            f"{result['name']} {status} exit={result['exit_code']} time={result['duration_sec']:.3f}s "
            f"pass={result['pass_count']} fail={result['fail_count']} "
            f"exit_warn={len(result['exit_warnings'])}/{result['known_exit_resource_limit']} "
            f"new_err={len(result['new_errors'])} log={result['log_path']}",
            flush=True,
        )

    summary = _build_summary(
        source_game, isolated, proj_name, user_data_dir, godot,
        targets, results, records_path, started_at, interrupted, interrupted_scene,
    )
    _write_json_atomic(summary_path, summary)
    if ns.json is not None:
        _write_json_atomic(ns.json, summary)

    print(
        f"SUMMARY total={summary['completed_scenes']}/{summary['expected_scenes']} "
        f"passed={summary['passed_count']} failed={summary['failed_count']} "
        f"assertions_pass={summary['total_pass_assertions']} "
        f"duration={summary['total_duration_sec']:.3f}s records={records_path} "
        f"summary={summary_path}",
        flush=True,
    )
    if interrupted:
        return 130
    return int(bool(summary['failed_scenes']))


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
