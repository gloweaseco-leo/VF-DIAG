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
  if [ -n "${VFDIAG_QWEN_API_KEY:-}" ] && [ "${VFDIAG_ALLOW_MODEL:-}" != "1" ]; then
    echo "vfdiag: production refuses a model key without VFDIAG_ALLOW_MODEL=1" >&2
    exit 1
  fi
  if [ -z "${VFDIAG_QWEN_API_KEY:-}" ] && [ "${VFDIAG_ALLOW_MODEL:-}" = "1" ]; then
    echo "vfdiag: production model authorization requires a key" >&2
    exit 1
  fi
  origin="${VFDIAG_PRINT_ORIGIN:-}"
  render="${VFDIAG_RENDER_TOKEN:-}"
  if [ -n "$origin" ] || [ -n "$render" ]; then
    case "$origin" in
      https://*) ;;
      *) echo "vfdiag: production print origin must be https" >&2; exit 1 ;;
    esac
    if [ "${#render}" -lt 32 ] || [ "$render" = "${VFDIAG_SERVICE_TOKEN:-}" ]; then
      echo "vfdiag: production render token must be independent and at least 32 characters" >&2
      exit 1
    fi
  fi
  unset origin render
fi
if [ "${VFDIAG_EGRESS_FILTER:-}" = "1" ]; then
  /usr/local/bin/vfdiag-egress
fi
mkdir -p "${VFDIAG_DATA_DIR:-/var/lib/vfdiag}"
chown -R node:node "${VFDIAG_DATA_DIR:-/var/lib/vfdiag}"
export HOME=/home/node
exec setpriv --reuid=node --regid=node --init-groups -- "$@"
