#!/bin/bash
# 卸载 GP Connect（第二条线路用的第三方客户端）
# 只删自己装的东西，不碰官方 GlobalProtect、不碰 Clash
set -u
echo "将删除："
echo "  /Applications/GP Connect.app"
echo "  ~/Library/Application Support/GPSocks/hk-cookie.json（Okta 会话缓存，含凭据令牌）"
echo
read -n 1 -s -r -p "确认？按任意键继续（Ctrl+C 取消）..."
echo
rm -rf "/Applications/GP Connect.app"
rm -f "$HOME/Library/Application Support/GPSocks/hk-cookie.json"
echo "✓ 已删除 GP Connect 与 cookie 缓存"
echo
echo "未改动：官方 GlobalProtect、Clash Verge、桥1/桥2 守护进程"
echo "如需一并停掉桥2 守护："
echo "  launchctl bootout gui/\$(id -u)/com.local.monash-hk-bridge"
echo "  rm -f ~/Library/LaunchAgents/com.local.monash-hk-bridge.plist"
