#!/bin/zsh
# 卸载「摸鱼喵跟随 WorkBuddy」守卫
PLIST="$HOME/Library/LaunchAgents/com.moyu.miaopet.guard.plist"
UID_N=$(id -u)

launchctl bootout "gui/$UID_N" "$PLIST" 2>/dev/null || launchctl unload "$PLIST" 2>/dev/null || true

if launchctl list 2>/dev/null | grep -q "com.moyu.miaopet.guard"; then
    echo "· 守卫仍在运行，可注销后重新登录再试。"
else
    echo "✓ 已卸载守卫，摸鱼喵不再跟随 WorkBuddy 自动启停。"
fi

if [ -f "$PLIST" ]; then
    rm -f "$PLIST"
    echo "已删除 plist：$PLIST"
fi

echo ""
echo "（App 内建的「WorkBuddy 退出则摸鱼喵退出」仍会生效，这一层不受影响。）"
echo ""
read -r "?按回车关闭窗口..."
