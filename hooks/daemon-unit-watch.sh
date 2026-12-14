#!/usr/bin/env bash
set -euo pipefail
source "$HATCH_HOOK_RUNTIME"

# daemon-unit-watch — Muse 5 分钟轻量保活 hook（可选层）
#
# 适用场景：daemon 由 systemd 托管（Restart=always），但容器/VM 重建会丢
# /etc/systemd/system 下的 unit，daemon 就此停摆，直到有人发现。
# 本脚本每 5 分钟被 Muse hook 系统轮询一次，只做检测：
#   - unit 在、服务 active、心跳新鲜  -> silent（静默，零 token）
#   - unit 丢失 / 服务 inactive / 心跳停滞 >300s / login.blocked
#     -> wake，唤醒 agent 按 hook 指令重装 unit 并验证恢复
# 唤醒有 30 分钟冷却，避免修复期间重复唤醒。
#
# 与 keepalive.sh + cron 的区别：cron 是定时直接拉起 daemon；
# hook 是检测与修复分离，正常时不花 token，出事才唤醒 agent 处理
# （重装 unit 需要判断和验证，正适合 agent 做）。
# 两者可叠加：systemd 秒级拉起 + hook 5 分钟发现 unit 丢失
# + 每小时 cron 兜底（hook 自身也可能被 VM 重启暂停）。
#
# 安装：把本文件复制到 ~/hooks/scripts/daemon-unit-watch.sh，
# 在 Muse 里注册 hook（poll 300s），唤醒指令写明：
#   检查 unit/进程/心跳；unit 丢了就从项目 systemd/ 模板重装到
#   /etc/systemd/system/ 并 enable --now（先停旧进程防重复轮询）；
#   验证心跳 pending 0 后报告停机时长与新 pid；
#   login.blocked 时只报告、不重试登录。
# 环境变量（可选）：MUSE_AUTO_APPROVE_DIR 项目目录，
# MUSE_AUTO_APPROVE_UNIT systemd unit 名（默认 muse-auto-approve）。

DIR="${MUSE_AUTO_APPROVE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
UNIT="${MUSE_AUTO_APPROVE_UNIT:-muse-auto-approve}"
STATE="$HOME/hooks/state/daemon-unit-watch.last_wake"
LOG="$DIR/log/daemon-log.ndjson"
now=$(date +%s)

reason=""
if [ ! -f "/etc/systemd/system/${UNIT}.service" ]; then
  reason="unit_missing"
elif ! systemctl is-active --quiet "$UNIT"; then
  reason="unit_inactive"
else
  last_ts=$(grep '"heartbeat"' "$LOG" 2>/dev/null | tail -1 | sed -n 's/.*"ts":\([0-9]*\).*/\1/p' || true)
  if [ -n "${last_ts:-}" ]; then
    age=$(( now - last_ts / 1000 ))
    if [ "$age" -gt 300 ]; then
      reason="heartbeat_stale_${age}s"
    fi
  else
    reason="no_heartbeat_found"
  fi
fi

if [ -z "$reason" ]; then
  silent "daemon healthy" '{}'
  exit 0
fi

if [ -f "$DIR/data/login.blocked" ]; then
  reason="login_blocked"
fi

last_wake=0
[ -f "$STATE" ] && last_wake=$(cat "$STATE" 2>/dev/null || echo 0)
if [ $(( now - last_wake )) -lt 1800 ]; then
  silent "cooldown after wake: $reason" "{\"reason\":\"$reason\"}"
  exit 0
fi

if [ "${HATCH_HOOK_DRY_RUN:-0}" != "1" ]; then
  mkdir -p "$(dirname "$STATE")"
  echo "$now" > "$STATE"
fi
log "daemon_watch_wake" "{\"reason\":\"$reason\"}"
wake "muse-auto-approve needs repair: $reason" "{\"reason\":\"$reason\"}"
