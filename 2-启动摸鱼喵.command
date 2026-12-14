#!/bin/zsh
# 双击启动摸鱼喵桌面宠物
cd "${0:A:h}" || exit 1

if [ ! -d "摸鱼喵.app" ]; then
    echo "还没编译哦。先双击 1-首次编译.command，或使用「开箱即用版」里的成品 App。"
    echo ""
    read -r "?按回车关闭窗口..."
    exit 1
fi

if pgrep -f "摸鱼喵.app/Contents/MacOS/MiaoPet" > /dev/null; then
    echo "摸鱼喵已经在桌面啦～"
else
    open "摸鱼喵.app"
    echo "摸鱼喵已出现，请看屏幕右下角 🐟"
fi
