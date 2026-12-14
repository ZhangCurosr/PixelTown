#!/usr/bin/env python3
"""python tools/check_dependencies.py [game] [--graph [OUT.json]]

Environment: Python 3.11+, gdtoolkit==4.8.0.
Does: Read Godot scripts, scenes, resources and project.godot; export a deterministic
dependency graph and check static architecture boundaries without executing Godot.
Does not: Write to game/ or player saves, or trace runtime signal/dictionary mutations.
Reads: <game>/project.godot, *.gd, *.tscn, *.tres and tools/legacy_dependencies.txt.
Writes: Optional JSON graph file when --graph <path> is given.
"""
import argparse
import json
import re
import sys
from collections import Counter, deque
from graphlib import CycleError, TopologicalSorter
from pathlib import Path

from gdtoolkit.parser import parser
from lark import Token

CODE_SUFFIXES = {'.gd', '.tscn', '.tres'}
ASSET_SUFFIXES = {'.png', '.jpg', '.jpeg', '.webp', '.ogg', '.wav', '.mp3', '.ttf', '.otf', '.svg'}
ALL_TARGETS = CODE_SUFFIXES | ASSET_SUFFIXES
TEST = ('tests/', 'perf/')
LEGACY = 'scripts/controller/'

OMITTED_SYNTAX = [
    'Variable-built resource paths passed to load()/ResourceLoader.load()/ResourceLoader.exists()',
    'String-based Object.call()/call_deferred()/connect() target resolution',
    'Dynamic Dictionary/Variant method dispatch and runtime signal subscriptions',
    'uid:// references without parsed .uid/.import reverse index',
]

_RESOURCE_LOADER_CALLS = {'load', 'exists', 'has_cached'}
_SCENE_CHANGE_CALLS = {'change_scene_to_file'}
_FORWARD_CALLS = {'call', 'call_deferred', 'callv'}


def module_of(rel_path: str | None) -> str | None:
    """Map a game-relative path to its architectural module label."""
    if not rel_path:
        return None
    if rel_path == 'project.godot':
        return 'project'
    parts = rel_path.split('/')
    if parts[0] in ('core', 'modules') and len(parts) >= 2:
        return f'{parts[0]}/{parts[1]}'
    if parts[0] == 'scripts' and len(parts) >= 2 and parts[1] == 'controller':
        return 'controller'
    if len(parts) >= 2:
        return parts[0]
    return 'root'


def _line_expr(lines: list[str] | None, line_no: int, fallback: str) -> str:
    """Return the trimmed source line at 1-based line_no, or fallback."""
    if lines and 1 <= line_no <= len(lines):
        return lines[line_no - 1].strip()
    return fallback


def _extract_preloaded_aliases(tree) -> dict[str, str]:
    """Collect local const Alias = preload('res://...') bindings in a script AST."""
    aliases: dict[str, str] = {}
    for node in tree.find_data('const_assigned'):
        if len(node.children) < 2:
            continue
        name_tok = node.children[0]
        expr_node = node.children[1]
        for call in expr_node.find_data('standalone_call'):
            args = call.children
            if len(args) >= 2 and str(args[0]) == 'preload' and getattr(args[1], 'data', '') == 'string':
                aliases[str(name_tok)] = str(args[1].children[0])[1:-1]
                break
    return aliases


def _in_func_body(node, func_ranges: list[tuple[int, int]]) -> bool:
    """Check whether line number falls inside any function body."""
    line_no = getattr(node.meta, 'line', 0)
    return any(start <= line_no <= end for start, end in func_ranges)


def _func_line_ranges(tree) -> list[tuple[int, int]]:
    """Compute (start_line, end_line) spans for all func_def nodes."""
    ranges: list[tuple[int, int]] = []
    for fn in tree.find_data('func_def'):
        start = getattr(fn.meta, 'line', 0)
        end = getattr(fn.meta, 'end_line', start)
        if start:
            ranges.append((start, end))
    return ranges


def references(tree, symbols, lines: list[str] | None = None):
    """Yield edge records with line, expression, raw target and reference type."""
    aliases = _extract_preloaded_aliases(tree)
    func_ranges = _func_line_ranges(tree)

    for token in tree.scan_values(lambda t: isinstance(t, Token) and t.type in ('NAME', 'TYPE_HINT')):
        name = str(token)
        if name in symbols:
            expr = _line_expr(lines, token.line, name)
            yield {'line': token.line, 'expr': expr, 'raw': symbols[name], 'ref_type': 'direct'}

    for node in tree.iter_subtrees():
        args = node.children
        line_no = getattr(node.meta, 'line', 0)
        if node.data == 'extends_stmt' and args:
            first = args[0]
            if getattr(first, 'data', '') == 'string':
                raw = str(first.children[0])[1:-1]
                yield {'line': line_no, 'expr': _line_expr(lines, line_no, f'extends "{raw}"'),
                       'raw': raw, 'ref_type': 'direct'}
        elif node.data == 'standalone_call' and len(args) >= 2 and str(args[0]) in ('load', 'preload'):
            arg0 = str(args[0])
            is_lit = getattr(args[1], 'data', '') == 'string'
            raw = str(args[1].children[0])[1:-1] if is_lit else None
            ref_type = 'direct' if is_lit else 'dynamic'
            yield {'line': line_no, 'expr': _line_expr(lines, line_no, f'{arg0}(...)'),
                   'raw': raw, 'ref_type': ref_type}
        elif node.data == 'getattr_call' and args:
            attr_node = args[0]
            if getattr(attr_node, 'data', '') != 'getattr' or len(attr_node.children) < 3:
                continue
            recv = str(attr_node.children[0])
            method = str(attr_node.children[-1])
            expr = _line_expr(lines, line_no, f'{recv}.{method}(...)')
            if recv == 'ResourceLoader' and method in _RESOURCE_LOADER_CALLS and len(args) >= 2:
                is_lit = getattr(args[1], 'data', '') == 'string'
                raw = str(args[1].children[0])[1:-1] if is_lit else None
                yield {'line': line_no, 'expr': expr, 'raw': raw,
                       'ref_type': 'direct' if is_lit else 'dynamic'}
            elif method in _SCENE_CHANGE_CALLS and len(args) >= 2:
                is_lit = getattr(args[1], 'data', '') == 'string'
                raw = str(args[1].children[0])[1:-1] if is_lit else None
                yield {'line': line_no, 'expr': expr, 'raw': raw,
                       'ref_type': 'runtime_forward' if is_lit else 'dynamic'}
            elif recv in aliases:
                ref_type = 'runtime_forward' if _in_func_body(node, func_ranges) else 'direct'
                yield {'line': line_no, 'expr': expr, 'raw': aliases[recv], 'ref_type': ref_type}
            elif method in _FORWARD_CALLS:
                yield {'line': line_no, 'expr': expr, 'raw': None, 'ref_type': 'runtime_forward', 'kind': 'callable'}
        elif node.data == 'getattr' and len(args) >= 3:
            recv = str(args[0])
            member = str(args[-1])
            if recv in aliases and getattr(node.children[1], 'value', '') == '.':
                expr = _line_expr(lines, line_no, f'{recv}.{member}')
                ref_type = 'runtime_forward' if _in_func_body(node, func_ranges) else 'direct'
                yield {'line': line_no, 'expr': expr, 'raw': aliases[recv], 'ref_type': ref_type}


def _resolve_target(root: Path, src: str, raw: str | None) -> tuple[str | None, str]:
    """Resolve a raw res:// or relative path against root and classify target kind."""
    if not raw:
        return None, 'dynamic'
    if raw.startswith('uid://'):
        return None, 'uid'
    suffix = Path(raw).suffix.lower()
    if suffix not in ALL_TARGETS:
        return None, 'other'
    try:
        path = root / raw[6:] if raw.startswith('res://') else root / Path(src).parent / raw
        dst = path.resolve().relative_to(root.resolve()).as_posix()
    except ValueError:
        return raw, 'external'
    if suffix in CODE_SUFFIXES:
        kind = 'script' if suffix == '.gd' else ('scene' if suffix == '.tscn' else 'resource')
    else:
        kind = 'asset'
    return dst, kind


def _parse_project_godot(text: str) -> tuple[str | None, dict[str, str], list[dict]]:
    """Extract main_scene entry, autoloads and resource edges from project.godot."""
    entry_point: str | None = None
    autoloads: dict[str, str] = {}
    rows: list[dict] = []
    section = ''
    for idx, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith('[') and stripped.endswith(']'):
            section = stripped[1:-1]
            continue
        if not stripped or stripped.startswith(';'):
            continue
        m_main = re.match(r'^run/main_scene="([^"]+)"', stripped)
        if section == 'application' and m_main:
            entry_point = m_main.group(1)
            rows.append({'line': idx, 'expr': stripped, 'raw': entry_point, 'ref_type': 'entry'})
            continue
        m_auto = re.match(r'^(\w+)="\*?(res://[^"]+\.gd)"', stripped)
        if section == 'autoload' and m_auto:
            autoloads[m_auto.group(1)] = m_auto.group(2)
            rows.append({'line': idx, 'expr': stripped, 'raw': m_auto.group(2), 'ref_type': 'autoload'})
            continue
        for dst in re.findall(r'"\*?(res://[^"]+\.[a-zA-Z0-9]+)"', stripped):
            rows.append({'line': idx, 'expr': stripped, 'raw': dst, 'ref_type': 'direct'})
    return entry_point, autoloads, rows


def _make_edge(root: Path, src: str, row: dict, known_files: set[str]) -> dict:
    """Build a complete edge dictionary with modules and target classification."""
    raw = row.get('raw')
    if row.get('kind') == 'callable':
        dst, kind = None, 'callable'
    else:
        dst, kind = _resolve_target(root, src, raw)
    if dst and kind in ('script', 'scene', 'resource', 'asset'):
        exists = (dst in known_files) if kind in ('script', 'scene', 'resource') else (root / dst).is_file()
        if not exists:
            kind = 'missing'
    return {
        'source': src,
        'line': int(row['line']),
        'expression': row['expr'],
        'target': dst,
        'raw_target': raw,
        'ref_type': row['ref_type'],
        'target_kind': kind,
        'source_module': module_of(src),
        'target_module': module_of(dst) if dst else None,
    }


def _scan_scene_or_resource(lines: list[str]) -> list[dict]:
    """Extract [ext_resource] references from a .tscn or .tres file."""
    rows: list[dict] = []
    for idx, line in enumerate(lines, 1):
        for target in re.findall(r'^\[ext_resource .*?path="([^"]+)"', line):
            rows.append({'line': idx, 'expr': line.strip(), 'raw': target, 'ref_type': 'direct'})
    return rows


def collect(root: Path) -> dict:
    """Read project metadata, scripts, scenes and resources into a deterministic graph."""
    project_file = root / 'project.godot'
    if not project_file.is_file():
        raise ValueError(f'Missing project.godot in {root}')
    entry_point, autoloads, project_rows = _parse_project_godot(project_file.read_text(encoding='utf8'))
    symbols: dict[str, str] = dict(autoloads)

    paths = {
        p.relative_to(root).as_posix(): p
        for p in sorted(root.rglob('*'))
        if p.suffix.lower() in CODE_SUFFIXES and '.godot' not in p.parts
    }
    if not any(name.endswith('.gd') for name in paths):
        raise ValueError('No GDScript inputs')

    trees = {}
    lines_map: dict[str, list[str]] = {}
    raw_refs: dict[str, list[dict]] = {}
    global_classes: dict[str, str] = {}
    parse_failures: list[dict[str, str]] = []

    for name in sorted(paths):
        path = paths[name]
        text = path.read_text(encoding='utf-8-sig')
        lines = text.splitlines()
        lines_map[name] = lines
        if path.suffix.lower() != '.gd':
            raw_refs[name] = _scan_scene_or_resource(lines)
            continue
        try:
            tree = parser.parse(text, gather_metadata=True)
        except Exception as exc:  # noqa: BLE001 - report parse failure per file
            parse_failures.append({'file': name, 'error': str(exc)})
            raw_refs[name] = []
            continue
        trees[name] = tree
        for node in tree.find_data('classname_stmt'):
            key = str(node.children[0])
            if key in symbols:
                raise ValueError(f'Duplicate class or autoload: {key}')
            symbols[key] = 'res://' + name
            global_classes[key] = name

    for name, tree in sorted(trees.items()):
        raw_refs[name] = list(references(tree, symbols, lines_map[name]))
    raw_refs['project.godot'] = project_rows

    known_files = set(paths.keys()) | {'project.godot'}
    seen_keys: set[tuple] = set()
    edges: list[dict] = []
    for src in sorted(raw_refs):
        for row in raw_refs[src]:
            edge = _make_edge(root, src, row, known_files)
            if edge['target'] == src:
                continue
            dedup_key = (edge['source'], edge['line'], edge['target'], edge['ref_type'], edge['expression'])
            if dedup_key in seen_keys:
                continue
            seen_keys.add(dedup_key)
            edges.append(edge)

    edges.sort(key=lambda e: (e['source'], e['line'], e['target'] or '', e['ref_type'], e['expression']))
    return {
        'scanned_files': sorted(known_files),
        'parse_failures': parse_failures,
        'dep06_manual_checks': _collect_dep06_manual_checks(trees, lines_map),
        'entry_point': entry_point,
        'autoloads': dict(sorted(autoloads.items())),
        'global_classes': dict(sorted(global_classes.items())),
        'omitted_syntax': list(OMITTED_SYNTAX),
        'edges': edges,
    }


_UI_SCRIPTS = {
    'scripts/title_screen.gd',
    'scripts/world_renderer.gd',
    'scripts/world_overlay.gd',
    'scripts/ui_theme.gd',
    'scripts/sfx_manager.gd',
    'scripts/controller/hud_build.gd',
    'scripts/controller/hud_panels.gd',
    'scripts/controller/hud_refresh.gd',
    'scripts/controller/hud_status.gd',
    'scripts/controller/dialogs.gd',
    'scripts/controller/inspector.gd',
    'scripts/town_advisor.gd',
    'scripts/town_journal_modal.gd',
}

_STORAGE_TARGETS = {'pillowfort/storage.gd'}

# Candidate edges still require a matching callsite in legacy_dependencies.txt.
LEGACY_EDGE_EXCEPTIONS = {
    ('DEP-01', 'scripts/game_data.gd', 'scripts/ui_theme.gd'),
    ('DEP-05', 'scripts/game_data.gd', 'pillowfort/storage.gd'),
    ('DEP-05', 'scripts/controller/persistence.gd', 'pillowfort/storage.gd'),
    ('DEP-05', 'scripts/controller/persistence.gd', 'infrastructure/persistence/save_pipeline.gd'),
    ('DEP-05', 'scripts/controller/dialogs.gd', 'scenes/main.tscn'),
    ('DEP-05', 'scripts/title_screen.gd', 'scenes/main.tscn'),
}

LEGACY_FILE = Path(__file__).with_name('legacy_dependencies.txt')


def _is_ui_file(path: str) -> bool:
    """Return True if path belongs to the presentation/UI layer."""
    return (
        path.startswith(('presentation/', 'scenes/'))
        or path.endswith('_modal.gd')
        or path in _UI_SCRIPTS
    )


def _is_storage_file(path: str) -> bool:
    """Return True if path is a storage/persistence backend."""
    return path in _STORAGE_TARGETS or path.startswith('infrastructure/persistence/')


# Real gameplay modules expose exactly one registered public entry each.
PUBLIC_MODULE_ENTRIES = frozenset({
    'modules/ecology/ecology_api.gd',
    'modules/economy/economy_api.gd',
    'modules/exploration/exploration_api.gd',
    'modules/finance/ledger_api.gd',
    'modules/geography/geography_api.gd',
    'modules/governance/policy_api.gd',
    'modules/history/history_api.gd',
    'modules/intelligence/agent_ai_api.gd',
    'modules/inventory/inventory_api.gd',
    'modules/population/population_api.gd',
    'modules/production/production_api.gd',
})


def _is_public_module_entry(dst: str) -> bool:
    """Return True only for a registered real module entry."""
    return dst in PUBLIC_MODULE_ENTRIES


def violation(src: str, dst: str) -> str:
    """Return the matching migration rule for a forbidden direct edge."""
    if dst.startswith(TEST) and not src.startswith(TEST):
        return 'DEP-08'
    if src.startswith('core/') and dst.startswith(('modules/', LEGACY, 'app/', 'intelligence/')):
        return 'DEP-02'
    if src.startswith(('core/', 'modules/', 'app/', 'intelligence/')):
        if _is_ui_file(dst) or dst.startswith(LEGACY):
            return 'DEP-01'
    if src.startswith(('core/', 'modules/')) or _is_ui_file(src):
        if _is_storage_file(dst):
            return 'DEP-05'
    if dst.startswith('modules/') and not src.startswith(TEST):
        parts = dst.split('/')
        if len(parts) >= 3:
            dst_mod = parts[1]
            same_mod = src.startswith(f'modules/{dst_mod}/')
            is_public = _is_public_module_entry(dst)
            if not same_mod and not is_public:
                return 'DEP-03'
    if src.startswith((LEGACY, 'modules/', 'core/', 'content/', 'app/', 'intelligence/')) and dst == 'scripts/game_controller.gd':
        return 'DEP-07'
    return ''


def _legacy_signature(hit: str, expressions: dict[tuple[str, int, str], str]) -> str:
    """Match each hop by source, target and statement, allowing unrelated line shifts."""
    rule, chain = hit.split(' ', 1)
    parts = [rule]
    for hop in chain.split(' | '):
        location, target = hop.split(' -> ', 1)
        source, line = location.rsplit(':', 1)
        parts.append(f'{source} -> {target} : {expressions[source, int(line), target]}')
    return ' | '.join(parts)


def _check_legacy_sites(graph: dict, hits: list[str], errors: list[str]) -> None:
    """Reject new callers, rerouted paths, changed expressions and duplicate calls."""
    expressions = {(e['source'], e['line'], e['target']): e['expression'] for e in graph['edges']}
    remaining = Counter(LEGACY_FILE.read_text(encoding='utf8').splitlines())
    for hit in sorted(set(hits)):
        signature = _legacy_signature(hit, expressions)
        if remaining[signature] <= 0:
            errors.append(f'new legacy dependency: {hit}')
        else:
            remaining[signature] -= 1


def _describe_path(path: list[str], lines: list[int]) -> str:
    """Render every hop with its own source line, in the graph-checker format."""
    return ' | '.join(f'{a}:{line} -> {b}' for a, b, line in zip(path, path[1:], lines))


def _record_indirect_hit(
    path: list[str],
    nxt: str,
    lines: list[int],
    is_leg: bool,
    hits: list[tuple[list[str], list[int]]],
    legacy_hits: list[str] | None,
    rule: str,
) -> None:
    """Record either a real indirect violation or a legacy bridge hit."""
    full = path + [nxt]
    if not is_leg:
        hits.append((full, lines))
    elif legacy_hits is not None:
        legacy_hits.append(f'{rule} {_describe_path(full, lines)}')


def _find_indirect_paths(
    adj: dict[str, list[tuple[str, int, str]]],
    start: str,
    target_pred,
    rule: str,
    legacy_hits: list[str] | None = None,
    stop_pred=None,
) -> list[tuple[list[str], list[int]]]:
    """BFS for direct/indirect violations, keeping every hop's source line."""
    queue: deque[tuple[list[str], list[int], bool]] = deque([([start], [], False)])
    seen: set[tuple[str, bool]] = {(start, False)}
    hits: list[tuple[list[str], list[int]]] = []
    while queue:
        path, lines, used_legacy = queue.popleft()
        cur = path[-1]
        for nxt, line, ref_type in adj.get(cur, []):
            step_lines = lines + [line]
            is_leg = used_legacy or _is_legacy_exception_edge(rule, start, cur, nxt)
            if target_pred(nxt):
                _record_indirect_hit(path, nxt, step_lines, is_leg, hits, legacy_hits, rule)
                continue
            if stop_pred is not None and stop_pred(nxt):
                continue
            if ref_type == 'runtime_forward' and cur != start:
                continue
            state = (nxt, is_leg)
            if state not in seen:
                seen.add(state)
                queue.append((path + [nxt], step_lines, is_leg))
    return hits


_LEGACY_CALLER_ROOTS = ('app/', 'scenes/', 'scripts/')


def _is_legacy_exception_edge(rule: str, start: str, cur: str, nxt: str) -> bool:
    """Allow a legacy caller to use an inherited edge only for the rule it was recorded under."""
    return (
        start.startswith(_LEGACY_CALLER_ROOTS)
        and (rule, cur, nxt) in LEGACY_EDGE_EXCEPTIONS
    )


def _collect_dep06_manual_checks(trees: dict, lines_map: dict[str, list[str]]) -> list[dict]:
    """Identify UI files writing controller/scene state for manual DEP-06 audit."""
    checks: list[dict] = []
    roots = {'p_controller', 'controller', 'scene'}
    for rel, tree in trees.items():
        if not _is_ui_file(rel):
            continue
        lines = lines_map[rel]
        seen_lines: set[int] = set()
        for node in tree.find_data('assnmnt_expr'):
            target = node.children[0]
            if getattr(target, 'data', '') not in ('getattr', 'subscr_expr'):
                continue
            while getattr(target, 'data', '') in ('getattr', 'subscr_expr', 'getattr_call'):
                target = target.children[0]
            if not isinstance(target, Token) or target.type != 'NAME' or str(target) not in roots:
                continue
            line_no = getattr(node.meta, 'line', 0)
            if line_no in seen_lines:
                continue
            seen_lines.add(line_no)
            expression = lines[line_no - 1].strip() if 1 <= line_no <= len(lines) else ''
            checks.append({'file': rel, 'line': line_no, 'expression': expression})
    return checks


def _is_core_forbidden_target(dst: str) -> bool:
    """Return True for gameplay, app, intelligence and legacy controller targets."""
    return dst.startswith(('modules/', LEGACY, 'app/', 'intelligence/'))


def _is_module_boundary(dst: str) -> bool:
    """Return True when a path enters any modules/<name>/ file."""
    parts = dst.split('/')
    return len(parts) >= 3 and parts[0] == 'modules'


def _is_private_module_target(src: str, dst: str) -> bool:
    """Return True when dst is a private file of a different module than src."""
    parts = dst.split('/')
    if len(parts) < 3 or parts[0] != 'modules':
        return False
    same_mod = src.startswith(f'modules/{parts[1]}/')
    is_public = _is_public_module_entry(dst)
    return not same_mod and not is_public


def _scan_source_violations(
    src: str,
    adj: dict[str, list[tuple[str, int, str]]],
    errors: list[str],
    legacy_hits: list[str],
) -> None:
    """Evaluate direct and indirect DEP rules for a single source file."""
    for dst, line, _ in adj[src]:
        rule = violation(src, dst)
        if rule:
            if (rule, src, dst) in LEGACY_EDGE_EXCEPTIONS:
                legacy_hits.append(f'{rule} {src}:{line} -> {dst}')
            else:
                errors.append(f'{rule} {src}:{line} -> {dst}')
        if src.startswith(('core/', 'modules/')) and dst == LEGACY + 'scene_state.gd':
            errors.append(f'DEP-07 {src}:{line} -> {dst}')

    if src.startswith(('core/', 'modules/', 'app/', 'intelligence/')):
        for p, lines in _find_indirect_paths(
            adj, src, lambda x: _is_ui_file(x) or x.startswith(LEGACY), 'DEP-01', legacy_hits
        ):
            if len(p) > 2:
                errors.append(f'DEP-01 {_describe_path(p, lines)}')
        for p, lines in _find_indirect_paths(adj, src, _is_storage_file, 'DEP-05', legacy_hits):
            if len(p) > 2:
                errors.append(f'DEP-05 {_describe_path(p, lines)}')
    elif _is_ui_file(src):
        for p, lines in _find_indirect_paths(adj, src, _is_storage_file, 'DEP-05', legacy_hits):
            if len(p) > 2:
                errors.append(f'DEP-05 {_describe_path(p, lines)}')

    if src.startswith('core/'):
        for p, lines in _find_indirect_paths(adj, src, _is_core_forbidden_target, 'DEP-02', legacy_hits):
            if len(p) > 2:
                errors.append(f'DEP-02 {_describe_path(p, lines)}')

    if src.startswith('modules/'):
        for p, lines in _find_indirect_paths(
            adj, src, lambda x, s=src: _is_private_module_target(s, x), 'DEP-03', legacy_hits,
            stop_pred=_is_module_boundary,
        ):
            if len(p) > 2:
                errors.append(f'DEP-03 {_describe_path(p, lines)}')

    if src.startswith(('core/', 'modules/')):
        for p, lines in _find_indirect_paths(
            adj, src, lambda x: x == LEGACY + 'scene_state.gd', 'DEP-07', legacy_hits
        ):
            if len(p) > 2:
                errors.append(f'DEP-07 {_describe_path(p, lines)}')
        for p, lines in _find_indirect_paths(
            adj, src, lambda x: x == 'scripts/game_controller.gd', 'DEP-07', legacy_hits
        ):
            if len(p) > 2:
                errors.append(f'DEP-07 {_describe_path(p, lines)}')

    if not src.startswith(TEST) and src != 'project.godot':
        for p, lines in _find_indirect_paths(adj, src, lambda x: x.startswith(TEST), 'DEP-08', legacy_hits):
            if len(p) > 2:
                errors.append(f'DEP-08 {_describe_path(p, lines)}')


def _collect_module_edges(graph: dict, legacy_hits: list[str]) -> dict[tuple[str, str], str]:
    """Build non-test module-level edges and record legacy module-bridge entries."""
    mod_edges: dict[tuple[str, str], str] = {}
    for edge in graph['edges']:
        src, dst = edge['source'], edge['target']
        if not dst or edge['target_kind'] not in ('script', 'scene', 'resource'):
            continue
        if edge['ref_type'] == 'runtime_forward' or src.startswith(TEST) or src == 'project.godot':
            continue
        sm, tm = edge['source_module'], edge['target_module']
        if not sm or not tm or sm == tm:
            continue
        if sm == 'controller' and tm in ('scripts', 'scenes'):
            legacy_hits.append(f"DEP-04(module-bridge) {src}:{edge['line']} -> {dst}")
        else:
            mod_edges.setdefault((sm, tm), f"{src}:{edge['line']} -> {dst}")
    return mod_edges


def _check_indirect_and_cycles(
    graph: dict,
    edges_map: dict[tuple[str, str], int],
    errors: list[str],
    legacy_hits: list[str],
) -> None:
    """Check DEP-01/02/03/05/07/08 direct+indirect paths and file/module DEP-04 cycles."""
    adj: dict[str, list[tuple[str, int, str]]] = {}
    for edge in graph['edges']:
        src, dst = edge['source'], edge['target']
        if dst and edge['target_kind'] in ('script', 'scene', 'resource'):
            adj.setdefault(src, []).append((dst, edge['line'], edge['ref_type']))

    for src in sorted(adj):
        _scan_source_violations(src, adj, errors, legacy_hits)

    sorter = TopologicalSorter()
    for src, dst in edges_map:
        sorter.add(src, dst)
    try:
        sorter.prepare()
    except CycleError as exc:
        cycle = exc.args[1][::-1]
        errors.extend(f'DEP-04 {a}:{edges_map[a, b]} -> {b}' for a, b in zip(cycle, cycle[1:]))

    mod_edges = _collect_module_edges(graph, legacy_hits)
    mod_sorter = TopologicalSorter()
    for sm, tm in mod_edges:
        mod_sorter.add(sm, tm)
    try:
        mod_sorter.prepare()
    except CycleError as exc:
        mcycle = exc.args[1][::-1]
        errors.extend(f'DEP-04 modules {mod_edges[a, b]}' for a, b in zip(mcycle, mcycle[1:]))


def check(root: Path, graph_out: Path | None = None) -> int:
    """Fail on boundary violations, unresolved code paths, parse errors or cycles."""
    try:
        graph = collect(root)
    except ValueError as exc:
        print(f'error: {exc}')
        return 1
    edges_map: dict[tuple[str, str], int] = {}
    errors: list[str] = []
    gaps: list[str] = []
    legacy_hits: list[str] = []

    for pf in graph['parse_failures']:
        errors.append(f"parse_error {pf['file']}: {pf['error']}")

    for edge in graph['edges']:
        src = edge['source']
        line = edge['line']
        dst = edge['target']
        kind = edge['target_kind']
        if kind in ('dynamic', 'uid'):
            gaps.append(f'{src}:{line}')
            continue
        if kind == 'missing':
            errors.append(f'missing {src}:{line} -> {dst}')
            continue
        if kind not in ('script', 'scene', 'resource') or not dst:
            continue
        if edge['ref_type'] != 'runtime_forward':
            edges_map.setdefault((src, dst), line)

    _check_indirect_and_cycles(graph, edges_map, errors, legacy_hits)
    _check_legacy_sites(graph, legacy_hits, errors)
    dep06_checks = graph['dep06_manual_checks']
    errors = sorted(set(errors))
    legacy_hits = sorted(set(legacy_hits))

    if graph_out is not None:
        graph['legacy_exceptions'] = legacy_hits
        graph_out.parent.mkdir(parents=True, exist_ok=True)
        graph_out.write_text(json.dumps(graph, ensure_ascii=False, indent=2) + '\n', encoding='utf8')

    print(
        f"files={len(graph['scanned_files'])} edges={len(edges_map)} "
        f"total_edges={len(graph['edges'])} dynamic/uid={len(gaps)} "
        f"legacy={len(legacy_hits)} dep06_manual={len(dep06_checks)} errors={len(errors)}"
    )
    for gap in gaps:
        print('unresolved', gap)
    for error in errors:
        print(error)
    return int(bool(errors))


def _parse_args(argv: list[str]) -> argparse.Namespace:
    ap = argparse.ArgumentParser(description='Export and check PixelTown static dependencies.')
    ap.add_argument('directory', nargs='?', default=None, help='Path to Godot project root (default: game/)')
    ap.add_argument('--graph', type=Path, default=None, help='Write sorted JSON dependency graph to path')
    return ap.parse_args(argv)


if __name__ == '__main__':
    ns = _parse_args(sys.argv[1:])
    directory = Path(ns.directory) if ns.directory else Path(__file__).resolve().parents[1] / 'game'
    sys.exit(check(directory.resolve(), ns.graph))
