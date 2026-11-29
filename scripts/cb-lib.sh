#!/bin/bash
# Shared helpers for the manual webhook builds (sourced).

fail() { echo "error: $*" >&2; exit 1; }

gh_api() { # gh_api <path> [curl args...]
  local path=$1; shift
  curl -fsS -H "Authorization: Bearer $GITHUB_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${_GITHUB_OWNER}/${_GITHUB_REPO}${path}" "$@"
}

# 0 when the commit's latest deploy/qa status is success (posted by
# cb-status.sh at the end of a QA deploy): the commit was deployed to QA and
# smoke-tested. The build image has no python/jq: the API returns pretty JSON,
# newest status first, with "state" before "context" in each status object.
qa_passed() {
  local state
  state=$(gh_api "/commits/$1/statuses?per_page=100" | awk '
    /^    "state": / { gsub(/[",]/, "", $2); s = $2 }
    /^    "context": "deploy\/qa"/ { print s; exit }')
  [[ $state == success ]]
}

# latest stable tag (X.Y.Z, legacy vX.Y.Z accepted), empty if none
last_stable_tag() {
  local v
  v=$(git tag --list | sed 's/^v//' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)
  [[ -n $v ]] || return 0
  if git rev-parse -q --verify "refs/tags/$v" >/dev/null; then echo "$v"; else echo "v$v"; fi
}

# image_digest <image-path> <tag>: digest of a tag, from the tag list (images
# describe also reads vulnerability occurrences, which needs more permissions)
image_digest() {
  gcloud artifacts docker tags list "$1" --filter="tag~/tags/$2\$" --format='value(version)' 2>/dev/null |
    grep -m1 '^sha256:'
}
