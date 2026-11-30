#!/usr/bin/env bash
# Turnkey Linux Server Deployment for sing-box (VLESS + XTLS-Vision + Reality)
# Hardened with: Swap, TCP BBR, IPv4 precedence, TLS 1.3 SNI check, systemd, UFW.
#
# Usage (example):
#   sudo LISTEN_PORT=8443 SNI_DOMAIN=www.apple.com TIMEZONE=America/Los_Angeles bash setup-singbox-reality.sh

set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "[ERROR] Please run as root (e.g., sudo bash $0)." >&2
  exit 1
fi

SING_BOX_VERSION="${SING_BOX_VERSION:-1.14.5}"
LISTEN_PORT="${LISTEN_PORT:-8443}"
SNI_DOMAIN="${SNI_DOMAIN:-www.apple.com}"
TIMEZONE="${TIMEZONE:-UTC}"
SWAP_SIZE="${SWAP_SIZE:-1G}"

# Auto-detect active SSH port so UFW never locks you out
if [ -z "${SSH_PORT:-}" ]; then
  SSH_PORT="$(sshd -T 2>/dev/null | awk '/^port / {print $2; exit}' || true)"
fi
if [ -z "${SSH_PORT:-}" ]; then
  SSH_PORT="$(grep -hE '^[[:space:]]*Port[[:space:]]+[0-9]+' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null | awk '{print $2; exit}' || true)"
fi
SSH_PORT="${SSH_PORT:-22}"

if ! [[ "$SSH_PORT" =~ ^[0-9]+$ ]] || ! [[ "$LISTEN_PORT" =~ ^[0-9]+$ ]]; then
  echo "[ERROR] Invalid SSH_PORT ($SSH_PORT) or LISTEN_PORT ($LISTEN_PORT)." >&2
  exit 1
fi

ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64) SB_ARCH="amd64" ;;
  aarch64|arm64) SB_ARCH="arm64" ;;
  *)
    echo "[ERROR] Unsupported CPU architecture: $ARCH_RAW" >&2
    exit 1
    ;;
esac

echo "=== 0. Target Parameters ==="
echo "Architecture : linux-${SB_ARCH}"
echo "sing-box     : v${SING_BOX_VERSION}"
echo "SSH Port     : ${SSH_PORT}/tcp"
echo "Reality Port : ${LISTEN_PORT}/tcp"
echo "SNI Target   : ${SNI_DOMAIN}"
echo "Timezone     : ${TIMEZONE}"

echo "=== 1. Swap (${SWAP_SIZE}) ==="
if [ "$SWAP_SIZE" != "0" ] && [ -z "$(swapon --show)" ]; then
  fallocate -l "$SWAP_SIZE" /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=1024 status=progress
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  if ! grep -q '^/swapfile ' /etc/fstab; then
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
  fi
fi
free -m

echo "=== 2. Sysctl BBR + IPv4 Precedence + Timezone ==="
cat <<'EOF' > /etc/sysctl.d/99-workbench-tuning.conf
vm.swappiness=20
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
sysctl --system >/dev/null
sysctl net.ipv4.tcp_congestion_control

if ! grep -qE '^\s*precedence\s+::ffff:0:0/96\s+100' /etc/gai.conf 2>/dev/null; then
  echo 'precedence ::ffff:0:0/96  100' >> /etc/gai.conf
fi

if command -v timedatectl >/dev/null 2>&1; then
  timedatectl set-timezone "$TIMEZONE" || echo "[WARN] Could not set timezone '$TIMEZONE'; check 'timedatectl list-timezones'."
  timedatectl | grep -E 'Time zone|Local time' || true
fi

echo "=== 3. Dependencies & TLS 1.3 Handshake Check (${SNI_DOMAIN}) ==="
if command -v apt-get >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq curl tar ca-certificates ufw
fi

if ! curl -sI --tlsv1.3 --max-time 8 "https://${SNI_DOMAIN}" | head -n 1; then
  echo "[ERROR] TLS 1.3 handshake to ${SNI_DOMAIN}:443 failed. Choose a different SNI_DOMAIN." >&2
  exit 1
fi

echo "=== 4. Install sing-box v${SING_BOX_VERSION} ==="
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
TAR_URL="https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_VERSION}/sing-box-${SING_BOX_VERSION}-linux-${SB_ARCH}.tar.gz"
curl -fsSL "$TAR_URL" -o "$TMPD/sb.tar.gz"
tar -xzf "$TMPD/sb.tar.gz" -C "$TMPD"
install -m 755 "$TMPD"/sing-box-*/sing-box /usr/local/bin/sing-box
/usr/local/bin/sing-box version | head -n 1

echo "=== 5. Configure sing-box VLESS + Vision + Reality ==="
mkdir -p /etc/sing-box
UUID="$(/usr/local/bin/sing-box generate uuid)"
KP="$(/usr/local/bin/sing-box generate reality-keypair)"
PRIV="$(echo "$KP" | awk '/PrivateKey:/ {print $2}')"
PUB="$(echo "$KP" | awk '/PublicKey:/ {print $2}')"
SHORT_ID="$(/usr/local/bin/sing-box generate rand --hex 8)"

cat <<EOF > /etc/sing-box/config.json
{
  "log": {
    "level": "warn",
    "timestamp": true
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "vless-in",
      "listen": "::",
      "listen_port": ${LISTEN_PORT},
      "users": [
        {
          "uuid": "${UUID}",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "${SNI_DOMAIN}",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "${SNI_DOMAIN}",
            "server_port": 443
          },
          "private_key": "${PRIV}",
          "short_id": [
            "${SHORT_ID}"
          ]
        }
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF

chmod 600 /etc/sing-box/config.json
/usr/local/bin/sing-box check -c /etc/sing-box/config.json

cat <<'EOF' > /etc/systemd/system/sing-box.service
[Unit]
Description=sing-box VLESS-Reality service
After=network.target nss-lookup.target

[Service]
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW
ExecStart=/usr/local/bin/sing-box run -c /etc/sing-box/config.json
Restart=on-failure
RestartSec=5s
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now sing-box
sleep 1
systemctl is-active sing-box
ss -tlnp | grep ":${LISTEN_PORT}" || true

echo "=== 6. Configure UFW Firewall ==="
if command -v ufw >/dev/null 2>&1; then
  ufw default deny incoming
  ufw default allow outgoing
  ufw allow "${SSH_PORT}/tcp" comment 'SSH'
  ufw allow "${LISTEN_PORT}/tcp" comment 'VLESS Reality'
  ufw --force enable
  ufw status verbose
fi

SERVER_IPV4="$(curl -4 -fsS --max-time 6 https://api.ipify.org 2>/dev/null || echo 'YOUR_SERVER_IPV4')"

echo ""
echo "================================================================"
echo " DEPLOYMENT COMPLETE - COPY INTO YOUR LOCAL CLIENT CONFIG ONLY"
echo "================================================================"
echo "server       : ${SERVER_IPV4}"
echo "server_port  : ${LISTEN_PORT}"
echo "uuid         : ${UUID}"
echo "flow         : xtls-rprx-vision"
echo "server_name  : ${SNI_DOMAIN}"
echo "public_key   : ${PUB}"
echo "short_id     : ${SHORT_ID}"
echo "================================================================"
