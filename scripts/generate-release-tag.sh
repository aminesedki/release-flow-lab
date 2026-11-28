#!/usr/bin/env bash
# Manually promote a QA-validated candidate to a stable SemVer tag (no v prefix).
# Usage: scripts/generate-release-tag.sh <candidate-tag> [MAJOR.MINOR.PATCH]
# Requires: run from main, candidate merged into main, successful QA check, and
# GH_TOKEN with contents:write + checks:read.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
[[ $(git branch --show-current) == main ]] || { echo "error: run from main"; exit 1; }
candidate=${1:-}
override=${2:-}
[[ $candidate =~ ^[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+$ ]] || {
  echo "error: candidate must look like 1.4.0-rc.1 (no v prefix)"; exit 1;
}
git fetch --tags --force --quiet
git fetch origin main --quiet
candidate_sha=$(git rev-list -n 1 "refs/tags/$candidate" 2>/dev/null || true)
[[ -n $candidate_sha ]] || { echo "error: candidate tag $candidate not found"; exit 1; }
git merge-base --is-ancestor "$candidate_sha" HEAD || {
  echo "error: candidate $candidate is not merged into main"; exit 1;
}

repo=${GITHUB_REPOSITORY:-aminesedki/release-flow-lab}
qa_checks=$(gh api "repos/$repo/commits/$candidate_sha/check-runs" \
  --jq '[.check_runs[] | select((.name | startswith("release-release-flow-lab-qa")) or (.name | startswith("deploy-release-flow-lab-qa"))) | select(.conclusion == "success")] | length')
(( qa_checks > 0 )) || { echo "error: no successful QA Cloud Build check on $candidate"; exit 1; }

last_tag=$(git tag --list | python3 -c '
import re, sys
valid=[]
for tag in (line.strip() for line in sys.stdin if line.strip()):
    version = tag[1:] if tag.startswith("v") else tag
    if re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        valid.append((tuple(map(int, version.split("."))), tag))
print(max(valid)[1] if valid else "")
')
range=${last_tag:+$last_tag..$candidate_sha}
range=${range:-$candidate_sha}
commits=$(git log --pretty=format:'%s' "$range")
[[ -n $commits ]] || { echo "error: no commits since ${last_tag:-beginning}"; exit 1; }

if [[ -n $override ]]; then
  version=$override
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: override must be MAJOR.MINOR.PATCH without v"; exit 1; }
else
  breaking=$(git log --format=%B "$range" | grep -cE '^[a-z]+(\(.+\))?!:|BREAKING CHANGE' || true)
  feat=$(echo "$commits" | grep -cE '^feat(\(.+\))?:' || true)
  if [[ -z $last_tag ]]; then version="1.0.0"
  else
    previous=${last_tag#v}
    IFS='.' read -r major minor patch <<< "$previous"
    if (( breaking > 0 )); then version="$((major + 1)).0.0"
    elif (( feat > 0 )); then version="$major.$((minor + 1)).0"
    else version="$major.$minor.$((patch + 1))"
    fi
  fi
fi

[[ -z $(git tag --list "$version") && -z $(git tag --list "v$version") ]] || {
  echo "error: release tag $version already exists"; exit 1;
}
echo "QA candidate: $candidate ($candidate_sha)"
echo "Latest stable tag: ${last_tag:-none}"
echo "Creating stable tag: $version"
git tag -a "$version" "$candidate_sha" -m "Release $version (QA candidate $candidate)"
git push origin "$version"
gh release create "$version" --title "$version" --generate-notes --target "$candidate_sha"
echo "Created stable release $version from the QA-validated commit."
