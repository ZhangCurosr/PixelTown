#!/usr/bin/env python3
"""python tools/check_dependencies.py [game]

Python 3.11+, gdtoolkit==4.8.0. Read Godot scripts, scenes and project metadata.
Check static references and report dynamic gaps. No game writes or runtime tracing.
"""
import re
import sys
from pathlib import Path
from graphlib import CycleError, TopologicalSorter

from gdtoolkit.parser import parser
from lark import Token

SOURCE = {'.gd', '.tscn', '.tres'}
TEST = ('tests/', 'perf/')
LEGACY = 'scripts/controller/'


def references(tree, symbols):
    """Yield line numbers and script references, including unknown dynamic loads."""
    for token in tree.scan_values(lambda t: isinstance(t, Token) and t.type in ('NAME', 'TYPE_HINT')):
        if token in symbols:
            yield token.line, symbols[token]
    for node in tree.iter_subtrees():
        args = node.children
        if node.data == 'extends_stmt' and getattr(args[0], 'data', '') == 'string':
            yield node.meta.line, str(args[0].children[0])[1:-1]
        if node.data != 'standalone_call' or args[0] not in ('load', 'preload'):
            continue
        literal = getattr(args[1], 'data', '') == 'string'
        yield node.meta.line, str(args[1].children[0])[1:-1] if literal else None


def violation(src, dst):
    """Return the matching migration rule for a forbidden direct edge."""
    if dst.startswith(TEST) and not src.startswith(TEST):
        return 'DEP-08'
    if src.startswith('core/') and dst.startswith('modules/'):
        return 'DEP-02'
    if src.startswith(('core/', 'modules/')):
        if dst.startswith('presentation/') or dst.endswith('_modal.gd'):
            return 'DEP-01'
        if dst == 'pillowfort/storage.gd':
            return 'DEP-05'
    if src.startswith('modules/') and dst.startswith('modules/'):
        if src.split('/')[1] != dst.split('/')[1] and not dst.endswith('_api.gd'):
            return 'DEP-03'
    if src.startswith((LEGACY, 'modules/', 'core/', 'content/')) and dst == 'scripts/game_controller.gd':
        return 'DEP-07'
    return ''


def collect(root):
    """Read the project class registry, scenes and autoloads before checking edges."""
    project = (root / 'project.godot').read_text(encoding='utf8')
    symbols = dict(re.findall(r'(?m)^(\w+)="\*(res://[^"\n]+\.gd)"', project))
    paths = {p.relative_to(root).as_posix(): p for p in root.rglob('*')
             if p.suffix in SOURCE and '.godot' not in p.parts}
    if not any(name.endswith('.gd') for name in paths):
        raise ValueError('No GDScript inputs')
    trees, refs = {}, {}
    for name, path in paths.items():
        text = path.read_text(encoding='utf-8-sig')
        if path.suffix != '.gd':
            refs[name] = [(i, target) for i, line in enumerate(text.splitlines(), 1)
                          for target in re.findall(r'^\[ext_resource .*?path="([^"]+)"', line)]
            continue
        trees[name] = parser.parse(text, gather_metadata=True)
        for node in trees[name].find_data('classname_stmt'):
            key = str(node.children[0])
            if key in symbols:
                raise ValueError(f'Duplicate class or autoload: {key}')
            symbols[key] = 'res://' + name
    refs.update({name: list(references(tree, symbols)) for name, tree in trees.items()})
    refs['project.godot'] = [(i, dst) for i, line in enumerate(project.splitlines(), 1)
                             for dst in re.findall(r'"\*?(res://[^"]+\.(?:gd|tscn|tres))"', line)]
    return refs


def check(root):
    """Fail on new boundary violations, unresolved literal code paths or file cycles."""
    refs = collect(root)
    edges, errors, gaps = {}, [], []
    for src, rows in refs.items():
        for line, raw in rows:
            if not raw or raw.startswith('uid://'):
                gaps.append(f'{src}:{line}')
                continue
            if Path(raw).suffix not in SOURCE:
                continue
            path = root / raw[6:] if raw.startswith('res://') else root / Path(src).parent / raw
            dst = path.resolve().relative_to(root).as_posix()
            if dst == src:
                continue
            rule = violation(src, dst) if dst in refs else 'missing'
            if rule:
                errors.append(f'{rule} {src}:{line} -> {dst}')
            edges.setdefault((src, dst), line)
    graph = TopologicalSorter()
    for src, dst in edges:
        graph.add(src, dst)
    try:
        graph.prepare()
    except CycleError as exc:
        cycle = exc.args[1][::-1]
        errors.extend(f'DEP-04 {a}:{edges[a,b]} -> {b}' for a, b in zip(cycle, cycle[1:]))
    print(f'files={len(refs)} edges={len(edges)} dynamic/uid={len(gaps)} errors={len(errors)}')
    for gap in gaps:
        print('unresolved', gap)
    for error in errors:
        print(error)
    return int(bool(errors))


if __name__ == '__main__':
    directory = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / 'game'
    sys.exit(check(directory.resolve()))
