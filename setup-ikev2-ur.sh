#!/usr/bin/env bash
# IKEv2 (strongSwan) + URnetwork HTTPS proxy chain
# Usage: bash setup-ikev2-ur.sh --domain xjp.example.com --ur-proxy 'https://TOKEN.edge.bringyour.com:7155' [--user huxiao] [--pass 'yourpass']
set -euo pipefail
DOMAIN=""; UR=""; USERNAME="huxiao"; PASSWORD=""
while [ $# -gt 0 ]; do case "$1" in
  --domain) DOMAIN="$2"; shift 2;;
  --ur-proxy) UR="$2"; shift 2;;
  --user) USERNAME="$2"; shift 2;;
  --pass) PASSWORD="$2"; shift 2;;
  *) echo "unknown arg $1"; exit 1;;
esac; done
[ -n "$DOMAIN" ] && [ -n "$UR" ] || { echo "need --domain and --ur-proxy"; exit 1; }
[ -n "$PASSWORD" ] || PASSWORD=$(openssl rand -base64 18 | tr -d '/+=' | head -c 20)
export DEBIAN_FRONTEND=noninteractive
apt-get update -y && apt-get install -y strongswan strongswan-pki libcharon-extra-plugins curl jq iptables-persistent

# sing-box
if ! command -v sing-box >/dev/null; then
  SB_VER=$(curl -fsSL https://api.github.com/repos/SagerNet/sing-box/releases/latest | jq -r .tag_name | sed 's/^v//')
  curl -fsSL "https://github.com/SagerNet/sing-box/releases/download/v${SB_VER}/sing-box-${SB_VER}-linux-amd64.tar.gz" -o /tmp/sb.tgz
  tar -xzf /tmp/sb.tgz -C /tmp && install -m755 /tmp/sing-box-*/sing-box /usr/local/bin/sing-box
fi

# parse UR proxy url https://token.host:port
UR_HOST=$(echo "$UR" | sed -E 's#https://([^@]*@)?([^:/]+).*#\2#')
UR_PORT=$(echo "$UR" | sed -E 's#.*:([0-9]+)/?$#\1#')
UR_TOKEN=$(echo "$UR" | sed -E 's#https://([^.]+)\..*#\1#')
echo "UR host=$UR_HOST port=$UR_PORT"

mkdir -p /etc/sing-box
cat > /etc/sing-box/config.json <<JSON
{
  "log": {"level": "info"},
  "inbounds": [{"type": "tproxy", "tag": "tproxy-in", "listen": "127.0.0.1", "listen_port": 7895, "network": "tcp"}],
  "outbounds": [
    {"type": "http", "tag": "ur", "server": "$UR_HOST", "server_port": $UR_PORT, "username": "$UR_TOKEN", "password": "x", "tls": {"enabled": true, "server_name": "$UR_HOST"}},
    {"type": "direct", "tag": "direct"}
  ],
  "route": {"final": "ur"}
}
JSON
# NOTE: UR HTTPS proxy auth is via token subdomain; if your proxy URL format differs,
# adjust outbound server/username to match ur.io/app/proxies Copy URL.

cat > /etc/systemd/system/sing-box.service <<'UNIT'
[Unit]
Description=sing-box
After=network.target
[Service]
ExecStart=/usr/local/bin/sing-box run -c /etc/sing-box/config.json
Restart=on-failure
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload && systemctl enable --now sing-box

# policy routing: IKEv2 client subnet 10.10.10.0/24 -> tproxy
sysctl -w net.ipv4.ip_forward=1
grep -q ip_forward /etc/sysctl.conf || echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
ip rule del fwmark 1 table 100 2>/dev/null || true
ip rule add fwmark 1 table 100
ip route replace local 0.0.0.0/0 dev lo table 100
iptables -t mangle -C PREROUTING -s 10.10.10.0/24 -p tcp -j TPROXY --on-port 7895 --tproxy-mark 1 2>/dev/null || \
iptables -t mangle -A PREROUTING -s 10.10.10.0/24 -p tcp -j TPROXY --on-port 7895 --tproxy-mark 1
iptables -t nat -C POSTROUTING -s 10.10.10.0/24 -j MASQUERADE 2>/dev/null || \
iptables -t nat -A POSTROUTING -s 10.10.10.0/24 -j MASQUERADE
netfilter-persistent save || true

# strongSwan IKEv2 EAP-MSCHAPv2 with Let's Encrypt cert if present, else self-signed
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
    rightsourceip=10.10.10.0/24
    rightdns=1.1.1.1,8.8.8.8
    rightsendcert=never
    eap_identity=%identity
    ike=chacha20poly1305-sha512-curve25519-prfsha512,aes256gcm16-sha384-prfsha384-ecp384,aes256-sha1-modp1024,aes128-sha1-modp1024,3des-sha1-modp1024!
    esp=chacha20poly1305-sha512,aes256gcm16-ecp384,aes256-sha1,aes128-sha1,3des-sha1!
CONF
cat > /etc/ipsec.secrets <<SEC
: RSA "server.key"
$USERNAME : EAP "$PASSWORD"
SEC
chmod 600 /etc/ipsec.secrets
ufw allow 500/udp 2>/dev/null || true; ufw allow 4500/udp 2>/dev/null || true
systemctl enable --now strongswan-starter 2>/dev/null || systemctl restart ipsec || ipsec restart
sleep 2; ipsec statusall | head -20 || true
echo "=================================="
echo "IKEv2 server: $DOMAIN"
echo "Username: $USERNAME"
echo "Password: $PASSWORD"
echo "Exit: URnetwork HTTPS proxy ($UR_HOST)"
echo "Test: connect IKEv2, open ip.sb - should show UR exit IP"
echo "UDP note: only TCP is chained via UR; UDP goes direct NAT"
