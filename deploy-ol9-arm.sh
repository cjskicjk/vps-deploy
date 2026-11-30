#!/usr/bin/env bash
# Oracle Cloud A1.Flex deploy: sing-box node (Reality + HY2 + SOCKS5) + KVideo
# Target: Oracle Linux 9, ARM64 (aarch64), 2 OCPU / 12GB. Run as root: bash deploy-ol9-arm.sh
# Adapted from ~/workspace/vps-deploy/deploy.sh (Debian amd64) for OL9 ARM64.
# Secrets are generated on the server at runtime; links go to /root/sub.txt.
set -euo pipefail
export PATH="/usr/local/bin:$PATH"

echo "== [1/7] base packages (dnf) =="
dnf install -y curl wget git openssl ca-certificates xz tar

echo "== [2/7] firewall (host iptables; OCI security list still needs manual ingress) =="
# Oracle Linux images ship an INPUT REJECT rule; insert ACCEPTs before it.
for p in 443 1080 3000; do
  iptables -C INPUT -p tcp --dport "$p" -j ACCEPT 2>/dev/null || iptables -I INPUT -p tcp --dport "$p" -j ACCEPT
done
iptables -C INPUT -p udp --dport 443 -j ACCEPT 2>/dev/null || iptables -I INPUT -p udp --dport 443 -j ACCEPT
# Persist if iptables-services is present; otherwise rules last until reboot.
if systemctl list-unit-files | grep -q '^iptables\.service'; then
  systemctl enable iptables >/dev/null 2>&1 || true
  service iptables save >/dev/null 2>&1 || iptables-save > /etc/sysconfig/iptables 2>/dev/null || true
fi
echo "NOTE: also open ingress 443/tcp, 443/udp, 1080/tcp, 3000/tcp in the OCI VCN security list (console), or nothing will connect from outside."

echo "== [3/7] sing-box (linux-arm64) =="
SB_VER="1.11.4"
if [ ! -x /usr/local/bin/sing-box ]; then
  cd /tmp
  wget -q "https://github.com/SagerNet/sing-box/releases/download/v${SB_VER}/sing-box-${SB_VER}-linux-arm64.tar.gz"
  tar -xzf "sing-box-${SB_VER}-linux-arm64.tar.gz"
  install -m 755 "sing-box-${SB_VER}-linux-arm64/sing-box" /usr/local/bin/sing-box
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
vless://${UUID}@${IP}:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.bing.com&fp=chrome&pbk=${PUB}&sid=${SID}&type=tcp#Oracle-Reality
hysteria2://${HY2PASS}@${IP}:443?insecure=1&sni=www.bing.com#Oracle-HY2
socks://${SOCKS_USER}:${SOCKS_PASS}@${IP}:1080#Oracle-SOCKS5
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

echo "== [4/7] Node.js 22 (linux-arm64) =="
NODE_VER="v22.14.0"
if [ ! -x /opt/node22/bin/node ]; then
  cd /tmp
  wget -q "https://nodejs.org/dist/${NODE_VER}/node-${NODE_VER}-linux-arm64.tar.xz"
  mkdir -p /opt/node22
  tar -xJf "node-${NODE_VER}-linux-arm64.tar.xz" -C /opt/node22 --strip-components=1
fi
export PATH="/opt/node22/bin:$PATH"
node -v

echo "== [5/7] KVideo =="
if [ ! -d /opt/kvideo ]; then
  git clone --depth 1 https://github.com/cjskicjk/KVideo /opt/kvideo
fi
cd /opt/kvideo
if [ ! -f .next/standalone/server.js ]; then
  npm install --no-audit --no-fund
  NODE_OPTIONS="--max-old-space-size=4096" npm run build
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

echo "== [6/7] keepalive (Oracle idle-reclaim rule: reclaimed only if over 7 days CPU p95 <20% AND network <20% AND memory <20%) =="
# Memory balloon: hold ~2.6GB (>20% of 12GB) so memory utilization stays above 20%.
cat > /usr/local/bin/mem-balloon.py <<'PYEOF'
import time
buf = bytearray(2600 * 1024 * 1024)
for i in range(0, len(buf), 4096):
    buf[i] = 1
while True:
    for i in range(0, len(buf), 1024 * 1024):
        buf[i] ^= 1
    time.sleep(60)
PYEOF
cat > /etc/systemd/system/mem-balloon.service <<'EOF'
[Unit]
Description=Memory balloon keepalive
After=network.target
[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/mem-balloon.py
Restart=on-failure
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
# CPU burst: 4 min single-core load every hour -> CPU above 20% for >5% of the time,
# so the 95th-percentile CPU stays above 20%. Network: back-to-back 100MB pulls for the
# same 4 minutes to push network utilization up (20% average is not realistically
# holdable within the 10TB/mo free egress; CPU+memory above the line already block reclaim).
cat > /usr/local/bin/cpu-burst.sh <<'EOF'
#!/bin/bash
timeout 240 bash -c 'while :; do :; done' &
end=$((SECONDS+240))
while [ $SECONDS -lt $end ]; do
  curl -s -o /dev/null "https://speed.cloudflare.com/__down?bytes=100000000" || true
done
wait
EOF
chmod +x /usr/local/bin/cpu-burst.sh
cat > /etc/systemd/system/cpu-burst.service <<'EOF'
[Unit]
Description=CPU burst keepalive
[Service]
Type=oneshot
ExecStart=/usr/local/bin/cpu-burst.sh
EOF
cat > /etc/systemd/system/cpu-burst.timer <<'EOF'
[Unit]
Description=Hourly CPU burst keepalive
[Timer]
OnBootSec=10min
OnUnitActiveSec=1h
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now mem-balloon
systemctl enable --now cpu-burst.timer

echo "== [7/7] done =="
sleep 2
systemctl --no-pager --lines=0 status sing-box kvideo | grep -E "Active|●" || true
IP=$(curl -s https://api.ipify.org || hostname -I | awk '{print $1}')
echo "----------------------------------------"
echo "Node links (also saved in /root/sub.txt):"
cat /root/sub.txt
echo "KVideo: http://${IP}:3000"
echo "Reminder: open 443/tcp, 443/udp, 1080/tcp, 3000/tcp in the OCI security list."
echo "Keepalive installed per Oracle idle-reclaim rules: memory balloon holds ~2.6GB (>20% of 12GB), hourly 4-min single-core CPU burst keeps p95 CPU above 20%, network pulled at full speed during each burst."
echo "----------------------------------------"
