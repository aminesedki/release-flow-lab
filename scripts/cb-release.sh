#!/bin/bash
# Release build (GCP-DEPLOY action=release): tag the commit currently on rc/qa
# as a stable X.Y.Z (no v prefix) and create the GitHub Release.
# Gate: that commit must have a successful deploy/qa status (deployed to QA
# and smoke-tested). Next version from Conventional Commits since the last
# stable tag (legacy v tags accepted), unless VERSION_OVERRIDE is set.
set -euo pipefail
cd /workspace/app
source scripts/cb-lib.sh

sha=$(git rev-parse HEAD)
short=$(git rev-parse --short=7 HEAD)
qa_passed "$sha" || fail "rc/qa ($short) has no successful deploy/qa status: deploy it to QA first"

last_tag=$(git tag --list | python3 -c '
import re, sys
valid = []
for tag in (line.strip() for line in sys.stdin if line.strip()):
    version = tag[1:] if tag.startswith("v") else tag
    if re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        valid.append((tuple(map(int, version.split("."))), tag))
print(max(valid)[1] if valid else "")
')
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

echo "QA-tested rc/qa commit: $short"
echo "Latest stable tag: ${last_tag:-none}"
echo "Creating stable tag: $version"
git -c user.name="release-flow-lab release" -c user.email="${_TAGGER_EMAIL}" \
  tag -a "$version" "$sha" -m "Release $version"
git push --quiet origin "refs/tags/$version"
gh_api /releases -X POST -o /dev/null \
  -d "{\"tag_name\":\"$version\",\"name\":\"$version\",\"generate_release_notes\":true}"
echo "Created release $version. Deploy it to pd with GCP-DEPLOY action=deploy-pd ref=$version"
