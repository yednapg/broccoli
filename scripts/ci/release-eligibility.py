#!/usr/bin/env python3
"""Release main or develop when the shipped product changed since that channel's last release.

The baseline is the channel's newest release tag reachable from the revision, not
the push that started the run. Paused workflows, cancelled queued runs, and pushes
that mix product and documentation changes therefore can never skip a release.
"""
import argparse
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from versioning import DEVELOP_TAG, STABLE_TAG

RELEASE_BRANCHES = {'main': STABLE_TAG, 'develop': DEVELOP_TAG}
PRODUCT_PATHS = ('Sources', 'Support', 'Package.swift', 'Package.resolved')


def last_release(root, branch, revision):
    """Return the channel's newest release tag that is an ancestor of revision, or None."""
    pattern = RELEASE_BRANCHES[branch]
    names = subprocess.check_output(['git', '-C', str(root), 'tag', '--list', 'v*', '--merged', revision],
                                    text=True).split()
    tagged = [(tuple(map(int, match.groups())), name)
              for name in names if (match := pattern.fullmatch(name))]
    return max(tagged)[1] if tagged else None


def release_decision(root, branch, revision='HEAD', event='push'):
    def git(*args):
        return subprocess.check_output(['git', '-C', str(root), *args], text=True).strip()

    if branch not in RELEASE_BRANCHES:
        return {'release': False, 'reason': 'Only main and develop publish releases.'}
    revision = git('rev-parse', '--verify', revision + '^{commit}')
    if event == 'workflow_dispatch':
        return {'release': True, 'reason': 'Explicit manual release request.'}
    if event != 'push':
        raise ValueError('Automatic releases run only for pushes and manual requests.')
    if git('rev-parse', '--is-shallow-repository') == 'true':
        raise ValueError('Release decisions require full Git history and tags; fetch with depth 0')
    baseline = last_release(root, branch, revision)
    if baseline is None:
        if git('ls-tree', '-r', '--name-only', revision, '--', *PRODUCT_PATHS):
            return {'release': True, 'reason': 'This channel has no release yet.'}
        return {'release': False, 'reason': 'There is no product to release yet.'}
    if git('diff', '--name-only', baseline, revision, '--', *PRODUCT_PATHS):
        return {'release': True, 'reason': f'The product changed since {baseline}.'}
    return {'release': False, 'reason': f'The product is unchanged since {baseline}.'}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--root', type=Path, default=Path.cwd())
    parser.add_argument('--branch', required=True)
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--event', default='push')
    parser.add_argument('--github-output', type=Path)
    args = parser.parse_args()
    decision = release_decision(args.root, args.branch, args.revision, args.event)
    if args.github_output:
        with args.github_output.open('a') as stream:
            stream.write('release=' + str(decision['release']).lower() + '\n')
    print(json.dumps(decision))
