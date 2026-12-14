#!/bin/zsh
# 摸鱼喵守卫：让摸鱼喵跟随 WorkBuddy 生命周期
#   WorkBuddy 运行 -> 确保摸鱼喵在运行
#   WorkBuddy 退出 -> 关闭摸鱼喵
# 由 launchd 每 3 秒调用一次（见 安装跟随守卫.command 生成的 plist）。
# 路径全部由脚本自身位置推导，移动到任何目录都能用。

APP_DIR="${0:A:h}"
APP_BUNDLE="$APP_DIR/摸鱼喵.app"
PET_PATTERN="摸鱼喵.app/Contents/MacOS/MiaoPet"
WB_PATTERN="${MIAOPET_WB_PATTERN:-WorkBuddy.app/Contents/MacOS/Electron}"
LOG="$APP_DIR/.guard.log"

log() { print -r -- "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOG"; }

# 1) WorkBuddy 是否在跑（只匹配主程序 Electron，不含 Helper）
if pgrep -f "$WB_PATTERN" > /dev/null 2>&1; then
    # 2) 摸鱼喵是否在跑
    if pgrep -f "$PET_PATTERN" > /dev/null 2>&1; then
        exit 0   # 都在，无需动作
    fi
    # WorkBuddy 在、摸鱼喵不在 -> 拉起
    if [ -d "$APP_BUNDLE" ]; then
        open "$APP_BUNDLE"
        log "WorkBuddy 在运行，已拉起摸鱼喵"
    else
        log "找不到摸鱼喵.app：$APP_BUNDLE"
    fi
else
    # 3) WorkBuddy 不在 -> 关闭摸鱼喵（若在运行）
    if pgrep -f "$PET_PATTERN" > /dev/null 2>&1; then
        pkill -f "$PET_PATTERN"
        log "WorkBuddy 已退出，已关闭摸鱼喵"
    fi
fi
