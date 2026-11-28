#!/usr/bin/env python3
"""Release a push to main or develop when it changes the shipped product."""
import argparse
import json
from pathlib import Path
import subprocess

RELEASE_BRANCHES = ('main', 'develop')
PRODUCT_PATHS = ('Sources', 'Support', 'Package.swift', 'Package.resolved')


def release_decision(root, branch, revision='HEAD', before=None, event='push'):
    def git(*args):
        return subprocess.check_output(['git', '-C', str(root), *args], text=True).strip()

    if branch not in RELEASE_BRANCHES:
        return {'release': False, 'reason': 'Only main and develop publish releases.'}
    revision = git('rev-parse', '--verify', revision + '^{commit}')
    if event == 'workflow_dispatch':
        return {'release': True, 'reason': 'Explicit manual release request.'}
    if event != 'push' or not before:
        raise ValueError('Automatic releases require the exact push base revision.')
    if set(before) == {'0'}:
        # A newly created branch publishes when it contains the product at all.
        changed = git('ls-tree', '-r', '--name-only', revision, '--', *PRODUCT_PATHS)
    else:
        before = git('rev-parse', '--verify', before + '^{commit}')
        check = subprocess.run(['git', '-C', str(root), 'merge-base', '--is-ancestor', before, revision])
        if check.returncode == 1:
            return {'release': False, 'reason': 'History replacement is not a release request.'}
        check.check_returncode()
        changed = git('diff', '--name-only', before, revision, '--', *PRODUCT_PATHS)
    if changed:
        return {'release': True, 'reason': 'The push changes the shipped product.'}
    return {'release': False, 'reason': 'Only tests, tooling, or documentation changed.'}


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
