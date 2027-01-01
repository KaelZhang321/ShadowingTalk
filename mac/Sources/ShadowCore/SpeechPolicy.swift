import Foundation

public enum SpeechPolicy {
    public static func systemLanguage(text: String, language: String) -> String? {
        if language.lowercased().hasPrefix("zh") { return "zh-CN" }
        if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja-JP" }
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko-KR" }
        if text.unicodeScalars.contains(where: {
            (0x3400...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) || (0x20000...0x2FA1F).contains($0.value)
        }) { return "zh-CN" }
        return language.lowercased().hasPrefix("en") ? nil : language
    }
}

public struct SpeechRequestIdentity {
    public private(set) var current = UUID()
    public init() {}
    @discardableResult public mutating func invalidate() -> UUID {
        current = UUID()
        return current
    }
    public func accepts(_ token: UUID) -> Bool { current == token }
}
