#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# ==============================================================================
# vps-reality-oneclick
# Lightweight VPS hardening + Xray (VLESS + Vision + REALITY)
# + Clash Verge live vnstat traffic subscription endpoint (zero domain needed)
# Designed for Debian 12+ / Ubuntu 22.04+ (1C / 1G / 10G friendly)
# ==============================================================================

DEFAULT_NODE_NAME="VPS-REALITY"
DEFAULT_PORT="443"
DEFAULT_SNI="addons.mozilla.org"
DEFAULT_XRAY_VERSION="v26.3.27"
DEFAULT_SWAP="1G"
DEFAULT_QUOTA_GB="400"

NODE_NAME="${DEFAULT_NODE_NAME}"
XRAY_PORT="${DEFAULT_PORT}"
SNI="${DEFAULT_SNI}"
XRAY_VERSION="${DEFAULT_XRAY_VERSION}"
SWAP_SIZE="${DEFAULT_SWAP}"
QUOTA_GB="${DEFAULT_QUOTA_GB}"
EXPIRE_DATE=""
SUB_PORT=""
ENABLE_SUB="1"
HARDEN_SSH="0"
NEW_SSH_PORT=""
AUTO_YES="0"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info()  { printf "${CYAN}[INFO]${NC} %s\n" "$*"; }
ok()    { printf "${GREEN}[OK]${NC}   %s\n" "$*"; }
warn()  { printf "${YELLOW}[WARN]${NC} %s\n" "$*"; }
err()   { printf "${RED}[ERR]${NC}  %s\n" "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: bash install.sh [options]

Options:
  --node-name NAME      Proxy node display name in Clash Verge (default: VPS-REALITY)
  --port PORT           Xray VLESS-REALITY listening port (default: 443)
  --sni DOMAIN          REALITY camouflage TLS 1.3 + H2 target (default: addons.mozilla.org)
  --xray-version VER    Xray-core release tag or "latest" (default: v26.3.27)
  --swap SIZE           Swap file size, e.g. 1G, 2G, or 0 to disable (default: 1G)
  --quota-gb GB         Monthly traffic quota shown in Clash Verge (default: 400)
  --expire YYYY-MM-DD   Optional expiry date shown in Clash Verge (e.g. 2027-12-30)
  --sub-port PORT       Subscription HTTP port (default: random unused 20000-30000)
  --no-sub              Disable HTTP subscription endpoint (still saves local YAML & URI)
  --harden-ssh          Disable SSH password login (ONLY if /root/.ssh/authorized_keys exists)
  --ssh-port PORT       Add a new SSH port alongside the current one (safe transition)
  -y, --yes             Non-interactive mode using defaults/flags
  -h, --help            Show this help message

Examples:
  bash install.sh
  bash install.sh -y --node-name "US-LAX" --quota-gb 500 --expire 2027-12-31
  bash install.sh -y --port 443 --sni addons.mozilla.org --no-sub
EOF
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --node-name)    NODE_NAME="${2:-}"; shift 2 ;;
      --port)         XRAY_PORT="${2:-}"; shift 2 ;;
      --sni)          SNI="${2:-}"; shift 2 ;;
      --xray-version) XRAY_VERSION="${2:-}"; shift 2 ;;
      --swap)         SWAP_SIZE="${2:-}"; shift 2 ;;
      --quota-gb)     QUOTA_GB="${2:-}"; shift 2 ;;
      --expire)       EXPIRE_DATE="${2:-}"; shift 2 ;;
      --sub-port)     SUB_PORT="${2:-}"; shift 2 ;;
      --no-sub)       ENABLE_SUB="0"; shift ;;
      --harden-ssh)   HARDEN_SSH="1"; shift ;;
      --ssh-port)     NEW_SSH_PORT="${2:-}"; shift 2 ;;
      -y|--yes)       AUTO_YES="1"; shift ;;
      -h|--help)      usage; exit 0 ;;
      *)              err "Unknown option: $1 (use --help for usage)" ;;
    esac
  done
}

validate_port() {
  local p="$1"
  [[ "$p" =~ ^[0-9]+$ ]] && [ "$p" -ge 1 ] && [ "$p" -le 65535 ]
}

preflight() {
  [ "$(id -u)" -eq 0 ] || err "Please run as root (e.g. sudo bash install.sh)."
  [ -r /etc/os-release ] || err "Cannot detect OS (/etc/os-release missing)."
  # shellcheck disable=SC1091
  . /etc/os-release
  case "${ID:-}" in
    debian|ubuntu) ;;
    *) warn "Detected OS '${PRETTY_NAME:-unknown}'. This script is tested on Debian 12+ / Ubuntu 22.04+." ;;
  esac
  command -v apt-get >/dev/null 2>&1 || err "apt-get is required (Debian/Ubuntu)."
  command -v systemctl >/dev/null 2>&1 || err "systemd is required."

  local raw_arch
  raw_arch="$(uname -m)"
  case "${raw_arch}" in
    x86_64|amd64)   XRAY_ASSET="Xray-linux-64.zip" ;;
    aarch64|arm64)  XRAY_ASSET="Xray-linux-arm64-v8a.zip" ;;
    *)              err "Unsupported CPU architecture: ${raw_arch}" ;;
  esac

  PRIMARY_IFACE="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')"
  if [ -z "${PRIMARY_IFACE}" ]; then
    PRIMARY_IFACE="$(ip -o -4 addr show scope global | awk '{print $2; exit}')"
  fi
  [ -n "${PRIMARY_IFACE}" ] || err "Failed to detect primary network interface."

  # Detect current SSH listening ports so UFW never locks the user out
  SSH_PORTS=""
  if command -v sshd >/dev/null 2>&1; then
    SSH_PORTS="$(sshd -T 2>/dev/null | awk '/^port /{print $2}' | sort -u | tr '\n' ' ' | xargs || true)"
  fi
  if [ -z "${SSH_PORTS}" ]; then
    SSH_PORTS="22"
  fi

  ok "Pre-flight passed: ${PRETTY_NAME:-Linux} (${raw_arch}), iface=${PRIMARY_IFACE}, ssh_ports=[${SSH_PORTS}]"
}

interactive_prompts() {
  if [ "${AUTO_YES}" = "1" ] || [ ! -t 0 ]; then
    return
  fi

  echo
  printf "${CYAN}=== Interactive Setup (press Enter to keep default) ===${NC}\n"
  read -r -p "Node name [${NODE_NAME}]: " input || true
  [ -n "${input:-}" ] && NODE_NAME="${input}"

  read -r -p "Xray REALITY port [${XRAY_PORT}]: " input || true
  [ -n "${input:-}" ] && XRAY_PORT="${input}"

  read -r -p "REALITY SNI domain [${SNI}]: " input || true
  [ -n "${input:-}" ] && SNI="${input}"

  read -r -p "Xray-core version (${DEFAULT_XRAY_VERSION} recommended for Clash Verge/Mihomo) [${XRAY_VERSION}]: " input || true
  [ -n "${input:-}" ] && XRAY_VERSION="${input}"

  read -r -p "Swap size (e.g. 1G, 2G, or 0 to skip) [${SWAP_SIZE}]: " input || true
  [ -n "${input:-}" ] && SWAP_SIZE="${input}"

  read -r -p "Monthly traffic quota in GB [${QUOTA_GB}]: " input || true
  [ -n "${input:-}" ] && QUOTA_GB="${input}"

  read -r -p "Expiry date YYYY-MM-DD (optional, blank = none) [${EXPIRE_DATE}]: " input || true
  [ -n "${input:-}" ] && EXPIRE_DATE="${input}"

  read -r -p "Enable HTTP subscription URL with live vnstat bar? [Y/n]: " input || true
  case "${input:-Y}" in
    n|N|no|NO) ENABLE_SUB="0" ;;
    *)         ENABLE_SUB="1" ;;
  esac

  if [ "${ENABLE_SUB}" = "1" ]; then
    read -r -p "Subscription HTTP port (blank = random 20000-30000) [${SUB_PORT}]: " input || true
    [ -n "${input:-}" ] && SUB_PORT="${input}"
  fi
  echo
}

validate_inputs() {
  validate_port "${XRAY_PORT}" || err "Invalid --port: ${XRAY_PORT}"
  [[ "${QUOTA_GB}" =~ ^[0-9]+$ ]] && [ "${QUOTA_GB}" -ge 1 ] || err "Invalid --quota-gb: ${QUOTA_GB}"
  if [ -n "${NEW_SSH_PORT}" ]; then
    validate_port "${NEW_SSH_PORT}" || err "Invalid --ssh-port: ${NEW_SSH_PORT}"
  fi
  if [ "${ENABLE_SUB}" = "1" ]; then
    if [ -z "${SUB_PORT}" ]; then
      SUB_PORT="$(python3 - <<'PY' 2>/dev/null || shuf -i 20000-30000 -n 1
import random, socket
for _ in range(50):
    p = random.randint(20000, 30000)
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        if s.connect_ex(("127.0.0.1", p)) != 0:
            print(p)
            raise SystemExit(0)
print(random.randint(20000, 30000))
PY
)"
    fi
    validate_port "${SUB_PORT}" || err "Invalid --sub-port: ${SUB_PORT}"
    [ "${SUB_PORT}" != "${XRAY_PORT}" ] || err "--sub-port cannot equal --port (${XRAY_PORT})."
  fi
  EXPIRE_TS="0"
  if [ -n "${EXPIRE_DATE}" ]; then
    if [[ ! "${EXPIRE_DATE}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
      err "Invalid --expire format (expected YYYY-MM-DD): ${EXPIRE_DATE}"
    fi
    EXPIRE_TS="$(date -d "${EXPIRE_DATE} 23:59:59 +0800" +%s 2>/dev/null || true)"
    [ -n "${EXPIRE_TS}" ] || err "Could not parse --expire date: ${EXPIRE_DATE}"
  fi
}

install_base_system() {
  info "Updating package lists and installing base tools..."
  apt-get update -qq
  apt-get install -y -qq curl wget ufw fail2ban python3 python3-systemd vnstat mtr-tiny unzip openssl ca-certificates unattended-upgrades

  # Detect public IPv4 after curl is guaranteed present
  SERVER_IP="$(curl -4fsS --max-time 8 https://api.ipify.org 2>/dev/null || curl -4fsS --max-time 8 https://ifconfig.me 2>/dev/null || true)"
  if [ -z "${SERVER_IP}" ]; then
    SERVER_IP="$(ip -4 addr show dev "${PRIMARY_IFACE}" scope global | awk '/inet /{sub(/\/.*/,"",$2); print $2; exit}')"
  fi
  [ -n "${SERVER_IP}" ] || err "Failed to detect public IPv4 address."

  # Swap setup
  if [ "${SWAP_SIZE}" != "0" ] && [ -z "$(swapon --show 2>/dev/null || true)" ]; then
    info "Creating ${SWAP_SIZE} swapfile..."
    if ! fallocate -l "${SWAP_SIZE}" /swapfile 2>/dev/null; then
      local mb="1024"
      if [[ "${SWAP_SIZE}" =~ ^([0-9]+)[Gg]$ ]]; then
        mb="$(( BASH_REMATCH[1] * 1024 ))"
      elif [[ "${SWAP_SIZE}" =~ ^([0-9]+)[Mm]$ ]]; then
        mb="${BASH_REMATCH[1]}"
      fi
      dd if=/dev/zero of=/swapfile bs=1M count="${mb}" status=none
    fi
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
    swapon /swapfile
    grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    ok "Swap enabled (${SWAP_SIZE})."
  else
    info "Swap already active or disabled (--swap ${SWAP_SIZE})."
  fi

  # TCP BBR + swappiness tuning
  info "Enabling TCP BBR and tuning vm.swappiness=20..."
  mkdir -p /etc/sysctl.d
  cat <<'EOF' > /etc/sysctl.d/99-vps-tune.conf
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
vm.swappiness = 20
EOF
  sysctl --system >/dev/null 2>&1 || true

  # Limit journald disk usage (protect small 10G disks)
  mkdir -p /etc/systemd/journald.conf.d
  cat <<'EOF' > /etc/systemd/journald.conf.d/size.conf
[Journal]
SystemMaxUse=100M
MaxRetentionSec=14day
EOF
  systemctl restart systemd-journald || true

  # Automatic security updates config
  cat <<'EOF' > /etc/apt/apt.conf.d/20auto-upgrades
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

  # Enable vnstat
  systemctl enable --now vnstat >/dev/null 2>&1 || true
  if ! vnstat --iflist 2>/dev/null | grep -qw "${PRIMARY_IFACE}"; then
    vnstat --add -i "${PRIMARY_IFACE}" >/dev/null 2>&1 || true
  fi
  ok "Base system tuning done (IP=${SERVER_IP}, iface=${PRIMARY_IFACE})."
}

configure_security() {
  info "Configuring UFW firewall and Fail2ban..."
  local f2b_ports=""
  ufw default deny incoming >/dev/null
  ufw default allow outgoing >/dev/null

  for sp in ${SSH_PORTS}; do
    ufw allow "${sp}/tcp" >/dev/null
    f2b_ports="${f2b_ports:+${f2b_ports},}${sp}"
  done

  if [ -n "${NEW_SSH_PORT}" ]; then
    ufw allow "${NEW_SSH_PORT}/tcp" >/dev/null
    f2b_ports="${f2b_ports:+${f2b_ports},}${NEW_SSH_PORT}"
  fi

  ufw allow "${XRAY_PORT}/tcp" >/dev/null
  if [ "${ENABLE_SUB}" = "1" ]; then
    ufw allow "${SUB_PORT}/tcp" >/dev/null
  fi
  ufw --force enable >/dev/null

  # Optional safe SSH hardening
  if [ "${HARDEN_SSH}" = "1" ] || [ -n "${NEW_SSH_PORT}" ]; then
    if ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config; then
      sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
    fi
    mkdir -p /etc/ssh/sshd_config.d
    cp -n /etc/ssh/sshd_config /etc/ssh/sshd_config.bak || true

    local ssh_conf="/etc/ssh/sshd_config.d/00-vps-oneclick.conf"
    : > "${ssh_conf}"
    if [ -n "${NEW_SSH_PORT}" ]; then
      sed -i 's/^[[:space:]]*Port[[:space:]]/#Port /' /etc/ssh/sshd_config
      for sp in ${SSH_PORTS}; do
        echo "Port ${sp}" >> "${ssh_conf}"
      done
      echo "Port ${NEW_SSH_PORT}" >> "${ssh_conf}"
      warn "Added SSH port ${NEW_SSH_PORT} alongside existing port(s) [${SSH_PORTS}] to prevent lockout."
      warn "Test logging in via port ${NEW_SSH_PORT} BEFORE removing the old port."
    fi
    if [ "${HARDEN_SSH}" = "1" ]; then
      if [ -s /root/.ssh/authorized_keys ]; then
        cat <<'EOF' >> "${ssh_conf}"
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin prohibit-password
EOF
        ok "SSH password authentication disabled (authorized_keys verified)."
      else
        warn "Skipped disabling SSH password auth because /root/.ssh/authorized_keys is empty/missing."
      fi
    fi
    if [ -s "${ssh_conf}" ] && sshd -t 2>/dev/null; then
      systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
    else
      rm -f "${ssh_conf}"
      warn "sshd -t failed; reverted SSH hardening drop-in."
    fi
  fi

  cat <<EOF > /etc/fail2ban/jail.local
[DEFAULT]
backend = systemd

[sshd]
enabled = true
port = ${f2b_ports}
maxretry = 5
bantime = 1h
EOF
  systemctl enable --now fail2ban >/dev/null 2>&1 || true
  systemctl restart fail2ban >/dev/null 2>&1 || true
  ok "UFW and Fail2ban active (SSH ports allowed: ${f2b_ports}${NEW_SSH_PORT:+ [transition]})."
}

verify_sni() {
  local cand="$1"
  local out
  out="$(echo | timeout 6 openssl s_client -connect "${cand}:443" -servername "${cand}" -tls1_3 -alpn h2 2>/dev/null || true)"
  echo "${out}" | grep -q "TLSv1.3" && echo "${out}" | grep -q "ALPN protocol: h2"
}

install_xray() {
  info "Checking REALITY SNI target (${SNI})..."
  if ! verify_sni "${SNI}"; then
    warn "Target '${SNI}' did not confirm TLS 1.3 + H2 from this VPS. Searching fallback candidates..."
    local found=""
    for cand in addons.mozilla.org www.oracle.com www.amd.com www.nvidia.com www.cisco.com; do
      if verify_sni "${cand}"; then
        found="${cand}"
        break
      fi
    done
    [ -n "${found}" ] || err "No reachable TLS 1.3 + H2 SNI target found."
    SNI="${found}"
    ok "Switched REALITY SNI target to ${SNI}."
  fi

  local dl_url=""
  if [ "${XRAY_VERSION}" = "latest" ]; then
    info "Resolving latest Xray-core release..."
    dl_url="$(curl -fsSL https://api.github.com/repos/XTLS/Xray-core/releases/latest \
      | grep -oE "https://github\.com/XTLS/Xray-core/releases/download/[^\"/]+/${XRAY_ASSET}" \
      | head -n 1 || true)"
  else
    [[ "${XRAY_VERSION}" == v* ]] || XRAY_VERSION="v${XRAY_VERSION}"
    dl_url="https://github.com/XTLS/Xray-core/releases/download/${XRAY_VERSION}/${XRAY_ASSET}"
  fi
  [ -n "${dl_url}" ] || err "Failed to resolve Xray-core download URL."

  info "Downloading ${dl_url}..."
  local tmpdir
  tmpdir="$(mktemp -d)"
  # shellcheck disable=SC2064
  trap "rm -rf '${tmpdir}'" RETURN
  curl -fsSL -o "${tmpdir}/xray.zip" "${dl_url}"
  unzip -q -o "${tmpdir}/xray.zip" -d "${tmpdir}"

  systemctl stop xray >/dev/null 2>&1 || true
  install -m 755 "${tmpdir}/xray" /usr/local/bin/xray
  mkdir -p /usr/local/share/xray /usr/local/etc/xray
  [ -f "${tmpdir}/geoip.dat" ] && install -m 644 "${tmpdir}/geoip.dat" /usr/local/share/xray/geoip.dat
  [ -f "${tmpdir}/geosite.dat" ] && install -m 644 "${tmpdir}/geosite.dat" /usr/local/share/xray/geosite.dat

  XRAY_UUID="$(/usr/local/bin/xray uuid)"
  local key_out
  key_out="$(/usr/local/bin/xray x25519)"
  PRIV_KEY="$(echo "${key_out}" | awk -F': ' '/^Private/ {print $2; exit}' | tr -d '[:space:]')"
  PUB_KEY="$(echo "${key_out}" | awk -F': ' '/^(Public|Password)/ {print $2; exit}' | tr -d '[:space:]')"
  SHORT_ID="$(openssl rand -hex 8)"

  if [ -z "${XRAY_UUID}" ] || [ -z "${PRIV_KEY}" ] || [ -z "${PUB_KEY}" ] || [ -z "${SHORT_ID}" ]; then
    err "Failed to parse generated Xray REALITY credentials."
  fi

  id -u xray >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin xray

  cat <<EOF > /usr/local/etc/xray/config.json
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "vless-reality-in",
      "listen": "0.0.0.0",
      "port": ${XRAY_PORT},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${XRAY_UUID}",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${SNI}:443",
          "xver": 0,
          "serverNames": [
            "${SNI}"
          ],
          "privateKey": "${PRIV_KEY}",
          "shortIds": [
            "${SHORT_ID}"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ],
        "routeOnly": true
      }
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {
        "domainStrategy": "UseIPv4"
      }
    },
    {
      "tag": "block",
      "protocol": "blackhole"
    }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      {
        "type": "field",
        "ip": [
          "geoip:private"
        ],
        "outboundTag": "block"
      }
    ]
  }
}
EOF
  chown root:xray /usr/local/etc/xray/config.json
  chmod 640 /usr/local/etc/xray/config.json

  /usr/local/bin/xray run -test -c /usr/local/etc/xray/config.json >/dev/null

  cat <<'EOF' > /etc/systemd/system/xray.service
[Unit]
Description=Xray Service
Documentation=https://github.com/xtls
After=network.target nss-lookup.target

[Service]
User=xray
Group=xray
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE
NoNewPrivileges=true
Environment="XRAY_LOCATION_ASSET=/usr/local/share/xray"
ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json
Restart=on-failure
RestartSec=3s
RestartPreventExitStatus=23
LimitNPROC=10000
LimitNOFILE=1000000

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now xray >/dev/null 2>&1
  systemctl restart xray
  sleep 1
  systemctl is-active --quiet xray || err "Xray service failed to start. Check: journalctl -u xray -n 30"
  ok "Xray ($(/usr/local/bin/xray version | awk 'NR==1{print $2}')) active on TCP ${XRAY_PORT} (SNI=${SNI})."
}

write_clash_profile_and_sub() {
  info "Generating Clash Verge profile..."
  mkdir -p /etc/clash-sub
  chmod 750 /etc/clash-sub

  cat <<EOF > /etc/clash-sub/profile.yaml
mixed-port: 7897
allow-lan: false
bind-address: 127.0.0.1
mode: rule
log-level: info
ipv6: false
unified-delay: true
tcp-concurrent: true
find-process-mode: strict

dns:
  enable: true
  ipv6: false
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter:
    - "*.lan"
    - "*.local"
    - "localhost.ptlogin2.qq.com"
    - "+.msftconnecttest.com"
    - "+.msftncsi.com"
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  nameserver:
    - https://doh.pub/dns-query
    - https://dns.alidns.com/dns-query
  fallback:
    - https://dns.google/dns-query
    - https://cloudflare-dns.com/dns-query
  fallback-filter:
    geoip: true
    geoip-code: CN
    ipcidr:
      - 240.0.0.0/4

proxies:
  - name: "${NODE_NAME}"
    type: vless
    server: ${SERVER_IP}
    port: ${XRAY_PORT}
    uuid: "${XRAY_UUID}"
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: "${SNI}"
    reality-opts:
      public-key: "${PUB_KEY}"
      short-id: "${SHORT_ID}"
    client-fingerprint: chrome

proxy-groups:
  - name: "🚀 节点选择"
    type: select
    proxies:
      - "${NODE_NAME}"
      - "DIRECT"

  - name: "🤖 AI 服务"
    type: select
    proxies:
      - "${NODE_NAME}"

  - name: "🐟 漏网之鱼"
    type: select
    proxies:
      - "🚀 节点选择"
      - "DIRECT"

rules:
  # Local/private networks & VPS self-connection direct (avoids subscription refresh loops)
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
  - IP-CIDR,${SERVER_IP}/32,DIRECT,no-resolve

  # AI services pinned to single exit IP to avoid cross-ASN risk flags
  - DOMAIN-SUFFIX,openai.com,🤖 AI 服务
  - DOMAIN-SUFFIX,chatgpt.com,🤖 AI 服务
  - DOMAIN-SUFFIX,oaistatic.com,🤖 AI 服务
  - DOMAIN-SUFFIX,oaiusercontent.com,🤖 AI 服务
  - DOMAIN-SUFFIX,sora.com,🤖 AI 服务
  - DOMAIN-SUFFIX,anthropic.com,🤖 AI 服务
  - DOMAIN-SUFFIX,claude.ai,🤖 AI 服务
  - DOMAIN-SUFFIX,claude.com,🤖 AI 服务
  - DOMAIN-SUFFIX,claudeusercontent.com,🤖 AI 服务
  - DOMAIN-SUFFIX,antigravity.google,🤖 AI 服务
  - DOMAIN-SUFFIX,cloudcode-pa.googleapis.com,🤖 AI 服务
  - DOMAIN-SUFFIX,daily-cloudcode-pa.googleapis.com,🤖 AI 服务
  - DOMAIN-SUFFIX,aisandbox-pa.googleapis.com,🤖 AI 服务
  - DOMAIN-SUFFIX,generativelanguage.googleapis.com,🤖 AI 服务
  - DOMAIN-SUFFIX,alkalimakersuite-pa.clients6.google.com,🤖 AI 服务
  - DOMAIN-SUFFIX,gemini.google.com,🤖 AI 服务
  - DOMAIN-SUFFIX,aistudio.google.com,🤖 AI 服务
  - DOMAIN-SUFFIX,makersuite.google.com,🤖 AI 服务
  - DOMAIN-SUFFIX,notebooklm.google.com,🤖 AI 服务
  - DOMAIN-SUFFIX,deepmind.com,🤖 AI 服务
  - DOMAIN-SUFFIX,deepmind.google,🤖 AI 服务
  - DOMAIN-SUFFIX,jules.google.com,🤖 AI 服务
  - DOMAIN-SUFFIX,cursor.sh,🤖 AI 服务
  - DOMAIN-SUFFIX,cursor.com,🤖 AI 服务
  - DOMAIN-SUFFIX,copilot.github.com,🤖 AI 服务
  - DOMAIN-SUFFIX,githubcopilot.com,🤖 AI 服务
  - DOMAIN-SUFFIX,perplexity.ai,🤖 AI 服务
  - DOMAIN-SUFFIX,x.ai,🤖 AI 服务
  - DOMAIN-SUFFIX,grok.com,🤖 AI 服务
  - DOMAIN-SUFFIX,poe.com,🤖 AI 服务
  - DOMAIN-SUFFIX,github.com,🚀 节点选择
  - DOMAIN-SUFFIX,githubusercontent.com,🚀 节点选择
  - DOMAIN-SUFFIX,google.com,🚀 节点选择
  - DOMAIN-SUFFIX,googleapis.com,🚀 节点选择
  - DOMAIN-SUFFIX,gstatic.com,🚀 节点选择
  - DOMAIN-SUFFIX,youtube.com,🚀 节点选择
  - DOMAIN-SUFFIX,googlevideo.com,🚀 节点选择
  - DOMAIN-SUFFIX,x.com,🚀 节点选择
  - DOMAIN-SUFFIX,twitter.com,🚀 节点选择

  # Domestic websites, CDN telemetry & CN IPs direct
  - DOMAIN-SUFFIX,cn,DIRECT
  - DOMAIN-SUFFIX,baidu.com,DIRECT
  - DOMAIN-SUFFIX,bdstatic.com,DIRECT
  - DOMAIN-SUFFIX,qq.com,DIRECT
  - DOMAIN-SUFFIX,gtimg.com,DIRECT
  - DOMAIN-SUFFIX,weixin.qq.com,DIRECT
  - DOMAIN-SUFFIX,taobao.com,DIRECT
  - DOMAIN-SUFFIX,tmall.com,DIRECT
  - DOMAIN-SUFFIX,alicdn.com,DIRECT
  - DOMAIN-SUFFIX,aliyuncs.com,DIRECT
  - DOMAIN-SUFFIX,jd.com,DIRECT
  - DOMAIN-SUFFIX,bilibili.com,DIRECT
  - DOMAIN-SUFFIX,hdslb.com,DIRECT
  - DOMAIN-SUFFIX,biliapi.net,DIRECT
  - DOMAIN-SUFFIX,zhihu.com,DIRECT
  - DOMAIN-SUFFIX,douyin.com,DIRECT
  - DOMAIN-SUFFIX,douyincdn.com,DIRECT
  - DOMAIN-SUFFIX,douyinpic.com,DIRECT
  - DOMAIN-SUFFIX,douyinvod.com,DIRECT
  - DOMAIN-SUFFIX,zijieapi.com,DIRECT
  - DOMAIN-SUFFIX,bytegecko.com,DIRECT
  - DOMAIN-SUFFIX,bytedance.com,DIRECT
  - DOMAIN-SUFFIX,byteimg.com,DIRECT
  - DOMAIN-SUFFIX,bytescm.com,DIRECT
  - DOMAIN-SUFFIX,amemv.com,DIRECT
  - DOMAIN-SUFFIX,snssdk.com,DIRECT
  - DOMAIN-SUFFIX,pstatp.com,DIRECT
  - DOMAIN-SUFFIX,toutiao.com,DIRECT
  - DOMAIN-SUFFIX,weibo.com,DIRECT
  - DOMAIN-SUFFIX,sinaimg.cn,DIRECT
  - DOMAIN-SUFFIX,xiaohongshu.com,DIRECT
  - DOMAIN-SUFFIX,xhscdn.com,DIRECT
  - DOMAIN-SUFFIX,wps.com,DIRECT
  - DOMAIN-SUFFIX,163.com,DIRECT
  - DOMAIN-SUFFIX,126.com,DIRECT
  - DOMAIN-SUFFIX,alipay.com,DIRECT
  - DOMAIN-SUFFIX,meituan.com,DIRECT
  - DOMAIN-SUFFIX,feishu.cn,DIRECT
  - DOMAIN-SUFFIX,dingtalk.com,DIRECT
  - GEOIP,CN,DIRECT,no-resolve

  # Fallback
  - MATCH,🐟 漏网之鱼
EOF

  local total_bytes=$(( QUOTA_GB * 1024 * 1024 * 1024 ))
  local sub_token=""
  if [ "${ENABLE_SUB}" = "1" ]; then
    sub_token="$(openssl rand -hex 32)"
  fi

  local enc_name
  enc_name="$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "${NODE_NAME}")"
  VLESS_URI="vless://${XRAY_UUID}@${SERVER_IP}:${XRAY_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI}&fp=chrome&pbk=${PUB_KEY}&sid=${SHORT_ID}&type=tcp#${enc_name}"

  python3 - "${SERVER_IP}" "${XRAY_PORT}" "${SUB_PORT:-0}" "${PRIMARY_IFACE}" "${total_bytes}" "${EXPIRE_TS}" "${EXPIRE_DATE}" "${sub_token}" "${NODE_NAME}" "${ENABLE_SUB}" "${VLESS_URI}" <<'PY'
import json, sys
cfg = {
    "server_ip": sys.argv[1],
    "xray_port": int(sys.argv[2]),
    "bind_port": int(sys.argv[3]),
    "iface": sys.argv[4],
    "total_bytes": int(sys.argv[5]),
    "expire_ts": int(sys.argv[6]),
    "expire_date": sys.argv[7],
    "token": sys.argv[8],
    "node_name": sys.argv[9],
    "enable_sub": sys.argv[10] == "1",
    "vless_uri": sys.argv[11],
}
with open("/etc/clash-sub/config.json", "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
    f.write("\n")
PY

  SUB_URL=""
  if [ "${ENABLE_SUB}" = "1" ]; then
    info "Deploying lightweight Clash subscription server on TCP ${SUB_PORT}..."
    id -u clashsub >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin clashsub
    chown -R root:clashsub /etc/clash-sub
    chmod 640 /etc/clash-sub/config.json /etc/clash-sub/profile.yaml

    cat <<'PYEOF' > /usr/local/bin/clash-sub-server.py
#!/usr/bin/env python3
import datetime
import hmac
import http.server
import json
import os
import subprocess
import urllib.parse

CONFIG_FILE = "/etc/clash-sub/config.json"
YAML_FILE = "/etc/clash-sub/profile.yaml"


def load_config():
    with open(CONFIG_FILE, "r", encoding="utf-8") as f:
        return json.load(f)


def get_monthly_usage(iface_name):
    try:
        out = subprocess.check_output(
            ["vnstat", "-i", iface_name, "--json", "m"],
            timeout=5,
            text=True,
        )
        data = json.loads(out)
        now = datetime.datetime.now()
        for iface in data.get("interfaces", []):
            if iface.get("name") == iface_name:
                months = iface.get("traffic", {}).get("month", [])
                for m in months:
                    d = m.get("date", {})
                    if d.get("year") == now.year and d.get("month") == now.month:
                        return int(m.get("tx", 0)), int(m.get("rx", 0))
                if months:
                    last = months[-1]
                    return int(last.get("tx", 0)), int(last.get("rx", 0))
    except Exception:
        pass
    return 0, 0


class SubHandler(http.server.BaseHTTPRequestHandler):
    server_version = ""
    sys_version = ""

    def log_message(self, format, *args):
        # Do not log requests (protects secret token and small VPS disks)
        pass

    def _serve(self, send_body: bool):
        cfg = load_config()
        expected_path = "/sub/" + cfg["token"]
        path = self.path.split("?", 1)[0]
        if not hmac.compare_digest(path, expected_path):
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        with open(YAML_FILE, "rb") as f:
            body = f.read()

        tx, rx = get_monthly_usage(cfg["iface"])
        parts = [
            f"upload={tx}",
            f"download={rx}",
            f"total={cfg['total_bytes']}",
        ]
        if cfg.get("expire_ts", 0) > 0:
            parts.append(f"expire={cfg['expire_ts']}")
        userinfo = "; ".join(parts)

        safe_name = urllib.parse.quote(cfg.get("node_name", "VPS-REALITY")) + ".yaml"

        self.send_response(200)
        self.send_header("Content-Type", "text/yaml; charset=utf-8")
        self.send_header("Content-Disposition", f'attachment; filename="{safe_name}"; filename*=UTF-8\'\'{safe_name}')
        self.send_header("Subscription-Userinfo", userinfo)
        self.send_header("Profile-Update-Interval", "6")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if send_body:
            self.wfile.write(body)

    def do_GET(self):
        self._serve(send_body=True)

    def do_HEAD(self):
        self._serve(send_body=False)


if __name__ == "__main__":
    cfg = load_config()
    httpd = http.server.ThreadingHTTPServer(("0.0.0.0", int(cfg["bind_port"])), SubHandler)
    httpd.serve_forever()
PYEOF
    chmod 755 /usr/local/bin/clash-sub-server.py

    cat <<'EOF' > /etc/systemd/system/clash-sub.service
[Unit]
Description=Lightweight Clash Subscription & vnstat Traffic Endpoint
After=network.target vnstat.service

[Service]
User=clashsub
Group=clashsub
NoNewPrivileges=true
ProtectSystem=strict
PrivateTmp=true
ExecStart=/usr/bin/python3 /usr/local/bin/clash-sub-server.py
Restart=on-failure
RestartSec=3s

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable --now clash-sub >/dev/null 2>&1
    systemctl restart clash-sub
    sleep 1
    systemctl is-active --quiet clash-sub || err "clash-sub service failed to start."
    SUB_URL="http://${SERVER_IP}:${SUB_PORT}/sub/${sub_token}"
    ok "Subscription server active on TCP ${SUB_PORT}."
  fi
}

install_cli() {
  cat <<'EOF' > /usr/local/bin/vps-ctl
#!/usr/bin/env bash
set -euo pipefail

CFG="/etc/clash-sub/config.json"

cmd_info() {
  [ -r "${CFG}" ] || { echo "Config not found: ${CFG}" >&2; exit 1; }
  python3 - <<'PY'
import json
with open("/etc/clash-sub/config.json", "r", encoding="utf-8") as f:
    c = json.load(f)
print(f"Node Name : {c['node_name']}")
print(f"Server    : {c['server_ip']}:{c['xray_port']}")
print(f"Quota     : {c['total_bytes'] // (1024**3)} GB / month (iface: {c['iface']})")
if c.get("expire_date"):
    print(f"Expire    : {c['expire_date']}")
print(f"YAML Path : /etc/clash-sub/profile.yaml")
if c.get("enable_sub") and c.get("token"):
    print(f"Clash Sub : http://{c['server_ip']}:{c['bind_port']}/sub/{c['token']}")
print(f"VLESS URI : {c['vless_uri']}")
PY
}

cmd_status() {
  for svc in xray clash-sub fail2ban vnstat; do
    if systemctl list-unit-files "${svc}.service" >/dev/null 2>&1; then
      printf "%-12s : %s\n" "${svc}" "$(systemctl is-active "${svc}" 2>/dev/null || echo inactive)"
    fi
  done
  echo "--- Memory ---"
  free -h
  echo "--- Disk ---"
  df -h /
  echo "--- BBR ---"
  sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true
}

cmd_traffic() {
  local iface="eth0"
  if [ -r "${CFG}" ]; then
    iface="$(python3 -c 'import json; print(json.load(open("/etc/clash-sub/config.json"))["iface"])')"
  fi
  vnstat -i "${iface}" -m
  echo
  vnstat -i "${iface}" -d
}

cmd_rotate_token() {
  [ "$(id -u)" -eq 0 ] || { echo "Run as root." >&2; exit 1; }
  [ -r "${CFG}" ] || { echo "Config not found: ${CFG}" >&2; exit 1; }
  local new_token
  new_token="$(openssl rand -hex 32)"
  python3 - "${new_token}" <<'PY'
import json, sys
p = "/etc/clash-sub/config.json"
with open(p, "r", encoding="utf-8") as f:
    c = json.load(f)
c["token"] = sys.argv[1]
with open(p, "w", encoding="utf-8") as f:
    json.dump(c, f, indent=2)
    f.write("\n")
PY
  chown root:clashsub "${CFG}" 2>/dev/null || true
  chmod 640 "${CFG}"
  systemctl restart clash-sub 2>/dev/null || true
  echo "Token rotated. New subscription info:"
  cmd_info
}

cmd_uninstall() {
  [ "$(id -u)" -eq 0 ] || { echo "Run as root." >&2; exit 1; }
  read -r -p "Remove xray, clash-sub, /etc/clash-sub, and vps-ctl? [y/N]: " ans
  case "${ans:-N}" in
    y|Y|yes|YES)
      systemctl disable --now clash-sub 2>/dev/null || true
      systemctl disable --now xray 2>/dev/null || true
      rm -f /etc/systemd/system/clash-sub.service /etc/systemd/system/xray.service
      rm -f /usr/local/bin/clash-sub-server.py /usr/local/bin/xray /usr/local/bin/vps-ctl
      rm -rf /usr/local/etc/xray /usr/local/share/xray /etc/clash-sub
      systemctl daemon-reload
      echo "Uninstalled Xray and Clash subscription services. (UFW/Swap/BBR/vnstat left intact.)"
      ;;
    *)
      echo "Cancelled."
      ;;
  esac
}

case "${1:-info}" in
  info)         cmd_info ;;
  status)       cmd_status ;;
  traffic)      cmd_traffic ;;
  rotate-token) cmd_rotate_token ;;
  uninstall)    cmd_uninstall ;;
  *)
    echo "Usage: vps-ctl {info|status|traffic|rotate-token|uninstall}"
    exit 1
    ;;
esac
EOF
  chmod 755 /usr/local/bin/vps-ctl
}

print_summary() {
  apt-get clean >/dev/null 2>&1 || true
  echo
  printf "${GREEN}================================================================${NC}\n"
  printf "${GREEN}  Deployment Complete! (vps-reality-oneclick)${NC}\n"
  printf "${GREEN}================================================================${NC}\n"
  echo
  printf "  Node Name      : %s\n" "${NODE_NAME}"
  printf "  Server         : %s:%s\n" "${SERVER_IP}" "${XRAY_PORT}"
  printf "  REALITY SNI    : %s\n" "${SNI}"
  printf "  Monthly Quota  : %s GB (iface: %s)\n" "${QUOTA_GB}" "${PRIMARY_IFACE}"
  [ -n "${EXPIRE_DATE}" ] && printf "  Expiry Date    : %s\n" "${EXPIRE_DATE}"
  printf "  SSH Ports Open : %s%s\n" "${SSH_PORTS}" "${NEW_SSH_PORT:+ ${NEW_SSH_PORT}}"
  echo
  if [ -n "${SUB_URL}" ]; then
    printf "${CYAN}  [Clash Verge Remote Subscription URL]${NC}\n"
    printf "  %s\n\n" "${SUB_URL}"
    printf "  Import: Clash Verge -> Subscriptions -> New -> Type: Remote -> Paste URL -> Save\n\n"
  fi
  printf "${CYAN}  [Mobile / Other Clients (VLESS URI)]${NC}\n"
  printf "  %s\n\n" "${VLESS_URI}"
  printf "${CYAN}  [Local YAML File on VPS]${NC}\n"
  printf "  /etc/clash-sub/profile.yaml\n\n"
  printf "${CYAN}  [Management Commands]${NC}\n"
  printf "  vps-ctl info          # Show subscription URL & VLESS link\n"
  printf "  vps-ctl status        # Check services, RAM, disk, and BBR\n"
  printf "  vps-ctl traffic       # View monthly & daily vnstat usage\n"
  printf "  vps-ctl rotate-token  # Regenerate secret subscription URL\n"
  printf "  vps-ctl uninstall     # Remove Xray and subscription server\n"
  echo
  printf "${YELLOW}  Keep your subscription URL and VLESS URI private!${NC}\n"
  printf "${GREEN}================================================================${NC}\n"
}

main() {
  parse_args "$@"
  preflight
  interactive_prompts
  validate_inputs
  install_base_system
  configure_security
  install_xray
  write_clash_profile_and_sub
  install_cli
  print_summary
}

main "$@"
