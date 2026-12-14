#!/usr/bin/env python3
"""python tools/test_run_scenes.py

Environment: Python 3.11+, Godot 4.8 on PATH.
Does: Verify ARCH-03 positive/negative behaviors of tools/run_scenes.py using minimal
isolated Godot projects: subset run, mixed pass/fail batch, missing name, exit-0 without
marker, script exception, non-zero exit, per-scene exit-warning allowlist, excess resource
leak, and a hard kill that must retain the per-scene records written before the kill.
Does not: Modify game/ or player saves.
Reads: tools/run_scenes.py.
Writes: Only inside tempfile.TemporaryDirectory().
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / 'tools' / 'run_scenes.py'
RESOURCE_ERROR = '1 resources still in use at exit (run with --verbose for details).'
FAKE_ENGINE = r'''
import os
import sys
import time
from pathlib import Path

args = sys.argv[1:]
if '--import' in args:
    sys.exit(0)
game = Path(args[args.index('--path') + 1])
scene_arg = next((a for a in args if a.startswith('res://tests/')), '')
name = Path(scene_arg).stem[5:-4] if scene_arg else ''
if name == 'hang':
    marker = os.environ.get('FAKE_HANG_MARKER', '')
    if marker:
        Path(marker).write_text('started', encoding='utf-8')
    # Let the harness release this child only after the runner has exited.
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline and not Path(marker + '.release').exists():
        time.sleep(0.05)
    sys.exit(0)
if name == 'ok':
    print('PASS | fake_ok | actual=1')
    print('ALL_MINI_TESTS_PASSED')
    sys.exit(0)
if name == 'nomarker':
    print('PASS | fake_nomarker | actual=1')
    sys.exit(0)
sys.exit(3)
'''


def _assert(cond: bool, label: str, detail: str = '') -> None:
    if not cond:
        raise AssertionError(f'FAIL | {label} | {detail}')
    print(f'PASS | {label}')


def _make_mini_project(base: Path, scripts: dict[str, str]) -> None:
    (base / 'tests').mkdir(parents=True, exist_ok=True)
    (base / 'project.godot').write_text(
        'config_version=5\n\n[application]\nconfig/name="MiniRunnerTest"\n',
        encoding='utf-8',
    )
    for name, gd_code in scripts.items():
        gd_path = base / 'tests' / f'test_{name}_e2e.gd'
        tscn_path = base / 'tests' / f'test_{name}_e2e.tscn'
        gd_path.write_text(gd_code, encoding='utf-8')
        tscn_path.write_text(
            f'[gd_scene load_steps=2 format=3]\n'
            f'[ext_resource type="Script" path="res://tests/test_{name}_e2e.gd" id="1"]\n'
            f'[node name="Root" type="Node"]\nscript = ExtResource("1")\n',
            encoding='utf-8',
        )


def _run_runner(args: list[str]) -> tuple[int, str]:
    res = subprocess.run(
        [sys.executable, str(RUNNER), *args],
        capture_output=True,
        text=True,
        encoding='utf-8',
        errors='replace',
        check=False,
    )
    return res.returncode, res.stdout + res.stderr


def _make_fake_godot(base: Path) -> Path:
    """Create a cross-platform wrapper that runs FAKE_ENGINE with the same arguments."""
    script = base / 'fake_engine.py'
    script.write_text(FAKE_ENGINE, encoding='utf-8')
    if sys.platform == 'win32':
        wrapper = base / 'fake_godot.cmd'
        wrapper.write_text(
            f'@echo off\r\n"{sys.executable}" "{script}" %*\r\nexit /b %ERRORLEVEL%\r\n',
            encoding='utf-8',
        )
        return wrapper
    wrapper = base / 'fake_godot.sh'
    wrapper.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{script}" "$@"\n', encoding='utf-8')
    wrapper.chmod(0o755)
    return wrapper


def _interrupt_runner(proc: subprocess.Popen, marker: Path) -> None:
    """Stop the runner first so an interrupted child cannot be recorded as a finished scene."""
    proc.kill()
    proc.wait(timeout=5)
    Path(str(marker) + '.release').touch()


def _read_records(path: Path) -> list[dict]:
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding='utf-8').splitlines() if line.strip()]


def _check_hard_kill(base: Path, mini: Path, fake: Path) -> None:
    """Kill the runner while the second scene sleeps; the first result must already be on disk."""
    summary_path = base / 'kill-summary.json'
    marker = base / 'hang.marker'
    env = dict(os.environ)
    env['FAKE_HANG_MARKER'] = str(marker)
    proc = subprocess.Popen(
        [
            sys.executable, str(RUNNER), '--game', str(mini), '--godot', str(fake),
            '--json', str(summary_path), 'ok', 'hang',
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding='utf-8',
        errors='replace',
        env=env,
        start_new_session=sys.platform != 'win32',
    )
    try:
        deadline = time.time() + 20.0
        while time.time() < deadline and not marker.exists():
            time.sleep(0.05)
        _assert(marker.exists(), 'hard_kill_scene_started', 'fake hang scene did not start')
        _interrupt_runner(proc, marker)
        output = proc.stdout.read() if proc.stdout is not None else ''
    finally:
        if proc.poll() is None:
            _interrupt_runner(proc, marker)

    _assert(summary_path.exists(), 'hard_kill_partial_summary_written', output)
    summary = json.loads(summary_path.read_text(encoding='utf-8'))
    _assert(summary['completed_scenes'] == 1, 'hard_kill_completed_scene_count', str(summary))
    _assert(summary['expected_scenes'] == 2, 'hard_kill_expected_scene_count', str(summary))
    _assert(summary['failed_count'] == 0, 'hard_kill_no_false_failure', str(summary))
    records = _read_records(Path(summary['scene_records_path']))
    result_names = [r.get('name') for r in records if r.get('event') == 'scene_result']
    start_names = [r.get('name') for r in records if r.get('event') == 'scene_start']
    _assert(result_names == ['ok'], 'hard_kill_result_recorded', str(records))
    _assert('hang' in start_names, 'hard_kill_interrupted_scene_started', str(records))


def main() -> None:
    with tempfile.TemporaryDirectory(prefix='arch03-mini-') as tmp:
        base = Path(tmp)
        mini = base / 'game'
        summary_path = base / 'summary.json'
        _make_mini_project(
            mini,
            {
                'ok': (
                    'extends Node\n'
                    'func _ready() -> void:\n'
                    '\tprint("PASS | sample_a | actual=1")\n'
                    '\tprint("ALL_MINI_TESTS_PASSED")\n'
                    '\tget_tree().quit(0)\n'
                ),
                'nomarker': (
                    'extends Node\n'
                    'func _ready() -> void:\n'
                    '\tprint("PASS | sample_b | actual=1")\n'
                    '\tget_tree().quit(0)\n'
                ),
                'scripterr': (
                    'extends Node\n'
                    'func _ready() -> void:\n'
                    '\tvar x = null\n'
                    '\tx.nonexistent_method()\n'
                    '\tprint("ALL_MINI_TESTS_PASSED")\n'
                    '\tget_tree().quit(0)\n'
                ),
                'badexit': (
                    'extends Node\n'
                    'func _ready() -> void:\n'
                    '\tprint("ALL_MINI_TESTS_PASSED")\n'
                    '\tget_tree().quit(2)\n'
                ),
                'reserr': (
                    'extends Node\n'
                    'func _ready() -> void:\n'
                    f'\tpush_error("{RESOURCE_ERROR}")\n'
                    '\tprint("ALL_MINI_TESTS_PASSED")\n'
                    '\tget_tree().quit(0)\n'
                ),
                'cave': (
                    'extends Node\n'
                    'func _ready() -> void:\n'
                    f'\tpush_error("{RESOURCE_ERROR}")\n'
                    '\tprint("ALL_MINI_TESTS_PASSED")\n'
                    '\tget_tree().quit(0)\n'
                ),
                'households': (
                    'extends Node\n'
                    'func _ready() -> void:\n'
                    f'\tpush_error("{RESOURCE_ERROR}")\n'
                    f'\tpush_error("{RESOURCE_ERROR}")\n'
                    '\tprint("ALL_MINI_TESTS_PASSED")\n'
                    '\tget_tree().quit(0)\n'
                ),
                'hang': 'extends Node\n',
            },
        )

        code, out = _run_runner(['--game', str(mini), '--json', str(summary_path), 'ok'])
        _assert(code == 0, 'mini_ok_passes', out)
        summary = json.loads(summary_path.read_text(encoding='utf-8'))
        _assert(summary['total_scenes'] == 1 and summary['total_pass_assertions'] == 1, 'summary_json_counts', out)
        _assert('MiniRunnerTest' not in summary['user_data_dir'], 'isolated_user_data_dir', summary['user_data_dir'])
        _assert(summary['completed_scenes'] == 1 and summary['expected_scenes'] == 1, 'summary_progress_counts', out)

        code, out = _run_runner(['--game', str(mini), 'does_not_exist'])
        _assert(code != 0 and 'Unknown scene' in out, 'unknown_name_fails', out)

        code, out = _run_runner(['--game', str(mini), 'nomarker'])
        _assert(code != 0 and 'nomarker FAIL' in out, 'exit0_without_marker_fails', out)

        code, out = _run_runner(['--game', str(mini), 'scripterr'])
        _assert(code != 0 and 'scripterr FAIL' in out, 'script_exception_fails', out)

        code, out = _run_runner(['--game', str(mini), 'badexit'])
        _assert(code != 0 and 'badexit FAIL' in out, 'nonzero_exit_fails', out)

        code, out = _run_runner(['--game', str(mini), 'reserr'])
        _assert(code != 0 and 'reserr FAIL' in out, 'new_resource_error_not_ignored', out)

        code, out = _run_runner(['--game', str(mini), 'cave'])
        _assert(code == 0 and 'cave PASS' in out and 'exit_warn=1/1' in out, 'recorded_exit_warning_allowed', out)

        code, out = _run_runner(['--game', str(mini), 'households'])
        _assert(code != 0 and 'households FAIL' in out, 'exit_warning_total_above_recorded_fails', out)

        code, out = _run_runner(['--game', str(mini), '--json', str(summary_path), 'ok', 'nomarker'])
        _assert(code != 0, 'mixed_batch_nonzero_exit', out)
        summary = json.loads(summary_path.read_text(encoding='utf-8'))
        _assert(summary['total_scenes'] == 2, 'mixed_batch_total', out)
        _assert(summary['passed_count'] == 1 and summary['failed_count'] == 1, 'mixed_batch_counts', out)
        _assert(summary['failed_scenes'] == ['nomarker'], 'mixed_batch_failed_names', out)
        _assert('ok PASS' in out and 'nomarker FAIL' in out, 'mixed_batch_console', out)
        _assert(all(Path(r['log_path']).exists() for r in summary['results']), 'mixed_batch_keeps_both_logs', out)

        fake = _make_fake_godot(base)
        _check_hard_kill(base, mini, fake)

    print('ALL_ARCH03_RUNNER_TESTS_PASSED')


if __name__ == '__main__':
    main()
