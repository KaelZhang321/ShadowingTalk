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

enum Theme {
    static let brandBg = Color(hex: 0x0A1017)
    static let cardDark = Color(hex: 0x15212D)
    static let orange = Color(hex: 0xFF8B4B)
    static let orangeDeep = Color(hex: 0xE2682A)
    static let teal = Color(hex: 0x45D6C3)
    static let amber = Color(hex: 0xE5A93C)
    static let violet = Color(hex: 0x9B7BFF)
    static let red = Color(hex: 0xFF6E6A)

    // 自适应表面色（深浅色都好看，Mac 原生质感）
    static var surface: Color { Color(nsColor: .controlBackgroundColor) }
    static var surface2: Color { Color(nsColor: .windowBackgroundColor) }
    static var raised: Color { Color(nsColor: .underPageBackgroundColor) }
    static var stroke: Color { Color.primary.opacity(0.10) }

    static func levelColor(_ level: String) -> Color {
        if level.hasPrefix("A") { return teal }
        if level.hasPrefix("B1") { return amber }
        if level.hasPrefix("B2") { return orange }
        return violet
    }

    static func scoreColor(_ score: Int) -> Color {
        if score >= 90 { return teal }
        if score >= 80 { return orange }
        if score >= 65 { return amber }
        return red
    }
}

struct BrandBadge: View {
    let text: String
    var color: Color = Theme.orange
    var filled: Bool = false
    var onDark: Bool = false

    @Environment(\.colorScheme) private var scheme

    private var foreground: Color {
        if filled || onDark { return filled ? Color.white : color }
        if scheme == .dark { return color }
        // 浅色底上，薄荷青/亮紫/亮黄等高亮度色压暗以保证可读对比度
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return color }
        let lum = 0.2126 * ns.redComponent + 0.7152 * ns.greenComponent + 0.0722 * ns.blueComponent
        if lum > 0.46 {
            let darkened = ns.blended(withFraction: 0.48, of: .black) ?? ns
            return Color(nsColor: darkened)
        }
        return color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(onDark ? Color.black.opacity(0.68) : (filled ? color : color.opacity(0.15)))
            )
    }
}

struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 3)
    }
}

struct AsyncThumb: View {
    let urlString: String
    var corner: CGFloat = 10

    var body: some View {
        AsyncImage(url: URL(string: urlString)) { phase in
            switch phase {
            case .success(let img):
                img.resizable().scaledToFill()
            case .failure:
                placeholder(icon: "photo")
            case .empty:
                placeholder(icon: nil)
            @unknown default:
                placeholder(icon: "photo")
            }
        }
        .aspectRatio(16/9, contentMode: .fit)
        .background(Theme.brandBg.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    private func placeholder(icon: String?) -> some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x15212D), Color(hex: 0x0E1822)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let icon {
                Image(systemName: icon).font(.title2).foregroundStyle(Theme.teal.opacity(0.7))
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(16/9, contentMode: .fit)
    }
}
