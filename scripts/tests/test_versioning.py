"""Exercise real Git histories in isolated temporary repositories, without app/UI activity."""
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import warnings

SPEC = importlib.util.spec_from_file_location('versioning', Path(__file__).resolve().parents[1] / 'versioning.py')
versioning = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(versioning)


class VersionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / 'repo'
        self.root.mkdir()
        self.env = {**os.environ, 'GIT_CONFIG_NOSYSTEM': '1', 'GIT_CONFIG_GLOBAL': '/dev/null'}
        for key in list(self.env):
            if key in ('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR', 'GIT_CONFIG_COUNT') or key.startswith(('GIT_CONFIG_KEY_', 'GIT_CONFIG_VALUE_')):
                self.env.pop(key)
        self.git('init', '-b', 'main')
        self.git('config', 'user.name', 'Version test')
        self.git('config', 'user.email', 'version@example.invalid')
        (self.root/'Support').mkdir()
        (self.root/'Support/Info.plist').write_bytes(plistlib.dumps({'CFBundleShortVersionString':'0.0.1'}))
        (self.root/versioning.POLICY).write_text(json.dumps({'schema':1,'initial_version':'0.0.1','major':0}))
        self.commit('build(version): Initialize version policy')
        self.git('branch', 'beta')
        self.git('branch', 'dev')

    def git(self, *args):
        return subprocess.check_output(['git','-C',str(self.root),*args],env=self.env,text=True,stderr=subprocess.DEVNULL).strip()

    def commit(self, message, name='work'):
        path=self.root/name
        path.write_text(path.read_text()+'x' if path.exists() else 'x')
        self.git('add','.')
        self.git('commit','-m',message)
        return self.git('rev-parse','HEAD')

    def version(self, branch, revision='HEAD'):
        return versioning.resolve_version(self.root,branch,revision)['version']

    def promote(self, source, destination):
        self.git('switch',destination)
        self.git('merge','--no-ff',source,'-m',f'chore: Merge {source}')

    def test_initialization_and_each_ordinary_commit(self):
        self.git('switch','dev')
        self.assertEqual(self.version('dev'),'0.0.1')
        first=self.commit('feat(search): Add first change')
        self.assertEqual(self.version('dev'),'0.0.2')
        self.commit('fix(search): Improve the change')
        self.assertEqual(self.version('dev'),'0.0.3')
        self.assertEqual(self.version('dev',first),'0.0.2')

    def test_promotions_reset_patch_and_stable_preserves_beta(self):
        self.git('switch','dev')
        self.commit('feat(search): Add a change')
        self.promote('dev','beta')
        self.assertEqual(self.version('beta'),'0.1.0')
        self.commit('fix(search): Fix beta detail')
        self.assertEqual(self.version('beta'),'0.1.1')
        self.promote('beta','main')
        self.assertEqual(self.version('main'),'0.1.1')
        self.git('switch','dev')
        self.commit('feat(search): Add another change')
        self.promote('dev','beta')
        self.assertEqual(self.version('beta'),'0.2.0')
        self.promote('beta','main')
        self.assertEqual(self.version('main'),'0.2.0')

    def test_major_action_and_first_promotion_preserve_new_cycle(self):
        self.git('switch','dev')
        self.commit('feat(search): Add a change')
        self.assertTrue(versioning.start_major(self.root,1))
        self.commit('chore(version): Start next major cycle')
        self.assertEqual(self.version('dev'),'1.0.0')
        self.assertFalse(versioning.start_major(self.root,1))
        with self.assertRaises(ValueError): versioning.start_major(self.root,3)
        self.promote('dev','beta')
        self.assertEqual(self.version('beta'),'1.0.0')
        self.promote('beta','main')
        self.assertEqual(self.version('main'),'1.0.0')
        self.git('switch','dev')
        self.commit('feat(search): Continue development')
        self.promote('dev','beta')
        self.assertEqual(self.version('beta'),'1.1.0')

    def test_fix_synchronization_preserves_versions_and_fixes(self):
        self.git('switch','dev'); self.commit('feat(search): Add change')
        self.promote('dev','beta'); self.promote('beta','main')
        self.commit('fix(search): Apply stable fix',name='hotfix')
        self.git('switch','beta'); beta=self.version('beta')
        self.git('merge','--no-ff','main','-m','chore: Merge main')
        self.assertEqual(self.version('beta'),beta)
        self.assertTrue((self.root/'hotfix').exists())
        self.git('switch','dev'); dev=self.version('dev')
        self.git('merge','--no-ff','beta','-m','chore: Merge beta')
        self.assertEqual(self.version('dev'),dev)
        self.assertTrue((self.root/'hotfix').exists())
        self.commit('feat(search): Continue normal development')
        self.assertEqual(self.version('dev'),'0.0.3')
        self.promote('dev','beta')
        self.assertEqual(self.version('beta'),'0.2.0')

    def test_explicit_sync_marker_is_neutral_only_on_back_merges(self):
        self.git('switch','main'); self.commit('fix(search): Apply stable fix',name='hotfix')
        self.git('switch','beta')
        self.git('merge','--no-ff','main','-m','chore: Bring in stable fix\n\nBroccoli-Sync: main')
        self.assertEqual(self.version('beta'),'0.0.1')
        self.git('switch','dev'); self.commit('feat(search): Add feature')
        self.git('switch','beta')
        self.git('merge','--no-ff','dev','-m','chore: Merge dev\n\nBroccoli-Sync: dev')
        with self.assertRaisesRegex(ValueError,'Synchronization is limited'):
            self.version('beta')

    def test_single_commit_cannot_claim_to_be_synchronization(self):
        self.git('switch','dev'); self.commit('chore: Merge beta')
        with self.assertRaisesRegex(ValueError,'two-parent'):
            self.version('dev')

    def test_major_action_cannot_modify_beta_or_stable(self):
        for branch in ['main','beta']:
            self.git('switch',branch)
            before=(self.root/versioning.POLICY).read_bytes()
            with self.assertRaisesRegex(ValueError,'checked-out dev'):
                versioning.start_major(self.root,1)
            self.assertEqual((self.root/versioning.POLICY).read_bytes(),before)

    def test_feature_merge_counts_each_new_commit_once(self):
        self.git('switch','dev')
        self.git('switch','-c','feature/search')
        self.commit('feat(search): First change')
        self.commit('feat(search): Second change')
        self.git('switch','dev')
        self.git('merge','--no-ff','feature/search','-m','chore: Merge feature/search')
        self.assertEqual(self.version('dev'),'0.0.4')

    def test_packaging_another_channel_does_not_promote_source(self):
        self.git('switch','dev'); self.commit('feat(search): Add change')
        self.promote('dev','beta')
        output=subprocess.check_output(['python3',str(Path(versioning.__file__)), '--root',str(self.root),'--channel','public','--json'],text=True)
        self.assertEqual(json.loads(output)['display_version'],'0.1.0')
        self.assertEqual(self.version('beta'),'0.1.0')

    def test_normal_local_and_github_merge_messages(self):
        for message, source in [
            ('chore: Merge dev','dev'),
            ("Merge branch 'dev' into beta",'dev'),
            ("Merge remote-tracking branch 'origin/beta'",'beta'),
            ('Merge pull request #12 from yednapg/dev','dev'),
            ('Merge pull request #12 from yednapg/feature/ui\n\nchore: Merge dev','feature/ui'),
            ('Custom subject\n\nBroccoli-Promotion: beta','beta')]:
            self.assertEqual(versioning.promotion_source(message),source)

    def test_unmarked_channel_merge_fails_closed(self):
        self.git('switch','dev'); self.commit('feat(search): Add change')
        self.git('switch','beta'); self.git('merge','--no-ff','dev','-m','Custom message without source')
        with self.assertRaisesRegex(ValueError,'Unrecognized merge'):
            self.version('beta')
        head=self.git('rev-parse','HEAD')
        result=versioning.resolve_version(self.root,'beta',promotion_override=(head,'dev'))
        self.assertEqual(result['version'],'0.1.0')

    def test_stable_hotfix_cannot_be_lost_by_lower_version_promotion(self):
        self.git('switch','dev'); self.commit('feat(search): Add change')
        self.promote('dev','beta'); self.promote('beta','main')
        self.commit('fix(search): Apply stable hotfix',name='hotfix')
        self.commit('fix(search): Apply another hotfix',name='hotfix')
        self.git('switch','beta'); self.commit('docs: Clarify beta',name='detail')
        self.promote('beta','main')
        with self.assertRaisesRegex(ValueError, 'lower the version'):
            self.version('main')

    def test_direct_dev_to_main_promotion_is_rejected(self):
        self.git('switch','dev'); self.commit('feat(search): Add change')
        self.promote('dev','main')
        with self.assertRaisesRegex(ValueError,'through Beta'):
            self.version('main')

    def test_fixed_followup_can_recover_without_history_rewrite(self):
        self.git('switch','dev'); self.commit('feat(search): Add change')
        self.git('switch','beta'); self.git('merge','--no-ff','dev','-m','Unrecognized custom merge')
        bad=self.git('rev-parse','HEAD')
        with self.assertRaises(ValueError): self.version('beta',bad)
        self.commit('docs: Repair the development flow',name='repair')
        with warnings.catch_warnings(record=True) as notices:
            self.assertEqual(self.version('beta'),'0.0.4')
            self.assertTrue(notices)

    def test_removed_policy_cannot_silently_reset_version(self):
        (self.root/versioning.POLICY).unlink()
        self.commit('chore: Remove policy accidentally')
        with self.assertRaisesRegex(ValueError,'policy was removed'):
            self.version('main')
        (self.root/versioning.POLICY).write_text(json.dumps({'schema':1,'initial_version':'0.0.1','major':0}))
        self.commit('fix(version): Restore the policy')
        with warnings.catch_warnings(record=True):
            self.assertEqual(self.version('main'),'0.0.3')

    def test_shallow_history_is_rejected(self):
        self.commit('docs: Add detail')
        clone=Path(self.temp.name)/'shallow'
        subprocess.run(['git','clone','--depth','1',self.root.as_uri(),str(clone)],env=self.env,check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        with self.assertRaisesRegex(ValueError,'full Git history'):
            versioning.resolve_version(clone,'main')

    def test_snapshot_version_must_match_channel_and_source(self):
        snapshot=Path(self.temp.name)/'snapshot'; snapshot.mkdir()
        (snapshot/'.broccoli-source.json').write_text(json.dumps({'sourceRevision':'abc'}))
        path=snapshot/'.broccoli-version.json'
        path.write_text(json.dumps({'revision':'abc','channel':'beta','version':'0.2.0'}))
        self.assertEqual(versioning.resolve_version(snapshot,'beta')['display_version'],'0.2.0-beta')
        with self.assertRaises(ValueError): versioning.resolve_version(snapshot,'dev')
        path.write_text(json.dumps({'revision':'wrong','channel':'beta','version':'0.2.0'}))
        with self.assertRaises(ValueError): versioning.resolve_version(snapshot,'beta')


if __name__=='__main__': unittest.main()
