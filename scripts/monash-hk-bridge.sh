#!/bin/bash
# 第二条 Monash 线路（中国校区门户 / 香港出口）的桥启动器
# 逻辑：自动寻找「非 10.44.x 的 10.x 隧道地址」，找到就绑它起 SOCKS5:1081
#      隧道断开则退出，由 launchd 负责重启（KeepAlive）
set -u

PORT="${MONASH_HK_PORT:-1081}"
SCRIPT="/Users/YOUR_USERNAME/Library/Application Support/GPSocks/gp_socks.py"

find_tunnel_ip() {
  /sbin/ifconfig 2>/dev/null | /usr/bin/awk '
    /^utun[0-9]+:/ { ifc=$1; sub(/:/,"",ifc) }
    /inet 10\./ && ifc != "" {
      ip=$2
      if (ip !~ /^10\.44\./) { print ip; exit }
    }'
}

while true; do
  IP=$(find_tunnel_ip)
  if [ -n "$IP" ]; then
    echo "$(date '+%H:%M:%S') 发现第二隧道地址 $IP，启动桥 :$PORT"
    /usr/bin/python3 "$SCRIPT" "$IP" "$PORT"
    echo "$(date '+%H:%M:%S') 桥退出，3 秒后重试"
  else
    # 没有第二隧道时静默等待（不刷日志）
    :
  fi
  sleep 3
done
