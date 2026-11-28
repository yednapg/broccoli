#!/bin/zsh
# Sourced by build, verify, and install. Validate before compiling or replacing a bundle.
if [[ -z "${BROCCOLI_CHANNEL+x}" ]]; then
  # Resolve only while packaging. Installed apps never inspect Git branches.
  BROCCOLI_SOURCE_BRANCH="$(git -C "${${(%):-%x}:A:h:h}" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  case "${BROCCOLI_SOURCE_BRANCH}" in
    main) BROCCOLI_CHANNEL=public ;;
    ai) BROCCOLI_CHANNEL=ai ;;
    *) BROCCOLI_CHANNEL=develop ;;
  esac
fi
case "${BROCCOLI_CHANNEL}" in
  public)
    BROCCOLI_APP_NAME="Broccoli"
    BROCCOLI_BUNDLE_IDENTIFIER="dev.gauravpandey.broccoli"
    BROCCOLI_ICON_NAME="Broccoli"
    BROCCOLI_FEED_URL="https://github.com/yednapg/broccoli/releases/latest/download/appcast.xml"
    ;;
  develop)
    # Develop keeps the former Dev bundle ID so its data and permissions carry over.
    BROCCOLI_APP_NAME="Broccoli Develop"
    BROCCOLI_BUNDLE_IDENTIFIER="dev.gauravpandey.broccoli.dev"
    BROCCOLI_ICON_NAME="BroccoliDevelop"
    BROCCOLI_FEED_URL="https://github.com/yednapg/broccoli/releases/download/updates-develop/appcast.xml"
    ;;
  ai)
    BROCCOLI_APP_NAME="Broccoli AI"
    BROCCOLI_BUNDLE_IDENTIFIER="dev.gauravpandey.broccoli.ai"
    BROCCOLI_ICON_NAME="BroccoliAI"
    BROCCOLI_FEED_URL=""
    ;;
  *)
    print -u2 "BROCCOLI_CHANNEL must be public, develop, or ai."
    return 2
    ;;
esac
export BROCCOLI_CHANNEL

broccoli_configure_channel_metadata() {
  local contents_dir="$1"
  local info_path="${contents_dir}/Info.plist"
  local localized_info="${contents_dir}/Resources/en.lproj/InfoPlist.strings"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${BROCCOLI_BUNDLE_IDENTIFIER}" "${info_path}"
  /usr/libexec/PlistBuddy -c "Set :CFBundleName ${BROCCOLI_APP_NAME}" "${info_path}"
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName ${BROCCOLI_APP_NAME}" "${info_path}"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile ${BROCCOLI_ICON_NAME}" "${info_path}"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIconName ${BROCCOLI_ICON_NAME}" "${info_path}"
  /usr/libexec/PlistBuddy -c "Set :BroccoliReleaseChannel ${BROCCOLI_CHANNEL}" "${info_path}"
  local resolved_version="${BROCCOLI_VERSION:-}"
  local resolved_display="${BROCCOLI_DISPLAY_VERSION:-}"
  if [[ -z "${resolved_version}" ]]; then
    local version_root="${${(%):-%x}:A:h:h}"
    local resolved
    resolved="$(python3 -B "${version_root}/scripts/versioning.py" --root "${version_root}" --channel "${BROCCOLI_CHANNEL}" --json)" || return 1
    resolved_version="$(print -r -- "${resolved}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
    resolved_display="$(print -r -- "${resolved}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["display_version"])')"
  fi
  python3 - "${info_path}" "${BROCCOLI_CHANNEL}" "${resolved_version}" "${resolved_display}" <<'PYTHON'
from pathlib import Path
import plistlib, re, sys
path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
channel, version, display = sys.argv[2], sys.argv[3], sys.argv[4]
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
    raise ValueError("Use a numeric base version, such as 0.1.0; the channel adds its display suffix.")
if channel == "develop":
    # Keep Develop visibly a prerelease: 0.1.0-develop.3.
    if not re.fullmatch(re.escape(version) + r"-develop\.[1-9][0-9]*", display):
        raise ValueError("Develop builds need BROCCOLI_DISPLAY_VERSION such as " + version + "-develop.1")
elif display not in ("", version):
    raise ValueError("Stable and AI builds display their numeric version only.")
info["CFBundleShortVersionString"] = version
info["BroccoliDisplayVersion"] = display or version
path.write_bytes(plistlib.dumps(info))
PYTHON
  plutil -convert binary1 "${localized_info}"
  plutil -replace CFBundleName -string "${BROCCOLI_APP_NAME}" "${localized_info}"
  plutil -replace CFBundleDisplayName -string "${BROCCOLI_APP_NAME}" "${localized_info}"
}
