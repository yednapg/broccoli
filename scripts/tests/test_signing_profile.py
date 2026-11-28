"""Background-safe signing-policy tests; no Keychain access or app launch."""

import copy
import datetime
import importlib.util
import pathlib
import unittest


SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "signing-profile.py"
SPEC = importlib.util.spec_from_file_location("signing_profile", SCRIPT)
signing = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(signing)

BUNDLE_ID = "dev.gauravpandey.broccoli"
TEAM_ID = "TEAM123456"
PREFIX = "OLDPREFIX1"
APP_ID = PREFIX + "." + BUNDLE_ID
NOW = datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)


def profile():
    return {
        "Platform": ["OSX"],
        "ExpirationDate": datetime.datetime(2099, 1, 1),
        "TeamIdentifier": [TEAM_ID],
        "ApplicationIdentifierPrefix": [PREFIX],
        "DeveloperCertificates": [b"fixture certificate"],
        "Entitlements": {
            "com.apple.application-identifier": APP_ID,
            "com.apple.developer.team-identifier": TEAM_ID,
            "keychain-access-groups": [PREFIX + ".*"],
        },
    }


class SigningProfileTests(unittest.TestCase):
    def resolve(self, value):
        return signing.resolve_entitlements(value, BUNDLE_ID, {}, now=NOW)

    def test_uses_actual_app_prefix_instead_of_team_id(self):
        result = self.resolve(profile())
        self.assertEqual(result["com.apple.application-identifier"], APP_ID)
        self.assertEqual(result["com.apple.developer.team-identifier"], TEAM_ID)
        self.assertEqual(result["keychain-access-groups"], [APP_ID])

    def test_keeps_unrestricted_base_entitlements_without_mutating_input(self):
        base = {"com.apple.security.automation.apple-events": True}
        expected = copy.deepcopy(base)
        result = signing.resolve_entitlements(profile(), BUNDLE_ID, base, now=NOW)
        self.assertTrue(result["com.apple.security.automation.apple-events"])
        self.assertEqual(base, expected)

    def test_resolves_wildcard_profile_to_app_private_group(self):
        value = profile()
        value["Entitlements"]["com.apple.application-identifier"] = PREFIX + ".*"
        self.assertEqual(self.resolve(value)["keychain-access-groups"], [APP_ID])

    def test_prereleases_require_their_own_provisioned_identity_and_private_group(self):
        for channel in ("dev", "preview"):  # Develop uses the .dev bundle ID.
            with self.subTest(channel=channel):
                bundle_id = BUNDLE_ID + "." + channel
                with self.assertRaises(signing.ProfileError):
                    signing.resolve_entitlements(profile(), bundle_id, {}, now=NOW)
                channel_profile = profile()
                channel_profile["Entitlements"]["com.apple.application-identifier"] = PREFIX + "." + bundle_id
                result = signing.resolve_entitlements(channel_profile, bundle_id, {}, now=NOW)
                self.assertEqual(result["keychain-access-groups"], [PREFIX + "." + bundle_id])
                with self.assertRaises(signing.ProfileError):
                    signing.resolve_entitlements(channel_profile, BUNDLE_ID, {}, now=NOW)

    def test_rejects_wrong_bundle_identifier(self):
        value = profile()
        value["Entitlements"]["com.apple.application-identifier"] = PREFIX + ".other.app"
        with self.assertRaisesRegex(signing.ProfileError, "bundle identifier"):
            self.resolve(value)

    def test_rejects_ambiguous_prefix(self):
        value = profile()
        value["ApplicationIdentifierPrefix"] = [PREFIX, "OTHER12345"]
        value["Entitlements"]["com.apple.application-identifier"] = "*"
        with self.assertRaisesRegex(signing.ProfileError, "uniquely"):
            self.resolve(value)

    def test_rejects_expired_or_undated_profile(self):
        for expiration in (None, datetime.datetime(2025, 1, 1)):
            value = profile()
            value["ExpirationDate"] = expiration
            with self.assertRaises(signing.ProfileError):
                self.resolve(value)

    def test_rejects_non_mac_profile(self):
        value = profile()
        value["Platform"] = ["iOS"]
        with self.assertRaisesRegex(signing.ProfileError, "macOS"):
            self.resolve(value)

    def test_rejects_profile_without_signing_certificates(self):
        value = profile()
        value["DeveloperCertificates"] = []
        with self.assertRaisesRegex(signing.ProfileError, "signing certificates"):
            self.resolve(value)

    def test_ad_hoc_entitlements_cannot_claim_provisioned_identity(self):
        signing.verify_development({"com.apple.security.automation.apple-events": True})
        for key in ("com.apple.application-identifier", "com.apple.developer.team-identifier",
                    "keychain-access-groups"):
            with self.subTest(entitlement=key), self.assertRaises(signing.ProfileError):
                signing.verify_development({key: "unexpected"})

    def test_only_ad_hoc_builds_linking_sparkle_use_the_library_validation_exception(self):
        exception = {signing.DISABLE_LIBRARY_VALIDATION: True}
        signing.verify_development(exception, uses_sparkle=True)
        with self.assertRaisesRegex(signing.ProfileError, "exception requires Sparkle"):
            signing.verify_development(exception)
        with self.assertRaisesRegex(signing.ProfileError, "needs the local library validation exception"):
            signing.verify_development({}, uses_sparkle=True)
        with self.assertRaisesRegex(signing.ProfileError, "Provisioned builds"):
            signing.resolve_entitlements(profile(), BUNDLE_ID, exception, now=NOW)
        signed = {**self.resolve(profile()), **exception}
        with self.assertRaisesRegex(signing.ProfileError, "Provisioned builds"):
            signing.verify_identity(profile(), BUNDLE_ID, signed, b"fixture certificate", TEAM_ID)

    def test_rejects_team_mismatch(self):
        value = profile()
        value["TeamIdentifier"] = ["OTHERTEAM1"]
        with self.assertRaisesRegex(signing.ProfileError, "team identifiers"):
            self.resolve(value)

    def test_rejects_profile_without_private_group_authorization(self):
        for groups in ([], ["OTHER12345.*"], [PREFIX + ".shared"]):
            value = profile()
            value["Entitlements"]["keychain-access-groups"] = groups
            with self.assertRaisesRegex(signing.ProfileError, "private Keychain group"):
                self.resolve(value)

    def test_wildcards_are_not_general_shell_patterns(self):
        for pattern in (PREFIX + ".?", PREFIX + ".[a-z]*", "*" + BUNDLE_ID):
            self.assertFalse(signing.permits(pattern, APP_ID))

    def test_verifies_actual_signing_certificate_and_entitlements(self):
        value = profile()
        signing.verify_identity(value, BUNDLE_ID, self.resolve(value),
                                b"fixture certificate", TEAM_ID)

    def test_rejects_different_signing_certificate(self):
        value = profile()
        with self.assertRaisesRegex(signing.ProfileError, "signing certificate"):
            signing.verify_identity(value, BUNDLE_ID, self.resolve(value),
                                    b"other certificate", TEAM_ID)

    def test_rejects_signed_entitlement_or_certificate_team_mismatch(self):
        value = profile()
        for changed_key in ("com.apple.application-identifier", "com.apple.developer.team-identifier",
                            "keychain-access-groups"):
            actual = self.resolve(value)
            actual[changed_key] = "unexpected"
            with self.subTest(entitlement=changed_key), self.assertRaises(signing.ProfileError):
                signing.verify_identity(value, BUNDLE_ID, actual, b"fixture certificate", TEAM_ID)
        with self.assertRaisesRegex(signing.ProfileError, "Team ID"):
            signing.verify_identity(value, BUNDLE_ID, self.resolve(value),
                                    b"fixture certificate", "OTHERTEAM1")


if __name__ == "__main__":
    unittest.main()
