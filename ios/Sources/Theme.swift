import SwiftUI
import UIKit

private struct AppReduceMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var appReduceMotion: Bool {
        get { self[AppReduceMotionKey.self] }
        set { self[AppReduceMotionKey.self] = newValue }
    }
}

/// Parrot Shadowing 2.0 — Adaptive Light Edition & Dark Mode Semantic Palette (backed by AppTheme).
enum Brand {
    static func dynamic(_ light: UInt32, _ dark: UInt32, lightHighContrast: UInt32? = nil) -> Color {
        AppTheme.adaptive(light: light, dark: dark, lightHighContrast: lightHighContrast)
    }

    static func hex(_ value: UInt32, _ alpha: Double = 1) -> Color {
        Color(
            red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255,
            opacity: alpha
        )
    }

    // MARK: - Base Surfaces (Fog White #F5F7FA / Deep Space #080B12)
    static let paper = dynamic(0xF5F7FA, 0x080B12)
    static let surface = dynamic(0xFFFFFF, 0x111827)
    static let surface2 = dynamic(0xEEF2F6, 0x1B2433)
    static let selection = dynamic(0xDDF6F8, 0x16343D)
    static let highlightSurface = dynamic(0xE8F7F8, 0x122833)
    static let violetSurface = dynamic(0xF1EEFF, 0x241E3B)
    static let line = dynamic(0xE2E8F0, 0x273244, lightHighContrast: 0xCBD5E1)
    static let cardLine = dynamic(0xEAEFF4, 0x273244, lightHighContrast: 0xCBD5E1)
    static let navLine = dynamic(0xE9EEF3, 0x273244)

    // MARK: - Typography Ink (Increase-Contrast Aware)
    static let ink = dynamic(0x172033, 0xF5F7FA, lightHighContrast: 0x0B111E)
    static let secondaryInk = dynamic(0x475569, 0xB7C0CC, lightHighContrast: 0x334155)
    static let muted = dynamic(0x64748B, 0x9AA4B2, lightHighContrast: 0x475569)
    static let tertiary = dynamic(0x94A3B8, 0x8491A2, lightHighContrast: 0x475569)
    static let disabledInk = dynamic(0xCBD5E1, 0x475569)

    // MARK: - Brand & Semantic Colors (Teal-Cyan Primary #0891A5 / #55D6E8, Soft Violet #8B7CF6 / #A78BFA)
    static let cyan = dynamic(0x0891A5, 0x55D6E8, lightHighContrast: 0x067182)
    static let green = cyan
    static let brandDeep = dynamic(0x087789, 0x8AE5F0)
    static let info = cyan
    static let violet = dynamic(0x8B7CF6, 0xA78BFA, lightHighContrast: 0x6D5CE7)
    static let violetLight = dynamic(0xF0EDFF, 0x30284B)
    static let success = dynamic(0x16A36A, 0x34D399, lightHighContrast: 0x118052)
    static let amber = dynamic(0xE6A23C, 0xFBBF24, lightHighContrast: 0xB87714)
    static let orange = amber
    static let red = dynamic(0xE45B65, 0xFB7185, lightHighContrast: 0xC83A45)
    static let liaison = success

    // MARK: - Training Spatial Audio Core Surfaces (Light #E3F7F8 / #B8E9EC, Dark #0E1928 / #1D3C4E)
    static let stageTop = dynamic(0xE3F7F8, 0x0E1928)
    static let stageBottom = dynamic(0xEEF9FA, 0x111E30)
    static let stageRing = dynamic(0xB8E9EC, 0x1D3C4E)
    static let stageRecordingBg = dynamic(0xFDECEF, 0x2B141D)
    static let stageRecordingRing = dynamic(0xF7C6CC, 0x5E2634)
    static let stageAnalyzingBg = dynamic(0xF1EEFF, 0x1C1733)
    static let stageAnalyzingRing = dynamic(0xD6CEFE, 0x3C316B)
    static let stageText = ink
    static let stageSecondary = secondaryInk
    static var stage: LinearGradient {
        LinearGradient(colors: [stageTop, stageBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Primary Button Fill & Ambient Shadows
    static let buttonFill = dynamic(0x0891A5, 0x55D6E8, lightHighContrast: 0x067182)
    static let buttonFillPressed = dynamic(0x087789, 0x3BC2D6)
    static let onPrimary = dynamic(0xFFFFFF, 0x04101A)

    /// Ordinary card shadow: Light 4% black / Dark 30% black
    static let cardShadow = AppTheme.adaptiveAlpha(light: 0x000000, lightAlpha: 0.04, dark: 0x000000, darkAlpha: 0.30)
    /// Floating button shadow: Light 8% black / Dark 38% black
    static let floatShadow = AppTheme.adaptiveAlpha(light: 0x000000, lightAlpha: 0.08, dark: 0x000000, darkAlpha: 0.38)
    /// Popup / overlay shadow: Light 10% black / Dark 45% black
    static let popupShadow = AppTheme.adaptiveAlpha(light: 0x000000, lightAlpha: 0.10, dark: 0x000000, darkAlpha: 0.45)
}

enum AppMetrics {
    static let margin: CGFloat = 20
    static let compactMargin: CGFloat = 16
    static let readingMargin: CGFloat = 24
    static let section: CGFloat = 24
    static let group: CGFloat = 12
    static let inline: CGFloat = 8
    static let maxReadingWidth: CGFloat = 580
    static let touch: CGFloat = 44
    static let primary: CGFloat = 54
    static let secondary: CGFloat = 44
    static let radiusButton: CGFloat = 16
    static let radiusCard: CGFloat = 18
    static let radiusHighlightCard: CGFloat = 20
    static let radiusPanel: CGFloat = 24
    static let radiusStage: CGFloat = 24
    static let radiusSheet: CGFloat = 24
    static let radiusInput: CGFloat = 12
    static let radiusBadge: CGFloat = 8
    static let hairline: CGFloat = 1.0
}

/// 2.0 Motion Design tokens (Bézier Easing curves + Motion spring physics, gentle Light/Dark timing)
enum AppMotion {
    /// Snappy press response: cubic-bezier(0.20, 0.80, 0.20, 1.0) — instant feel, zero sluggishness
    static func snappyPress(_ reduce: Bool) -> Animation? {
        reduce ? nil : .timingCurve(0.20, 0.80, 0.20, 1.0, duration: 0.14)
    }
    /// Tactile spring with subtle bounce (segmented pills, star toggle, card expand)
    static func springPop(_ reduce: Bool) -> Animation? {
        reduce ? nil : .spring(duration: 0.34, bounce: 0.22)
    }
    /// Controlled physics settle (drag return, slider drop, swipe settle)
    static func springSettle(_ reduce: Bool) -> Animation? {
        reduce ? nil : .spring(duration: 0.38, bounce: 0.14)
    }
    /// Smooth state morph: cubic-bezier(0.40, 0.0, 0.20, 1.0)
    static func smoothMorph(_ reduce: Bool) -> Animation? {
        reduce ? nil : .timingCurve(0.40, 0.0, 0.20, 1.0, duration: 0.24)
    }
    /// NumberFlow-style slot-machine digit roll
    static func numberSpin(_ reduce: Bool) -> Animation? {
        reduce ? nil : .spring(duration: 0.42, bounce: 0.10)
    }

    static func micro(_ reduce: Bool) -> Animation? { snappyPress(reduce) }
    static func icon(_ reduce: Bool) -> Animation? { smoothMorph(reduce) }
    static func spring(_ reduce: Bool) -> Animation? { springPop(reduce) }
    static func page(_ reduce: Bool) -> Animation? { reduce ? nil : .timingCurve(0.20, 0.80, 0.20, 1.0, duration: 0.28) }
    static func subtitle(_ reduce: Bool) -> Animation? { smoothMorph(reduce) }
    static func word(_ reduce: Bool) -> Animation? { reduce ? nil : .timingCurve(0.20, 0.80, 0.20, 1.0, duration: 0.12) }
    static func numeric(_ reduce: Bool) -> Animation? { numberSpin(reduce) }
}

extension LearningTrack {
    var color: Color { self == .seven ? Brand.cyan : Brand.violet }
    var softSurface: Color { self == .seven ? Brand.highlightSurface : Brand.violetSurface }
    var englishTag: String { self == .seven ? "7 STEPS" : "100LS" }
    var shortDesc: String { self == .seven ? "七步渐进跟读" : "五阶段听说循环" }
}

extension View {
    func pagePadding(compact: Bool = false) -> some View {
        padding(.horizontal, compact ? AppMetrics.compactMargin : AppMetrics.margin)
    }

    func scaledFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    relativeTo style: Font.TextStyle = .body, max: CGFloat? = nil) -> some View {
        modifier(ScaledFontModifier(size: size, weight: weight, design: design, style: style, max: max))
    }

    func heroTitle() -> some View { font(.system(size: 34, weight: .bold, design: .rounded)) }
    func pageTitle() -> some View { font(.system(size: 28, weight: .bold, design: .rounded)) }
    func courseTitle() -> some View { font(.system(size: 21, weight: .semibold)) }
    func sectionTitle() -> some View { font(.system(size: 18, weight: .semibold)) }
    func listTitle() -> some View { font(.system(size: 15, weight: .semibold)) }
    func listSub() -> some View { font(.system(size: 14, weight: .regular)) }
    func footnoteText() -> some View { font(.system(size: 12, weight: .medium)) }

    func englishSentence(max: CGFloat? = nil, design: Font.Design = .default) -> some View {
        scaledFont(size: 32, weight: .medium, design: design, relativeTo: .title, max: max ?? 42).lineSpacing(6)
    }
    func reviewSentence() -> some View {
        scaledFont(size: 24, weight: .medium, design: .default, relativeTo: .title2).lineSpacing(6)
    }
    func chineseTranslation() -> some View {
        scaledFont(size: 16, weight: .regular, design: .default, relativeTo: .body).lineSpacing(6)
    }

    /// Ordinary card: #FFFFFF (Light) / #111827 (Dark), 18pt radius, #EAEFF4 border, soft 4% ambient shadow (blur 16, y: 4)
    func contentSurface(padding: CGFloat = 16, radius: CGFloat = AppMetrics.radiusCard, accentBorder: Color? = nil) -> some View {
        self.padding(padding)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(accentBorder?.opacity(0.28) ?? Brand.cardLine, lineWidth: accentBorder != nil ? 1 : 0.75)
            )
            .shadow(color: Brand.cardShadow, radius: 16, x: 0, y: 4)
    }

    /// Highlight card (Light Edition §2): #E8F7F8 (teal) or #F1EEFF (violet), 20pt radius, borderless in Light Mode
    func tintedSurface(padding: CGFloat = 18, radius: CGFloat = AppMetrics.radiusHighlightCard, tint: Color = Brand.highlightSurface) -> some View {
        self.padding(padding)
            .background(tint, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: Brand.cardShadow, radius: 16, x: 0, y: 4)
    }

    /// Floating panel / hero container (24pt radius, subtle border & ambient shadow)
    func floatingPanel(padding: CGFloat = 18, radius: CGFloat = AppMetrics.radiusPanel, accent: Color? = nil) -> some View {
        self.padding(padding)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(accent?.opacity(0.24) ?? Brand.cardLine, lineWidth: accent != nil ? 1 : 0.75)
            )
            .shadow(color: Brand.cardShadow, radius: 16, x: 0, y: 4)
    }

    /// Floating dock / overlay surface with lightweight Liquid Glass specular rim (zero live blur stall)
    func glassOverlay(radius: CGFloat = 24) -> some View {
        self.background(
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Brand.surface.opacity(0.97))
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.32), Brand.navLine, Brand.navLine.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
        )
        .shadow(color: Brand.popupShadow, radius: 16, x: 0, y: 6)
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

/// Clean Light Edition (#F5F7FA fog white without distracting neon glare) & Deep Dark spatial backdrop.
struct PageBackdrop: View {
    var accent: Color = Brand.cyan
    var breathing: Bool = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var pulse = false

    private var shouldBreathe: Bool {
        breathing && !reduceMotion && scenePhase == .active && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        ZStack {
            Brand.paper.ignoresSafeArea()
            if scheme == .dark {
                RadialGradient(
                    colors: [accent.opacity(shouldBreathe && pulse ? 0.13 : 0.08), Color.clear],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 360
                )
                .ignoresSafeArea()
                RadialGradient(
                    colors: [Brand.violet.opacity(0.06), Color.clear],
                    center: .bottomLeading,
                    startRadius: 10,
                    endRadius: 320
                )
                .ignoresSafeArea()
            } else {
                RadialGradient(
                    colors: [accent.opacity(shouldBreathe && pulse ? 0.045 : 0.025), Color.clear],
                    center: .topTrailing,
                    startRadius: 30,
                    endRadius: 340
                )
                .ignoresSafeArea()
            }
        }
        .onAppear {
            guard shouldBreathe else { return }
            withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .onChange(of: shouldBreathe) { _, active in
            if active {
                withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.25)) { pulse = false }
            }
        }
    }
}

struct PageScroll<Content: View>: View {
    var spacing: CGFloat = AppMetrics.section
    var accent: Color = Brand.cyan
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) { content }
                    .frame(maxWidth: AppMetrics.maxReadingWidth, alignment: .leading)
                    .padding(.horizontal, proxy.size.width <= 375 ? AppMetrics.compactMargin : AppMetrics.margin)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(PageBackdrop(accent: accent))
        }
        .background(PageBackdrop(accent: accent))
    }
}

struct PressScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    @Environment(\.appReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.90 : 1)
            .animation(AppMotion.snappyPress(reduceMotion), value: configuration.isPressed)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var accent: Color? = nil
    @Environment(\.isEnabled) private var enabled
    @Environment(\.appReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let fill = accent ?? (configuration.isPressed ? Brand.buttonFillPressed : Brand.buttonFill)
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(accent != nil ? Color.white : Brand.onPrimary)
            .frame(maxWidth: .infinity, minHeight: AppMetrics.primary)
            .padding(.horizontal, 16)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous)
                        .fill(enabled ? (configuration.isPressed ? fill.opacity(0.90) : fill) : Brand.disabledInk.opacity(0.55))
                    if enabled {
                        RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.28), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    }
                }
            )
            .shadow(color: enabled ? Brand.floatShadow : .clear, radius: configuration.isPressed ? 6 : 14, x: 0, y: configuration.isPressed ? 2 : 5)
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .animation(AppMotion.snappyPress(reduceMotion), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.appReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Brand.ink)
            .frame(maxWidth: .infinity, minHeight: AppMetrics.secondary)
            .padding(.horizontal, 14)
            .background(
                Brand.surface2.opacity(configuration.isPressed ? 0.72 : 1),
                in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous)
                    .stroke(Brand.line, lineWidth: 0.75)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(AppMotion.snappyPress(reduceMotion), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous))
    }
}

struct GhostButtonStyle: ButtonStyle {
    var color: Color = Brand.cyan
    @Environment(\.appReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(color)
            .frame(minHeight: AppMetrics.touch)
            .padding(.horizontal, 14)
            .background(
                (color == Brand.violet ? Brand.violetLight : Brand.selection).opacity(configuration.isPressed ? 0.7 : 1),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(AppMotion.snappyPress(reduceMotion), value: configuration.isPressed)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct RatingButtonStyle: ButtonStyle {
    let tone: Color
    @Environment(\.appReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: AppMetrics.primary)
            .background(tone.opacity(configuration.isPressed ? 0.84 : 1), in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous))
            .shadow(color: Brand.floatShadow, radius: configuration.isPressed ? 5 : 12, x: 0, y: configuration.isPressed ? 2 : 4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(AppMotion.snappyPress(reduceMotion), value: configuration.isPressed)
    }
}

struct PaperCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .contentSurface(padding: 16, radius: AppMetrics.radiusCard)
    }
}

struct Notice: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Brand.tertiary)
                .padding(.top, 2)
            Text(text)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Brand.muted)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

struct Badge: View {
    let text: String
    var color: Color = Brand.cyan
    init(_ text: String, color: Color = Brand.cyan) { self.text = text; self.color = color }
    init(text: String, color: Color = Brand.cyan) { self.text = text; self.color = color }
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.vertical, 4)
            .padding(.horizontal, 9)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct ConnectionStatus: View {
    @EnvironmentObject private var store: LibraryStore
    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(store.connected ? Brand.success : (store.configured ? Brand.amber : Brand.tertiary))
                .frame(width: 7, height: 7)
            Text(store.connected ? "云端课程已连接" : store.configured ? "云端自动连接中 · 离线可用" : "登录后自动连接云端课程")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Brand.muted)
            Spacer(minLength: 0)
            if store.loading || (store.configured && !store.connected) {
                ProgressView().controlSize(.mini).tint(Brand.cyan)
            }
        }
    }
}

enum Haptics {
    private static var enabled: Bool {
        !UIAccessibility.isReduceMotionEnabled && !UserDefaults.standard.bool(forKey: "settings.reduceMotion")
    }
    static func lap() { if enabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
    static func selection() { if enabled { UISelectionFeedbackGenerator().selectionChanged() } }
    static func success() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
    static func warning() { if enabled { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }
}
