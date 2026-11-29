#!/bin/bash
# Manual webhook build, gate step: runs right after the clone, with HEAD on the
# requested ref (GIT_REF). Behavior depends on the environment's _MODE:
#   any     (dv) deploy the ref as is
#   promote (qa) ref rc/dv: fast-forward rc/qa to rc/dv, then deploy rc/qa
#                ref rc/qa: redeploy rc/qa as is (e.g. after a hotfix PR)
#   release (pd) ref must be a stable tag X.Y.Z whose commit passed QA, and
#                main must be able to fast-forward to it (done after deploy)
# Writes /workspace/version (the APP_VERSION baked into the image).
set -euo pipefail
cd /workspace/app
source scripts/cb-lib.sh

ref=$GIT_REF
sha=$(git rev-parse HEAD)
short=$(git rev-parse --short=7 HEAD)

case "$_MODE" in
  any)
    version=$ref
    ;;
  promote)
    case "$ref" in
      rc/dv)
        git merge-base --is-ancestor origin/rc/qa "$sha" ||
          fail "rc/qa has commits that are not in rc/dv (back-merge the hotfix into rc/dv first)"
        if [[ $(git rev-parse origin/rc/qa) != "$sha" ]]; then
          git push --quiet origin "$sha:refs/heads/rc/qa"
          echo "rc/qa fast-forwarded to rc/dv ($short)"
        else
          echo "rc/qa already at rc/dv ($short)"
        fi
        ;;
      rc/qa) echo "redeploying rc/qa ($short)" ;;
      *) fail "qa deploys rc/dv (promotion) or rc/qa (redeploy) only, got: $ref" ;;
    esac
    version="0.0.0-qa.$short"
    ;;
  release)
    [[ $ref =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "pd deploys stable tags X.Y.Z only, got: $ref"
    git rev-parse -q --verify "refs/tags/$ref" >/dev/null || fail "tag $ref not found"
    qa_passed "$sha" || fail "$ref ($short) has no successful deploy/qa status"
    git merge-base --is-ancestor origin/main "$sha" ||
      fail "main cannot fast-forward to $ref (main has commits not in the tag)"
    version=$ref
    ;;
  *) fail "unknown mode: $_MODE" ;;
esac

echo "$version" > /workspace/version
echo "deploying $short as version $version"
