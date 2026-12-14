#!/bin/zsh
# 敏感信息扫描：发布前自查 / git pre-commit 钩子
#
# 用法：
#   ./tools/precommit_sensitive_scan.sh            # 扫描整个仓库（发布前自查）
#   ./tools/precommit_sensitive_scan.sh --staged   # 只扫 git 暂存区（pre-commit 用）
#   ./tools/precommit_sensitive_scan.sh 某文件.md   # 扫指定文件
#
# 词表：默认读 ~/.miaopet-scan-words.txt（每行一个词，# 开头为注释）。
#       词表放仓库外，因为词表本身往往就是敏感名单，提交等于公开。
#
# 退出码：0 = 干净；1 = 命中（打印位置，人工确认是误报还是真命中）。

set -u
ROOT="${0:A:h:h}"
SELF="${0:A}"
EXT_WORDS="$HOME/.miaopet-scan-words.txt"
MODE="repo"
TARGETS=()

case "${1:-}" in
    --staged) MODE="staged" ;;
    "") ;;
    *) MODE="files"; TARGETS=("${@[1,-1]}") ;;
esac

collect_files() {
    case "$MODE" in
        staged)
            git -C "$ROOT" diff --cached --name-only --diff-filter=ACM 2>/dev/null | while read -r f; do
                [ -f "$ROOT/$f" ] && print -r -- "$ROOT/$f"
            done ;;
        files)
            for f in "${TARGETS[@]}"; do [ -f "$f" ] && print -r -- "${f:A}"; done ;;
        repo)
            find "$ROOT" -type f \
                \( -name "*.swift" -o -name "*.md" -o -name "*.sh" -o -name "*.command" \
                   -o -name "*.py" -o -name "*.json" -o -name "*.plist" -o -name "*.txt" \
                   -o -name "*.yml" -o -name "*.yaml" \) \
                -not -path "*/.git/*" -not -path "*/摸鱼喵.app/*" \
                2>/dev/null | sort ;;
    esac
}

FILES=()
for f in "${(@f)$(collect_files)}"; do
    [ -n "$f" ] || continue
    [ "$f" = "$SELF" ] && continue
    FILES+=("$f")
done

if [ ${#FILES[@]} -eq 0 ]; then
    print -r -- "· 没有需要扫描的文件（暂存区为空，或目录内无文本文件）"
    exit 0
fi

# 规则格式：标签;;ERE正则;;说明（正则内可用 | 表示"或"）
RULES=(
    '绝对路径;;/Users/[A-Za-z0-9._-]+;;macOS 用户绝对路径（暴露用户名）'
    '家目录;;/home/[A-Za-z0-9._-]+;;Linux 家目录绝对路径'
    '邮箱;;[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.(com|cn|net|org|io);;邮箱地址'
    '手机号;;(^|[^0-9])1[3-9][0-9]{9}([^0-9]|$);;中国大陆手机号'
    '身份证;;[1-9][0-9]{16}[0-9Xx];;身份证号形态'
    'API密钥;;sk-[A-Za-z0-9]{16,};;疑似 OpenAI 风格 Key'
    'GitHub令牌;;gh[pousr]_[A-Za-z0-9]{20,};;疑似 GitHub Token'
    'AWS密钥;;AKIA[0-9A-Z]{16};;疑似 AWS Access Key'
    '私钥;;-----BEGIN [A-Z ]*PRIVATE KEY-----;;私钥文件内容'
    '内网地址;;(^|[^0-9.])(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3});;内网 IP'
)

HITS=0
FIRST=1

report() {
    if [ $FIRST -eq 1 ]; then
        print -r -- ""
        print -r -- "⚠ 发现疑似敏感信息（需人工确认）："
        print -r -- ""
        FIRST=0
    fi
    HITS=$((HITS+1))
    local rel="${1#$ROOT/}"
    print -r -- "  [$3] $rel:$2"
    print -r -- "        $4"
    print -r -- "        > ${5[1,110]}"
}

for f in "${FILES[@]}"; do
    for rule in "${RULES[@]}"; do
        label="${rule%%;;*}"
        rest="${rule#*;;}"
        pattern="${rest%%;;*}"
        desc="${rest#*;;}"
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            report "$f" "${line%%:*}" "$label" "$desc" "${line#*:}"
        done < <(grep -nE -- "$pattern" "$f" 2>/dev/null)
    done

    if [ -f "$EXT_WORDS" ]; then
        while IFS= read -r w; do
            case "$w" in ''|\#*) continue ;; esac
            while IFS= read -r line; do
                [ -n "$line" ] || continue
                report "$f" "${line%%:*}" "自定义词" "命中自定义敏感词：$w" "${line#*:}"
            done < <(grep -nF -- "$w" "$f" 2>/dev/null)
        done < "$EXT_WORDS"
    fi
done

print -r -- ""
if [ $HITS -eq 0 ]; then
    print -r -- "✓ 扫描完成：${#FILES[@]} 个文件，未发现敏感信息"
    exit 0
else
    print -r -- "✗ 扫描完成：${#FILES[@]} 个文件，命中 $HITS 处"
    print -r -- "  确认是示例文本可忽略；真命中请先删除或脱敏再提交。"
    exit 1
fi
