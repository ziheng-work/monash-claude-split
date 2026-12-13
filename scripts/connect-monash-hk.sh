#!/bin/bash
# 用 GP Connect（gpclient）连接 Monash 中国校区门户 —— 支持 Okta SSO
#
# 为什么不用 openconnect：中国校区门户走 Okta SAML，openconnect 拿不到最终断言
# （见 README 11.4.1）。gpclient 内置 SSO 流程，能完成浏览器登录。
#
# 关键参数：
#   -s vpnc-min.sh   自定义脚本，只配接口地址不加路由 → 不会抢默认路由、不会踢掉 GP
#   --cookie-cache   Okta 会话缓存，下次连接大概率不用重新登录
#   --background     登录完成后转为后台常驻
set -u

GPC="/Applications/GP Connect.app/Contents/Helpers/gpclient"
VPNC="$HOME/Library/Application Support/GPSocks/vpnc-min.sh"
COOKIE="$HOME/Library/Application Support/GPSocks/hk-cookie.json"
PORTAL="vpn.monashuniversity.cn"

if [ ! -x "$GPC" ]; then
  echo "✗ 未安装 GP Connect，请先安装（/Applications/GP Connect.app）"
  exit 1
fi

echo "================================================"
echo "  连接 Monash 中国校区门户（香港出口）"
echo "================================================"
echo
echo "接下来："
echo "  1) 输入本机管理员密码（sudo）"
echo "  2) 浏览器自动打开 Okta 登录页，完成登录 + 验证码"
echo "  3) 登录成功后本窗口会显示已连接，可以关闭"
echo
echo "门户: $PORTAL"
echo "脚本: vpnc-min.sh（不加路由，不影响现有澳洲隧道）"
echo
read -n 1 -s -r -p "按任意键继续..."
echo

exec sudo "$GPC" connect "$PORTAL" \
  --script "$VPNC" \
  --cookie-cache "$COOKIE" \
  --background \
  --log-file /tmp/gpclient-hk.log
