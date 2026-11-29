#!/usr/bin/env bash
# VPS deploy: sing-box node (Reality + HY2 + SOCKS5) + KVideo
# Target: Debian 12, 1 vCPU / 1GB RAM. Run as root: bash deploy.sh
set -euo pipefail

echo "== [1/6] base packages =="
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y curl wget git openssl ca-certificates xz-utils

echo "== [2/6] swap (build needs it on 1GB RAM) =="
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=2048
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

echo "== [3/6] sing-box =="
SB_VER="1.11.4"
if [ ! -x /usr/local/bin/sing-box ]; then
  cd /tmp
  wget -q "https://github.com/SagerNet/sing-box/releases/download/v${SB_VER}/sing-box-${SB_VER}-linux-amd64.tar.gz"
  tar -xzf "sing-box-${SB_VER}-linux-amd64.tar.gz"
  install -m 755 "sing-box-${SB_VER}-linux-amd64/sing-box" /usr/local/bin/sing-box
fi
sing-box version

mkdir -p /etc/sing-box
cd /etc/sing-box
if [ ! -f config.json ]; then
  UUID=$(sing-box generate uuid)
  KEYPAIR=$(sing-box generate reality-keypair)
  PRIV=$(echo "$KEYPAIR" | awk -F': ' '/PrivateKey/{print $2}')
  PUB=$(echo "$KEYPAIR" | awk -F': ' '/PublicKey/{print $2}')
  SID=$(openssl rand -hex 8)
  HY2PASS=$(openssl rand -base64 18 | tr -d '/+=' | head -c 20)
  SOCKS_USER="u$(openssl rand -hex 3)"
  SOCKS_PASS=$(openssl rand -base64 18 | tr -d '/+=' | head -c 20)
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout key.pem -out cert.pem -subj "/CN=www.bing.com" 2>/dev/null
  cat > config.json <<EOF
{
  "log": { "level": "info" },
  "inbounds": [
    {
      "type": "vless",
      "tag": "reality-in",
      "listen": "::",
      "listen_port": 443,
      "users": [ { "uuid": "${UUID}", "flow": "xtls-rprx-vision" } ],
      "tls": {
        "enabled": true,
        "server_name": "www.bing.com",
        "reality": {
          "enabled": true,
          "handshake": { "server": "www.bing.com", "server_port": 443 },
          "private_key": "${PRIV}",
          "short_id": [ "${SID}" ]
        }
      }
    },
    {
      "type": "hysteria2",
      "tag": "hy2-in",
      "listen": "::",
      "listen_port": 443,
      "users": [ { "password": "${HY2PASS}" } ],
      "tls": {
        "enabled": true,
        "alpn": [ "h3" ],
        "certificate_path": "/etc/sing-box/cert.pem",
        "key_path": "/etc/sing-box/key.pem"
      }
    },
    {
      "type": "socks",
      "tag": "socks-in",
      "listen": "::",
      "listen_port": 1080,
      "users": [ { "username": "${SOCKS_USER}", "password": "${SOCKS_PASS}" } ]
    }
  ],
  "outbounds": [ { "type": "direct", "tag": "direct" } ]
}
EOF
  IP=$(curl -s https://api.ipify.org || hostname -I | awk '{print $1}')
  cat > /root/sub.txt <<EOF
vless://${UUID}@${IP}:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.bing.com&fp=chrome&pbk=${PUB}&sid=${SID}&type=tcp#VPS-Reality
hysteria2://${HY2PASS}@${IP}:443?insecure=1&sni=www.bing.com#VPS-HY2
socks://${SOCKS_USER}:${SOCKS_PASS}@${IP}:1080#VPS-SOCKS5
EOF
fi
sing-box check -c /etc/sing-box/config.json
cat > /etc/systemd/system/sing-box.service <<'EOF'
[Unit]
Description=sing-box
After=network.target
[Service]
ExecStart=/usr/local/bin/sing-box run -c /etc/sing-box/config.json
Restart=on-failure
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now sing-box

echo "== [4/6] Node.js 22 =="
NODE_VER="v22.14.0"
if [ ! -x /opt/node22/bin/node ]; then
  cd /tmp
  wget -q "https://nodejs.org/dist/${NODE_VER}/node-${NODE_VER}-linux-x64.tar.xz"
  mkdir -p /opt/node22
  tar -xJf "node-${NODE_VER}-linux-x64.tar.xz" -C /opt/node22 --strip-components=1
fi
export PATH="/opt/node22/bin:$PATH"
node -v

echo "== [5/6] KVideo =="
if [ ! -d /opt/kvideo ]; then
  git clone --depth 1 https://github.com/cjskicjk/KVideo /opt/kvideo
fi
cd /opt/kvideo
if [ ! -f .next/standalone/server.js ]; then
  npm ci --no-audit --no-fund
  NODE_OPTIONS="--max-old-space-size=1536" npm run build
  cp -r .next/static .next/standalone/.next/static
  cp -r public .next/standalone/public
fi
cat > /etc/systemd/system/kvideo.service <<'EOF'
[Unit]
Description=KVideo
After=network.target
[Service]
WorkingDirectory=/opt/kvideo/.next/standalone
ExecStart=/opt/node22/bin/node server.js
Environment=PORT=3000
Environment=HOSTNAME=0.0.0.0
Restart=on-failure
RestartSec=3
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now kvideo

echo "== [6/6] done =="
sleep 2
systemctl --no-pager --lines=0 status sing-box kvideo | grep -E "Active|●" || true
IP=$(curl -s https://api.ipify.org || hostname -I | awk '{print $1}')
echo "----------------------------------------"
echo "Node links (also saved in /root/sub.txt):"
cat /root/sub.txt
echo "KVideo: http://${IP}:3000"
echo "----------------------------------------"
