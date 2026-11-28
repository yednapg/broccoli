#!/usr/bin/env python3
"""Resolve a channel's version from this repository's release tags. Read-only.

Stable (main) releases are tagged vX.Y.Z; each one takes the next patch within
the series named in Support/VersionPolicy.json. Develop prereleases are tagged
vX.Y.Z-develop.N, where X.Y.Z is the next Stable version. The internal build
number is the branch's first-parent commit count, so it only grows.
"""
import argparse
import json
from pathlib import Path
import plistlib
import re
import subprocess

POLICY = 'Support/VersionPolicy.json'
CHANNELS = ('public', 'develop', 'ai')
STABLE_TAG = re.compile(r'v([0-9]+)\.([0-9]+)\.([0-9]+)')
DEVELOP_TAG = re.compile(r'v([0-9]+)\.([0-9]+)\.([0-9]+)-develop\.([1-9][0-9]*)')
VERSION_LIKE = re.compile(r'v[0-9]')


def channel_for_branch(branch):
    """main is Stable and ai is the unreleased prototype; everything else is Develop."""
    return {'main': 'public', 'public': 'public', 'ai': 'ai'}.get(branch or '', 'develop')


def git(root, *args):
    return subprocess.check_output(['git', '-C', str(root), *args], text=True,
                                   stderr=subprocess.DEVNULL).strip()


def text(version):
    return '.'.join(map(str, version))


def parse_policy(raw):
    data = json.loads(raw)
    series = data.get('series') if isinstance(data, dict) else None
    if data.get('schema') != 3 or not isinstance(series, str) or not re.fullmatch(r'[0-9]+\.[0-9]+', series):
        raise ValueError('VersionPolicy.json must be {"schema": 3, "series": "MAJOR.MINOR"}')
    return tuple(map(int, series.split('.')))


def release_tags(names):
    """Split tag names into Stable and Develop versions; reject malformed version tags."""
    stable, develop = set(), set()
    for name in names:
        if match := STABLE_TAG.fullmatch(name):
            stable.add(tuple(map(int, match.groups())))
        elif match := DEVELOP_TAG.fullmatch(name):
            develop.add(tuple(map(int, match.groups())))
        elif VERSION_LIKE.match(name):
            raise ValueError(f'Malformed release tag: {name}')
    return stable, develop


def next_versions(series, stable, develop):
    """Return the next Stable version and the next Develop number for it."""
    if stable and max(stable)[:2] > series:
        raise ValueError(f'Series {text(series)} is behind the latest Stable release v{text(max(stable))}')
    patches = [v[2] for v in stable if v[:2] == series]
    upcoming = (*series, max(patches) + 1 if patches else 0)
    number = max([d[3] for d in develop if d[:3] == upcoming], default=0) + 1
    return upcoming, number


def identity(channel, version, number, build, revision):
    display = text(version) + (f'-develop.{number}' if channel == 'develop' else '')
    return {'channel': channel, 'version': text(version), 'display_version': display,
            'build': str(build), 'tag': 'v' + display, 'revision': revision,
            'already_published': False}


def resolve(root, channel, revision='HEAD'):
    root = Path(root)
    if channel not in CHANNELS:
        raise ValueError(f'Unknown channel {channel!r}; use public, develop or ai')
    snapshot = root / '.broccoli-version.json'
    if snapshot.exists():
        # install-branch.sh exports a Git-free snapshot with its resolved identity.
        data = json.loads(snapshot.read_text())
        if data.get('channel') != channel:
            raise ValueError('Snapshot version does not match the selected channel')
        return data
    if channel == 'ai':
        # The AI prototype keeps its own Info.plist version and never publishes.
        version = plistlib.loads((root / 'Support/Info.plist').read_bytes())['CFBundleShortVersionString']
        if not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version):
            raise ValueError('Info.plist version must have three numeric components')
        return {'channel': 'ai', 'version': version, 'display_version': version, 'build': '1',
                'tag': None, 'revision': None, 'already_published': False}
    if git(root, 'rev-parse', '--is-shallow-repository') == 'true':
        raise ValueError('Versions require full Git history and tags; fetch with depth 0')
    sha = git(root, 'rev-parse', '--verify', revision + '^{commit}')
    raw = ((root / POLICY).read_text() if revision == 'HEAD' and (root / POLICY).exists()
           else git(root, 'show', f'{sha}:{POLICY}'))
    series = parse_policy(raw)
    build = int(git(root, 'rev-list', '--first-parent', '--count', sha))
    # A commit that already carries this channel's tag keeps that identity (reruns are no-ops).
    stable_here, develop_here = release_tags(git(root, 'tag', '--points-at', sha).split())
    if channel == 'public' and stable_here:
        return {**identity('public', max(stable_here), 0, build, sha), 'already_published': True}
    if channel == 'develop' and develop_here:
        latest = max(develop_here)
        return {**identity('develop', latest[:3], latest[3], build, sha), 'already_published': True}
    stable, develop = release_tags(git(root, 'tag', '--list', 'v*').split())
    upcoming, number = next_versions(series, stable, develop)
    return identity(channel, upcoming, number, build, sha)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    group = parser.add_mutually_exclusive_group()
    group.add_argument('--branch', help='Branch whose channel to resolve (main, develop, ai, ...)')
    group.add_argument('--channel', choices=CHANNELS)
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--json', action='store_true')
    args = parser.parse_args()
    try:
        if args.channel:
            channel = args.channel
        elif args.branch:
            channel = channel_for_branch(args.branch)
        elif (args.root / '.broccoli-version.json').exists():
            channel = json.loads((args.root / '.broccoli-version.json').read_text())['channel']
        else:
            channel = channel_for_branch(git(args.root, 'branch', '--show-current'))
        result = resolve(args.root, channel, args.revision)
        print(json.dumps(result) if args.json else result['display_version'])
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(2, f'Version error: {error}\n')
