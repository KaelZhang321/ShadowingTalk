#if os(macOS)
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// 判断并申请辅助功能权限。只在用户主动操作时调用。
public enum AccessibilityPermission {
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    @discardableResult
    public static func requestPrompt() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public static func openSystemSettings() {
        // macOS 13+ 使用新的“隐私与安全性”扩展锚点；若系统不识别则回退旧 URL。
        let modern = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        let legacy = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: modern), NSWorkspace.shared.open(url) {
            return
        }
        if let url = URL(string: legacy) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// 密码管理器 / 安全输入排除列表。命中后绝不读取、绝不回退剪贴板。
public enum PasswordManagerGuard {
    public static let knownExcludedBundleIDs: Set<String> = [
        "com.1password.1password",
        "com.1password.1password7",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.lastpass.LastPass",
        "com.dashlane.dashlane",
        "com.enpass.Enpass",
        "com.apple.keychainaccess",
        "com.apple.Passwords"
    ]

    public static func isExcluded(bundleID: String?, extra: Set<String> = []) -> Bool {
        guard let bundleID else { return false }
        return knownExcludedBundleIDs.contains(bundleID) || extra.contains(bundleID)
    }
}

/// 纯函数：从全文与选中范围展开到所在句子（最多 300 字符），供 AX 语境捕获与单测使用。
public enum ContextSentence {
    public static func sentenceAround(selection: NSRange, in fullText: String, maxLength: Int = 300) -> String? {
        guard !fullText.isEmpty, selection.location != NSNotFound, selection.length > 0 else { return nil }
        let ns = fullText as NSString
        guard selection.location >= 0, NSMaxRange(selection) <= ns.length else { return nil }
        let terminators = CharacterSet(charactersIn: ".!?。！？\n")
        // 向前找句子起点
        var start = selection.location
        while start > 0 {
            let ch = ns.character(at: start - 1)
            if let scalar = UnicodeScalar(ch), terminators.contains(scalar) { break }
            start -= 1
        }
        // 向后找句子终点
        var end = NSMaxRange(selection)
        while end < ns.length {
            let ch = ns.character(at: end)
            end += 1
            if let scalar = UnicodeScalar(ch), terminators.contains(scalar) { break }
        }
        // 限制长度：围绕选区截取
        if end - start > maxLength {
            let half = max(0, (maxLength - selection.length) / 2)
            start = max(start, selection.location - half)
            end = min(end, start + maxLength)
            start = max(0, end - maxLength)
        }
        let sentence = ns.substring(with: NSRange(location: start, length: end - start))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sentence.isEmpty ? nil : sentence
    }
}

private struct AXProbeResult: Sendable {
    let selectedText: String?
    let context: String?
    let error: CaptureError?
}

private enum AXInputReader {
    static func readFocusedSelection() -> AXProbeResult {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        var status = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        var element: AXUIElement?
        if status == .success, let ref = focusedRef, CFGetTypeID(ref) == AXUIElementGetTypeID() {
            element = (ref as! AXUIElement)
        } else if let app = NSWorkspace.shared.frontmostApplication {
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            var appFocused: CFTypeRef?
            status = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &appFocused)
            if status == .success, let ref = appFocused, CFGetTypeID(ref) == AXUIElementGetTypeID() {
                element = (ref as! AXUIElement)
            }
        }
        guard let element else { return AXProbeResult(selectedText: nil, context: nil, error: .noSelection) }

        // 安全输入框 / 密码字段硬拦截
        let role = stringAttribute(kAXRoleAttribute as CFString, of: element)
        let subrole = stringAttribute(kAXSubroleAttribute as CFString, of: element)
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return AXProbeResult(selectedText: nil, context: nil, error: .secureInputBlocked)
        }

        guard let selected = stringAttribute(kAXSelectedTextAttribute as CFString, of: element)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !selected.isEmpty else {
            return AXProbeResult(selectedText: nil, context: nil, error: .noSelection)
        }

        var context: String? = nil
        if let fullValue = stringAttribute(kAXValueAttribute as CFString, of: element),
           let range = selectedRange(of: element) {
            context = ContextSentence.sentenceAround(selection: range, in: fullValue)
        }
        return AXProbeResult(selectedText: selected, context: context, error: nil)
    }

    private static func stringAttribute(_ attribute: CFString, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard status == .success else { return nil }
        if let string = value as? String { return string }
        if let attributed = value as? NSAttributedString { return attributed.string }
        return nil
    }

    private static func selectedRange(of element: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value)
        guard status == .success, let axValue = value, CFGetTypeID(axValue) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axValue as! AXValue, .cfRange, &range) else { return nil }
        guard range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    /// 非结构化后台读取 + 一次性状态门实现 350ms 超时（不以 TaskGroup 包装不可取消 API）。
    static func readWithTimeout(_ seconds: Double = 0.35) async -> AXProbeResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<AXProbeResult, Never>) in
            let lock = NSLock()
            var resumed = false
            let finish: (AXProbeResult) -> Void = { result in
                lock.lock()
                let shouldResume = !resumed
                resumed = true
                lock.unlock()
                if shouldResume { continuation.resume(returning: result) }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                finish(readFocusedSelection())
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) {
                finish(AXProbeResult(selectedText: nil, context: nil, error: .timeout))
            }
        }
    }
}

/// 剪贴板完整快照（仅在内存中存活，操作后立即释放）。
@MainActor
private final class PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]
    let changeCount: Int

    init(pasteboard: NSPasteboard) {
        changeCount = pasteboard.changeCount
        var captured: [[NSPasteboard.PasteboardType: Data]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var map: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { map[type] = data }
            }
            if !map.isEmpty { captured.append(map) }
        }
        items = captured
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let newItems: [NSPasteboardItem] = items.map { map in
            let item = NSPasteboardItem()
            for (type, data) in map { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(newItems)
    }
}

/// 文本捕获服务：AX → 热键剪贴板回退 → 手动兜底。
/// 不做任何后台轮询；所有系统调用仅在用户主动触发时执行。
@MainActor
public final class SelectionCaptureService {
    public var excludedBundleIDs: Set<String>

    public init(excludedBundleIDs: Set<String> = []) {
        self.excludedBundleIDs = excludedBundleIDs
    }

    /// 用户按下划词热键时调用。`allowClipboardFallback` 来自设置。
    public func captureSelection(allowClipboardFallback: Bool) async -> Result<CaptureResult, CaptureError> {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName
        let bundleID = frontApp?.bundleIdentifier
        let now = Date()

        if PasswordManagerGuard.isExcluded(bundleID: bundleID, extra: excludedBundleIDs) {
            return .failure(.excludedApp(appName ?? bundleID ?? "未知应用"))
        }

        let ax = await AXInputReader.readWithTimeout()
        if let text = ax.selectedText, !text.isEmpty {
            return .success(CaptureResult(
                text: text,
                context: ax.context,
                source: .accessibility,
                appName: appName,
                bundleID: bundleID,
                isTruncated: text.count > 3000,
                capturedAt: now
            ))
        }
        if ax.error == .secureInputBlocked {
            return .failure(.secureInputBlocked)
        }

        if allowClipboardFallback {
            if let text = await captureViaTemporaryCopy(), !text.isEmpty {
                return .success(CaptureResult(
                    text: text,
                    context: nil,
                    source: .clipboardHotkey,
                    appName: appName,
                    bundleID: bundleID,
                    isTruncated: text.count > 3000,
                    capturedAt: now
                ))
            }
        }

        if !AccessibilityPermission.isTrusted {
            return .failure(.accessibilityNotTrusted)
        }
        return .failure(.noSelection)
    }

    /// 读取剪贴板当前文本（⌥V），不修改、不恢复、不模拟按键。
    public func captureFromPasteboard() -> Result<CaptureResult, CaptureError> {
        let frontApp = NSWorkspace.shared.frontmostApplication
        guard let raw = NSPasteboard.general.string(forType: .string) else { return .failure(.noSelection) }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.noSelection) }
        return .success(CaptureResult(
            text: text,
            context: nil,
            source: .pasteboardDirect,
            appName: frontApp?.localizedName,
            bundleID: frontApp?.bundleIdentifier,
            isTruncated: text.count > 3000,
            capturedAt: Date()
        ))
    }

    /// 临时模拟 ⌘C 读取选中文案，并在完成后恢复原剪贴板（仅当期间没有新的外部复制）。
    private func captureViaTemporaryCopy() async -> String? {
        let pasteboard = NSPasteboard.general
        let snapshot = PasteboardSnapshot(pasteboard: pasteboard)
        let beforeCount = pasteboard.changeCount

        guard let source = CGEventSource(stateID: .combinedSessionState) else { return nil }
        let keyCode = CGKeyCode(kVK_ANSI_C)
        if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
           let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) {
            keyDown.flags = .maskCommand
            keyUp.flags = .maskCommand
            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
        } else {
            return nil
        }

        var observedCount = beforeCount
        var copied: String?
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pasteboard.changeCount != beforeCount {
                observedCount = pasteboard.changeCount
                copied = pasteboard.string(forType: .string)
                break
            }
        }

        let trimmed = copied?.trimmingCharacters(in: .whitespacesAndNewlines)
        // 仅当剪贴板仍是我们写入的内容时恢复，避免覆盖用户期间的新复制
        if pasteboard.changeCount == observedCount {
            snapshot.restore(to: pasteboard)
        }
        return (trimmed?.isEmpty ?? true) ? nil : trimmed
    }
}
#endif
