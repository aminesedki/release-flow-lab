#!/bin/bash
# Release build (GCP-DEPLOY action=release): tag the commit currently on rc/qa
# as a stable X.Y.Z (no v prefix) and create the GitHub Release.
# Gate: that commit must have a successful deploy/qa status (deployed to QA
# and smoke-tested). Next version from Conventional Commits since the last
# stable tag (legacy v tags accepted), unless VERSION_OVERRIDE is set.
set -euo pipefail
cd /workspace/repo
source scripts/cb-lib.sh

sha=$(git rev-parse HEAD)
short=$(git rev-parse --short=7 HEAD)
qa_passed "$sha" || fail "rc/qa ($short) has no successful deploy/qa status: deploy it to QA first"

last_tag=$(last_stable_tag)
range=${last_tag:+$last_tag..$sha}
range=${range:-$sha}
commits=$(git log --pretty=format:'%s' "$range")
[[ -n $commits ]] || fail "no commits since ${last_tag:-the beginning}"

if [[ -n ${VERSION_OVERRIDE:-} ]]; then
  version=$VERSION_OVERRIDE
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version must be MAJOR.MINOR.PATCH without v"
else
  breaking=$(git log --format=%B "$range" | grep -cE '^[a-z]+(\(.+\))?!:|BREAKING CHANGE' || true)
  feat=$(echo "$commits" | grep -cE '^feat(\(.+\))?:' || true)
  if [[ -z $last_tag ]]; then version="1.0.0"
  else
    IFS='.' read -r major minor patch <<< "${last_tag#v}"
    if (( breaking > 0 )); then version="$((major + 1)).0.0"
    elif (( feat > 0 )); then version="$major.$((minor + 1)).0"
    else version="$major.$minor.$((patch + 1))"
    fi
  fi
fi

[[ -z $(git tag --list "$version" "v$version") ]] || fail "tag $version already exists"

# build once: the QA image of this commit becomes the release image (pd
# deploys it by digest); tag it before the git tag so a missing image stops here
export CLOUDSDK_BILLING_QUOTA_PROJECT="$_QA_PROJECT"
gcloud artifacts docker images describe "$_QA_IMAGES/app:sha-$sha" --format 'value(image_summary.digest)' >/dev/null ||
  fail "no QA image $_QA_IMAGES/app:sha-$sha: redeploy QA (deploy-qa ref=rc/qa) first"

echo "QA-tested rc/qa commit: $short"
echo "Latest stable tag: ${last_tag:-none}"
echo "Creating stable tag: $version"
gcloud artifacts docker tags add "$_QA_IMAGES/app:sha-$sha" "$_QA_IMAGES/app:$version" --quiet
git -c user.name="release-flow-lab release" -c user.email="${_TAGGER_EMAIL}" \
  tag -a "$version" "$sha" -m "Release $version"
git push --quiet origin "refs/tags/$version"
gh_api /releases -X POST -o /dev/null \
  -d "{\"tag_name\":\"$version\",\"name\":\"$version\",\"generate_release_notes\":true}"
echo "Created release $version. Deploy it to pd with GCP-DEPLOY action=deploy-pd ref=$version"
