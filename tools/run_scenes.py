#!/usr/bin/env python3
"""python tools/run_scenes.py [policy events ...]

Python 3.11+ and Godot 4.8 on PATH. Run repository test scenes in a uniquely
named copy, retaining logs and saves there for diagnosis. No player save reads.
"""
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

GAME = Path(__file__).resolve().parents[1] / 'game'
FRAME_LIMIT = '1800'
GODOT = shutil.which('godot')
MISSING_BASE = "ERROR: BuildingVisuals: missing level-1 base sprite at 'res://assets/sprites/bld_house.png'"


def run(game, label, *args):
    """Keep both Godot output streams and the exit status for each scene."""
    log = game / f'{label}.log'
    with log.open('wb') as output:
        result = subprocess.run([GODOT, '--headless', '--path', str(game), *args],
                                stdout=output, stderr=subprocess.STDOUT, check=False)
    return result.returncode, log.read_text(encoding='utf8', errors='replace')


def main(names):
    """Import once, reject absent scenes and require explicit test completion."""
    if not GODOT:
        raise SystemExit('Godot not found on PATH')
    scenes = {p.stem[5:-4]: p for p in sorted((GAME / 'tests').glob('test_*_e2e.tscn'))}
    if not scenes or set(names) - scenes.keys():
        raise SystemExit(f'Expected one of {list(scenes)}')
    game = Path(tempfile.mkdtemp(prefix='PixelTown-tests-'))
    print(game, flush=True)
    shutil.copytree(GAME, game, dirs_exist_ok=True, ignore=shutil.ignore_patterns('.godot'))
    project = game / 'project.godot'
    text, count = re.subn(r'(?m)^config/name=.*$', f'config/name="{game.name}"',
                          project.read_text(encoding='utf8'))
    if count != 1 or 'config/use_custom_user_dir=true' in text:
        raise SystemExit('Cannot isolate user data')
    project.write_text(text, encoding='utf8')
    # The first import generates the font cache referenced by the project theme.
    code, log = run(game, 'import', '--import')
    if code or 'ERROR:' in log:
        code, log = run(game, 'reimport', '--import')
        if code or 'ERROR:' in log:
            raise SystemExit('Import failed. See reimport.log')
    failed = []
    for name in names or scenes:
        scene = scenes[name]
        code, log = run(game, scene.stem, '--quit-after', FRAME_LIMIT, f'res://tests/{scene.name}')
        errors = [line for line in log.splitlines() if 'ERROR:' in line or 'FAIL |' in line]
        unexpected = [line for line in errors if not re.match(r'^ERROR: 1 resources still in use at exit', line)]
        # This negative case injects a resolver that reports every sprite missing.
        if name == 'building_visuals' and 'PASS | 04A_missing_lv1_returns_empty' in log:
            if MISSING_BASE in unexpected:
                unexpected.remove(MISSING_BASE)
        passed = not code and not unexpected and re.search(r'^ALL_\w+_TESTS_PASSED', log, re.M)
        print(name, 'PASS' if passed else 'FAIL', 'exit', code, 'diagnostics', len(errors), flush=True)
        if not passed:
            failed.append(name)
    return int(bool(failed))


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
