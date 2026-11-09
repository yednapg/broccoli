#!/bin/zsh
# Run interactively after authorizing credential storage in the named GitHub repo.
set -euo pipefail
if (( $# != 5 )); then
  print -u2 'Usage: zsh scripts/ci/configure-secrets.sh OWNER/REPO identity.p12 AuthKey.p8 KEY_ID ISSUER_ID'
  exit 2
fi
RELEASE_REPOSITORY="$1"
RELEASE_CERTIFICATE="$2"
RELEASE_API_KEY="$3"
RELEASE_API_KEY_ID="$4"
RELEASE_API_ISSUER_ID="$5"
[[ -r "${RELEASE_CERTIFICATE}" && -r "${RELEASE_API_KEY}" ]] || {
  print -u2 'Certificate or API key file is missing.'; exit 1
}
RELEASE_PROFILE_DIR="$HOME/Downloads"
for label in Broccoli Broccoli_Beta Broccoli_Dev; do
  [[ -r "${RELEASE_PROFILE_DIR}/${label}_Developer_ID.provisionprofile" ]] || {
    print -u2 "Missing ${label} Developer ID profile in Downloads."; exit 1
  }
done
gh repo view "${RELEASE_REPOSITORY}" --json nameWithOwner --jq .nameWithOwner
read -r 'RELEASE_SIGNING_IDENTITY?Full Developer ID Application certificate name: '
[[ "${RELEASE_SIGNING_IDENTITY}" == 'Developer ID Application: '* ]] || exit 1
read -rs 'RELEASE_CERTIFICATE_PASSWORD?Password used to export the .p12 (hidden): '
print

# Secrets are sent on stdin, not command arguments or files in the working tree.
set_secret() { gh secret set "$1" --repo "${RELEASE_REPOSITORY}"; }
base64 < "${RELEASE_CERTIFICATE}" | set_secret APPLE_CERTIFICATE_BASE64
print -rn -- "${RELEASE_CERTIFICATE_PASSWORD}" | set_secret APPLE_CERTIFICATE_PASSWORD
unset RELEASE_CERTIFICATE_PASSWORD
print -rn -- "${RELEASE_SIGNING_IDENTITY}" | set_secret APPLE_SIGNING_IDENTITY
base64 < "${RELEASE_PROFILE_DIR}/Broccoli_Developer_ID.provisionprofile" | set_secret APPLE_PROFILE_PUBLIC_BASE64
base64 < "${RELEASE_PROFILE_DIR}/Broccoli_Beta_Developer_ID.provisionprofile" | set_secret APPLE_PROFILE_BETA_BASE64
base64 < "${RELEASE_PROFILE_DIR}/Broccoli_Dev_Developer_ID.provisionprofile" | set_secret APPLE_PROFILE_DEV_BASE64
base64 < "${RELEASE_API_KEY}" | set_secret APPLE_API_KEY_BASE64
print -rn -- "${RELEASE_API_KEY_ID}" | set_secret APPLE_API_KEY_ID
print -rn -- "${RELEASE_API_ISSUER_ID}" | set_secret APPLE_API_ISSUER_ID
print 'Release secrets configured. No workflow was committed, pushed or started.'
