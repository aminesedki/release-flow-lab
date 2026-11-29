#!/bin/bash
# Manual webhook build, after a successful deploy + smoke test.
# release mode (pd): fast-forward main to the deployed tag.
set -euo pipefail
source "$(dirname "$0")/cb-lib.sh"

[[ $_MODE == release ]] || { echo "finalize: nothing to do ($_MODE)"; exit 0; }

sha=$(git rev-parse HEAD)
git fetch --quiet origin main
git merge-base --is-ancestor origin/main "$sha" ||
  fail "main moved and cannot fast-forward to $GIT_REF; deploy is done, fix main manually"
git push --quiet origin "$sha:refs/heads/main"
echo "main fast-forwarded to $GIT_REF ($sha)"
