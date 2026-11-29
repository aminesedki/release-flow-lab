#!/bin/bash
# Cloud Build step 1: resolve the version, build and push the image.
# Built-ins (PROJECT_ID, SHORT_SHA, TAG_NAME) are env vars in the step.
set -euxo pipefail
export NO_COLOR=1

# build once: pd deploys an image QA already tested (resolved by cb-prepare.sh)
if [ -f /workspace/image.env ]; then
  echo "No build: deploying the tested image $(cat /workspace/image.env)"
  exit 0
fi

# manual (GCP-DEPLOY) builds: version chosen by cb-prepare.sh
MANUAL_VERSION=${MANUAL_VERSION:-$(cat /workspace/version 2>/dev/null || true)}

if [ -n "${MANUAL_VERSION:-}" ]; then
  VERSION="$MANUAL_VERSION"
elif [ -n "${TAG_NAME:-}" ]; then
  VERSION="${TAG_NAME#v}"
else
  VERSION="0.0.0-dev.${SHORT_SHA:-unknown}"
fi

# unique image tag per deploy (short SHA for automatic builds, timestamp for
# manual builds, which have no SHORT_SHA)
TAG="${SHORT_SHA:-manual-$(date +%Y%m%d%H%M%S)}"
IMAGE="$_REGISTRY_HOST/$_REPO/app:$TAG"

echo "$VERSION" > /workspace/build.env
echo "$IMAGE" > /workspace/image.env
echo "Building $VERSION for env $_ENV"

docker build --build-arg APP_VERSION="$VERSION" -t "$IMAGE" . 2>&1 |
  sed -r 's/\x1B\[[0-9;]*[mK]//g'
docker push "$IMAGE"

# manual builds also tag the image with its commit: a release tags the QA
# image of the tested commit X.Y.Z, and pd deploys that image (build once)
if [ -f /workspace/commit ]; then
  COMMIT_IMAGE="${IMAGE%:*}:sha-$(cat /workspace/commit)"
  docker tag "$IMAGE" "$COMMIT_IMAGE"
  docker push "$COMMIT_IMAGE"
fi

# stable versions also push the image under the version tag (rollback.sh)
if [[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  VERSION_IMAGE="${IMAGE%:*}:$VERSION"
  docker tag "$IMAGE" "$VERSION_IMAGE"
  docker push "$VERSION_IMAGE"
fi
