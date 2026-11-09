#!/bin/zsh
# Build a named source branch without a checkout, merge, or worktree mutation.
set -euo pipefail
SCRIPT_DIR="${0:A:h}"
SOURCE_REF="${1:?Usage: install-branch.sh main|beta|dev|ai}"
case "${SOURCE_REF}" in
  main) CHANNEL=public ;;
  beta) CHANNEL=beta ;;
  dev) CHANNEL=dev ;;
  ai) CHANNEL=ai ;;
  *) print -u2 "Use main, beta, dev, or ai; use install-local.sh for the current working directory."; exit 2 ;;
esac
SNAPSHOT_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/broccoli-${CHANNEL}-source.XXXXXX")"
SNAPSHOT="${SNAPSHOT_PARENT}/source"
python3 -B "${SCRIPT_DIR}/prepare-channel-source.py" "${SOURCE_REF}" "${SNAPSHOT}"
print "Source and build evidence retained at ${SNAPSHOT}"
BROCCOLI_CHANNEL="${CHANNEL}" zsh "${SNAPSHOT}/scripts/install-local.sh"
