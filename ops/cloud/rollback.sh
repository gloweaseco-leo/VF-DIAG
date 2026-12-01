#!/usr/bin/env bash
# Start the previously recorded image again. Refuses to build a new one.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck disable=SC1091
. ops/cloud/lib.sh

if [ ! -f /var/lib/vfdiag-deploy/previous.json ]; then
  echo "no previous deployment manifest" >&2
  exit 1
fi
previous_sha="$(sed -n 's/^  "git_sha": "\(.*\)",/\1/p' /var/lib/vfdiag-deploy/previous.json | head -n 1)"
previous_image="$(sed -n 's/^  "image_id": "\(.*\)",/\1/p' /var/lib/vfdiag-deploy/previous.json | head -n 1)"
if [ -z "$previous_sha" ] || [ -z "$previous_image" ]; then
  echo "previous manifest is missing the image identity" >&2
  exit 1
fi
if ! docker image inspect "$previous_image" >/dev/null 2>&1; then
  echo "recorded image id is no longer stored; using vfdiag-worker:${previous_sha}" >&2
  recorded_image="$previous_image"
  previous_image="vfdiag-worker:${previous_sha}"
  docker image inspect "$previous_image" >/dev/null
  resolved="$(docker image inspect --format '{{.Id}}' "$previous_image")"
  sed -i "s#${recorded_image}#${resolved}#" /var/lib/vfdiag-deploy/previous.json
  previous_image="$resolved"
fi
revision="$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$previous_image")"
if [ "$revision" != "$previous_sha" ]; then
  echo "image revision does not match the recorded commit" >&2
  exit 1
fi
docker tag "$previous_image" "vfdiag-worker:${previous_sha}"
export VFDIAG_GIT_SHA="$previous_sha"
production_compose up -d --no-build --force-recreate --wait
assert_worker_unpublished "$(production_compose ps -q worker)"
if [ -f /var/lib/vfdiag-deploy/current.json ]; then
  mv /var/lib/vfdiag-deploy/current.json /var/lib/vfdiag-deploy/rolled-from.json
fi
cp /var/lib/vfdiag-deploy/previous.json /var/lib/vfdiag-deploy/current.json
echo "rolled back to ${previous_sha}"
