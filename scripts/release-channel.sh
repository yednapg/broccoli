#!/bin/zsh
# Sourced by build, verify, and install. Validate before compiling or replacing a bundle.
BROCCOLI_CHANNEL="${BROCCOLI_CHANNEL:-beta}"
case "${BROCCOLI_CHANNEL}" in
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
    print -u2 "BROCCOLI_CHANNEL must be beta or public."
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
  plutil -convert binary1 "${localized_info}"
  plutil -replace CFBundleName -string "${BROCCOLI_APP_NAME}" "${localized_info}"
  plutil -replace CFBundleDisplayName -string "${BROCCOLI_APP_NAME}" "${localized_info}"
}
