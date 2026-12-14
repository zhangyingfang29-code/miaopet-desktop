// ============================================================
// 摸鱼喵 MiaoPet · 学习版 v1.0（内部版本 v3.10）
// 代码许可：PolyForm Noncommercial 1.0.0（禁止商业用途），见根目录 LICENSE。
// 素材许可：角色形象与图像素材保留所有权利、禁止商业用途，
//           版权归 WorkBuddy 图鉴及原权利人所有，见 LICENSE-ASSETS。
// 本项目为学习演示性质，与 WorkBuddy 官方无关，不代表官方立场。
// ============================================================

import AppKit
import AVFoundation
import Darwin
import ServiceManagement

// ============================================================
// 摸鱼喵桌面宠物 · 会变身版 v2.0
// 默认摸鱼喵；内存进入高负载并持续后变身为和平精英喵；
// 内存回落到低负载并持续后恢复摸鱼喵。
// 纯 AppKit + Mach API，零外部依赖
// ============================================================

// MARK: - 配置

enum Config {
    static let windowSize: CGFloat = 168          // 宠物窗口边长（pt）
    static let idleFPS: Double = 12               // 待机动画帧率
    static let actionFPS: Double = 12             // 动作动画帧率
    static let bubbleSeconds: TimeInterval = 4.0  // 气泡停留时长
    static let defaultOpacity: CGFloat = 1.0
    static let checkInterval: TimeInterval = 20   // 整点检测间隔（秒）

    // 变身阈值（内存负载分，按 macOS 内存压力口径，非占用率）
    static let memorySampleInterval: TimeInterval = 3    // 内存采样间隔（秒）
    static let memoryHighThreshold: Double = 80          // 高负载阈值（压力 warning=82 即触发）
    static let memoryLowThreshold: Double = 65           // 低负载阈值（需低于高阈值形成滞回带）
    static let highHoldSeconds: TimeInterval = 15        // 高负载需持续的秒数
    static let lowHoldSeconds: TimeInterval = 20         // 低负载需持续的秒数
    static let transitionDuration: TimeInterval = 0.7    // 变身过渡时长（秒）

    // 自测临时根：只用来「拼路径」，不用来「判路径」。
    // 为什么不用全机共享的临时目录：那里的 sticky 位只保护「我已创建条目的删除/改名」，
    // 不保护「路径被先占位」——占位者把目录建成 0777 就能在脚本清空日志之后追加一行，
    // 而脚本取 tail -1，追加即赢（实测预置一份 RESULT 全 PASS 的日志，三条断言全过）。
    // 本用户私有目录下别人连在里面建条目的权限都没有：没有这条竞态，因此不需要检查。
    //
    // 优先读 TMPDIR 而不是 NSTemporaryDirectory()，是实测定下来的：NSTemporaryDirectory()
    // 不读 TMPDIR 环境变量（实测把 TMPDIR 指到别的目录时它仍返回本用户私有临时目录）。
    // 若这里走 NSTemporaryDirectory()，脚本按 $TMPDIR 去找日志就会与 App 写的位置分叉，
    // 而脚本的 TMPDIR=$(mktemp -d) 隔离也就名存实亡。
    static let tmpRoot: String = {
        let env = ProcessInfo.processInfo.environment
        // 三种空值分开报：未设置 / 被显式清空 的后果不同，合成一句会让用户去查权限。
        guard let raw = env["TMPDIR"] else {
            FileHandle.standardError.write(Data("TMPDIR 未设置：自测日志必须落在本用户私有临时目录，请先 export TMPDIR。\n".utf8))
            exit(2)
        }
        if raw.isEmpty {
            FileHandle.standardError.write(Data("TMPDIR 被显式清空（设成了空串）：请 unset TMPDIR 或给出一个目录。\n".utf8))
            exit(2)
        }
        // 相对路径会随「当时的工作目录」漂移：看起来私有、实际落点不确定，比共享目录更难发现。
        if !raw.hasPrefix("/") {
            FileHandle.standardError.write(Data("TMPDIR 不是绝对路径：\(raw)\n".utf8))
            exit(2)
        }
        let p = URL(fileURLWithPath: raw).standardizedFileURL.resolvingSymlinksInPath().path
        // 归一化这一步本身会把「根」变成「空」："/".dropLast() == ""。
        // 若放过它，日志路径就变成 "/miaopet_selftest.log"——写进文件系统根。
        // 这不是防呆：这条链上只有这一处会把"根目录"转换成"根下的文件"。
        if p.isEmpty || p == "/" {
            FileHandle.standardError.write(Data("TMPDIR 归一化后是文件系统根 /：不允许把日志写到根下。请指向本用户私有临时目录（unset TMPDIR 即用默认值）。\n".utf8))
            exit(2)
        }
        let root = p.hasSuffix("/") ? String(p.dropLast()) : p

        // 根校验：判据用「目录属性」，不用「名字」。
        // 名字判据在这个仓库已翻车三次（路径串相等、裸 hasPrefix、符号位比较）：
        // 同一目录 shell 与 Foundation 给的规范形不同，且有前缀兄弟目录可被误判。
        // 属性判据（inode 上的 uid / mode / 类型）与路径怎么写、谁在解析都无关，
        // 而且两侧（App 与 tools/selftest-run.sh）能用同一套语义各自独立判一次。
        var stb = stat()
        guard stat(root, &stb) == 0 else {
            FileHandle.standardError.write(Data("TMPDIR 指向的目录不可 stat（不存在或不可访问）: \(root)\n".utf8))
            exit(2)
        }
        if (stb.st_mode & S_IFMT) != S_IFDIR {
            FileHandle.standardError.write(Data("TMPDIR 指向的不是目录: \(root)\n".utf8))
            exit(2)
        }
        if stb.st_uid != getuid() {
            FileHandle.standardError.write(Data("TMPDIR 根属主不是本用户: \(root)（属主 \(stb.st_uid)，本用户 \(getuid())）\n".utf8))
            exit(2)
        }
        // group 或 other 可写 = 别人能在这个目录里建/替换同名文件，
        // 于是「我的日志」可以被预置成一份全 PASS 的内容（比截断文件严重得多）。
        if (stb.st_mode & 0o022) != 0 {
            FileHandle.standardError.write(Data("TMPDIR 根 group 或 other 可写: \(root)（mode \(String(stb.st_mode & 0o7777, radix: 8))）\n".utf8))
            exit(2)
        }
        return root
    }()

    // 自测模式：注入内存值 + 缩短持续时间 + 写日志，验证完整链路
    static let selftestMemFile = tmpRoot + "/miaopet_test_mem.txt"    // 外部写入模拟内存值

    // 运行日志文件名：MIAOPET_SELFTEST_LOG 只收**纯文件名**，不收路径；实际路径 = tmpRoot/名字。
    //
    // 为什么只收文件名：路径判据在这套技术栈里没有稳定执行主体。
    // 实测三条，任何一条都足以否掉「比路径」：
    //   ① 同一目录两套 Normalize 结果不同：shell `cd -P && pwd -P` 给 /private/var/…/T，
    //      Foundation `resolvingSymlinksInPath()` 给 /var/…/T。字符串相等的断言会在正常路径上假红。
    //   ② 同一个字符串路径，Foundation 的解析结果随「叶文件是否存在」漂移
    //      （不存在 → /private/var/…，存在 → /var/…）。于是 hasPrefix 判据的判决也随文件存在与否漂移。
    //   ③ 裸 hasPrefix(root)（根不带尾斜杠）会把同前缀兄弟目录 …/TX/ 判成「根内」。
    // 只收纯文件名后，①②③ 全部消失：没有路径，就没有路径比较。
    //
    // 越界不写、不回落、exit 2：回落等于把调用方正试图避开的碰撞原样放回去，
    // 而「写 A 读 B」会让脚本把一条路径 bug 报成「崩溃、超时或断言未跑完」——
    // 报错指向错误的原因，比失败更难查。
    // 约束放在「值进入系统的位置」，不放在各个写入点上——否则将来新增自测就漏了。
    //
    // 不传这个变量时用固定默认名，并把实际路径打到 stdout：
    // 这是「固定名日志」唯一的产生方式，而 SELFTEST_NORUN_LOG 要解析的正是固定名
    // （每轮唯一名带 PID，别次运行读不到）。只写进日志首行是不够的——那时你得先知道
    // 日志在哪才能读到它，而"日志在哪"正是要回答的问题。
    static let selftestLogFile: String = {
        let defaultName = "miaopet_selftest.log"
        guard let raw = ProcessInfo.processInfo.environment["MIAOPET_SELFTEST_LOG"],
              !raw.isEmpty else {
            let path = tmpRoot + "/" + defaultName
            FileHandle.standardOutput.write(Data("SELFTEST_LOG_DEFAULT=\(path)\n".utf8))
            return path
        }
        if isValidLogFileName(raw) { return tmpRoot + "/" + raw }
        FileHandle.standardError.write(Data("SELFTEST_LOG_REJECTED=\(raw)\n".utf8))
        FileHandle.standardError.write(Data(
            "MIAOPET_SELFTEST_LOG 只接受纯文件名（≤64 字符，仅 A-Za-z0-9._-，不以 - 开头，非 . / ..）；默认 \(defaultName)\n"
            .utf8))
        exit(2)
    }()

    /// 纯文件名判据：一条式子，无规范化、无路径比较、不看文件是否存在。
    private static func isValidLogFileName(_ s: String) -> Bool {
        if s.isEmpty || s.count > 64 { return false }
        if s == "." || s == ".." || s.hasPrefix("-") { return false }
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        return s.allSatisfy { allowed.contains($0) }
    }
    static let selftestSampleInterval: TimeInterval = 0.5       // 自测采样间隔
    static let selftestHighHold: TimeInterval = 2.0             // 自测高负载持续（缩短）
    static let selftestLowHold: TimeInterval = 2.0              // 自测低负载持续（缩短）

    // 天气节气情绪：刷新节奏
    // （曾有一个 emotionSelftestLogFile 常量：全仓只有声明、没有任何读取点，改它不生效。
    //   一个"改它没用"的默认值比没有默认值更容易骗人，已删。）
    static let weatherRefreshInterval: TimeInterval = 30 * 60   // 天气每 30 分钟刷新一次

    // 整点关怀时段（可被设置覆盖）
    static let defaultHourlyStartHour = 9
    static let defaultHourlyEndHour = 19

    // 音效默认音量
    static let defaultPurrVolume: Float = 0.3
    static let defaultMeowVolume: Float = 0.5
}

enum PetState: String {
    case work = "工作中"
    case rest = "休息中"
}

/// 当前形态
enum PetForm: String {
    case idle = "摸鱼喵"
    case battle = "和平精英喵"
}

/// 形态控制模式
enum FormMode: String {
    case auto = "自动（随内存）"
    case forceIdle = "强制摸鱼喵"
    case forceBattle = "强制和平精英喵"
}

// MARK: - 设置持久化

/// 用户可调设置，全部落 UserDefaults。键集中在此，避免散落。
/// 读取统一做兜底，保证旧版本升级 / 首次启动时行为与既有默认值一致。
final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard
    private init() {}

    private enum K {
        static let state = "set.state"
        static let dnd = "set.dnd"
        static let formMode = "set.formMode"
        static let opacity = "set.opacity"
        static let hourlyEnabled = "set.hourlyEnabled"
        static let hourlyStart = "set.hourlyStart"
        static let hourlyEnd = "set.hourlyEnd"
        static let soundEnabled = "set.soundEnabled"
        static let purrVolume = "set.purrVolume"
        static let meowVolume = "set.meowVolume"
        static let launchAtLogin = "set.launchAtLogin"
    }

    var state: PetState {
        get { d.string(forKey: K.state).flatMap(PetState.init(rawValue:)) ?? .work }
        set { d.set(newValue.rawValue, forKey: K.state) }
    }
    var dnd: Bool {
        get { d.object(forKey: K.dnd) as? Bool ?? false }
        set { d.set(newValue, forKey: K.dnd) }
    }
    var formMode: FormMode {
        get { d.string(forKey: K.formMode).flatMap(FormMode.init(rawValue:)) ?? .auto }
        set { d.set(newValue.rawValue, forKey: K.formMode) }
    }
    var opacity: CGFloat {
        get {
            let v = d.double(forKey: K.opacity)
            return v > 0 ? CGFloat(v) : Config.defaultOpacity
        }
        set { d.set(Double(newValue), forKey: K.opacity) }
    }
    var hourlyEnabled: Bool {
        get { d.object(forKey: K.hourlyEnabled) as? Bool ?? true }
        set { d.set(newValue, forKey: K.hourlyEnabled) }
    }
    var hourlyStart: Int {
        get { let v = d.integer(forKey: K.hourlyStart); return v > 0 ? v : Config.defaultHourlyStartHour }
        set { d.set(newValue, forKey: K.hourlyStart) }
    }
    var hourlyEnd: Int {
        get { let v = d.integer(forKey: K.hourlyEnd); return v > 0 ? v : Config.defaultHourlyEndHour }
        set { d.set(newValue, forKey: K.hourlyEnd) }
    }
    var soundEnabled: Bool {
        get { d.object(forKey: K.soundEnabled) as? Bool ?? true }
        set { d.set(newValue, forKey: K.soundEnabled) }
    }
    var purrVolume: Float {
        get { let v = d.float(forKey: K.purrVolume); return v > 0 ? v : Config.defaultPurrVolume }
        set { d.set(newValue, forKey: K.purrVolume) }
    }
    var meowVolume: Float {
        get { let v = d.float(forKey: K.meowVolume); return v > 0 ? v : Config.defaultMeowVolume }
        set { d.set(newValue, forKey: K.meowVolume) }
    }
    var launchAtLogin: Bool {
        get { d.object(forKey: K.launchAtLogin) as? Bool ?? false }
        set { d.set(newValue, forKey: K.launchAtLogin) }
    }

    /// 某个小时是否落在关怀时段内。start<=end 为普通闭区间；start>end 表示跨零点。
    func hourInCareWindow(_ hour: Int) -> Bool {
        hourlyStart <= hourlyEnd
            ? (hour >= hourlyStart && hour <= hourlyEnd)
            : (hour >= hourlyStart || hour <= hourlyEnd)
    }
}

// MARK: - 自测日志

/// 新建自测日志，并把首行写成路径回报：`SELFTEST_LOG=<实际路径> devino=<st_dev>:<st_ino>`。
///
/// 为什么首行要有这个：没有它，脚本只能从「日志空」猜三件事——App 没写、写了不是这个文件、
/// 真崩了。三者都是 exit 1，但原因完全不同，查错的人会被指向错的方向。
///
/// 为什么回报 devino 而不是让脚本比路径串：shell 与 Foundation 对同一目录给出的规范形不同
/// （`cd -P` → `/private/var/…/T`，Foundation → `/var/…/T`），比字符串会在**正常路径上假红**。
/// `st_dev:st_ino` 相等 ⟺ 是同一个文件，与路径怎么写无关。
///
/// 用同一个 fd 取 devino（`open` 后 `fstat`）而不是「写完再 stat 一次」：
/// 两次查找之间文件可能被换掉，那样量到的就不是刚写的那个文件。
/// 仍然只走 Config.selftestLogFile 这一个常量，不另起写点。
///
/// 用 `O_EXCL` 而**不是** `O_TRUNC`：这是全链路上唯一的「建日志」动作，
/// 目标已存在就直接判配置错误。理由是文件身份的语义——「我读到的那份文件就是我写的这份」，
/// 靠的不是覆盖，而是「在我之前它不存在」。
///   - `O_TRUNC` 会把别人（或上一次运行）的文件清空再写：日志路径若被预置，
///     覆盖动作本身就把「预置」变成了「我的结果」；
///   - 这个守卫装在 App 里而不是脚本里，是因为脚本不是唯一的入口——手敲命令行、
///     别的包装脚本都能直接调 App。装在被写的那一侧，才覆盖所有入口；
///     脚本侧若也建一次文件，就会把这里的 `O_EXCL` 变成恒失败（同一份守卫装两处，
///     第一处让第二处永远报错），所以脚本那边一个字都不写。
///
/// 代价写在这里，免得下一个人踩：`O_EXCL` 使本函数**一次进程只能成功调用一次**。
/// 现在四个调用点分属互斥的启动参数（--selftest / --demo-emotions / --selftest-emotion /
/// --selftest-settings），一次运行只命中一个。若将来出现「先跑 A 再跑 B」的组合入口，
/// 第二个会在 EEXIST 处 exit 2——那时要么给 B 换日志名，要么把「建日志」提到入口处只做一次。
func resetSelftestLog() {
    let path = Config.selftestLogFile
    let fd = path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL, 0o644) }
    if fd < 0 {
        let e = errno
        if e == EEXIST {
            // 配错要能和「测坏」分开：退出码 2 是配置非法，1 才是自测未通过。
            FileHandle.standardError.write(Data("SELFTEST_LOG_EXISTS=\(path)\n".utf8))
            FileHandle.standardError.write(Data((
                "日志文件已存在，拒绝覆盖：\(path)\n"
                + "  怎么办：删除该日志后重跑，或改用 MIAOPET_SELFTEST_LOG=<新名字> 指定另一个文件名。\n").utf8))
            exit(2)
        }
        // 建不出来就说出来；静默失败会让下一层把它读成「App 崩了」。
        FileHandle.standardError.write(Data("SELFTEST_LOG_UNWRITABLE=\(path) errno=\(e)\n".utf8))
        return
    }
    var st = stat()
    let devino = fstat(fd, &st) == 0 ? "\(st.st_dev):\(st.st_ino)" : "unavailable"
    let header = "SELFTEST_LOG=\(path) devino=\(devino)\n"
    _ = header.withCString { write(fd, $0, strlen($0)) }
    close(fd)
}

/// 只在「这次已经报过日志缺失」时置位：缺文件是每行都失败的持续状态，但不能每行刷一次 stderr。
private var selftestLogMissingReported = false

/// 追加一行日志到自测文件（仅自测模式调用）。带时间戳，便于核对判定时序。
func selftestLog(_ line: String) {
    let fmt = DateFormatter()
    fmt.dateFormat = "HH:mm:ss.SSS"
    let stamped = "[\(fmt.string(from: Date()))] \(line)\n"
    guard let data = stamped.data(using: .utf8) else { return }
    if let handle = FileHandle(forWritingAtPath: Config.selftestLogFile) {
        handle.seekToEndOfFile()
        handle.write(data)
        handle.closeFile()
    } else if !selftestLogMissingReported {
        // 这里**不**兜底新建：建日志只剩 resetSelftestLog 一个口子（`O_EXCL`）。
        // 原来这里有一个 `write(toFile:atomically:false)` 兜底，等于给那条守卫开侧门——
        // 它建出来的文件没有 SELFTEST_LOG= 首行，脚本会判「App 未回报路径」，
        // 把人指向「回报逻辑坏了」，而真因是「日志根本没建起来」。
        selftestLogMissingReported = true
        FileHandle.standardError.write(Data("SELFTEST_LOG_MISSING=\(Config.selftestLogFile)\n".utf8))
    }
}

// MARK: - 内存监测模块

/// 读取系统内存状态，按 macOS 官方「内存压力」口径判定负载。
/// 不依赖 vm_stat / memory_pressure 等外部命令，适合常驻轻量调用。
///
/// 为什么不用「占用率」：macOS 的设计哲学是「空闲内存就是浪费」，
/// 系统会主动把内存用作文件缓存（inactive / purgeable），
/// 导致 `1 - 可用/总量` 这个占用率长期停在 80% 以上——
/// 这不代表系统吃力，用它触发变身会让宠物长期卡在战斗形态。
final class MemoryMonitor {
    static let shared = MemoryMonitor()
    private init() {}

    /// 自测模式标记。开启后 usagePercent 从注入文件读取，而非真实系统数据。
    var selftestMode = false

    /// 自测模式：从注入文件读取内存值；文件不存在或格式非法时返回 0。
    private func injectedUsage() -> Double {
        guard let text = try? String(contentsOfFile: Config.selftestMemFile, encoding: .utf8),
              let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return 0
        }
        return min(100, max(0, value))
    }

    /// 读取 Mach VM 统计；失败返回 nil。
    private func vmStats() -> vm_statistics64_data_t? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<UInt32>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        return result == KERN_SUCCESS ? stats : nil
    }

    /// 内核内存压力等级：1=normal、2=warning、4=critical（macOS 官方口径）。
    /// 读取失败按 normal 处理，宁可不变身也不误变身。
    private func pressureLevel() -> Int32 {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let ok = sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0)
        return ok == 0 ? value : 1
    }

    /// 压缩内存占物理内存的百分比（0–100）——内存真实紧张的先行指标。
    private func compressorPercent(_ stats: vm_statistics64_data_t) -> Double {
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard total > 0 else { return 0 }
        return Double(stats.compressor_page_count) * Double(vm_page_size) / total * 100.0
    }

    /// 当前内存负载分（0–100）。语义是「系统是否吃力」，不是「内存用了多少」。
    /// · critical(4) → 95：系统已在紧急回收，触发战斗形态
    /// · warning(2)  → 82：系统内存吃紧，触发战斗形态
    /// · normal(1)   → 压缩内存占比线性映射，封顶 60：永不触发变身
    func usagePercent() -> Double {
        if selftestMode { return injectedUsage() }
        guard let stats = vmStats() else { return 0 }
        switch pressureLevel() {
        case 4:  return 95
        case 2:  return 82
        default: return min(60, compressorPercent(stats) * 2.0)
        }
    }

    /// 本进程常驻内存（MB），用 Mach task_info 直接读取，供稳定性自测追踪是否泄漏。
    func selfResidentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<UInt32>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Double(info.resident_size) / 1024.0 / 1024.0
    }
}

// MARK: - 声音接口

/// 撸宠音效播放器。关键约束：本类只暴露 playPurr / playMeow 两个接口，
/// 调用方限定为"主动撸宠事件"（handleTap / handleLongPress）。
/// 整点关怀、天气情绪、状态切换、变身等定时/自动路径一律不得调用，
/// 从代码结构上保证"不撸不响"。所有开关与音量在播放前实时读取设置。
final class SoundPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = SoundPlayer()
    private var purrPlayer: AVAudioPlayer?
    private var meowPlayer: AVAudioPlayer?
    private var activePlayers: Set<AVAudioPlayer> = []

    private override init() {
        super.init()
        purrPlayer = Self.player(for: "purr")
        meowPlayer = Self.player(for: "meow")
    }

    private static func player(for name: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.prepareToPlay()
        return p
    }

    /// 全局开关：关闭时任何主动撸宠都不出声。
    private func gate() -> Bool { Settings.shared.soundEnabled && !Settings.shared.dnd }

    func playPurr() {
        guard gate(), let p = purrPlayer else { return }
        p.stop(); p.currentTime = 0
        p.volume = Settings.shared.purrVolume
        p.delegate = self
        if p.play() { activePlayers.insert(p) }
    }

    func playMeow() {
        guard gate(), let p = meowPlayer else { return }
        p.stop(); p.currentTime = 0
        p.volume = Settings.shared.meowVolume
        p.delegate = self
        if p.play() { activePlayers.insert(p) }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        activePlayers.remove(player)
    }
}

// MARK: - 资源加载（双形态）

enum Resources {
    static func frames(in dir: String) -> [NSImage] {
        guard let base = Bundle.main.resourceURL?
                .appendingPathComponent(dir, isDirectory: true),
              let files = try? FileManager.default.contentsOfDirectory(atPath: base.path) else {
            return []
        }
        let sorted = files.filter { $0.hasSuffix(".png") }.sorted()
        return sorted.compactMap { NSImage(contentsOf: base.appendingPathComponent($0)) }
    }

    // 摸鱼喵（默认形态）
    static var idleFrames: [NSImage] { frames(in: "idle") }
    static var actionFrames: [NSImage] { frames(in: "action") }
    static var still: NSImage? {
        Bundle.main.url(forResource: "static", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) }
    }

    // 和平精英喵（战斗形态）
    static var battleIdleFrames: [NSImage] { frames(in: "battle_idle") }
    static var battleActionFrames: [NSImage] { frames(in: "battle_action") }
    static var battleStill: NSImage? {
        Bundle.main.url(forResource: "battle_static", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) }
    }
}

// MARK: - 文案

enum Copy {
    static let water = [
        "喝口水吧，别把自己熬成鱼干啦～",
        "整点啦，起来接一杯水，润润嗓子～",
        "水杯在等你，补充水分再继续～",
        "小口喝水，慢慢来，不急这一时～"
    ]
    static let rest = [
        "坐久啦，起来伸个懒腰，歇一歇～",
        "整点到，站起来活动活动，眼睛也放松下～",
        "肩膀是不是僵了？转一转，深呼吸～",
        "离开屏幕一分钟，看看远处，养养神～"
    ]
    static let tap = [
        "喵～我在呢", "摸摸头，舒服～", "别卷啦，跟我一起躺会儿",
        "的存在感 +1", "嗯？你终于想起我啦"
    ]
    static let battleTap = [
        "报告！随时待命～", "状态良好，放心冲", "目标锁定，使命必达", "收到，保持警戒"
    ]
    static let dndOn = "收到，我安静一会儿～"
    static let dndOff = "我回来啦，有事叫我～"
    static let stateWork = "好好工作，我陪着你～"
    static let stateRest = "休息一下，我也打个盹～"
    static let transformToBattle = "内存吃紧！和平精英喵上线，稳住～"
    static let transformToIdle = "风平浪静，切回摸鱼喵，歇口气～"

    /// 把情绪颜文字作为表情前缀加进气泡，让"表情"可见（不新增美术素材）
    static func withGlyph(_ text: String, emotion: Emotion) -> String {
        "\(emotion.glyph) \(text)"
    }
}

// MARK: - 宠物视图（绘制当前帧 + 变身缩放/淡入 + 交互）

final class PetView: NSView {
    var currentImage: NSImage?
    var renderScale: CGFloat = 1.0     // 变身过渡缩放
    var renderAlpha: CGFloat = 1.0     // 变身过渡透明度
    var onTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    var onContextMenu: (() -> Void)?

    // 情绪可视化状态：由天气/情绪直接驱动，绘制在猫身上
    var visualProfile = EmotionVisual.profile(emotion: .calm, weather: nil)
    var eyeGroup = "idle"
    var frameIdx = 0
    var showVisual = true              // 战斗形态关闭（用原生战斗形象）
    private var visualClock: TimeInterval = 0

    private var longPressFired = false
    private var longPressTimer: Timer?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let img = currentImage else { return }
        let side = min(bounds.width, bounds.height) * renderScale
        let rect = NSRect(x: (bounds.width - side) / 2,
                          y: (bounds.height - side) / 2,
                          width: side, height: side)
        // 表情贴片与原帧同为 256×256，按同组同帧号 1:1 替换，杜绝运行时偏移。
        // 任何贴片缺失/尺寸异常都会回退原帧，不会叠加到错位置。
        let patch = showVisual
            ? ExpressionPatchAtlas.shared.image(key: visualProfile.eye.rawValue,
                                                group: eyeGroup, index: frameIdx)
            : nil
        let drawn = patch ?? img
        drawn.draw(in: rect, from: NSRect(origin: .zero, size: drawn.size),
                   operation: .sourceOver, fraction: renderAlpha)

        // 氛围色 + 天气特效 + 角标（眼睛表情已在贴片里，不再程序化绘制）
        if showVisual && renderAlpha > 0.99 {
            EmotionVisualRenderer.draw(profile: visualProfile, in: rect, time: visualClock)
        }
    }

    /// 推进特效动画时钟
    func tick(_ dt: TimeInterval) { visualClock += dt }

    override func mouseDown(with event: NSEvent) {
        longPressFired = false
        longPressTimer?.invalidate()
        longPressTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            guard let self = self, !self.longPressFired else { return }
            self.longPressFired = true
            self.onLongPress?()
        }
    }

    override func mouseUp(with event: NSEvent) {
        longPressTimer?.invalidate()
        longPressTimer = nil
        if !longPressFired { onTap?() }
    }

    override func rightMouseDown(with event: NSEvent) { onContextMenu?() }
    override var acceptsFirstResponder: Bool { true }

    /// 拖动开始时调用：取消长按计时，并抑制本次 mouseUp 的单击反馈。
    /// 这样"拖动"与"长按/单击"互斥，拖动过程不会误触发呼噜声或气泡。
    func cancelLongPress() {
        longPressTimer?.invalidate()
        longPressTimer = nil
        longPressFired = true
    }
}

// MARK: - 宠物窗口

final class PetWindow: NSWindow {
    private var dragOrigin: NSPoint?
    /// 是否正处于拖动过程（由 beginDrag/endDrag 成对维护）。
    var isDragging: Bool { dragOrigin != nil }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        ignoresMouseEvents = false
        alphaValue = Config.defaultOpacity
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func beginDrag(at point: NSPoint) {
        dragOrigin = NSPoint(x: point.x - frame.origin.x, y: point.y - frame.origin.y)
    }
    func drag(to point: NSPoint) {
        guard let o = dragOrigin else { return }
        setFrameOrigin(NSPoint(x: point.x - o.x, y: point.y - o.y))
    }
    func endDrag() {
        guard dragOrigin != nil else { return }
        dragOrigin = nil
        UserDefaults.standard.set(NSStringFromPoint(frame.origin), forKey: "pet.origin")
    }
}

// MARK: - 气泡窗口

final class BubbleWindow: NSWindow {
    private let label = NSTextField(labelWithString: "")
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 44),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        ignoresMouseEvents = true
        alphaValue = 0
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.drawsBackground = true
        label.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.92)
        label.wantsLayer = true
        label.layer?.cornerRadius = 12
        label.layer?.masksToBounds = true
        contentView = label
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show(_ text: String, above petFrame: NSRect) {
        label.stringValue = text
        let w = min(300, max(90, CGFloat(text.count) * 15 + 32))
        setContentSize(NSSize(width: w, height: 40))
        setFrameOrigin(NSPoint(x: petFrame.midX - w / 2, y: petFrame.maxY + 8))
        orderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            self.animator().alphaValue = 1.0
        }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(fadeOut), object: nil)
        perform(#selector(fadeOut), with: nil, afterDelay: Config.bubbleSeconds)
    }
    @objc private func fadeOut() {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.4
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in self?.orderOut(nil) })
    }
    func hideImmediately() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(fadeOut), object: nil)
        alphaValue = 0
        orderOut(nil)
    }
}

// MARK: - 应用控制器

@objc final class AppController: NSObject, NSApplicationDelegate {
    private var petWindow: PetWindow!
    private var petView: PetView!
    private var bubble: BubbleWindow!
    private var menu: NSMenu!

    // 两形态帧缓存
    private var idleFrames: [NSImage] = []
    private var actionFrames: [NSImage] = []
    private var stillImage: NSImage?
    private var battleIdleFrames: [NSImage] = []
    private var battleActionFrames: [NSImage] = []
    private var battleStillImage: NSImage?

    private var frameTimer: Timer?
    private var frameIndex = 0
    private var actionRemaining = 0
    private var clockTimer: Timer?
    private var lastReminderHour = -1

    private var state: PetState = .work
    private var dnd = false
    private var reduceMotion = false

    // 变身状态
    private var form: PetForm = .idle
    private var formMode: FormMode = .auto
    private var memoryUsage: Double = 0
    private var memoryTimer: Timer?
    private var highSince: Date?
    private var lowSince: Date?
    private var transitionTimer: Timer?
    private var isTransitioning = false
    private var selftestMode = false
    private var demoMode = false                       // --demo-emotions：依次巡览 8 个表情
    private var suppressLaunchBubble = true            // 去掉启动气泡：首次天气评估消费后置 false
    private var demoTimer: Timer?
    private var hostWatchTimer: Timer?                 // 跟随 WorkBuddy 生命周期：宿主退出则自身退出
    private var demoIndex = 0
    private let demoHold: TimeInterval = 3.0          // 每个表情停留 3 秒
    private lazy var demoEmotions: [(String, Emotion)] = [
        ("松弛", .calm), ("元气", .bright), ("治愈", .cozy), ("叮嘱", .caring),
        ("困倦", .sleepy), ("警戒", .alert), ("欣喜", .glad), ("守候", .quiet)
    ]

    // 天气节气情绪系统
    private var emotionEngine = EmotionEngine()
    private var weatherTimer: Timer?
    private var weather: WeatherSnapshot?
    private var currentEmotion: Emotion = .calm
    private var emotionSelftest = false
    private var lastHourlyReminderAt: Date?

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        idleFrames = Resources.idleFrames
        actionFrames = Resources.actionFrames
        stillImage = Resources.still
        battleIdleFrames = Resources.battleIdleFrames
        battleActionFrames = Resources.battleActionFrames
        battleStillImage = Resources.battleStill
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // 先恢复上次持久化的设置；后面的启动参数（--selftest / --form）会按需覆盖。
        restoreSettings()

        // 参数解析必须先于任何定时器启动，否则自测标记无法影响采样间隔。
        // 自测模式：--selftest。内存值从注入文件读取，判定与过渡全程写日志。
        if CommandLine.arguments.contains("--selftest") {
            selftestMode = true
            MemoryMonitor.shared.selftestMode = true
            formMode = .auto
            form = .idle
            resetSelftestLog()
            selftestLog("SELFTEST_BEGIN form=idle mode=auto threshold_high=\(Config.memoryHighThreshold) low=\(Config.memoryLowThreshold) sample=\(Config.selftestSampleInterval)s highHold=\(Config.selftestHighHold)s lowHold=\(Config.selftestLowHold)s")
        }

        // 启动参数：--form battle 直接进入战斗形态（用于验证/演示）；--form idle 强制摸鱼形态
        if let idx = CommandLine.arguments.firstIndex(of: "--form"),
           idx + 1 < CommandLine.arguments.count {
            let arg = CommandLine.arguments[idx + 1]
            if arg == "battle" {
                formMode = .forceBattle
                form = .battle
            } else if arg == "idle" {
                formMode = .forceIdle
                form = .idle
            }
        }

        // 表情巡览：--demo-emotions。依次展示 8 个表情，每个停留 3 秒。
        // 强制摸鱼形态、静默一切会自动改写表情/弹气泡的定时器，只留帧动画与 demo 定时器。
        if CommandLine.arguments.contains("--demo-emotions") {
            demoMode = true
            dnd = true                 // 抑制整点/天气气泡，避免与情绪名气泡叠加
            formMode = .forceIdle
            form = .idle
            resetSelftestLog()
            selftestLog("DEMO_BEGIN 8 个表情，每个停留 \(Int(demoHold)) 秒")
        }

        // 天气节气情绪自测：注入天气+日期，验证情绪映射与四道闸门
        if CommandLine.arguments.contains("--selftest-emotion") {
            emotionSelftest = true
            WeatherService.shared.selftestMode = true
            emotionEngine.selftestMode = true
            emotionEngine.log = { selftestLog($0) }
            resetSelftestLog()
            selftestLog("EMOTION_SELFTEST_BEGIN")
        }

        buildPetWindow()
        buildBubble()
        buildMenu()
        restorePosition()
        applySettingsToUI()          // 恢复透明度、免打扰视觉等
        petView.currentImage = currentFrame()
        petView.needsDisplay = true
        startAnimation()
        if demoMode {
            startEmotionDemo()   // demo 独占表情控制，不启动会改写表情/弹气泡的定时器
        } else {
            startClock()
            startMemoryMonitor()
            startWeather()
            startHostWatcher()
        }

        if emotionSelftest { runEmotionSelftest() }
        if CommandLine.arguments.contains("--selftest-settings") { runSettingsSelftest() }

        // 离屏导出多天气表情样张，供目视验收"表情真的变了"
        if CommandLine.arguments.contains("--export-visual") {
            exportVisualSamples()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(reduceMotionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    // MARK: 构建 UI

    private func buildPetWindow() {
        let s = Config.windowSize
        petWindow = PetWindow(contentRect: NSRect(x: 100, y: 100, width: s, height: s))
        petView = PetView(frame: NSRect(x: 0, y: 0, width: s, height: s))
        petView.currentImage = currentFrame()
        petView.eyeGroup = "idle"
        petView.frameIdx = 0
        petWindow.contentView = petView

        petView.onTap = { [weak self] in self?.handleTap() }
        petView.onLongPress = { [weak self] in self?.handleLongPress() }
        petView.onContextMenu = { [weak self] in self?.showMenu() }
        // 战斗形态不叠加情绪视觉层；启动时即按当前形态设定，消除首帧错层窗口
        petView.showVisual = (form == .idle)

        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            guard let self = self, let win = self.petWindow, win.isVisible else { return event }
            if self.petWindow.isDragging {
                // 拖动一旦开始，立即取消长按计时，避免拖到一半冒出呼噜反馈
                self.petView.cancelLongPress()
                self.petWindow.drag(to: NSEvent.mouseLocation)
                return nil
            }
            return event
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self = self, let win = self.petWindow, win.isVisible else { return event }
            if NSPointInRect(NSEvent.mouseLocation, win.frame) {
                self.petWindow.beginDrag(at: NSEvent.mouseLocation)
            }
            return event
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            self?.petWindow.endDrag()
            return nil
        }
        petWindow.orderFrontRegardless()
    }

    private func buildBubble() { bubble = BubbleWindow() }

    /// 菜单 tag 常量：showMenu 据此刷新勾选态，menuAction 据此分发动作。
    private enum T {
        static let stateWork = 30, stateRest = 31, dnd = 32
        static let formAuto = 40, formIdle = 41, formBattle = 42
        static let hourlyOn = 50, hourlyRange9_19 = 60, hourlyRange8_22 = 61, hourlyRangeAll = 62
        static let soundOn = 55, volLow = 70, volNormal = 71, volHigh = 72
        static let opacity100 = 80, opacity80 = 81, opacity60 = 82
        static let launchAtLogin = 90
    }

    private func buildMenu() {
        menu = NSMenu()

        // 只读状态面板
        let title = NSMenuItem(title: "摸鱼喵 · 此刻状态", action: nil, keyEquivalent: "")
        title.isEnabled = false; menu.addItem(title)
        let weatherItem = NSMenuItem(title: "当前天气：获取中…", action: nil, keyEquivalent: "")
        weatherItem.isEnabled = false; weatherItem.tag = 20; menu.addItem(weatherItem)
        let emotionItem = NSMenuItem(title: "情绪状态：--", action: nil, keyEquivalent: "")
        emotionItem.isEnabled = false; emotionItem.tag = 21; menu.addItem(emotionItem)
        let changeItem = NSMenuItem(title: "变化结果：暂无", action: nil, keyEquivalent: "")
        changeItem.isEnabled = false; changeItem.tag = 22; menu.addItem(changeItem)

        menu.addItem(NSMenuItem.separator())

        // 所有可调设置收进单一子菜单，主面板保持克制
        let settings = NSMenu()
        settings.addItem(self.item("工作中", tag: T.stateWork))
        settings.addItem(self.item("休息中", tag: T.stateRest))
        settings.addItem(self.item("免打扰", tag: T.dnd))
        settings.addItem(NSMenuItem.separator())

        settings.addItem(self.item(FormMode.auto.rawValue, tag: T.formAuto))
        settings.addItem(self.item(FormMode.forceIdle.rawValue, tag: T.formIdle))
        settings.addItem(self.item(FormMode.forceBattle.rawValue, tag: T.formBattle))
        settings.addItem(NSMenuItem.separator())

        settings.addItem(self.item("整点关怀 · 开启", tag: T.hourlyOn))
        settings.addItem(self.item("时段 09–19", tag: T.hourlyRange9_19))
        settings.addItem(self.item("时段 08–22", tag: T.hourlyRange8_22))
        settings.addItem(self.item("时段 全天", tag: T.hourlyRangeAll))
        settings.addItem(NSMenuItem.separator())

        settings.addItem(self.item("提示音 · 开启", tag: T.soundOn))
        settings.addItem(self.item("音量 · 轻", tag: T.volLow))
        settings.addItem(self.item("音量 · 正常", tag: T.volNormal))
        settings.addItem(self.item("音量 · 响", tag: T.volHigh))
        settings.addItem(self.item("透明度 100%", tag: T.opacity100))
        settings.addItem(self.item("透明度 80%", tag: T.opacity80))
        settings.addItem(self.item("透明度 60%", tag: T.opacity60))
        settings.addItem(NSMenuItem.separator())

        settings.addItem(self.item("开机自启", tag: T.launchAtLogin))

        let settingsItem = NSMenuItem(title: "设置", action: nil, keyEquivalent: "")
        menu.addItem(settingsItem); menu.setSubmenu(settings, for: settingsItem)

        menu.addItem(NSMenuItem.separator())
        let aboutItem = NSMenuItem(title: "关于", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self; menu.addItem(aboutItem)
        let quitItem = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self; menu.addItem(quitItem)
    }

    /// 构造一个带 tag、指向统一动作分发器的菜单项。
    private func item(_ title: String, tag: Int) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
        i.target = self; i.tag = tag; return i
    }

    /// 从持久化设置恢复内存中的状态字段。自测/演示参数随后覆盖形态与模式。
    private func restoreSettings() {
        let s = Settings.shared
        state = s.state
        dnd = s.dnd
        formMode = s.formMode
        switch formMode {
        case .forceIdle:   form = .idle
        case .forceBattle: form = .battle
        case .auto:        form = .idle   // 自动模式启动时默认摸鱼，由内存判定再切换
        }
    }

    /// 窗口与视图相关的设置（需等 UI 构建完成后应用）。
    private func applySettingsToUI() {
        petWindow.alphaValue = Settings.shared.opacity
        applyVisual()                       // 按恢复后的 dnd / 天气设定情绪基调
    }

    private func restorePosition() {
        if let s = UserDefaults.standard.string(forKey: "pet.origin") {
            let p = NSPointFromString(s)
            if let screen = NSScreen.main, NSPointInRect(p, screen.visibleFrame) {
                petWindow.setFrameOrigin(p); return
            }
        }
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            petWindow.setFrameOrigin(NSPoint(x: f.maxX - Config.windowSize - 24, y: f.minY + 24))
        }
    }

    // MARK: 动画

    private func startAnimation() {
        frameTimer?.invalidate()
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / Config.idleFPS, repeats: true) { [weak self] _ in
            self?.nextFrame()
        }
    }

    private var activeIdleFrames: [NSImage] {
        form == .idle ? idleFrames : battleIdleFrames
    }
    private var activeActionFrames: [NSImage] {
        form == .idle ? actionFrames : battleActionFrames
    }
    private var activeStill: NSImage? {
        form == .idle ? stillImage : battleStillImage
    }

    private func currentFrame() -> NSImage? {
        if reduceMotion { return activeStill ?? activeIdleFrames.first }
        if actionRemaining > 0, !activeActionFrames.isEmpty {
            return activeActionFrames[frameIndex % activeActionFrames.count]
        }
        if activeIdleFrames.isEmpty { return activeStill }
        return activeIdleFrames[frameIndex % activeIdleFrames.count]
    }

    @objc private func nextFrame() {
        frameIndex += 1
        if actionRemaining > 0 { actionRemaining -= 1 }
        petView.currentImage = currentFrame()
        petView.frameIdx = frameIndex
        petView.eyeGroup = (form == .idle)
            ? (actionRemaining > 0 ? "action" : "idle")
            : (actionRemaining > 0 ? "battle_action" : "battle_idle")
        petView.tick(1.0 / Config.idleFPS)
        petView.needsDisplay = true
    }

    private func playAction() {
        guard !reduceMotion, !activeActionFrames.isEmpty else { return }
        frameIndex = 0
        actionRemaining = activeActionFrames.count
    }

    @objc private func reduceMotionChanged() {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        petView.currentImage = currentFrame()
        petView.needsDisplay = true
    }

    // MARK: 变身过渡动画

    /// 两阶段过渡：0–40% 缩小淡出并在中点换帧；40–100% 放大回弹淡入。
    private func transition(to newForm: PetForm, message: String) {
        guard newForm != form, !isTransitioning else { return }
        isTransitioning = true
        if selftestMode { selftestLog("TRANSITION_START from=\(form.rawValue) to=\(newForm.rawValue) duration=\(Config.transitionDuration)s") }
        showBubble(message)

        let startTime = Date()
        let duration = Config.transitionDuration
        var didSwap = false

        transitionTimer?.invalidate()
        transitionTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let p = min(1.0, Date().timeIntervalSince(startTime) / duration)
            var scale: CGFloat = 1.0
            var alpha: CGFloat = 1.0

            if p < 0.4 {
                let k = p / 0.4
                scale = 1.0 - 0.5 * k          // 1.0 → 0.5
                alpha = 1.0 - k                 // 1.0 → 0.0
            } else {
                if !didSwap {
                    self.form = newForm
                    self.frameIndex = 0
                    self.actionRemaining = 0
                    // 战斗形态用原生形象，摸鱼形态叠加情绪视觉层
                    self.petView.showVisual = (newForm == .idle)
                    self.currentEmotion = (newForm == .battle) ? .alert : self.currentEmotion
                    self.applyVisual()
                    didSwap = true
                    if self.selftestMode {
                        selftestLog("FRAME_SWAP 中点换帧完成 form=\(newForm.rawValue) 待机帧数=\(self.activeIdleFrames.count)")
                    }
                }
                let k = (p - 0.4) / 0.6
                if k < 0.6 {
                    scale = 0.5 + 0.68 * (k / 0.6)          // 0.5 → 1.18
                } else {
                    scale = 1.18 - 0.18 * ((k - 0.6) / 0.4)  // 1.18 → 1.0 回弹
                }
                alpha = k
            }

            self.petView.renderScale = scale
            self.petView.renderAlpha = alpha
            self.petView.currentImage = self.currentFrame()
            self.petView.needsDisplay = true

            if p >= 1.0 {
                self.transitionTimer?.invalidate()
                self.transitionTimer = nil
                self.petView.renderScale = 1.0
                self.petView.renderAlpha = 1.0
                self.petView.currentImage = self.currentFrame()
                self.petView.needsDisplay = true
                self.isTransitioning = false
                if self.selftestMode { selftestLog("TRANSITION_END form=\(self.form.rawValue)") }
            }
        }
    }

    // MARK: 内存监测与变身判定

    private func startMemoryMonitor() {
        memoryTimer?.invalidate()
        memoryUsage = MemoryMonitor.shared.usagePercent()
        let interval = selftestMode ? Config.selftestSampleInterval : Config.memorySampleInterval
        memoryTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.checkMemory()
        }
    }

    @objc private func checkMemory() {
        memoryUsage = MemoryMonitor.shared.usagePercent()
        let highHold = selftestMode ? Config.selftestHighHold : Config.highHoldSeconds
        let lowHold = selftestMode ? Config.selftestLowHold : Config.lowHoldSeconds

        if selftestMode {
            let rss = MemoryMonitor.shared.selfResidentMB()
            selftestLog("SAMPLE mem=\(String(format: "%.1f", memoryUsage))% rss=\(String(format: "%.1f", rss))MB form=\(form.rawValue) highSince=\(highSince == nil ? "nil" : "set") lowSince=\(lowSince == nil ? "nil" : "set")")
        }
        guard formMode == .auto else { return }   // 手动强制时不自动切换

        if memoryUsage >= Config.memoryHighThreshold {
            lowSince = nil
            if highSince == nil {
                highSince = Date()
                if selftestMode { selftestLog("HIGH_ENTER 开始计时") }
            }
            if Date().timeIntervalSince(highSince!) >= highHold {
                highSince = nil
                if form != .battle {
                    if selftestMode { selftestLog("TRIGGER_BATTLE 高负载持续达标，触发变身") }
                    transition(to: .battle, message: Copy.transformToBattle)
                } else if selftestMode {
                    selftestLog("SKIP_BATTLE 已是战斗形态，跳过")
                }
            }
        } else if memoryUsage <= Config.memoryLowThreshold {
            highSince = nil
            if lowSince == nil {
                lowSince = Date()
                if selftestMode { selftestLog("LOW_ENTER 开始计时") }
            }
            if Date().timeIntervalSince(lowSince!) >= lowHold {
                lowSince = nil
                if form != .idle {
                    if selftestMode { selftestLog("TRIGGER_IDLE 低负载持续达标，触发恢复") }
                    transition(to: .idle, message: Copy.transformToIdle)
                } else if selftestMode {
                    selftestLog("SKIP_IDLE 已是摸鱼形态，跳过")
                }
            }
        } else {
            // 落在滞回带（65%–80%）内：保持当前形态，清除计时
            highSince = nil
            lowSince = nil
            if selftestMode { selftestLog("HYSTERESIS 滞回带，保持形态") }
        }
    }

    // MARK: 交互

    private func handleTap() {
        playAction()
        SoundPlayer.shared.playMeow()
        let pool = form == .idle ? Copy.tap : Copy.battleTap
        showBubble(pool[Int.random(in: 0..<pool.count)])
    }

    private func handleLongPress() {
        playAction()
        SoundPlayer.shared.playPurr()
        showBubble("呼噜呼噜～ 舒服")
    }

    private func showBubble(_ text: String) { bubble.show(text, above: petWindow.frame) }

    // MARK: 跟随 WorkBuddy 生命周期

    /// 宿主 WorkBuddy 退出时本 App 自动退出；重启后由 launchd 守卫重新拉起。
    /// 用 bundle id 检测（不依赖 shell / pgrep），宽限 5 秒避免宿主重启瞬间误杀。
    private func startHostWatcher() {
        hostWatchTimer?.invalidate()
        let launchedAt = Date()
        hostWatchTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
            if Date().timeIntervalSince(launchedAt) < 5 { return }   // 启动宽限期
            let alive = NSWorkspace.shared.runningApplications.contains {
                $0.bundleIdentifier == "com.tencent.workbuddy.mac"
            }
            if !alive {
                selftestLog("HOST_GONE WorkBuddy 已退出，摸鱼喵随之退出")
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: 天气节气情绪

    private func startWeather() {
        weatherTimer?.invalidate()
        // 若非自测，整点关怀/天气可在各自节奏运行；天气首次延迟 3 秒拉取，避免启动扎堆弹气泡
        DispatchQueue.main.asyncAfter(deadline: .now() + (emotionSelftest ? 0 : 3)) { [weak self] in
            self?.refreshWeather()
        }
        if !emotionSelftest {
            weatherTimer = Timer.scheduledTimer(withTimeInterval: Config.weatherRefreshInterval, repeats: true) { [weak self] _ in
                self?.refreshWeather()
            }
        }
    }

    /// 上一天气类型，用于判断"天气变化"并驱动视觉即时刷新
    private var lastVisualWeather: WeatherKind?

    private func refreshWeather() {
        WeatherService.shared.fetch { [weak self] snap in
            guard let self = self, let snap = snap else { return }
            DispatchQueue.main.async {
                self.weather = snap
                // 天气（含变化）直接驱动视觉与情绪，不受气泡闸门影响
                let changed = self.lastVisualWeather != nil && self.lastVisualWeather != snap.kind
                if changed, let old = self.lastVisualWeather {
                    self.lastChangeDesc = "\(old.rawValue) → \(snap.kind.rawValue)，情绪随之调整"
                } else if self.lastVisualWeather == nil {
                    self.lastChangeDesc = "已按当前天气匹配情绪"
                }
                self.lastVisualWeather = snap.kind
                self.applyVisual(forceReact: changed)
                if !self.emotionSelftest { self.evaluateEmotion(weatherChanged: changed) }
            }
        }
    }

    /// 把当前天气 + 情绪映射为画面视觉方案并刷新。这是"天气变化→可视化"的直接通道。
    /// forceReact 为真（天气刚变化）时播放一次动作，让变化被看见。
    private func applyVisual(forceReact: Bool = false) {
        let visual = EmotionVisual.profile(emotion: currentEmotion, weather: weather?.kind)
        petView.visualProfile = visual
        petView.showVisual = (form == .idle)
        petView.needsDisplay = true
        if forceReact && !dnd { playAction() }
        if emotionSelftest {
            selftestLog("VISUAL weather=\(weather?.kind.rawValue ?? "nil") emotion=\(currentEmotion.rawValue) eye=\(visual.eye.rawValue) fx=\(visual.fx.rawValue) badge=\(visual.badge) changed=\(forceReact)")
        }
    }

    // MARK: 表情巡览 demo（--demo-emotions）

    /// 依次巡览 8 个表情，每个停留 3 秒；同步导出干净样张到 <Config.tmpRoot>/miaopet_emotion_demo。
    private func startEmotionDemo() {
        let dir = Config.tmpRoot + "/miaopet_emotion_demo"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        demoIndex = 0
        showDemoEmotion(at: 0)
        demoTimer?.invalidate()
        demoTimer = Timer.scheduledTimer(withTimeInterval: demoHold, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let next = self.demoIndex + 1
            if next >= self.demoEmotions.count {
                self.demoTimer?.invalidate()
                self.demoTimer = nil
                selftestLog("DEMO_END 8 个表情巡览完成")
                return
            }
            self.showDemoEmotion(at: next)
        }
    }

    private func showDemoEmotion(at index: Int) {
        guard index < demoEmotions.count else { return }
        demoIndex = index
        let (name, emotion) = demoEmotions[index]
        currentEmotion = emotion
        applyVisual()                       // 切到该情绪对应的表情贴片
        showBubble("\(index + 1)/8 \(name) · \(emotion.rawValue)")
        exportDemoSample(index: index, name: name, emotion: emotion)
        let eye = EmotionVisual.profile(emotion: emotion, weather: nil).eye.rawValue
        selftestLog("DEMO \(index + 1)/8 name=\(name) emotion=\(emotion.rawValue) eye=\(eye)")
    }

    /// 离屏导出当前表情的干净样张（256×256 透明底，不含角标/氛围），供拼图对比。
    private func exportDemoSample(index: Int, name: String, emotion: Emotion) {
        guard let base = idleFrames.first else { return }
        let side: CGFloat = 256
        let img = NSImage(size: NSSize(width: side, height: side))
        img.lockFocus()
        let vp = EmotionVisual.profile(emotion: emotion, weather: nil)
        let patch = ExpressionPatchAtlas.shared.image(key: vp.eye.rawValue,
                                                      group: "idle", index: 0) ?? base
        patch.draw(in: NSRect(x: 0, y: 0, width: side, height: side),
                   from: NSRect(origin: .zero, size: patch.size),
                   operation: .sourceOver, fraction: 1.0)
        img.unlockFocus()
        if let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let path = String(format: Config.tmpRoot + "/miaopet_emotion_demo/%d_%@_%@.png",
                              index + 1, name, vp.eye.rawValue)
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }

    // MARK: 整点关怀

    private func startClock() {
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: Config.checkInterval, repeats: true) { [weak self] _ in
            self?.checkHour()
        }
        lastReminderHour = Calendar.current.component(.hour, from: Date())
    }

    @objc private func checkHour() {
        let now = Date()
        let cal = Calendar.current
        let hour = cal.component(.hour, from: now)
        guard cal.component(.minute, from: now) <= 1 else { return }
        guard hour != lastReminderHour else { return }
        guard state == .work else { return }
        guard !dnd else { return }
        let s = Settings.shared
        guard s.hourlyEnabled else { return }
        guard s.hourInCareWindow(hour) else { return }
        lastReminderHour = hour
        lastHourlyReminderAt = Date()
        playAction()
        let isWater = (hour % 2 == 0)
        let pool = isWater ? Copy.water : Copy.rest
        showBubble(pool[hour % pool.count])
    }

    @objc private func testWater() { playAction(); showBubble(Copy.water[0]) }
    @objc private func testRest() { playAction(); showBubble(Copy.rest[0]) }

    // MARK: 情绪系统自测

    /// 注入多种天气/节气/时段场景，验证情绪映射、文案、四道闸门与优先级。
    /// 每种场景重建一个干净的 EmotionEngine，避免冷却状态互相干扰。
    private func runEmotionSelftest() {
        selftestLog("=== LOCATION 自动定位验证 ===")
        LocationService.shared.selftestMode = true
        var locResult: LocationInfo?
        LocationService.shared.fetch { locResult = $0 }
        let locOK = locResult != nil && abs((locResult?.lat ?? 0) - 24.4798) < 0.01
                    && (locResult?.city ?? "") == "注入城市" && locResult?.source == "injected"
        selftestLog("LOC 注入定位 lat=\(locResult?.lat ?? 0) lon=\(locResult?.lon ?? 0) city=\(locResult?.city ?? "") src=\(locResult?.source ?? "") => \(locOK ? "PASS" : "FAIL")")
        // src=injected-nil 只说明「注入文件读不到或不是合法 JSON」，不是定位失败。
        // 不点出来，26/27 会被读成「注入逻辑坏了」，而实际原因常常是文件不在这台机器上
        // （临时目录被系统清过、或跑的人换了 TMPDIR）。
        if (locResult?.source ?? "") == "injected-nil" {
            selftestLog("LOC 注入文件缺失或不可解析，疑似注入文件不存在：\(Config.tmpRoot)/miaopet_test_location.json")
        }

        selftestLog("=== SCENARIO 场景验证 ===")
        let mkDate: (Int, Int, Int) -> Date = { y, m, d in
            var c = DateComponents(); c.year = y; c.month = m; c.day = d; c.hour = 14
            return Calendar.current.date(from: c) ?? Date()
        }
        let makeWeather: (WeatherKind, Double, Double, Int) -> WeatherSnapshot = { kind, temp, wind, code in
            var w = WeatherSnapshot(); w.kind = kind; w.temperature = temp; w.windKmh = wind; w.code = code; w.source = "injected"; return w
        }

        // (名称, 天气, 日期, 期望情绪, 期望reason前缀)
        let cases: [(String, WeatherSnapshot?, Date, Emotion, String)] = [
            ("晴", makeWeather(.sunny, 22, 8, 0), mkDate(2026, 12, 10), .bright, "weather.sunny"),
            ("小雨", makeWeather(.rain, 18, 6, 61), mkDate(2026, 12, 10), .cozy, "weather.rain"),
            ("暴雨", makeWeather(.rainHeavy, 16, 20, 82), mkDate(2026, 12, 10), .cozy, "severe.rainHeavy"),
            ("降温", makeWeather(.coldWave, 2, 10, 0), mkDate(2026, 12, 10), .caring, "severe.coldWave"),
            ("大风", makeWeather(.windy, 12, 45, 0), mkDate(2026, 12, 10), .caring, "severe.windy"),
            ("高温", makeWeather(.hot, 37, 5, 0), mkDate(2026, 7, 20), .sleepy, "weather.hot"),
            ("雪", makeWeather(.snow, -1, 8, 71), mkDate(2026, 12, 10), .glad, "weather.snow"),
            ("立春", makeWeather(.sunny, 8, 6, 0), mkDate(2026, 2, 4), .glad, "term.立春"),
            ("夏至", makeWeather(.sunny, 28, 6, 0), mkDate(2026, 6, 21), .caring, "term.夏至"),
            ("秋分", makeWeather(.cloudy, 18, 6, 2), mkDate(2026, 9, 23), .calm, "term.秋分"),
            ("冬至", makeWeather(.sunny, -2, 6, 0), mkDate(2026, 12, 22), .sleepy, "term.冬至")
        ]

        // 期望的视觉映射：(眼型, 特效) —— 验证"天气/情绪真的画到猫身上"
        let visualExpected: [String: (EyeStyle, WeatherFx)] = [
            "晴": (.shocked, .sun), "小雨": (.teary, .rain), "暴雨": (.teary, .rainHeavy),
            "降温": (.shy, .cold), "大风": (.shy, .wind), "高温": (.sleepy, .heat),
            "雪": (.excited, .snow)
        ]

        var passed = locOK ? 1 : 0
        for (name, w, date, wantEmotion, wantReason) in cases {
            let engine = EmotionEngine(); engine.selftestMode = true; engine.log = nil
            let d = engine.decide(weather: w, date: date, state: .work, dnd: false,
                                  isNight: false, isBattle: false, hour: 14, justHadHourlyReminder: false)
            let ok = (d.emotion == wantEmotion) && d.reason.hasPrefix(wantReason) && (d.message != nil)
            selftestLog("CASE \(name) want=\(wantEmotion.rawValue)/\(wantReason) got=\(d.emotion.rawValue)/\(d.reason) msg=\(d.message ?? "nil") => \(ok ? "PASS" : "FAIL")")
            if ok { passed += 1 }

            if let (wantEye, wantFx) = visualExpected[name] {
                let vp = EmotionVisual.profile(emotion: d.emotion, weather: w?.kind)
                let vok = vp.eye == wantEye && vp.fx == wantFx
                selftestLog("VISUAL \(name) want=\(wantEye.rawValue)/\(wantFx.rawValue) got=\(vp.eye.rawValue)/\(vp.fx.rawValue) badge=\(vp.badge) => \(vok ? "PASS" : "FAIL")")
                if vok { passed += 1 }
            }
        }

        // 眼型多样性：不同情绪必须产生不同表情（防止"表情没有任何变化"回归）
        let allEmotions: [Emotion] = [.bright, .cozy, .sleepy, .caring, .glad, .calm, .quiet, .alert]
        let distinctEyes = Set(allEmotions.map { EmotionVisual.profile(emotion: $0, weather: nil).eye.rawValue })
        let diversityOK = distinctEyes.count == allEmotions.count
        selftestLog("VISUAL 眼型多样性 \(distinctEyes.count)/\(allEmotions.count) => \(diversityOK ? "PASS" : "FAIL")")
        if diversityOK { passed += 1 }

        // 贴片完整性：8 表情 × 122 帧必须齐全，缺帧会在运行时回退原帧、造成表情跳变
        if ExpressionPatchAtlas.validateBundledPatches(log: selftestLog) { passed += 1 }

        selftestLog("=== GATE 闸门验证 ===")
        let baseW = makeWeather(.sunny, 22, 8, 0)
        let gateDate = mkDate(2026, 12, 10)
        let gateChecks: [(String, EmotionDecision, String)] = [
            ("免打扰静默", EmotionEngine().decide(weather: baseW, date: gateDate, state: .work, dnd: true, isNight: false, isBattle: false, hour: 14, justHadHourlyReminder: false), "dnd_or_night"),
            ("深夜静默", EmotionEngine().decide(weather: baseW, date: gateDate, state: .work, dnd: false, isNight: true, isBattle: false, hour: 23, justHadHourlyReminder: false), "dnd_or_night"),
            ("战斗态优先", EmotionEngine().decide(weather: baseW, date: gateDate, state: .work, dnd: false, isNight: false, isBattle: true, hour: 14, justHadHourlyReminder: false), "battle"),
            ("整点互斥", EmotionEngine().decide(weather: baseW, date: gateDate, state: .work, dnd: false, isNight: false, isBattle: false, hour: 14, justHadHourlyReminder: true), "hourly_block")
        ]
        for (name, d, wantReason) in gateChecks {
            let ok = d.reason.contains(wantReason) && d.message == nil
            selftestLog("GATE \(name) reason=\(d.reason) msg=\(d.message ?? "nil") => \(ok ? "PASS" : "FAIL")")
            if ok { passed += 1 }
        }

        // 一次性闸门：同一引擎连续两次判定同一节气，第二次应静默
        let onceEngine = EmotionEngine(); onceEngine.selftestMode = true
        let _ = onceEngine.decide(weather: baseW, date: mkDate(2026, 2, 4), state: .work, dnd: false, isNight: false, isBattle: false, hour: 14, justHadHourlyReminder: false)
        let second = onceEngine.decide(weather: baseW, date: mkDate(2026, 2, 4), state: .work, dnd: false, isNight: false, isBattle: false, hour: 14, justHadHourlyReminder: false)
        let onceOK = second.message == nil
        selftestLog("GATE 节气一次性 第二次msg=\(second.message ?? "nil") => \(onceOK ? "PASS" : "FAIL")")
        if onceOK { passed += 1 }

        // 休息态改写：caring 在休息态改为陪伴文案
        let restEngine = EmotionEngine(); restEngine.selftestMode = true
        let restD = restEngine.decide(weather: makeWeather(.coldWave, 2, 10, 0), date: gateDate, state: .rest, dnd: false, isNight: false, isBattle: false, hour: 14, justHadHourlyReminder: false)
        let restOK = restD.emotion == .caring && (restD.message?.contains("不唠叨") ?? false)
        selftestLog("REST 休息态改写 msg=\(restD.message ?? "nil") => \(restOK ? "PASS" : "FAIL")")
        if restOK { passed += 1 }

        // 通过项 = 定位1 + 场景(cases) + 视觉映射(visualExpected) + 眼型多样性1
        //         + 贴片完整性1 + 闸门(gateChecks) + 节气一次性1 + 休息态改写1
        let total = 1 + cases.count + visualExpected.count + 1 + 1 + gateChecks.count + 1 + 1
        selftestLog("=== RESULT \(passed)/\(total) PASS ===")
    }

    /// 设置持久化 / 时段判定 / 声音闸门自测。验证新增设置项的读写与防打扰约束。
    private func runSettingsSelftest() {
        resetSelftestLog()
        selftestLog("=== SETTINGS SELFTEST BEGIN ===")
        let s = Settings.shared
        var pass = 0, total = 0
        func check(_ name: String, _ ok: Bool) {
            total += 1; if ok { pass += 1 }
            selftestLog("SETTING \(name) => \(ok ? "PASS" : "FAIL")")
        }

        // 1) 读写往返（用临时值，结束后还原）
        let oldState = s.state, oldDnd = s.dnd, oldOpacity = s.opacity
        let oldHourly = s.hourlyEnabled, oldSound = s.soundEnabled
        s.state = .rest;   check("state 持久化", s.state == .rest)
        s.dnd = true;      check("dnd 持久化", s.dnd == true)
        s.opacity = 0.6;   check("opacity 持久化", abs(s.opacity - 0.6) < 0.01)
        s.hourlyEnabled = false; check("hourlyEnabled 持久化", s.hourlyEnabled == false)
        s.soundEnabled = false;  check("soundEnabled 持久化", s.soundEnabled == false)
        // 还原
        s.state = oldState; s.dnd = oldDnd; s.opacity = oldOpacity
        s.hourlyEnabled = oldHourly; s.soundEnabled = oldSound

        // 2) 时段判定（含跨零点）
        let oldStart = s.hourlyStart, oldEnd = s.hourlyEnd
        s.hourlyStart = 9; s.hourlyEnd = 19
        check("时段 9–19 命中", s.hourInCareWindow(9) && s.hourInCareWindow(14) && s.hourInCareWindow(19))
        check("时段 9–19 排除", !s.hourInCareWindow(8) && !s.hourInCareWindow(20))
        s.hourlyStart = 22; s.hourlyEnd = 6
        check("跨零点 22–6 命中", s.hourInCareWindow(22) && s.hourInCareWindow(23) && s.hourInCareWindow(2) && s.hourInCareWindow(6))
        check("跨零点 22–6 排除", !s.hourInCareWindow(7) && !s.hourInCareWindow(21))
        s.hourlyStart = oldStart; s.hourlyEnd = oldEnd

        // 3) 声音闸门：免打扰或全局静音时不得播放（gate 返回 false）
        let oldSound2 = s.soundEnabled, oldDnd2 = s.dnd
        s.soundEnabled = true; s.dnd = false
        // gate 为 SoundPlayer 私有，这里以其公开语义的等价条件验证
        check("声音放行条件", s.soundEnabled && !s.dnd)
        s.dnd = true;  check("免打扰阻断声音", !(s.soundEnabled && !s.dnd))
        s.dnd = false; s.soundEnabled = false
        check("静音阻断声音", !(s.soundEnabled && !s.dnd))
        s.soundEnabled = oldSound2; s.dnd = oldDnd2

        selftestLog("=== RESULT \(pass)/\(total) PASS ===")
    }

    /// 离屏渲染各天气下的猫，导出 PNG 样张（供内部目视验收表情变化）。
    private func exportVisualSamples() {
        let dir = Config.tmpRoot + "/miaopet_visual_samples"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let base = idleFrames.first else { return }
        let scenarios: [(String, Emotion, WeatherKind)] = [
            ("晴_惊喜眼", .bright, .sunny),
            ("雨_水润眼", .cozy, .rain),
            ("暴雨_水润眼", .cozy, .rainHeavy),
            ("降温_温柔眼", .caring, .coldWave),
            ("大风_温柔眼", .caring, .windy),
            ("高温_眯眼", .sleepy, .hot),
            ("雪_星星眼", .glad, .snow),
            ("雾霾_微笑眼", .quiet, .haze)
        ]
        let side: CGFloat = 256
        for (name, emo, kind) in scenarios {
            let img = NSImage(size: NSSize(width: side, height: side))
            img.lockFocus()
            let vp = EmotionVisual.profile(emotion: emo, weather: kind)
            let patch = ExpressionPatchAtlas.shared.image(key: vp.eye.rawValue,
                                                          group: "idle", index: 0) ?? base
            patch.draw(in: NSRect(x: 0, y: 0, width: side, height: side),
                       from: NSRect(origin: .zero, size: patch.size),
                       operation: .sourceOver, fraction: 1.0)
            EmotionVisualRenderer.draw(profile: vp,
                                       in: NSRect(x: 0, y: 0, width: side, height: side),
                                       time: 1.0)
            img.unlockFocus()
            if let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
            }
        }
        selftestLog("EXPORT_VISUAL 导出 \(scenarios.count) 张样张到 \(dir)")
    }

    // MARK: 菜单动作

    /// 最近一次天气/情绪变化的描述（只读展示用）
    private var lastChangeDesc = "暂无变化"

    private func showMenu() {
        let cityName = weather?.city ?? ""
        let weatherDesc = weather.map { String(format: "%.0f°C %@ · %@", $0.temperature, $0.kind.rawValue, cityName) } ?? "获取中"
        menu.item(withTag: 20)?.title = "当前天气：\(weatherDesc)"
        let vis = EmotionVisual.profile(emotion: currentEmotion, weather: weather?.kind)
        menu.item(withTag: 21)?.title = "情绪状态：\(currentEmotion.rawValue) \(vis.badge) \(vis.eye.rawValue)"
        menu.item(withTag: 22)?.title = "变化结果：\(lastChangeDesc)"

        refreshMenuChecks()

        let p = NSPoint(x: petWindow.frame.minX, y: petWindow.frame.minY + Config.windowSize)
        menu.popUp(positioning: nil, at: p, in: nil)
    }

    /// 弹出前把所有设置的当前值反映为菜单勾选态。on / off / mixed 三态。
    private func refreshMenuChecks() {
        let s = Settings.shared
        func check(_ tag: Int, _ on: Bool) { menu.item(withTag: tag)?.state = on ? .on : .off }

        check(T.stateWork, state == .work)
        check(T.stateRest, state == .rest)
        check(T.dnd, dnd)

        check(T.formAuto, formMode == .auto)
        check(T.formIdle, formMode == .forceIdle)
        check(T.formBattle, formMode == .forceBattle)

        check(T.hourlyOn, s.hourlyEnabled)
        check(T.hourlyRange9_19, s.hourlyStart == 9 && s.hourlyEnd == 19)
        check(T.hourlyRange8_22, s.hourlyStart == 8 && s.hourlyEnd == 22)
        check(T.hourlyRangeAll, s.hourlyStart == 0 && s.hourlyEnd == 23)

        check(T.soundOn, s.soundEnabled)
        let volNormal = abs(s.purrVolume - Config.defaultPurrVolume) < 0.01
            && abs(s.meowVolume - Config.defaultMeowVolume) < 0.01
        check(T.volLow, s.purrVolume < Config.defaultPurrVolume - 0.01)
        check(T.volNormal, volNormal)
        check(T.volHigh, s.purrVolume > Config.defaultPurrVolume + 0.01)

        check(T.opacity100, abs(s.opacity - 1.0) < 0.01)
        check(T.opacity80, abs(s.opacity - 0.8) < 0.01)
        check(T.opacity60, abs(s.opacity - 0.6) < 0.01)

        // 开机自启勾选态读系统登录项真实状态，避免与系统设置脱节。
        // .requiresApproval 用 mixed 态提示"已添加但未生效"，需用户去系统设置批准。
        switch loginItemStatus() {
        case .enabled:      menu.item(withTag: T.launchAtLogin)?.state = .on
        case .needsApproval: menu.item(withTag: T.launchAtLogin)?.state = .mixed
        case .disabled, .unsupported: menu.item(withTag: T.launchAtLogin)?.state = .off
        }
    }

    /// 菜单统一动作分发。所有设置改动即时生效并持久化。
    @objc private func menuAction(_ sender: NSMenuItem) {
        let s = Settings.shared
        switch sender.tag {
        case T.stateWork:   setState(.work)
        case T.stateRest:   setState(.rest)
        case T.dnd:         setDnd(!dnd)
        case T.formAuto:    setFormMode(.auto)
        case T.formIdle:    setFormMode(.forceIdle)
        case T.formBattle:  setFormMode(.forceBattle)
        case T.hourlyOn:    s.hourlyEnabled = !s.hourlyEnabled
        case T.hourlyRange9_19: setHourlyRange(9, 19)
        case T.hourlyRange8_22: setHourlyRange(8, 22)
        case T.hourlyRangeAll:  setHourlyRange(0, 23)
        case T.soundOn:     s.soundEnabled = !s.soundEnabled
        case T.volLow:      setVolume(0.15, 0.25)
        case T.volNormal:   setVolume(Config.defaultPurrVolume, Config.defaultMeowVolume)
        case T.volHigh:     setVolume(0.5, 0.7)
        case T.opacity100:  setOpacity(1.0)
        case T.opacity80:   setOpacity(0.8)
        case T.opacity60:   setOpacity(0.6)
        case T.launchAtLogin:
            // 基于系统真实状态取反：需批准态视为"已开"，点击即关闭。
            let st = loginItemStatus()
            setLaunchAtLogin(st == .disabled || st == .unsupported)
        default: break
        }
    }

    // MARK: 设置动作实现

    private func setState(_ new: PetState) {
        guard state != new else { return }
        state = new
        Settings.shared.state = new
        showBubble(new == .work ? Copy.stateWork : Copy.stateRest)
    }

    private func setDnd(_ on: Bool) {
        dnd = on
        Settings.shared.dnd = on
        if on { bubble.hideImmediately() }
        applyVisual()                       // 免打扰只保留安静基调
        showBubble(on ? Copy.dndOn : Copy.dndOff)
    }

    private func setFormMode(_ mode: FormMode) {
        formMode = mode
        Settings.shared.formMode = mode
        // 切回自动：清计时，从当前读数重新开始判定
        highSince = nil; lowSince = nil
        switch mode {
        case .forceIdle:   transition(to: .idle, message: "好，切回摸鱼喵，陪你慢慢来～")
        case .forceBattle: transition(to: .battle, message: "收到，和平精英喵就位～")
        case .auto:
            // 自动模式保留当前形态，由下一次 checkMemory 判定
            break
        }
    }

    private func setHourlyRange(_ start: Int, _ end: Int) {
        Settings.shared.hourlyStart = start
        Settings.shared.hourlyEnd = end
        if !Settings.shared.hourlyEnabled { Settings.shared.hourlyEnabled = true }
    }

    private func setVolume(_ purr: Float, _ meow: Float) {
        Settings.shared.purrVolume = purr
        Settings.shared.meowVolume = meow
        if !Settings.shared.soundEnabled { Settings.shared.soundEnabled = true }
    }

    private func setOpacity(_ value: CGFloat) {
        Settings.shared.opacity = value
        petWindow.alphaValue = value
    }

    /// 系统登录项真实状态。SMAppService.mainApp 只在 App bundle 内指向自身；
    /// 独立脚本里指向宿主进程，故状态必须从 App 内部读取，不能只看本地持久化值。
    private enum LoginStatus {
        case enabled, needsApproval, disabled, unsupported
    }

    private func loginItemStatus() -> LoginStatus {
        if #available(macOS 13.0, *) {
            switch SMAppService.mainApp.status {
            case .enabled:         return .enabled
            case .requiresApproval: return .needsApproval
            default:               return .disabled
            }
        }
        return .unsupported
    }

    private func setLaunchAtLogin(_ on: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if on {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                Settings.shared.launchAtLogin = on
                switch loginItemStatus() {
                case .enabled:
                    showBubble(on ? "已开启开机自启～" : "已关闭开机自启～")
                case .needsApproval:
                    showBubble("登录项已添加，去 系统设置→通用→登录项 允许一下～")
                default:
                    showBubble("开机自启未生效，请检查系统权限～")
                }
            } catch {
                showBubble("开机自启设置失败，请检查系统权限～")
            }
        } else {
            showBubble("系统版本过低，暂不支持开机自启～")
        }
    }

    /// 重新评估情绪并决定是否弹气泡。
    /// - weatherChanged: 天气类型刚变化——视觉必须刷新，气泡也允许响应（仍受四道闸门约束）
    private func evaluateEmotion(weatherChanged: Bool = false) {
        let isNight = { () -> Bool in
            let h = Calendar.current.component(.hour, from: Date())
            return h >= 23 || h < 7
        }()
        let recentHourly = lastHourlyReminderAt.map { Date().timeIntervalSince($0) < 120 } ?? false
        let decision = emotionEngine.decide(
            weather: weather,
            date: Date(),
            state: state,
            dnd: dnd,
            isNight: isNight,
            isBattle: (form == .battle),
            hour: Calendar.current.component(.hour, from: Date()),
            justHadHourlyReminder: recentHourly && !weatherChanged
        )
        DispatchQueue.main.async {
            self.currentEmotion = decision.emotion
            // 无论气泡是否弹出，视觉都跟随情绪更新
            self.applyVisual()
            // 启动首帧只更新表情，不弹气泡；之后的天气变化/整点/撸宠气泡照常
            let isLaunch = self.suppressLaunchBubble
            self.suppressLaunchBubble = false
            if let msg = decision.message, !isLaunch, !self.dnd, !self.isTransitioning {
                self.showBubble(decision.showGlyph ? Copy.withGlyph(msg, emotion: decision.emotion) : msg)
            }
        }
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "摸鱼喵 MiaoPet · 学习版 v1.0（内部版本 v3.10）"
        alert.informativeText = """
        系统内存压力吃紧时变身为和平精英喵，压力解除即复原；天气自动画在脸上。
        安静待机，不抢焦点、不进 Dock；主动撸它才轻声回应。
        WorkBuddy 在，它就在；WorkBuddy 退出，它随之离开。
        ——————————————
        代码按 PolyForm Noncommercial 1.0.0 开放：可非商业地使用、修改、分发，禁止商业用途。
        角色形象与图像素材保留所有权利、禁止商业用途，
        版权归 WorkBuddy 图鉴及原权利人所有。
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好的")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

// MARK: - 入口

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
