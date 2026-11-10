"""Use isolated real histories to distinguish releases from bookkeeping."""
import importlib.util
from pathlib import Path
import unittest
import test_versioning

spec = importlib.util.spec_from_file_location('eligibility', Path(__file__).resolve().parents[1]/'ci/release-eligibility.py')
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


class EligibilityTests(unittest.TestCase):
    def setUp(self):
        self.fixture = test_versioning.VersionTests()
        self.fixture.setUp()
        self.addCleanup(self.fixture.doCleanups)
        self.git = self.fixture.git
        self.commit = self.fixture.commit
        self.root = self.fixture.root

    def decision(self, branch='dev', before=None, event='push'):
        return policy.release_decision(self.root, branch, before=before, event=event)['release']

    def product_commit(self, subject='feat(search): Add product change'):
        (self.root/'Sources').mkdir(exist_ok=True)
        return self.commit(subject, name='Sources/product')

    def test_tooling_and_docs_do_not_publish(self):
        self.git('switch','dev'); before=self.git('rev-parse','HEAD')
        self.commit('docs: Clarify workflow',name='README.md')
        self.assertFalse(self.decision(before=before))

    def test_product_changes_and_batch_push_publish(self):
        self.git('switch','dev'); before=self.git('rev-parse','HEAD')
        self.product_commit(); self.commit('docs: Clarify product')
        self.assertTrue(self.decision(before=before))

    def test_change_followed_by_revert_does_not_publish_unchanged_product(self):
        self.git('switch','dev'); before=self.git('rev-parse','HEAD')
        self.product_commit()
        (self.root/'Sources/product').unlink()
        self.commit('fix(search): Revert product change')
        self.assertFalse(self.decision(before=before))

    def test_back_sync_with_a_real_fix_does_not_publish(self):
        self.product_commit('fix(search): Apply stable fix')
        self.git('switch','beta'); beta=self.git('rev-parse','HEAD')
        self.git('merge','--no-ff','main','-m','chore: Merge main')
        self.assertFalse(self.decision('beta',beta))
        self.git('switch','dev'); dev=self.git('rev-parse','HEAD')
        self.git('merge','--no-ff','beta','-m','chore: Merge beta')
        self.assertFalse(self.decision(before=dev))
        self.product_commit()
        self.assertTrue(self.decision(before=dev))

    def test_product_promotion_publishes(self):
        self.git('switch','dev'); self.product_commit()
        self.git('switch','beta'); before=self.git('rev-parse','HEAD')
        self.git('merge','--no-ff','dev','-m','chore: Merge dev')
        self.assertTrue(self.decision('beta',before))

    def test_forward_merge_cannot_claim_sync(self):
        self.git('switch','dev'); self.product_commit()
        self.git('switch','beta'); before=self.git('rev-parse','HEAD')
        self.git('merge','--no-ff','dev','-m','chore: Merge dev\n\nBroccoli-Sync: dev')
        with self.assertRaises(ValueError): self.decision('beta',before)

    def test_manual_release_is_explicit_and_ai_stays_excluded(self):
        self.assertTrue(self.decision(event='workflow_dispatch'))
        self.assertFalse(self.decision('ai',event='workflow_dispatch'))

    def test_history_replacement_does_not_publish(self):
        self.git('switch','dev'); before=self.product_commit()
        self.git('switch','main'); self.commit('docs: Separate history')
        self.assertFalse(self.decision(before=before))

    def test_push_requires_a_base_and_major_policy_is_product_change(self):
        self.git('switch','dev')
        with self.assertRaises(ValueError): self.decision()
        before=self.git('rev-parse','HEAD')
        self.commit('build(version): Start next major',name='Support/VersionPolicy.json')
        self.assertTrue(self.decision(before=before))
        self.assertTrue(self.decision(before='0'*40))


if __name__ == '__main__': unittest.main()
