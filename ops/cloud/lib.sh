#!/usr/bin/env bash
# Shared helpers for the cloud staging scripts. Do not source this from a local Funnel shell.

set -euo pipefail

repo_root() {
  cd "$(dirname "${BASH_SOURCE[0]}")/../.."
  pwd
}

refuse_published_token() {
  local file="$1"
  local token local_token qwen
  token="$(sed -n 's/^VFDIAG_SERVICE_TOKEN=//p' "$file" | head -n 1 | tr -d '\r')"
  if [ "${#token}" -lt 32 ]; then
    echo "production token is missing or shorter than 32 characters" >&2
    exit 1
  fi
  case "$token" in
    local-docker-dev-token-change-me|local-test-token-value|vfdiag-funnel-token-2026-11-23-independent|remote-random-token-value|render-token-at-least-32-characters)
      echo "production token is a published example" >&2
      exit 1
      ;;
  esac
  if [ -f .env ]; then
    local_token="$(sed -n 's/^VFDIAG_SERVICE_TOKEN=//p' .env | head -n 1 | tr -d '\r')"
    if [ -n "$local_token" ] && [ "$local_token" = "$token" ]; then
      echo "production token matches the local .env token" >&2
      exit 1
    fi
  fi
  qwen="$(sed -n 's/^VFDIAG_QWEN_API_KEY=//p' "$file" | head -n 1 | tr -d '\r')"
  if [ -n "$qwen" ] && [ "${VFDIAG_ALLOW_MODEL:-}" != "1" ]; then
    echo "refusing a model key without VFDIAG_ALLOW_MODEL=1" >&2
    exit 1
  fi
  origin="$(sed -n 's/^VFDIAG_PRINT_ORIGIN=//p' "$file" | head -n 1 | tr -d '\r')"
  render="$(sed -n 's/^VFDIAG_RENDER_TOKEN=//p' "$file" | head -n 1 | tr -d '\r')"
  if [ -n "$origin" ] || [ -n "$render" ]; then
    case "$origin" in
      https://*) ;;
      *) echo "production print origin must be https and paired with a render token" >&2; exit 1 ;;
    esac
    if [ "${#render}" -lt 32 ] || [ "$render" = "$token" ]; then
      echo "production render token must be independent and at least 32 characters" >&2
      exit 1
    fi
  fi
  unset token local_token qwen origin render
}

production_compose() {
  docker compose -p vfdiag-production -f docker-compose.production.yml "$@"
}

assert_worker_unpublished() {
  local cid="$1"
  local published
  if [ -z "$cid" ]; then
    echo "worker container is missing" >&2
    exit 1
  fi
  published="$(docker inspect --format '{{json (index .NetworkSettings.Ports "8787/tcp")}}' "$cid")"
  case "$published" in
    ""|null) ;;
    *)
      echo "worker published port 8787" >&2
      exit 1
      ;;
  esac
}
