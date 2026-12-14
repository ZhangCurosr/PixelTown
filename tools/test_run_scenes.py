#!/usr/bin/env python3
"""python tools/test_run_scenes.py

Environment: Python 3.11+, Godot 4.8 on PATH.
Does: Verify ARCH-03 negative/positive behaviors of tools/run_scenes.py using
minimal isolated Godot test projects (subset run, missing name, exit-0 without marker,
script exception, non-zero exit, and excess resource leak vs old exit warning).
Does not: Modify game/ or player saves.
Reads: tools/run_scenes.py.
Writes: Only inside tempfile.TemporaryDirectory().
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / 'tools' / 'run_scenes.py'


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


def main() -> None:
    with tempfile.TemporaryDirectory(prefix='arch03-mini-') as tmp:
        mini = Path(tmp) / 'game'
        summary_path = Path(tmp) / 'summary.json'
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
                    '\tpush_error("2 resources still in use at exit (run with --verbose for details).")\n'
                    '\tprint("ALL_MINI_TESTS_PASSED")\n'
                    '\tget_tree().quit(0)\n'
                ),
            },
        )

        code, out = _run_runner(['--game', str(mini), '--json', str(summary_path), 'ok'])
        _assert(code == 0, 'mini_ok_passes', out)
        summary = json.loads(summary_path.read_text(encoding='utf-8'))
        _assert(summary['total_scenes'] == 1 and summary['total_pass_assertions'] == 1, 'summary_json_counts', out)
        _assert('MiniRunnerTest' not in summary['user_data_dir'], 'isolated_user_data_dir', summary['user_data_dir'])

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

    print('ALL_ARCH03_RUNNER_TESTS_PASSED')


if __name__ == '__main__':
    main()
