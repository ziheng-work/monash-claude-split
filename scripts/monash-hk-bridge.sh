#!/bin/bash
# 第二条 Monash 线路（香港出口）的桥启动器 v2
#
# v1 只认 10.x 网段，但 gpclient 分配的地址可能是 172.16/12 或 10.20.x 等。
# v2 改为：找所有 utun 里「非 10.44（澳洲 GP）、非 198.18（Clash TUN）」的私有地址，
#        取最后一个（新建立的隧道通常排在后面）。
#
# 隧道断开则退出，由 launchd KeepAlive 重启。
set -u

PORT="${MONASH_HK_PORT:-1081}"
SCRIPT="$HOME/Library/Application Support/GPSocks/gp_socks.py"
CLASH_TUN_DEV="utun1024"   # Clash Verge 的 TUN 设备名

find_tunnel_ip() {
  # 只看 utun 设备；排除 Clash 自己的 TUN 和澳洲 GP 的 10.44 网段
  /sbin/ifconfig 2>/dev/null | /usr/bin/awk -v skip="$CLASH_TUN_DEV" '
    /^utun[0-9]+:/ { ifc = $1; sub(/:/, "", ifc) }
    /inet / && ifc ~ /^utun/ {
      c = $2
      if (ifc != skip && c !~ /^10\.44\./) print c
    }' | /usr/bin/tail -1
}

while true; do
  IP=$(find_tunnel_ip)
  if [ -n "$IP" ]; then
    if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
      sleep 5
      continue
    fi
    echo "$(date '+%H:%M:%S') 发现第二隧道地址 $IP，启动桥 :$PORT"
    /usr/bin/python3 "$SCRIPT" "$IP" "$PORT"
    echo "$(date '+%H:%M:%S') 桥退出，3 秒后重试"
  fi
  sleep 3
done
