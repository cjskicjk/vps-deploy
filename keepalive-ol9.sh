#!/usr/bin/env bash
# Oracle idle-reclaim keepalive only (no KVideo).
# Rule: reclaimed only if over 7 days CPU p95 <20% AND network <20% AND memory <20%.
# Memory balloon holds ~2.6GB (>20% of 12GB); hourly 4-min single-core burst keeps
# p95 CPU above 20%; network pulled at full speed during each burst.
set -euo pipefail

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
echo "keepalive installed"
systemctl --no-pager --lines=0 status mem-balloon | grep -E "Active|●" || true
systemctl list-timers cpu-burst.timer --no-pager || true
