#!/usr/bin/env bash
# 在 Altare 服务器上把测速站(8080)替换为私有网盘
set -e
mkdir -p /opt/netdisk/public /opt/netdisk/files
curl -fsSL "https://raw.githubusercontent.com/zsl670324/hy2/main/netdisk.php?v=$(date +%s)" -o /opt/netdisk/public/index.php
if [ ! -f /opt/netdisk/pass.hash ]; then
  PASS="$(openssl rand -base64 12 | tr -d '/+=' | head -c 14)"
  php -r 'echo password_hash($argv[1], PASSWORD_DEFAULT);' "$PASS" > /opt/netdisk/pass.hash
  echo "NETDISK_PASSWORD=$PASS"
else
  echo "NETDISK_PASSWORD=EXISTING"
fi
# 停掉旧的 8080 PHP 服务(测速站)
pkill -f "php -S 0.0.0.0:8080" 2>/dev/null || pkill -f "php -S.*8080" 2>/dev/null || true
sleep 1
nohup php -d upload_max_filesize=512M -d post_max_size=512M -d memory_limit=512M \
  -S 0.0.0.0:8080 -t /opt/netdisk/public > /opt/netdisk/server.log 2>&1 &
sleep 2
curl -fsS http://127.0.0.1:8080/ | grep -o "huxiao 网盘" | head -1
echo "NETDISK_OK"
