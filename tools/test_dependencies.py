#!/usr/bin/env python3
"""uv run --no-project --with gdtoolkit==4.8.0 python tools/test_dependencies.py

Python 3.11+. Exercise the real dependency checker on temporary Godot projects.
Only synthetic files are written. No Godot runtime or player data is involved.
"""
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from check_dependencies import check


class DependencyTests(unittest.TestCase):
    """Check rule decisions and source locations without changing the game."""

    def _scan(self, links, expected):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / 'project.godot').write_text('config_version=5\n', encoding='utf8')
            for name in set(links) | set(links.values()):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                text = 'extends RefCounted\n'
                if name in links:
                    text += f'const Target = preload("res://{links[name]}")\n'
                path.write_text(text, encoding='utf8')
            output = io.StringIO()
            with redirect_stdout(output):
                status = check(root)
        report = output.getvalue()
        self.assertEqual(status, int(bool(expected)), report)
        for fragment in expected:
            self.assertIn(fragment, report)
        return report

    def _scan_dep06(self, content):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            (root / 'project.godot').write_text('config_version=5\n', encoding='utf8')
            path = root / 'presentation' / 'dep06_probe.gd'
            path.parent.mkdir(parents=True)
            path.write_text(content, encoding='utf8')
            graph_path = root / 'graph.json'
            output = io.StringIO()
            with redirect_stdout(output):
                status = check(root, graph_path)
            graph = json.loads(graph_path.read_text(encoding='utf8'))
        return status, output.getvalue(), graph['dep06_manual_checks']

    def test_dep06_manual_checks_track_state_writes(self):
        content = (
            'extends Control\n'
            '\n'
            'func _ready() -> void:\n'
            '\tscene.camera = null\n'
            '\tvar same = scene.camera == null\n'
            '\tscene.resources["gold"] -= 1\n'
            '\tcontroller.x += 1\n'
            '\tcontroller.a.b = 2\n'
            '\tvar text = "scene.camera = null"\n'
            '\t# controller.x += 1\n'
            '\tp_controller.foo = 1\n'
            '\tvar diff = controller.x != 0\n'
        )
        status, report, checks = self._scan_dep06(content)
        self.assertEqual(status, 0, report)
        self.assertIn('dep06_manual=5', report)
        self.assertEqual(
            [(item['line'], item['expression']) for item in checks],
            [
                (4, 'scene.camera = null'),
                (6, 'scene.resources["gold"] -= 1'),
                (7, 'controller.x += 1'),
                (8, 'controller.a.b = 2'),
                (11, 'p_controller.foo = 1'),
            ],
        )

    def test_legal_api_and_internal_call(self):
        report = self._scan({'modules/economy/economy_api.gd': 'modules/ecology/ecology_api.gd',
                             'modules/ecology/ecology_api.gd': 'modules/ecology/state.gd'}, [])
        self.assertIn('edges=2', report)

    def test_registered_real_entries_are_public(self):
        report = self._scan({'modules/economy/economy_api.gd': 'modules/finance/ledger_api.gd'}, [])
        self.assertIn('edges=1', report)

    def test_unregistered_api_suffix_in_real_module_is_private(self):
        self._scan({'modules/finance/ledger_api.gd': 'modules/finance/state.gd',
                    'modules/finance/fake_api.gd': 'modules/finance/state.gd',
                    'modules/economy/economy_api.gd': 'modules/finance/fake_api.gd'},
                   ['DEP-03', 'modules/economy/economy_api.gd:2 -> modules/finance/fake_api.gd'])

    def test_unregistered_module_api_is_private(self):
        self._scan({'modules/payments/payments_api.gd': 'modules/payments/state.gd',
                    'modules/economy/economy_api.gd': 'modules/payments/payments_api.gd'},
                   ['DEP-03', 'modules/economy/economy_api.gd:2 -> modules/payments/payments_api.gd'])

    def test_old_fixture_module_api_is_private(self):
        self._scan({'modules/a/a_api.gd': 'modules/a/state.gd',
                    'modules/economy/economy_api.gd': 'modules/a/a_api.gd'},
                   ['DEP-03', 'modules/economy/economy_api.gd:2 -> modules/a/a_api.gd'])

    def test_module_cycle_without_file_cycle(self):
        self._scan({'modules/economy/x.gd': 'modules/ecology/ecology_api.gd',
                    'modules/ecology/y.gd': 'modules/economy/economy_api.gd'},
                   ['DEP-04', 'modules/economy/x.gd:2 -> modules/ecology/ecology_api.gd',
                    'modules/ecology/y.gd:2 -> modules/economy/economy_api.gd'])

    def test_indirect_boundaries(self):
        for target, rule in [('presentation/view.gd', 'DEP-01'),
                             ('pillowfort/storage.gd', 'DEP-05'),
                             ('scripts/controller/scene_state.gd', 'DEP-07')]:
            with self.subTest(target=target):
                self._scan({'modules/economy/economy_api.gd': 'scripts/helper.gd', 'scripts/helper.gd': target},
                           [rule, 'modules/economy/economy_api.gd:2', 'scripts/helper.gd:2', target])

    def test_direct_scene_and_private_imports(self):
        self._scan({'modules/economy/x.gd': 'scripts/controller/scene_state.gd',
                    'modules/ecology/y.gd': 'modules/economy/state.gd'}, ['DEP-07', 'DEP-03'])

    def test_file_cycle_inside_module(self):
        self._scan({'modules/economy/x.gd': 'modules/economy/y.gd', 'modules/economy/y.gd': 'modules/economy/x.gd'},
                   ['DEP-04', 'modules/economy/x.gd:2', 'modules/economy/y.gd:2'])

    def test_helper_cannot_hide_private_state(self):
        self._scan({'modules/economy/x.gd': 'scripts/helper.gd', 'scripts/helper.gd': 'modules/ecology/state.gd'},
                   ['DEP-03', 'modules/economy/x.gd:2', 'scripts/helper.gd:2'])

    def test_core_cannot_reach_gameplay_via_helper(self):
        self._scan({'core/x.gd': 'scripts/helper.gd', 'scripts/helper.gd': 'modules/ecology/ecology_api.gd'},
                   ['DEP-02', 'core/x.gd:2', 'scripts/helper.gd:2'])

    def test_three_module_cycle_through_helper(self):
        self._scan({'modules/economy/x.gd': 'scripts/helper.gd', 'scripts/helper.gd': 'modules/ecology/ecology_api.gd',
                    'modules/ecology/y.gd': 'modules/production/production_api.gd', 'modules/production/z.gd': 'modules/economy/economy_api.gd'},
                   ['DEP-04 modules', 'scripts/helper.gd:2', 'modules/ecology/y.gd:2', 'modules/production/z.gd:2'])


if __name__ == '__main__':
    unittest.main()
