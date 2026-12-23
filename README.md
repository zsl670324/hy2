# Hysteria2 一键安装脚本 (hy2.sh)

基于 **sing-box** 的 Hysteria2 (UDP/QUIC) 一键安装脚本，专为 VPS 游戏加速 / 科学上网场景设计，内置网络栈深度调优、端口跳跃与 SWAP 管理。

## 快速安装

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/zsl670324/hy2/main/hy2.sh)
```

国内 VPS 直连 GitHub 失败时，可走加速镜像：

```bash
bash <(curl -fsSL https://ghproxy.net/https://raw.githubusercontent.com/zsl670324/hy2/main/hy2.sh)
```

或手动下载执行：

```bash
wget -O hy2.sh https://raw.githubusercontent.com/zsl670324/hy2/main/hy2.sh
chmod +x hy2.sh
./hy2.sh
```

## 功能特性

- **一键部署** Hysteria2 服务端（sing-box 内核），交互式配置端口 / 密码 / 混淆 / SNI
- **证书二选一**：Let's Encrypt 自动签发（DNS 预检 + 80 端口占用自动处理），失败自动回退自签名证书
- **端口跳跃 (Port Hopping)**：iptables DNAT 将 UDP 端口段（默认 20000-50000）重定向到主端口，抗 UDP QoS / 封锁；systemd 开机自动应用；客户端 URI 自动附带 `mport` 参数
- **BBR + UDP/QUIC 深度调优**：64MB UDP 收发缓冲、分片重组队列、软中断预算、独立 sysctl 配置文件（重复运行不产生重复项）
- **网卡优化**：自动拉满 Ring Buffer、开启 GRO/GSO 卸载，开机自动应用
- **SWAP 管理**：内存 ≤ 1G 自动创建物理内存 2 倍的 SWAP；> 1G 时询问用户自选大小；fstab 持久化、幂等可重跑
- **伪装网站**：使用域名时自动部署 nginx 伪装站点（CDN 风格页面）
- **客户端配置**：自动生成连接 URI + 二维码 + sing-box 客户端配置（TUN MTU 1400）
- **管理命令**：安装完成后输入 `hy2` 进入管理菜单

## 交互流程

脚本为交互式，依次询问（直接回车即用默认值）：

1. Hysteria2 监听端口（默认 443）
2. 端口跳跃开关及端口段（默认 20000-50000）
3. 认证密码（默认随机生成）
4. Salamander 混淆密码（默认随机生成）
5. 伪装域名 / SNI（默认 www.cloudflare.com）
6. 是否拥有域名并申请 Let's Encrypt 证书
7. （内存 > 1G 时）是否创建 SWAP

## 管理命令

| 命令 | 说明 |
|---|---|
| `hy2` | 打开管理菜单 |
| `hy2 start / stop / restart` | 启停 / 重启服务 |
| `hy2 status` | 查看服务状态 |
| `hy2 log` | 查看最近日志 |
| `hy2 uri` | 查看客户端连接 URI |
| `hy2 qr` | 显示二维码 |
| `hy2 uninstall` | 彻底卸载 |

卸载也可运行：`./hy2.sh --uninstall`

## 注意事项

- 需 **root** 权限运行
- **云厂商控制台防火墙**需放行主端口 UDP 及端口跳跃段 `20000-50000/UDP`（脚本会配置系统防火墙，但管不到云安全组）
- 使用自签名证书时，客户端需开启「允许不安全」/ `insecure=1`
- sing-box 客户端不支持端口跳跃（走主端口）；官方 Hysteria2 客户端 / v2rayN 等识别 `mport` 后自动换端口
- 卸载不会删除 SWAP（系统级配置，如需删除请手动执行 `swapoff /swapfile && rm -f /swapfile` 并清理 /etc/fstab）

## 声明

本项目仅供学习交流与网络调试使用，请遵守所在地区法律法规。

## Hysteria2 + VLESS Reality 双协议版（setup-hy2-vless.sh）

同时安装 Hysteria2（UDP 443，salamander obfs）与 VLESS Reality（TCP 443，XTLS Vision），双协议共存互为备份。支持域名申请 Let's Encrypt 证书并自动续期（acme.sh），无域名则自签证书 + pinSHA256 指纹锁定；自动启用 BBR + fq 与网络调优，内存 <2G 时自动创建 1G Swap。

一键安装（无域名）：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/zsl670324/hy2/main/setup-hy2-vless.sh)
```

一键安装（有域名，先把域名解析到 VPS 公网 IP，安全组放行 TCP 80/443 + UDP 443）：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/zsl670324/hy2/main/setup-hy2-vless.sh) --domain example.com --email you@example.com
```

可选参数：`--sni <Reality借用域名>`（默认 www.microsoft.com）、`--hy2-port <UDP端口>`、`--vless-port <TCP端口>`、`--swap 2G`、`--no-bbr`。

安装完成后客户端链接保存在服务器 `/root/proxy-links.txt`。适用于 Ubuntu/Debian + root + systemd 的 VPS。

## 虎啸网盘（netdisk.php + 安卓 App）

私有网盘：密码登录、分片断点续传上传（不限大小）、Range 下载、分享链接、重命名、搜索/分类/排序、JSON API。

服务端一键安装（需要 PHP，脚本会自动尝试安装）：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/zsl670324/hy2/main/install-netdisk.sh)
```

可选参数：`--port 8080`（默认 8080）、`--dir /opt/netdisk`（默认）、`--password 你的密码`（不填则随机生成并打印；已有密码时保持不变）。

安装后访问 `http://服务器IP:8080/`，未登录主页可下载安卓 App。

安卓 App：`huxiao-netdisk.apk`（液态玻璃界面、传输中心、多选批量、图片/视频/文本预览、深色模式）。App 内 设置 → 自定义服务器 可填自己的网盘地址。

## IKEv2 + URnetwork 家宽链式

手机 → IKEv2（自建服务器）→ URnetwork 出口（美国/英国），出口 IP 显示 UR 家宽池。

先在 ur.io/app/proxies 创建免费 HTTPS proxy（选 United States 或 United Kingdom），复制 URL。

全新安装（IKEv2 + 链式一起装）：
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/zsl670324/hy2/main/setup-ikev2-ur.sh) --domain vpn.example.com --ur-proxy '粘贴UR代理URL'
```

已有 IKEv2，只加链式（不覆盖账号证书，自动识别客户端网段）：
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/zsl670324/hy2/main/setup-ikev2-ur.sh) --ur-proxy '粘贴UR代理URL' --chain-only
```

刷新出口 IP：ur.io 后台删旧代理建新代理（换国家或抽真家宽），用新 URL 重跑 --chain-only。
注意：TCP 走 UR，UDP 直连；防火墙放行 UDP 500/4500；免费档不保证真家宽。
