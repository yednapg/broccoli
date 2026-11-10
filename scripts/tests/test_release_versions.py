"""Candidate promotion and publication counters, using isolated Git repositories only."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_versions as versions
import versioning


POLICY = dict(schema=2, initial_version='0.0.101', major=0)


def release(channel, version, revision='a' * 40, build='1', schema=2, draft=False):
    suffix = '' if channel == 'public' else '-' + channel
    tag = 'v' + version + suffix
    metadata = dict(tag=tag, version=version, display_version=version + suffix,
                    channel=channel, revision=revision, build=build)
    if schema is not None:
        metadata['numbering_schema'] = schema
        metadata['candidate_revision'] = revision
        metadata['product_fingerprint'] = 'f' * 64
    return dict(tag_name=tag, draft=draft, prerelease=channel != 'public', metadata=metadata)


class PublicationCounterTests(unittest.TestCase):
    def next(self, releases, policy=POLICY):
        return versions.next_dev_version(versions.validate_releases(releases), policy)

    def test_migrate_existing_build_one_without_rewriting_it(self):
        old = release('dev', '0.0.101', schema=None)
        self.assertEqual(self.next([old]), '0.0.102')

    def test_actual_stable_publication_opens_the_next_minor(self):
        releases = [release('dev', '0.0.105'), release('beta', '0.0.105')]
        self.assertEqual(self.next(releases), '0.0.106')
        releases.append(release('public', '0.0.105', draft=True))
        self.assertEqual(self.next(releases), '0.0.106')
        releases[-1]['draft'] = False
        self.assertEqual(self.next(releases), '0.1.0')
        self.assertEqual(self.next(releases), '0.1.0')  # Failed attempt consumes nothing.
        releases.append(release('dev', '0.1.0', build='2'))
        self.assertEqual(self.next(releases), '0.1.1')

    def test_each_cycle_closes_once_and_late_releases_cannot_reset_dev(self):
        releases = [release('dev', '0.2.8'), release('public', '0.1.9'),
                    release('public', '0.1.10'), release('public', '0.0.101')]
        self.assertEqual(self.next(releases), '0.2.9')
        releases.append(release('public', '0.2.7'))
        self.assertEqual(self.next(releases), '0.3.0')

    def test_existing_legacy_stable_does_not_close_a_new_cycle(self):
        self.assertEqual(self.next([release('dev', '0.0.101', schema=None),
                                    release('public', '0.2.0', schema=None)]), '0.0.102')

    def test_only_explicit_major_starts_a_new_generation(self):
        releases = [release('dev', '0.9.170'), release('public', '0.9.170')]
        self.assertEqual(self.next(releases), '0.10.0')
        self.assertEqual(self.next(releases, {**POLICY, 'major': 1}), '1.0.0')
        releases.append(release('dev', '1.0.0'))
        self.assertEqual(self.next(releases, {**POLICY, 'major': 1}), '1.0.1')
        with self.assertRaisesRegex(ValueError, 'lower'):
            self.next(releases)

    def test_metadata_mismatch_duplicates_and_missing_build_fail_closed(self):
        for key, value in [('version', '9.9.9'), ('channel', 'public'),
                           ('revision', 'main'), ('build', '0')]:
            item = release('dev', '0.0.101')
            item['metadata'][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.next([item])
        item = release('dev', '0.0.101')
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            self.next([item, item])

    def test_feed_releases_do_not_count(self):
        self.assertEqual(self.next([dict(tag_name='updates-dev', draft=False)]), '0.0.101')

    def test_network_failure_cannot_reset_the_counter(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(
                subprocess, 'check_output', side_effect=subprocess.CalledProcessError(1, ['gh'])):
            with self.assertRaises(subprocess.CalledProcessError):
                versions.load_releases()

    def test_all_release_pages_are_read_and_metadata_is_required(self):
        items = [release('dev', '0.0.101'), release('dev', '0.0.102', build='2')]
        pages = [[{k: v for k, v in item.items() if k != 'metadata'}] for item in items]
        responses = [json.dumps(pages)] + [json.dumps(item['metadata']) for item in items]
        with patch.dict(os.environ, {}, clear=True), patch.object(
                subprocess, 'check_output', side_effect=responses):
            records = versions.load_releases()
        self.assertEqual(versions.next_dev_version(records, POLICY), '0.0.103')


class CandidatePromotionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith('GIT_')}
        self.env.update(GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL='/dev/null')
        self.git('init', '-b', 'dev')
        self.git('config', 'user.name', 'Release test')
        self.git('config', 'user.email', 'release@example.invalid')
        (self.root / 'Support').mkdir()
        (self.root / 'Support/VersionPolicy.json').write_text(json.dumps(POLICY))
        (self.root / 'Sources').mkdir()
        self.commit('Initialize', 'Sources/product', 'initial')
        self.git('branch', 'beta')
        self.git('branch', 'main')
        self.releases = []

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.root), *args],
                                       env=self.env, text=True, stderr=subprocess.DEVNULL).strip()

    def commit(self, message, path='Sources/product', content='changed'):
        (self.root / path).write_text(content)
        self.git('add', '.')
        self.git('commit', '-m', message)
        return self.git('rev-parse', 'HEAD')

    def identity(self, branch, **kwargs):
        return versions.candidate_identity(self.root, branch, 'HEAD', POLICY,
                                           releases=self.releases, **kwargs)

    def publish(self, branch):
        identity = self.identity(branch)
        self.releases.append(dict(tag_name=identity['tag'], draft=False,
                                  prerelease=branch != 'main', metadata=identity))
        return identity

    def promote(self, source, destination):
        self.git('switch', destination)
        self.git('merge', '--no-ff', source, '-m', f'chore: Merge {source}')

    def test_candidate_keeps_number_and_source_through_two_merge_commits(self):
        self.commit('Feature')
        dev = self.publish('dev')
        self.assertEqual((dev['version'], dev['build']), ('0.0.101', '1'))
        self.promote('dev', 'beta')
        beta = self.publish('beta')
        self.promote('beta', 'main')
        stable = self.publish('main')
        for identity in (beta, stable):
            self.assertEqual(identity['version'], dev['version'])
            self.assertEqual(identity['candidate_revision'], dev['revision'])
            self.assertEqual(identity['product_fingerprint'], dev['product_fingerprint'])
        self.assertEqual(beta['upstream_tag'], dev['tag'])
        self.assertEqual(stable['upstream_tag'], beta['tag'])
        self.git('switch', 'dev')
        self.commit('Next feature', content='next')
        self.assertEqual(self.identity('dev')['version'], '0.1.0')

    def test_promotion_selects_matching_candidate_not_latest_dev_release(self):
        first = self.commit('Feature')
        selected = self.publish('dev')
        self.commit('Newer feature', content='newer')
        self.publish('dev')
        self.git('switch', 'beta')
        self.git('merge', '--no-ff', first, '-m', 'chore: Merge dev')
        self.assertEqual(self.identity('beta')['version'], selected['version'])

    def test_unpublished_product_or_beta_fix_cannot_borrow_candidate_number(self):
        self.commit('Unpublished feature')
        self.promote('dev', 'beta')
        with self.assertRaisesRegex(ValueError, 'publish it upstream'):
            self.identity('beta')
        self.git('switch', 'dev')
        self.publish('dev')
        self.git('switch', 'beta')
        self.commit('Beta-only fix', content='untested upstream')
        with self.assertRaisesRegex(ValueError, 'publish it upstream'):
            self.identity('beta')

    def test_documentation_changes_do_not_change_product_identity(self):
        self.commit('Feature')
        dev = self.publish('dev')
        self.commit('Docs', path='README.md', content='Documentation')
        self.promote('dev', 'beta')
        self.assertEqual(self.identity('beta')['version'], dev['version'])

    def test_published_revision_retry_reuses_identity_and_build(self):
        self.commit('Feature')
        first = self.publish('dev')
        retry = self.identity('dev')
        self.assertTrue(retry['already_published'])
        self.assertEqual((retry['version'], retry['build']), (first['version'], first['build']))

    def test_hidden_build_counter_continues_across_cycles_and_legacy_channels(self):
        self.releases.append(release('beta', '0.0.1', build='42', schema=None))
        self.commit('Feature')
        self.publish('dev')
        self.promote('dev', 'beta')
        self.assertEqual(self.identity('beta')['build'], '43')

    def test_new_version_resolver_uses_frozen_index_without_network(self):
        self.commit('Feature')
        index = self.root / 'index.json'
        index.write_text('[]')
        with patch.dict(os.environ, BROCCOLI_RELEASE_INDEX=str(index)):
            result = versioning.resolve_version(self.root, 'dev')
        self.assertEqual(result['display_version'], '0.0.101-dev')

    def test_uncommitted_product_changes_preview_the_next_candidate(self):
        self.commit('Feature')
        self.publish('dev')
        (self.root / 'Sources/product').write_text('uncommitted change')
        self.assertEqual(self.identity('dev', preview=True)['version'], '0.0.102')

    def test_sync_and_documentation_preview_preserve_existing_candidate(self):
        self.commit('Feature')
        dev = self.publish('dev')
        self.commit('Docs', path='README.md', content='documentation')
        self.assertEqual(self.identity('dev', preview=True)['version'], dev['version'])

    def test_direct_dev_to_main_is_rejected_even_with_matching_old_beta(self):
        self.commit('Feature')
        self.publish('dev')
        self.promote('dev', 'beta')
        self.publish('beta')
        self.promote('dev', 'main')
        with self.assertRaisesRegex(ValueError, 'through Beta'):
            self.identity('main')

    def test_single_parent_commit_cannot_claim_sync_or_promotion(self):
        self.commit('chore: Merge beta')
        with self.assertRaisesRegex(ValueError, 'two-parent'):
            self.identity('dev')

    def test_corrupt_published_product_fingerprint_blocks_promotion(self):
        self.commit('Feature')
        self.publish('dev')
        self.releases[0]['metadata']['product_fingerprint'] = '0' * 64
        self.promote('dev', 'beta')
        with self.assertRaisesRegex(ValueError, 'fingerprint'):
            self.identity('beta')

    def test_major_action_remains_manual_idempotent_and_promotable(self):
        self.commit('Feature')
        self.publish('dev')
        index = self.root / 'index.json'
        index.write_text(json.dumps(self.releases))
        with patch.dict(os.environ, BROCCOLI_RELEASE_INDEX=str(index)):
            self.assertTrue(versioning.start_major(self.root, 1))
            self.commit('chore(version): Start next major cycle', path='README.md', content='major')
            self.assertEqual(versioning.resolve_version(self.root, 'dev')['version'], '1.0.0')
            self.assertFalse(versioning.start_major(self.root, 1))
            with self.assertRaises(ValueError):
                versioning.start_major(self.root, 3)
        policy = json.loads((self.root / 'Support/VersionPolicy.json').read_text())
        dev = versions.candidate_identity(self.root, 'dev', 'HEAD', policy, releases=self.releases)
        self.releases.append(dict(tag_name=dev['tag'], draft=False, prerelease=True, metadata=dev))
        self.promote('dev', 'beta')
        self.assertEqual(versions.candidate_identity(self.root, 'beta', 'HEAD', policy,
                                                    releases=self.releases)['version'], '1.0.0')


if __name__ == '__main__':
    unittest.main()
