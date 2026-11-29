#!/bin/bash
# Manual webhook build, gate step: runs right after the clone, with HEAD on the
# requested ref (GIT_REF). Behavior depends on the environment's _MODE:
#   any     (dv) deploy the ref as is
#   promote (qa) ref rc/dv: fast-forward rc/qa to rc/dv, then deploy rc/qa
#                ref rc/qa: redeploy rc/qa as is (e.g. after a hotfix PR)
#   release (pd) ref must be a stable tag X.Y.Z whose commit passed QA, and
#                main must be able to fast-forward to it (done after deploy).
#                Build once: no rebuild, the image QA tested (tagged X.Y.Z by
#                the release step) is deployed by digest.
# Writes /workspace/version, /workspace/commit and, in release mode,
# /workspace/image.env (image to deploy, which makes cb-build.sh skip).
set -euo pipefail
cd /workspace/repo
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
    [[ -n ${_IMAGE_SOURCE:-} ]] || fail "release mode needs _IMAGE_SOURCE (image_source in terraform.tfvars)"
    export CLOUDSDK_BILLING_QUOTA_PROJECT="$_PROJECT"
    digest=$(gcloud artifacts docker images describe "$_IMAGE_SOURCE/app:$ref" \
      --format 'value(image_summary.digest)') ||
      fail "no tested image $_IMAGE_SOURCE/app:$ref (the release step tags the QA image)"
    echo "$_IMAGE_SOURCE/app@$digest" > /workspace/image.env
    echo "build once: deploying the QA-tested image $_IMAGE_SOURCE/app@$digest"
    ;;
  *) fail "unknown mode: $_MODE" ;;
esac

echo "$version" > /workspace/version
echo "$sha" > /workspace/commit
echo "deploying $short as version $version"
