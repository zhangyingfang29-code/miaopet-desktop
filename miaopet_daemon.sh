#!/bin/zsh
# 常驻循环守卫（免 launchd 的备用方案：当前会话即时生效）
# 用法：终端执行 ./miaopet_daemon.sh，保持该终端不关；Ctrl+C 结束。
while true; do
    "${0:A:h}/miaopet_guard.sh"
    sleep 3
done
