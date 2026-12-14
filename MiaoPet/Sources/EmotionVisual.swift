// ============================================================
// 摸鱼喵 MiaoPet · 学习版 v1.0（内部版本 v3.10）
// 代码许可：PolyForm Noncommercial 1.0.0（禁止商业用途），见根目录 LICENSE。
// 素材许可：角色形象与图像素材保留所有权利、禁止商业用途，
//           版权归 WorkBuddy 图鉴及原权利人所有，见 LICENSE-ASSETS。
// 本项目为学习演示性质，与 WorkBuddy 官方无关，不代表官方立场。
// ============================================================

import AppKit

// ============================================================
// 摸鱼喵 · 逐帧表情贴片资源 v2.0
// 每张贴片与原动画帧同为 256×256，运行时按 group + frame 1:1 替换，
// 从机制上杜绝“表情层坐标算错导致偏移”。
// ============================================================

final class ExpressionPatchAtlas {
    static let shared = ExpressionPatchAtlas()

    static let keys = ["smile","excited","shocked","curious","teary","shy","angry","sleepy"]
    static let groupCounts: [String: Int] = [
        "idle": 48, "action": 26, "battle_idle": 24, "battle_action": 24
    ]

    private let cache = NSCache<NSString, NSImage>()
    private static let rootPath = "expression_patches"
    private init() {}

    /// 与源帧同名的整幅贴片；尺寸不符直接返回 nil，回退原帧，避免错位叠加。
    func image(key: String, group: String, index: Int) -> NSImage? {
        let name = String(format: "frame_%03d.png", index + 1)
        let rel = "\(ExpressionPatchAtlas.rootPath)/\(key)/\(group)/\(name)"
        let cacheKey = rel as NSString
        if let hit = cache.object(forKey: cacheKey) { return hit }
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(rel),
              FileManager.default.fileExists(atPath: url.path),
              let img = NSImage(contentsOf: url),
              img.size.width == 256, img.size.height == 256 else { return nil }
        cache.setObject(img, forKey: cacheKey)
        return img
    }

    /// 自测用：确认 8 表情 × 122 帧贴片齐全，防止运行时因缺帧回退造成表情跳变。
    @discardableResult
    static func validateBundledPatches(log: ((String) -> Void)? = nil) -> Bool {
        var total = 0, missing = 0
        let fm = FileManager.default
        for key in keys {
            for (group, count) in groupCounts {
                for i in 0..<count {
                    total += 1
                    let rel = "\(ExpressionPatchAtlas.rootPath)/\(key)/\(group)/" + String(format: "frame_%03d.png", i + 1)
                    guard let url = Bundle.main.resourceURL?.appendingPathComponent(rel),
                          fm.fileExists(atPath: url.path) else {
                        missing += 1
                        log?("PATCH MISSING \(rel)")
                        continue
                    }
                }
            }
        }
        let ok = missing == 0
        log?("PATCH 贴片完整性 \(total-missing)/\(total) missing=\(missing) => \(ok ? "PASS" : "FAIL")")
        return ok
    }
}

// ============================================================


// 让天气与情绪"画在猫身上"：眼型 + 氛围色 + 天气特效 + 表情符号角标。
// 画面坐标系统一使用素材原始 256×256，绘制时由 PetView 按缩放映射。
// 纯 AppKit / CoreGraphics 绘制，不新增美术素材、不影响透明背景。
// ============================================================

// MARK: - 逐帧眼睛坐标资源

/// eyes.json 中单只眼睛的描述：[cx, cy, halfW, halfH]（256 坐标系）
struct EyeCoord: Decodable {
    let cx: CGFloat
    let cy: CGFloat
    let halfW: CGFloat
    let halfH: CGFloat

    init(_ arr: [CGFloat]) {
        self.cx = arr.count > 0 ? arr[0] : 0
        self.cy = arr.count > 1 ? arr[1] : 0
        self.halfW = arr.count > 2 ? arr[2] : 11
        self.halfH = arr.count > 3 ? arr[3] : 9
    }

    /// 无坐标时的兜底（素材默认眼位）
    static let fallbackL = EyeCoord([110, 118, 13, 11])
    static let fallbackR = EyeCoord([143, 114, 13, 11])
}

/// 一帧的左右眼坐标
struct EyeFrame: Decodable {
    let l: [CGFloat]?
    let r: [CGFloat]?
}

/// 逐帧眼睛坐标表
final class EyeAtlas {
    static let shared = EyeAtlas()

    private var tables: [String: [EyeFrame?]] = [:]

    init() { load() }

    private func load() {
        guard let url = Bundle.main.url(forResource: "eyes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = (try? JSONDecoder().decode([String: [EyeFrame?]].self, from: data)) else {
            return
        }
        tables = obj
    }

    /// 取某组动画、某帧的眼睛坐标；越界或缺失则取第一帧，再兜底默认眼位
    func eyes(for group: String, index: Int) -> (EyeCoord, EyeCoord) {
        guard let arr = tables[group], !arr.isEmpty else {
            return (.fallbackL, .fallbackR)
        }
        let f = arr[index % arr.count] ?? arr[0]
        let l = EyeCoord(f?.l ?? [])
        let r = EyeCoord(f?.r ?? [])
        return (l.cx > 0 ? l : .fallbackL, r.cx > 0 ? r : .fallbackR)
    }
}

// MARK: - 眼型（情绪的直接可视化）

enum EyeStyle: String {
    // rawValue 即贴片目录名，禁止随意改名，否则找不到资源
    case smile    // 安心微笑  安静守候
    case excited  // 星星眼    欣喜明朗
    case shocked  // 圆睁小瞳  元气惊喜
    case curious  // 专注好奇  松弛陪伴
    case teary    // 水润感动  黏人治愈
    case shy      // 半睁撒娇  暖心叮嘱
    case angry    // 琥珀竖缝  专注警戒
    case sleepy   // 下垂闭眼  高温困倦
}

// MARK: - 天气特效

enum WeatherFx: String {
    case none
    case sun       // 阳光射线 + 暖色光斑
    case rain      // 雨丝
    case rainHeavy // 密集雨丝 + 涟漪
    case snow      // 飘雪
    case wind      // 风线
    case fog       // 雾气横带
    case heat      // 热气 + 汗滴
    case cold      // 寒气 + 白雾哈气
}

// MARK: - 视觉方案（由情绪 + 天气共同决定）

struct VisualProfile {
    let eye: EyeStyle
    let eyeColor: NSColor
    let glow: NSColor          // 氛围色（猫身后柔光 + 整体色调）
    let glowAlpha: CGFloat
    let fx: WeatherFx
    let badge: String          // 天气角标文字（中文单字，一眼能认）
    let moodWord: String       // 面板展示用的情绪词
}

/// 情绪 + 天气 → 完整视觉方案。这是"天气驱动可视化"的核心映射表。
enum EmotionVisual {
    static func profile(emotion: Emotion, weather: WeatherKind?) -> VisualProfile {
        let w = weather ?? .unknown
        // 眼睛颜色：冷色系天气偏蓝，暖色系偏青绿，警觉偏琥珀
        let eyeColor: NSColor
        switch w {
        case .hot:      eyeColor = NSColor(srgbRed: 0.45, green: 1.0, blue: 0.72, alpha: 1) // 清凉薄荷
        case .coldWave: eyeColor = NSColor(srgbRed: 0.55, green: 0.85, blue: 1.0, alpha: 1) // 冰蓝
        case .rainHeavy, .rain: eyeColor = NSColor(srgbRed: 0.55, green: 0.78, blue: 1.0, alpha: 1)
        case .snow:     eyeColor = NSColor(srgbRed: 0.80, green: 0.95, blue: 1.0, alpha: 1)
        case .haze:     eyeColor = NSColor(srgbRed: 0.75, green: 0.80, blue: 0.85, alpha: 1)
        case .windy:    eyeColor = NSColor(srgbRed: 0.60, green: 0.92, blue: 1.0, alpha: 1)
        case .sunny:    eyeColor = NSColor(srgbRed: 0.35, green: 0.95, blue: 0.95, alpha: 1)
        default:        eyeColor = NSColor(srgbRed: 0.25, green: 0.85, blue: 1.0, alpha: 1)
        }

        // 眼型由情绪决定
        // 8 种情绪 → 8 套已烘焙贴片，一一对应，确保不同情绪画面可辨
        let eye: EyeStyle
        switch emotion {
        case .bright: eye = .shocked   // 元气满满：圆睁惊喜眼
        case .glad:   eye = .excited   // 欣喜：星星闪光眼
        case .sleepy: eye = .sleepy    // 困倦：眯眼
        case .cozy:   eye = .teary     // 治愈：水润感动眼
        case .caring: eye = .shy       // 叮嘱：温柔害羞眼（不含泪）
        case .calm:   eye = .curious   // 松弛：好奇圆眼
        case .alert:  eye = .angry     // 警戒：怒眉竖眼
        case .quiet:  eye = .smile     // 守候：弯弯笑眼
        }

        // 氛围色 + 特效 + 角标：由天气类型驱动
        let glow: NSColor
        let glowAlpha: CGFloat
        let fx: WeatherFx
        let badge: String        // 中文单字，零认知成本；抽象符号一律不用
        switch w {
        case .sunny:
            glow = NSColor(srgbRed: 1.0, green: 0.82, blue: 0.35, alpha: 1); glowAlpha = 0.22
            fx = .sun; badge = "晴"
        case .cloudy:
            glow = NSColor(srgbRed: 0.72, green: 0.80, blue: 0.90, alpha: 1); glowAlpha = 0.16
            fx = .none; badge = "云"    // 不画云朵：半透明椭圆叠在头顶像圆盘
        case .rain:
            glow = NSColor(srgbRed: 0.35, green: 0.58, blue: 0.90, alpha: 1); glowAlpha = 0.20
            fx = .rain; badge = "雨"
        case .rainHeavy:
            glow = NSColor(srgbRed: 0.25, green: 0.42, blue: 0.85, alpha: 1); glowAlpha = 0.26
            fx = .rainHeavy; badge = "暴雨"
        case .coldWave:
            glow = NSColor(srgbRed: 0.55, green: 0.78, blue: 1.0, alpha: 1); glowAlpha = 0.20
            fx = .cold; badge = "降温"
        case .windy:
            glow = NSColor(srgbRed: 0.62, green: 0.82, blue: 0.92, alpha: 1); glowAlpha = 0.18
            fx = .wind; badge = "大风"
        case .hot:
            glow = NSColor(srgbRed: 1.0, green: 0.58, blue: 0.32, alpha: 1); glowAlpha = 0.22
            fx = .heat; badge = "高温"
        case .snow:
            glow = NSColor(srgbRed: 0.85, green: 0.94, blue: 1.0, alpha: 1); glowAlpha = 0.20
            fx = .snow; badge = "雪"
        case .haze:
            glow = NSColor(srgbRed: 0.70, green: 0.72, blue: 0.70, alpha: 1); glowAlpha = 0.18
            fx = .fog; badge = "雾"     // 原「≋」三条横线认不出；用「雾」（WMO 45 即 fog），比「霾」笔画少更清晰
        case .unknown:
            glow = NSColor(srgbRed: 0.55, green: 0.70, blue: 0.85, alpha: 1); glowAlpha = 0.12
            fx = .none; badge = ""      // 天气未知时不画角标
        }

        return VisualProfile(eye: eye, eyeColor: eyeColor, glow: glow, glowAlpha: glowAlpha,
                             fx: fx, badge: badge, moodWord: emotion.rawValue)
    }
}

// MARK: - 绘制器

/// 在 PetView 已绘制的“同帧表情贴片”之上叠加氛围光、天气特效与角标。
/// 眼睛表情不再在此绘制，避免运行时坐标计算造成偏移。
enum EmotionVisualRenderer {

    /// 主入口：在 context 当前坐标系（NSView 默认，原点左下、y 向上）绘制。
    static func draw(profile: VisualProfile,
                     in rect: NSRect,
                     time: TimeInterval) {
        drawGlow(profile, rect: rect)
        drawWeatherFx(profile.fx, rect: rect, time: time)
        drawBadge(profile, rect: rect)
    }

    // 氛围柔光：猫身后的一圈渐变，让整体色调随天气改变
    private static func drawGlow(_ p: VisualProfile, rect: NSRect) {
        let g = NSGraphicsContext.current?.cgContext
        let color = p.glow.withAlphaComponent(p.glowAlpha).cgColor
        let fade = p.glow.withAlphaComponent(0).cgColor
        g?.saveGState()
        let center = CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.02)
        let r = rect.width * 0.46
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [color, fade] as CFArray,
                                 locations: [0, 1]) {
            g?.drawRadialGradient(grad, startCenter: center, startRadius: r * 0.15,
                                  endCenter: center, endRadius: r,
                                  options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        g?.restoreGState()
    }

    // 天气特效：围绕猫身的轻量动画，透明度克制，保持"安静陪伴"
    private static func drawWeatherFx(_ fx: WeatherFx, rect: NSRect, time: TimeInterval) {
        let g = NSGraphicsContext.current?.cgContext
        g?.saveGState()
        let t = time
        switch fx {
        case .sun:
            let c = NSColor(srgbRed: 1.0, green: 0.85, blue: 0.35, alpha: 0.85)
            let cx = rect.maxX - rect.width * 0.16, cy = rect.maxY - rect.height * 0.14
            let rr = rect.width * 0.045
            c.setFill(); NSBezierPath(ovalIn: NSRect(x: cx-rr, y: cy-rr, width: rr*2, height: rr*2)).fill()
            let ray = NSBezierPath()
            for i in 0..<8 {
                let a = CGFloat(i) * .pi / 4 + CGFloat(t.truncatingRemainder(dividingBy: 6.28)) * 0.05
                ray.move(to: NSPoint(x: cx + cos(a)*rr*1.7, y: cy + sin(a)*rr*1.7))
                ray.line(to: NSPoint(x: cx + cos(a)*rr*2.5, y: cy + sin(a)*rr*2.5))
            }
            ray.lineWidth = 1.5; NSColor(srgbRed: 1.0, green: 0.85, blue: 0.35, alpha: 0.6).setStroke(); ray.stroke()

        case .rain, .rainHeavy:
            let dense = fx == .rainHeavy
            let count = dense ? 9 : 6
            let col = NSColor(srgbRed: 0.62, green: 0.82, blue: 1.0, alpha: dense ? 0.75 : 0.55)
            col.setStroke()
            let path = NSBezierPath(); path.lineWidth = dense ? 1.6 : 1.2
            let speed: CGFloat = dense ? 150 : 95
            for i in 0..<count {
                let seed = CGFloat(i) * 37.7
                let fx = (seed + CGFloat(t) * 22) / rect.width
                let px = fx.truncatingRemainder(dividingBy: 0.78)
                let x = rect.minX + rect.width * (0.12 + px)
                let fy = (seed * 0.7 + CGFloat(t) * speed) / rect.height
                let py = fy.truncatingRemainder(dividingBy: 1.0)
                let y = rect.minY + rect.height * (1.0 - py)
                path.move(to: NSPoint(x: x, y: y))
                path.line(to: NSPoint(x: x-3, y: y-9))
            }
            path.stroke()

        case .snow:
            let col = NSColor.white.withAlphaComponent(0.85)
            col.setFill()
            for i in 0..<7 {
                let seed = CGFloat(i) * 53.3
                let fx = (seed + sin(CGFloat(t) + seed) * 8) / rect.width
                let px = fx.truncatingRemainder(dividingBy: 0.78)
                let x = rect.minX + rect.width * (0.12 + px)
                let fy = (seed + CGFloat(t) * 35) / rect.height
                let py = fy.truncatingRemainder(dividingBy: 1.0)
                let y = rect.minY + rect.height * (1.0 - py)
                let r: CGFloat = 1.6 + CGFloat(i % 3) * 0.5
                NSBezierPath(ovalIn: NSRect(x: x-r, y: y-r, width: r*2, height: r*2)).fill()
            }

        case .wind:
            let col = NSColor.white.withAlphaComponent(0.5)
            col.setStroke()
            for i in 0..<3 {
                let path = NSBezierPath(); path.lineWidth = 1.4
                let y = rect.minY + rect.height * (0.25 + CGFloat(i)*0.22)
                let off = (CGFloat(t*70) + CGFloat(i)*30).truncatingRemainder(dividingBy: rect.width*1.2)
                let x0 = rect.minX - rect.width*0.1 + off
                path.move(to: NSPoint(x: x0, y: y))
                path.curve(to: NSPoint(x: x0+rect.width*0.35, y: y+4),
                           controlPoint1: NSPoint(x: x0+rect.width*0.12, y: y+6),
                           controlPoint2: NSPoint(x: x0+rect.width*0.22, y: y-3))
                path.stroke()
            }

        case .fog:
            let col = NSColor(srgbRed: 0.85, green: 0.86, blue: 0.85, alpha: 0.28)
            col.setFill()
            for i in 0..<3 {
                let y = rect.minY + rect.height * (0.14 + CGFloat(i)*0.13)
                let w = rect.width * (0.55 - CGFloat(i)*0.08)
                let x = rect.minX + rect.width*0.16 + sin(CGFloat(t)*0.7 + CGFloat(i))*8
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 6),
                             xRadius: 3, yRadius: 3).fill()
            }

        case .heat:
            let col = NSColor(srgbRed: 1.0, green: 0.6, blue: 0.35, alpha: 0.45)
            col.setStroke()
            for i in 0..<3 {
                let path = NSBezierPath(); path.lineWidth = 1.4
                let x = rect.minX + rect.width*(0.30 + CGFloat(i)*0.18)
                let base = rect.maxY - rect.height*0.12
                let wig = sin(CGFloat(t*2) + CGFloat(i))*4
                path.move(to: NSPoint(x: x, y: base))
                path.curve(to: NSPoint(x: x+wig, y: base+14),
                           controlPoint1: NSPoint(x: x-5, y: base+5),
                           controlPoint2: NSPoint(x: x+6, y: base+9))
                path.stroke()
            }
            // 汗滴
            let drop = NSColor(srgbRed: 0.55, green: 0.85, blue: 1.0, alpha: 0.8)
            drop.setFill()
            let dx = rect.maxX - rect.width*0.24, dy = rect.maxY - rect.height*0.28
            NSBezierPath(ovalIn: NSRect(x: dx-2.5, y: dy-3.5, width: 5, height: 7)).fill()

        case .cold:
            // 哈气白雾
            let col = NSColor.white.withAlphaComponent(0.4)
            col.setFill()
            for i in 0..<3 {
                let r = rect.width*(0.03 + CGFloat(i)*0.012)
                let x = rect.maxX - rect.width*(0.22 + CGFloat(i)*0.06) - CGFloat(t*6).truncatingRemainder(dividingBy: 10)
                let y = rect.minY + rect.height*0.30 + CGFloat(i)*4
                NSBezierPath(ovalIn: NSRect(x: x-r, y: y-r*0.6, width: r*2, height: r*1.2)).fill()
            }

        case .none: break
        }
        g?.restoreGState()
    }

    // 天气角标：右下角留白处的中文单字。
    // 用文字而非符号：符号（尤其「≋」）在小尺寸下既认不出、又因内边距而显得很小；
    // 文字字号可直接控制视觉大小，且零认知成本。
    private static func drawBadge(_ p: VisualProfile, rect: NSRect) {
        let text = p.badge
        guard !text.isEmpty else { return }   // 天气未知时不画角标

        // 单字用大字号，双字（暴雨/降温/大风/高温）自动缩小，保证都在右下角放得下
        let fontSize = rect.width * (text.count <= 1 ? 0.215 : 0.135)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .strokeColor: NSColor.black.withAlphaComponent(0.55),
            .strokeWidth: -3.0        // 负值 = 描边并填充，深浅壁纸都可读
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        str.draw(at: NSPoint(x: rect.maxX - size.width - rect.width * 0.055,
                             y: rect.minY + rect.height * 0.045))
    }
}
