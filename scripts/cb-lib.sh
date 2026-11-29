#!/bin/bash
# Shared helpers for the manual webhook builds (sourced).

fail() { echo "error: $*" >&2; exit 1; }

gh_api() { # gh_api <path> [curl args...]
  local path=$1; shift
  curl -fsS -H "Authorization: Bearer $GITHUB_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${_GITHUB_OWNER}/${_GITHUB_REPO}${path}" "$@"
}

# 0 when the commit has a successful deploy/qa status (posted by cb-status.sh
# at the end of a QA deploy): the commit was deployed to QA and smoke-tested.
qa_passed() {
  gh_api "/commits/$1/status" | python3 -c '
import json, sys
statuses = json.load(sys.stdin)["statuses"]
sys.exit(0 if any(s["context"] == "deploy/qa" and s["state"] == "success" for s in statuses) else 1)'
}
