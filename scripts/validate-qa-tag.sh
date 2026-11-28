#!/bin/sh
# QA candidate tags must point to commits reachable from rc/dv or main.
# Cloud Build tag events do not identify a source branch, so validate ancestry.
set -eu

[ "${_ENV:-}" = "qa" ] || exit 0
[ -n "${TAG_NAME:-}" ] || exit 0

printf '%s\n' "$TAG_NAME" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$' || {
  echo "QA only accepts candidate tags like 1.4.0-rc.1 (got: $TAG_NAME)"; exit 1;
}

repo_url="https://github.com/${_GITHUB_OWNER}/${_GITHUB_REPO}.git"
repo_dir=/workspace/qa-tag-validation
rm -rf "$repo_dir"
git clone --quiet --no-checkout "$repo_url" "$repo_dir"
git -C "$repo_dir" fetch --quiet origin \
  refs/heads/rc/dv:refs/remotes/origin/rc/dv \
  refs/heads/main:refs/remotes/origin/main \
  "refs/tags/${TAG_NAME}:refs/tags/${TAG_NAME}"

sha=${COMMIT_SHA:?COMMIT_SHA missing}
if git -C "$repo_dir" merge-base --is-ancestor "$sha" refs/remotes/origin/rc/dv; then
  echo "QA tag $TAG_NAME points to an rc/dv commit ($sha)"
elif git -C "$repo_dir" merge-base --is-ancestor "$sha" refs/remotes/origin/main; then
  echo "QA tag $TAG_NAME points to a main commit ($sha)"
else
  echo "QA tag $TAG_NAME must point to a commit reachable from rc/dv or main ($sha)"
  exit 1
fi
