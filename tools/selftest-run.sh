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
# 用法：
#   EXPECT_TOTAL=27 ./tools/selftest-run.sh emotion     # 日志 /tmp/miaopet_selftest.log
#   EXPECT_TOTAL=12 ./tools/selftest-run.sh settings    # 日志 /tmp/miaopet_selftest.log
#   ./tools/selftest-run.sh both                        # 两项串行，各自独立日志
#
# 环境变量：
#   EXPECT_TOTAL     单项模式必填，期望断言总数
#   EMOTION_TOTAL    both 模式下 emotion 的期望数（默认 27）
#   SETTINGS_TOTAL   both 模式下 settings 的期望数（默认 12）
#   MIAOPET_APP      .app 路径（默认 ../摸鱼喵.app）
#   SELFTEST_TIMEOUT 等待 RESULT 的超时秒数（默认 20）
#
# 退出码：0 全通过；1 失败；2 用法错误

set -u

ROOT="${0:A:h:h}"
# build.sh 的 OUT = MiaoPet/../摸鱼喵.app，即仓库根下的 摸鱼喵.app
APP="${MIAOPET_APP:-$ROOT/摸鱼喵.app}"
[ -d "$APP" ] || APP="$ROOT/../摸鱼喵.app"
BIN="$APP/Contents/MacOS/MiaoPet"
TIMEOUT="${SELFTEST_TIMEOUT:-20}"
DEFAULT_LOG="/tmp/miaopet_selftest.log"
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

# run_one <flag> <tag> <expect> <logfile> <isolate:0|1>
# isolate=1 时用 MIAOPET_SELFTEST_LOG 指定独立日志，避免两项互相覆盖
# SELFTEST_NORUN=1 时不启动进程，只解析 logfile —— 用于负控制（验证「日志被清空/损坏」确实会判失败）
run_one() {
    local flag="$1" tag="$2" expect="$3" log="$4" isolate="$5"

    if [ "${SELFTEST_NORUN:-0}" = "1" ]; then
        # 不跑进程、不清日志，直接走下面的解析断言
        :
    else
        : > "$log" 2>/dev/null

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

    print -- "PASS[$tag]: $n/$m（日志 $log）"
    return 0
}

if [ "$MODE" = "both" ]; then
    run_one "--selftest-emotion"  emotion  "${EMOTION_TOTAL:-27}"  "/tmp/miaopet_selftest_emotion.log"  1 || exit 1
    run_one "--selftest-settings" settings "${SETTINGS_TOTAL:-12}" "/tmp/miaopet_selftest_settings.log" 1 || exit 1
    # 日志隔离断言：两项结果必须同时存在（旧实现会被后者抹掉）
    if grep -q '=== RESULT' /tmp/miaopet_selftest_emotion.log 2>/dev/null &&
       grep -q '=== RESULT' /tmp/miaopet_selftest_settings.log 2>/dev/null; then
        print -- "PASS[isolate]: 两项自测日志互不覆盖"
    else
        print -u2 -- "FAIL[isolate]: 两项自测日志发生覆盖，无法同时留存"
        exit 1
    fi
    exit 0
fi

if [ -z "${EXPECT_TOTAL:-}" ]; then
    print -u2 -- "用法: EXPECT_TOTAL=<n> $0 $MODE"
    exit 2
fi

run_one "$FLAG" "$MODE" "$EXPECT_TOTAL" "$DEFAULT_LOG" 0 || exit 1
exit 0
