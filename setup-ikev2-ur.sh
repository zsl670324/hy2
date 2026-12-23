#!/usr/bin/env bash
# IKEv2 (strongSwan) + URnetwork HTTPS proxy chain installer
# Phone -> IKEv2 (this server) -> sing-box redirect -> URnetwork exit (US/UK residential pool)
#
# Fresh install:
#   bash setup-ikev2-ur.sh --domain vpn.example.com --ur-proxy 'https://TOKEN.edge.bringyour.com:7155'
# Existing IKEv2 (keep accounts/certs, only add UR chain):
#   bash setup-ikev2-ur.sh --ur-proxy 'https://TOKEN...' --chain-only
# Refresh exit: delete/recreate proxy at ur.io/app/proxies (US or UK), rerun with new URL --chain-only
set -euo pipefail
DOMAIN=""; UR=""; USERNAME="huxiao"; PASSWORD=""; CHAIN_ONLY=0; POOL="10.49.0.0/24"
while [ $# -gt 0 ]; do case "$1" in
  --domain) DOMAIN="$2"; shift 2;;
  --ur-proxy) UR="$2"; shift 2;;
  --user) USERNAME="$2"; shift 2;;
  --pass) PASSWORD="$2"; shift 2;;
  --pool) POOL="$2"; shift 2;;
  --chain-only) CHAIN_ONLY=1; shift;;
  *) echo "unknown arg $1"; exit 1;;
esac; done
[ -n "$UR" ] || { echo "need --ur-proxy 'https://TOKEN.edge.bringyour.com:7155' (copy at ur.io/app/proxies)"; exit 1; }
[ "$CHAIN_ONLY" = 1 ] || [ -n "$DOMAIN" ] || { echo "need --domain, or --chain-only if IKEv2 already installed"; exit 1; }
export DEBIAN_FRONTEND=noninteractive

# detect existing IKEv2 client pool
if [ "$CHAIN_ONLY" = 1 ]; then
  DETECTED=$(grep -rhoE 'rightsourceip=[0-9./]+' /etc/ipsec.conf /etc/swanctl/ 2>/dev/null | head -1 | cut -d= -f2 || true)
  [ -n "${DETECTED:-}" ] && POOL="$DETECTED"
  echo "IKEv2 client pool: $POOL"
fi

apt-get update -y
apt-get install -y curl jq iptables nftables
[ "$CHAIN_ONLY" = 1 ] || apt-get install -y strongswan strongswan-pki libcharon-extra-plugins

# ---------- sing-box ----------
if ! command -v sing-box >/dev/null; then
  SB_VER=$(curl -fsSL https://api.github.com/repos/SagerNet/sing-box/releases/latest | jq -r .tag_name | sed 's/^v//')
  curl -fsSL "https://github.com/SagerNet/sing-box/releases/download/v${SB_VER}/sing-box-${SB_VER}-linux-amd64.tar.gz" -o /tmp/sb.tgz
  tar -xzf /tmp/sb.tgz -C /tmp && install -m755 /tmp/sing-box-*/sing-box /usr/local/bin/sing-box
fi
UR_HOST=$(echo "$UR" | sed -E 's#https://([^@]*@)?([^:/]+).*#\2#')
UR_PORT=$(echo "$UR" | sed -E 's#.*:([0-9]+)/?$#\1#')
mkdir -p /etc/sing-box
cat > /etc/sing-box/config.json <<JSON
{
  "log": {"level": "info"},
  "inbounds": [{"type": "redirect", "tag": "redirect-in", "listen": "0.0.0.0", "listen_port": 7895}],
  "outbounds": [
    {"type": "http", "tag": "ur", "server": "$UR_HOST", "server_port": $UR_PORT, "tls": {"enabled": true, "server_name": "$UR_HOST"}},
    {"type": "direct", "tag": "direct"}
  ],
  "route": {"final": "ur"}
}
JSON
chmod 600 /etc/sing-box/config.json
cat > /etc/systemd/system/sing-box.service <<'UNIT'
[Unit]
Description=sing-box (URnetwork chain)
After=network.target
[Service]
ExecStart=/usr/local/bin/sing-box run -c /etc/sing-box/config.json
Restart=on-failure
[Install]
WantedBy=multi-user.target
UNIT

# ---------- forwarding rules (persisted via ur-chain.service) ----------
cat > /usr/local/bin/ur-chain.sh <<EOS
#!/usr/bin/env bash
set -e
POOL="$POOL"
sysctl -w net.ipv4.ip_forward=1 >/dev/null
# nftables INPUT drop would kill redirected traffic to sing-box: allow it
nft list table inet filter >/dev/null 2>&1 && \\
  nft add rule inet filter input ip saddr \$POOL tcp dport 7895 accept 2>/dev/null || true
iptables -t nat -C PREROUTING -s \$POOL -p tcp -j REDIRECT --to-ports 7895 2>/dev/null || \\
  iptables -t nat -A PREROUTING -s \$POOL -p tcp -j REDIRECT --to-ports 7895
iptables -t nat -C POSTROUTING -s \$POOL -j MASQUERADE 2>/dev/null || \\
  iptables -t nat -A POSTROUTING -s \$POOL -j MASQUERADE
iptables -C FORWARD -s \$POOL -j ACCEPT 2>/dev/null || iptables -A FORWARD -s \$POOL -j ACCEPT
iptables -C FORWARD -d \$POOL -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \\
  iptables -A FORWARD -d \$POOL -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
EOS
chmod +x /usr/local/bin/ur-chain.sh
cat > /etc/systemd/system/ur-chain.service <<'UNIT'
[Unit]
Description=URnetwork chain forwarding rules
After=network.target sing-box.service
[Service]
Type=oneshot
ExecStart=/usr/local/bin/ur-chain.sh
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
UNIT
grep -q ip_forward /etc/sysctl.conf || echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
systemctl daemon-reload
systemctl enable --now sing-box ur-chain
/usr/local/bin/ur-chain.sh

# ---------- IKEv2 fresh install ----------
if [ "$CHAIN_ONLY" = 0 ]; then
  [ -n "$PASSWORD" ] || PASSWORD=$(openssl rand -base64 18 | tr -d '/+=' | head -c 20)
  mkdir -p /etc/ipsec.d/{private,certs,cacerts}
  if [ -f "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" ]; then
    cp "/etc/letsencrypt/live/$DOMAIN/privkey.pem" /etc/ipsec.d/private/server.key
    cp "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" /etc/ipsec.d/certs/server.crt
  else
    ipsec pki --gen --type rsa --size 4096 --outform pem > /etc/ipsec.d/private/ca.key
    ipsec pki --self --ca --lifetime 3650 --in /etc/ipsec.d/private/ca.key --dn "CN=VPN CA" --outform pem > /etc/ipsec.d/cacerts/ca.crt
    ipsec pki --gen --type rsa --size 4096 --outform pem > /etc/ipsec.d/private/server.key
    ipsec pki --pub --in /etc/ipsec.d/private/server.key | ipsec pki --issue --lifetime 1825 \
      --cacert /etc/ipsec.d/cacerts/ca.crt --cakey /etc/ipsec.d/private/ca.key \
      --dn "CN=$DOMAIN" --san "$DOMAIN" --flag serverAuth --flag ikeIntermediate --outform pem > /etc/ipsec.d/certs/server.crt
  fi
  chmod 600 /etc/ipsec.d/private/*
  cat > /etc/ipsec.conf <<CONF
config setup
    charondebug="ike 1, knl 1, cfg 0"
    uniqueids=no
conn ikev2-vpn
    auto=add
    compress=no
    type=tunnel
    keyexchange=ikev2
    fragmentation=yes
    forceencaps=yes
    dpdaction=clear
    dpddelay=300s
    rekey=no
    left=%any
    leftid=@$DOMAIN
    leftcert=server.crt
    leftsendcert=always
    leftsubnet=0.0.0.0/0
    right=%any
    rightid=%any
    rightauth=eap-mschapv2
    rightsourceip=$POOL
    rightdns=1.1.1.1,8.8.8.8
    rightsendcert=never
    eap_identity=%identity
    ike=chacha20poly1305-sha512-curve25519-prfsha512,aes256gcm16-sha384-prfsha384-ecp384,aes256-sha1-modp1024,aes128-sha1-modp1024,3des-sha1-modp1024!
    esp=chacha20poly1305-sha512,aes256gcm16-ecp384,aes256-sha1,aes128-sha1,3des-sha1!
CONF
  printf ': RSA "server.key"\n%s : EAP "%s"\n' "$USERNAME" "$PASSWORD" > /etc/ipsec.secrets
  chmod 600 /etc/ipsec.secrets
  systemctl enable --now strongswan-starter 2>/dev/null || ipsec restart
fi

sleep 2
echo "=================================="
echo "Exit test via UR proxy:"
curl -s -x "$UR" https://ipinfo.io/json || echo "proxy test failed"
echo
[ "$CHAIN_ONLY" = 0 ] && echo "IKEv2 server: $DOMAIN  user: $USERNAME  pass: $PASSWORD"
echo "Connect IKEv2 on phone, open ip.sb to verify exit IP."
echo "Note: TCP chained via UR; UDP (incl. DNS) NAT direct. Firewall must allow UDP 500/4500."
