// ============================================================
// 摸鱼喵 MiaoPet · 学习版 v1.0（内部版本 v3.10）
// 代码许可：PolyForm Noncommercial 1.0.0（禁止商业用途），见根目录 LICENSE。
// 素材许可：角色形象与图像素材保留所有权利、禁止商业用途，
//           版权归 WorkBuddy 图鉴及原权利人所有，见 LICENSE-ASSETS。
// 本项目为学习演示性质，与 WorkBuddy 官方无关，不代表官方立场。
// ============================================================

import Foundation

// ============================================================
// 摸鱼喵 · 天气节气情绪系统 v1.0
// 依赖：仅 Foundation。天气走 Open-Meteo 免 key 接口；节气用寿星公式本地计算。
// 设计原则：情绪表达是"安静陪伴"的延伸，四道闸门严格防打扰。
// ============================================================

// MARK: - 自动定位（静默，无授权弹窗）

struct LocationInfo {
    var lat: Double = 0
    var lon: Double = 0
    var city: String = ""
    var region: String = ""
    var country: String = ""
    var source: String = "live"
}

/// 通过公网 IP 静默定位：不申请 CoreLocation 权限、不弹授权框、不读取精确 GPS。
/// 首选 ip-api.com（中文地名，HTTP），失败回退 ipinfo.io（英文地名，HTTPS）。
/// 结果缓存到本地，断网或接口失败时用缓存，全程不影响宠物行为。
final class LocationService {
    static let shared = LocationService()
    private let session = URLSession.shared
    private let cacheFile = NSHomeDirectory() + "/.miaopet_location.json"
    private let injectFile = Config.tmpRoot + "/miaopet_test_location.json"

    var selftestMode = false
    private(set) var lastLocation: LocationInfo?

    func fetch(completion: @escaping (LocationInfo?) -> Void) {
        if selftestMode {
            let loc = readInjected()
            lastLocation = loc
            completion(loc)
            return
        }
        fetchFromIPAPI { [weak self] loc in
            if let loc = loc {
                self?.lastLocation = loc
                self?.writeCache(loc)
                completion(loc)
            } else {
                self?.fetchFromIPInfo { loc2 in
                    if let loc2 = loc2 {
                        self?.lastLocation = loc2
                        self?.writeCache(loc2)
                        completion(loc2)
                    } else {
                        completion(self?.readCache())
                    }
                }
            }
        }
    }

    // MARK: 数据源

    /// ip-api.com：返回中文 city / regionName 与 lat / lon。需 ATS 例外允许 HTTP。
    private func fetchFromIPAPI(_ completion: @escaping (LocationInfo?) -> Void) {
        let url = URL(string: "http://ip-api.com/json/?lang=zh-CN&fields=status,country,regionName,city,lat,lon")!
        session.dataTask(with: url) { data, _, _ in
            guard let data = data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let status = obj["status"] as? String, status == "success",
                  let lat = obj["lat"] as? Double, let lon = obj["lon"] as? Double else {
                completion(nil); return
            }
            var loc = LocationInfo()
            loc.lat = lat; loc.lon = lon
            loc.city = obj["city"] as? String ?? ""
            loc.region = obj["regionName"] as? String ?? ""
            loc.country = obj["country"] as? String ?? ""
            loc.source = "ip-api"
            completion(loc)
        }.resume()
    }

    /// ipinfo.io：HTTPS 兜底，loc 字段为 "lat,lon"，city 为英文。
    private func fetchFromIPInfo(_ completion: @escaping (LocationInfo?) -> Void) {
        let url = URL(string: "https://ipinfo.io/json")!
        session.dataTask(with: url) { data, _, _ in
            guard let data = data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let locStr = obj["loc"] as? String else {
                completion(nil); return
            }
            let parts = locStr.split(separator: ",")
            guard parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) else {
                completion(nil); return
            }
            var loc = LocationInfo()
            loc.lat = lat; loc.lon = lon
            loc.city = obj["city"] as? String ?? ""
            loc.region = obj["region"] as? String ?? ""
            loc.country = obj["country"] as? String ?? ""
            loc.source = "ipinfo"
            completion(loc)
        }.resume()
    }

    // MARK: 注入 / 缓存

    private func readInjected() -> LocationInfo {
        guard let text = try? String(contentsOfFile: injectFile, encoding: .utf8),
              let data = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            var loc = LocationInfo(); loc.source = "injected-nil"; return loc
        }
        var loc = LocationInfo()
        loc.lat = obj["lat"] as? Double ?? 39.9042
        loc.lon = obj["lon"] as? Double ?? 116.4074
        loc.city = obj["city"] as? String ?? "注入城市"
        loc.region = obj["region"] as? String ?? ""
        loc.country = obj["country"] as? String ?? "中国"
        loc.source = "injected"
        return loc
    }

    private func readCache() -> LocationInfo? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: cacheFile)),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let lat = obj["lat"] as? Double, let lon = obj["lon"] as? Double else {
            return nil
        }
        var loc = LocationInfo()
        loc.lat = lat; loc.lon = lon
        loc.city = obj["city"] as? String ?? ""
        loc.region = obj["region"] as? String ?? ""
        loc.country = obj["country"] as? String ?? ""
        loc.source = "cache"
        return loc
    }

    private func writeCache(_ loc: LocationInfo) {
        let obj: [String: Any] = ["lat": loc.lat, "lon": loc.lon, "city": loc.city,
                                  "region": loc.region, "country": loc.country]
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            try? data.write(to: URL(fileURLWithPath: cacheFile))
        }
    }
}

// MARK: - 天气分类

enum WeatherKind: String {
    case sunny       // 晴
    case cloudy      // 多云 / 阴
    case rain        // 小雨 / 中雨
    case rainHeavy   // 大雨 / 暴雨 / 雷暴
    case coldWave    // 降温 / 低温
    case windy       // 大风
    case hot         // 高温
    case snow        // 雪
    case haze        // 雾霾 / 霜
    case unknown

    /// 灾害级天气，优先级高于节气基调
    var isSevere: Bool {
        switch self {
        case .rainHeavy, .coldWave, .windy: return true
        default: return false
        }
    }
}

struct WeatherSnapshot {
    var kind: WeatherKind = .unknown
    var temperature: Double = 0
    var windKmh: Double = 0
    var code: Int = -1
    var city: String = ""         // 自动定位得到的城市名（用于菜单显示）
    var fetchedAt: Date = Date()
    var source: String = "live"   // live / injected / cache
}

// MARK: - 天气服务

final class WeatherService {
    static let shared = WeatherService()
    private let session = URLSession.shared
    private let cacheFile = NSHomeDirectory() + "/.miaopet_weather.json"
    private let injectFile = Config.tmpRoot + "/miaopet_test_weather.json"

    /// 自测模式：从注入文件读取天气，不联网
    var selftestMode = false
    private(set) var lastSnapshot: WeatherSnapshot?

    /// 拉取天气：先自动定位拿到经纬度，再按该位置拉天气。
    /// 定位与天气都失败时回退本地缓存，仍失败返回 nil（不打扰、不报错）。
    func fetch(completion: @escaping (WeatherSnapshot?) -> Void) {
        if selftestMode {
            let snap = readInjected()
            lastSnapshot = snap
            completion(snap)
            return
        }

        LocationService.shared.fetch { [weak self] loc in
            guard let self = self, let loc = loc else { completion(self?.readCache()); return }
            self.fetchWeather(at: loc, completion: completion)
        }
    }

    /// 用给定定位拉天气（定位经纬度来自自动定位服务）
    private func fetchWeather(at loc: LocationInfo, completion: @escaping (WeatherSnapshot?) -> Void) {
        let urlString = "https://api.open-meteo.com/v1/forecast?latitude=\(loc.lat)&longitude=\(loc.lon)&current=temperature_2m,weather_code,wind_speed_10m&timezone=auto"
        guard let url = URL(string: urlString) else { completion(readCache()); return }

        let task = session.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let current = obj["current"] as? [String: Any] else {
                completion(self?.readCache())
                return
            }
            let code = current["weather_code"] as? Int ?? -1
            let temp = current["temperature_2m"] as? Double ?? 0
            let wind = current["wind_speed_10m"] as? Double ?? 0
            var snap = WeatherSnapshot()
            snap.code = code
            snap.temperature = temp
            snap.windKmh = wind
            snap.kind = Self.classify(code: code, temperature: temp, windKmh: wind)
            snap.city = loc.city
            snap.fetchedAt = Date()
            snap.source = "live"
            self?.lastSnapshot = snap
            self?.writeCache(snap)
            completion(snap)
        }
        task.resume()
    }

    /// WMO 天气代码 + 温度 + 风速 → 情绪系统天气分类
    static func classify(code: Int, temperature: Double, windKmh: Double) -> WeatherKind {
        // physical conditions take priority over sky condition
        if temperature >= 35 { return .hot }
        if temperature <= 5 { return .coldWave }
        if windKmh >= 28.8 { return .windy }   // 蒲福 5 级下限 ≈ 28.8 km/h
        switch code {
        case 0:            return .sunny
        case 1, 2, 3:      return .cloudy
        case 45, 48:       return .haze
        case 51, 53, 55, 56, 57, 61, 63, 66, 67, 80, 81: return .rain
        case 65, 82, 95, 96, 99: return .rainHeavy
        case 71, 73, 75, 77, 85, 86: return .snow
        default:           return .unknown
        }
    }

    // MARK: 注入 / 缓存

    private func readInjected() -> WeatherSnapshot {
        guard let text = try? String(contentsOfFile: injectFile, encoding: .utf8),
              let data = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            var snap = WeatherSnapshot(); snap.source = "injected-nil"; return snap
        }
        var snap = WeatherSnapshot()
        let code = obj["code"] as? Int ?? -1
        let temp = obj["temperature"] as? Double ?? 20
        let wind = obj["windKmh"] as? Double ?? 5
        snap.code = code
        snap.temperature = temp
        snap.windKmh = wind
        snap.city = obj["city"] as? String ?? "注入城市"
        if let kindRaw = obj["kind"] as? String, let kind = WeatherKind(rawValue: kindRaw) {
            snap.kind = kind
        } else {
            snap.kind = Self.classify(code: code, temperature: temp, windKmh: wind)
        }
        snap.fetchedAt = Date()
        snap.source = "injected"
        return snap
    }

    private func readCache() -> WeatherSnapshot? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: cacheFile)),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kindRaw = obj["kind"] as? String, let kind = WeatherKind(rawValue: kindRaw) else {
            return nil
        }
        var snap = WeatherSnapshot()
        snap.kind = kind
        snap.temperature = obj["temperature"] as? Double ?? 0
        snap.windKmh = obj["windKmh"] as? Double ?? 0
        snap.code = obj["code"] as? Int ?? -1
        snap.city = obj["city"] as? String ?? ""
        snap.source = "cache"
        return snap
    }

    private func writeCache(_ snap: WeatherSnapshot) {
        let obj: [String: Any] = [
            "kind": snap.kind.rawValue,
            "temperature": snap.temperature,
            "windKmh": snap.windKmh,
            "code": snap.code,
            "city": snap.city,
            "fetchedAt": snap.fetchedAt.timeIntervalSince1970
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            try? data.write(to: URL(fileURLWithPath: cacheFile))
        }
    }
}

// MARK: - 节气计算（寿星公式，1900–2100 有效）

struct SolarTerm {
    let name: String
    let month: Int
    let constant: Double   // 21 世纪 C 值
    let emotion: Emotion
    let line: String
}

enum SolarTermCalculator {
    static let table: [SolarTerm] = [
        SolarTerm(name: "小寒", month: 1,  constant: 5.405, emotion: .caring, line: "小寒，最冷的时候到了，暖和点～"),
        SolarTerm(name: "大寒", month: 1,  constant: 20.12,  emotion: .caring, line: "大寒，冻手冻脚，别硬撑着～"),
        SolarTerm(name: "立春", month: 2,  constant: 3.87,   emotion: .glad,   line: "立春啦，冬天要过去了，什么都慢慢来～"),
        SolarTerm(name: "雨水", month: 2,  constant: 18.73,  emotion: .cozy,   line: "雨水到，天转润，多喝点温水～"),
        SolarTerm(name: "惊蛰", month: 3,  constant: 5.63,   emotion: .bright, line: "惊蛰，虫子都醒了，你也伸个懒腰～"),
        SolarTerm(name: "春分", month: 3,  constant: 20.646, emotion: .calm,   line: "春分，昼夜一样长，刚好平衡～"),
        SolarTerm(name: "清明", month: 4,  constant: 4.81,   emotion: .cozy,   line: "清明细雨，静静待着也很好～"),
        SolarTerm(name: "谷雨", month: 4,  constant: 20.1,   emotion: .bright, line: "谷雨，雨生百谷，你也在慢慢长～"),
        SolarTerm(name: "立夏", month: 5,  constant: 5.52,   emotion: .bright, line: "立夏咯，天暖了，精神也该好起来～"),
        SolarTerm(name: "小满", month: 5,  constant: 21.04,  emotion: .calm,   line: "小满就好，不用太满，刚刚好～"),
        SolarTerm(name: "芒种", month: 6,  constant: 5.678,  emotion: .calm,   line: "芒种忙，忙里也记得喝口水～"),
        SolarTerm(name: "夏至", month: 6,  constant: 21.37,  emotion: .caring, line: "夏至，白天最长，中午记得眯一小会儿～"),
        SolarTerm(name: "小暑", month: 7,  constant: 7.108,  emotion: .sleepy, line: "小暑热，别贪凉，也别硬扛～"),
        SolarTerm(name: "大暑", month: 7,  constant: 22.83,  emotion: .sleepy, line: "大暑，热得我只想躺平，你也是吧～"),
        SolarTerm(name: "立秋", month: 8,  constant: 7.5,    emotion: .calm,   line: "立秋了，风里有点凉意了～"),
        SolarTerm(name: "处暑", month: 8,  constant: 23.13,  emotion: .cozy,   line: "处暑，暑气退了，晚上睡个好觉～"),
        SolarTerm(name: "白露", month: 9,  constant: 7.646,  emotion: .cozy,   line: "白露，早晚凉，加件薄衫再出门～"),
        SolarTerm(name: "秋分", month: 9,  constant: 23.042, emotion: .calm,   line: "秋分，昼夜又平分，天凉记得加衣～"),
        SolarTerm(name: "寒露", month: 10, constant: 8.318,  emotion: .caring, line: "寒露，露水凉了，脚别着凉～"),
        SolarTerm(name: "霜降", month: 10, constant: 23.438, emotion: .caring, line: "霜降，天冷了，热饮安排上～"),
        SolarTerm(name: "立冬", month: 11, constant: 7.438,  emotion: .sleepy, line: "立冬啦，该把养生模式开满了～"),
        SolarTerm(name: "小雪", month: 11, constant: 22.36,  emotion: .cozy,   line: "小雪，天冷心别冷，我陪你～"),
        SolarTerm(name: "大雪", month: 12, constant: 7.18,   emotion: .cozy,   line: "大雪，冷归冷，屋里暖着就好～"),
        SolarTerm(name: "冬至", month: 12, constant: 21.94,  emotion: .sleepy, line: "冬至，夜最长，吃碗热乎的早点睡～")
    ]

    /// 寿星公式计算某节气的公历日。
    /// 1、2 月节气按次年 Y 计算；1900–2100 年有效。
    static func dayOfMonth(for term: SolarTerm, year: Int) -> Int {
        var y = year % 100
        if term.month <= 2 { y = (year + 1) % 100 }
        let leap = y / 4
        return Int(Double(y) * 0.2422 + term.constant) - leap
    }

    struct Match {
        let term: SolarTerm
        let day: Int
        let daysAway: Int      // 与今天的天数差（绝对值）
        let isToday: Bool      // 是否节气当天（±1 天容差）
    }

    /// 找距离给定日期最近的节气（±10 天内），用于情绪基调与当天提示
    static func nearest(to date: Date, calendar: Calendar = .current) -> Match? {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = comps.year, let month = comps.month, let day = comps.day else { return nil }
        let today = calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? date

        var best: Match?
        // 每个节气只用它自身的月份构造日期，避免把某节气的日数误套到相邻月份
        for term in table {
            let m = term.month
            let d = dayOfMonth(for: term, year: year)
            guard let cmp = calendar.date(from: DateComponents(year: year, month: m, day: d)) else { continue }
            let diff = abs(calendar.dateComponents([.day], from: today, to: cmp).day ?? 999)
            if diff <= 10 {
                let match = Match(term: term, day: d, daysAway: diff, isToday: diff <= 1)
                if best == nil || diff < best!.daysAway { best = match }
            }
        }
        return best
    }
}

// MARK: - 情绪

enum Emotion: String {
    case calm      // 松弛陪伴
    case bright    // 元气明朗
    case cozy      // 黏人治愈
    case caring    // 暖心叮嘱
    case sleepy    // 慵懒困倦
    case alert     // 专注警戒
    case glad      // 欣喜应景
    case quiet     // 安静守候

    var glyph: String {
        switch self {
        case .calm:    return "^‿^"
        case .bright:  return ">‿<"
        case .cozy:    return "˘‿˘"
        case .caring:  return "•‿•"
        case .sleepy:  return "-‿-"
        case .alert:   return "•̀‿•́"
        case .glad:    return "✧‿✧"
        case .quiet:   return "^‿^"
        }
    }
}

// MARK: - 文案表

enum EmotionCopy {
    static let weather: [WeatherKind: [String]] = [
        .sunny: [
            "天晴啦，陪你晒晒太阳，慢慢来～",
            "今天太阳好，精神也跟着亮堂～",
            "出太阳了，做件开心的小事吧～"
        ],
        .cloudy: [
            "云淡淡的，适合慢慢干活～",
            "阴阴的天气，正好安静待着～",
            "天色柔和，我也跟着懒懒的～"
        ],
        .rain: [
            "下雨啦，听雨发呆也挺好～",
            "雨声淅沥，适合慢慢来～",
            "下雨了，记得带伞哦～"
        ],
        .rainHeavy: [
            "雨有点大，今天就在屋里待着吧～",
            "外面下大雨，别往外跑啦～",
            "雨好大，我陪你窝着～"
        ],
        .coldWave: [
            "降温了，披件外套别冻着～",
            "手冷的话，握杯热水暖暖～",
            "天冷了，把自己裹暖和点～"
        ],
        .windy: [
            "风好大，窗户关好了吗？",
            "风呼呼的，出去护好帽子～",
            "外面刮大风，屋里最安心～"
        ],
        .hot: [
            "热得懒得动，你也别中暑哦～",
            "天好热，小口喝水别停～",
            "热浪来了，找点凉快待着～"
        ],
        .snow: [
            "下雪啦！冷是冷，好看也是真好看～",
            "雪簌簌的，像撒了糖霜～",
            "下雪了，手冷就哈口气～"
        ],
        .haze: [
            "天有点灰，出门记得戴口罩哦～",
            "雾蒙蒙的，今天清淡点过～",
            "能见度低，路上慢一点～"
        ],
        .unknown: [
            "今天天气怪怪的，我陪着你～"
        ]
    ]

    static func weatherLine(_ kind: WeatherKind, seed: Int) -> String {
        let pool = weather[kind] ?? weather[.unknown]!
        return pool[abs(seed) % pool.count]
    }

    /// 休息态下把"提醒类"替换为陪伴类，避免休息时还被唠叨
    static func calmLine(for emotion: Emotion) -> String {
        switch emotion {
        case .caring: return "知道啦，不唠叨，陪你歇着～"
        case .bright: return "天气不错，一起放松一下～"
        case .glad:   return "好日子，正好歇一歇～"
        case .cozy:   return "就这么待着，挺好的～"
        default:      return "休息好，我才安心～"
        }
    }
}

// MARK: - 情绪引擎（仲裁 + 四道闸门）

struct EmotionDecision {
    let emotion: Emotion
    let message: String?          // nil = 本次不弹气泡（只换表情基调）
    let reason: String            // 自测追踪用
    let showGlyph: Bool           // 是否让文案带颜文字前缀
}

final class EmotionEngine {
    // 冷却与一次性状态
    private var lastWeatherKind: WeatherKind?
    private var lastEmotionAt: Date?
    private var lastTermKey: String?        // "yyyy-节气名" 当天只提示一次
    private var lastWeatherDayKey: String?  // "yyyy-MM-dd-kind" 每类每天一次
    private var currentTermName: String?

    /// 自测模式：放宽冷却，便于连续验证
    var selftestMode = false
    var log: ((String) -> Void)?

    private func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 核心仲裁。输入当前天气、日期、工作/休息、免打扰、是否深夜、是否战斗形态、是否刚触发整点。
    func decide(
        weather: WeatherSnapshot?,
        date: Date = Date(),
        state: PetState,
        dnd: Bool,
        isNight: Bool,
        isBattle: Bool,
        hour: Int,
        justHadHourlyReminder: Bool
    ) -> EmotionDecision {
        let seed = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 0

        // 闸门 1：免打扰 / 深夜 → 只安静守候，不弹气泡
        if dnd || isNight {
            log?("GATE dnd=\(dnd) night=\(isNight) → quiet, 静默")
            return EmotionDecision(emotion: .quiet, message: nil, reason: "dnd_or_night", showGlyph: false)
        }

        // 闸门 2：战斗形态 → 警戒基调让位给变身，不弹天气气泡
        if isBattle {
            log?("BATTLE 优先级最高 → alert, 静默")
            return EmotionDecision(emotion: .alert, message: nil, reason: "battle", showGlyph: false)
        }

        let term = SolarTermCalculator.nearest(to: date)
        let termToday = term?.isToday ?? false
        let termLine = term?.term.line ?? ""
        let termEmotion = term?.term.emotion ?? .calm

        // 判定情绪基调：灾害天气 > 节气当天 > 普通天气 > 时段默认
        var emotion: Emotion = .calm
        var reason = "default"
        var line: String? = nil

        if let w = weather, w.kind.isSevere {
            emotion = weatherEmotion(w.kind)
            reason = "severe.\(w.kind.rawValue)"
            line = EmotionCopy.weatherLine(w.kind, seed: seed)
        } else if termToday {
            emotion = termEmotion
            reason = "term.\(term!.term.name)"
            line = termLine
        } else if let w = weather {
            emotion = weatherEmotion(w.kind)
            reason = "weather.\(w.kind.rawValue)"
            line = EmotionCopy.weatherLine(w.kind, seed: seed)
        } else {
            // 无天气数据时，按节气基调（若有）或默认
            if let t = term {
                emotion = t.term.emotion
                reason = "termfallback.\(t.term.name)"
            }
        }

        // 闸门 3：与整点提醒互斥——刚提醒过则不叠加
        if justHadHourlyReminder {
            log?("GATE 与整点提醒互斥 → 只换基调 \(emotion.rawValue), 静默")
            return EmotionDecision(emotion: emotion, message: nil, reason: reason + ".hourly_block", showGlyph: false)
        }

        // 闸门 4：一次性 + 冷却
        guard let line = line else {
            return EmotionDecision(emotion: emotion, message: nil, reason: reason + ".noline", showGlyph: false)
        }

        var canSpeak = true
        var speakReason = ""

        if reason.hasPrefix("term.") {
            let key = String(format: "%04d-%@", Calendar.current.component(.year, from: date), term!.term.name)
            if lastTermKey == key {
                canSpeak = false; speakReason = "今日节气已提示"
            } else {
                lastTermKey = key
            }
        } else if reason.hasPrefix("weather.") || reason.hasPrefix("severe.") {
            let key = dayKey(date) + "-" + reason
            if lastWeatherDayKey == key {
                canSpeak = false; speakReason = "本类天气今日已提示"
            } else if lastWeatherKind == weather?.kind {
                canSpeak = false; speakReason = "天气类型未变化"
            } else {
                lastWeatherDayKey = key
            }
        }

        if let last = lastEmotionAt,
           date.timeIntervalSince(last) < (selftestMode ? 0 : 30 * 60) {
            canSpeak = false; speakReason = "30分钟冷却中"
        }

        lastWeatherKind = weather?.kind

        if canSpeak {
            lastEmotionAt = date
            // 休息态：提醒类改为陪伴类文案
            let finalLine = (state == .rest && (emotion == .caring || emotion == .glad || emotion == .bright))
                ? EmotionCopy.calmLine(for: emotion) : line
            log?("SPEAK \(reason) → \(emotion.rawValue) \"\(finalLine)\"")
            return EmotionDecision(emotion: emotion, message: finalLine, reason: reason, showGlyph: true)
        } else {
            log?("GATE \(reason) → \(emotion.rawValue) 静默（\(speakReason)）")
            return EmotionDecision(emotion: emotion, message: nil, reason: reason + ".blocked", showGlyph: false)
        }
    }

    private func weatherEmotion(_ kind: WeatherKind) -> Emotion {
        switch kind {
        case .sunny:    return .bright
        case .cloudy:   return .calm
        case .rain:     return .cozy
        case .rainHeavy: return .cozy
        case .coldWave: return .caring
        case .windy:    return .caring
        case .hot:      return .sleepy
        case .snow:     return .glad
        case .haze:     return .quiet
        case .unknown:  return .calm
        }
    }
}
