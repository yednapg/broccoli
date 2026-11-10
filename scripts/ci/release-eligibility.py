#!/usr/bin/env python3
"""Allow product releases; keep synchronization and repository maintenance quiet."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from versioning import promotion_source, is_synchronization

PRODUCT_PATHS = ('Sources', 'Support', 'Package.swift', 'Package.resolved')


def release_decision(root, branch, revision='HEAD', before=None, event='push'):
    def git(*args):
        return subprocess.check_output(['git', '-C', str(root), *args], text=True).strip()

    if branch not in ('dev', 'beta', 'main'):
        return {'release': False, 'reason': 'This branch has no release channel.'}
    revision = git('rev-parse', '--verify', revision + '^{commit}')
    if event == 'workflow_dispatch':
        return {'release': True, 'reason': 'Explicit manual release request.'}
    if event != 'push' or not before:
        raise ValueError('Automatic releases require the exact push base revision.')
    if set(before) == {'0'}:
        commits = git('rev-list', '--first-parent', '--reverse', revision).splitlines()
    else:
        before = git('rev-parse', '--verify', before + '^{commit}')
        check = subprocess.run(['git', '-C', str(root), 'merge-base', '--is-ancestor', before, revision])
        if check.returncode == 1:
            return {'release': False, 'reason': 'History replacement is not a release request.'}
        check.check_returncode()
        if not git('diff', '--name-only', before, revision, '--', *PRODUCT_PATHS):
            return {'release': False, 'reason': 'The resulting product files are unchanged.'}
        commits = git('rev-list', '--first-parent', '--reverse', f'{before}..{revision}').splitlines()
    for commit in commits:
        parents = git('show', '-s', '--format=%P', commit).split()
        message = git('show', '-s', '--format=%B', commit)
        if is_synchronization(branch, promotion_source(message), len(parents), message):
            continue
        if parents:
            changed = git('diff', '--name-only', parents[0], commit, '--', *PRODUCT_PATHS)
        else:
            changed = git('diff-tree', '--root', '--no-commit-id', '--name-only', '-r', commit, '--', *PRODUCT_PATHS)
        if changed:
            return {'release': True, 'reason': 'The push contains product changes outside synchronization merges.'}
    return {'release': False, 'reason': 'Only synchronization, tests, tooling, or documentation changed.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path.cwd())
    parser.add_argument('--branch', required=True)
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--before')
    parser.add_argument('--event', default='push')
    parser.add_argument('--github-output', type=Path)
    args = parser.parse_args()
    decision = release_decision(args.root, args.branch, args.revision, args.before, args.event)
    if args.github_output:
        with args.github_output.open('a') as stream:
            stream.write('release=' + str(decision['release']).lower() + '\n')
    print(json.dumps(decision))
