"""Lightweight architecture boundary & security guard for MuBangumi v3."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]


def find_cycles(graph: dict[str, list[str]]) -> list[list[str]]:
    stack: list[str] = []
    active: set[str] = set()
    visited: set[str] = set()
    found: list[list[str]] = []

    def visit(node: str) -> None:
        if node in active:
            found.append(stack[stack.index(node):] + [node])
            return
        if node in visited:
            return
        visited.add(node)
        active.add(node)
        stack.append(node)
        for target in graph.get(node, []):
            visit(target)
        stack.pop()
        active.remove(node)

    for node in graph:
        visit(node)
    return found


def check_dependency_rule(source: str, target: str) -> str | None:
    if source.startswith('lib/core/') and target.startswith(('lib/features/', 'lib/app/')):
        return 'core must not depend on features/app'
    if '/data/' in source and (
        '/ui/' in target
        or '/presentation/' in target
        or target.endswith('_screen.dart')
        or target.endswith('_sheet.dart')
        or target.endswith('_dialog.dart')
        or target.startswith('lib/app/')
    ):
        return 'data layer must not depend on UI'
    return None


def audit(root: Path) -> tuple[dict[str, list[str]], list[str]]:
    graph: dict[str, list[str]] = {}
    errors: list[str] = []
    for file in sorted((root / 'lib').rglob('*.dart')):
        rel = file.relative_to(root).as_posix()
        text = file.read_text(encoding='utf-8-sig')
        targets: list[str] = []
        for ref in re.findall(r"^\s*(?:import|export)\s+['\"]([^'\"]+)['\"]", text, re.M):
            if ref.startswith('package:mubangumi/'):
                target_path = root / 'lib' / ref[len('package:mubangumi/'):]
            elif ':' not in ref:
                target_path = (file.parent / ref).resolve()
            else:
                continue
            if not target_path.is_file() or not target_path.is_relative_to(root / 'lib'):
                continue
            dest = target_path.relative_to(root).as_posix()
            targets.append(dest)
            err = check_dependency_rule(rel, dest)
            if err:
                errors.append(f'{rel} -> {dest}: {err}')
        graph[rel] = targets

    for cycle in find_cycles(graph):
        errors.append('Dependency cycle: ' + ' -> '.join(cycle))
    return graph, errors


if __name__ == '__main__':
    if '--self-test' in sys.argv:
        assert find_cycles({'a': ['b'], 'b': ['a']})
        assert not find_cycles({'a': ['b'], 'b': []})
        assert check_dependency_rule('lib/core/storage/app_database.dart', 'lib/features/rss/rss_sheet.dart')
        assert check_dependency_rule('lib/features/rss/data/rss_repo.dart', 'lib/features/rss/ui/rss_sheet.dart')
        assert not check_dependency_rule('lib/features/rss/ui/rss_sheet.dart', 'lib/features/rss/data/rss_repo.dart')
    graph, errors = audit(ROOT)
    if errors:
        print('\n'.join(errors))
        raise SystemExit(1)
    print(f'Architecture check passed: {len(graph)} Dart files; 0 cycles, 0 layer violations.')
