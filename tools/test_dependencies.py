#!/usr/bin/env python3
"""uv run --no-project --with gdtoolkit==4.8.0 python tools/test_dependencies.py

Python 3.11+. Exercise the real dependency checker on temporary Godot projects.
Only synthetic files are written. No Godot runtime or player data is involved.
"""
import io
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

    def test_legal_api_and_internal_call(self):
        report = self._scan({'modules/a/a_api.gd': 'modules/b/b_api.gd',
                             'modules/b/b_api.gd': 'modules/b/state.gd'}, [])
        self.assertIn('edges=2', report)

    def test_module_cycle_without_file_cycle(self):
        self._scan({'modules/a/x.gd': 'modules/b/b_api.gd',
                    'modules/b/y.gd': 'modules/a/a_api.gd'},
                   ['DEP-04', 'modules/a/x.gd:2 -> modules/b/b_api.gd',
                    'modules/b/y.gd:2 -> modules/a/a_api.gd'])

    def test_indirect_boundaries(self):
        for target, rule in [('presentation/view.gd', 'DEP-01'),
                             ('pillowfort/storage.gd', 'DEP-05'),
                             ('scripts/controller/scene_state.gd', 'DEP-07')]:
            with self.subTest(target=target):
                self._scan({'modules/a/a_api.gd': 'scripts/helper.gd', 'scripts/helper.gd': target},
                           [rule, 'modules/a/a_api.gd:2', 'scripts/helper.gd:2', target])

    def test_direct_scene_and_private_imports(self):
        self._scan({'modules/a/x.gd': 'scripts/controller/scene_state.gd',
                    'modules/b/y.gd': 'modules/a/state.gd'}, ['DEP-07', 'DEP-03'])

    def test_file_cycle_inside_module(self):
        self._scan({'modules/a/x.gd': 'modules/a/y.gd', 'modules/a/y.gd': 'modules/a/x.gd'},
                   ['DEP-04', 'modules/a/x.gd:2', 'modules/a/y.gd:2'])

    def test_helper_cannot_hide_private_state(self):
        self._scan({'modules/a/x.gd': 'scripts/helper.gd', 'scripts/helper.gd': 'modules/b/state.gd'},
                   ['DEP-03', 'modules/a/x.gd:2', 'scripts/helper.gd:2'])

    def test_core_cannot_reach_gameplay_via_helper(self):
        self._scan({'core/x.gd': 'scripts/helper.gd', 'scripts/helper.gd': 'modules/b/b_api.gd'},
                   ['DEP-02', 'core/x.gd:2', 'scripts/helper.gd:2'])

    def test_three_module_cycle_through_helper(self):
        self._scan({'modules/a/x.gd': 'scripts/helper.gd', 'scripts/helper.gd': 'modules/b/b_api.gd',
                    'modules/b/y.gd': 'modules/c/c_api.gd', 'modules/c/z.gd': 'modules/a/a_api.gd'},
                   ['DEP-04 modules', 'scripts/helper.gd:2', 'modules/b/y.gd:2', 'modules/c/z.gd:2'])


if __name__ == '__main__':
    unittest.main()
