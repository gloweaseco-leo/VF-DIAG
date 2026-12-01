#!/usr/bin/env bash
# Bind a private HTTPS edge on the VPC address. Does not publish 8787 or change DNS.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
if [ "$(id -u)" -ne 0 ]; then
  echo "run prepare-internal-https as root" >&2
  exit 1
fi
if [ ! -f .env.production ]; then
  echo "missing .env.production" >&2
  exit 1
fi

bind="${VFDIAG_PRIVATE_BIND:-}"
if [ -z "$bind" ]; then
  bind="$(ip -4 -o addr show scope global | awk '$4 ~ /^10\./ { split($4, parts, "/"); print parts[1]; exit }')"
fi
case "$bind" in
  10.*) ;;
  *)
    echo "VFDIAG_PRIVATE_BIND must be a 10.x address on this host" >&2
    exit 1
    ;;
esac
export VFDIAG_PRIVATE_BIND="$bind"
export VFDIAG_GIT_SHA="$(git rev-parse HEAD)"

install -d -m 755 /var/lib/vfdiag-deploy/certs
crt=/var/lib/vfdiag-deploy/certs/server.crt
key=/var/lib/vfdiag-deploy/certs/server.key
if [ ! -s "$crt" ] || [ ! -s "$key" ]; then
  openssl req -x509 -newkey rsa:2048 -sha256 -days 825 -nodes \
    -keyout "$key" \
    -out "$crt" \
    -subj "/CN=vfdiag.internal" \
    -addext "subjectAltName=IP:${bind},DNS:vfdiag.internal" >/dev/null 2>&1
fi
chown 65532:65532 "$crt" "$key"
chmod 644 "$crt"
chmod 600 "$key"
fingerprint="$(openssl x509 -in "$crt" -noout -fingerprint -sha256 | sed 's/sha256 Fingerprint=//I; s/SHA256 Fingerprint=//')"
cat > /var/lib/vfdiag-deploy/internal-tls.txt <<EOF
private_bind=${bind}
port=4443
name=vfdiag.internal
cert_sha256=${fingerprint}
public_dns=unchanged
EOF
chmod 644 /var/lib/vfdiag-deploy/internal-tls.txt

if ! ufw status | grep -q '4443/tcp.*10.1.0.0/22'; then
  ufw allow from 10.1.0.0/22 to any port 4443 proto tcp
fi
if ufw status | grep -E '4443.*(Anywhere|0\.0\.0\.0/0)' >/dev/null; then
  echo "refusing a public 4443 allow rule" >&2
  exit 1
fi

docker compose -p vfdiag-production \
  -f docker-compose.production.yml \
  -f docker-compose.production.internal.yml \
  --profile internal-https \
  up -d --no-build --wait

worker="$(docker compose -p vfdiag-production -f docker-compose.production.yml ps -q worker)"
published="$(docker inspect --format '{{json (index .NetworkSettings.Ports "8787/tcp")}}' "$worker")"
case "$published" in
  ""|null) ;;
  *) echo "worker published port 8787" >&2; exit 1 ;;
esac
if ss -lnt | grep -E '0\.0\.0\.0:4443|\[::\]:4443|[:.]8787([^0-9]|$)' >/dev/null; then
  echo "edge or worker is listening beyond the private address" >&2
  exit 1
fi
if ! ss -lnt | grep -F "${bind}:4443" >/dev/null; then
  echo "private HTTPS edge is not listening on ${bind}:4443" >&2
  exit 1
fi
curl --fail --silent --show-error --cacert "$crt" "https://${bind}:4443/v1/health" >/tmp/vfdiag-internal-health.json
echo "internal https ready on https://${bind}:4443"
echo "cert_sha256=${fingerprint}"
