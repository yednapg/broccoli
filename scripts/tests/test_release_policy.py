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
            self.assertEqual(result["tag"], f"v{expected}-build42")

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
