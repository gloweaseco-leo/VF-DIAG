#!/usr/bin/env bash
# Deploy the committed checkout as the cloud worker. Does not publish port 8787.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck disable=SC1091
. ops/cloud/lib.sh

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "checkout has uncommitted changes; deploy a reviewed commit" >&2
  exit 1
fi
if [ ! -f .env.production ]; then
  echo "missing .env.production; on the server run: npm run issue-production-token" >&2
  exit 1
fi
refuse_published_token .env.production
if [ -n "${VFDIAG_SYNTHETIC_HOSTS:-}" ]; then
  echo "refusing to deploy with VFDIAG_SYNTHETIC_HOSTS in the shell" >&2
  exit 1
fi

export VFDIAG_GIT_SHA="$(git rev-parse HEAD)"
install -d -m 700 /var/lib/vfdiag-deploy
if [ -f /var/lib/vfdiag-deploy/current.json ]; then
  cp /var/lib/vfdiag-deploy/current.json /var/lib/vfdiag-deploy/previous.json
fi

production_compose build worker
production_compose up -d --no-build --remove-orphans --wait
assert_worker_unpublished "$(production_compose ps -q worker)"
if command -v ss >/dev/null 2>&1 && ss -lnt | grep -E '[:.]8787([^0-9]|$)' >/dev/null; then
  echo "host is listening on 8787" >&2
  exit 1
fi

image_id="$(docker image inspect --format '{{.Id}}' "vfdiag-worker:${VFDIAG_GIT_SHA}")"
deployed_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat > /var/lib/vfdiag-deploy/current.json <<EOF
{
  "git_sha": "${VFDIAG_GIT_SHA}",
  "image_id": "${image_id}",
  "image_ref": "vfdiag-worker:${VFDIAG_GIT_SHA}",
  "siteone_version": "2.5.1",
  "siteone_tarball_sha256": "bd96b9502563aea2581fc248625871e69b60d7f1bb68a484f226c551c73706fd",
  "contract_version": "vfdiag.website-diagnosis.v1",
  "compose_project": "vfdiag-production",
  "published_8787": false,
  "deployed_at": "${deployed_at}"
}
EOF
install -m 644 /var/lib/vfdiag-deploy/current.json "/var/lib/vfdiag-deploy/releases-${VFDIAG_GIT_SHA}.json"
ops/cloud/record-host.sh | tee -a /var/lib/vfdiag-deploy/host.txt >/dev/null
echo "deployed ${VFDIAG_GIT_SHA} image ${image_id}"
