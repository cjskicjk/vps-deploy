#!/bin/bash
# 安装（实例上执行）：
#   sudo dnf install -y vnstat && sudo systemctl enable --now vnstat
#   sudo cp traffic-guard.sh /usr/local/bin/ && sudo chmod +x /usr/local/bin/traffic-guard.sh
#   echo '*/30 * * * * root /usr/local/bin/traffic-guard.sh' | sudo tee /etc/cron.d/traffic-guard
# 流量护栏：当月出站流量接近上限时自动停 sing-box，并写日志
# 用 vnstat 统计默认网卡当月 tx；阈值 9.5TB（Oracle 免费出站 10TB/月）
set -e
LIMIT_BYTES=$((9500 * 1000 * 1000 * 1000))  # 9.5 TB（十进制，与云厂商计费一致）
IFACE=$(ip route show default | awk '{print $5; exit}')
LOG=/var/log/traffic-guard.log

# vnstat --json 输出当月 tx（字节）
TX=$(vnstat --json m -i "$IFACE" | python3 -c "
import json,sys
d=json.load(sys.stdin)
m=d['interfaces'][0]['traffic']['month']
print(m[-1]['tx'] if m else 0)
")

echo "$(date '+%F %T') iface=$IFACE month_tx=$TX limit=$LIMIT_BYTES" >> "$LOG"

if [ "$TX" -ge "$LIMIT_BYTES" ]; then
  echo "$(date '+%F %T') OVER LIMIT, stopping sing-box" >> "$LOG"
  systemctl stop sing-box || true
fi
