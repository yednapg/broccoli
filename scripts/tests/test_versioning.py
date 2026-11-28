"""Exercise tag-based versioning in isolated temporary Git repositories, without app/UI activity."""
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest

SPEC = importlib.util.spec_from_file_location('versioning', Path(__file__).resolve().parents[1] / 'versioning.py')
versioning = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(versioning)


class Repository:
    """A throwaway repository with main and develop branches and a schema-3 policy."""

    def __init__(self, test):
        temp = tempfile.TemporaryDirectory()
        test.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / 'repo'
        self.root.mkdir()
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith('GIT_')}
        self.env.update(GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL='/dev/null')
        self.git('init', '-b', 'main')
        self.git('config', 'user.name', 'Version test')
        self.git('config', 'user.email', 'version@example.invalid')
        (self.root / 'Support').mkdir()
        (self.root / 'Support/Info.plist').write_bytes(plistlib.dumps({'CFBundleShortVersionString': '0.0.1'}))
        self.set_series('0.1')
        self.commit('build(version): Initialize version policy')
        self.git('branch', 'develop')

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.root), *args], env=self.env,
                                       text=True, stderr=subprocess.DEVNULL).strip()

    def set_series(self, series):
        (self.root / versioning.POLICY).write_text(json.dumps({'schema': 3, 'series': series}))

    def commit(self, message='feat(search): Change', name='Sources/product'):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(path.read_text() + 'x' if path.exists() else 'x')
        self.git('add', '.')
        self.git('commit', '-m', message)
        return self.git('rev-parse', 'HEAD')

    def resolve(self, channel):
        return versioning.resolve(self.root, channel)

    def publish(self, channel):
        """Tag HEAD the way the release workflow does and return the identity."""
        result = self.resolve(channel)
        self.git('tag', result['tag'])
        return result


class VersionTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repository(self)

    def test_first_stable_and_develop_releases(self):
        self.assertEqual(self.repo.resolve('public')['display_version'], '0.1.0')
        self.repo.git('switch', 'develop')
        self.repo.commit()
        first = self.repo.publish('develop')
        self.assertEqual((first['version'], first['display_version'], first['tag']),
                         ('0.1.0', '0.1.0-develop.1', 'v0.1.0-develop.1'))
        self.repo.commit()
        self.assertEqual(self.repo.resolve('develop')['display_version'], '0.1.0-develop.2')

    def test_stable_releases_bump_the_patch_and_reset_develop_numbering(self):
        self.repo.git('switch', 'develop')
        self.repo.commit()
        self.repo.publish('develop')
        self.repo.git('switch', 'main')
        self.repo.git('merge', '--no-ff', 'develop', '-m', 'chore: Merge develop')
        self.assertEqual(self.repo.publish('public')['tag'], 'v0.1.0')
        self.repo.commit()
        self.assertEqual(self.repo.publish('public')['tag'], 'v0.1.1')
        self.repo.git('switch', 'develop')
        self.repo.commit()
        self.assertEqual(self.repo.resolve('develop')['display_version'], '0.1.2-develop.1')

    def test_series_change_starts_a_new_minor_or_major(self):
        self.repo.publish('public')
        self.repo.set_series('0.2')
        self.repo.commit('build(version): Start 0.2')
        self.assertEqual(self.repo.resolve('public')['version'], '0.2.0')
        self.repo.set_series('1.0')
        self.repo.commit('build(version): Start 1.0')
        self.assertEqual(self.repo.resolve('public')['version'], '1.0.0')

    def test_series_cannot_fall_behind_published_stable(self):
        self.repo.set_series('0.2')
        self.repo.commit()
        self.repo.publish('public')
        self.repo.set_series('0.1')
        self.repo.commit()
        with self.assertRaisesRegex(ValueError, 'behind'):
            self.repo.resolve('public')

    def test_rerunning_a_tagged_commit_keeps_its_identity(self):
        self.repo.git('switch', 'develop')
        self.repo.commit()
        published = self.repo.publish('develop')
        again = self.repo.resolve('develop')
        self.assertTrue(again['already_published'])
        self.assertEqual(again['tag'], published['tag'])
        self.repo.git('switch', 'main')
        stable = self.repo.publish('public')
        self.assertTrue(self.repo.resolve('public')['already_published'])
        self.assertEqual(self.repo.resolve('public')['tag'], stable['tag'])

    def test_build_number_is_the_first_parent_count_and_only_grows(self):
        self.repo.git('switch', 'develop')
        builds = []
        for _ in range(3):
            self.repo.commit()
            builds.append(int(self.repo.resolve('develop')['build']))
        self.assertEqual(builds, sorted(set(builds)))
        self.assertEqual(builds[-1], int(self.repo.git('rev-list', '--first-parent', '--count', 'HEAD')))

    def test_malformed_tags_and_policies_fail_closed(self):
        self.repo.git('tag', 'v0.1.0-beta')
        with self.assertRaisesRegex(ValueError, 'Malformed release tag'):
            self.repo.resolve('public')
        self.repo.git('tag', '-d', 'v0.1.0-beta')
        self.repo.git('tag', 'updates-develop')  # Feed tags are not versions.
        self.assertEqual(self.repo.resolve('public')['version'], '0.1.0')
        (self.repo.root / versioning.POLICY).write_text(json.dumps({'schema': 2, 'series': '0.1'}))
        with self.assertRaisesRegex(ValueError, 'schema'):
            self.repo.resolve('public')

    def test_shallow_clones_are_rejected(self):
        self.repo.commit()
        clone = self.repo.root.parent / 'shallow'
        subprocess.run(['git', 'clone', '-q', '--depth', '1', f'file://{self.repo.root}', str(clone)],
                       env=self.repo.env, check=True)
        with self.assertRaisesRegex(ValueError, 'full Git history'):
            versioning.resolve(clone, 'public')

    def test_branch_mapping_and_ai(self):
        self.assertEqual(versioning.channel_for_branch('main'), 'public')
        self.assertEqual(versioning.channel_for_branch('ai'), 'ai')
        for branch in ('develop', 'feature/search', '', None):
            self.assertEqual(versioning.channel_for_branch(branch), 'develop')
        ai = self.repo.resolve('ai')
        self.assertEqual((ai['version'], ai['display_version'], ai['tag']), ('0.0.1', '0.0.1', None))

    def test_command_line_prints_the_display_version(self):
        self.repo.git('switch', 'develop')
        self.repo.commit()
        script = Path(versioning.__file__)
        output = subprocess.check_output(['python3', '-B', str(script), '--root', str(self.repo.root)],
                                         env=self.repo.env, text=True).strip()
        self.assertEqual(output, '0.1.0-develop.1')


if __name__ == '__main__':
    unittest.main()
