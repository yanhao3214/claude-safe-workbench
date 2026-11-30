#!/usr/bin/env bash
# Turnkey Linux Server Deployment for sing-box (VLESS + XTLS-Vision + Reality)
# Hardened with: Swap, TCP BBR, IPv4 precedence, TLS 1.3 SNI check, systemd, UFW.
#
# Usage (example):
#   sudo SSH_PORT=22 LISTEN_PORT=8443 TIMEZONE=UTC bash setup-singbox-reality.sh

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

die() { echo "[ERROR] $*" >&2; exit 1; }

normalize_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 )) ||
    die "Invalid TCP port '$1' (expected 1..65535)."
  echo "$((10#$1))"
}

SSH_PORTS=()
add_ssh_port() {
  local port existing
  port=$(normalize_port "$1") || exit 1
  for existing in "${SSH_PORTS[@]}"; do
    [[ "$existing" != "$port" ]] || return 0
  done
  SSH_PORTS+=("$port")
}

sshd_config=$(sshd -T 2>/dev/null) || sshd_config=""
while read -r key value; do
  if [[ "$key" == port ]]; then add_ssh_port "$value"; fi
done <<< "$sshd_config"
if [[ -n "${SSH_CONNECTION:-}" ]]; then
  read -r _ _ _ session_port extra <<< "$SSH_CONNECTION"
  [[ -z "$extra" ]] || die "Malformed SSH_CONNECTION."
  add_ssh_port "$session_port"
fi
if [[ -n "${SSH_PORT:-}" ]]; then
  [[ "$SSH_PORT" =~ ^[0-9]+(,[0-9]+)*$ ]] || die "Use comma-separated port numbers for SSH_PORT."
  IFS=, read -ra explicit_ports <<< "$SSH_PORT"
  for port in "${explicit_ports[@]}"; do add_ssh_port "$port"; done
fi
(( ${#SSH_PORTS[@]} > 0 )) || die "Cannot determine an SSH port. UFW was not enabled. Set SSH_PORT explicitly."
CONFIG_DIR=/etc/sing-box
CONFIG=$CONFIG_DIR/config.json
PUBLIC_KEY=$CONFIG_DIR/reality.pub
mkdir -p "$CONFIG_DIR"
exec 9<"$CONFIG_DIR"
flock -n 9 || die "Another deployment is using $CONFIG_DIR."
GENERATE=false
if [[ ! -e "$CONFIG" || ${ROTATE_CREDENTIALS:-false} == true ]]; then
  GENERATE=true
  LISTEN_PORT=$(normalize_port "$LISTEN_PORT")
  dns_name=${SNI_DOMAIN%.}
  dns_label='[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?'
  [[ ${#dns_name} -le 253 && "$dns_name" =~ ^${dns_label}(\.${dns_label})*$ ]] ||
    die "SNI_DOMAIN must be an ASCII DNS hostname (use Punycode for international names)."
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
echo "SSH ports    : ${SSH_PORTS[*]} (TCP)"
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

echo "=== 3. Dependencies ==="
if command -v apt-get >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq curl tar ca-certificates ufw python3-cryptography
fi

echo "=== 4. Install sing-box v${SING_BOX_VERSION} ==="
TMPD="$(mktemp -d)"
TMP_CFG=""
TMP_PUB=""
cleanup() {
  rm -rf -- "$TMPD"
  if [[ -n "$TMP_CFG" ]]; then rm -f -- "$TMP_CFG"; fi
  if [[ -n "$TMP_PUB" ]]; then rm -f -- "$TMP_PUB"; fi
}
trap cleanup EXIT
TAR_URL="https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_VERSION}/sing-box-${SING_BOX_VERSION}-linux-${SB_ARCH}.tar.gz"
curl -fsSL "$TAR_URL" -o "$TMPD/sb.tar.gz"
tar -xzf "$TMPD/sb.tar.gz" -C "$TMPD"
install -m 755 "$TMPD"/sing-box-*/sing-box /usr/local/bin/sing-box
/usr/local/bin/sing-box version | head -n 1

echo "=== 5. Configure sing-box VLESS + Vision + Reality ==="
if [[ "$GENERATE" == true ]]; then
  TMP_CFG=$(mktemp "$CONFIG_DIR/.config.XXXXXXXX.json")
  UUID="$(/usr/local/bin/sing-box generate uuid)"
  KP="$(/usr/local/bin/sing-box generate reality-keypair)"
  PRIV="$(echo "$KP" | awk '/PrivateKey:/ {print $2}')"
  SHORT_ID="$(/usr/local/bin/sing-box generate rand --hex 8)"

  cat <<EOF > "$TMP_CFG"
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
  /usr/local/bin/sing-box check -c "$TMP_CFG"
  candidate=$TMP_CFG
else
  echo "Reusing $CONFIG."
  /usr/local/bin/sing-box check -c "$CONFIG"
  candidate=$CONFIG
fi

# The original installer did not save the public key. Derive it from the
# active X25519 private key so an absent or stale cache never requires rotation.
client_fields=$(/usr/bin/python3 - "$candidate" <<'PY'
import base64
import json
import sys
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey

with open(sys.argv[1]) as f:
    inbounds = json.load(f)["inbounds"]
matches = [v for v in inbounds if v.get("type") == "vless"
           and v.get("tls", {}).get("reality", {}).get("enabled")]
if len(matches) != 1:
    sys.exit("Expected one VLESS Reality inbound for the client connection summary.")
inbound = matches[0]
tls = inbound["tls"]
reality = tls["reality"]
private = base64.urlsafe_b64decode(reality["private_key"] + "===")
public = X25519PrivateKey.from_private_bytes(private).public_key().public_bytes(
    serialization.Encoding.Raw, serialization.PublicFormat.Raw)
user = inbound["users"][0]
fields = [inbound["listen_port"], tls["server_name"], user["uuid"], user.get("flow", ""),
          base64.urlsafe_b64encode(public).decode().rstrip("="), reality["short_id"][0]]
for value in fields:
    if "\n" in str(value) or "\r" in str(value):
        sys.exit("Invalid newline in client connection fields.")
    print(value)
PY
)
mapfile -t fields <<< "$client_fields"
LISTEN_PORT=$(normalize_port "${fields[0]}")
SNI_DOMAIN=${fields[1]}
UUID=${fields[2]}
FLOW=${fields[3]}
PUB=${fields[4]}
SHORT_ID=${fields[5]:-}

if ! curl -sSI --tlsv1.3 --max-time 8 "https://${SNI_DOMAIN}" -o /dev/null; then
  die "TLS 1.3 check to ${SNI_DOMAIN}:443 failed."
fi
if [[ ! -f "$PUBLIC_KEY" || "$(<"$PUBLIC_KEY")" != "$PUB" ]]; then
  TMP_PUB=$(mktemp "$CONFIG_DIR/.reality.pub.XXXXXXXX")
  printf '%s\n' "$PUB" > "$TMP_PUB"
fi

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
backup=""
if [[ "$GENERATE" == true ]]; then
  if [[ -e "$CONFIG" ]]; then
    backup=$(mktemp "$CONFIG_DIR/config.json.bak.XXXXXXXX")
    install -m 600 "$CONFIG" "$backup"
    echo "Previous configuration backed up to $backup."
  fi
  chmod 600 "$TMP_CFG"
  mv -fT -- "$TMP_CFG" "$CONFIG"
fi

activate_service() {
  systemctl enable sing-box && systemctl restart sing-box &&
    sleep 1 && systemctl is-active --quiet sing-box
}
if ! activate_service; then
  if [[ -n "$backup" ]]; then
    install -m 600 "$backup" "$TMP_CFG"
    mv -fT -- "$TMP_CFG" "$CONFIG"
    systemctl restart sing-box || echo "[ERROR] Service recovery failed. Inspect journalctl -u sing-box." >&2
    echo "[ERROR] Restored the previous configuration from $backup." >&2
  elif [[ "$GENERATE" == true ]]; then
    systemctl stop sing-box || echo "[ERROR] Failed to stop sing-box." >&2
    rm -f -- "$CONFIG"
  fi
  die "Service activation failed. Inspect journalctl -u sing-box."
fi
if [[ -n "$TMP_PUB" ]]; then
  mv -fT -- "$TMP_PUB" "$PUBLIC_KEY"
else
  chmod 600 "$PUBLIC_KEY"
fi
PUB=$(<"$PUBLIC_KEY")

echo "=== 6. Configure UFW Firewall ==="
if command -v ufw >/dev/null 2>&1; then
  for port in "${SSH_PORTS[@]}"; do ufw allow "${port}/tcp" comment 'SSH'; done
  ufw allow "${LISTEN_PORT}/tcp" comment 'VLESS Reality'
  ufw default deny incoming
  ufw default allow outgoing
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
echo "flow         : ${FLOW}"
echo "server_name  : ${SNI_DOMAIN}"
echo "public_key   : ${PUB}"
echo "short_id     : ${SHORT_ID}"
echo "================================================================"
