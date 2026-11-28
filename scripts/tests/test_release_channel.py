"""Exercise packaged identities in temporary bundles; no app launch or signing."""
import json
import os
import pathlib
import plistlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/release-channel.sh"
EXPECTED = {
    "public": ("Broccoli", "dev.gauravpandey.broccoli", "Broccoli"),
    "develop": ("Broccoli Develop", "dev.gauravpandey.broccoli.dev", "BroccoliDevelop"),
    "ai": ("Broccoli AI", "dev.gauravpandey.broccoli.ai", "BroccoliAI"),
}


def run_channel(channel, action, *arguments):
    environment = os.environ.copy()
    environment.pop("BROCCOLI_CHANNEL", None)
    environment["BROCCOLI_VERSION"] = "0.0.1"
    environment["BROCCOLI_DISPLAY_VERSION"] = "0.0.1-develop.2" if channel == "develop" else "0.0.1"
    if channel is not None:
        environment["BROCCOLI_CHANNEL"] = channel
    return subprocess.run(
        ["zsh", "-c", 'set -eu; source "$1"; ' + action, "channel-test", str(SCRIPT), *map(str, arguments)],
        env=environment, capture_output=True, text=True, check=False,
    )


class ReleaseChannelTests(unittest.TestCase):
    def test_branch_defaults_and_explicit_override(self):
        # A fake Git executable exercises branch selection without changing any repository.
        with tempfile.TemporaryDirectory() as directory:
            fake_git = pathlib.Path(directory) / "git"
            fake_git.write_text('#!/bin/sh\nprintf "%s\\n" "$TEST_BRANCH"\n')
            fake_git.chmod(0o755)
            for branch, expected in (("main", "public"), ("develop", "develop"), ("beta", "develop"),
                                     ("dev", "develop"), ("ai", "ai"), ("feature/example", "develop"),
                                     ("", "develop")):
                with self.subTest(branch=branch):
                    environment = os.environ.copy()
                    environment.pop("BROCCOLI_CHANNEL", None)
                    environment["PATH"] = directory + os.pathsep + environment["PATH"]
                    environment["TEST_BRANCH"] = branch
                    action = 'source "$1"; print -r -- "$BROCCOLI_CHANNEL"'
                    result = subprocess.run(["zsh", "-c", action, "test", str(SCRIPT)],
                                            env=environment, capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stdout.strip(), expected)
                    environment["BROCCOLI_CHANNEL"] = "ai"
                    result = subprocess.run(["zsh", "-c", action, "test", str(SCRIPT)],
                                            env=environment, capture_output=True, text=True)
                    self.assertEqual(result.stdout.strip(), "ai")

    def test_explicit_channels_are_distinct(self):
        for channel in EXPECTED:
            with self.subTest(channel=channel):
                result = run_channel(channel, 'print -r -- "$BROCCOLI_CHANNEL|$BROCCOLI_APP_NAME|$BROCCOLI_BUNDLE_IDENTIFIER|$BROCCOLI_ICON_NAME"')
                self.assertEqual(result.returncode, 0, result.stderr)
                selected = channel
                self.assertEqual(result.stdout.strip(), "|".join((selected, *EXPECTED[selected])))

    def test_retired_and_unknown_channels_stop_before_bundle_mutation(self):
        for retired in ("beta", "dev"):
            self.assertNotEqual(run_channel(retired, 'true').returncode, 0)
        with tempfile.TemporaryDirectory() as directory:
            marker = pathlib.Path(directory) / "unexpected"
            result = run_channel("preview", 'touch "$2"', marker)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("public, develop, or ai", result.stderr)
            self.assertFalse(marker.exists())

    def test_packaging_namespaces_each_app_without_mutating_source_templates(self):
        source = ROOT / "Support/Info.plist"
        strings = ROOT / "Support/en.lproj/InfoPlist.strings"
        original = plistlib.loads(source.read_bytes())
        source_bytes, strings_bytes = source.read_bytes(), strings.read_bytes()
        for channel, (name, bundle_id, icon) in EXPECTED.items():
            with self.subTest(channel=channel), tempfile.TemporaryDirectory() as directory:
                contents = pathlib.Path(directory) / (name + ".app") / "Contents"
                localized = contents / "Resources/en.lproj/InfoPlist.strings"
                localized.parent.mkdir(parents=True)
                shutil.copy2(source, contents / "Info.plist")
                shutil.copy2(strings, localized)
                result = run_channel(channel, 'broccoli_configure_channel_metadata "$2"', contents)
                self.assertEqual(result.returncode, 0, result.stderr)
                actual = plistlib.loads((contents / "Info.plist").read_bytes())
                self.assertEqual(actual["CFBundleIdentifier"], bundle_id)
                self.assertEqual(actual["CFBundleName"], name)
                self.assertEqual(actual["CFBundleDisplayName"], name)
                self.assertEqual(actual["CFBundleIconName"], icon)
                self.assertEqual(actual["CFBundleIconFile"], icon)
                self.assertEqual(actual["BroccoliReleaseChannel"], channel)
                self.assertEqual(actual["BroccoliDisplayVersion"], "0.0.1-develop.2" if channel == "develop" else "0.0.1")
                for key in ("CFBundleExecutable", "LSMinimumSystemVersion", "LSUIElement",
                            "CFBundleShortVersionString", "CFBundleVersion"):
                    self.assertEqual(actual[key], original[key])
                localized_info = json.loads(subprocess.check_output(
                    ["plutil", "-convert", "json", "-o", "-", str(localized)], text=True))
                self.assertEqual(localized_info, {"CFBundleName": name, "CFBundleDisplayName": name})
        self.assertEqual(source.read_bytes(), source_bytes)
        self.assertEqual(strings.read_bytes(), strings_bytes)

    def test_feeds_come_from_this_repository_and_ai_has_none(self):
        feeds = {channel: run_channel(channel, 'print -r -- "$BROCCOLI_FEED_URL"').stdout.strip()
                 for channel in EXPECTED}
        self.assertEqual(feeds["public"], "https://github.com/yednapg/broccoli/releases/latest/download/appcast.xml")
        self.assertEqual(feeds["develop"],
                         "https://github.com/yednapg/broccoli/releases/download/updates-develop/appcast.xml")
        self.assertEqual(feeds["ai"], "")

    def test_develop_requires_its_prerelease_label(self):
        environment = os.environ.copy()
        environment.update(BROCCOLI_CHANNEL="develop", BROCCOLI_VERSION="0.0.1", BROCCOLI_DISPLAY_VERSION="0.0.1")
        with tempfile.TemporaryDirectory() as directory:
            contents = pathlib.Path(directory) / "Contents"
            (contents / "Resources/en.lproj").mkdir(parents=True)
            shutil.copy2(ROOT / "Support/Info.plist", contents / "Info.plist")
            shutil.copy2(ROOT / "Support/en.lproj/InfoPlist.strings", contents / "Resources/en.lproj/InfoPlist.strings")
            result = subprocess.run(["zsh", "-c", 'set -eu; source "$1"; broccoli_configure_channel_metadata "$2"',
                                     "test", str(SCRIPT), str(contents)], env=environment, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("develop.1", result.stderr)

    def test_icons_are_channel_specific_and_original_green_artwork_is_preserved(self):
        for channel, (_, _, icon) in EXPECTED.items():
            document = ROOT / "Support" / (icon + ".icon")
            layers = [layer for group in json.loads((document / "icon.json").read_text())["groups"]
                      for layer in group["layers"]]
            self.assertNotIn("Beta Badge", [layer["name"] for layer in layers])
            for layer in layers:
                for rendition in layer["image-name-specializations"]:
                    self.assertTrue((document / "Assets" / rendition["value"]).is_file())
        for appearance in ("Light", "Dark"):
            self.assertEqual(
                (ROOT / f"Support/Broccoli.icon/Assets/Broccoli-{appearance}.png").read_bytes(),
                (ROOT / f"Support/Brand/Broccoli-AppIcon-{appearance}-1024.png").read_bytes(),
            )


if __name__ == "__main__":
    unittest.main()
