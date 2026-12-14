#!/bin/zsh
# 安装「摸鱼喵跟随 WorkBuddy」守卫（launchd 每 3 秒巡检）
# 路径按当前所在目录自动生成，移动到任何目录重新执行一次即可。
ROOT="${0:A:h}"
SCRIPT="$ROOT/miaopet_guard.sh"
PLIST="$HOME/Library/LaunchAgents/com.moyu.miaopet.guard.plist"
UID_N=$(id -u)

if [ ! -f "$SCRIPT" ]; then
    echo "✗ 找不到 miaopet_guard.sh，请确认本脚本和它在同一目录。"
    read -r "?按回车关闭窗口..."
    exit 1
fi

chmod +x "$SCRIPT"
mkdir -p "$HOME/Library/LaunchAgents"

# 路径里若含 & < > 需做 XML 转义
XML_SCRIPT=$(print -r -- "$SCRIPT" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
XML_ERR=$(print -r -- "$ROOT/.guard.err.log" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.moyu.miaopet.guard</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/zsh</string>
        <string>$XML_SCRIPT</string>
    </array>
    <key>StartInterval</key>
    <integer>3</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardErrorPath</key>
    <string>$XML_ERR</string>
</dict>
</plist>
EOF

chmod 644 "$PLIST"

# 卸载旧服务（不存在则忽略）
launchctl bootout "gui/$UID_N" "$PLIST" 2>/dev/null || true

if launchctl bootstrap "gui/$UID_N" "$PLIST" 2>/dev/null; then
    echo "已加载守卫服务。"
elif launchctl load -w "$PLIST" 2>/dev/null; then
    echo "已加载守卫服务（兼容模式）。"
else
    echo "本次未能立即加载（当前会话可能无 GUI launchd 权限）。"
    echo "plist 已写入，下次登录系统会自动加载；也可注销后重新登录使其生效。"
fi

if launchctl list 2>/dev/null | grep -q "com.moyu.miaopet.guard"; then
    echo "✓ 守卫运行中：WorkBuddy 运行时摸鱼喵自动出现，WorkBuddy 退出时自动关闭。"
else
    echo "· 当前会话守卫未运行，但 App 内建了宿主检测：WorkBuddy 退出时摸鱼喵也会自行退出。"
fi

echo ""
echo "plist：$PLIST"
echo "日志：$ROOT/.guard.log"
echo ""
read -r "?按回车关闭窗口..."
