#!/bin/bash
# Cloud Build step 2: deploy the pushed image to the environment's Cloud Run.
set -euxo pipefail

IMAGE=$(cat /workspace/image.env)

# APP_VERSION is baked into the image at build time (ARG APP_VERSION in the
# Dockerfile). pd deploys the QA-built image (build once), so the release
# version is set on the revision instead; other deploys drop any override so
# the baked version shows. scripts/rollback.sh sets it the same way.
export CLOUDSDK_BILLING_QUOTA_PROJECT="$_PROJECT"
if [ "${_MODE:-}" = release ]; then
  version_flag="--update-env-vars=APP_VERSION=$(cat /workspace/version)"
else
  version_flag="--remove-env-vars=APP_VERSION"
fi

# concurrent deploys to the same service can conflict; retry a few times
attempt=1
while :; do
  if gcloud run deploy "$_SERVICE" \
      --project "$_PROJECT" \
      --image "$IMAGE" \
      --region "$_REGION" \
      --service-account "$_RUNTIME_SA" \
      --allow-unauthenticated \
      "$version_flag" \
      --quiet; then
    break
  fi
  if (( attempt >= 3 )); then
    echo "deploy failed after $attempt attempts"; exit 1
  fi
  echo "deploy attempt $attempt hit a conflict; retrying in 20s..."
  attempt=$(( attempt + 1 ))
  sleep 20
done

bash "$(dirname "$0")/cb-smoke.sh" "$_PROJECT" "$_REGION" "$_SERVICE"
