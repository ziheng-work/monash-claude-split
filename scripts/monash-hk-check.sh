#!/bin/bash
# 检查第二条 Monash 线路（中国校区门户 / 香港出口）是否就绪
set -u

echo "=== 1) 第二隧道是否存在 ==="
IP=$(/sbin/ifconfig 2>/dev/null | /usr/bin/awk '
  /^utun[0-9]+:/ { ifc=$1; sub(/:/,"",ifc) }
  /inet 10\./ && ifc != "" { ip=$2; if (ip !~ /^10\.44\./) { print ip; exit } }')
if [ -z "$IP" ]; then
  echo "  ✗ 没有第二隧道地址（openconnect 还没连上，或已断开）"
  echo "    → 需要先跑：sudo openconnect --protocol=gp --script=/Users/rewarding/Library/Application Support/GPSocks/vpnc-min.sh --no-dtls vpn.monashuniversity.cn"
else
  echo "  ✓ 第二隧道地址: $IP"
fi

echo "=== 2) 桥2 是否监听 1081 ==="
if lsof -nP -iTCP:1081 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "  ✓ 1081 监听中 (PID $(lsof -nP -iTCP:1081 -sTCP:LISTEN -t | head -1))"
else
  echo "  ✗ 1081 未监听（守护进程会在检测到隧道后 3 秒内自动启动）"
fi

echo "=== 3) 经桥2 的真实出口 ==="
if [ -n "$IP" ]; then
  OUT=$(curl -s --max-time 20 --socks5-hostname 127.0.0.1:1081 \
        "http://ip-api.com/json/?fields=query,country,city,isp" 2>/dev/null)
  echo "  $OUT"
  case "$OUT" in
    *Hong\ Kong*|*"HK"*) echo "  ✓ 出口为香港（符合预期）" ;;
    *Australia*) echo "  ! 出口为澳洲——可能连到澳洲门户了，检查是否连错" ;;
    "") echo "  ✗ 取不到出口" ;;
    *) echo "  ! 出口不是香港，请确认这个门户的实际出口" ;;
  esac
fi

echo "=== 4) 对照：桥1（澳洲）==="
curl -s --max-time 20 --socks5-hostname 127.0.0.1:1080 \
  "http://ip-api.com/json/?fields=country,city,isp" 2>/dev/null | sed 's/^/  /'

echo "=== 5) Clash 是否已加载 Monash-HK / 境外出口 ==="
S="/var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock"
curl -s --max-time 6 --unix-socket "$S" http://localhost/proxies 2>/dev/null | python3 -c "
import json,sys
d=json.load(sys.stdin).get('proxies',{})
for k in ('Monash-HK','境外出口','Monash-AU','宝可梦'):
    if k in d:
        print(f'  {k}: {d[k].get(\"now\")}')
    else:
        print(f'  {k}: 未定义（需重启 Clash 生效）')
" 2>/dev/null

echo
echo "提示：Clash 加载 Monash-HK 后会重启 -> GP 会断 -> 需要手动重连一次澳洲门户。"
