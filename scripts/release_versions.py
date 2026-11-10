"""Publication-based candidate identity. Reading this module never publishes or writes Git."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

REPOSITORY = 'yednapg/broccoli-releases'
PRODUCT_PATHS = ('Sources', 'Support', 'Package.swift', 'Package.resolved')
TAG = re.compile(r'v([0-9]+\.[0-9]+\.[0-9]+)(?:-(dev|beta))?(?:-build([1-9][0-9]*))?')


def numeric(value):
    if not isinstance(value, str) or not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', value):
        raise ValueError('Release version must have three numeric components')
    return tuple(map(int, value.split('.')))


def git(root, *args):
    return subprocess.check_output(['git', '-C', str(root), *args], text=True).strip()


def fingerprint(root, revision):
    # Include paths, modes and blob IDs, without depending on merge-commit hashes.
    listing = git(root, 'ls-tree', '-r', revision, '--', *PRODUCT_PATHS)
    if not listing:
        raise ValueError('Candidate has no product files')
    return hashlib.sha256(listing.encode()).hexdigest()


def load_releases():
    """Allow a frozen index for reproducible/offline checks; otherwise read GitHub."""
    if os.environ.get('BROCCOLI_RELEASE_INDEX'):
        data = json.loads(Path(os.environ['BROCCOLI_RELEASE_INDEX']).read_text())
        return validate_releases(data)
    pages = json.loads(subprocess.check_output([
        'gh', 'api', '--paginate', '--slurp',
        f'repos/{REPOSITORY}/releases?per_page=100'], text=True))
    result = []
    for release in (release for page in pages for release in page):
        if release.get('draft'):
            continue
        if not TAG.fullmatch(release['tag_name']):
            if release['tag_name'].startswith('v'):
                raise ValueError('Malformed numbered release: ' + release['tag_name'])
            continue
        metadata = json.loads(subprocess.check_output([
            'gh', 'release', 'download', release['tag_name'], '--repo', REPOSITORY,
            '--pattern', 'metadata.json', '--output', '-'], text=True))
        result.append({**release, 'metadata': metadata})
    return validate_releases(result)


def validate_releases(releases):
    if not isinstance(releases, list):
        raise ValueError('Release index must be a list')
    result = []
    seen = set()
    for release in releases:
        if release.get('draft'):
            continue
        tag = release['tag_name']
        match = TAG.fullmatch(tag)
        if not match:
            if tag.startswith('v'):
                raise ValueError(f'Malformed numbered release: {tag}')
            continue  # Channel feeds are not releases.
        channel = match[2] or 'public'
        metadata = release['metadata']
        version = '.'.join(map(str, numeric(match[1])))
        build = str(metadata.get('build', ''))
        if (metadata.get('tag') != tag or metadata.get('channel') != channel
                or metadata.get('version') != version
                or metadata.get('display_version') != version + ('' if channel == 'public' else '-' + channel)
                or not re.fullmatch(r'[0-9a-f]{40}', metadata.get('revision', ''))
                or not re.fullmatch(r'[1-9][0-9]*', build)
                or bool(release.get('prerelease')) != (channel != 'public')
                or (match[3] and match[3] != build)):
            raise ValueError(f'Release metadata does not match {tag}')
        if metadata.get('numbering_schema') not in (None, 2):
            raise ValueError('Unsupported publication numbering schema')
        if metadata.get('numbering_schema') == 2 and (
                not re.fullmatch(r'[0-9a-f]{40}', metadata.get('candidate_revision', ''))
                or not re.fullmatch(r'[0-9a-f]{64}', metadata.get('product_fingerprint', ''))):
            raise ValueError('Candidate provenance is missing or invalid')
        if (channel, version) in seen:
            raise ValueError(f'Duplicate published candidate: {channel} {version}')
        seen.add((channel, version))
        result.append({**metadata, 'build': build})
    return result


def next_dev_version(records, policy):
    first = numeric(policy['initial_version'])
    major = policy['major']
    if type(major) is not int or major < first[0]:
        raise ValueError('Invalid release major')
    dev = [numeric(r['version']) for r in records if r['channel'] == 'dev']
    if any(numeric(r['version'])[0] > major for r in records):
        raise ValueError('Refusing to lower the published major')
    # Legacy Stable releases never retrospectively close a new-policy cycle.
    stable = [numeric(r['version']) for r in records
              if r['channel'] == 'public' and r.get('numbering_schema') == 2
              and numeric(r['version'])[0] == major]
    minor = max([first[1] if major == first[0] else 0]
                + [v[1] for v in dev if v[0] == major]
                + [v[1] + 1 for v in stable])
    same_cycle = [v[2] for v in dev if v[:2] == (major, minor)]
    patch = max(same_cycle) + 1 if same_cycle else (first[2] if (major, minor) == first[:2] else 0)
    return '.'.join(map(str, (major, minor, patch)))


def candidate_identity(root, branch, revision, policy, releases=None, preview=False):
    """Resolve only published ancestors with identical product contents for promotion."""
    if branch not in ('dev', 'beta', 'main'):
        raise ValueError('Candidate numbering is limited to Dev, Beta and Main')
    records = load_releases() if releases is None else validate_releases(releases)
    dirty = False
    if preview and revision == 'HEAD':
        changed = subprocess.run(['git', '-C', str(root), 'diff', '--quiet', 'HEAD', '--', *PRODUCT_PATHS])
        if changed.returncode not in (0, 1):
            changed.check_returncode()
        dirty = changed.returncode == 1 or bool(git(root, 'ls-files', '--others', '--exclude-standard', '--', *PRODUCT_PATHS))
    revision = git(root, 'rev-parse', '--verify', revision + '^{commit}')
    from versioning import is_synchronization, promotion_source
    source = promotion_source(git(root, 'show', '-s', '--format=%B', revision))
    parents = git(root, 'show', '-s', '--format=%P', revision).split()
    if branch == 'main' and source == 'dev':
        raise ValueError('Promote Dev through Beta before merging to Main')
    is_synchronization(branch, source, len(parents))
    if (branch, source) in (('beta', 'dev'), ('main', 'beta')) and len(parents) != 2:
        raise ValueError('Promotions require a normal two-parent merge commit')
    channel = 'public' if branch == 'main' else branch
    product = fingerprint(root, revision)
    own = [r for r in records if r['channel'] == channel]
    same_revision = [r for r in own if r['revision'] == revision]
    if same_revision and not dirty:
        if (same_revision[0].get('numbering_schema') == 2
                and same_revision[0]['product_fingerprint'] != product):
            raise ValueError('Published product fingerprint does not match its source')
        # Rerunning an already-published revision must not allocate another version.
        return {**same_revision[0], 'already_published': True}
    if preview and branch == 'dev' and not dirty:
        # A documentation or synchronization commit does not rename an existing
        # candidate in local previews. Explicit release requests may still rebuild.
        for record in sorted(own, key=lambda r: numeric(r['version']), reverse=True):
            if numeric(record['version'])[0] != policy['major']:
                continue
            ancestor = subprocess.run(['git', '-C', str(root), 'merge-base', '--is-ancestor',
                                       record['revision'], revision], stderr=subprocess.DEVNULL)
            if ancestor.returncode not in (0, 1):
                ancestor.check_returncode()
            if ancestor.returncode == 0 and fingerprint(root, record['revision']) == product:
                return {**record, 'publishable': False}
    if branch == 'dev':
        version = next_dev_version(records, policy)
        candidate = revision
        upstream_tag = None
    else:
        upstream_channel = 'dev' if branch == 'beta' else 'beta'
        matches = []
        for record in records:
            if record['channel'] != upstream_channel:
                continue
            source = record['revision']
            subprocess.run(['git', '-C', str(root), 'cat-file', '-e', source + '^{commit}'],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            ancestor = subprocess.run(['git', '-C', str(root), 'merge-base', '--is-ancestor', source, revision])
            if ancestor.returncode not in (0, 1):
                ancestor.check_returncode()
            source_product = fingerprint(root, source)
            if (record.get('numbering_schema') == 2
                    and record['product_fingerprint'] != source_product):
                raise ValueError('Published product fingerprint does not match its source')
            if not dirty and ancestor.returncode == 0 and source_product == product:
                matches.append(record)
        if not matches:
            # Sync/maintenance previews may have no publishable upstream candidate.
            # Release mode always fails closed; no untested number is invented.
            if preview and own:
                latest = max(own, key=lambda r: numeric(r['version']))
                return {**latest, 'publishable': False}
            raise ValueError(f'No published {upstream_channel} candidate matches this product; publish it upstream first')
        selected = max(matches, key=lambda r: numeric(r['version']))
        version = selected['version']
        candidate = selected.get('candidate_revision', selected['revision'])
        upstream_tag = selected['tag']
        if own and numeric(version) < max(numeric(r['version']) for r in own):
            raise ValueError('Promotion would lower the published version')
        if any(r['version'] == version for r in own):
            if preview:
                latest = max(own, key=lambda r: numeric(r['version']))
                return {**latest, 'publishable': False}
            raise ValueError('This candidate is already published on the destination channel')
    suffix = '' if channel == 'public' else '-' + channel
    return dict(numbering_schema=2, version=version, display_version=version + suffix,
                channel=channel, revision=revision, candidate_revision=candidate,
                upstream_tag=upstream_tag, product_fingerprint=product,
                build=str(max([int(r['build']) for r in own], default=0) + 1),
                tag='v' + version + suffix, already_published=False)
