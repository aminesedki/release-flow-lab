#!/bin/bash
# Post the deploy status (state, duration, console log link) on the deployed
# commit. Runs as the final step of manual webhook builds; the GitHub token is
# provided via Secret Manager (secretEnv). Best effort: never fails the build.
set -uo pipefail

[ -n "${GITHUB_TOKEN:-}" ] || { echo "cb-status: skip (no GITHUB_TOKEN)"; exit 0; }
sha=$(git -C /workspace/repo rev-parse HEAD 2>/dev/null) || { echo "cb-status: skip (no commit)"; exit 0; }
[ -n "$sha" ] || { echo "cb-status: skip"; exit 0; }

start=$(cat /workspace/build_start 2>/dev/null || echo 0)
now=$(date +%s)
d=$(( now - start ))
[ $d -lt 0 ] && d=0
duration="$(( d / 60 ))m$(( d % 60 ))s"

target="https://console.cloud.google.com/cloud-build/builds;region=${_REGION}/${_BUILD_ID}?project=${_BUILD_PROJECT:-$_PROJECT}"

http_code=$(curl -sS -o /tmp/status-resp -w '%{http_code}' -X POST \
  -H "Authorization: Bearer $GITHUB_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/${_GITHUB_OWNER}/${_GITHUB_REPO}/statuses/${sha}" \
  -d "{\"state\":\"success\",\"context\":\"deploy/${_ENV}\",\"description\":\"Cloud Build deploy OK in ${duration}\",\"target_url\":\"${target}\"}") || true
[ "$http_code" = 201 ] && echo "cb-status: posted success (deploy/${_ENV}, ${duration})" \
  || echo "cb-status: post failed ($http_code)"
