#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
APP_PATH="${1:?Usage: verify-signing.sh /path/to/Broccoli.app}"
PROFILE_PATH="${APP_PATH}/Contents/embedded.provisionprofile"
SIGNING_INFO="$(codesign -dv "${APP_PATH}" 2>&1)"
SIGNING_TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/broccoli-signing-verify.XXXXXX")"
trap 'rm -rf -- "${SIGNING_TEMP_DIR}"' EXIT
codesign -d --entitlements - --xml "${APP_PATH}" > "${SIGNING_TEMP_DIR}/entitlements.plist"

if [[ "${SIGNING_INFO}" == *'Signature=adhoc'* ]]; then
  if [[ -f "${PROFILE_PATH}" ]]; then
    print -u2 "An ad hoc build must not embed a provisioning profile."
    exit 1
  fi
  DEVELOPMENT_OPTIONS=()
  LINKED_LIBRARIES="$(otool -L "${APP_PATH}/Contents/MacOS/Broccoli")"
  if [[ "${LINKED_LIBRARIES}" == *'@rpath/Sparkle.framework/'* ]]; then
    if [[ ! -f "${APP_PATH}/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle" ]]; then
      print -u2 "The ad hoc build links Sparkle but does not bundle it."
      exit 1
    fi
    DEVELOPMENT_OPTIONS+=(--uses-sparkle)
  fi
  python3 "${SCRIPT_DIR}/signing-profile.py" verify-development \
    --entitlements "${SIGNING_TEMP_DIR}/entitlements.plist" "${DEVELOPMENT_OPTIONS[@]}"
  exit 0
fi
if [[ ! -f "${PROFILE_PATH}" ]]; then
  print -u2 "A signed build requires an embedded provisioning profile for Clipboard History."
  exit 1
fi

security cms -D -i "${PROFILE_PATH}" -o "${SIGNING_TEMP_DIR}/profile.plist"
codesign -d --extract-certificates="${SIGNING_TEMP_DIR}/certificate" "${APP_PATH}"
BUNDLE_IDENTIFIER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${APP_PATH}/Contents/Info.plist")"
SIGNING_TEAM="$(print -r -- "${SIGNING_INFO}" | sed -n 's/^TeamIdentifier=//p')"
python3 "${SCRIPT_DIR}/signing-profile.py" verify \
  --profile "${SIGNING_TEMP_DIR}/profile.plist" \
  --bundle-id "${BUNDLE_IDENTIFIER}" \
  --entitlements "${SIGNING_TEMP_DIR}/entitlements.plist" \
  --certificate "${SIGNING_TEMP_DIR}/certificate0" \
  --team-id "${SIGNING_TEAM}"
