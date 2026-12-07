#!/bin/bash
# Uptime Kuma 监控面板安装脚本（年付 $7 VPS，1 核 1G）
# 用法（在 VPS 上以 root 运行）：
#   bash <(curl -Ls https://raw.githubusercontent.com/cjskicjk/vps-deploy/main/uptime-kuma-install.sh)
# 装完打开 http://107.150.20.17:3001，第一次打开自己建管理员账号。
set -e

echo "==> 检查 Node.js"
if ! command -v node >/dev/null 2>&1; then
  echo "==> 安装 Node.js 20"
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  apt-get install -y nodejs
else
  echo "Node.js 已装：$(node -v)"
fi

echo "==> 安装 git"
apt-get install -y git

echo "==> 获取 Uptime Kuma"
if [ -d /opt/uptime-kuma ]; then
  cd /opt/uptime-kuma
  git pull || true
else
  git clone https://github.com/louislam/uptime-kuma.git /opt/uptime-kuma
  cd /opt/uptime-kuma
fi

echo "==> 安装依赖（需要几分钟）"
npm run setup

echo "==> 写 systemd 服务"
cat > /etc/systemd/system/uptime-kuma.service <<'EOF'
[Unit]
Description=Uptime Kuma
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=/opt/uptime-kuma
ExecStart=/usr/bin/node server/server.js
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now uptime-kuma

echo "==> 放行 3001 端口"
ufw allow 3001/tcp 2>/dev/null || true
firewall-cmd --add-port=3001/tcp --permanent 2>/dev/null || true
firewall-cmd --reload 2>/dev/null || true

echo "==> 完成：Uptime Kuma 已启动"
systemctl status uptime-kuma --no-pager | head -8
echo "打开 http://107.150.20.17:3001 建管理员账号"
