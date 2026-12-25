#!/usr/bin/env bash
# ============================================================
# Hysteria2 + VLESS Reality 一键安装脚本（Ubuntu/Debian, root+systemd）
#
# 功能：
#   - Hysteria2 (UDP 443, salamander obfs) + VLESS Reality (TCP 443) 双协议共存
#   - 有域名：acme.sh 申请 Let's Encrypt 证书（HTTP-01，需 80 端口可达），自动续期
#   - 无域名：hy2 自签证书 + pinSHA256 指纹锁定
#   - BBR + fq 拥塞控制、TCP/UDP 缓冲区优化
#   - 自动 Swap（内存 <2G 时建 1G，可自定义）
#   - ufw 防火墙放行、时区设置、IPv4/IPv6 双栈监听
#   - 客户端链接保存到 /root/proxy-links.txt (600)
#
# 用法：
#   sudo bash setup-hy2-vless.sh                      # 无域名，自签证书
#   sudo bash setup-hy2-vless.sh --domain example.com --email you@example.com
#   sudo bash setup-hy2-vless.sh --domain example.com --sni www.microsoft.com --swap 2G
#
# 参数：
#   --domain <域名>     hy2 证书域名（需解析到本机公网 IP）
#   --email <邮箱>      Let's Encrypt 注册邮箱（有域名时必填）
#   --ip <公网IP>       手动指定公网 IP（默认自动探测）
#   --sni <域名>        Reality 借用 SNI（默认 www.microsoft.com）
#   --hy2-port <端口>   hy2 UDP 端口（默认 443）
#   --vless-port <端口> VLESS TCP 端口（默认 443）
#   --swap <大小>       Swap 大小如 1G/2G，0 关闭（默认自动）
#   --no-bbr            不启用 BBR
# ============================================================
set -euo pipefail

DOMAIN="" EMAIL="" PUBLIC_IP="" SNI="www.microsoft.com"
HY2_PORT=443 VLESS_PORT=443 SWAP_SIZE="auto" ENABLE_BBR=1

while [ $# -gt 0 ]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2 ;;
    --email) EMAIL="$2"; shift 2 ;;
    --ip) PUBLIC_IP="$2"; shift 2 ;;
    --sni) SNI="$2"; shift 2 ;;
    --hy2-port) HY2_PORT="$2"; shift 2 ;;
    --vless-port) VLESS_PORT="$2"; shift 2 ;;
    --swap) SWAP_SIZE="$2"; shift 2 ;;
    --no-bbr) ENABLE_BBR=0; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "未知参数: $1" >&2; exit 1 ;;
  esac
done

[ "$(id -u)" -eq 0 ] || { echo "请用 root 运行: sudo bash $0" >&2; exit 1; }
command -v systemctl >/dev/null || { echo "需要 systemd 环境" >&2; exit 1; }
if [ -n "$DOMAIN" ] && [ -z "$EMAIL" ]; then
  echo "有域名时必须提供 --email 用于 Let's Encrypt" >&2; exit 1
fi

log() { echo -e "\n\033[1;32m==> $*\033[0m"; }

# ---------- 基础环境 ----------
log "安装基础软件包"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y curl ca-certificates openssl unzip socat cron dnsutils iproute2

timedatectl set-timezone Asia/Shanghai 2>/dev/null || true

if [ -z "$PUBLIC_IP" ]; then
  PUBLIC_IP="$(curl -fsSL https://api.ipify.org || curl -fsSL https://ifconfig.me || true)"
fi
[ -n "$PUBLIC_IP" ] || { echo "无法探测公网 IP，请用 --ip 指定" >&2; exit 1; }
PUBLIC_IPV6="$(curl -fsSL -6 https://api64.ipify.org 2>/dev/null || true)"
echo "公网 IPv4: $PUBLIC_IP  IPv6: ${PUBLIC_IPV6:-无}  域名: ${DOMAIN:-无(自签)}  SNI: $SNI"

# ---------- Swap ----------
setup_swap() {
  local size="$1"
  if swapon --show | grep -q .; then echo "已有 Swap，跳过"; return; fi
  if [ -f /swapfile ]; then echo "/swapfile 已存在，跳过"; return; fi
  log "创建 Swap: $size"
  fallocate -l "$size" /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=$(( ${size%G} * 1024 )) status=none
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  sysctl -w vm.swappiness=10 >/dev/null
  echo 'vm.swappiness=10' > /etc/sysctl.d/99-swap.conf
}
if [ "$SWAP_SIZE" = "auto" ]; then
  MEM_MB=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
  if [ "$MEM_MB" -lt 2048 ]; then setup_swap 1G; else echo "内存 ${MEM_MB}MB，跳过 Swap"; fi
elif [ "$SWAP_SIZE" != "0" ]; then
  setup_swap "$SWAP_SIZE"
fi

# ---------- BBR + 网络优化 ----------
if [ "$ENABLE_BBR" = "1" ]; then
  log "启用 BBR + fq"
  modprobe tcp_bbr 2>/dev/null || true
  cat > /etc/sysctl.d/99-bbr.conf <<'EOF'
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
net.ipv4.tcp_fastopen=3
net.ipv4.tcp_mtu_probing=1
net.core.rmem_max=67108864
net.core.wmem_max=67108864
net.ipv4.tcp_rmem=4096 87380 67108864
net.ipv4.tcp_wmem=4096 65536 67108864
net.ipv4.udp_rmem_min=8192
net.ipv4.udp_wmem_min=8192
net.ipv4.tcp_slow_start_after_idle=0
net.ipv4.tcp_notsent_lowat=16384
fs.file-max=1048576
EOF
  sysctl --system >/dev/null 2>&1 || sysctl -p /etc/sysctl.d/99-bbr.conf
  echo "拥塞控制: $(sysctl -n net.ipv4.tcp_congestion_control)  队列: $(sysctl -n net.core.default_qdisc)"
  # 文件句柄上限
  cat > /etc/security/limits.d/99-proxy.conf <<'EOF'
* soft nofile 1048576
* hard nofile 1048576
EOF
fi

# ---------- 证书（hy2 用） ----------
CERT_FILE="" KEY_FILE="" PIN_SHA256=""
if [ -n "$DOMAIN" ]; then
  log "为 $DOMAIN 申请 Let's Encrypt 证书 (acme.sh HTTP-01)"
  # 校验解析
  RESOLVED="$(dig +short A "$DOMAIN" | tail -n1 || true)"
  if [ "$RESOLVED" != "$PUBLIC_IP" ]; then
    echo "警告: $DOMAIN 解析为 ${RESOLVED:-空}，与公网 IP $PUBLIC_IP 不一致，证书申请可能失败" >&2
  fi
  if [ ! -x "$HOME/.acme.sh/acme.sh" ]; then
    curl -fsSL https://get.acme.sh | sh -s email="$EMAIL"
  fi
  ACME="$HOME/.acme.sh/acme.sh"
  "$ACME" --set-default-ca --server letsencrypt
  # 80 端口临时放行
  if command -v ufw >/dev/null && ufw status | grep -qi "Status: active"; then ufw allow 80/tcp; fi
  "$ACME" --issue --standalone -d "$DOMAIN" --keylength ec-384 || {
    echo "证书申请失败：检查域名解析与 80 端口（云厂商安全组）" >&2; exit 1; }
  install -d /etc/hysteria
  "$ACME" --install-cert -d "$DOMAIN" --ecc \
    --fullchain-file /etc/hysteria/server.crt \
    --key-file /etc/hysteria/server.key \
    --reloadcmd "systemctl restart hysteria-server.service 2>/dev/null || true"
  CERT_FILE=/etc/hysteria/server.crt KEY_FILE=/etc/hysteria/server.key
else
  log "无域名：hy2 使用自签证书 + 指纹锁定"
  install -d /etc/hysteria
  if [ ! -f /etc/hysteria/server.crt ]; then
    openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
      -days 3650 -subj "/CN=$PUBLIC_IP" \
      -addext "subjectAltName=IP:$PUBLIC_IP" \
      -keyout /etc/hysteria/server.key -out /etc/hysteria/server.crt 2>/dev/null
  fi
  CERT_FILE=/etc/hysteria/server.crt KEY_FILE=/etc/hysteria/server.key
  PIN_SHA256="$(openssl x509 -in "$CERT_FILE" -noout -fingerprint -sha256 | sed 's/.*=//;s/://g' | tr 'A-F' 'a-f')"
fi

# ---------- Hysteria2 ----------
log "安装 Hysteria2"
bash <(curl -fsSL https://get.hy2.sh/)
hysteria version

AUTH_PASSWORD="$(openssl rand -hex 16)"
OBFS_PASSWORD="$(openssl rand -hex 16)"
[ -f /etc/hysteria/config.yaml ] && cp -p /etc/hysteria/config.yaml "/etc/hysteria/config.yaml.bak-$(date +%Y%m%d-%H%M%S)"

cat > /etc/hysteria/config.yaml <<EOF
listen: :${HY2_PORT}

tls:
  cert: ${CERT_FILE}
  key: ${KEY_FILE}
  sniGuard: disable

auth:
  type: password
  password: ${AUTH_PASSWORD}

obfs:
  type: salamander
  salamander:
    password: ${OBFS_PASSWORD}

masquerade:
  type: proxy
  proxy:
    url: https://www.wikipedia.org/
    rewriteHost: true

bandwidth:
  up: 200 mbps
  down: 200 mbps

ignoreClientBandwidth: false
EOF
chown -R hysteria:hysteria /etc/hysteria
chmod 640 /etc/hysteria/config.yaml "$KEY_FILE"

# ---------- VLESS Reality ----------
log "安装 Xray (VLESS Reality)"
bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
xray version

UUID="$(xray uuid)"
KEYS="$(xray x25519)"
PRIVATE_KEY="$(printf '%s\n' "$KEYS" | awk -F': ' 'tolower($1) ~ /private/ {print $2; exit}')"
PUBLIC_KEY="$(printf '%s\n' "$KEYS" | awk -F': ' 'tolower($1) ~ /public|password/ {print $2; exit}')"
SHORT_ID="$(openssl rand -hex 8)"
[ -n "$PRIVATE_KEY" ] && [ -n "$PUBLIC_KEY" ] || { echo "x25519 解析失败" >&2; exit 1; }

install -d /usr/local/etc/xray
[ -f /usr/local/etc/xray/config.json ] && cp -p /usr/local/etc/xray/config.json "/usr/local/etc/xray/config.json.bak-$(date +%Y%m%d-%H%M%S)"

cat > /usr/local/etc/xray/config.json <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${VLESS_PORT},
      "protocol": "vless",
      "settings": {
        "clients": [{ "id": "${UUID}", "flow": "xtls-rprx-vision" }],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${SNI}:443",
          "xver": 0,
          "serverNames": ["${SNI}"],
          "privateKey": "${PRIVATE_KEY}",
          "shortIds": ["${SHORT_ID}"]
        }
      },
      "sniffing": { "enabled": true, "destOverride": ["http", "tls", "quic"] }
    }
  ],
  "outbounds": [
    { "protocol": "freedom", "tag": "direct" },
    { "protocol": "blackhole", "tag": "block" }
  ]
}
EOF
if id xray >/dev/null 2>&1; then
  chown root:xray /usr/local/etc/xray/config.json; chmod 640 /usr/local/etc/xray/config.json
else
  chmod 600 /usr/local/etc/xray/config.json
fi
xray run -test -c /usr/local/etc/xray/config.json

# ---------- 防火墙 ----------
if command -v ufw >/dev/null && ufw status | grep -qi "Status: active"; then
  log "ufw 放行端口"
  ufw allow "${HY2_PORT}/udp"
  ufw allow "${VLESS_PORT}/tcp"
  ufw allow OpenSSH || ufw allow 22/tcp
fi

# ---------- 启动服务 ----------
log "启动服务"
systemctl enable hysteria-server.service xray
systemctl restart hysteria-server.service
systemctl restart xray
sleep 2
systemctl --no-pager is-active hysteria-server.service xray
ss -tulnp | grep -E ":(${HY2_PORT}|${VLESS_PORT})\b" || true

# ---------- 输出链接 ----------
HY2_HOST="${DOMAIN:-$PUBLIC_IP}"
if [ -n "$DOMAIN" ]; then
  HY2_LINK="hysteria2://${AUTH_PASSWORD}@${HY2_HOST}:${HY2_PORT}/?sni=${DOMAIN}&obfs=salamander&obfs-password=${OBFS_PASSWORD}#hy2-${HY2_HOST}"
else
  HY2_LINK="hysteria2://${AUTH_PASSWORD}@${HY2_HOST}:${HY2_PORT}/?sni=${PUBLIC_IP}&insecure=1&pinSHA256=${PIN_SHA256}&obfs=salamander&obfs-password=${OBFS_PASSWORD}#hy2-${HY2_HOST}"
fi
VLESS_LINK="vless://${UUID}@${PUBLIC_IP}:${VLESS_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp#vless-reality-${PUBLIC_IP}"

umask 077
cat > /root/proxy-links.txt <<EOF
# 生成时间: $(date '+%F %T %Z')  服务器: ${PUBLIC_IP}
HY2:   ${HY2_LINK}
VLESS: ${VLESS_LINK}
EOF
chmod 600 /root/proxy-links.txt

echo
echo "=================== 客户端链接（已保存 /root/proxy-links.txt）==================="
echo "HY2:   $HY2_LINK"
echo "VLESS: $VLESS_LINK"
echo "================================================================================"
echo "提醒：云厂商安全组需放行 UDP ${HY2_PORT} + TCP ${VLESS_PORT}${DOMAIN:+ + TCP 80(证书续期)}。"
echo "链接含密钥，请勿外传。证书续期由 acme.sh cron 自动完成并重启 hy2。"
