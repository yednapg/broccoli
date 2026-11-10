#!/usr/bin/env python3
"""Resolve a channel version from committed history without writing Git refs or files."""
import argparse
import json
from pathlib import Path
import plistlib
import re
import subprocess
import warnings

POLICY = 'Support/VersionPolicy.json'
CHANNELS = {'dev': 'dev', 'beta': 'beta', 'main': 'public', 'public': 'public', 'ai': 'ai'}


def numeric(value):
    if not isinstance(value, str) or not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', value):
        raise ValueError('Version must have three numeric components')
    return tuple(map(int, value.split('.')))


def text(version):
    return '.'.join(map(str, version))


def promotion_source(message):
    final_paragraph = message.rstrip().split('\n\n')[-1]
    trailer = re.search(r'^(?:Broccoli-Promotion|Broccoli-Sync):\s*(dev|beta|main)\s*$', final_paragraph, re.MULTILINE)
    if trailer:
        return trailer[1]
    patterns = [r'^chore(?:\([^)]*\))?: Merge ([\w./-]+)(?:\s|$)',
                r"^Merge (?:remote-tracking )?branch ['\"](?:origin/)?([^'\"]+)['\"]",
                r'^Merge pull request #\d+ from [^/\s]+/([^\s]+)']
    for pattern in patterns:
        match = re.search(pattern, message.splitlines()[0] if message.splitlines() else '')
        if match:
            return match[1]
    return None


def is_synchronization(branch, source, parent_count, message=''):
    allowed = (branch, source) in {('dev', 'beta'), ('dev', 'main'), ('beta', 'main')}
    marked = any(line.startswith('Broccoli-Sync:') for line in message.rstrip().split('\n\n')[-1].splitlines())
    if marked and not allowed:
        raise ValueError('Synchronization is limited to Main/Beta fixes flowing back into development')
    if allowed and parent_count != 2:
        raise ValueError('Synchronization requires a normal two-parent merge commit')
    return allowed


class History:
    def __init__(self, root, promotion_override=None):
        self.root = Path(root)
        self.cache = {}
        self.promotion_override = promotion_override

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.root), *args], text=True, stderr=subprocess.DEVNULL).strip()

    def policy(self, revision):
        raw = self.git('show', f'{revision}:{POLICY}')
        data = json.loads(raw)
        if data.get('schema') != 1 or type(data.get('major')) is not int or data['major'] < 0:
            raise ValueError('Unsupported version policy')
        initial = numeric(data['initial_version'])
        if data['major'] < initial[0]:
            raise ValueError('Major number cannot precede the initial version')
        return data

    def resolve(self, revision, branch):
        key = revision, branch
        if key in self.cache:
            return self.cache[key]
        changes = self.git('log', '--first-parent', '--format=%H', revision, '--', POLICY).splitlines()
        if not changes:
            raise ValueError('This revision predates automatic versioning')
        birth = changes[-1]
        policy = self.policy(birth)
        version = numeric(policy['initial_version'])
        if policy['major'] > version[0]:
            version = (policy['major'], 0, 0)
        changes = set(changes)
        raw = self.git('log', '--first-parent', '--reverse', '--format=%H%x00%P%x00%B%x00', f'{birth}..{revision}')
        records = raw.split('\0')
        for index in range(0, len(records) - 2, 3):
            commit, parents, message = records[index:index + 3]
            commit = commit.strip()
            parents = parents.split()
            source = promotion_source(message)
            try:
                next_policy = self.policy(commit) if commit in changes else policy
                if next_policy['initial_version'] != policy['initial_version']:
                    raise ValueError('Initial version is fixed; use the major-version action for a new cycle')
                if next_policy['major'] < policy['major']:
                    raise ValueError('A merge cannot reduce the major version')
                source = promotion_source(message)
                if self.promotion_override and self.promotion_override[0] == commit:
                    source = self.promotion_override[1]
                if branch == 'main' and source == 'dev':
                    raise ValueError('Promote Dev through Beta before merging to Main')
                is_sync = is_synchronization(branch, source, len(parents), message)
                is_promotion = (branch, source) in [('beta', 'dev'), ('main', 'beta')]
                if is_sync:
                    pass
                elif is_promotion:
                    if len(parents) != 2:
                        raise ValueError('Channel promotions require a merge commit; do not squash or rebase them')
                    candidate = self.resolve(parents[1], source)
                    if candidate[0] < version[0] or (branch == 'main' and candidate < version):
                        raise ValueError('Promotion would lower the version; integrate the existing hotfix first')
                    if branch == 'main':
                        version = candidate
                    elif candidate[0] > version[0]:
                        version = (candidate[0], 0, 0)
                    else:
                        version = (version[0], version[1] + 1, 0)
                elif len(parents) > 1 and branch in ('beta', 'main') and source is None:
                    raise ValueError('Unrecognized merge intent; use the normal Git merge message or Broccoli-Promotion trailer')
                elif next_policy['major'] > policy['major']:
                    if next_policy['major'] <= version[0]:
                        raise ValueError('A major reset must increase the first number')
                    version = (next_policy['major'], 0, 0)
                else:
                    count = int(self.git('rev-list', '--count', commit, '^' + parents[0])) if len(parents) > 1 else 1
                    version = (version[0], version[1], version[2] + count)
                policy = next_policy
            except (ValueError, KeyError, subprocess.CalledProcessError) as error:
                if commit == revision:
                    raise
                # A rejected tip can be repaired by a follow-up commit without
                # rewriting long-lived history. Preserve Stable on a bad promotion;
                # otherwise count the invalid historical commit as ordinary work.
                if not (branch == 'main' and source == 'beta'):
                    count = int(self.git('rev-list', '--count', commit, '^' + parents[0])) if len(parents) > 1 else 1
                    version = (version[0], version[1], version[2] + count)
                warnings.warn(f'Using the previous policy after invalid historical transition {commit[:12]}: {error}')
        self.cache[key] = version
        return version


def resolve_version(root, branch, revision='HEAD', promotion_override=None):
    root = Path(root)
    if branch not in CHANNELS:
        branch = 'dev'
    channel = CHANNELS[branch]
    branch = 'main' if channel == 'public' else channel
    manifest = root / '.broccoli-version.json'
    if manifest.exists():
        data = json.loads(manifest.read_text())
        source = json.loads((root / '.broccoli-source.json').read_text())
        if data['channel'] != channel or data['revision'] != source['sourceRevision']:
            raise ValueError('Snapshot version does not match its source/channel')
        version = text(numeric(data['version']))
    elif channel == 'ai':
        raw = ((root / 'Support/Info.plist').read_bytes() if revision == 'HEAD' else
               subprocess.check_output(['git', '-C', str(root), 'show', f'{revision}:Support/Info.plist']))
        version = plistlib.loads(raw)['CFBundleShortVersionString']
        numeric(version)
    else:
        history = History(root, promotion_override)
        if history.git('rev-parse', '--is-shallow-repository') == 'true':
            raise ValueError('Automatic versions require full Git history; fetch with depth 0')
        sha = history.git('rev-parse', '--verify', revision + '^{commit}')
        policy_path = root / POLICY
        try:
            raw_policy = (policy_path.read_text() if revision == 'HEAD' and policy_path.exists()
                          else history.git('show', f'{sha}:{POLICY}'))
            publication_policy = json.loads(raw_policy)
        except subprocess.CalledProcessError:
            publication_policy = {}
        if publication_policy.get('schema') == 2:
            from release_versions import candidate_identity
            if promotion_override:
                source = promotion_override[1]
                parents = history.git('show', '-s', '--format=%P', sha).split()
                if branch == 'main' and source == 'dev':
                    raise ValueError('Promote Dev through Beta before merging to Main')
                if source in ('dev', 'beta', 'main'):
                    is_synchronization(branch, source, len(parents))
            identity = candidate_identity(root, branch, revision, publication_policy, preview=True)
            return {**identity, 'channel': channel}
        committed = subprocess.run(['git', '-C', str(root), 'cat-file', '-e', f'{sha}:{POLICY}'],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
        if not committed:
            if history.git('log', '-1', '--format=%H', sha, '--', POLICY):
                raise ValueError('Version policy was removed; restore it before building')
            if revision == 'HEAD' and (root / POLICY).exists():
                # Preview the initial, uncommitted installation of this tooling.
                version = text(numeric(json.loads((root / POLICY).read_text())['initial_version']))
            else:
                legacy = subprocess.check_output(['git', '-C', str(root), 'show', f'{sha}:Support/Info.plist'])
                version = text(numeric(plistlib.loads(legacy)['CFBundleShortVersionString']))
        else:
            version = text(history.resolve(sha, branch))
    display = version + (f'-{channel}' if channel in ('dev', 'beta') else '')
    return {'version': version, 'display_version': display, 'channel': channel}


def start_major(root, target):
    root = Path(root)
    actual_branch = subprocess.check_output(['git', '-C', str(root), 'branch', '--show-current'], text=True).strip()
    if actual_branch != 'dev':
        raise ValueError('Start a major cycle on the checked-out dev branch only')
    current = numeric(resolve_version(root, 'dev')['version'])[0]
    if target == current:
        return False
    if target != current + 1:
        raise ValueError(f'Target must be the next major ({current + 1}); the current major ({current}) is a safe no-op')
    path = root / POLICY
    data = json.loads(path.read_text())
    data['major'] = target
    path.write_text(json.dumps(data, indent=2) + '\n')
    return True


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--branch')
    parser.add_argument('--channel', choices=['public', 'beta', 'dev', 'ai'])
    parser.add_argument('--revision', default='HEAD')
    parser.add_argument('--promotion-source')
    parser.add_argument('--json', action='store_true')
    parser.add_argument('--start-major', type=int)
    args = parser.parse_args()
    try:
        if args.branch:
            branch = args.branch
        elif (args.root / '.broccoli-version.json').exists():
            branch = args.channel or json.loads((args.root / '.broccoli-version.json').read_text())['channel']
        else:
            branch = subprocess.check_output(['git', '-C', str(args.root), 'branch', '--show-current'], text=True).strip()
            branch = branch or args.channel or 'dev'
        if args.start_major is not None:
            if branch != 'dev':
                raise ValueError('Start a major cycle on dev only')
            print('Updated major policy' if start_major(args.root, args.start_major) else 'Already on this major; no change')
        else:
            override = None
            if args.promotion_source:
                sha = subprocess.check_output(['git', '-C', str(args.root), 'rev-parse', args.revision], text=True).strip()
                override = sha, args.promotion_source
            result = resolve_version(args.root, branch, args.revision, override)
            if args.channel:
                result['channel'] = args.channel
                result['display_version'] = result['version'] + (f'-{args.channel}' if args.channel in ('dev', 'beta') else '')
            print(json.dumps(result) if args.json else result['display_version'])
    except (ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(2, f'Version error: {error}\n')
