"""Export a branch without changing Git, then apply only channel compatibility.

The old AI prototype predates channel isolation. Its narrowly scoped adapters
below keep its product code and private connections out of the stable branches.
Every replacement is checked so an unfamiliar source revision fails closed.
"""
import argparse
import hashlib
import json
import pathlib
import plistlib
import shutil
import subprocess
import tarfile
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]


def replace(path, before, after):
    text = path.read_text()
    if text.count(before) != 1:
        raise ValueError(f"Channel adapter no longer matches {path.name}: {before!r}")
    path.write_text(text.replace(before, after))


def prepare(ref, destination):
    revision = subprocess.check_output(
        ["git", "-C", str(ROOT), "rev-parse", "--verify", ref + "^{commit}"], text=True).strip()
    destination.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryFile() as archive:
        subprocess.run(["git", "-C", str(ROOT), "archive", revision], stdout=archive, check=True)
        archive.seek(0)
        with tarfile.open(fileobj=archive) as contents:
            contents.extractall(destination, filter="data")

    import sys
    sys.path.insert(0, str(ROOT / "scripts"))
    from versioning import channel_for_branch, resolve
    channel = channel_for_branch(ref)
    if channel == "ai":
        # The prototype keeps the version in its own Info.plist and never publishes.
        version = plistlib.loads((destination / "Support/Info.plist").read_bytes())["CFBundleShortVersionString"]
        resolved = {"channel": "ai", "version": version, "display_version": version, "build": "1"}
    else:
        resolved = resolve(ROOT, channel, revision)
    original_hashes = {
        str(path.relative_to(destination)): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in destination.rglob("*") if path.is_file()
    }
    (destination / ".broccoli-version.json").write_text(json.dumps({
        "revision": revision, "channel": channel, "version": resolved["version"],
        "display_version": resolved["display_version"], "build": resolved["build"],
    }, indent=2) + "\n")

    # Packaging and its tests are shared; application features remain from ref.
    overlays = [
        "scripts/release-channel.sh", "scripts/select-xcode.sh", "scripts/build-app.sh",
        "scripts/install-local.sh", "scripts/verify.sh", "scripts/verify-signing.sh",
        "scripts/signing-profile.py", "scripts/versioning.py",
        "scripts/tests/test_versioning.py",
        "scripts/tests/test_release_channel.py",
        "scripts/tests/test_signing_profile.py", "Sources/BroccoliApp/AppIdentity.swift",
        "Support/SparklePublicKey.txt", "Support/ThirdParty/Sparkle-LICENSE.txt",
        "Tests/BroccoliAppTests/AppDistributionTests.swift",
        "Tests/BroccoliAppTests/ApplicationIconAssetTests.swift",
    ]
    legacy_ai = not (destination / "Sources/BroccoliApp/AppIdentity.swift").exists()
    for name in overlays:
        target = destination / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / name, target)
    for icon in ("Broccoli", "BroccoliDevelop", "BroccoliAI"):
        target = destination / f"Support/{icon}.icon"
        if not target.exists():
            shutil.copytree(ROOT / f"Support/{icon}.icon", target)

    # Preserve the source branch's version, deployment floor, permission text,
    # entitlements, and existing artwork. Only supply keys absent on old AI.
    info_path = destination / "Support/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    if "CFBundleDisplayName" not in info or "BroccoliReleaseChannel" not in info:
        info.setdefault("CFBundleDisplayName", "Broccoli")
        info.setdefault("BroccoliReleaseChannel", "public")
        info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
    localized = destination / "Support/en.lproj/InfoPlist.strings"
    if not localized.exists():
        localized.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / "Support/en.lproj/InfoPlist.strings", localized)

    preferences = destination / "Sources/BroccoliApp/AppPreferences.swift"
    text = preferences.read_text()
    if "distribution: AppDistribution" not in text:
        replace(preferences, "init(defaults: UserDefaults = .standard)",
                "init(defaults: UserDefaults = .standard, distribution: AppDistribution = AppIdentity.distribution)")
    before = "hotKey = .commandSpace" if legacy_ai else "hotKey = distribution == .beta ? .commandShiftSpace : .commandSpace"
    if "hotKey = distribution.defaultLauncherShortcut" not in preferences.read_text():
        replace(preferences, before, "hotKey = distribution.defaultLauncherShortcut")

    hotkey = destination / "Sources/BroccoliApp/GlobalHotKey.swift"
    canonical = (ROOT / "Sources/BroccoliApp/GlobalHotKey.swift").read_text()
    start, end = "    static let commandSpace", "    /// VoiceOver"
    text = hotkey.read_text()
    shortcut_definitions = canonical[canonical.index(start):canonical.index(end)]
    replace(hotkey, text[text.index(start):text.index(end)], shortcut_definitions)

    if legacy_ai:
        cache = destination / "Sources/BroccoliApp/NativeIconDiskCache.swift"
        replace(cache, "static func defaultDirectory() -> URL? {\n        guard let base = FileManager.default.urls(",
                "static func defaultDirectory(\n        bundleIdentifier: String = AppIdentity.bundleIdentifier,\n"
                "        baseDirectory: URL? = nil\n    ) -> URL? {\n"
                "        guard let base = baseDirectory ?? FileManager.default.urls(")
        replace(cache, '.appendingPathComponent("dev.gauravpandey.broccoli", isDirectory: true)',
                '.appendingPathComponent(bundleIdentifier, isDirectory: true)')
        delegate = destination / "Sources/BroccoliApp/AppDelegate.swift"
        replace(delegate, "PersistencePaths.applicationSupportDirectory()",
                "PersistencePaths.applicationSupportDirectory(bundleIdentifier: AppIdentity.bundleIdentifier)")
        replace(delegate, '.appendingPathComponent("Broccoli", isDirectory: true)',
                '.appendingPathComponent(AppIdentity.bundleIdentifier, isDirectory: true)')
        replace(destination / "Sources/BroccoliApp/ClipboardKeyProvider.swift",
                'private static let service = "dev.gauravpandey.broccoli.clipboard"',
                'private static let service = "\\(AppIdentity.bundleIdentifier).clipboard"')
        replace(destination / "Sources/BroccoliApp/Assistant/AssistantConnections.swift",
                'private static let service = "dev.gauravpandey.broccoli.connections"',
                'private static let service = "\\(AppIdentity.bundleIdentifier).connections"')
        replace(destination / "Sources/BroccoliApp/ClipboardMonitor.swift",
                "return bundleIdentifier == broccoliBundleIdentifier\n",
                "return bundleIdentifier == broccoliBundleIdentifier\n"
                "            || AppIdentity.supportedBundleIdentifiers.contains(bundleIdentifier)\n")
        replace(destination / "Sources/BroccoliApp/Settings/Panes/AboutSettingsPane.swift",
                'Text("Broccoli").font', 'Text(AppIdentity.displayName).font')
        replace(destination / "Sources/BroccoliApp/ActionRegistry.swift",
                'title: "Open Broccoli Settings"', 'title: "Open \\(AppIdentity.displayName) Settings"')
        replace(destination / "Sources/BroccoliApp/ActionRegistry.swift",
                'title: "Quit Broccoli"', 'title: "Quit \\(AppIdentity.displayName)"')
        replace(destination / "Sources/BroccoliApp/BroccoliMain.swift",
                'Button("Close Broccoli Settings")', 'Button("Close \\(AppIdentity.displayName) Settings")')
        replace(destination / "Sources/BroccoliApp/BroccoliMain.swift",
                'Button("Quit Broccoli")', 'Button("Quit \\(AppIdentity.displayName)")')
        replace(destination / "Sources/BroccoliApp/Settings/Panes/ActionsSettingsPane.swift",
                '? "Open Broccoli Settings"', '? "Open \\(AppIdentity.displayName) Settings"')
        # The prototype's native UI tests differ from the current application's.
        # Restrict this legacy snapshot to reviewed background-only test classes.
        verify = destination / "scripts/verify.sh"
        text = verify.read_text()
        start = text.index("    'BroccoliCoreTests|")
        end = text.index("'\n", start) + 1
        text = text[:start] + "    'BroccoliCoreTests|AppDistributionTests|ApplicationIconAssetTests|ClipboardKeyProviderTests|ClipboardKeyRequestGateTests'" + text[end:]
        verify.write_text(text)

    # Record exact overlay content for reproducibility without claiming that the
    # installed snapshot is an unmodified remote revision.
    digest = hashlib.sha256()
    adapted_files = []
    for path in sorted(destination.rglob("*")):
        if path.is_file():
            relative = str(path.relative_to(destination))
            data = path.read_bytes()
            digest.update(relative.encode() + b"\0")
            digest.update(data)
            if original_hashes.get(relative) != hashlib.sha256(data).hexdigest():
                adapted_files.append(relative)
    (destination / ".broccoli-source.json").write_text(json.dumps({
        "sourceRef": ref, "sourceRevision": revision,
        "channelSupport": "local overlay; not an unmodified remote build",
        "sourceSHA256": digest.hexdigest(), "legacyAIAdapter": legacy_ai,
        "adaptedFiles": adapted_files,
    }, indent=2) + "\n")
    print(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ref")
    parser.add_argument("destination", type=pathlib.Path)
    arguments = parser.parse_args()
    prepare(arguments.ref, arguments.destination.resolve())
