"""Verify snapshot adapters preserve branch features, versions, and entitlements."""
import contextlib
import importlib.util
import io
import json
import os
import pathlib
import plistlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("channel_source", ROOT / "scripts/prepare-channel-source.py")
adapter = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(adapter)


def original(ref, path):
    return subprocess.check_output(["git", "-C", str(ROOT), "show", f"{ref}:{path}"])


class ChannelSourceTests(unittest.TestCase):
    def check_snapshot(self, ref):
        allowed = {
            "AppIdentity.swift", "AppPreferences.swift", "GlobalHotKey.swift",
            "NativeIconDiskCache.swift", "AppDelegate.swift", "ClipboardKeyProvider.swift",
            "ClipboardMonitor.swift", "AssistantConnections.swift", "AboutSettingsPane.swift",
            "ActionRegistry.swift", "BroccoliMain.swift", "ActionsSettingsPane.swift",
        }
        with tempfile.TemporaryDirectory() as directory:
            directory = pathlib.Path(directory)
            destination = directory / "source"
            with contextlib.redirect_stdout(io.StringIO()):
                adapter.prepare(ref, destination)
            metadata = json.loads((destination / ".broccoli-source.json").read_text())
            for path in metadata["adaptedFiles"]:
                if path.startswith("Sources/"):
                    self.assertIn(pathlib.Path(path).name, allowed)
                    self.assertTrue(path.startswith("Sources/BroccoliApp/"))
            # Representative feature implementations must remain byte-identical.
            for path in ("Sources/BroccoliCore/SearchEngine.swift",
                         "Sources/BroccoliCore/CalculatorEngine.swift",
                         "Sources/BroccoliApp/LauncherCoordinator.swift",
                         "Sources/BroccoliApp/LauncherPanelController.swift",
                         "Support/Broccoli.entitlements", "Support/BroccoliDevelopment.entitlements"):
                self.assertEqual((destination / path).read_bytes(), original(ref, path), path)
            before = plistlib.loads(original(ref, "Support/Info.plist"))
            after = plistlib.loads((destination / "Support/Info.plist").read_bytes())
            for key, value in before.items():
                self.assertEqual(after[key], value, key)
            self.assertEqual(metadata["sourceRef"], ref)
            version = json.loads((destination / ".broccoli-version.json").read_text())
            self.assertIn(version["channel"], ("public", "develop", "ai"))
            self.assertTrue(version["display_version"].startswith(version["version"]))
            return metadata

    def test_current_branch_preserves_product_code_and_bundle_metadata(self):
        self.check_snapshot("HEAD")

    def test_legacy_ai_keeps_its_assistant_and_isolates_its_identity(self):
        exists = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--verify", "ai^{commit}"],
                                capture_output=True).returncode == 0
        if not exists:
            self.skipTest("The AI branch is not present in this checkout")
        metadata = self.check_snapshot("ai")
        already_channel_aware = subprocess.run(
            ["git", "-C", str(ROOT), "cat-file", "-e", "ai:Sources/BroccoliApp/AppIdentity.swift"],
            capture_output=True).returncode == 0
        self.assertEqual(metadata["legacyAIAdapter"], not already_channel_aware)

    def test_changed_or_ambiguous_adapter_input_fails_without_writing(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "input.swift"
            for text in ("changed source", "expected expected"):
                path.write_text(text)
                with self.assertRaises(ValueError):
                    adapter.replace(path, "expected", "replacement")
                self.assertEqual(path.read_text(), text)


if __name__ == "__main__":
    unittest.main()
