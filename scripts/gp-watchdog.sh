#!/bin/bash
# GlobalProtect 守护进程「僵尸态」自愈看门狗
#
# ── 背景（2026-12-14 实测）────────────────────────────────────────────
# GP 6.3.3 在「重新认证 / 切换门户 / 内部重连」时，PanGPS 会走一遍
#   psv stop → StopThreads → StopServer() → m_panListener 置 NULL
# 正常情况下它紧接着会重建 listener 继续跑；但在某些时序下重建失败：
#
#   23:51:45:032 Info ( 549): StopServer() deleting m_panListener=0x115812600
#   23:51:45:168 Error( 179): m_panListener is NULL after startup wait, cannot proceed
#   23:51:45:168 Info ( 680): Start main thread run loop.
#
# 之后 PanGPS 进程还活着，但服务已经不再工作：界面永远停在
# 「正在连接… / 正在检索门户配置…」，不会发出 saml-pre-login，
# 也不会再建立隧道，表现为「GlobalProtect 连不上学校门户」。
#
# ── 为什么可以直接杀 ──────────────────────────────────────────────────
# PanGPS 由 launchd 的 /Library/LaunchDaemons/com.paloaltonetworks.gp.pangpsd.plist
# 托管，KeepAlive = { SuccessfulExit = false }。只要进程非正常退出，
# launchd 会自动拉起一个全新的、干净的 PanGPS（实测 kill -9 后 3 秒内
# 新进程 30312 启动并重新发起门户登录）。
#
# 而 kill -9 一个 root 进程并不需要管理员密码（macOS 允许向同机进程发信号），
# 所以这个脚本可以挂在普通用户的 LaunchAgent 下，不需要 sudo。
#
# ── 判定逻辑 ─────────────────────────────────────────────────────────
# 日志是追加写的，可以直接比较行号：
#   若「m_panListener is NULL after startup wait」出现在最后一次
#   「----Portal Login starts----」之后，说明 PanGPS 处于僵尸态。
# 判定精确，不会误杀正常正在连接中的实例（正常连接时 Portal Login 一定更晚）。
set -u

LOG="/Library/Logs/PaloAltoNetworks/GlobalProtect/PanGPS.log"
INTERVAL=20
STATE="/tmp/gp-watchdog.state"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*"; }

is_zombie() {
  [ -r "$LOG" ] || return 1
  local fail_line login_line
  fail_line=$(grep -n "m_panListener is NULL after startup wait" "$LOG" 2>/dev/null | tail -1 | cut -d: -f1)
  [ -n "$fail_line" ] || return 1
  login_line=$(grep -n -- "----Portal Login starts----" "$LOG" 2>/dev/null | tail -1 | cut -d: -f1)
  # 没有更晚的 Portal Login → 僵尸态
  [ -z "$login_line" ] && return 0
  [ "$fail_line" -gt "$login_line" ] && return 0
  return 1
}

while true; do
  if is_zombie; then
    pid=$(pgrep -f "/Applications/GlobalProtect.app/Contents/Resources/PanGPS" | head -1)
    if [ -n "$pid" ]; then
      log "检测到 PanGPS 僵尸态（m_panListener=NULL），正在重启 PID $pid"
      kill -9 "$pid" 2>/dev/null
      # 等 launchd 拉起新的 PanGPS
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        sleep 2
        newpid=$(pgrep -f "/Applications/GlobalProtect.app/Contents/Resources/PanGPS" | head -1)
        if [ -n "$newpid" ] && [ "$newpid" != "$pid" ]; then
          log "PanGPS 已由 launchd 重新拉起，新 PID $newpid"
          echo "restarted:$newpid" > "$STATE"
          break
        fi
      done
    fi
  fi
  sleep "$INTERVAL"
done
