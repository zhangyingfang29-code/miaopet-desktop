# 摸鱼喵 MiaoPet · 桌面宠物（学习版 v1.0）

> ## ⚠️ 使用前必读：代码与素材均不可商用
>
> **源代码、构建脚本、文档、程序合成音效 → PolyForm Noncommercial 1.0.0**：可非商业地使用、修改、闭源分发，**禁止商业用途**；分发时须随附本条款或其 URL（比 MIT 多一步）。
>
> **角色形象与图像素材（动画帧序列、976 张表情贴片）→ 保留所有权利、禁止商业用途。** 形象取自 **WorkBuddy 图鉴**，版权归原权利人所有；作者对这些素材**不享有著作权，也无权授权给你**，不代表官方立场。
>
> 两份条款各管一层：[`LICENSE`](LICENSE)（PolyForm Noncommercial 1.0.0）｜[`LICENSE-ASSETS`](LICENSE-ASSETS)（素材）｜[`免责与授权声明.md`](免责与授权声明.md)（白话说明）

> **许可变更（2026-12-14）**：v1.0 首发（`8e16a9b`）的 `LICENSE` 为 **MIT**，其副本按自带许可**继续有效**（作者无法收回已发出的授权）。**自本版本起**代码与脚本不再按 MIT 授权，改按 [`LICENSE`](LICENSE)（**PolyForm Noncommercial 1.0.0**）授权，**禁止商业用途**。素材条款（`LICENSE-ASSETS`）本次无变化。

原生 Swift + AppKit · 零第三方依赖 · macOS 13+ · 2,653 行手写代码 · 976 张表情贴片

---

## 一、这东西是什么

一只趴在你 macOS 桌面右下角的喵。它会呼吸、眨眼、抱锦鲤打盹；天气画在它脸上；电脑内存吃紧时它会变身；你用鼠标撸它，它才轻声回应。

不抢焦点、不进 Dock、不弹广告式窗口。它按"陪你办公"定位：WorkBuddy 在，它就在；WorkBuddy 退出，它跟着离开。

它是一份**完整的工程示范**：如何在 macOS 上从零写一个无边框悬浮窗宠物 App，把"动画帧调度 / 网络请求 / 情绪状态机 / 图形绘制 / 系统集成"这几件事串起来。

![天气画在脸上](docs/天气表情对应_样张.png)

<sub>同一只喵，只换眼型、氛围色与角标：晴天日光、雨丝、雪点、高温热浪都是轻量特效，不遮挡主体。（样张由 `--export-visual` 离屏导出后拼图）</sub>

---

## 二、一分钟跑起来

### 方式 A：用编译好的成品（推荐，不用装 Xcode）

```bash
# 解压「摸鱼喵_开箱即用版_v1.0.zip」
# 双击 2-启动摸鱼喵.command
```

首次打开若提示"无法验证开发者"，右键点 `摸鱼喵.app` → 打开 → 仍要打开，或将项目目录加入系统设置 → 隐私与安全性 → 仍要打开。

### 方式 B：从源码编译（需要 Xcode Command Line Tools）

```bash
xcode-select --install          # 若尚未安装
cd 摸鱼喵_MiaoPet_v1.0_学习版
./1-首次编译.command             # 等价于 MiaoPet/build.sh
./2-启动摸鱼喵.command
```

编译产物为根目录下的 `摸鱼喵.app`（约 56 MB，其中 48 MB 是表情贴片素材）。

### 停止与卸载

| 操作 | 方式 |
| --- | --- |
| 退出 | 双击 `3-停止摸鱼喵.command`，或在喵身上右键 → 退出 |
| 停用跟随启动 | 双击 `卸载跟随守卫.command` |
| 彻底删除 | 退出喵 → 删掉整个文件夹 → 删除 `~/Library/LaunchAgents/com.moyu.miaopet.guard.plist` |

---

## 三、它能干什么

| 能力 | 说明 |
| --- | --- |
| 桌面常驻 | `LSUIElement` 无边框悬浮窗，不进 Dock、不抢焦点；拖到任意位置，重启后记住坐标 |
| 逐帧动画 | 摸鱼形态（趴姿抱锦鲤）48 帧待机 + 26 帧动作；战斗形态 24 + 24 帧，全部原生透明 PNG |
| 天气感知 | IP 定位（`ip-api.com`）→ Open-Meteo 免 key 接口取实时天气；只请求一次，失败静默降级 |
| 天气画在脸上 | 晴天惊喜眼、雨天水润眼、下雪星星眼、高温眯眼、降温温柔眼、雾霾笑眼；8 种天气配中文单字角标（晴/云/雨/暴雨/降温/大风/高温/雪/雾） |
| 二十四节气 | 寿星公式本地计算节气，不联网也能算；节气当天有一句专属关怀 |
| 情绪状态机 | 8 种情绪 → 8 组表情贴片（angry / curious / excited / shocked / shy / sleepy / smile / teary），四道闸门防止打扰 |
| 内存压力变身 | 读 `kern.memorystatus_vm_pressure_level`：warning/critical 持续 15 秒 → 变身和平精英喵；normal 持续 20 秒 → 变回；中间留滞回带防抖 |
| 整点关怀 | 可在设置里限定生效时段，到点说一句话；免打扰模式下完全静默 |
| 可撸可拖 | 鼠标按住揉它会呼噜，单击会喵一声；长按不再误触发拖拽 |
| 右键设置 | 工作/休息切换、免打扰、形态模式、整点时段、提示音、音量、透明度、开机自启，全部 `UserDefaults` 持久化 |
| 跟随 WorkBuddy | 宿主退出 2 秒内自动退出；配合 launchd 守卫（每 3 秒巡检）在宿主启动时自动拉起 |

---

## 四、目录里都有什么

```
摸鱼喵_MiaoPet_v1.0_学习版/
├── README.md                    ← 你正在看的这页
├── LICENSE                      ← 代码许可：PolyForm Noncommercial 1.0.0（禁止商用）
├── LICENSE-ASSETS               ← 图像素材条款：保留所有权利、禁止商用
├── THIRD-PARTY-NOTICES.md       ← 第三方致谢表：用了谁的东西、改了没改、随不随库分发
├── SECURITY.md                  ← 网络行为、系统副作用、权限需求、私密报告渠道
├── 免责与授权声明.md              ← IP 形象、素材来源、责任边界，必读
├── 使用说明.md                   ← 逐版功能说明 + 变更记录 + 自测章节
├── .gitignore                   ← 排除构建产物、日志、自测注入文件、敏感词表
├── tools/
│   ├── precommit_sensitive_scan.sh  ← 敏感信息扫描（绝对路径/邮箱/手机号/密钥）
│   └── install-hooks.command        ← 装 pre-commit + pre-push 钩子
├── 1-首次编译.command            ← 调 MiaoPet/build.sh 编译出 .app
├── 2-启动摸鱼喵.command
├── 3-停止摸鱼喵.command
├── 安装跟随守卫.command          ← 生成并加载 launchd plist（路径自动适配）
├── 卸载跟随守卫.command
├── miaopet_guard.sh             ← 守卫主逻辑：宿主在→拉起喵；宿主退→关喵
├── miaopet_daemon.sh            ← 免 launchd 的循环版守卫
├── MiaoPet/                     ← 源码工程
│   ├── Sources/
│   │   ├── main.swift           ← 窗口/动画/变身/交互/整点/菜单/设置/自测（1,600 行）
│   │   ├── EmotionSystem.swift  ← 定位+天气+节气+情绪状态机（638 行）
│   │   └── EmotionVisual.swift  ← 眼型贴片/氛围光晕/天气特效/角标（415 行）
│   ├── Sources/NOTICE.md        ← 声明零第三方代码 + 逐文件职责
│   ├── Resources/
│   │   ├── NOTICE.md            ← 素材来源/改动/权利归属（本目录不适用本仓库许可）
│   │   ├── idle/ action/        ← 摸鱼形态帧（48 / 26）
│   │   ├── battle_idle/ battle_action/  ← 战斗形态帧（24 / 24）
│   │   ├── expression_patches/  ← 8 情绪 × 4 动作 = 976 张表情贴片
│   │   ├── eyes.json            ← 眼型几何定义
│   │   ├── static.png / battle_static.png
│   │   └── purr.wav / meow.wav  ← 程序合成音效（generate_sounds.py）
│   ├── Info.plist
│   ├── build.sh                 ← 一键编译 + 资源拷贝 + 校验
│   └── generate_sounds.py       ← 无版权风险的音效合成脚本
├── docs/                        ← 设计与实现文档（附 NOTICE.md：原创声明与引用规则）
│   ├── 摸鱼版WorkBuddy桌面宠物_首版方案_v0.4.md
│   ├── 角色性格与天气节气情绪系统_设计_v1.0.md
│   ├── 表情天气对应规则设计_v1.0.md
│   └── 变身功能_设计与实现说明_v2.0.md
└── 内部测试证据/                 ← 自测日志与截图（附 NOTICE.md：截图内容范围声明）
```

---

## 五、调试与自测

App 内置了几个命令行入口，方便验证而不必手动等天气变化：

```bash
# 变身链路自测（模拟内存负载注入 "${TMPDIR%/}/miaopet_test_mem.txt"）
./摸鱼喵.app/Contents/MacOS/MiaoPet --selftest

# 情绪系统自测（27 项断言）
./摸鱼喵.app/Contents/MacOS/MiaoPet --selftest-emotion

# 设置持久化自测（12 项断言）
./摸鱼喵.app/Contents/MacOS/MiaoPet --selftest-settings

# 8 表情巡览：桌面依次展示，每个停留 3 秒
./摸鱼喵.app/Contents/MacOS/MiaoPet --demo-emotions

# 强制形态
./摸鱼喵.app/Contents/MacOS/MiaoPet --form battle
./摸鱼喵.app/Contents/MacOS/MiaoPet --form idle
```

测试用的注入文件，方便模拟不同环境而不用真的等：

| 文件 | 用途 |
| --- | --- |
| `"${TMPDIR%/}/miaopet_test_mem.txt"` | 写一个负载分值（如 `90`），覆盖真实内存压力 |
| `"${TMPDIR%/}/miaopet_test_weather.json"` | 覆盖天气接口返回 |
| `"${TMPDIR%/}/miaopet_test_location.json"` | 覆盖 IP 定位结果 |

日志默认写到 `"${TMPDIR%/}/miaopet_selftest.log"`（本用户私有临时目录，不是全机共享的 `/tmp`）。
**通过 `tools/selftest-run.sh` 跑时，日志名带本轮 PID，路径以脚本输出里的 `PASS[...]: n/m（日志 <path>）` 为准**——不要照抄这里的默认名去 `cat`。

`tools/selftest-run.sh` 跑 emotion（含 `both`）时会**补建**上表前两个 json（缺则建、已存在不覆盖），并在输出里打 `FIXTURE=<path> (created|present)`。看到 `created` 就说明这一轮的结果依赖脚本替你搭好的环境——不是你机器上本来就有的。

> 注意：自测模式跑完断言后**进程不会自己退出**（它会继续以宠物身份待机），这是设计如此。看日志确认结果后按 `Ctrl+C` 结束，或直接关掉该终端。
>
> 另注：日志文件**不会被覆盖**。同一路径已存在时 App 直接 `exit 2` 并打印 `SELFTEST_LOG_EXISTS=<path>`（配置错误，不是自测未通过）。想重跑同一项，先删掉旧日志，或加 `MIAOPET_SELFTEST_LOG=<新名字>`（只收纯文件名：≤64 字符，仅 `A-Za-z0-9._-`，不以 `-` 开头）。用 `tools/selftest-run.sh` 则不必管：它每轮传一个带 PID 的新名字。

---

## 六、许可（Licensing）

> 这一节单独成章，是为了把话说清楚：**哪些东西是我的、我给了你什么、哪些东西不是我的、我根本无权给你。**

### 6.1 两句话

- **本仓库自有部分**（代码、脚本、文档、程序合成音效）→ 适用 [`LICENSE`](LICENSE)：**PolyForm Noncommercial 1.0.0**。可非商业地使用、修改、闭源分发；**禁止商业用途**，分发须随附本条款或其 URL。
- **`MiaoPet/Resources/` 下的图像素材**（角色形象帧序列、976 张表情贴片）→ **不在代码许可范围内**，适用 [`LICENSE-ASSETS`](LICENSE-ASSETS)：保留所有权利、**禁止商业用途**。著作权归 **WorkBuddy 图鉴及原权利人**，本项目**不主张、也无权授予**任何权利。

### 6.2 许可分层表

| 层 | 具体内容 | 适用条款 | 你可以 | 你不可以 |
| --- | --- | --- | --- | --- |
| 代码 | `MiaoPet/Sources/*.swift`、`build.sh`、`tools/` | **PolyForm NC 1.0.0** | 非商业地读、跑、改、闭源再分发 | 任何商业用途；分发时不随附条款/URL |
| 文档 | `README.md`、`使用说明.md`、`docs/` | **PolyForm NC 1.0.0** | 非商业地引用、转载，随附条款或 URL | 商业使用；声称作者是你 |
| 音效 | `purr.wav`、`meow.wav`（程序合成） | **PolyForm NC 1.0.0** | 非商业地随项目用、单独用 | 任何商业用途 |
| **形象** | `Resources/` 全部图像 | **LICENSE-ASSETS** | 仅随本项目运行、非商业截图 | 提取再用、做周边、商用、训练语料 |
| 数据 | 天气、定位结果 | 上游接口条款 | 运行时调用 | 缓存、打包、形成衍生数据库 |
| 系统 | Apple 框架 | Apple 开发协议 | 正常调用 | — |

### 6.3 明确划出不归我授权的部分

**代码许可（PolyForm Noncommercial 1.0.0）只覆盖代码与文档，不覆盖 `MiaoPet/Resources/` 下的任何图像素材。** 本项目对这些素材**不享有著作权，也不授予你任何权利**，更不替权利人作出任何表态；素材条款单独写在 [`LICENSE-ASSETS`](LICENSE-ASSETS)。

这不是客套话：**不写这一句，就等于我在替别人授权**，反而要承担虚假授权的责任。完整表述见 [`免责与授权声明.md`](免责与授权声明.md)。

**一个必须提醒的坑**：代码与素材**都不可商用**（`8e16a9b` 及之前的副本仍按其自带 MIT 生效）。你若把本仓库代码用进自己的产品，请先把 `Resources/` 下的形象素材全部替换掉（换成你自己的猫、自己的贴片），否则仍在动 WorkBuddy 图鉴的形象权利——代码许可保护不了你。

同时明确：**官方原始素材文件（`.webm` / `.apng`）不随本仓库分发**，仓库内只有处理后的派生帧序列；若你需要原始文件重新生成，请自行从 WorkBuddy 图鉴获取。

### 6.4 逐目录 NOTICE（可核查，不是空口致谢）

| 位置 | 说明 |
| --- | --- |
| [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md) | **总表**：逐项写明"使用还是参考""随库还是上游""无改动还是做了改动" |
| [`MiaoPet/Resources/NOTICE.md`](MiaoPet/Resources/NOTICE.md) | 图像素材的来源、5 步改动、权利归属、禁止提取 |
| [`MiaoPet/Sources/NOTICE.md`](MiaoPet/Sources/NOTICE.md) | 声明零第三方代码，逐文件职责与行数 |
| [`docs/NOTICE.md`](docs/NOTICE.md) | 文档原创声明、"参考而非使用"的边界、引用规则 |
| [`内部测试证据/NOTICE.md`](内部测试证据/NOTICE.md) | 截图内容范围（无桌面、无真实数据） |
| [`SECURITY.md`](SECURITY.md) | 网络行为、系统副作用、权限需求、私密报告渠道 |

### 6.5 你可以 / 你不可以

| 你可以 | 你不可以 |
| --- | --- |
| 下载、阅读、运行、学习、修改、**商用**这份代码 | 把**形象素材**用于任何商业用途 |
| 把代码内置进你的商业产品（**前提：替换掉全部形象素材**） | 单独提取角色形象、表情贴片用于其他项目或商品 |
| 闭源分发你基于代码的修改版 | 删除版权声明与许可声明后再分发 |
| 换成自己的 IP 形象，得到一个无第三方权利负担的版本 | 声称这是你的原创作品，或你拥有该 IP 形象权利 |
| 提 issue / 建议 | 以本项目名义上架商店，或声称代表 WorkBuddy 官方 |

### 6.6 关于联网与系统影响

本项目**不承诺全流程离线**：天气与定位必须联网（`ip-api.com`、`api.open-meteo.com`）；装了跟随守卫会创建 `launchd` 服务并可能结束进程。这些行为的完整清单与撤销方式，写在 [`SECURITY.md`](SECURITY.md) 第二、三节——**运行前建议看一眼**。

**免责**：代码与素材均按"现状"提供，不保证无缺陷。因使用本作品造成的任何直接或间接损失（含系统异常、数据丢失、账号风险、因形象素材引发的权利纠纷），作者不承担责任。天气数据来自第三方公开接口，可用性由其自行保证。

---

## 七、已知限制

- 只在 Apple Silicon + macOS 14/15 上实测过；Intel 机与更早系统未验证（`LSMinimumSystemVersion` 写的是 13.0）。
- 未做代码签名与公证，他人机器首次打开需要手动放行。
- IP 定位走 `ip-api.com` 的免费 HTTP 接口，可能限流；失败时静默降级为"无天气"，不影响其他功能。
- 语音是程序合成的呼噜/喵声，**不是**真实猫叫录音；想换成真实音频，替换 `Resources/purr.wav`、`meow.wav` 即可（注意版权）。
- 跟随启动依赖 launchd 服务首次加载。若当前会话无 GUI launchd 权限，plist 会在下次登录时自动生效；App 内建的"宿主退出即退出"这一层不受影响。

---

## 八、写在最后

做这东西的起因很简单：想验证一个想法——**桌面宠物真正难的不是画一只猫，而是"存在感的分寸"**。它要一直在，但不能吵；要有反应，但不能打断；要表达情绪，但不能让你觉得被监视。

所以代码里花了大量篇幅在"克制"上：四道闸门控制气泡弹不弹、滞回带控制形态不来回跳、免打扰模式一路静音到底、启动不弹气泡、不抢焦点不进 Dock。

如果你也在做类似的东西，希望这份代码能省你几天。用得上就拿走，用不上也欢迎看看思路。

> 再次提醒：**代码与角色形象/图像素材均禁止商业用途**（`8e16a9b` 及之前的副本仍按其自带 MIT 生效），版权归 WorkBuddy 图鉴及原权利人所有，作者无权代其授权。
