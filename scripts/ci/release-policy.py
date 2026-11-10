#!/usr/bin/env python3
"""Select release identity from a trusted branch, never from user-provided branding."""
import argparse
import json
import plistlib
import re
import sys
import subprocess
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from versioning import resolve_version



def next_dev_release_version(releases, first_version, source_version):
    # Schema-1 compatibility only. Schema 2 uses release_versions.candidate_identity.
    parse = lambda v: tuple(map(int, v.split('.')))
    if not all(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', v) for v in (first_version, source_version)):
        raise ValueError('Dev versions must have three numeric components')
    first, source = parse(first_version), parse(source_version)
    start = (source[0], 0, 0) if source[0] > first[0] else first
    published = []
    for release in releases:
        if release.get('draft'):
            continue
        tag = release['tag_name']
        match = re.fullmatch(r'v([0-9]+\.[0-9]+\.[0-9]+)-dev(?:-build[1-9][0-9]*)?', tag)
        if match:
            if not release.get('prerelease'):
                raise ValueError('Dev release must be a prerelease')
            published.append(parse(match[1]))
        elif '-dev-build' in tag or (tag.startswith('v') and tag.endswith('-dev')):
            raise ValueError('Malformed published Dev version')
    if published:
        previous = max(published)
        if previous[:2] > start[:2]:
            raise ValueError('Refusing to lower the published Dev version series')
        if previous[:2] == start[:2]:
            start = max(start, (previous[0], previous[1], previous[2] + 1))
    return '.'.join(map(str, start))


def next_dev_release_identity(releases, first_version, source_version):
    version = next_dev_release_version(releases, first_version, source_version)
    builds = []
    for release in releases:
        if release.get('draft'):
            continue
        match = re.fullmatch(r'v[0-9]+\.[0-9]+\.[0-9]+-dev(?:-build([1-9][0-9]*))?', release['tag_name'])
        if match:
            build = match[1] or str(release.get('broccoli_build', ''))
            if not re.fullmatch(r'[1-9][0-9]*', build):
                raise ValueError('Published Dev release is missing its internal build metadata')
            builds.append(int(build))
    return version, str(max(builds, default=0) + 1)


def published_dev_identity(root, source_version):
    policy = json.loads((root / 'Support/DevReleasePolicy.json').read_text())
    if policy.get('schema') != 1:
        raise ValueError('Unsupported Dev release policy')
    pages = json.loads(subprocess.check_output([
        'gh', 'api', '--paginate', '--slurp',
        'repos/yednapg/broccoli-releases/releases?per_page=100'], text=True))
    releases = [release for page in pages for release in page]
    for release in releases:
        match = re.fullmatch(r'v([0-9]+\.[0-9]+\.[0-9]+)-dev', release['tag_name'])
        if match and not release.get('draft'):
            metadata = json.loads(subprocess.check_output([
                'gh', 'release', 'download', release['tag_name'], '--repo',
                'yednapg/broccoli-releases', '--pattern', 'metadata.json', '--output', '-'], text=True))
            if (metadata.get('tag') != release['tag_name'] or metadata.get('channel') != 'dev'
                    or metadata.get('version') != match[1]):
                raise ValueError('Published Dev metadata does not match its release')
            release['broccoli_build'] = metadata['build']
    return next_dev_release_identity(releases, policy['first_version'], source_version)

def release_metadata(branch, revision, build, info):
    channels = {"main": ("public", "Broccoli"), "beta": ("beta", "Broccoli Beta"),
                "dev": ("dev", "Broccoli Dev")}
    if branch not in channels:
        raise ValueError("Releases are restricted to main, beta, and dev.")
    if not re.fullmatch(r"[0-9a-f]{40}", revision):
        raise ValueError("An exact source commit is required.")
    if not re.fullmatch(r"[1-9][0-9]*", str(build)):
        raise ValueError("Build number must be a positive integer.")
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Base app version must have three numeric components.")
    channel, name = channels[branch]
    display_version = version + (f"-{channel}" if channel != "public" else "")
    return dict(branch=branch, channel=channel, app_name=name, revision=revision,
                version=version, display_version=display_version, build=str(build),
                tag=f"v{display_version}",
                draft=branch == "main")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("branch")
    parser.add_argument("revision")
    parser.add_argument("build")
    parser.add_argument("--info", default="Support/Info.plist")
    args = parser.parse_args()
    policy = json.loads(Path('Support/VersionPolicy.json').read_text())
    if policy.get('schema') == 2:
        from release_versions import candidate_identity
        identity = candidate_identity(Path.cwd(), args.branch, args.revision, policy)
        metadata = release_metadata(args.branch, args.revision, identity['build'],
                                    {'CFBundleShortVersionString': identity['version']})
        print(json.dumps({**metadata, **identity}, indent=2))
        sys.exit(0)
    with Path(args.info).open("rb") as stream:
        info = plistlib.load(stream)
    info["CFBundleShortVersionString"] = resolve_version(Path.cwd(), args.branch, args.revision)["version"]
    build = args.build
    if args.branch == 'dev':
        info['CFBundleShortVersionString'], build = published_dev_identity(Path.cwd(), info['CFBundleShortVersionString'])
    print(json.dumps(release_metadata(args.branch, args.revision, build, info), indent=2))
