#!/usr/bin/env bash
# Archive the production data volume. The archive can contain diagnosis files; keep it root-only.

set -euo pipefail
install -d -m 700 /var/backups/vfdiag
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
archive="/var/backups/vfdiag/vfdiag-${stamp}.tgz"
docker run --rm \
  -v vfdiag-production-data:/data:ro \
  -v /var/backups/vfdiag:/backup \
  alpine:3.20.3 \
  tar czf "/backup/$(basename "$archive")" -C /data .
chmod 600 "$archive"
mapfile -t archives < <(ls -1t /var/backups/vfdiag/vfdiag-*.tgz 2>/dev/null || true)
if [ "${#archives[@]}" -gt 14 ]; then
  for old in "${archives[@]:14}"; do
    rm -f "$old"
  done
fi
echo "backup ${archive}"
