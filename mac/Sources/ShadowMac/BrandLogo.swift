import SwiftUI
import AppKit

/// ShadowingTalk 统一品牌 Logo（与 AppIcon.icns 同源的新图标），
/// 用于左侧栏品牌头、首页顶部品牌区与设置页底部关于区。
struct BrandLogoView: View {
    var size: CGFloat = 48
    var shadow: Bool = true

    private static let sharedImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "BrandLogo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.module.url(forResource: "BrandLogo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let appIcon = NSApp.applicationIconImage {
            return appIcon
        }
        return nil
    }()

    var body: some View {
        Group {
            if let img = Self.sharedImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).fill(Theme.brandGreen)
                    MascotParrot(size: size * 0.8)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(width: size, height: size)
        .shadow(color: shadow ? Color.black.opacity(0.10) : Color.clear, radius: size * 0.12, y: size * 0.06)
        .allowsHitTesting(false)
    }
}
