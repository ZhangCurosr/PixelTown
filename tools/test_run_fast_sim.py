#!/usr/bin/env python3
"""python tools/test_run_fast_sim.py

Environment: Python 3.11+ (no Godot needed; uses a fake engine).
Does: Verify tools/run_fast_sim.py reads the project name from project.godot, detects a
mutation to the real project's user-data directory, keeps a clean run successful, and
rejects --days below 1.
Does not: Modify game/ or the real player user-data directory.
Reads: tools/run_fast_sim.py.
Writes: Only inside tempfile.TemporaryDirectory().
"""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOOL = ROOT / 'tools' / 'run_fast_sim.py'
FAKE_ENGINE = r'''
import json
import os
import sys
from pathlib import Path

args = sys.argv[1:]
if '--import' in args:
    sys.exit(0)
out_arg = next((a for a in args if a.startswith('--out-dir=')), '')
out_dir = Path(out_arg.split('=', 1)[1]) if out_arg else Path('.')
scenario = os.environ.get('FAKE_SCENARIO', 'clean')
if scenario == 'touch-player':
    player_dir = Path(os.environ['FAKE_PLAYER_DIR'])
    player_dir.mkdir(parents=True, exist_ok=True)
    (player_dir / 'changed.txt').write_text('changed', encoding='utf-8')
else:
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / 'summary.json').write_text(
        json.dumps({'runs': [{'seed': 1, 'single_day_ms': 2.0}]}),
        encoding='utf-8',
    )
print('FAST_SIM_DONE | seed=1 | days=1 | single_day_ms=2.000')
'''


def _assert(cond: bool, label: str, detail: str = '') -> None:
    if not cond:
        raise AssertionError(f'FAIL | {label} | {detail}')
    print(f'PASS | {label}')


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


def _expected_player_dir(env: dict[str, str], project_name: str) -> Path:
    """Mirror the documented Godot platform paths using the isolated test environment."""
    if sys.platform == 'win32':
        return Path(env['APPDATA']) / 'Godot' / 'app_userdata' / project_name
    if sys.platform == 'darwin':
        return Path(env['HOME']) / 'Library' / 'Application Support' / 'Godot' / 'app_userdata' / project_name
    return Path(env['XDG_DATA_HOME']) / 'godot' / 'app_userdata' / project_name


def _run_tool(args: list[str], env: dict[str, str]) -> tuple[int, str]:
    res = subprocess.run(
        [sys.executable, str(TOOL), *args],
        capture_output=True,
        text=True,
        encoding='utf-8',
        errors='replace',
        check=False,
        env=env,
    )
    return res.returncode, res.stdout + res.stderr


def main() -> None:
    with tempfile.TemporaryDirectory(prefix='fastsim-tool-test-') as tmp:
        base = Path(tmp)
        mini = base / 'game'
        mini.mkdir()
        project_name = '像素镇测试'
        (mini / 'project.godot').write_text(
            f'config_version=5\n\n[application]\nconfig/name="{project_name}"\n',
            encoding='utf-8',
        )
        fake = _make_fake_godot(base)

        env = dict(os.environ)
        env['APPDATA'] = str(base / 'appdata')
        env['HOME'] = str(base / 'home')
        env['XDG_DATA_HOME'] = str(base / 'xdg')
        player_dir = _expected_player_dir(env, project_name)
        player_dir.mkdir(parents=True)
        (player_dir / 'state.txt').write_text('before', encoding='utf-8')
        env['FAKE_PLAYER_DIR'] = str(player_dir)

        out_dir = base / 'out-clean'
        env['FAKE_SCENARIO'] = 'clean'
        code, out = _run_tool(
            ['--game', str(mini), '--godot', str(fake), '--days', '1', '--out-dir', str(out_dir)],
            env,
        )
        _assert(code == 0, 'clean_run_passes', out)
        _assert('FAST_SIM_DONE' in out and 'FAST_SIM_COST' in out, 'clean_run_reports_cost', out)
        _assert(
            'FAST_SIM_ISOLATION' in out and project_name in out,
            'isolation_report_uses_project_name',
            out,
        )

        out_dir = base / 'out-touch'
        env['FAKE_SCENARIO'] = 'touch-player'
        code, out = _run_tool(
            ['--game', str(mini), '--godot', str(fake), '--days', '1', '--out-dir', str(out_dir)],
            env,
        )
        _assert(
            code != 0 and 'Player user-data directory changed' in out,
            'wrong_project_name_is_detected',
            out,
        )

        code, out = _run_tool(
            ['--game', str(mini), '--godot', str(fake), '--days', '0', '--out-dir', str(out_dir)],
            env,
        )
        _assert(code == 2 and '--days must be >= 1' in out, 'invalid_days_fails', out)

    print('ALL_FAST_SIM_TOOL_TESTS_PASSED')


if __name__ == '__main__':
    main()
