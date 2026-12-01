#!/usr/bin/env bash
# Ubuntu 24.04 and 26.04 host baseline for the VF-DIAG cloud worker.
# Does not install a panel, nginx, or any public listener for port 8787.

set -euo pipefail
if [ "$(id -u)" -ne 0 ]; then
  echo "run bootstrap as root" >&2
  exit 1
fi
if [ ! -r /etc/os-release ]; then
  echo "unsupported host" >&2
  exit 1
fi
# shellcheck disable=SC1091
. /etc/os-release
case "${ID:-}:${VERSION_ID:-}" in
  ubuntu:24.04|ubuntu:26.04) ;;
  *)
    echo "this baseline is for Ubuntu 24.04 or 26.04, found ${PRETTY_NAME:-unknown}" >&2
    exit 1
    ;;
esac

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl gnupg git unattended-upgrades apt-listchanges ufw logrotate

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" > /etc/apt/sources.list.d/docker.list
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker

if [ ! -f /etc/docker/daemon.json ]; then
  cat > /etc/docker/daemon.json <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "5" },
  "live-restore": true
}
EOF
  systemctl restart docker
fi

cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
cat > /etc/apt/apt.conf.d/52vfdiag-unattended <<'EOF'
Unattended-Upgrade::Allowed-Origins {
  "${distro_id}:${distro_codename}-security";
};
Unattended-Upgrade::Automatic-Reboot "false";
EOF

install -d -m 700 /var/lib/vfdiag-deploy /var/backups/vfdiag /var/log/vfdiag
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
install -m 755 "$script_dir/vfdiag-metrics.sh" /usr/local/sbin/vfdiag-metrics
install -m 644 "$script_dir/systemd/vfdiag-metrics.service" /etc/systemd/system/vfdiag-metrics.service
install -m 644 "$script_dir/systemd/vfdiag-metrics.timer" /etc/systemd/system/vfdiag-metrics.timer
install -m 644 "$script_dir/logrotate-vfdiag" /etc/logrotate.d/vfdiag
systemctl daemon-reload
systemctl enable --now vfdiag-metrics.timer

keys_found=0
for key_file in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
  if [ -s "$key_file" ]; then
    keys_found=1
    break
  fi
done
if [ "$keys_found" -eq 1 ]; then
  cat > /etc/ssh/sshd_config.d/99-vfdiag.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
EOF
  sshd -t
  systemctl reload ssh || systemctl reload sshd
else
  echo "no authorized_keys found; password login was left unchanged" >&2
fi

ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw deny 8787/tcp
ufw deny 8787/udp
ufw --force enable

"$script_dir/record-host.sh" | tee /var/lib/vfdiag-deploy/host.txt
echo "bootstrap complete; port 8787 is denied and no panel was installed"
