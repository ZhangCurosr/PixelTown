#!/usr/bin/env python3
"""python tools/test_check_dependencies.py

Environment: Python 3.11+, gdtoolkit==4.8.0 (or uv run --no-project --with gdtoolkit==4.8.0).
Does: Run ARCH-01/02 automated regression cases for tools/check_dependencies.py using isolated
temporary Godot project copies (valid entry, private entry, 3-file cycle, UI->storage forwarding,
module->scene_state bypass, reverse test load, missing file, empty dir, legacy swap, stable graph
export, core->helper->gameplay, new-module->legacy-helper->storage, and exception rule scoping).
Does not: Modify game/ or player saves.
Reads: tools/check_dependencies.py and game/ (read-only copy for legacy swap check).
Writes: Only inside tempfile.TemporaryDirectory().
"""
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHECKER = ROOT / 'tools' / 'check_dependencies.py'
GAME = ROOT / 'game'


def _run_checker(project_dir: Path, *extra: str) -> tuple[int, str]:
    res = subprocess.run(
        [sys.executable, str(CHECKER), str(project_dir), *extra],
        capture_output=True,
        text=True,
        encoding='utf-8',
        errors='replace',
        check=False,
    )
    return res.returncode, res.stdout + res.stderr


def _write_files(base: Path, files: dict[str, str]) -> None:
    for rel, content in files.items():
        path = base / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding='utf-8')


def _make_valid_base(base: Path) -> None:
    _write_files(
        base,
        {
            'project.godot': 'config_version=5\n\n[application]\nrun/main_scene="res://scenes/main.tscn"\n',
            'scenes/main.tscn': '[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://app/main.gd" id="1"]\n',
            'core/clock/clock.gd': 'extends RefCounted\nfunc tick() -> int:\n\treturn 1\n',
            'modules/alpha/alpha_rules.gd': 'extends RefCounted\nstatic func value() -> int:\n\treturn 42\n',
            'modules/alpha/alpha_api.gd': (
                'extends RefCounted\n'
                'const Rules = preload("res://modules/alpha/alpha_rules.gd")\n'
                'const Clock = preload("res://core/clock/clock.gd")\n'
                'static func run() -> int:\n\treturn Rules.value()\n'
            ),
            'app/main.gd': (
                'extends Node\n'
                'const Alpha = preload("res://modules/alpha/alpha_api.gd")\n'
                'func start() -> int:\n\treturn Alpha.run()\n'
            ),
            'presentation/hud.gd': (
                'extends Control\n'
                'const AppMain = preload("res://app/main.gd")\n'
            ),
            'pillowfort/storage.gd': 'extends Node\nfunc save_it() -> void:\n\tpass\n',
            'scripts/controller/scene_state.gd': 'extends Node2D\n',
            'tests/test_sample_e2e.gd': 'extends Node\nconst Alpha = preload("res://modules/alpha/alpha_api.gd")\n',
            'tests/test_sample_e2e.tscn': '[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://tests/test_sample_e2e.gd" id="1"]\n',
        },
    )


def _assert(cond: bool, label: str, detail: str = '') -> None:
    if not cond:
        raise AssertionError(f'FAIL | {label} | {detail}')
    print(f'PASS | {label}')


def _test_mini_cases() -> None:
    # 1. Valid entry passes
    with tempfile.TemporaryDirectory(prefix='arch02-valid-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        code, out = _run_checker(root)
        _assert(code == 0 and 'errors=0' in out, 'valid_public_entry', out)

    # 2. Private module entry fails, removing restores pass
    with tempfile.TemporaryDirectory(prefix='arch02-private-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        _write_files(root, {
            'modules/beta/beta_api.gd': 'extends RefCounted\nconst R = preload("res://modules/alpha/alpha_rules.gd")\n',
        })
        code, out = _run_checker(root)
        _assert(code != 0 and 'DEP-03' in out and 'modules/beta/beta_api.gd' in out and 'modules/alpha/alpha_rules.gd' in out,
                'private_entry_rejected', out)
        _write_files(root, {
            'modules/beta/beta_api.gd': 'extends RefCounted\nconst A = preload("res://modules/alpha/alpha_api.gd")\n',
        })
        code2, out2 = _run_checker(root)
        _assert(code2 == 0, 'private_entry_fixed', out2)

    # 3. Three-file cycle fails, removing edge restores pass
    with tempfile.TemporaryDirectory(prefix='arch02-cycle-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        _write_files(root, {
            'modules/a/a_api.gd': 'extends RefCounted\nconst B = preload("res://modules/b/b_api.gd")\n',
            'modules/b/b_api.gd': 'extends RefCounted\nconst C = preload("res://modules/c/c_api.gd")\n',
            'modules/c/c_api.gd': 'extends RefCounted\nconst A = preload("res://modules/a/a_api.gd")\n',
        })
        code, out = _run_checker(root)
        _assert(code != 0 and 'DEP-04' in out and 'modules/a/a_api.gd' in out, 'three_file_cycle_rejected', out)
        _write_files(root, {'modules/c/c_api.gd': 'extends RefCounted\n'})
        code2, out2 = _run_checker(root)
        _assert(code2 == 0, 'three_file_cycle_fixed', out2)

    # 4. UI indirect forwarding to storage fails, removing restores pass
    with tempfile.TemporaryDirectory(prefix='arch02-ui-storage-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        _write_files(root, {
            'app/bridge.gd': 'extends RefCounted\nconst Store = preload("res://pillowfort/storage.gd")\n',
            'presentation/save_view.gd': 'extends Control\nconst Bridge = preload("res://app/bridge.gd")\n',
        })
        code, out = _run_checker(root)
        _assert(
            code != 0 and 'DEP-05' in out and 'presentation/save_view.gd' in out and 'pillowfort/storage.gd' in out,
            'ui_forward_to_storage_rejected',
            out,
        )
        (root / 'presentation/save_view.gd').unlink()
        code2, out2 = _run_checker(root)
        _assert(code2 == 0, 'ui_forward_to_storage_fixed', out2)

    # 5. Module bypassing via scene_state.gd fails
    with tempfile.TemporaryDirectory(prefix='arch02-scenestate-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        _write_files(root, {
            'modules/alpha/alpha_api.gd': 'extends RefCounted\nconst S = preload("res://scripts/controller/scene_state.gd")\n',
        })
        code, out = _run_checker(root)
        _assert(code != 0 and 'DEP-01' in out and 'scripts/controller/scene_state.gd' in out,
                'module_scene_state_bypass_rejected', out)

    # 6. Reverse test scene load fails, removing restores pass
    with tempfile.TemporaryDirectory(prefix='arch02-revtest-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        _write_files(root, {
            'app/main.gd': (
                'extends Node\n'
                'func launch() -> void:\n'
                '\tget_tree().change_scene_to_file("res://tests/test_sample_e2e.tscn")\n'
            ),
        })
        code, out = _run_checker(root)
        _assert(code != 0 and 'DEP-08' in out and 'tests/test_sample_e2e.tscn' in out,
                'reverse_test_load_rejected', out)
        _make_valid_base(root)
        code2, out2 = _run_checker(root)
        _assert(code2 == 0, 'reverse_test_load_fixed', out2)

    # 7. Missing file fails
    with tempfile.TemporaryDirectory(prefix='arch02-missing-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        _write_files(root, {
            'app/main.gd': 'extends Node\nconst Missing = preload("res://modules/alpha/nope.gd")\n',
        })
        code, out = _run_checker(root)
        _assert(code != 0 and 'missing' in out and 'modules/alpha/nope.gd' in out, 'missing_file_rejected', out)

    # 8. Empty directory (no GDScript files) fails
    with tempfile.TemporaryDirectory(prefix='arch02-empty-') as tmp:
        root = Path(tmp)
        _write_files(root, {'project.godot': 'config_version=5\n'})
        code, out = _run_checker(root)
        _assert(code != 0 and 'No GDScript inputs' in out, 'empty_dir_rejected', out)


def _test_legacy_swap() -> None:
    """Replacing one legacy exception with a new violation of equal count must fail."""
    with tempfile.TemporaryDirectory(prefix='arch02-swap-') as tmp:
        copy_game = Path(tmp) / 'game'
        shutil.copytree(GAME, copy_game, ignore=shutil.ignore_patterns('.godot'))
        gd_path = copy_game / 'scripts' / 'game_data.gd'
        gd_text = gd_path.read_text(encoding='utf-8')
        gd_text = gd_text.replace('return UITheme.build_theme()', 'return Theme.new()')
        gd_path.write_text(gd_text, encoding='utf-8')

        pol_path = copy_game / 'modules' / 'governance' / 'policy_api.gd'
        pol_text = pol_path.read_text(encoding='utf-8')
        pol_text = pol_text.replace(
            'extends RefCounted',
            'extends RefCounted\nconst ModalLeak = preload("res://scripts/noble_rank_modal.gd")',
        )
        pol_path.write_text(pol_text, encoding='utf-8')

        code, out = _run_checker(copy_game)
        _assert(
            code != 0 and 'DEP-01' in out and 'modules/governance/policy_api.gd' in out,
            'legacy_swap_same_count_rejected',
            out,
        )


def _test_graph_export_stable() -> None:
    """Two exports of the same tree must match, with line and module fields for each edge."""
    with tempfile.TemporaryDirectory(prefix='arch01-graph-') as tmp:
        root = Path(tmp)
        _make_valid_base(root)
        _write_files(root, {
            'scripts/controller/policy.gd': (
                'extends RefCounted\n'
                'const Api = preload("res://modules/alpha/alpha_api.gd")\n'
            ),
            'scripts/game_data.gd': (
                'extends Node\n'
                'const Buildings = preload("res://content/buildings.gd")\n'
            ),
            'content/buildings.gd': 'extends RefCounted\n',
        })
        first, second = root / 'graph1.json', root / 'graph2.json'
        code1, out1 = _run_checker(root, '--graph', str(first))
        code2, out2 = _run_checker(root, '--graph', str(second))
        _assert(code1 == 0 and code2 == 0, 'graph_export_exit_0', out1 + out2)
        _assert(first.read_bytes() == second.read_bytes(), 'graph_export_repeat_identical')

        graph = json.loads(first.read_text(encoding='utf-8'))
        for key in ('scanned_files', 'parse_failures', 'entry_point', 'autoloads',
                    'global_classes', 'omitted_syntax', 'edges'):
            _assert(key in graph, f'graph_key_{key}')
        _assert(graph['entry_point'] == 'res://scenes/main.tscn', 'graph_entry_point',
                str(graph['entry_point']))
        _assert(graph['scanned_files'] == sorted(graph['scanned_files']), 'graph_scanned_sorted')
        edges = graph['edges']
        order = lambda e: (e['source'], e['line'], e['target'] or '', e['ref_type'], e['expression'])
        _assert(edges == sorted(edges, key=order), 'graph_edges_sorted')

        def find(source: str, target: str) -> dict:
            return next((e for e in edges if e['source'] == source and e['target'] == target), {})

        policy_edge = find('scripts/controller/policy.gd', 'modules/alpha/alpha_api.gd')
        _assert(
            policy_edge.get('line') == 2
            and 'preload' in policy_edge.get('expression', '')
            and policy_edge.get('ref_type') == 'direct'
            and policy_edge.get('target_kind') == 'script'
            and policy_edge.get('source_module') == 'controller'
            and policy_edge.get('target_module') == 'modules/alpha',
            'graph_policy_edge_fields',
            str(policy_edge),
        )
        data_edge = find('scripts/game_data.gd', 'content/buildings.gd')
        _assert(
            data_edge.get('line') == 2
            and data_edge.get('target_module') == 'content'
            and data_edge.get('target_kind') == 'script',
            'graph_game_data_edge_fields',
            str(data_edge),
        )


def _test_legacy_exception_scope() -> None:
    """Keep the exact legacy storage edge, but alert when a new module hides behind it."""
    with tempfile.TemporaryDirectory(prefix='arch02-bridge-') as tmp:
        root = Path(tmp)
        _write_files(root, {
            'project.godot': 'config_version=5\n',
            'pillowfort/storage.gd': 'extends Node\n',
            'scripts/game_data.gd': (
                'extends Node\n'
                'const Store = preload("res://pillowfort/storage.gd")\n'
            ),
            'app/bridge.gd': (
                'extends RefCounted\n'
                'const Data = preload("res://scripts/game_data.gd")\n'
            ),
        })
        code, out = _run_checker(root)
        _assert(code == 0 and 'errors=0' in out and 'legacy=1' in out,
                'legacy_direct_edge_still_recorded', out)

        _write_files(root, {
            'scripts/town_policy.gd': (
                'extends RefCounted\n'
                'const Data = preload("res://scripts/game_data.gd")\n'
            ),
            'modules/governance/new_api.gd': (
                'extends RefCounted\n'
                'const Policy = preload("res://scripts/town_policy.gd")\n'
            ),
        })
        code2, out2 = _run_checker(root)
        _assert(
            code2 != 0
            and 'DEP-05' in out2
            and 'modules/governance/new_api.gd:2' in out2
            and 'scripts/town_policy.gd:2' in out2
            and 'scripts/game_data.gd:2' in out2
            and 'pillowfort/storage.gd' in out2,
            'new_module_behind_legacy_helper_rejected',
            out2,
        )


def _test_exception_rule_scope() -> None:
    """A DEP-05 storage exception must not hide a new DEP-01 path to a UI file."""
    with tempfile.TemporaryDirectory(prefix='arch02-exception-scope-') as tmp:
        root = Path(tmp)
        _write_files(root, {
            'project.godot': 'config_version=5\n',
            'app/foo.gd': (
                'extends Node\n'
                'const Data = preload("res://scripts/game_data.gd")\n'
            ),
            'scripts/game_data.gd': (
                'extends Node\n'
                'const Store = preload("res://pillowfort/storage.gd")\n'
            ),
            'pillowfort/storage.gd': (
                'extends Node\n'
                'const Leak = preload("res://presentation/leak.gd")\n'
            ),
            'presentation/leak.gd': 'extends Control\n',
        })
        code, out = _run_checker(root)
        _assert(
            code != 0
            and 'DEP-01' in out
            and 'app/foo.gd:2' in out
            and 'pillowfort/storage.gd:2' in out
            and 'presentation/leak.gd' in out,
            'storage_exception_does_not_hide_ui_path',
            out,
        )


def _test_core_helper_dep02() -> None:
    """Core reaching gameplay through a shared helper must fail and show every hop line."""
    with tempfile.TemporaryDirectory(prefix='arch02-core-helper-') as tmp:
        root = Path(tmp)
        _write_files(root, {
            'project.godot': 'config_version=5\n',
            'core/x.gd': (
                'extends RefCounted\n'
                'const Helper = preload("res://scripts/helper.gd")\n'
            ),
            'scripts/helper.gd': (
                'extends RefCounted\n'
                'const Api = preload("res://modules/b/b_api.gd")\n'
            ),
            'modules/b/b_api.gd': 'extends RefCounted\n',
        })
        code, out = _run_checker(root)
        _assert(
            code != 0
            and 'DEP-02' in out
            and 'core/x.gd:2 -> scripts/helper.gd | scripts/helper.gd:2 -> modules/b/b_api.gd' in out,
            'core_helper_dep02_with_lines',
            out,
        )


if __name__ == '__main__':
    _test_mini_cases()
    _test_legacy_swap()
    _test_graph_export_stable()
    _test_legacy_exception_scope()
    _test_exception_rule_scope()
    _test_core_helper_dep02()
    print('ALL_ARCH02_DEP_TESTS_PASSED')
