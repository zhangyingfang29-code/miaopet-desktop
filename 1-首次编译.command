#!/bin/zsh
# 首次编译：把 MiaoPet 源码编译成「摸鱼喵.app」
# 需要 Xcode Command Line Tools（终端执行 xcode-select --install 安装）
ROOT="${0:A:h}"
cd "$ROOT" || exit 1

if ! xcrun --find swiftc > /dev/null 2>&1; then
    echo "✗ 未检测到 Swift 编译器。"
    echo ""
    echo "请先打开「终端」，执行："
    echo "    xcode-select --install"
    echo "按提示装完 Command Line Tools 后，再双击本脚本。"
    echo ""
    echo "（如果你不想装编译器，可以直接用「摸鱼喵_开箱即用版」里的成品 App）"
    echo ""
    read -r "?按回车关闭窗口..."
    exit 1
fi

chmod +x "$ROOT/MiaoPet/build.sh" "$ROOT/miaopet_guard.sh" "$ROOT/miaopet_daemon.sh" 2>/dev/null
echo "开始编译，通常 20–40 秒……"
echo ""

if "$ROOT/MiaoPet/build.sh"; then
    echo ""
    echo "✓ 编译完成，产物：$ROOT/摸鱼喵.app"
    echo "  下一步：双击 2-启动摸鱼喵.command"
else
    echo ""
    echo "✗ 编译失败。请把上面的报错信息复制出来再排查。"
fi

echo ""
read -r "?按回车关闭窗口..."
