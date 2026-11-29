#!/usr/bin/env bash
# Roll an environment back (or forward) to a released image app:X.Y.Z.
# Usage: scripts/rollback.sh <dv|qa|pd> <version>   e.g. pd 1.4.0
# Release images live in the qa registry (build once: the release step tags the
# QA-tested image X.Y.Z, pd deploys it); dv tag builds push app:X.Y.Z to dv.
set -euo pipefail

env=${1:-}
version=${2:-}
[[ $env =~ ^(dv|qa|pd)$ ]] || { echo "error: env must be dv, qa or pd"; exit 1; }
version=${version#v}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "error: version must be MAJOR.MINOR.PATCH"; exit 1; }

region="europe-west9"
project="aminesedki-rf2-$env"
source_project=$([[ $env == dv ]] && echo aminesedki-rf2-dv || echo aminesedki-rf2-qa)
repo="$region-docker.pkg.dev/$source_project/release-flow-lab-images/app"
digest=$(gcloud artifacts docker tags list "$repo" --filter="tag~/tags/$version\$" --format='value(version)' | grep -m1 '^sha256:') ||
  { echo "error: no image $repo:$version"; exit 1; }
url=$(gcloud run services describe release-flow-lab --project "$project" --region "$region" --format 'value(status.url)')

current=$(curl -sS --max-time 10 "$url/version" || true)
echo "Rolling $env from $current to $version ($repo@$digest)"

# the image of a release was built for QA: set the release version explicitly
gcloud run deploy release-flow-lab \
  --image "$repo@$digest" \
  --update-env-vars "APP_VERSION=$version" \
  --project "$project" \
  --region "$region" \
  --quiet

new=$(curl -sS --max-time 10 "$url/version" || true)
[[ $new == *"\"$version\""* ]] || {
  echo "warning: /version reports $new (expected $version)"; exit 1
}
echo "OK: $env now serves $version ($url)"
