#if os(macOS)
import Foundation
import AppKit
import CoreGraphics
import Vision

public enum ScreenCapturePermission {
    public static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 仅在用户主动触发截图翻译时调用；系统只会在首次弹窗请求一次。
    @discardableResult
    public static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public static func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

public enum ScreenshotOCRError: LocalizedError, Sendable, Equatable {
    case permissionDenied
    case noText
    case recognitionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "需要屏幕录制权限才能使用截图翻译；请在系统设置中授权后重试。"
        case .noText: return "未识别到文字，请框选包含文字的区域后重试。"
        case .recognitionFailed(let reason): return "文字识别失败：\(reason)"
        }
    }
}

public struct ScreenshotOCRLine: Sendable, Equatable, Identifiable {
    public let id: Int
    public let text: String
    public let confidence: Float
}

public struct ScreenshotOCRResult: Sendable, Equatable {
    public let text: String
    public let lines: [ScreenshotOCRLine]
}

public enum ScreenshotOCRRecognizer {
    /// 在后台线程执行 Vision OCR；结果按行自上而下、自左而右拼接。
    public static func recognize(
        image: CGImage,
        languages: [String] = ["zh-Hans", "zh-Hant", "en-US"]
    ) async throws -> ScreenshotOCRResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .fast
                    request.usesLanguageCorrection = true
                    request.recognitionLanguages = languages
                    let handler = VNImageRequestHandler(cgImage: image, options: [:])
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let sorted = observations.sorted { lhs, rhs in
                        let dy = lhs.boundingBox.maxY - rhs.boundingBox.maxY
                        if abs(dy) > 0.02 { return dy > 0 }
                        return lhs.boundingBox.minX < rhs.boundingBox.minX
                    }
                    var lines: [ScreenshotOCRLine] = []
                    for (index, observation) in sorted.enumerated() {
                        guard let candidate = observation.topCandidates(1).first else { continue }
                        let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { continue }
                        lines.append(ScreenshotOCRLine(id: index, text: text, confidence: candidate.confidence))
                    }
                    let joined = lines.map(\.text).joined(separator: "\n")
                    guard !joined.trimmed.isEmpty else {
                        continuation.resume(throwing: ScreenshotOCRError.noText)
                        return
                    }
                    continuation.resume(returning: ScreenshotOCRResult(text: joined, lines: lines))
                } catch {
                    continuation.resume(throwing: ScreenshotOCRError.recognitionFailed(error.localizedDescription))
                }
            }
        }
    }
}

public extension ContextSentence {
    /// 在完整文本中定位目标词（大小写不敏感），返回其所在句子（用于文档/截图收藏语境）。
    static func sentence(containing word: String, in fullText: String, maxLength: Int = 300) -> String? {
        let ns = fullText as NSString
        guard ns.length > 0 else { return nil }
        let range = ns.range(of: word, options: [.caseInsensitive])
        guard range.location != NSNotFound else { return nil }
        return sentenceAround(selection: range, in: fullText, maxLength: maxLength)
    }
}
#endif
