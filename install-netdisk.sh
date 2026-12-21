#!/usr/bin/env bash
# 虎啸网盘一键安装脚本
# 用法:
#   bash <(curl -fsSL https://raw.githubusercontent.com/zsl670324/hy2/main/install-netdisk.sh)
#   bash install-netdisk.sh [--port 8080] [--dir /opt/netdisk] [--password 你的密码]
set -euo pipefail

PORT=8080
DIR=/opt/netdisk
PASSWORD=""
while [ $# -gt 0 ]; do
  case "$1" in
    --port) PORT="$2"; shift 2 ;;
    --dir) DIR="$2"; shift 2 ;;
    --password) PASSWORD="$2"; shift 2 ;;
    *) echo "未知参数: $1"; exit 1 ;;
  esac
done

echo "== 虎啸网盘安装 =="
echo "目录: $DIR  端口: $PORT"

# 1. 检查 PHP
if ! command -v php >/dev/null 2>&1; then
  echo "未检测到 PHP，尝试安装..."
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq && apt-get install -y -qq php-cli curl openssl
  elif command -v yum >/dev/null 2>&1; then
    yum install -y php-cli curl openssl
  elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache php curl openssl
  else
    echo "无法自动安装 PHP，请先手动安装 php-cli 后重试"; exit 1
  fi
fi
php -v | head -1

# 2. 下载网盘程序
mkdir -p "$DIR/public" "$DIR/files" "$DIR/chunks"
curl -fsSL "https://raw.githubusercontent.com/zsl670324/hy2/main/netdisk.php" \
  -o "$DIR/public/index.php"
echo "程序已下载: $DIR/public/index.php"

# 3. 设置密码（已存在则保留）
if [ -f "$DIR/pass.hash" ] && [ -z "$PASSWORD" ]; then
  echo "已存在密码，保持不变"
else
  if [ -z "$PASSWORD" ]; then
    PASSWORD="$(openssl rand -base64 12 | tr -d '/+=' | head -c 14)"
  fi
  php -r 'echo password_hash($argv[1], PASSWORD_DEFAULT);' "$PASSWORD" > "$DIR/pass.hash"
  chmod 600 "$DIR/pass.hash"
  echo "网盘密码: $PASSWORD"
fi

# 4. 停掉旧服务并启动
pkill -f "php .* -S 0.0.0.0:$PORT" 2>/dev/null || true
sleep 1
nohup php -d upload_max_filesize=64M -d post_max_size=64M -d memory_limit=512M \
  -S "0.0.0.0:$PORT" -t "$DIR/public" > "$DIR/server.log" 2>&1 &
sleep 2

# 5. 验证
if curl -fsS "http://127.0.0.1:$PORT/" | grep -q "虎啸网盘"; then
  echo "安装成功: http://服务器IP:$PORT/"
  echo "安卓 App 里在 设置 → 自定义服务器 填入上面的地址即可"
else
  echo "启动验证失败，请查看日志: $DIR/server.log"
  tail -5 "$DIR/server.log" || true
  exit 1
fi
