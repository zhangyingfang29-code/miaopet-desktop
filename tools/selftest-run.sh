#!/bin/zsh
# 自测执行器：给 App 内置的 --selftest-* 装上退出码。
#
# 为什么需要它：App 的自测断言只写日志（=== RESULT n/n PASS ===），进程跑完不退出、
# 也没有退出码，所以它不能被任何流水线判定。本脚本负责：
#   1) 串行跑一项自测；
#   2) 轮询等 RESULT 行出现，超时 kill；
#   3) 断言四件事同时成立——App 真的写了我要的那个文件、有 RESULT 行、分子==分母、
#      分母==期望常量。最后一条专防「删掉一条断言让它变绿」：27 项删成 26 项再全 PASS，
#      前几条照样成立。
#
# 本脚本自身也必须能失败。已堵的自欺口子：
#   a) 期望常量必须是**正整数**。0 会让 n==m 与 m==expect 同时恒真 → 零断言全绿。
#   b) SELFTEST_NORUN 模式的输出必须与真跑可区分：打 PASS-NORUN 并在 stderr 告警，退出码 3，
#      否则「进程一次没启动」与「全部通过」在机器看来一模一样。
#      NORUN 读的是**固定名**（miaopet_selftest.log /
#      miaopet_selftest_emotion.log / miaopet_selftest_settings.log），不是本轮唯一名：
#      唯一名里带 $$，那是"本次脚本"的 PID，而日志是别次运行产生的，按这个名字查必然找不到
#      ——于是 NORUN 恒红，而且红得像"日志坏了"，实际是脚本读错了名字。
#      「固定名真的会存在」由 App 保证：不传 MIAOPET_SELFTEST_LOG 时它用固定默认名，
#      并把路径打到 stdout（SELFTEST_LOG_DEFAULT=…）。
#   c) 隔离断言用专属 marker（EMOTION_SELFTEST_BEGIN / SETTINGS SELFTEST BEGIN）判定，
#      不用「各自日志含 RESULT」——后者被前一条断言蕴含，永远真，占着覆盖位不干活。
#   d) 日志不由脚本创建，也不被"清空"：全链路只有一个写入点（App），守卫是 `O_EXCL`——
#      目标已存在就 exit 2 并打印 SELFTEST_LOG_EXISTS=，不覆盖、不截断。
#      脚本这边一个字都不写：脚本若先建文件，App 的 O_EXCL 就变成恒失败
#      （同一份守卫装两处，第一处让第二处永远报错）。「本轮唯一名」保证正常路径上
#      目标本来不存在，于是 O_EXCL 恒通过；「预置同名文件」是它的可达反例。
#   e) 日志根必须是本用户私有目录（属主是我、group/other 均不可写、规范化后非空非 /）。
#      不校验的话，TMPDIR=/tmp 或 TMPDIR=$HOME 会让我在别人的可写目录里建文件。
#   f) 「App 写 A、脚本读 B」用文件身份（dev:ino）判，不比路径串：
#      shell 与 Foundation 对同一目录给出的规范形不同，比字符串会在正常路径上假红。
#   g) 注入 fixture 由脚本补建，所以必须打印 FIXTURE=<path> (created|present)：
#      新机器上临时目录里没有这两个 json，不补建就是固定 26/27；补建却不声明，
#      则「环境本来就齐备」与「脚本替你造了环境」在输出上长得一样。
#
# 用法：
#   EXPECT_TOTAL=27 ./tools/selftest-run.sh emotion
#   EXPECT_TOTAL=12 ./tools/selftest-run.sh settings
#   ./tools/selftest-run.sh both                        # 两项串行，各自唯一日志
#   日志路径不写死：PASS 行会打印本次实际路径，**以脚本输出里的路径为准**。
#
# 环境变量：
#   EXPECT_TOTAL       单项模式必填，期望断言总数（正整数）
#   EMOTION_TOTAL      both 模式下 emotion 的期望数（默认 27，须正整数）
#   SETTINGS_TOTAL     both 模式下 settings 的期望数（默认 12，须正整数）
#   MIAOPET_APP        .app 路径（默认 <仓库根>/摸鱼喵.app）
#   SELFTEST_TIMEOUT   等待 RESULT 的超时秒数（默认 20）
#   SELFTEST_NORUN     1 = 不启动 App，只解析现有日志（负控制用）
#   SELFTEST_NORUN_LOG NORUN 模式必填：要解析的日志所在**目录**（不给 → exit 2）。
#                     NORUN 读该目录下的固定名 miaopet_selftest.log /
#                     miaopet_selftest_emotion.log / miaopet_selftest_settings.log
#                     （不是本轮 PID 名：日志是别次运行产生的，PID 必然不同）。
#   TMPDIR             日志根。必须已存在、属主是本用户、group/other 不可写。
#
# 副作用（emotion / both 模式）：会在日志根下补建两个注入 fixture（缺则建，已存在不覆盖），
#   并打印 FIXTURE=<path> (created|present)。内容与文档逐字一致。settings 模式不需要。
#
# 退出码约定：0=跑过且通过  1=跑过未通过/无法判定  2=配置非法  3=仅解析日志（未执行）
#   注意：2 与 3 都必须在最外层原样透传。任何包装脚本写成
#     ./selftest-run.sh … || exit 1      或      set -e
#   都会把它们折叠成 1——3 折叠 = 把「没跑的」说成「跑坏的」，
#   2 折叠 = 把「配错了」说成「测坏了」，后者会让人去查 App，而不是查自己传的值。
#   要么原样透传，要么对 2/3 分别处理。

set -u
# noclobber：把「新建」和「清空已有」分开。目标不存在 → 正常建；已存在 → 失败且不毁任何东西。
# 本脚本的文件写重定向只剩两处：
#   ① 把 App 的 stderr 收进 $diag（名字带 $$ 与 tag，同一轮内不会重复）；
#   ② 补建注入 fixture（先判 -e，已存在则不碰）。
# **日志本身不在这里创建**——写它的只有 App（O_EXCL）。原来那行 `: > "$log"`
# 已删：它会把 App 的 O_EXCL 变成恒失败。
# $diag 也带 $$，所以同样有 PID 复用风险：set -C 会让它在那种情况下失败，
# 于是整个 `&` 命令不执行、$st 拿不到语义——这是"比静默覆盖好"的失败方式，
# 不额外处理，但要知道它是失败而不是静默成功。
set -C

REPO="${0:A:h:h}"

# ---------------------------------------------------------------------------
# 1) 日志根校验：必须在任何写操作之前
# ---------------------------------------------------------------------------
# 为什么在最前面：这条链上有两个写点——脚本建日志文件（App 启动前）和 App 自己写。
# 「App 会拒绝」永远不是「这条路径安全」的证据，它只覆盖第二处。约束要放在值进入系统的位置。
#
# 判据的形态是「目录属性」，不是「目录名字」。三处都是被实测顶出来的：
#   ① 绝对路径检查必须在 cd -P **之前**：TMPDIR=foo 时 cd -P foo 会成功（相对当前目录），
#      于是解析那行"通过"，错误被推给后面某条，措辞就和真实原因不一致了。
#   ② 权限判定用八进制掩码，不用符号位：%Lp 给 777，%Sp 给 drwxrwxrwt。
#      跨记法比较（case "${p: -2}" in *w*）在任何输入上都不命中——/tmp 0777 会被放行。
#   ③ 格式断言不可省：(( (8#"" & 8#022) != 0 )) 在 zsh 里不报错、空串当 0 → 放行，
#      于是"取值失败"和"权限私有"在判据里长得一模一样。
if [ -z "${TMPDIR+set}" ]; then
    print -u2 -- "TMPDIR 未设置：本脚本要求在「本用户私有临时目录」里建日志。请先 export TMPDIR（普通登录 shell 一般已有）。"
    exit 2
fi
if [ -z "$TMPDIR" ]; then
    print -u2 -- "TMPDIR 被显式清空（设成了空串）：请 unset TMPDIR，或给出一个已存在的私有目录。"
    exit 2
fi
# 每处引用都用 ${TMPDIR:-}：set -u 检查的是「引用点」，不是控制流。
# 靠"上面已经判过了"在这里不成立——一旦某天前面那段被改短，这里就会以 rc=1 退出，
# 而 1 在本脚本里表示「自测失败」，配错会被读成测坏。
[[ "${TMPDIR:-}" == /* ]] || {
    print -u2 -- "TMPDIR 未设置或非绝对路径: ${TMPDIR:-<空>}（相对路径随工作目录漂移，看起来私有、实际落点不定）"
    exit 2
}
_r="$(cd -P -- "${TMPDIR:-}" 2>/dev/null && pwd -P)" || {
    print -u2 -- "TMPDIR 不可解析（不存在、不是目录、或不可进入）: ${TMPDIR:-<空>}"
    exit 2
}
# 归一化（去尾斜杠）只能做这一次，且必须在 cd -P **之后**。
# 反例是实测出来的，不是推的：把去尾斜杠提到 cd 之前，TMPDIR=/ 会变成空串，
# 而 `cd -P -- ""` 返回 0 且不移动目录（实测 rc=0、cwd 不变）——
# 于是 `&&` 的短路拦不住，_r 变成**当时的工作目录**：属主/掩码/可写三项全过，
# 日志落进仓库根。全斜杠串必须还原成 "/"，下一行 stat 才能以「根」为对象判出属主不是本用户。
_r="${_r%/}"; [ -n "$_r" ] || _r="/"
_p="$(stat -L -f '%Lp' "$_r")" || {
    print -u2 -- "根权限取值失败: $_r"
    exit 2
}
[[ $_p == [0-7][0-7][0-7] || $_p == [0-7][0-7][0-7][0-7] ]] || {
    print -u2 -- "根权限取值不可解析: $_p"
    exit 2
}
if (( (8#$_p & 8#022) != 0 )); then
    print -u2 -- "根权限过宽（group 或 other 可写）: $_r ($_p)"
    print -u2 -- "  为什么必须拒：日志会被 grep/tail 当作结果读取。可写者能在这个目录里建/替换同名文件，"
    print -u2 -- "  就能往「我的结果」里塞内容——伪造一条 RESULT 27/27 PASS 比截断文件严重得多。"
    print -u2 -- "  怎么办：别把 TMPDIR 指到共享目录（/tmp 是很多工具链的默认值）；普通登录 shell 的"
    print -u2 -- "  默认 TMPDIR 已经是本用户私有目录，直接不设即可。"
    exit 2
fi
[ "$(stat -L -f '%u' "$_r")" = "$UID" ] || {
    print -u2 -- "根属主不是本用户: $_r（属主 uid $(stat -L -f '%u' "$_r")，本用户 $UID）"
    exit 2
}
if [ ! -w "$_r" ]; then
    print -u2 -- "根目录不可写: $_r（权限 $_p，属主是本用户但无写位）"
    exit 2
fi

# 规范化只做这一次，后面全部派生自 $_r（尾斜杠也在这里去掉）。字符串只用来拼、用来读。
LOGROOT="$_r"

# ---------------------------------------------------------------------------
# 2) 参数与应用包
# ---------------------------------------------------------------------------
# MIAOPET_APP 显式设置时必须是目录：静默换成默认值会让「App 缺失」这类负控制失效
# （想测"没有 App 会怎样"，结果脚本拿真 App 跑了一遍并通过，报出的是正常路径的绿灯）。
if [ -n "${MIAOPET_APP:-}" ]; then
    if [ ! -d "$MIAOPET_APP" ]; then
        print -u2 -- "指定的 MIAOPET_APP 不是目录: $MIAOPET_APP"
        exit 2
    fi
    APP="$MIAOPET_APP"
else
    # 未设置时才回退：build.sh 的 OUT = MiaoPet/../摸鱼喵.app，即仓库根下的 摸鱼喵.app
    APP="$REPO/摸鱼喵.app"
    [ -d "$APP" ] || APP="$REPO/../摸鱼喵.app"
fi
BIN="$APP/Contents/MacOS/MiaoPet"
TIMEOUT="${SELFTEST_TIMEOUT:-20}"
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

# 参数缺失要在产生任何副作用之前判：补建 fixture 也会落文件，
# 「用法不对」却在日志根里留下两个 json，是配置错误带副作用。
if [ "$MODE" != "both" ] && [ -z "${EXPECT_TOTAL:-}" ]; then
    print -u2 -- "用法: EXPECT_TOTAL=<n> $0 $MODE"
    exit 2
fi

# 顺序有讲究：NORUN 模式根本不需要可执行文件（它只解析已有日志），所以可执行性检查
# 必须放在 NORUN 分支之后。否则「App 未构建 + 只解析日志」这个合法场景会被前一步挡死。
if [ "$NORUN" = "1" ]; then
    if [ -z "${SELFTEST_NORUN_LOG:-}" ]; then
        print -u2 -- "SELFTEST_NORUN=1 需要显式指定日志目录：SELFTEST_NORUN_LOG=<目录>"
        print -u2 -- "  为什么必须显式：每轮日志名带 PID（防覆盖），不存在一个「默认路径」可读。"
        exit 2
    fi
    if [ ! -d "$SELFTEST_NORUN_LOG" ]; then
        print -u2 -- "SELFTEST_NORUN_LOG 不是已存在的目录: $SELFTEST_NORUN_LOG"
        exit 2
    fi
elif [ ! -x "$BIN" ]; then
    print -u2 -- "FAIL: 找不到可执行文件 $BIN（先跑 MiaoPet/build.sh）"
    exit 1
fi

# ---------------------------------------------------------------------------
# 2b) 注入 fixture：缺则补建，并显式声明建没建
# ---------------------------------------------------------------------------
# 为什么脚本要管这个：LOC 那条断言要求 location.json 的坐标与城市恰好对上，
# 而这两个文件的生命周期绑在 $TMPDIR 上，会被系统清理。新机器、清过临时目录、
# 或换了 TMPDIR，都会固定 26/27——那 1 项红得像"注入逻辑坏了"，
# 实际是"这台机器上没有那个文件"。
# 为什么不静默补：补了不说，「环境本来就齐备」与「脚本替你造好了环境」在输出上一样。
# 内容必须与文档（使用说明.md / README.md）逐字一致，否则文档教人手建、脚本又建一份不一样的，
# 两者会给出不同的判据结果。
ensure_fixture() {
    local path="$1" content="$2"
    if [ -e "$path" ]; then
        print -- "FIXTURE=$path (present)"
        return 0
    fi
    # 不带尾换行，与文档里的 printf '%s' 写法一致。set -C 下若这期间文件被别人建出来，
    # 重定向会失败 → 走下面的 FAIL 分支，不会覆盖别人刚建的文件。
    printf '%s' "$content" > "$path" || {
        print -u2 -- "FAIL: 无法补建注入 fixture: $path"
        return 1
    }
    print -- "FIXTURE=$path (created)"
}

if [ "$NORUN" != "1" ] && [ "$MODE" != "settings" ]; then
    ensure_fixture "$_r/miaopet_test_location.json" \
        '{"lat":24.4798,"lon":118.0819,"city":"注入城市","region":"注入省","country":"中国"}' || exit 1
    ensure_fixture "$_r/miaopet_test_weather.json" \
        '{"kind":"sunny","temperature":22,"windKmh":8,"code":0,"city":"注入城市"}' || exit 1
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
    print -u2 -- "!! SELFTEST_NORUN=1：未启动 App，仅解析 $SELFTEST_NORUN_LOG 下的现有日志。此结果不构成执行证据。"
fi
if [ "$NORUN" != "1" ]; then
    # 一次性把「这次跑的是哪个二进制」钉在输出里：主判据是内容 sha256（.app 是构建产物，
    # 不是 git 制品，mtime 只作辅助——时间格式我们已经为它吵过两轮）。
    print -- "APP=$BIN sha256=$(shasum -a 256 "$BIN" 2>/dev/null | cut -d' ' -f1) mtime=$(stat -f '%Sm' -t '%Y-%m-%dT%H:%M:%SZ' "$BIN" 2>/dev/null)"
    print -- "LOGROOT=$_r（原值 TMPDIR=$TMPDIR）"
fi

# 把 $st 翻译成人话。不许只打数字：143 是「我们自己杀的」，报成崩溃会让下一个人去查 App。
describe_st() {
    case "$1" in
        0)   print -r -- "跑完但没到 RESULT（进程正常结束，缺 RESULT 行）" ;;
        2)   print -r -- "App exit=2：配置被拒（文件名不合法 / 日志根不合格 / 日志已存在），详见下方 App stderr" ;;
        143) print -r -- "超时前未写入日志（进程是本脚本 kill 的，不是崩溃、不是被信号杀）" ;;
        *)   print -r -- "App exit=$1 异常退出" ;;
    esac
}

# 只打印 diag 里能解释失败的那几行，避免把整个 stderr 倒给读的人
print_diag() {
    local diag="$1"
    [ -f "$diag" ] || return 0
    local hits
    hits=$(grep -E 'SELFTEST_LOG=|SELFTEST_LOG_REJECTED=|SELFTEST_LOG_UNWRITABLE=|SELFTEST_LOG_EXISTS=|SELFTEST_LOG_MISSING=|TMPDIR ' "$diag" 2>/dev/null)
    if [ -n "$hits" ]; then
        print -r -- "$hits" | sed 's/^/    App stderr: /' >&2
    elif [ -s "$diag" ]; then
        print -u2 -- "    App stderr 前 3 行："
        head -3 "$diag" | sed 's/^/      /' >&2
    fi
}

# run_one <flag> <tag> <expect> <本轮唯一日志名> <NORUN 下读的固定名>
run_one() {
    local flag="$1" tag="$2" expect="$3" name="$4" norun_name="$5"
    local log="$_r/$name"
    local diag="$_r/selftest_stderr.$$.$tag.log"
    local st=0

    require_pos_int "$expect" "expect($tag)"

    if [ "$NORUN" = "1" ]; then
        # NORUN 下不能用本轮唯一名：那个名字里的 $$ 是本次脚本的 PID，
        # 而日志是别的一次运行产生的，PID 必然不同 → 永远找不到文件。
        # 所以 NORUN 读的是「那个目录下约定的固定名」，这也是它必须显式给目录的原因。
        log="$SELFTEST_NORUN_LOG/$norun_name"
    else
        # 脚本**不预建**日志：守卫只剩一处，就是 App 的 open(O_EXCL)。
        # 预建会让 App 的 O_EXCL 必然 EEXIST —— 同一份守卫装两处，第一处把第二处变成恒失败，
        # 而失败文案会指向"文件名被拒"，真因是"我们自己先把文件建了"。
        # 「目标已存在」这一格改由 App 打 SELFTEST_LOG_EXISTS=<path> 并 exit 2，
        # 脚本这边只负责把 stderr 收进 $diag 再转述（见 print_diag）。
        MIAOPET_SELFTEST_LOG="$name" "$BIN" "$flag" >/dev/null 2>"$diag" &
        local pid=$!

        local i
        for (( i = 0; i < TIMEOUT * 2; i++ )); do
            grep -q '=== RESULT' "$log" 2>/dev/null && break
            sleep 0.5
        done
        kill "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
        st=$?
    fi

    # 断言 0：App 真的写了我要的那个文件吗？——先排除「写 A 读 B」，否则后面全是假结论。
    if [ "$NORUN" = "1" ]; then
        print -u2 -- "NORUN：不校验首行回报（未启动 App，无从回报）"
    else
        if [ ! -s "$log" ]; then
            print -u2 -- "FAIL[$tag]: 日志为空：$(describe_st "$st")  文件=$log"
            print_diag "$diag"
            return 1
        fi
        local head1
        head1=$(sed -n '1p' "$log" 2>/dev/null)
        case "$head1" in
            SELFTEST_LOG=*)
                ;;
            *)
                print -u2 -- "FAIL[$tag]: App 未回报路径（首行不是 SELFTEST_LOG=…）: $head1"
                print -u2 -- "  这既不是「写对了」也不是「崩了」：只说明它没打回报行，不能据此判断其余。"
                print_diag "$diag"
                return 1
                ;;
        esac
        local app_devino my_devino
        app_devino="${head1##*devino=}"
        my_devino=$(stat -f '%d:%i' "$log" 2>/dev/null)
        if [ "$app_devino" != "$my_devino" ]; then
            print -u2 -- "FAIL[$tag]: 我读的不是 App 写的那个文件"
            print -u2 -- "  脚本路径      = $log"
            print -u2 -- "  App 回报路径  = $(print -r -- "$head1" | sed -E 's/^SELFTEST_LOG=([^ ]*).*/\1/')"
            print -u2 -- "  App 回报 devino = $app_devino"
            print -u2 -- "  我读到 devino   = $my_devino"
            return 1
        fi
    fi

    # 断言 1：日志里必须有 RESULT 行
    local line
    line=$(grep -oE '=== RESULT [0-9]+/[0-9]+ PASS ===' "$log" 2>/dev/null | tail -1)
    if [ -z "$line" ]; then
        # NORUN 下这里没有"进程"可言：套用 describe_st 的进程语义会说「进程正常结束」，
        # 而本次根本没启动过进程。缺文件是唯一可能的解释，必须直说。
        if [ "$NORUN" = "1" ]; then
            print -u2 -- "FAIL[$tag]: NORUN 要解析的日志为空或不存在  文件=$log"
            print -u2 -- "  这不是「自测失败」：是 $SELFTEST_NORUN_LOG 下没有约定的固定名文件。"
            print -u2 -- "  固定名只在 App 不传 MIAOPET_SELFTEST_LOG 时才产生（它会把路径打到 stdout）。"
            return 1
        fi
        print -u2 -- "FAIL[$tag]: 无 RESULT 行（$(describe_st "$st")）。日志尾部："
        tail -5 "$log" 2>/dev/null | sed 's/^/    /' >&2
        [ "$NORUN" != "1" ] && print_diag "$diag"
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

# ---------------------------------------------------------------------------
# 3) 执行
# ---------------------------------------------------------------------------
if [ "$MODE" = "both" ]; then
    run_one "--selftest-emotion"  emotion  "${EMOTION_TOTAL:-27}"  "miaopet_selftest_emotion.$$.log"  "miaopet_selftest_emotion.log"  || exit 1
    run_one "--selftest-settings" settings "${SETTINGS_TOTAL:-12}" "miaopet_selftest_settings.$$.log" "miaopet_selftest_settings.log" || exit 1

    if [ "$NORUN" = "1" ]; then
        EMO_LOG="$SELFTEST_NORUN_LOG/miaopet_selftest_emotion.log"
        SET_LOG="$SELFTEST_NORUN_LOG/miaopet_selftest_settings.log"
    else
        EMO_LOG="$_r/miaopet_selftest_emotion.$$.log"
        SET_LOG="$_r/miaopet_selftest_settings.$$.log"
    fi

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
        exit 3
    fi
    print -- "PASS[isolate]: 两份日志各含自己的专属 marker，互不混入"
    print -- "  日志：$EMO_LOG"
    print -- "        $SET_LOG"
    exit 0
fi

# EXPECT_TOTAL 的存在性在上面（参数解析处）已经判过，这里只依赖它非空。
run_one "$FLAG" "$MODE" "$EXPECT_TOTAL" "miaopet_selftest.$$.log" "miaopet_selftest.log" || exit 1

# NORUN 通过必须用不同的退出码：CI 只读退出码，输出层的 -NORUN 标记机器看不见。
# 否则「仅解析日志」拿到的证书与「真跑通过」一模一样。
if [ "$NORUN" = "1" ]; then
    exit 3
fi
exit 0
