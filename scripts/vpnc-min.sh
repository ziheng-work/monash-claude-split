#!/bin/sh
# 精简 vpnc-script：只配置隧道接口的地址，不添加任何路由
# 目的：让第二条隧道存在但不抢默认路由，避免影响 GP 的主隧道
case "$reason" in
  connect)
    ifconfig "$TUNDEV" inet "$INTERNAL_IP4_ADDRESS" "$INTERNAL_IP4_ADDRESS" \
      netmask "${INTERNAL_IP4_NETMASK:-255.255.255.255}" up 2>/dev/null
    echo "configured $TUNDEV as $INTERNAL_IP4_ADDRESS (no routes added)" >&2
    ;;
  reconnect)
    echo "reconnect $TUNDEV" >&2
    ;;
  disconnect)
    ifconfig "$TUNDEV" down 2>/dev/null
    ;;
esac
exit 0
