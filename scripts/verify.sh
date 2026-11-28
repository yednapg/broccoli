#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
source "${SCRIPT_DIR}/release-channel.sh"
source "${SCRIPT_DIR}/select-xcode.sh"

VERIFY_UNIVERSAL="${VERIFY_UNIVERSAL:-0}"
BACKGROUND_INSTALL="${BROCCOLI_BACKGROUND_INSTALL:-0}"
if [[ "${VERIFY_UNIVERSAL}" != "0" && "${VERIFY_UNIVERSAL}" != "1" ]]; then
  print -u2 "VERIFY_UNIVERSAL must be 0 or 1."
  exit 2
fi
if [[ "${BACKGROUND_INSTALL}" != "0" && "${BACKGROUND_INSTALL}" != "1" ]]; then
  print -u2 "BROCCOLI_BACKGROUND_INSTALL must be 0 or 1."
  exit 2
fi

cd "${PROJECT_DIR}"

print "==> Checking release-channel isolation"
python3 -B "${SCRIPT_DIR}/tests/test_release_channel.py"

print "==> Checking automatic version policy"
python3 -B "${SCRIPT_DIR}/tests/test_versioning.py"

print "==> Checking signing profile policy"
python3 -B "${SCRIPT_DIR}/tests/test_signing_profile.py"

if [[ "${BACKGROUND_INSTALL}" == "1" ]]; then
  print "==> Running background-safe tests (desktop tests deferred)"
  # The native field-editor test sends key events through NSApp. Keep it in
  # the full suite, outside background verification on the user's desktop.
  BROCCOLI_ALIGNMENT_WINDOW_TESTS=0 swift test --filter \
    'BroccoliCoreTests|AppSearchTests|AppSearchScriptRunnerTests|MailHeaderSearchTests|MailHeaderCacheTests|FileSearchTypeTests|AppUpdaterTests|LauncherSearchAlignmentTests|LauncherEmptyClipboardTests|LauncherPreviewRendererTests/testPreviewQueryHidesThePlaceholderAndShowsTheClearButton|AppIdentityTests|AppDistributionTests|ApplicationIconAssetTests|LauncherPreviewWallpaperLoaderTests|LauncherPreviewWallpaperProviderTests|LauncherPreviewSceneTests|LauncherPreviewAnchorTests|SettingsPreviewCatalogTests|ClipboardKeyProviderTests|ClipboardKeyRequestGateTests|ClipboardHistoryStorageTests|ClipboardCaptureTests|ClipboardPrivacyChoiceTests|WindowShortcutResetTests|FilesSettingsFolderSelectionTests|FilesSettingsFolderLayoutTests|LauncherReturnHintTests|LauncherCalculatorPreviewTests|SettingsSearchTests|SettingsNavigationTests|SettingsNativeSearchInputTests/(testFindsTheActualSwiftUISidebarFieldInTheWindowFrame|testNativeEditingReturnAndClearReachTheSameModel|testNativeArrowsAndEscapeDoNotEditTheQueryOrTakeFocus)|SettingsSidebarSelectionTests|ClipboardNonactivatingSourceTests|SettingsStatePresentationTests|LauncherAlignmentGuidesTests|ApplicationLifecycleTests/(testHandLaunchOpensSettingsAndLoginLaunchStaysQuiet|testBackgroundLaunchStaysQuiet)'
else
  print "==> Running tests"
  swift test
fi

print "==> Running performance gates"
zsh "${SCRIPT_DIR}/run-benchmark.sh"

print "==> Building application (UNIVERSAL=${VERIFY_UNIVERSAL})"
UNIVERSAL="${VERIFY_UNIVERSAL}" zsh "${SCRIPT_DIR}/build-app.sh"

APP_PATH="${PROJECT_DIR}/build/${BROCCOLI_APP_NAME}.app"
EXECUTABLE_PATH="${APP_PATH}/Contents/MacOS/Broccoli"
ASSET_CATALOG_PATH="${APP_PATH}/Contents/Resources/Assets.car"

print "==> Verifying application signature"
codesign --verify --deep --strict "${APP_PATH}"
zsh "${SCRIPT_DIR}/verify-signing.sh" "${APP_PATH}"

for IDENTITY_KEY in CFBundleName CFBundleDisplayName; do
  if [[ "$(/usr/libexec/PlistBuddy -c "Print :${IDENTITY_KEY}" "${APP_PATH}/Contents/Info.plist")" != "${BROCCOLI_APP_NAME}" ]]; then
    print -u2 "Expected ${IDENTITY_KEY} to identify ${BROCCOLI_APP_NAME}."
    exit 1
  fi
done
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${APP_PATH}/Contents/Info.plist")" != "${BROCCOLI_BUNDLE_IDENTIFIER}" \
   || "$(/usr/libexec/PlistBuddy -c 'Print :BroccoliReleaseChannel' "${APP_PATH}/Contents/Info.plist")" != "${BROCCOLI_CHANNEL}" ]]; then
  print -u2 "The application identity does not match the selected release channel."
  exit 1
fi
python3 - "${APP_PATH}/Contents/Info.plist" "${BROCCOLI_CHANNEL}" <<'PYTHON'
import plistlib, re, sys
from pathlib import Path
info = plistlib.loads(Path(sys.argv[1]).read_bytes())
version = info["CFBundleShortVersionString"]
assert re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version), "Bundle version must stay numeric"
expected = info["BroccoliDisplayVersion"]
if sys.argv[2] == "develop":
    assert re.fullmatch(re.escape(version) + r"-develop\.[1-9][0-9]*", expected), "Develop must show its prerelease label"
else:
    assert expected == version, "Displayed version/channel mismatch"
print(f"Verified version: {expected} ({info['CFBundleVersion']})")
PYTHON
if [[ -d "${APP_PATH}/Contents/Frameworks/Sparkle.framework" ]]; then
  cmp "${PROJECT_DIR}/Support/ThirdParty/Sparkle-LICENSE.txt" "${APP_PATH}/Contents/Resources/ThirdParty/Sparkle-LICENSE.txt"
  if [[ "${BROCCOLI_CHANNEL}" != ai ]]; then
    python3 - "${APP_PATH}/Contents/Info.plist" "${PROJECT_DIR}/Support/SparklePublicKey.txt" "${BROCCOLI_FEED_URL}" <<'PYTHON'
import plistlib, sys
from pathlib import Path
info = plistlib.loads(Path(sys.argv[1]).read_bytes())
assert info["SUPublicEDKey"] == Path(sys.argv[2]).read_text().strip(), "Update signing key mismatch"
assert sys.argv[3].startswith("https://github.com/yednapg/broccoli/releases/"), "Updates must come from this repository"
assert info["SUFeedURL"] == sys.argv[3], "Update channel mismatch"
assert info["SUEnableAutomaticChecks"] is True
assert info["SUAutomaticallyUpdate"] is False
assert info["SUAllowsAutomaticUpdates"] is False, "Installing updates requires consent"
assert info["SUEnableSystemProfiling"] is False
PYTHON
  fi
  if [[ "${VERIFY_UNIVERSAL}" == 1 ]]; then
    for SPARKLE_BINARY in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater \
      XPCServices/Downloader.xpc/Contents/MacOS/Downloader \
      XPCServices/Installer.xpc/Contents/MacOS/Installer; do
      SPARKLE_ARCHS="$(lipo -archs "${APP_PATH}/Contents/Frameworks/Sparkle.framework/Versions/B/${SPARKLE_BINARY}")"
      [[ "${SPARKLE_ARCHS}" == *arm64* && "${SPARKLE_ARCHS}" == *x86_64* ]] || {
        print -u2 "Sparkle ${SPARKLE_BINARY} must support both architectures."; exit 1
      }
    done
  fi
fi
LOCALIZED_INFO="${APP_PATH}/Contents/Resources/en.lproj/InfoPlist.strings"
plutil -lint "${LOCALIZED_INFO}"
for NAME_KEY in CFBundleName CFBundleDisplayName; do
  if [[ "$(plutil -extract "${NAME_KEY}" raw -o - "${LOCALIZED_INFO}")" != "${BROCCOLI_APP_NAME}" ]]; then
    print -u2 "Expected localized ${NAME_KEY} to identify ${BROCCOLI_APP_NAME}."
    exit 1
  fi
done

if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconName' "${APP_PATH}/Contents/Info.plist")" != "${BROCCOLI_ICON_NAME}" ]]; then
  print -u2 "Expected CFBundleIconName to reference the adaptive ${BROCCOLI_ICON_NAME} icon."
  exit 1
fi
if [[ ! -f "${ASSET_CATALOG_PATH}" ]]; then
  print -u2 "Expected the application bundle to contain an adaptive icon asset catalog."
  exit 1
fi
ASSET_CATALOG_INFO="$(xcrun assetutil --info "${ASSET_CATALOG_PATH}")"
if [[ "${ASSET_CATALOG_INFO}" != *'"Appearance" : "NSAppearanceNameAqua"'* \
      || "${ASSET_CATALOG_INFO}" != *'"Appearance" : "NSAppearanceNameDarkAqua"'* ]]; then
  print -u2 "Expected the Broccoli asset catalog to contain Light and Dark icon renditions."
  exit 1
fi

BUILT_ARCHITECTURES="$(lipo -archs "${EXECUTABLE_PATH}")"
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "${APP_PATH}/Contents/Info.plist")" != "26.0" ]]; then
  print -u2 "The bundle must retain the macOS 26.0 deployment floor."
  exit 1
fi
for ARCHITECTURE in ${=BUILT_ARCHITECTURES}; do
  BUILD_VERSION="$(xcrun vtool -arch "${ARCHITECTURE}" -show-build "${EXECUTABLE_PATH}")"
  if [[ "${BUILD_VERSION}" != *'platform MACOS'* || "${BUILD_VERSION}" != *'minos 26.0'* ]]; then
    print -u2 "Expected ${ARCHITECTURE} to target macOS 26.0."
    exit 1
  fi
done
if [[ "${VERIFY_UNIVERSAL}" == "1" ]]; then
  if [[ "${BUILT_ARCHITECTURES}" != *arm64* || "${BUILT_ARCHITECTURES}" != *x86_64* ]]; then
    print -u2 "Expected arm64 and x86_64, found: ${BUILT_ARCHITECTURES}"
    exit 1
  fi
fi

print "Verification passed (${BUILT_ARCHITECTURES})."
