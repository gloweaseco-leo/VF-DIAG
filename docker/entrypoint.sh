#!/bin/sh
set -eu
if [ "${VFDIAG_PRODUCTION:-}" = "1" ]; then
  if [ "${VFDIAG_LOCAL_ONLY:-}" = "1" ] || [ "${VFDIAG_FUNNEL:-}" = "1" ]; then
    echo "vfdiag: production refuses local-only or funnel mode" >&2
    exit 1
  fi
  if [ -n "${VFDIAG_SYNTHETIC_HOSTS:-}" ]; then
    echo "vfdiag: production refuses synthetic hosts" >&2
    exit 1
  fi
  if [ "${VFDIAG_EGRESS_FILTER:-}" != "1" ] || [ "${VFDIAG_EGRESS_ALLOW:-}" != "none" ]; then
    echo "vfdiag: production requires egress filtering with allow=none" >&2
    exit 1
  fi
fi
if [ "${VFDIAG_EGRESS_FILTER:-}" = "1" ]; then
  /usr/local/bin/vfdiag-egress
fi
mkdir -p "${VFDIAG_DATA_DIR:-/var/lib/vfdiag}"
chown -R node:node "${VFDIAG_DATA_DIR:-/var/lib/vfdiag}"
export HOME=/home/node
exec setpriv --reuid=node --regid=node --init-groups -- "$@"
