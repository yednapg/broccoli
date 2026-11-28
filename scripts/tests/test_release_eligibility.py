"""Use isolated real histories to tell product releases from repository maintenance."""
import importlib.util
from pathlib import Path
import unittest
from test_versioning import Repository

spec = importlib.util.spec_from_file_location('eligibility', Path(__file__).resolve().parents[1] / 'ci/release-eligibility.py')
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


class EligibilityTests(unittest.TestCase):
    def setUp(self):
        self.repo = Repository(self)
        self.repo.git('switch', 'develop')

    def decision(self, branch='develop', event='push'):
        return policy.release_decision(self.repo.root, branch, event=event)

    def releases(self, branch='develop', event='push'):
        return self.decision(branch, event)['release']

    def test_first_release_needs_only_a_product(self):
        self.assertTrue(self.releases())
        self.assertIn('no release yet', self.decision()['reason'])

    def test_tagged_commit_and_later_maintenance_do_not_publish(self):
        self.repo.publish('develop')
        self.assertFalse(self.releases(), 'A rerun of the released commit is a no-op')
        self.repo.commit('docs: Clarify workflow', name='README.md')
        self.repo.commit('test: Cover search', name='Tests/SearchTests.swift')
        self.repo.commit('build: Tidy script', name='scripts/build-app.sh')
        self.assertFalse(self.releases())

    def test_product_change_is_never_skipped_by_a_later_docs_only_push(self):
        # A paused workflow or a cancelled queued run leaves only the last push to evaluate.
        self.repo.publish('develop')
        self.repo.commit('fix(search): Product fix')
        self.repo.commit('docs: Later docs-only push', name='README.md')
        self.assertTrue(self.releases())
        self.assertIn('v0.1.0-develop.1', self.decision()['reason'])

    def test_change_followed_by_revert_does_not_publish(self):
        self.repo.publish('develop')
        product = self.repo.root / 'Sources/product'
        original = product.read_text()
        self.repo.commit()
        product.write_text(original)
        self.repo.commit('fix(search): Revert product change', name='README.md')
        self.assertFalse(self.releases())

    def test_each_branch_compares_with_its_own_channel(self):
        self.repo.publish('develop')
        self.repo.git('switch', 'main')
        self.repo.git('merge', '--no-ff', 'develop', '-m', 'chore: Merge develop')
        self.assertTrue(self.releases('main'), 'A develop tag is not a Stable release')
        self.repo.publish('public')
        self.assertFalse(self.releases('main'))
        self.repo.commit()
        self.assertTrue(self.releases('main'))

    def test_baseline_is_the_newest_reachable_release(self):
        self.repo.publish('develop')
        self.repo.commit()
        self.repo.publish('develop')
        self.repo.commit('docs: Note', name='README.md')
        self.assertFalse(self.releases())
        self.assertIn('v0.1.0-develop.2', self.decision()['reason'])

    def test_manual_release_is_explicit_and_other_branches_never_publish(self):
        self.repo.publish('develop')
        self.assertTrue(self.releases(event='workflow_dispatch'))
        for branch in ('dev', 'feature/search', 'fix/example'):
            self.assertFalse(self.releases(branch, event='workflow_dispatch'))
        with self.assertRaises(ValueError):
            self.decision(event='pull_request')


if __name__ == '__main__':
    unittest.main()
