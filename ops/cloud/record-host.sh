#!/usr/bin/env bash
# Record host capacity without secrets. Safe to print.

set -euo pipefail
echo "recorded_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  echo "os=${PRETTY_NAME:-unknown}"
fi
echo "kernel=$(uname -srm)"
echo "cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)"
if [ -r /proc/meminfo ]; then
  awk '/MemTotal|MemAvailable/ { print tolower($1)$2$3 }' /proc/meminfo
fi
df -h / /var /var/lib 2>/dev/null | awk 'NR==1 || NR>1 { print }'
if command -v docker >/dev/null 2>&1; then
  docker version --format 'docker_engine={{.Server.Version}}' 2>/dev/null || true
  docker compose version 2>/dev/null || true
fi
if command -v ss >/dev/null 2>&1; then
  if ss -lnt | grep -E '[:.]8787([^0-9]|$)' >/dev/null; then
    echo "listen_8787=yes"
  else
    echo "listen_8787=no"
  fi
fi
