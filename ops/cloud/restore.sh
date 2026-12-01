#!/usr/bin/env bash
# Restore a production volume archive. Requires an explicit confirmation and stops only this project.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck disable=SC1091
. ops/cloud/lib.sh

if [ "${VFDIAG_RESTORE_CONFIRM:-}" != "yes" ]; then
  echo "set VFDIAG_RESTORE_CONFIRM=yes to restore over the production volume" >&2
  exit 1
fi
if [ -z "${BACKUP:-}" ] || [ ! -f "$BACKUP" ]; then
  echo "set BACKUP to an existing archive" >&2
  exit 1
fi
backup_dir="$(cd "$(dirname "$BACKUP")" && pwd)"
backup_name="$(basename "$BACKUP")"
if [ -f /var/lib/vfdiag-deploy/current.json ]; then
  export VFDIAG_GIT_SHA="$(sed -n 's/^  "git_sha": "\(.*\)",/\1/p' /var/lib/vfdiag-deploy/current.json | head -n 1)"
fi
if [ -z "${VFDIAG_GIT_SHA:-}" ]; then
  echo "set VFDIAG_GIT_SHA or deploy once before restoring" >&2
  exit 1
fi
production_compose stop worker
docker run --rm \
  -e ARCHIVE="$backup_name" \
  -v vfdiag-production-data:/data \
  -v "$backup_dir":/backup:ro \
  alpine:3.20.3 \
  sh -c 'rm -rf /data/* && tar xzf "/backup/$ARCHIVE" -C /data'
production_compose start worker
production_compose up -d --no-build --wait
echo "restored ${backup_name}"
