#!/bin/bash
# ─────────────────────────────────────────────────────────────────────
# Monash 第二条线路（中国校区门户）—— 一步完成版（2026-12-14）
#
# 目标：让「境外出口」改走学校线路，从而彻底退掉自费机场。
#
# ── 为什么必须用 gpclient（不能只靠官方 GP）──────────────────────────
# 官方 GP 单实例只能连一个门户，而 Claude 必须钉死在澳洲门户
# （vpn.gp.monash.edu → 出口 118.138.187.254，墨尔本，AS56132 Monash）。
# 所以第二条隧道只能由第二个客户端建立。
#
# ── 为什么不走 gpauth 内嵌浏览器 ─────────────────────────────────────
# GP Connect 3.4.0 的 gpauth 在 macOS 14.6 上必定 SIGABRT（Rust panic，
# ~/Library/Logs/DiagnosticReports/gpauth-*.ips 可查）。
# 因此改用 gpclient 自带的 `--browser manual`：
#   · gpclient 在本地起一个一次性 HTTP 认证端点
#   · Safari 打开它 → 走 Okta 登录 → 认证结果回到 gpclient
# 全程不需要 gpauth 的 webview。
#
# ── 为什么必须输入密码 ───────────────────────────────────────────────
# 中国门户的 Okta 应用是 `panw_globalprotect`，它的登录策略强制「密码 + MFA」；
# 澳洲门户用的 `monashuni_byodglobalprotectvpn_1` 才是 session 有效时直接推 MFA。
# 实测：即使 Okta 会话完全有效（Safari 能直接进「我的应用程序仪表板」），
#       用 POST binding 或 Redirect binding 访问 panw_globalprotect 都会被要求密码。
#       所以这一步无法自动完成，必须人工输入一次密码。
#
# ── 用法 ─────────────────────────────────────────────────────────────
#   bash connect-monash-hk.sh
#
# 完成后脚本会自动实测第二隧道出口 IP 的归属，并给出「能否退机场」的结论。
# ─────────────────────────────────────────────────────────────────────
set -u

GPC="/Applications/GP Connect.app/Contents/Helpers/gpclient"
D="$HOME/Library/Application Support/GPSocks"
VPNC="$D/vpnc-min.sh"
CACHE="$D/hk-cookie.json"
PORTAL="vpn.monashuniversity.cn"

echo "================================================================"
echo "  连接 Monash 第二条线路（中国校区门户）"
echo "================================================================"
echo

if [ ! -x "$GPC" ]; then
  echo "✗ 未安装 GP Connect：/Applications/GP Connect.app"
  exit 1
fi

echo "门户 : $PORTAL"
echo "桥   : $D/monash-hk-bridge.sh → 127.0.0.1:1081"
echo "脚本 : vpnc-min.sh（只配隧道地址，不加路由，不会踢掉澳洲隧道）"
echo
echo "接下来："
echo "  1) 本命令会打印一个 http://127.0.0.1:PORT/... 地址"
echo "  2) 用 Safari 打开它，按提示输入学校密码 + 完成 MFA"
echo "  3) 认证通过后 Safari 会跳到「Authentication Complete」页面"
echo "     （若没自动跳转，把地址栏里 globalprotectcallback:... 粘回终端）"
echo
echo "----------------------------------------------------------------"
echo

"$GPC" connect "$PORTAL" \
  --browser manual \
  --browser-listen 127.0.0.1 \
  --script "$VPNC" \
  --cookie-cache "$CACHE" \
  --background \
  --log-file /tmp/gpclient-hk.log

echo
echo "----------------------------------------------------------------"
echo "  正在验证第二隧道出口……"
echo "----------------------------------------------------------------"

sleep 5

# 等第二隧道地址出现（排除澳洲 10.44 段与 Clash TUN）
TUN_IP=""
for _ in $(seq 1 20); do
  TUN_IP=$(/sbin/ifconfig 2>/dev/null | /usr/bin/awk '
      /^utun[0-9]+:/ { ifc=$1; sub(/:/,"",ifc) }
      /inet / && ifc ~ /^utun/ {
        c=$2
        if (ifc != "utun1024" && c !~ /^10\.44\./) print c
      }' | /usr/bin/tail -1)
  [ -n "$TUN_IP" ] && break
  sleep 3
done

if [ -z "$TUN_IP" ]; then
  echo "✗ 没有发现第二条隧道地址，连接未成功。"
  echo "  日志：/tmp/gpclient-hk.log"
  exit 1
fi
echo "第二隧道地址: $TUN_IP"

echo "等待 1081 桥就绪……"
for _ in $(seq 1 15); do
  lsof -nP -iTCP:1081 -sTCP:LISTEN >/dev/null 2>&1 && break
  sleep 2
done

if ! lsof -nP -iTCP:1081 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "  桥未自动启动，手动拉起……"
  nohup bash "$D/monash-hk-bridge.sh" >/tmp/hk-bridge.log 2>&1 &
  sleep 6
fi

echo
echo "=== 第二隧道出口 IP ==="
HK_IP=$(curl -s --max-time 30 -x socks5h://127.0.0.1:1081 https://api.ipify.org)
echo "$HK_IP"
echo
echo "=== 归属 ==="
curl -s --max-time 20 "https://ipinfo.io/$HK_IP/json" 2>/dev/null | grep -E '"(city|region|country|org)"'
echo
echo "=== 能否访问被墙站点（决定能不能退机场）==="
for u in https://www.google.com https://github.com; do
  printf "%-28s " "$u"
  curl -s -o /dev/null --max-time 25 -x socks5h://127.0.0.1:1081 \
    -w "http=%{http_code} t=%{time_total}s\n" "$u" 2>&1 || echo "失败"
done

echo
echo "================================================================"
echo "  结论"
echo "================================================================"
echo "· 若 country=HK 且 Google/GitHub 均可访问 → 学校线路可替代机场，"
echo "  Clash「境外出口」会自动切到 Monash-HK，机场可以退。"
echo "· 若 country=CN 或 Google 无法访问 → 学校中国门户出口在国内，"
echo "  不能替代机场香港节点，机场仍需保留。"
echo
echo "· Claude 走澳洲这条线（Monash-AU）不受本次操作影响，始终钉死澳洲。"
