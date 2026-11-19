#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
source "${SCRIPT_DIR}/release-channel.sh"
SOURCE_APP="${PROJECT_DIR}/build/${BROCCOLI_APP_NAME}.app"
APPLICATIONS_DIR="/Applications"
INSTALLED_APP="${APPLICATIONS_DIR}/${BROCCOLI_APP_NAME}.app"
SOURCE_EXECUTABLE="${SOURCE_APP}/Contents/MacOS/Broccoli"
INSTALLED_EXECUTABLE="${INSTALLED_APP}/Contents/MacOS/Broccoli"
STAGING_APP="${APPLICATIONS_DIR}/.${BROCCOLI_APP_NAME}.app.installing-$$"
BACKUP_APP="${APPLICATIONS_DIR}/.${BROCCOLI_APP_NAME}.app.previous-$$"
process_pattern_for() {
  python3 -c 'import re, sys; print("^" + re.escape(sys.argv[1]) + r"([[:space:]].*)?$")' "$1"
}
INSTALLED_PROCESS_PATTERN="$(process_pattern_for "${INSTALLED_EXECUTABLE}")"
SOURCE_PROCESS_PATTERN="$(process_pattern_for "${SOURCE_EXECUTABLE}")"
BACKGROUND_INSTALL="${BROCCOLI_BACKGROUND_INSTALL:-0}"
if [[ "${BACKGROUND_INSTALL}" != "0" && "${BACKGROUND_INSTALL}" != "1" ]]; then
  print -u2 "BROCCOLI_BACKGROUND_INSTALL must be 0 or 1."
  exit 2
fi

cleanup() {
  [[ ! -e "${STAGING_APP}" ]] || rm -rf -- "${STAGING_APP}"
  if [[ -e "${BACKUP_APP}" && ! -e "${INSTALLED_APP}" ]]; then
    mv "${BACKUP_APP}" "${INSTALLED_APP}"
  fi
}
trap cleanup EXIT

stop_running_copy() {
  local label="$1"
  local executable="$2"
  local process_pattern="$(process_pattern_for "${executable}")"

  pgrep -f "${process_pattern}" >/dev/null 2>&1 || return 0
  print "==> Quitting ${label} ${BROCCOLI_APP_NAME}"
  pkill -TERM -f "${process_pattern}"
  for _ in {1..50}; do
    pgrep -f "${process_pattern}" >/dev/null 2>&1 || return 0
    sleep 0.1
  done
  print -u2 "The ${label} ${BROCCOLI_APP_NAME} instance did not quit. The verified build was not installed."
  return 1
}

print "==> Verifying ${BROCCOLI_APP_NAME}"
BROCCOLI_BACKGROUND_INSTALL="${BACKGROUND_INSTALL}" VERIFY_UNIVERSAL="${VERIFY_UNIVERSAL:-0}" zsh "${SCRIPT_DIR}/verify.sh"

[[ -d "${SOURCE_APP}" ]] || {
  print -u2 "Verified build is missing: ${SOURCE_APP}"
  exit 1
}
codesign --verify --deep --strict "${SOURCE_APP}"

print "==> Preparing ${INSTALLED_APP}"
ditto "${SOURCE_APP}" "${STAGING_APP}"
codesign --verify --deep --strict "${STAGING_APP}"

stop_running_copy "installed" "${INSTALLED_EXECUTABLE}"
stop_running_copy "build-directory" "${SOURCE_EXECUTABLE}"

[[ ! -e "${BACKUP_APP}" ]] || {
  print -u2 "Refusing to overwrite unexpected backup path: ${BACKUP_APP}"
  exit 1
}
if [[ -e "${INSTALLED_APP}" ]]; then
  mv "${INSTALLED_APP}" "${BACKUP_APP}"
fi
mv "${STAGING_APP}" "${INSTALLED_APP}"
codesign --verify --deep --strict "${INSTALLED_APP}"

print "==> Relaunching ${BROCCOLI_APP_NAME}"
if [[ "${BACKGROUND_INSTALL}" == "1" ]]; then
  open -g "${INSTALLED_APP}" --args --background
else
  open "${INSTALLED_APP}"
fi
# Launch Services may report success before dyld or application initialization fails.
# Require the same installed process to stay alive through repeated checks.
INSTALLED_PID=""
STEADY_CHECKS=0
for _ in {1..100}; do
  if FOUND_PID="$(pgrep -f "${INSTALLED_PROCESS_PATTERN}")"; then
    if [[ "${FOUND_PID}" == *$'\n'* ]]; then
      print -u2 "More than one ${BROCCOLI_APP_NAME} instance is running from ${INSTALLED_APP}."
      exit 1
    fi
    if [[ "${FOUND_PID}" == "${INSTALLED_PID}" ]]; then
      (( ++STEADY_CHECKS ))
    else
      INSTALLED_PID="${FOUND_PID}"
      STEADY_CHECKS=1
    fi
    (( STEADY_CHECKS >= 30 )) && break
  elif [[ "$?" == 1 ]]; then
    INSTALLED_PID=""
    STEADY_CHECKS=0
  else
    print -u2 "Could not verify the running ${BROCCOLI_APP_NAME} process."
    exit 1
  fi
  sleep 0.1
done
(( STEADY_CHECKS >= 30 )) || {
  print -u2 "${BROCCOLI_APP_NAME} did not stay running after relaunch from ${INSTALLED_APP}."
  exit 1
}
pgrep -f "${SOURCE_PROCESS_PATTERN}" >/dev/null 2>&1 && {
  print -u2 "A second ${BROCCOLI_APP_NAME} instance is still running from ${SOURCE_APP}."
  exit 1
}

if [[ "$(shasum -a 256 "${SOURCE_EXECUTABLE}" | cut -d ' ' -f 1)" != "$(shasum -a 256 "${INSTALLED_EXECUTABLE}" | cut -d ' ' -f 1)" ]]; then
  print -u2 "Installed and verified build executable hashes differ."
  exit 1
fi
[[ ! -e "${BACKUP_APP}" ]] || rm -rf -- "${BACKUP_APP}"

if [[ -f "${PROJECT_DIR}/.broccoli-source.json" ]]; then
  print "Installed ${INSTALLED_APP} from an isolated branch snapshot with local channel support."
  cat "${PROJECT_DIR}/.broccoli-source.json"
elif [[ -n "$(git -C "${PROJECT_DIR}" status --short)" ]]; then
  REVISION="$(git -C "${PROJECT_DIR}" rev-parse --short=12 HEAD)"
  print "Installed ${INSTALLED_APP} from ${REVISION} with uncommitted changes. This exact build is not on GitHub."
else
  REVISION="$(git -C "${PROJECT_DIR}" rev-parse --short=12 HEAD)"
  print "Installed ${INSTALLED_APP} from clean revision ${REVISION}."
fi
