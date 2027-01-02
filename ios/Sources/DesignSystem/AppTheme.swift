import SwiftUI
import UIKit

extension Color {
    init(hex: String, alpha: Double = 1.0) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let value = UInt64(cleaned, radix: 16) ?? 0
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// Parrot Shadowing 2.0 — Unified Light Edition & Dark Mode Color Tokens.
/// All views consume adaptive tokens here rather than hardcoding scattered colors.
enum AppTheme {
    enum Light {
        static let background = Color(hex: "F5F7FA")
        static let surface = Color(hex: "FFFFFF")
        static let surfaceSecondary = Color(hex: "EEF2F6")
        static let border = Color(hex: "E2E8F0")
        static let cardBorder = Color(hex: "EAEFF4")
        static let navBorder = Color(hex: "E9EEF3")

        static let primary = Color(hex: "0891A5")
        static let primaryLight = Color(hex: "DDF6F8")
        static let primaryDark = Color(hex: "087789")
        static let highlightCard = Color(hex: "E8F7F8")

        static let secondary = Color(hex: "8B7CF6")
        static let secondaryLight = Color(hex: "F0EDFF")
        static let violetCard = Color(hex: "F1EEFF")

        static let textPrimary = Color(hex: "172033")
        static let textSecondary = Color(hex: "475569")
        static let textTertiary = Color(hex: "94A3B8")
        static let textDisabled = Color(hex: "CBD5E1")
        static let textOnPrimary = Color(hex: "FFFFFF")

        static let success = Color(hex: "16A36A")
        static let warning = Color(hex: "E6A23C")
        static let error = Color(hex: "E45B65")

        // Audio Core spatial surfaces
        static let audioCoreBg = Color(hex: "E3F7F8")
        static let audioCoreRing = Color(hex: "B8E9EC")
        static let audioCoreRecordingBg = Color(hex: "FDECEF")
        static let audioCoreRecordingRing = Color(hex: "F7C6CC")
        static let audioCoreAnalyzingBg = Color(hex: "F1EEFF")
        static let audioCoreAnalyzingRing = Color(hex: "D6CEFE")
    }

    enum Dark {
        static let background = Color(hex: "080B12")
        static let surface = Color(hex: "111827")
        static let surfaceSecondary = Color(hex: "1B2433")
        static let border = Color(hex: "273244")
        static let cardBorder = Color(hex: "273244")
        static let navBorder = Color(hex: "273244")

        static let primary = Color(hex: "55D6E8")
        static let primaryLight = Color(hex: "16343D")
        static let primaryDark = Color(hex: "8AE5F0")
        static let highlightCard = Color(hex: "122833")

        static let secondary = Color(hex: "A78BFA")
        static let secondaryLight = Color(hex: "30284B")
        static let violetCard = Color(hex: "241E3B")

        static let textPrimary = Color(hex: "F5F7FA")
        static let textSecondary = Color(hex: "B7C0CC")
        static let textTertiary = Color(hex: "8491A2")
        static let textDisabled = Color(hex: "475569")
        static let textOnPrimary = Color(hex: "04101A")

        static let success = Color(hex: "34D399")
        static let warning = Color(hex: "FBBF24")
        static let error = Color(hex: "FB7185")

        // Audio Core spatial surfaces
        static let audioCoreBg = Color(hex: "0E1928")
        static let audioCoreRing = Color(hex: "1D3C4E")
        static let audioCoreRecordingBg = Color(hex: "2B141D")
        static let audioCoreRecordingRing = Color(hex: "5E2634")
        static let audioCoreAnalyzingBg = Color(hex: "1C1733")
        static let audioCoreAnalyzingRing = Color(hex: "3C316B")
    }

    /// Creates a UIKit-backed dynamic color that responds to Light/Dark mode and iOS Increase Contrast.
    static func adaptive(light: UInt32, dark: UInt32, lightHighContrast: UInt32? = nil, alpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let hex: UInt32
            if traits.userInterfaceStyle == .dark {
                hex = dark
            } else if traits.accessibilityContrast == .high, let high = lightHighContrast {
                hex = high
            } else {
                hex = light
            }
            return UIColor(
                red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255,
                alpha: alpha
            )
        })
    }

    static func adaptiveAlpha(light: UInt32, lightAlpha: CGFloat, dark: UInt32, darkAlpha: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255,
                alpha: alpha
            )
        })
    }
}
