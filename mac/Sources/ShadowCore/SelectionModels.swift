import Foundation

// 划词捕获模型：与翻译应用的选区捕获接口保持一致，供全局划词、双击查词和浮动面板共用。

public enum CaptureSource: String, Sendable, Codable {
    case accessibility
    case clipboardHotkey
    case pasteboardDirect
    case ocr
    case manual
}

public struct CaptureResult: Sendable, Equatable {
    public var text: String
    public var context: String?
    public var source: CaptureSource
    public var appName: String?
    public var bundleID: String?
    public var isTruncated: Bool
    public var capturedAt: Date

    public init(text: String, context: String? = nil, source: CaptureSource,
                appName: String? = nil, bundleID: String? = nil,
                isTruncated: Bool = false, capturedAt: Date = Date()) {
        self.text = text
        self.context = context
        self.source = source
        self.appName = appName
        self.bundleID = bundleID
        self.isTruncated = isTruncated
        self.capturedAt = capturedAt
    }
}

public enum CaptureError: Error, Sendable, Equatable {
    case accessibilityNotTrusted
    case secureInputBlocked
    case excludedApp(String)
    case noSelection
    case timeout
    case userCancelled

    public var message: String {
        switch self {
        case .accessibilityNotTrusted: return "未获得辅助功能权限：请到「系统设置 → 隐私与安全性 → 辅助功能」开启 ShadowingTalk 后重试。"
        case .secureInputBlocked: return "当前是安全输入或密码管理器，已阻止读取选中文本。"
        case .excludedApp: return "当前应用在排除列表中，已跳过划词读取。"
        case .noSelection: return "没有读到选中文本，请先选中文字后重试。"
        case .timeout: return "读取选中文本超时，请重试或开启剪贴板回退。"
        case .userCancelled: return "已取消划词。"
        }
    }
}

public struct LanguagePair: Hashable, Sendable, Codable {
    public var source: String
    public var target: String

    public init(source: String, target: String) {
        self.source = source
        self.target = target
    }

    public static let enToZh = LanguagePair(source: "en", target: "zh-Hans")
    public static let zhToEn = LanguagePair(source: "zh-Hans", target: "en")

    public static func detect(for text: String) -> LanguagePair {
        let hasCJK = text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) ||
            (0x3400...0x4DBF).contains(scalar.value) ||
            (0xF900...0xFAFF).contains(scalar.value)
        }
        return hasCJK ? .zhToEn : .enToZh
    }
}

public extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
