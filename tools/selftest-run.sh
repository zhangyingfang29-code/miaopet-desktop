#!/bin/zsh
# 自测执行器：给 App 内置的 --selftest-* 装上退出码。
#
# 为什么需要它：App 的自测断言只写日志（=== RESULT n/n PASS ===），进程跑完不退出、
# 也没有退出码，所以它不能被任何流水线判定。本脚本负责：
#   1) 串行跑一项自测（两项共用日志文件，并行/连跑会互相覆盖）；
#   2) 轮询等 RESULT 行出现，超时 kill；
#   3) 断言三件事同时成立——有 RESULT 行、分子==分母、分母==期望常量。
# 第三条专防「删掉一条断言让它变绿」：27 项删成 26 项再全 PASS，前两条照样成立。
#
# 本脚本自身也必须能失败。已堵的四个自欺口子：
#   a) 期望常量必须是**正整数**。0 会让 n==m 与 m==expect 同时恒真 → 零断言全绿。
#   b) SELFTEST_NORUN 模式的输出必须与真跑可区分：打 PASS-NORUN 并在 stderr 告警，
#      否则「进程一次没启动」与「全部通过」输出长得一模一样。
#   c) 隔离断言用专属 marker（EMOTION_SELFTEST_BEGIN / SETTINGS SELFTEST BEGIN）判定，
#      不用「各自日志含 RESULT」——后者被前一条断言蕴含，永远真，占着覆盖位不干活。
#   d) 清空日志失败立即报错退出，不吞掉；否则下一次 grep 读到的是上一次的陈旧日志。
#
# 用法：
#   EXPECT_TOTAL=27 ./tools/selftest-run.sh emotion     # 日志 /tmp/miaopet_selftest.log
#   EXPECT_TOTAL=12 ./tools/selftest-run.sh settings    # 日志 /tmp/miaopet_selftest.log
#   ./tools/selftest-run.sh both                        # 两项串行，各自独立日志
#
# 环境变量：
#   EXPECT_TOTAL     单项模式必填，期望断言总数（正整数）
#   EMOTION_TOTAL    both 模式下 emotion 的期望数（默认 27，须正整数）
#   SETTINGS_TOTAL   both 模式下 settings 的期望数（默认 12，须正整数）
#   MIAOPET_APP      .app 路径（默认 <仓库根>/摸鱼喵.app）
#   SELFTEST_TIMEOUT 等待 RESULT 的超时秒数（默认 20）
#   SELFTEST_NORUN   1 = 不启动 App，只解析现有日志（负控制用，输出带 -NORUN 标记）
#
# 退出码：0 全通过；1 失败；2 用法错误（含期望常量非法）

set -u

ROOT="${0:A:h:h}"
# build.sh 的 OUT = MiaoPet/../摸鱼喵.app，即仓库根下的 摸鱼喵.app
APP="${MIAOPET_APP:-$ROOT/摸鱼喵.app}"
[ -d "$APP" ] || APP="$ROOT/../摸鱼喵.app"
BIN="$APP/Contents/MacOS/MiaoPet"
TIMEOUT="${SELFTEST_TIMEOUT:-20}"
DEFAULT_LOG="/tmp/miaopet_selftest.log"
EMO_LOG="/tmp/miaopet_selftest_emotion.log"
SET_LOG="/tmp/miaopet_selftest_settings.log"
NORUN="${SELFTEST_NORUN:-0}"
MODE="${1:-}"

case "$MODE" in
    emotion)  FLAG="--selftest-emotion" ;;
    settings) FLAG="--selftest-settings" ;;
    both)     ;;
    *)
        print -u2 -- "用法: EXPECT_TOTAL=<n> $0 {emotion|settings|both}"
        exit 2
        ;;
esac

if [ ! -x "$BIN" ]; then
    print -u2 -- "FAIL: 找不到可执行文件 $BIN（先跑 MiaoPet/build.sh）"
    exit 1
fi

# 期望常量必须是正整数。
# 放在 run_one 入口单点校验，而不是在三个调用点各写一遍——将来新增第 4 个自测时，
# 忘记加校验就等于忘了关这道门。0 的后果最严重：n==m 与 m==expect 同时恒真。
#
# 判据不用 [[ $v == <-> ]] + (( v <= 0 )) 的组合：zsh 把 08 当合法数值算成 8，
# (( 08 <= 0 )) 返回 1（表达式为假）而非报错，于是 08 漏过校验、一路跑到
# 「断言数 != 期望」才红——报错指向了"有人增删断言"，而用户只是多打了个前导零。
# 也不用 [1-9][0-9]#：那需要 setopt extendedglob，未开时 # 退化成字面量，
# 会把 27 这种合法值一起拒掉（等于把 gate 关掉）。
require_pos_int() {
    local v="$1" name="$2"
    local alldig=0
    [[ -n "$v" && "${v//[0-9]/}" == "" ]] && alldig=1
    if [[ "$v" != [1-9]* || $alldig -eq 0 ]]; then
        if [[ $alldig -eq 1 && "$v" == 0?* ]]; then
            print -u2 -- "期望常量非法：$name='$v'（须为正整数，且不得有前导零）"
        else
            print -u2 -- "期望常量非法：$name='$v'（须为正整数）"
        fi
        exit 2
    fi
}

# 标出「这次没有真的运行」——装置被旁路时，输出不能和通过一模一样
if [ "$NORUN" = "1" ]; then
    print -u2 -- "!! SELFTEST_NORUN=1：未启动 App，仅解析现有日志。此结果不构成执行证据。"
fi

# run_one <flag> <tag> <expect> <logfile> <isolate:0|1>
# isolate=1 时用 MIAOPET_SELFTEST_LOG 指定独立日志，避免两项互相覆盖
run_one() {
    local flag="$1" tag="$2" expect="$3" log="$4" isolate="$5"

    require_pos_int "$expect" "expect($tag)"

    if [ "$NORUN" = "1" ]; then
        # 不跑进程、不清日志，直接走下面的解析断言
        :
    else
        if ! : > "$log"; then
            print -u2 -- "FAIL[$tag]: 无法清空日志 $log（权限或路径问题）。不清空会读到上一次的陈旧结果。"
            exit 1
        fi

        if [ "$isolate" = "1" ]; then
            MIAOPET_SELFTEST_LOG="$log" "$BIN" "$flag" &
        else
            "$BIN" "$flag" &
        fi
        local pid=$!

        # 轮询等 RESULT 出现（App 不会自己退出，必须由我们 kill）
        local i
        for (( i = 0; i < TIMEOUT * 2; i++ )); do
            grep -q '=== RESULT' "$log" 2>/dev/null && break
            sleep 0.5
        done
        kill "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
    fi

    # 断言 1：日志里必须有 RESULT 行
    local line
    line=$(grep -oE '=== RESULT [0-9]+/[0-9]+ PASS ===' "$log" 2>/dev/null | tail -1)
    if [ -z "$line" ]; then
        print -u2 -- "FAIL[$tag]: 无 RESULT 行（崩溃、超时或断言未跑完）。日志尾部："
        tail -5 "$log" 2>/dev/null | sed 's/^/    /' >&2
        return 1
    fi

    local n m
    n=$(print -r -- "$line" | sed -E 's#.*RESULT ([0-9]+)/.*#\1#')
    m=$(print -r -- "$line" | sed -E 's#.*RESULT [0-9]+/([0-9]+).*#\1#')

    # 断言 2：分子必须等于分母（有 FAIL 断言就不相等）
    if [ "$n" != "$m" ]; then
        print -u2 -- "FAIL[$tag]: $n/$m，有断言未通过"
        local fails
        fails=$(grep -E '=> FAIL' "$log" 2>/dev/null)
        if [ -n "$fails" ]; then
            print -r -- "$fails" | sed 's/^/    /' >&2
        else
            print -u2 -- "    （日志无 => FAIL 行：通过数未随断言数同步，属结构性不一致）"
        fi
        return 1
    fi

    # 断言 3：分母必须等于期望常量（防断言被增删后静默变绿）
    if [ "$m" != "$expect" ]; then
        print -u2 -- "FAIL[$tag]: 断言数 $m != 期望 $expect（断言被增删，需同步更新期望常量）"
        return 1
    fi

    if [ "$NORUN" = "1" ]; then
        print -- "PASS-NORUN[$tag]: $n/$m（仅解析 $log，本次未运行）"
    else
        print -- "PASS[$tag]: $n/$m（日志 $log）"
    fi
    return 0
}

if [ "$MODE" = "both" ]; then
    run_one "--selftest-emotion"  emotion  "${EMOTION_TOTAL:-27}"  "$EMO_LOG" 1 || exit 1
    run_one "--selftest-settings" settings "${SETTINGS_TOTAL:-12}" "$SET_LOG" 1 || exit 1

    # 隔离断言：用专属 marker 判定，而不是「各自日志含 RESULT」。
    # 后者被上面两次 run_one 的断言 1 蕴含，永远真，探不到它声称要探的覆盖 bug。
    iso_ok=1
    if ! grep -q 'EMOTION_SELFTEST_BEGIN' "$EMO_LOG" 2>/dev/null; then
        print -u2 -- "FAIL[isolate]: emotion 日志缺 EMOTION_SELFTEST_BEGIN（这份不是 emotion 的输出）"
        iso_ok=0
    fi
    if grep -q 'SETTINGS SELFTEST BEGIN' "$EMO_LOG" 2>/dev/null; then
        print -u2 -- "FAIL[isolate]: emotion 日志里混入 SETTINGS 内容（日志被覆盖）"
        iso_ok=0
    fi
    if ! grep -q 'SETTINGS SELFTEST BEGIN' "$SET_LOG" 2>/dev/null; then
        print -u2 -- "FAIL[isolate]: settings 日志缺 SETTINGS SELFTEST BEGIN（这份不是 settings 的输出）"
        iso_ok=0
    fi
    if grep -q 'EMOTION_SELFTEST_BEGIN' "$SET_LOG" 2>/dev/null; then
        print -u2 -- "FAIL[isolate]: settings 日志里混入 EMOTION 内容（日志被覆盖）"
        iso_ok=0
    fi
    if [ "$iso_ok" != "1" ]; then
        exit 1
    fi
    if [ "$NORUN" = "1" ]; then
        print -- "PASS-NORUN[isolate]: 两份日志各含自己的专属 marker，互不混入（本次未运行）"
    else
        print -- "PASS[isolate]: 两份日志各含自己的专属 marker，互不混入"
    fi
    exit 0
fi

if [ -z "${EXPECT_TOTAL:-}" ]; then
    print -u2 -- "用法: EXPECT_TOTAL=<n> $0 $MODE"
    exit 2
fi

run_one "$FLAG" "$MODE" "$EXPECT_TOTAL" "$DEFAULT_LOG" 0 || exit 1
exit 0
