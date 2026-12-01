#!/usr/bin/env bash
# One resource sample. Installed by bootstrap to /usr/local/sbin.

set -euo pipefail
install -d -m 755 /var/log/vfdiag
{
  echo "recorded_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  awk '/MemTotal|MemAvailable/ { print tolower($1)$2$3 }' /proc/meminfo
  df -P / | awk 'NR==2 { print "disk_used_kb="$3 " disk_avail_kb="$4 }'
  if command -v docker >/dev/null 2>&1; then
    docker stats --no-stream --format 'container={{.Name}} cpu={{.CPUPerc}} mem={{.MemUsage}}'
  fi
  if command -v ss >/dev/null 2>&1 && ss -lnt | grep -E '[:.]8787([^0-9]|$)' >/dev/null; then
    echo "listen_8787=yes"
  else
    echo "listen_8787=no"
  fi
} >> /var/log/vfdiag/metrics.log
