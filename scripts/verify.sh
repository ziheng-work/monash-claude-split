#!/usr/bin/env bash
# 严格验收：环境层 / 规则层 / 链路层 / 出口层
# 用法: bash verify.sh [--rounds N]
# 说明: 所有 curl 显式指定 Clash 端口，避免被 HTTP_PROXY 等环境变量劫持

PORT="${CLASH_PORT:-7897}"
SOCK="${MIHOMO_SOCK:-/var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock}"
ROUNDS=1
[ "$1" = "--rounds" ] && ROUNDS="${2:-3}"

ok()   { printf "    \033[32m✓\033[0m %s\n" "$1"; }
bad()  { printf "    \033[31m✗\033[0m %s\n" "$1"; }
warn() { printf "    \033[33m!\033[0m %s\n" "$1"; }
hdr() { printf "\n\033[1m%s\033[0m\n" "$1"; }

CFG="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
GEN="$CFG/clash-verge.yaml"
PERSIST="$CFG/config.yaml"

clash_get() { curl -s --max-time 6 --unix-socket "$SOCK" "$1" 2>/dev/null; }
proxy_now() {
  clash_get http://localhost/proxies | python3 -c "
import json,sys
d=json.load(sys.stdin).get('proxies',{})
print(d.get('$1',{}).get('now',''))" 2>/dev/null
}
probe() {
  curl -s -o /dev/null --max-time "${3:-25}" -x "http://127.0.0.1:$PORT" -A "Mozilla/5.0" \
       -w "%{http_code} %{time_total}" "$2" 2>/dev/null
}
egress() {
  curl -s --max-time 15 -x "http://127.0.0.1:$PORT" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null \
    | awk -F= '/^ip=/{ip=$2} /^loc=/{loc=$2} END{print loc"/"ip}'
}

env_check() {
  hdr "环境层"
  local st ip mode pmode
  st=$(plutil -p /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist 2>/dev/null \
       | grep 'tunnel-status' | sed 's/.*=> //' | tr -d '"')
  ip=$(/sbin/ifconfig 2>/dev/null | grep -oE 'inet 10\.44\.[0-9.]+' | /usr/bin/head -1 | awk '{print $2}')
  case "$st" in
    connected*) ok "GP: $st" ;;
    disconnected*) warn "GP: $st -- AI 全部不可用，属预期" ;;
    *) warn "GP 状态未知: $st" ;;
  esac
  [ -n "$ip" ] && ok "隧道地址: $ip" || warn "无 10.44.x 地址"

  lsof -nP -iTCP:1080 -sTCP:LISTEN >/dev/null 2>&1 && ok "桥 1080 监听中" || bad "桥 1080 未监听"
  nc -z 127.0.0.1 "$PORT" 2>/dev/null && ok "Clash 端口 $PORT 可用" || bad "Clash 端口无响应"

  mode=$(clash_get http://localhost/configs | python3 -c "import json,sys;print(json.load(sys.stdin).get('mode',''))" 2>/dev/null)
  [ "$mode" = "rule" ] && ok "运行模式: rule" || bad "运行模式: $mode，应为 rule"

  pmode=$(grep -m1 "^mode:" "$PERSIST" 2>/dev/null | awk '{print $2}')
  [ "$pmode" = "rule" ] && ok "持久化模式: rule" || bad "持久化模式: $pmode，重启会变回全局"
}

rule_check() {
  hdr "规则层"
  local n_au n_geo n_geo_cn n_geosite hk ai
  n_au=$(grep -c ",Monash-AU$" "$GEN" 2>/dev/null)
  n_geo=$(grep -c ",🌐 Google 服务$" "$GEN" 2>/dev/null)
  n_geo_cn=$(grep -c "GEOIP,CN" "$GEN" 2>/dev/null)
  n_geosite=$(grep -c "GEOSITE,cn" "$GEN" 2>/dev/null)

  [ "${n_au:-0}" -ge 30 ] && ok "绑定 Monash-AU 的域名: $n_au 条" || bad "绑 Monash-AU 仅 $n_au 条"
  [ "${n_geo:-0}" -ge 4 ] && ok "绑定 Google 组: $n_geo 条" || warn "Google 组规则 $n_geo 条"
  if grep -qE "^\s*-\s*MATCH,境外出口" "$GEN"; then
    ok "兜底: MATCH,境外出口（学校香港优先，自动回落机场）"
  elif grep -qE "^\s*-\s*MATCH,宝可梦" "$GEN"; then
    ok "兜底: MATCH,宝可梦（香港）"
  else
    bad "兜底规则异常"
  fi
  [ "${n_geo_cn:-0}" -ge 1 ] && ok "GEOIP,CN 存在（国内判定）" || bad "缺 GEOIP,CN"
  [ "${n_geosite:-0}" -eq 0 ] && ok "无 GEOSITE,cn（避免误判境外为国内）" || bad "仍有 GEOSITE,cn，会泄漏真实 IP"
  grep -q "name: DIRECT-EN0" "$GEN" && ok "DIRECT-EN0 直连出口存在" || bad "缺 DIRECT-EN0"

  hk=$(proxy_now "宝可梦")
  case "$hk" in
    *香港*) ok "机场组选中: $hk" ;;
    *) bad "机场组选中: ${hk:-未取到}，期望香港" ;;
  esac
  ai=$(proxy_now "🤖 AI 服务")
  [ "$ai" = "Monash-AU" ] && ok "AI 服务组: Monash-AU" || bad "AI 服务组: $ai"
}

link_check() {
  hdr "链路层"
  printf "    %-12s %s\n" "GitHub"  "$(probe "" "https://github.com")"
  printf "    %-12s %s\n" "Google"  "$(probe "" "https://www.google.com")"
  printf "    %-12s %s\n" "Gemini"  "$(probe "" "https://gemini.google.com")"
  printf "    %-12s %s\n" "Monash"  "$(probe "" "https://my.monash.apps.monash.edu/")"
  printf "    %-12s %s\n" "百度"    "$(probe "" "https://www.baidu.com" 15)"
  printf "    %-12s %s\n" "Claude"  "$(probe "" "https://api.anthropic.com")"
  printf "    %-12s %s\n" "ChatGPT" "$(probe "" "https://chatgpt.com")"

  # AI 行为断言：GP 断开时应快速失败，而不是超时或走别处
  local gpst ai_res code t
  gpst=$(plutil -p /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist 2>/dev/null \
        | grep 'tunnel-status' | sed 's/.*=> //' | tr -d '"')
  ai_res=$(probe "" "https://api.anthropic.com" 10)
  code=$(echo "$ai_res" | awk '{print $1}')
  t=$(echo "$ai_res" | awk '{print $2}')
  if [ "${gpst%%connected*}" = "dis" ]; then
    if [ "$code" = "000" ] && awk "BEGIN{exit !($t < 2)}"; then
      ok "AI 硬绑生效: GP 断开时 ${t}s 快速失败（未回落他处）"
    else
      bad "AI 行为异常: $ai_res（期望 000 且 <2s）"
    fi
  else
    case "$code" in
      2*|4*) ok "AI 经隧道可达: $ai_res" ;;
      *) bad "AI 不可达: $ai_res" ;;
    esac
  fi

  # 第二条线路（可选）：启用时检查出口国家，未启用则标注
  if lsof -nP -iTCP:1081 -sTCP:LISTEN >/dev/null 2>&1; then
    local hk
    hk=$(curl -s --max-time 20 --socks5-hostname 127.0.0.1:1081 \
         "http://ip-api.com/json/?fields=country,city" 2>/dev/null)
    case "$hk" in
      *Hong\ Kong*) ok "第二线路出口: 香港 $hk" ;;
      "") bad "第二线路 1081 在监听但取不到出口" ;;
      *) warn "第二线路出口异常: $hk" ;;
    esac
  else
    warn "第二线路未启用（1081 未监听），境外走机场"
  fi

  local e
  e=$(egress)
  case "$e" in
    HK/*)  ok "境外落地: $e" ;;
    "")    bad "落地取不到（链路异常）" ;;
    *)     bad "境外落地: $e，期望 HK" ;;
  esac
}

for ((r=1; r<=ROUNDS; r++)); do
  printf "\n\033[1m========== 第 %d/%d 轮 ==========\033[0m\n" "$r" "$ROUNDS"
  env_check; rule_check; link_check
  [ "$r" -lt "$ROUNDS" ] && sleep 3
done

hdr "判定口径"
echo "    环境层：三项必须全绿（GP 可为 disconnected，但要明确知晓后果）"
echo "    规则层：AI 域 ≥30 条绑澳洲、兜底宝可梦、无 GEOSITE,cn、有 DIRECT-EN0"
echo "    链路层：非 AI 项必须 200/302 且 <3s，落地必须 HK"
echo "            GP 断开时 Claude/ChatGPT 应快速失败（0.0x s），不应超时或走别处"
