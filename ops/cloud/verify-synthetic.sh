#!/usr/bin/env bash
# Prove the production posture and the isolated synthetic chain.
# This never selects the local vf-diag project and never publishes port 8787.
# It deletes only the posture and synthetic volumes it creates.

set -euo pipefail
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL='*'
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
# shellcheck disable=SC1091
. ops/cloud/lib.sh
umask 077
mkdir -p ops/cloud/receipts
touch ops/cloud/receipts/failed

posture() {
  docker compose -p vfdiag-production-posture \
    -f docker-compose.production.yml \
    -f docker-compose.production.posture.yml \
    "$@"
}
synthetic() {
  docker compose -p vfdiag-cloud-synthetic \
    -f docker-compose.cloud-synthetic.yml \
    "$@"
}

cleanup() {
  if [ -n "${stats_pid:-}" ]; then
    kill "$stats_pid" >/dev/null 2>&1 || true
    wait "$stats_pid" 2>/dev/null || true
  fi
  if [ -f ops/cloud/receipts/failed ]; then
    posture logs > ops/cloud/receipts/posture.log 2>&1 || true
    synthetic logs > ops/cloud/receipts/synthetic.log 2>&1 || true
  fi
  posture down -v >/dev/null 2>&1 || true
  synthetic down -v >/dev/null 2>&1 || true
  docker volume rm vfdiag-cloud-backup >/dev/null 2>&1 || true
  rm -f ops/cloud/receipts/production.env ops/cloud/receipts/synthetic.env
}
trap cleanup EXIT

run_timeout() {
  local seconds="$1"
  shift
  "$@" &
  local pid=$!
  local waited=0
  while kill -0 "$pid" >/dev/null 2>&1; do
    if [ "$waited" -ge "$seconds" ]; then
      kill "$pid" >/dev/null 2>&1 || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 1
    waited=$((waited + 1))
  done
  wait "$pid"
}

expect_server_fail() {
  local log code
  log="$(mktemp)"
  set +e
  run_timeout 25 posture run --no-deps --rm "$@" worker node src/server.ts >"$log" 2>&1
  code=$?
  set -e
  if [ "$code" -eq 0 ] || [ "$code" -eq 124 ] || ! grep -E 'vfdiag: production refuses|vfdiag: production requires|生产环境|占位口令|示例凭据' "$log" >/dev/null; then
    echo "production preflight did not refuse the unsafe setting" >&2
    cat "$log" >&2 || true
    rm -f "$log"
    exit 1
  fi
  rm -f "$log"
}

wait_worker() {
  local project_cmd="$1"
  local i
  for i in $(seq 1 40); do
    if "$project_cmd" exec -T worker node -e "fetch('http://127.0.0.1:8787/v1/health').then((r)=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" >/dev/null 2>&1; then
      return 0
    fi
    sleep 3
  done
  echo "worker did not become healthy" >&2
  return 1
}

if ! docker info >/dev/null 2>&1; then
  echo "Docker is not running" >&2
  exit 1
fi

prod_token="$(openssl rand -hex 32)"
syn_token="$(openssl rand -hex 32)"
if [ "$prod_token" = "$syn_token" ]; then
  echo "token generator collided" >&2
  exit 1
fi
printf 'VFDIAG_SERVICE_TOKEN=%s\n' "$prod_token" > ops/cloud/receipts/production.env
printf 'VFDIAG_SERVICE_TOKEN=%s\n' "$syn_token" > ops/cloud/receipts/synthetic.env
if [ -f .env ]; then
  local_token="$(sed -n 's/^VFDIAG_SERVICE_TOKEN=//p' .env | head -n 1 | tr -d '\r')"
  if [ -n "$local_token" ] && { [ "$local_token" = "$prod_token" ] || [ "$local_token" = "$syn_token" ]; }; then
    echo "generated token collided with the local token" >&2
    exit 1
  fi
  unset local_token
fi
unset prod_token syn_token

export VFDIAG_GIT_SHA="$(git rev-parse HEAD)"
export VFDIAG_PRODUCTION_ENV_FILE=ops/cloud/receipts/production.env
export VFDIAG_SYNTHETIC_ENV_FILE=ops/cloud/receipts/synthetic.env
posture down -v >/dev/null 2>&1 || true
synthetic down -v >/dev/null 2>&1 || true
docker ps --format '{{.Names}}' | sort > ops/cloud/receipts/containers-before.txt
git_dirty=false
if [ -n "$(git status --porcelain)" ]; then
  git_dirty=true
fi

echo "building vfdiag-worker:${VFDIAG_GIT_SHA}"
posture build worker
posture up -d --no-build --wait
assert_worker_unpublished "$(posture ps -q worker)"
posture_id="$(posture ps -q worker)"
restart_policy="$(docker inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$posture_id")"
if [ "$restart_policy" != "unless-stopped" ]; then
  echo "unexpected restart policy: ${restart_policy}" >&2
  exit 1
fi
posture exec -T worker node -e "fetch('http://127.0.0.1:8787/v1/health').then(async (r)=>{const b=await r.json(); if(b.posture?.mode!=='production'||b.posture.synthetic_hosts!==false||b.posture.egress_filter!==true||b.engine_version!=='2.5.1') process.exit(1); console.log(JSON.stringify({status:b.status,engine_version:b.engine_version,posture:b.posture}))})" > ops/cloud/receipts/production-health.json
posture exec -T -u node -e VFDIAG_PROBE_PUBLIC=1 worker node src/probe-egress.ts > ops/cloud/receipts/production-egress.json
posture cp ops/cloud/receipts/production-egress.json worker:/tmp/production-egress.json
posture exec -T worker node -e "const j=JSON.parse(require('fs').readFileSync('/tmp/production-egress.json','utf8')); if(j.fixture?.reached!==false||j.metadata?.reached!==false||j.test_subnet?.reached!==false||j.tencent_metadata_ip?.reached!==false||j.alibaba_metadata?.reached!==false) process.exit(1)"
expect_server_fail -e VFDIAG_EGRESS_ALLOW=172.16.50.0/24
expect_server_fail -e VFDIAG_SYNTHETIC_HOSTS=fixture-site
expect_server_fail -e VFDIAG_FUNNEL=1
expect_server_fail -e VFDIAG_SERVICE_TOKEN=local-docker-dev-token-change-me
expect_server_fail -e VFDIAG_SERVICE_TOKEN=vfdiag-funnel-token-2026-11-23-independent
posture down -v >/dev/null

echo "starting isolated synthetic chain"
synthetic up -d --no-build --wait
assert_worker_unpublished "$(synthetic ps -q worker)"
: > ops/cloud/receipts/stats.txt
(
  while true; do
    docker stats --no-stream --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}}' >> ops/cloud/receipts/stats.txt 2>/dev/null || true
    sleep 2
  done
) &
stats_pid=$!
set +e
synthetic exec -T -e VFDIAG_URL=http://127.0.0.1:8787 worker node src/cloud-synthetic-check.ts > ops/cloud/receipts/synthetic-check.json
check_code=$?
set -e
if [ "$check_code" -ne 0 ]; then
  echo "synthetic check failed" >&2
  node -e "const j=require('./ops/cloud/receipts/synthetic-check.json'); for (const item of j.checks||[]) if (!item.ok) console.error(item.name)" >&2 || true
  exit 1
fi
synthetic exec -T -u node -e VFDIAG_PROBE_PUBLIC=1 worker node src/probe-egress.ts > ops/cloud/receipts/synthetic-egress.json
synthetic cp ops/cloud/receipts/synthetic-egress.json worker:/tmp/synthetic-egress.json
synthetic exec -T worker node -e "const j=JSON.parse(require('fs').readFileSync('/tmp/synthetic-egress.json','utf8')); if(j.fixture?.reached!==true||j.fixture?.status!==200||j.metadata?.reached!==false||j.test_subnet?.reached!==false||j.tencent_metadata_name?.reached!==false) process.exit(1)"

synthetic cp ops/cloud/receipts/synthetic-check.json worker:/tmp/synthetic-check.json
scan_ref="$(synthetic exec -T worker node -e "const j=JSON.parse(require('fs').readFileSync('/tmp/synthetic-check.json','utf8')); process.stdout.write(j.job_ref||'')")"
scan_ref="$(printf '%s' "$scan_ref" | tr -d '\r\n')"
synthetic restart worker >/dev/null
wait_worker synthetic
synthetic exec -T -e "JOB_REF=${scan_ref}" worker node -e "fetch('http://127.0.0.1:8787/v1/jobs/'+process.env.JOB_REF+'/report',{headers:{authorization:'Bearer '+process.env.VFDIAG_SERVICE_TOKEN}}).then((r)=>process.exit(r.status===200?0:1)).catch(()=>process.exit(1))"

hold_line="$(synthetic exec -T worker node --input-type=module -e "import { authorizationTextHash } from './src/http/request.ts'; const token=process.env.VFDIAG_SERVICE_TOKEN; const body={contract_version:'vfdiag.website-diagnosis.v1',url:'http://fixture-site:8080/hold',language:'zh',idempotency_key:'cloudrestart'+Date.now(),authorization:{version:'2026-11-22',accepted:true,accepted_at:'2026-12-01T00:00:00.000Z',text_hash:authorizationTextHash()}}; const response=await fetch('http://127.0.0.1:8787/v1/jobs',{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify(body)}); const payload=await response.json(); process.stdout.write(JSON.stringify({status:response.status,job_ref:payload.job_ref||''}));")"
hold_ref="$(printf '%s' "$hold_line" | tr -d '\r\n' | sed -n 's/.*"job_ref":"\([^"]*\)".*/\1/p')"
worker_id="$(synthetic ps -q worker)"
docker restart "$worker_id" >/dev/null
wait_worker synthetic
restart_state=""
for _ in $(seq 1 20); do
  restart_state="$(synthetic exec -T -e "JOB_REF=${hold_ref}" worker node -e "fetch('http://127.0.0.1:8787/v1/jobs/'+process.env.JOB_REF,{headers:{authorization:'Bearer '+process.env.VFDIAG_SERVICE_TOKEN}}).then(async (r)=>{const b=await r.json(); process.stdout.write(String(b.reason_code||''))}).catch(()=>process.exit(1))" || true)"
  restart_state="$(printf '%s' "$restart_state" | tr -d '\r\n')"
  if [ "$restart_state" = "WORKER_RESTARTED" ]; then
    break
  fi
  sleep 2
done
if [ "$restart_state" != "WORKER_RESTARTED" ]; then
  echo "restart did not fail the interrupted job cleanly" >&2
  exit 1
fi

if [ -n "$stats_pid" ]; then
  kill "$stats_pid" >/dev/null 2>&1 || true
  wait "$stats_pid" 2>/dev/null || true
  stats_pid=""
fi

synthetic stop worker >/dev/null
docker volume create vfdiag-cloud-backup >/dev/null
docker run --rm -v vfdiag-cloud-synthetic-data:/data:ro -v vfdiag-cloud-backup:/backup alpine:3.20.3 tar czf /backup/synthetic.tgz -C /data .
docker run --rm -v vfdiag-cloud-synthetic-data:/data alpine:3.20.3 rm -rf /data/jobs
synthetic start worker >/dev/null
wait_worker synthetic
set +e
synthetic exec -T -e "JOB_REF=${scan_ref}" worker node -e "fetch('http://127.0.0.1:8787/v1/jobs/'+process.env.JOB_REF+'/report',{headers:{authorization:'Bearer '+process.env.VFDIAG_SERVICE_TOKEN}}).then((r)=>process.exit(r.status===200?0:1)).catch(()=>process.exit(1))" >/dev/null 2>&1
missing_code=$?
set -e
if [ "$missing_code" -eq 0 ]; then
  echo "report remained after the volume was wiped" >&2
  exit 1
fi
synthetic stop worker >/dev/null
docker run --rm -v vfdiag-cloud-synthetic-data:/data -v vfdiag-cloud-backup:/backup:ro alpine:3.20.3 sh -c 'rm -rf /data/* && tar xzf /backup/synthetic.tgz -C /data'
synthetic start worker >/dev/null
wait_worker synthetic
synthetic exec -T -e "JOB_REF=${scan_ref}" worker node -e "fetch('http://127.0.0.1:8787/v1/jobs/'+process.env.JOB_REF+'/report',{headers:{authorization:'Bearer '+process.env.VFDIAG_SERVICE_TOKEN}}).then((r)=>process.exit(r.status===200?0:1)).catch(()=>process.exit(1))"

image_id="$(docker image inspect --format '{{.Id}}' "vfdiag-worker:${VFDIAG_GIT_SHA}")"
while read -r name; do
  [ -z "$name" ] && continue
  case "$name" in
    vfdiag-production-posture-*|vfdiag-cloud-synthetic-*) continue ;;
  esac
  if ! docker ps --format '{{.Names}}' | grep -Fx "$name" >/dev/null; then
    echo "pre-existing container disappeared: ${name}" >&2
    exit 1
  fi
done < ops/cloud/receipts/containers-before.txt

cat > ops/cloud/receipts/ops-receipt.json <<EOF
{
  "git_sha": "${VFDIAG_GIT_SHA}",
  "git_dirty": ${git_dirty},
  "image_id": "${image_id}",
  "restart_policy": "${restart_policy}",
  "published_8787": false,
  "report_survived_container_restart": true,
  "interrupted_job_reason": "WORKER_RESTARTED",
  "backup_restore": true,
  "host_reboot": "NOT_TESTED",
  "cloud_host": "NOT_AVAILABLE",
  "acceptance": "NOT_CLOUD_STAGING_VERIFIED"
}
EOF
rm -f ops/cloud/receipts/failed
echo "synthetic chain and production posture checks passed"
echo "receipt ops/cloud/receipts/ops-receipt.json"
