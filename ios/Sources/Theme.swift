import SwiftUI
import UIKit

private struct AppReduceMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var appReduceMotion: Bool {
        get { self[AppReduceMotionKey.self] }
        set { self[AppReduceMotionKey.self] = newValue }
    }
}

enum Brand {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255, blue: CGFloat(hex & 255)/255, alpha: 1)
        })
    }
    static func hex(_ value: UInt32, _ alpha: Double = 1) -> Color {
        Color(red: Double((value >> 16) & 255)/255, green: Double((value >> 8) & 255)/255, blue: Double(value & 255)/255, opacity: alpha)
    }
    static let paper = dynamic(0xF2F6FB, 0x070C14)
    static let surface = dynamic(0xFFFFFF, 0x101824)
    static let surface2 = dynamic(0xE9F0F8, 0x151E2A)
    static let selection = dynamic(0xCDEBFA, 0x18364A)
    static let line = dynamic(0xD7E0EC, 0x223044)
    static let ink = dynamic(0x0C1826, 0xF2F5FA)
    static let muted = dynamic(0x5E7189, 0x8C9BB3)
    static let green = dynamic(0x0D8ED0, 0x55C8F5)
    static let brandDeep = dynamic(0x0A6FA8, 0x2AA9E0)
    static let info = dynamic(0x0D8ED0, 0x55C8F5)
    static let amber = dynamic(0x9A6B10, 0xF2C14E)
    static let orange = dynamic(0xB45309, 0xF59E0B)
    static let violet = dynamic(0x6D4AE0, 0xA78BFA)
    static let red = dynamic(0xD1495B, 0xFF7A7A)
    static let liaison = dynamic(0x17703A, 0x5EE6A8)
    // Stage stays dark in both modes (03 replaces the 02 #173E31).
    static let stageTop = hex(0x08131F)
    static let stageBottom = hex(0x0D2235)
    static let stageText = hex(0xF2F5FA)
    static let stageSecondary = hex(0x9DB1C7)
    static var stage: LinearGradient {
        LinearGradient(colors: [stageTop, stageBottom], startPoint: .top, endPoint: .bottom)
    }
    // Filled buttons keep white text on the light brand fill in both modes (white/brand 5.02).
    static let buttonFill = hex(0x55C8F5)
    static let buttonFillPressed = hex(0x2AA9E0)
    static let onPrimary = hex(0x04111C)
}

enum AppMetrics {
    static let margin: CGFloat = 20
    static let compactMargin: CGFloat = 16
    static let readingMargin: CGFloat = 24
    static let section: CGFloat = 24
    static let group: CGFloat = 12
    static let inline: CGFloat = 8
    static let maxReadingWidth: CGFloat = 560
    static let touch: CGFloat = 44
    static let primary: CGFloat = 54
    static let radiusButton: CGFloat = 16
    static let radiusCard: CGFloat = 16
    static let radiusStage: CGFloat = 24
    static let radiusSheet: CGFloat = 24
    static let radiusBadge: CGFloat = 6
    static let hairline: CGFloat = 0.5
}

extension LearningTrack {
    var color: Color { self == .seven ? Brand.green : Brand.violet }
}

extension View {
    func pagePadding(compact: Bool = false) -> some View {
        padding(.horizontal, compact ? AppMetrics.compactMargin : AppMetrics.margin)
    }
    /// Scales a custom point size with Dynamic Type, optionally capped (e.g. sentence AX max 40).
    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    relativeTo style: Font.TextStyle = .body, max: CGFloat? = nil) -> some View {
        modifier(ScaledFontModifier(size: size, weight: weight, design: design, style: style, max: max))
    }
    func pageTitle() -> some View { font(.system(.title, weight: .bold)) }
    func courseTitle() -> some View { font(.system(.title2, weight: .semibold)) }
    func sectionTitle() -> some View { font(.system(.title3, weight: .semibold)) }
    func listTitle() -> some View { font(.body.weight(.medium)) }
    func listSub() -> some View { font(.subheadline) }
    func footnoteText() -> some View { font(.footnote) }
    func englishSentence(max: CGFloat? = nil, design: Font.Design = .default) -> some View {
        scaledFont(size: 30, weight: .medium, design: .default, relativeTo: .title, max: max ?? 40).lineSpacing(6)
    }
    func reviewSentence() -> some View {
        scaledFont(size: 24, weight: .medium, design: .default, relativeTo: .title2).lineSpacing(6)
    }
    func chineseTranslation() -> some View {
        scaledFont(size: 16, weight: .regular, design: .default, relativeTo: .body).lineSpacing(8)
    }
    func nexusCard(padding: CGFloat = 16, radius: CGFloat = AppMetrics.radiusCard) -> some View {
        self.padding(padding)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
    }
}

struct ScaledFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design
    private let maxSize: CGFloat?

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, style: Font.TextStyle, max: CGFloat?) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight; self.design = design; self.maxSize = max
    }
    func body(content: Content) -> some View {
        let scaled = maxSize.map { Swift.min(size, $0) } ?? size
        content.font(.system(size: scaled, weight: weight, design: design))
    }
}

struct PageBackdrop: View {
    var body: some View {
        ZStack {
            Brand.paper.ignoresSafeArea()
            LinearGradient(colors: [Brand.green.opacity(0.12), Color.clear, Brand.violet.opacity(0.07)], startPoint: .topTrailing, endPoint: .bottomLeading).ignoresSafeArea()
            RadialGradient(colors: [Brand.info.opacity(0.10), Color.clear], center: .topLeading, startRadius: 10, endRadius: 340).ignoresSafeArea()
        }
    }
}

struct PageScroll<Content: View>: View {
    var spacing: CGFloat = AppMetrics.section
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) { content }
                    .frame(maxWidth: AppMetrics.maxReadingWidth, alignment: .leading)
                    .padding(.horizontal, proxy.size.width <= 375 ? AppMetrics.compactMargin : AppMetrics.margin)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            }.background(PageBackdrop())
        }.background(PageBackdrop())
    }
}

struct PressScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(Brand.onPrimary)
            .frame(maxWidth: .infinity, minHeight: AppMetrics.primary).padding(.horizontal, 12)
            .background(enabled ? (configuration.isPressed ? Brand.buttonFillPressed : Brand.buttonFill) : Brand.buttonFill.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton))
            .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusButton).stroke(Color.white.opacity(0.10), lineWidth: AppMetrics.hairline))
            .shadow(color: enabled ? Brand.buttonFill.opacity(configuration.isPressed ? 0.10 : 0.24) : .clear, radius: 12, x: 0, y: 6)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: AppMetrics.radiusButton))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium)).foregroundStyle(Brand.green)
            .frame(minHeight: AppMetrics.touch).padding(.horizontal, 14)
            .background(Brand.surface.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton))
            .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusButton).stroke(Brand.line, lineWidth: AppMetrics.hairline))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct GhostButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium)).foregroundStyle(Brand.green)
            .frame(minHeight: AppMetrics.touch).padding(.horizontal, 12)
            .background(Brand.green.opacity(configuration.isPressed ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Mac/iPhone review rating tone: 1 danger, 2 amber/solid orange, 3 brand.
struct RatingButtonStyle: ButtonStyle {
    let tone: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: AppMetrics.primary)
            .background(tone.opacity(configuration.isPressed ? 0.82 : 1), in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton))
            .shadow(color: tone.opacity(configuration.isPressed ? 0.10 : 0.22), radius: 10, x: 0, y: 4)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct PaperCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(16).background(Brand.surface, in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
            .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.045), radius: 12, x: 0, y: 5)
    }
}

struct Notice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "info.circle").font(.footnote).foregroundStyle(Brand.muted)
            .lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
    }
}

struct Badge: View {
    let text: String
    var color: Color = Brand.green
    init(_ text: String, color: Color = Brand.green) { self.text = text; self.color = color }
    init(text: String, color: Color = Brand.green) { self.text = text; self.color = color }
    var body: some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(color)
            .padding(.vertical, 4).padding(.horizontal, 7)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: AppMetrics.radiusBadge))
    }
}

struct CoverThumb: View {
    let title: String
    var accent: Color = Brand.green
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(accent).frame(width: 3)
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.12))
                Ellipse().stroke(accent.opacity(0.25), lineWidth: 0.7).frame(width: 40, height: 64).rotationEffect(.degrees(-20)).offset(x: 26, y: -2)
                Text(String(title.prefix(1))).scaledFont(size: 22, weight: .regular, design: .serif, relativeTo: .title3)
                    .foregroundStyle(accent).padding(8)
            }
        }.frame(width: 58, height: 76).clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
    }
}

struct EditorialRow: View {
    @EnvironmentObject private var store: LibraryStore
    let material: Material
    var stateLabel: String {
        if let phase = store.downloadPhase(for: material.id) {
            switch phase { case .downloading(let value): return "下载中 \(Int(value * 100))%"; case .verifying: return "校验中"; case .failed: return "下载失败 · 可重试" }
        }
        switch store.availability(for: material) {
        case .textOnly: return "原创文本 · 无媒体"
        case .ready: return "已下载 · 离线可用"
        case .stale(let version): return "离线 v\(version) · 云端 v\(material.version)"
        case .notDownloaded: return "未下载 · 需连接云库"
        }
    }
    var subtitle: String {
        let track = store.preferredTrack(for: material)?.title
        let source = material.isDemo ? "原创文本" : "来自 Mac"
        let parts = [track, source, "\(material.sections.count) 小节 · \(material.sentences.count) 句"].compactMap { $0 }
        return parts.joined(separator: " · ")
    }
    var body: some View {
        HStack(spacing: 14) {
            CoverThumb(title: material.title, accent: store.preferredTrack(for: material)?.color ?? Brand.green)
            VStack(alignment: .leading, spacing: 6) {
                Text(material.title).listTitle().foregroundStyle(Brand.ink)
                Text(subtitle).font(.footnote).foregroundStyle(Brand.muted)
                Text(stateLabel).font(.caption2.weight(.medium)).foregroundStyle(stateColor)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Brand.muted).accessibilityHidden(true)
        }.frame(maxWidth: .infinity, minHeight: 80, alignment: .leading).padding(.vertical, 14)
            .overlay(alignment: .bottom) { Rectangle().fill(Brand.line).frame(height: AppMetrics.hairline) }
    }
    private var stateColor: Color {
        if case .ready = store.availability(for: material) { return Brand.green }
        if case .stale = store.availability(for: material) { return Brand.amber }
        if case .failed = store.downloadPhase(for: material.id) { return Brand.red }
        return Brand.muted
    }
}

struct ConnectionStatus: View {
    @EnvironmentObject private var store: LibraryStore
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Label(store.connected ? "私人云库 · 已连接" : store.configured ? "云库自动连接中 · 离线可用" : "未连接云库 · 本机可用", systemImage: store.connected ? "checkmark.circle" : "circle")
                .font(.footnote).foregroundStyle(Brand.muted)
            Spacer(minLength: 0)
            if store.loading || (store.configured && !store.connected) {
                ProgressView().controlSize(.small)
            }
        }
    }
}

enum Haptics {
    /// Respects system Reduce Motion and the app's `减少动效` setting.
    private static var enabled: Bool {
        !UIAccessibility.isReduceMotionEnabled && !UserDefaults.standard.bool(forKey: "settings.reduceMotion")
    }
    static func lap() { if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func selection() { if enabled { UISelectionFeedbackGenerator().selectionChanged() } }
    static func success() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func warning() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }
}
