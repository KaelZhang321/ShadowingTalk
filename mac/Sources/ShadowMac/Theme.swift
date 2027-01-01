import SwiftUI
import AppKit
import ShadowCore

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

/// 深翡翠青 × 靛蓝 × 雾灰米白 独立视觉体系（v1.6 起与参考项目拉开明显差异）：
/// 主色翡翠青 #167D6B、深色 #0F5E50、交互靛蓝 #2B6CB0、雾灰米白底 #F3F5F4、琥珀强调 #D97706。
enum Theme {
    static let brandGreen = Color(hex: 0x167D6B)
    static let brandGreenDark = Color(hex: 0x0F5E50)
    static let greenTint = Color(hex: 0xE6F4F1)
    static let greenText = Color(hex: 0x0F5E50)
    static let primaryBlue = Color(hex: 0x2B6CB0)
    static let primaryBlueDark = Color(hex: 0x1E4E8C)
    static let yellow = Color(hex: 0xD99B26)
    static let orangeAccent = Color(hex: 0xD97706)
    static let pinkLight = Color(hex: 0xFBE4D8)
    static let skyLight = Color(hex: 0xE8F1FA)
    static let purpleLight = Color(hex: 0xECE8F7)
    static let softGray = Color(hex: 0xEEF2F1)
    static let borderGray = Color(hex: 0xDCE3E1)
    static let textPrimary = Color(hex: 0x2D3A38)
    static let textSecondary = Color(hex: 0x64736F)
    static let heading = Color(hex: 0x102A26)
    static let warmCardBg = Color(hex: 0xFAF7EF)
    static let warmCardStroke = Color(hex: 0xE7DEC8)
    static let focusRed = Color(hex: 0xB5472F)
    static let stageBg = Color(hex: 0x0E1F1D)
    static let stageBg2 = Color(hex: 0x18332F)

    // 兼容既有视图的语义别名
    static let brandBg = Color(hex: 0x0E1F1D)
    static let cardDark = Color(hex: 0x18332F)
    static let orange = Color(hex: 0xD97706)
    static let orangeDeep = Color(hex: 0xB45309)
    static let teal = brandGreen
    static let blue = primaryBlue
    static let amber = Color(hex: 0xC98A12)
    static let violet = Color(hex: 0x7C5CBF)
    static let red = Color(hex: 0xD9534F)

    // 固定浅色纸感表面（RootView 强制 light scheme，保证深色系统下对比度一致）
    static var surface: Color { Color.white }
    static var surface2: Color { Color(hex: 0xF6F8F7) }
    static var raised: Color { Color(hex: 0xEDF2F0) }
    static var stroke: Color { Color(hex: 0xDCE3E1) }

    static func levelColor(_ level: String) -> Color {
        if level.hasPrefix("A") { return brandGreen }
        if level.hasPrefix("B1") { return primaryBlue }
        if level.hasPrefix("B2") { return orangeAccent }
        return violet
    }

    static func scoreColor(_ score: Int) -> Color {
        if score >= 90 { return brandGreenDark }
        if score >= 80 { return primaryBlueDark }
        if score >= 65 { return orangeAccent }
        return red
    }
}

// MARK: - 玩具风立体按钮（底部实色厚边，按压下沉，对齐 toyButtonShadow Offset(0, 4~5)）

struct ToyButtonStyle: ButtonStyle {
    var color: Color = Theme.brandGreen
    var shadowColor: Color = Theme.brandGreenDark
    var textColor: Color = .white
    var cornerRadius: CGFloat = 16
    var hPad: CGFloat = 20
    var vPad: CGFloat = 12
    var depth: CGFloat = 4
    var fontSize: CGFloat = 14
    var expandWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .font(.system(size: fontSize, weight: .heavy))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .frame(maxWidth: expandWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: min(cornerRadius, 14), style: .continuous)
                    .fill(color)
            )
            .opacity(pressed ? 0.86 : 1.0)
            .shadow(color: color.opacity(0.22), radius: pressed ? 1 : 5, x: 0, y: pressed ? 0.5 : 2)
            .contentShape(RoundedRectangle(cornerRadius: min(cornerRadius, 14), style: .continuous))
    }
}

/// 白底灰边立体次按钮（参考「播放发音」「播放原句」按钮）
struct ToyOutlineButtonStyle: ButtonStyle {
    var textColor: Color = Theme.primaryBlueDark
    var borderColor: Color = Theme.borderGray
    var shadowColor: Color = Color(hex: 0xD6D3DC)
    var fillColor: Color = .white
    var cornerRadius: CGFloat = 14
    var hPad: CGFloat = 16
    var vPad: CGFloat = 11
    var fontSize: CGFloat = 13
    var depth: CGFloat = 3

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .background(RoundedRectangle(cornerRadius: min(cornerRadius, 12), style: .continuous).fill(fillColor))
            .overlay(RoundedRectangle(cornerRadius: min(cornerRadius, 12), style: .continuous).strokeBorder(borderColor, lineWidth: 1))
            .opacity(pressed ? 0.85 : 1.0)
            .shadow(color: Color.black.opacity(0.04), radius: 3, x: 0, y: 1)
            .contentShape(RoundedRectangle(cornerRadius: min(cornerRadius, 12), style: .continuous))
    }
}

extension View {
    func toyPrimary(_ color: Color = Theme.brandGreen, shadow: Color = Theme.brandGreenDark, fontSize: CGFloat = 14) -> some View {
        self.buttonStyle(ToyButtonStyle(color: color, shadowColor: shadow, fontSize: fontSize))
    }

    func toyOutline(_ textColor: Color = Theme.primaryBlueDark, fontSize: CGFloat = 13) -> some View {
        self.buttonStyle(ToyOutlineButtonStyle(textColor: textColor, fontSize: fontSize))
    }

    /// 点击瞬间即给出缩放+压暗回弹反馈，不等异步结果返回就能感到「按到了」。
    func feedbackButton(scale: CGFloat = 0.94) -> some View {
        self.buttonStyle(FeedbackButtonStyle(pressedScale: scale))
    }
}

struct FeedbackButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .scaleEffect(pressed ? pressedScale : 1.0)
            .brightness(pressed ? -0.05 : 0)
            .shadow(color: Color.black.opacity(pressed ? 0.0 : 0.06), radius: pressed ? 0 : 3, x: 0, y: 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: pressed)
    }
}

struct QueueToneColors {
    var fg: Color
    var bg: Color
    var border: Color

    static func of(_ tone: String, filled: Bool) -> QueueToneColors {
        switch tone {
        case "green":
            return filled
                ? QueueToneColors(fg: .white, bg: Theme.brandGreen, border: Theme.brandGreenDark)
                : QueueToneColors(fg: Theme.brandGreenDark, bg: Theme.greenTint, border: Theme.brandGreen.opacity(0.5))
        case "red":
            return filled
                ? QueueToneColors(fg: .white, bg: Color(hex: 0xDC2626), border: Color(hex: 0xB91C1C))
                : QueueToneColors(fg: Color(hex: 0xDC2626), bg: Color(hex: 0xFFF1F2), border: Color(hex: 0xFDA4AF))
        case "amber":
            return filled
                ? QueueToneColors(fg: .white, bg: Theme.orangeAccent, border: Theme.orangeDeep)
                : QueueToneColors(fg: Theme.orangeDeep, bg: Color(hex: 0xFFFBEB), border: Color(hex: 0xF59E0B).opacity(0.45))
        case "gray":
            return filled
                ? QueueToneColors(fg: .white, bg: Color(hex: 0x475569), border: Color(hex: 0x334155))
                : QueueToneColors(fg: Theme.textSecondary, bg: Theme.softGray, border: Theme.borderGray)
        default:
            return filled
                ? QueueToneColors(fg: .white, bg: Theme.primaryBlue, border: Theme.primaryBlueDark)
                : QueueToneColors(fg: Theme.primaryBlueDark, bg: Theme.skyLight, border: Theme.primaryBlue.opacity(0.38))
        }
    }
}

// MARK: - 通用部件

struct BrandBadge: View {
    let text: String
    var color: Color = Theme.brandGreen
    var filled: Bool = false
    var onDark: Bool = false

    private var foreground: Color {
        if filled { return Color.white }
        if onDark { return color }
        if color == Theme.brandGreen { return Theme.brandGreenDark }
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return color }
        let lum = 0.2126 * ns.redComponent + 0.7152 * ns.greenComponent + 0.0722 * ns.blueComponent
        if lum > 0.48 {
            let darkened = ns.blended(withFraction: 0.42, of: .black) ?? ns
            return Color(nsColor: darkened)
        }
        return color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(
                Capsule().fill(onDark ? Color.black.opacity(0.42) : (filled ? color : color.opacity(0.14)))
            )
            .background(Capsule().fill(onDark ? Color.clear : Color.white))
    }
}

/// 白底圆角 24 玩具卡片（toyCardShadow：黑 7% 模糊 18 y 8）
struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = 20
    var radius: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color(hex: 0xE2E8E6), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.035), radius: 10, x: 0, y: 3)
    }
}

/// 雾灰米白纯色微渐变背景（无彩色圆泡装饰，贴近桌面学习工具质感）
struct ToyBackdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(hex: 0xF3F5F4), Color(hex: 0xF7F9F8), Color(hex: 0xEFF3F1)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }
}

/// 右上角连续天数 / 今日专注分钟胶囊（参考 phrases/words/settings 页右上角白胶囊）
struct StreakTimerPill: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill").font(.system(size: 13)).foregroundStyle(Theme.orangeAccent)
                Text("\(app.progress.streak())").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Color(hex: 0xFFF7E8)))

            HStack(spacing: 4) {
                Image(systemName: "timer").font(.system(size: 12)).foregroundStyle(Theme.primaryBlueDark)
                Text("\(app.progress.todayMinutes())m").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.textPrimary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Theme.skyLight.opacity(0.85)))
        }
        .padding(4)
        .background(Capsule().fill(Color.white))
        .overlay(Capsule().strokeBorder(Theme.borderGray.opacity(0.8), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.07), radius: 14, x: 0, y: 6)
    }
}

/// 原生绘制的绿色小鹦鹉吉祥物（侧栏图标、等级卡与精讲对话气泡点缀）
struct MascotParrot: View {
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            // 身体
            Ellipse()
                .fill(Theme.brandGreen)
                .frame(width: size * 0.66, height: size * 0.66)
                .offset(y: size * 0.14)
            // 肚皮浅绿
            Ellipse()
                .fill(Color(hex: 0x7FD4C3))
                .frame(width: size * 0.42, height: size * 0.40)
                .offset(y: size * 0.2)
            // 头顶羽毛
            Capsule().fill(Theme.brandGreenDark).frame(width: size * 0.1, height: size * 0.24).rotationEffect(.degrees(-22)).offset(x: -size * 0.1, y: -size * 0.34)
            Capsule().fill(Theme.brandGreen).frame(width: size * 0.1, height: size * 0.26).rotationEffect(.degrees(10)).offset(x: size * 0.03, y: -size * 0.36)
            // 头
            Circle().fill(Theme.brandGreen).frame(width: size * 0.66, height: size * 0.66).offset(y: -size * 0.1)
            // 脸颊浅黄
            Ellipse().fill(Color(hex: 0xA7E8DA)).frame(width: size * 0.44, height: size * 0.3).offset(x: size * 0.07, y: -size * 0.04)
            // 眼睛
            Circle().fill(Color.white).frame(width: size * 0.24, height: size * 0.24).offset(x: size * 0.11, y: -size * 0.15)
            Circle().fill(Color(hex: 0x172033)).frame(width: size * 0.12, height: size * 0.12).offset(x: size * 0.14, y: -size * 0.15)
            Circle().fill(Color.white).frame(width: size * 0.04, height: size * 0.04).offset(x: size * 0.16, y: -size * 0.18)
            // 翅膀
            Ellipse().fill(Theme.brandGreenDark).frame(width: size * 0.24, height: size * 0.36).rotationEffect(.degrees(24)).offset(x: -size * 0.24, y: size * 0.12)
            // 喙
            TriangleBeak().fill(Color(hex: 0xFFC800)).frame(width: size * 0.22, height: size * 0.2).offset(x: size * 0.29, y: -size * 0.05)
            // 脚爪
            Capsule().fill(Color(hex: 0xFF9600)).frame(width: size * 0.12, height: size * 0.06).offset(x: -size * 0.08, y: size * 0.44)
            Capsule().fill(Color(hex: 0xFF9600)).frame(width: size * 0.12, height: size * 0.06).offset(x: size * 0.1, y: size * 0.44)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

private struct TriangleBeak: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.2))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY), control: CGPoint(x: rect.maxX * 0.95, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY), control: CGPoint(x: rect.maxX * 0.75, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private enum ThumbImageCache {
    static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 300
        return c
    }()
    static let loopbackSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 20
        return URLSession(configuration: cfg)
    }()
}

struct AsyncThumb: View {
    let urlString: String
    var corner: CGFloat = 16
    var baseURL: String? = nil

    @State private var loaded: NSImage?

    private var resolvedURL: URL? {
        let s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if s.hasPrefix("file://") || s.hasPrefix("http://") || s.hasPrefix("https://") { return URL(string: s) }
        if s.hasPrefix("/") && FileManager.default.fileExists(atPath: s) { return URL(fileURLWithPath: s) }
        guard let baseURL, !baseURL.isEmpty, !LocalEngine.isNativeMode(baseURL) else { return nil }
        let b = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        let path = s.hasPrefix("/") ? s : "/" + s
        return URL(string: b + path)
    }

    var body: some View {
        Group {
            if let nsImage = loaded {
                Image(nsImage: nsImage).resizable().scaledToFill()
            } else {
                placeholder(icon: urlString.isEmpty ? "photo" : nil)
            }
        }
        .aspectRatio(16/9, contentMode: .fit)
        .background(Theme.brandBg.opacity(0.92))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: resolvedURL?.absoluteString ?? urlString) { await load() }
    }

    private func load() async {
        guard let u = resolvedURL else { loaded = nil; return }
        let key = u.absoluteString as NSString
        if let hit = ThumbImageCache.cache.object(forKey: key) {
            loaded = hit
            return
        }
        if u.isFileURL {
            if let img = NSImage(contentsOfFile: u.path) {
                ThumbImageCache.cache.setObject(img, forKey: key)
                loaded = img
            } else {
                loaded = nil
            }
            return
        }
        let host = u.host?.lowercased() ?? ""
        let sess = (host == "127.0.0.1" || host == "localhost") ? ThumbImageCache.loopbackSession : URLSession.shared
        do {
            var req = URLRequest(url: u, timeoutInterval: 20)
            req.cachePolicy = .returnCacheDataElseLoad
            let (data, _) = try await sess.data(for: req)
            if let img = NSImage(data: data), !data.isEmpty {
                ThumbImageCache.cache.setObject(img, forKey: key)
                loaded = img
            } else {
                loaded = nil
            }
        } catch {
            if !Task.isCancelled { loaded = nil }
        }
    }

    private func placeholder(icon: String?) -> some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x1E293B), Color(hex: 0x0F172A)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let icon {
                Image(systemName: icon).font(.title2).foregroundStyle(Theme.primaryBlue.opacity(0.75))
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(16/9, contentMode: .fit)
    }
}


/// UI 冒烟测试专用的一次性视图切换提示（正常启动恒为 false，不触发任何副作用）
enum UISnapshotHints {
    static var pendingPhraseReview = false
    static var pendingLessonDialog = false
    static var initialLessonSubTab: Int? = nil
}
