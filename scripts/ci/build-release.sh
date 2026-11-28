#!/bin/zsh
# Only runs on a disposable GitHub-hosted Mac. Never use the user's login Keychain.
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || {
  print -u2 'Release signing requires a disposable GitHub-hosted runner.'; exit 1
}
cd "${0:A:h:h:h}"
source scripts/select-xcode.sh
umask 077

RELEASE_PRIVATE_DIR="$(mktemp -d "${RUNNER_TEMP}/broccoli-release.XXXXXX")"
RELEASE_KEYCHAIN="${RELEASE_PRIVATE_DIR}/signing.keychain-db"
cleanup() {
  security delete-keychain "${RELEASE_KEYCHAIN}" >/dev/null 2>&1 || true
  rm -rf -- "${RELEASE_PRIVATE_DIR}"
}
trap cleanup EXIT
for required in APPLE_CERTIFICATE_BASE64 APPLE_CERTIFICATE_PASSWORD APPLE_PROFILE_BASE64 \
  APPLE_API_KEY_BASE64 APPLE_API_KEY_ID APPLE_API_ISSUER_ID CODE_SIGN_IDENTITY SPARKLE_PRIVATE_KEY; do
  [[ -n "${(P)required:-}" ]] || { print -u2 "Missing release secret: ${required}"; exit 1; }
done

# Decode directly to private files. Never print encoded or decoded secrets.
print -rn -- "${APPLE_CERTIFICATE_BASE64}" | base64 --decode > "${RELEASE_PRIVATE_DIR}/certificate.p12"
print -rn -- "${APPLE_PROFILE_BASE64}" | base64 --decode > "${RELEASE_PRIVATE_DIR}/app.provisionprofile"
print -rn -- "${APPLE_API_KEY_BASE64}" | base64 --decode > "${RELEASE_PRIVATE_DIR}/AuthKey.p8"
RELEASE_KEYCHAIN_PASSWORD="$(openssl rand -hex 32)"
security create-keychain -p "${RELEASE_KEYCHAIN_PASSWORD}" "${RELEASE_KEYCHAIN}"
security set-keychain-settings -lut 21600 "${RELEASE_KEYCHAIN}"
security unlock-keychain -p "${RELEASE_KEYCHAIN_PASSWORD}" "${RELEASE_KEYCHAIN}"
security import "${RELEASE_PRIVATE_DIR}/certificate.p12" -k "${RELEASE_KEYCHAIN}" \
  -P "${APPLE_CERTIFICATE_PASSWORD}" -T /usr/bin/codesign -T /usr/bin/security
security list-keychains -d user -s "${RELEASE_KEYCHAIN}" "$HOME/Library/Keychains/login.keychain-db"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
  -k "${RELEASE_KEYCHAIN_PASSWORD}" "${RELEASE_KEYCHAIN}" >/dev/null

export BROCCOLI_CHANNEL="$(python3 -c 'import json; print(json.load(open("release/metadata.json"))["channel"])')"
export BROCCOLI_VERSION="$(python3 -c 'import json; print(json.load(open("release/metadata.json"))["version"])')"
export BROCCOLI_DISPLAY_VERSION="$(python3 -c 'import json; print(json.load(open("release/metadata.json"))["display_version"])')"
export BROCCOLI_BUILD_NUMBER="$(python3 -c 'import json; print(json.load(open("release/metadata.json"))["build"])')"
export BROCCOLI_PROVISIONING_PROFILE="${RELEASE_PRIVATE_DIR}/app.provisionprofile"
export VERIFY_UNIVERSAL=1
# The runner owns its desktop; run the full suite there, not on the development Mac.
export BROCCOLI_BACKGROUND_INSTALL=0
zsh scripts/verify.sh
source scripts/release-channel.sh
RELEASE_APP="${PWD}/build/${BROCCOLI_APP_NAME}.app"
RELEASE_TAG="$(python3 -c 'import json; print(json.load(open("release/metadata.json"))["tag"])')"
RELEASE_ZIP="${PWD}/release/${RELEASE_TAG}.zip"
ditto -c -k --keepParent "${RELEASE_APP}" "${RELEASE_PRIVATE_DIR}/submission.zip"

# Persist the submission ID before waiting, so a timeout can be investigated/resumed.
xcrun notarytool submit "${RELEASE_PRIVATE_DIR}/submission.zip" \
  --key "${RELEASE_PRIVATE_DIR}/AuthKey.p8" --key-id "${APPLE_API_KEY_ID}" \
  --issuer "${APPLE_API_ISSUER_ID}" --output-format json > release/notary-submission.json
SUBMISSION_ID="$(python3 -c 'import json; print(json.load(open("release/notary-submission.json"))["id"])')"
set +e
xcrun notarytool wait "${SUBMISSION_ID}" --timeout 2h \
  --key "${RELEASE_PRIVATE_DIR}/AuthKey.p8" --key-id "${APPLE_API_KEY_ID}" \
  --issuer "${APPLE_API_ISSUER_ID}" --output-format json > release/notary-result.json
NOTARY_RESULT=$?
xcrun notarytool log "${SUBMISSION_ID}" \
  --key "${RELEASE_PRIVATE_DIR}/AuthKey.p8" --key-id "${APPLE_API_KEY_ID}" \
  --issuer "${APPLE_API_ISSUER_ID}" release/notary-log.json
set -e
(( NOTARY_RESULT == 0 )) || { print -u2 'Notarization incomplete; see submission ID and logs.'; exit 1; }
python3 -c 'import json; assert json.load(open("release/notary-result.json"))["status"] == "Accepted"'
xcrun stapler staple "${RELEASE_APP}"
xcrun stapler validate "${RELEASE_APP}"
codesign --verify --deep --strict "${RELEASE_APP}"
zsh scripts/verify-signing.sh "${RELEASE_APP}"
spctl --assess --type execute --verbose=2 "${RELEASE_APP}"
ditto -c -k --keepParent "${RELEASE_APP}" "${RELEASE_ZIP}"
# Assess the actual packaged payload after extraction as well.
ditto -x -k "${RELEASE_ZIP}" "${RELEASE_PRIVATE_DIR}/extracted"
xcrun stapler validate "${RELEASE_PRIVATE_DIR}/extracted/${BROCCOLI_APP_NAME}.app"
spctl --assess --type execute "${RELEASE_PRIVATE_DIR}/extracted/${BROCCOLI_APP_NAME}.app"
(cd release && shasum -a 256 "${RELEASE_TAG}.zip" > SHA256SUMS)
SPARKLE_TOOLS_VERSION=2.10.1
curl -fsSL "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_TOOLS_VERSION}/Sparkle-${SPARKLE_TOOLS_VERSION}.tar.xz" \
  -o "${RELEASE_PRIVATE_DIR}/Sparkle.tar.xz"
print '1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27  '"${RELEASE_PRIVATE_DIR}/Sparkle.tar.xz" | shasum -a 256 -c -
mkdir "${RELEASE_PRIVATE_DIR}/sparkle"
tar -xf "${RELEASE_PRIVATE_DIR}/Sparkle.tar.xz" -C "${RELEASE_PRIVATE_DIR}/sparkle"
print -rn -- "${SPARKLE_PRIVATE_KEY}" > "${RELEASE_PRIVATE_DIR}/update-key"
UPDATE_SIGNATURE="$("${RELEASE_PRIVATE_DIR}/sparkle/bin/sign_update" \
  --ed-key-file "${RELEASE_PRIVATE_DIR}/update-key" -p "${RELEASE_ZIP}")"
"${RELEASE_PRIVATE_DIR}/sparkle/bin/sign_update" --verify \
  --ed-key-file "${RELEASE_PRIVATE_DIR}/update-key" "${RELEASE_ZIP}" "${UPDATE_SIGNATURE}"
python3 scripts/ci/make-appcast.py release/metadata.json "${RELEASE_ZIP}" \
  "${UPDATE_SIGNATURE}" release/candidate-appcast.xml
