#!/bin/zsh
# Sourced by build, verify, and install. Validate before compiling or replacing a bundle.
if [[ -z "${BROCCOLI_CHANNEL+x}" ]]; then
  # Resolve only while packaging. Installed apps never inspect Git branches.
  BROCCOLI_SOURCE_BRANCH="$(git -C "${${(%):-%x}:A:h:h}" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
  case "${BROCCOLI_SOURCE_BRANCH}" in
    main) BROCCOLI_CHANNEL=public ;;
    beta) BROCCOLI_CHANNEL=beta ;;
    ai) BROCCOLI_CHANNEL=ai ;;
    *) BROCCOLI_CHANNEL=dev ;;
  esac
fi
case "${BROCCOLI_CHANNEL}" in
  dev|ai)
    if [[ "${BROCCOLI_CHANNEL}" == dev ]]; then
      BROCCOLI_APP_NAME="Broccoli Dev"
    else
      BROCCOLI_APP_NAME="Broccoli AI"
    fi
    BROCCOLI_BUNDLE_IDENTIFIER="dev.gauravpandey.broccoli.${BROCCOLI_CHANNEL}"
    BROCCOLI_ICON_NAME="BroccoliDev"
    ;;
  beta)
    BROCCOLI_APP_NAME="Broccoli Beta"
    BROCCOLI_BUNDLE_IDENTIFIER="dev.gauravpandey.broccoli.beta"
    BROCCOLI_ICON_NAME="BroccoliBeta"
    ;;
  public)
    BROCCOLI_APP_NAME="Broccoli"
    BROCCOLI_BUNDLE_IDENTIFIER="dev.gauravpandey.broccoli"
    BROCCOLI_ICON_NAME="Broccoli"
    ;;
  *)
    print -u2 "BROCCOLI_CHANNEL must be public, beta, dev, or ai."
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
  if [[ -z "${resolved_version}" ]]; then
    local version_root="${${(%):-%x}:A:h:h}"
    resolved_version="$(python3 -B "${version_root}/scripts/versioning.py" --root "${version_root}" --channel "${BROCCOLI_CHANNEL}" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')" || return 1
  fi
  python3 - "${info_path}" "${BROCCOLI_CHANNEL}" "${resolved_version}" <<'PYTHON'
from pathlib import Path
import plistlib, re, sys
path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
version = sys.argv[3] or info["CFBundleShortVersionString"]
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
    raise ValueError("Use a numeric base version, such as 0.1.0; the channel adds its display suffix.")
info["CFBundleShortVersionString"] = version
info["BroccoliDisplayVersion"] = version + ({"dev": "-dev", "beta": "-beta"}.get(sys.argv[2], ""))
path.write_bytes(plistlib.dumps(info))
PYTHON
  plutil -convert binary1 "${localized_info}"
  plutil -replace CFBundleName -string "${BROCCOLI_APP_NAME}" "${localized_info}"
  plutil -replace CFBundleDisplayName -string "${BROCCOLI_APP_NAME}" "${localized_info}"
}
