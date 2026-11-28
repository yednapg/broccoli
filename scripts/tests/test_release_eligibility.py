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

    def head(self):
        return self.repo.git('rev-parse', 'HEAD')

    def decision(self, branch='develop', before=None, event='push'):
        return policy.release_decision(self.repo.root, branch, before=before, event=event)['release']

    def test_docs_tests_and_tooling_do_not_publish(self):
        before = self.head()
        self.repo.commit('docs: Clarify workflow', name='README.md')
        self.repo.commit('test: Cover search', name='Tests/SearchTests.swift')
        self.repo.commit('build: Tidy script', name='scripts/build-app.sh')
        self.assertFalse(self.decision(before=before))

    def test_product_changes_publish_on_main_and_develop(self):
        before = self.head()
        self.repo.commit('docs: Clarify product', name='README.md')
        self.repo.commit()
        self.assertTrue(self.decision(before=before))
        self.repo.git('switch', 'main')
        main = self.head()
        self.repo.git('merge', '--no-ff', 'develop', '-m', 'chore: Merge develop')
        self.assertTrue(self.decision('main', main))

    def test_change_followed_by_revert_does_not_publish(self):
        before = self.head()
        product = self.repo.root / 'Sources/product'
        original = product.read_text()
        self.repo.commit()
        product.write_text(original)
        self.repo.commit('fix(search): Revert product change', name='README.md')
        self.assertFalse(self.decision(before=before))

    def test_manual_release_is_explicit_and_other_branches_never_publish(self):
        self.assertTrue(self.decision(event='workflow_dispatch'))
        for branch in ('ai', 'beta', 'dev', 'feature/search'):
            self.assertFalse(self.decision(branch, event='workflow_dispatch'))

    def test_history_replacement_does_not_publish(self):
        before = self.repo.commit()
        self.repo.git('reset', '--hard', 'HEAD~1')
        self.repo.commit('docs: Separate history', name='README.md')
        self.assertFalse(self.decision(before=before))

    def test_push_requires_a_base_and_new_branches_publish_the_product(self):
        with self.assertRaises(ValueError):
            self.decision()
        self.assertTrue(self.decision(before='0' * 40))


if __name__ == '__main__':
    unittest.main()
