#!/bin/zsh
# 安装 git pre-commit 钩子：每次 git commit 前自动跑敏感信息扫描
# 只在本仓库生效（写入 .git/hooks/pre-commit，不污染全局配置）
ROOT="${0:A:h:h}"
cd "$ROOT" || exit 1

if [ ! -d ".git" ]; then
    echo "✗ 当前目录还不是 git 仓库。"
    echo "  先执行：git init && git add . && git commit -m \"init\""
    echo "  再双击本脚本安装钩子。"
    echo ""
    read -r "?按回车关闭窗口..."
    exit 1
fi

HOOK=".git/hooks/pre-commit"
chmod +x "tools/precommit_sensitive_scan.sh"

cat > "$HOOK" <<'EOF'
#!/bin/zsh
# 由 tools/install-hooks.command 生成：提交前做敏感信息扫描
ROOT="$(git rev-parse --show-toplevel)"
"$ROOT/tools/precommit_sensitive_scan.sh" --staged
status=$?
if [ $status -ne 0 ]; then
    echo ""
    echo "提交被拦截：暂存区命中敏感信息。"
    echo "  · 确认是示例文本 → 可微调措辞后重新 add"
    echo "  · 确属误报且需强行提交 → git commit --no-verify"
    exit 1
fi
exit 0
EOF

chmod +x "$HOOK"

cat > ".git/hooks/pre-push" <<'EOF'
#!/bin/zsh
# 由 tools/install-hooks.command 生成：推送前做全仓扫描（更严）
ROOT="$(git rev-parse --show-toplevel)"
"$ROOT/tools/precommit_sensitive_scan.sh"
status=$?
if [ $status -ne 0 ]; then
    echo ""
    echo "推送被拦截：全仓命中敏感信息。确认无误后可 git push --no-verify"
    exit 1
fi
exit 0
EOF

chmod +x ".git/hooks/pre-push"

echo "✓ 已安装两个钩子："
echo "  .git/hooks/pre-commit   （提交前扫暂存区）"
echo "  .git/hooks/pre-push     （推送前扫全仓）"
echo ""
echo "词表（可选）：把要额外拦截的词一行一个写进 ~/.miaopet-scan-words.txt"
echo "  注意不要把词表提交进仓库——它本身就是敏感名单。"
echo ""
read -r "?按回车关闭窗口..."
