#!/bin/zsh
# Provisioned builds require CODE_SIGN_IDENTITY and BROCCOLI_PROVISIONING_PROFILE.
# Ad hoc local builds intentionally keep Clipboard History in memory until exit.
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
source "${SCRIPT_DIR}/release-channel.sh"
source "${SCRIPT_DIR}/select-xcode.sh"

CONFIGURATION="${CONFIGURATION:-release}"
UNIVERSAL="${UNIVERSAL:-1}"
APP_DIR="${PROJECT_DIR}/build/${BROCCOLI_APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
FRAMEWORKS_DIR="${CONTENTS_DIR}/Frameworks"
IDENTITY="${CODE_SIGN_IDENTITY:--}"
ENTITLEMENTS="${PROJECT_DIR}/Support/BroccoliDevelopment.entitlements"
SIGNING_TEMP_DIR=""
trap '[[ -z "${SIGNING_TEMP_DIR}" ]] || rm -rf -- "${SIGNING_TEMP_DIR}"' EXIT

# Provisioned builds use a private data protection Keychain group. Resolve the
# actual App ID prefix from the profile; legacy prefixes can differ from Team ID.
# Validate before compiling so missing credentials never produce a misleading app.
if [[ "${IDENTITY}" != "-" ]]; then
  if [[ -z "${BROCCOLI_PROVISIONING_PROFILE:-}" || ! -r "${BROCCOLI_PROVISIONING_PROFILE}" ]]; then
    print -u2 "Set BROCCOLI_PROVISIONING_PROFILE to a macOS profile that authorizes this signing identity and Clipboard History's private Keychain group."
    exit 1
  fi
  SIGNING_TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/broccoli-signing.XXXXXX")"
  security cms -D -i "${BROCCOLI_PROVISIONING_PROFILE}" -o "${SIGNING_TEMP_DIR}/profile.plist"
  ENTITLEMENTS="${SIGNING_TEMP_DIR}/entitlements.plist"
  python3 "${SCRIPT_DIR}/signing-profile.py" prepare \
    --profile "${SIGNING_TEMP_DIR}/profile.plist" \
    --bundle-id "${BROCCOLI_BUNDLE_IDENTIFIER}" \
    --base-entitlements "${PROJECT_DIR}/Support/Broccoli.entitlements" \
    --output "${ENTITLEMENTS}"
elif [[ -n "${BROCCOLI_PROVISIONING_PROFILE:-}" ]]; then
  print -u2 "BROCCOLI_PROVISIONING_PROFILE requires a provisioned CODE_SIGN_IDENTITY; ad hoc builds use session-only Clipboard History."
  exit 1
fi

cd "${PROJECT_DIR}"
ARCH_ARGUMENTS=()
if [[ "${UNIVERSAL}" == "1" ]]; then
  ARCH_ARGUMENTS=(--arch arm64 --arch x86_64)
fi
swift build -c "${CONFIGURATION}" --product Broccoli "${ARCH_ARGUMENTS[@]}"
BIN_DIR="$(swift build -c "${CONFIGURATION}" "${ARCH_ARGUMENTS[@]}" --show-bin-path)"

if [[ "${APP_DIR}" == "${PROJECT_DIR}/build/${BROCCOLI_APP_NAME}.app" ]]; then
  rm -rf -- "${APP_DIR}"
fi
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${BIN_DIR}/Broccoli" "${MACOS_DIR}/Broccoli"
SPARKLE_SOURCE="${PROJECT_DIR}/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
HAS_SPARKLE=0
if otool -L "${MACOS_DIR}/Broccoli" | grep -q '@rpath/Sparkle.framework/'; then
  HAS_SPARKLE=1
  [[ -d "${SPARKLE_SOURCE}" ]] || { print -u2 'The pinned Sparkle framework is missing.'; exit 1; }
  mkdir -p "${FRAMEWORKS_DIR}"
  ditto "${SPARKLE_SOURCE}" "${FRAMEWORKS_DIR}/Sparkle.framework"
  mkdir -p "${RESOURCES_DIR}/ThirdParty"
  cp "${PROJECT_DIR}/Support/ThirdParty/Sparkle-LICENSE.txt" "${RESOURCES_DIR}/ThirdParty/Sparkle-LICENSE.txt"
fi
# Broccoli is GPL-3.0; ship the license with every binary.
if [[ -f "${PROJECT_DIR}/LICENSE" ]]; then
  cp "${PROJECT_DIR}/LICENSE" "${RESOURCES_DIR}/LICENSE"
fi
cp "${PROJECT_DIR}/Support/Info.plist" "${CONTENTS_DIR}/Info.plist"
mkdir -p "${RESOURCES_DIR}/en.lproj"
cp "${PROJECT_DIR}/Support/en.lproj/InfoPlist.strings" "${RESOURCES_DIR}/en.lproj/InfoPlist.strings"
broccoli_configure_channel_metadata "${CONTENTS_DIR}"
if [[ "${HAS_SPARKLE}" == 1 && "${BROCCOLI_CHANNEL}" != ai ]]; then
  SPARKLE_PUBLIC_KEY="$(tr -d '\n\r' < "${PROJECT_DIR}/Support/SparklePublicKey.txt")"
  python3 - "${SPARKLE_PUBLIC_KEY}" <<'PY'
import base64,sys
assert len(base64.b64decode(sys.argv[1], validate=True)) == 32, 'Invalid Sparkle public key'
PY
  /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string ${SPARKLE_PUBLIC_KEY}" "${CONTENTS_DIR}/Info.plist"
  /usr/libexec/PlistBuddy -c "Add :SUFeedURL string ${BROCCOLI_FEED_URL}" "${CONTENTS_DIR}/Info.plist"
  /usr/libexec/PlistBuddy -c 'Add :SUEnableAutomaticChecks bool true' "${CONTENTS_DIR}/Info.plist"
  /usr/libexec/PlistBuddy -c 'Add :SUAutomaticallyUpdate bool false' "${CONTENTS_DIR}/Info.plist"
  /usr/libexec/PlistBuddy -c 'Add :SUAllowsAutomaticUpdates bool false' "${CONTENTS_DIR}/Info.plist"
  /usr/libexec/PlistBuddy -c 'Add :SUEnableSystemProfiling bool false' "${CONTENTS_DIR}/Info.plist"
fi
if [[ -f "${PROJECT_DIR}/.broccoli-source.json" ]]; then
  cp "${PROJECT_DIR}/.broccoli-source.json" "${RESOURCES_DIR}/BroccoliSource.json"
fi
# Older AI snapshots include authored preview backgrounds.
if [[ -d "${PROJECT_DIR}/Support/LauncherDesign" ]]; then
  cp "${PROJECT_DIR}/Support/LauncherDesign/"*.jpg "${RESOURCES_DIR}/"
fi
ICON_COMPOSER_DOCUMENT="${PROJECT_DIR}/Support/${BROCCOLI_ICON_NAME}.icon"
if [[ -d "${ICON_COMPOSER_DOCUMENT}" ]] && ACTOOL="$(xcrun --find actool 2>/dev/null)"; then
  ICON_PARTIAL_INFO="${CONTENTS_DIR}/BroccoliIconInfo.plist"
  "${ACTOOL}" "${ICON_COMPOSER_DOCUMENT}" \
    --compile "${RESOURCES_DIR}" \
    --platform macosx \
    --minimum-deployment-target 26.0 \
    --target-device mac \
    --app-icon "${BROCCOLI_ICON_NAME}" \
    --output-partial-info-plist "${ICON_PARTIAL_INFO}" \
    --warnings \
    --notices
  if [[ ! -f "${RESOURCES_DIR}/Assets.car" || ! -f "${RESOURCES_DIR}/${BROCCOLI_ICON_NAME}.icns" ]]; then
    print -u2 "Icon Composer did not produce the required adaptive icon resources."
    exit 1
  fi
  rm -f -- "${ICON_PARTIAL_INFO}"
else
  print -u2 "Building ${BROCCOLI_APP_NAME} requires actool and its adaptive Icon Composer document."
  exit 1
fi
cp "${ICON_COMPOSER_DOCUMENT}/Assets/Broccoli-Light.png" \
  "${RESOURCES_DIR}/Broccoli-AppIcon-Light-1024.png"
cp "${ICON_COMPOSER_DOCUMENT}/Assets/Broccoli-Dark.png" \
  "${RESOURCES_DIR}/Broccoli-AppIcon-Dark-1024.png"

if [[ -n "${BROCCOLI_BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BROCCOLI_BUILD_NUMBER}" "${CONTENTS_DIR}/Info.plist"
fi
SIGNING_OPTIONS=(--force --options runtime)
APP_SIGNING_OPTIONS=(--force --options runtime)
if [[ "${IDENTITY}" == "-" ]]; then
  SIGNING_OPTIONS+=(--timestamp=none)
  APP_SIGNING_OPTIONS+=(--timestamp=none)
else
  cp "${BROCCOLI_PROVISIONING_PROFILE}" "${CONTENTS_DIR}/embedded.provisionprofile"
  # Developer ID distributions need Apple's trusted timestamp for notarization and
  # long-term Gatekeeper validation after the signing certificate expires.
  SIGNING_OPTIONS+=(--timestamp)
  APP_SIGNING_OPTIONS+=(--timestamp)
fi
if [[ "${IDENTITY}" == "-" ]]; then
  # Ad-hoc signing normally derives the designated requirement from the
  # executable's CDHash, which changes on every local build. TCC then keeps the
  # old permission row enabled while rejecting the rebuilt app. Give local
  # Broccoli builds a stable app-level requirement so the window-management
  # permission survives rebuilds.
  APP_SIGNING_OPTIONS+=(
    --requirements "=designated => identifier \"${BROCCOLI_BUNDLE_IDENTIFIER}\""
  )
fi
if [[ "${HAS_SPARKLE}" == 1 ]]; then
  if [[ "${IDENTITY}" == "-" ]]; then
    # Ad hoc signatures carry no Team ID for hardened runtime library validation.
    SIGNING_TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/broccoli-signing.XXXXXX")"
    cp "${ENTITLEMENTS}" "${SIGNING_TEMP_DIR}/entitlements.plist"
    ENTITLEMENTS="${SIGNING_TEMP_DIR}/entitlements.plist"
    plutil -insert 'com\.apple\.security\.cs\.disable-library-validation' -bool YES "${ENTITLEMENTS}"
  fi
  for SPARKLE_COMPONENT in Versions/B/Autoupdate Versions/B/Updater.app \
    Versions/B/XPCServices/Downloader.xpc Versions/B/XPCServices/Installer.xpc; do
    codesign "${SIGNING_OPTIONS[@]}" --preserve-metadata=entitlements \
      --sign "${IDENTITY}" "${FRAMEWORKS_DIR}/Sparkle.framework/${SPARKLE_COMPONENT}"
  done
  codesign "${SIGNING_OPTIONS[@]}" --sign "${IDENTITY}" "${FRAMEWORKS_DIR}/Sparkle.framework"
fi
codesign "${APP_SIGNING_OPTIONS[@]}" \
  --entitlements "${ENTITLEMENTS}" \
  --sign "${IDENTITY}" "${APP_DIR}"
zsh "${SCRIPT_DIR}/verify-signing.sh" "${APP_DIR}"

echo "Built ${APP_DIR}"
