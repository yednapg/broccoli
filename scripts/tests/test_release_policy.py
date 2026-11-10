"""Release decisions can be checked without signing, credentials, or native UI."""
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "policy", Path(__file__).resolve().parents[1] / "ci/release-policy.py")
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


class ReleasePolicyTests(unittest.TestCase):
    def metadata(self, branch, **kwargs):
        return policy.release_metadata(branch, kwargs.get("revision", "a" * 40),
                                       kwargs.get("build", "42"),
                                       {"CFBundleShortVersionString": kwargs.get("version", "0.1.0")})

    def test_stable_requires_publish_but_testing_channels_are_prereleases(self):
        for branch, channel, name, draft in (
            ("main", "public", "Broccoli", True),
            ("beta", "beta", "Broccoli Beta", False),
            ("dev", "dev", "Broccoli Dev", False),
        ):
            result = self.metadata(branch)
            self.assertEqual((result["channel"], result["app_name"], result["draft"]),
                             (channel, name, draft))
            expected = "0.1.0" + (f"-{channel}" if channel != "public" else "")
            self.assertEqual(result["display_version"], expected)
            self.assertEqual(result["version"], "0.1.0")
            self.assertEqual(result["tag"], f"v{expected}")

    def test_dev_versions_count_publications_not_commits(self):
        next_version = lambda releases, source='0.0.999': policy.next_dev_release_version(releases,'0.0.101',source)
        self.assertEqual(next_version([]),'0.0.101')
        self.assertEqual(next_version([],'0.0.1'),'0.0.101')
        releases=[{'tag_name':'v0.0.101-dev-build42','draft':False,'prerelease':True}]
        self.assertEqual(next_version(releases),'0.0.102')
        # Repeated failed or cancelled attempts have not published anything new.
        self.assertEqual(next_version(releases),'0.0.102')
        releases.append({'tag_name':'v0.0.102-dev-build44','draft':False,'prerelease':True})
        self.assertEqual(next_version(releases),'0.0.103')
        self.assertEqual(next_version(releases,'1.0.999'),'1.0.0')
        releases.append({'tag_name':'v1.0.0-dev-build45','draft':False,'prerelease':True})
        self.assertEqual(next_version(releases,'1.0.999'),'1.0.1')
        with self.assertRaisesRegex(ValueError,'lower'):
            next_version(releases,'0.0.1')

    def test_dev_internal_builds_count_published_releases(self):
        next_identity=lambda releases: policy.next_dev_release_identity(releases,'0.0.101','0.0.200')
        self.assertEqual(next_identity([]),('0.0.101','1'))
        releases=[{'tag_name':'v0.0.101-dev-build1','draft':False,'prerelease':True}]
        self.assertEqual(next_identity(releases),('0.0.102','2'))
        self.assertEqual(next_identity(releases),('0.0.102','2'))
        releases += [
            {'tag_name':'updates-dev','draft':False,'prerelease':True},
            {'tag_name':'v0.1.0-beta-build88','draft':False,'prerelease':True},
            {'tag_name':'v0.0.102-dev-build99','draft':True,'prerelease':True}]
        self.assertEqual(next_identity(releases),('0.0.102','2'))
        releases.append({'tag_name':'v0.0.102-dev-build2','draft':False,'prerelease':True})
        self.assertEqual(next_identity(releases),('0.0.103','3'))

    def test_clean_dev_tags_keep_internal_builds_in_metadata(self):
        releases=[{'tag_name':'v0.0.101-dev','draft':False,'prerelease':True,'broccoli_build':'1'}]
        self.assertEqual(policy.next_dev_release_identity(releases,'0.0.101','0.0.400'),('0.0.102','2'))
        releases[0].pop('broccoli_build')
        with self.assertRaisesRegex(ValueError,'missing'):
            policy.next_dev_release_identity(releases,'0.0.101','0.0.400')

    def test_dev_counter_ignores_drafts_feeds_and_other_channels(self):
        releases=[
            {'tag_name':'updates-dev','draft':False,'prerelease':True},
            {'tag_name':'v0.2.0-beta-build9','draft':False,'prerelease':True},
            {'tag_name':'v1.0.0-build10','draft':False,'prerelease':False},
            {'tag_name':'v0.0.999-dev-build11','draft':True,'prerelease':True}]
        self.assertEqual(policy.next_dev_release_version(releases,'0.0.101','0.0.42'),'0.0.101')
        for release in [
            {'tag_name':'vgarbage-dev-build8','draft':False,'prerelease':True},
            {'tag_name':'v0.0.101-dev-build8','draft':False,'prerelease':False}]:
            with self.assertRaises(ValueError):
                policy.next_dev_release_version([release],'0.0.101','0.0.42')

    def test_ai_and_untrusted_branches_cannot_release(self):
        for branch in ("ai", "feature/test", "refs/heads/main", "", "MAIN"):
            with self.subTest(branch=branch), self.assertRaises(ValueError):
                self.metadata(branch)

    def test_revision_and_version_cannot_inject_release_commands(self):
        for arguments in ({"revision": "main"}, {"build": "0"}, {"build": "1;id"},
                          {"version": "1.0-beta"}, {"version": "1.2.3.4"}):
            with self.subTest(arguments=arguments), self.assertRaises(ValueError):
                self.metadata("dev", **arguments)


if __name__ == "__main__":
    unittest.main()
