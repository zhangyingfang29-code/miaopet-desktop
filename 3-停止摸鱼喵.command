#!/bin/zsh
# 双击退出摸鱼喵桌面宠物
if pgrep -f "摸鱼喵.app/Contents/MacOS/MiaoPet" > /dev/null; then
    pkill -f "摸鱼喵.app/Contents/MacOS/MiaoPet"
    echo "摸鱼喵先去打个盹，已退出～"
else
    echo "摸鱼喵没有在运行。"
fi
