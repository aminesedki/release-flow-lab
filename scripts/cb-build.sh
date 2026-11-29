#!/bin/bash
# Cloud Build step 1: resolve the version, build and push the image.
# Built-ins (PROJECT_ID, SHORT_SHA, TAG_NAME) are env vars in the step.
set -euxo pipefail
export NO_COLOR=1

# manual (webhook) builds: version chosen by cb-prepare.sh
MANUAL_VERSION=${MANUAL_VERSION:-$(cat /workspace/version 2>/dev/null || true)}

if [ -n "${MANUAL_VERSION:-}" ]; then
  VERSION="$MANUAL_VERSION"
elif [ -n "${TAG_NAME:-}" ]; then
  VERSION="${TAG_NAME#v}"
else
  VERSION="0.0.0-dev.${SHORT_SHA:-unknown}"
fi

# unique image tag per deploy (short SHA for automatic builds, timestamp for manual;
# webhook builds have no SHORT_SHA)
TAG="${SHORT_SHA:-manual-$(date +%Y%m%d%H%M%S)}"
IMAGE="$_REGISTRY_HOST/$_REPO/app:$TAG"

echo "$VERSION" > /workspace/build.env
echo "$IMAGE" > /workspace/image.env
echo "Building $VERSION for env $_ENV"

docker build --build-arg APP_VERSION="$VERSION" -t "$IMAGE" . 2>&1 |
  sed -r 's/\x1B\[[0-9;]*[mK]//g'
docker push "$IMAGE"

# stable versions also push the image under the version tag (rollback.sh)
if [[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  VERSION_IMAGE="${IMAGE%:*}:$VERSION"
  docker tag "$IMAGE" "$VERSION_IMAGE"
  docker push "$VERSION_IMAGE"
fi
