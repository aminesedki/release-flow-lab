#!/bin/bash
# Cloud Build step 2: deploy the pushed image to the environment's Cloud Run.
set -euxo pipefail

IMAGE=$(cat /workspace/image.env)

# APP_VERSION is baked into the image at build time (ARG APP_VERSION in the
# Dockerfile) — no service-level env override, so rollbacks report the image's
# own version.
export CLOUDSDK_BILLING_QUOTA_PROJECT="$_PROJECT"

# concurrent deploys to the same service can conflict; retry a few times
attempt=1
while :; do
  if gcloud run deploy "$_SERVICE" \
      --project "$_PROJECT" \
      --image "$IMAGE" \
      --region "$_REGION" \
      --service-account "$_RUNTIME_SA" \
      --allow-unauthenticated \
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
