#!/usr/bin/env bash
# 一键验收：隧道 / 桥 / Clash / 三类流量
# 用法: bash verify.sh
# 注意: 所有 curl 显式指定 Clash 端口，避免被 HTTP_PROXY 等环境变量劫持

PORT="${CLASH_PORT:-7897}"
SOCK="${MIHOMO_SOCK:-/var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock}"
ok()   { printf "  \033[32m✓\033[0m %s\n" "$1"; }
bad()  { printf "  \033[31m✗\033[0m %s\n" "$1"; }
line() { printf "%s\n" "------------------------------------------------------------"; }

line; echo "1) GlobalProtect 隧道"
ST=$(plutil -p /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist 2>/dev/null \
     | grep -o '"connected[^"]*"' | head -1 | tr -d '"')
IP=$(ifconfig 2>/dev/null | grep -oE 'inet 10\.44\.[0-9.]+' | head -1 | awk '{print $2}')
[ -n "$ST" ] && ok "状态: $ST" || bad "未连接（tunnel-status 缺失）"
[ -n "$IP" ] && ok "隧道地址: $IP" || bad "无 10.44.x 地址"

line; echo "2) 桥 127.0.0.1:1080"
if lsof -nP -iTCP:1080 -sTCP:LISTEN >/dev/null 2>&1; then
  ok "端口监听中 (PID $(lsof -nP -iTCP:1080 -sTCP:LISTEN -t | head -1))"
  GEO=$(curl -s --max-time 20 --socks5-hostname 127.0.0.1:1080 \
        "http://ip-api.com/json/?fields=query,country,city,isp,as" 2>/dev/null)
  echo "     $GEO"
  echo "$GEO" | grep -q Australia && ok "出口为澳洲" || bad "出口不是澳洲"
else
  bad "端口未监听（桥挂了，见 /tmp/gp-socks-bridge.err）"
fi

line; echo "3) Clash 内核"
if [ -S "$SOCK" ]; then
  MODE=$(curl -s --max-time 5 --unix-socket "$SOCK" http://localhost/configs \
         | python3 -c "import json,sys;print(json.load(sys.stdin).get('mode'))" 2>/dev/null)
  [ "$MODE" = "rule" ] && ok "mode = rule" || bad "mode = $MODE（应为 rule）"
  curl -s --max-time 5 --unix-socket "$SOCK" http://localhost/proxies 2>/dev/null \
    | python3 -c "
import json,sys
d=json.load(sys.stdin).get('proxies',{})
for k in ('Monash','🌐 Google 服务','🤖 AI 服务'):
    if k in d: print(f'     {k}: {d[k].get(\"now\")}')
" 2>/dev/null
else
  bad "控制 socket 不存在: $SOCK"
fi

line; echo "4) 三类流量（显式走 Clash:${PORT}）"
probe() {
  local name=$1 url=$2
  local r
  r=$(curl -s -o /dev/null --max-time 30 -x "http://127.0.0.1:$PORT" \
        -A "Mozilla/5.0" -w "%{http_code} %{time_total}" "$url" 2>/dev/null)
  printf "     %-10s %s\n" "$name" "$r"
}
probe "Claude"  "https://api.anthropic.com"
probe "OpenAI"  "https://chatgpt.com"
probe "GitHub"  "https://github.com"
probe "百度"     "https://www.baidu.com"

line; echo "5) 国内出口归属"
curl -s --max-time 15 -x "http://127.0.0.1:$PORT" https://myip.ipip.net 2>/dev/null \
  | tr -d '\n' | head -c 120; echo

line; echo "判定标准:"
echo "  Claude 走 Monash-AU（4.5-6.5s，404/403 属正常）"
echo "  其他 AI / 境外走机场（1-3s）"
echo "  国内直连（60-80ms，来源为国内运营商）"
