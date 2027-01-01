import AppKit
import Carbon.HIToolbox
import Foundation
import ShadowCore

// MARK: - 划词翻译偏好（持久化到本机 SQLite AppSettings）

enum SelectionPreferences {
    static let doubleClickKey = "shadow.selection.doubleClick"
    static let clipboardFallbackKey = "shadow.selection.clipboardFallback"
    static let languageToolKey = "shadow.selection.languageTool"
    static let languageToolEndpointKey = "shadow.selection.languageToolEndpoint"

    static var doubleClickLookupEnabled: Bool {
        get { AppSettings.bool(doubleClickKey, default: true) }
        set { AppSettings.set(newValue, forKey: doubleClickKey) }
    }

    static var clipboardFallbackEnabled: Bool {
        get { AppSettings.bool(clipboardFallbackKey, default: true) }
        set { AppSettings.set(newValue, forKey: clipboardFallbackKey) }
    }

    static var languageToolEnabled: Bool {
        get { AppSettings.bool(languageToolKey, default: true) }
        set { AppSettings.set(newValue, forKey: languageToolKey) }
    }

    static var languageToolEndpoint: String {
        get {
            let raw = AppSettings.string(languageToolEndpointKey, default: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? LanguageToolClient.defaultEndpoint : raw
        }
        set { AppSettings.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: languageToolEndpointKey) }
    }
}

enum SelectionDragSuppression {
    private static var until = Date.distantPast
    static func suppress(_ seconds: Double = 1.0) { until = Date().addingTimeInterval(seconds) }
    static var isActive: Bool { Date() < until }
}

enum SelectionHotKeyID {
    static let selectionTranslation: UInt32 = 1
    static let revision: UInt32 = 2
    static let clipboardTranslation: UInt32 = 3
    static let screenshotTranslation: UInt32 = 4
}

/// 全局热键（Carbon RegisterEventHotKey，不需要辅助功能权限）。
final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    private var eventHandler: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]
    private let signature: OSType = 0x5348544B // 'SHTK'

    private init() {}

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let event, let userData else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return noErr }
            let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            DispatchQueue.main.async {
                manager.actions[id]?()
            }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    @discardableResult
    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) -> Bool {
        installHandlerIfNeeded()
        if let existing = hotKeyRefs[id] {
            UnregisterEventHotKey(existing)
            hotKeyRefs[id] = nil
            actions[id] = nil
        }
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else { return false }
        hotKeyRefs[id] = reference
        actions[id] = action
        return true
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        actions.removeAll()
    }
}

/// 全局/应用内鼠标监听：双击单词或拖拽划选后自动读取原生选区并弹出翻译浮窗（不使用 OCR 兜底）。
@MainActor
final class DoubleClickLookupMonitor {
    private let selectionCapture: SelectionCaptureService
    private let onCapture: (CaptureResult) -> Void
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pendingTask: Task<Void, Never>?
    private var isEnabled = false
    private var excludedBundleIDs: [String] = []
    private var lastTrigger = Date.distantPast
    private var dragStartLocation: NSPoint?
    private var dragStartTime: Date?
    private var dragIsLocal = false
    private var releasePollTask: Task<Void, Never>?

    init(selectionCapture: SelectionCaptureService, onCapture: @escaping (CaptureResult) -> Void) {
        self.selectionCapture = selectionCapture
        self.onCapture = onCapture
    }

    func update(enabled: Bool, excludedBundleIDs: [String]) {
        self.excludedBundleIDs = excludedBundleIDs
        isEnabled = enabled
        if enabled {
            if globalMonitor == nil {
                globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handle(event, isLocal: false)
                    }
                }
            }
            if localMonitor == nil {
                localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                    // 避免在划词浮窗自身/搜索输入框内拖选时递归弹窗
                    if let w = event.window, w.styleMask.contains(.nonactivatingPanel) {
                        return event
                    }
                    if event.window?.firstResponder is NSTextView {
                        return event
                    }
                    Task { @MainActor [weak self] in
                        self?.handle(event, isLocal: true)
                    }
                    return event
                }
            }
        } else {
            removeMonitors()
        }
    }

    private func removeMonitors() {
        releasePollTask?.cancel()
        releasePollTask = nil
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
            globalMonitor = nil
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        pendingTask?.cancel()
        pendingTask = nil
        dragStartLocation = nil
        dragStartTime = nil
    }

    func stop() {
        update(enabled: false, excludedBundleIDs: excludedBundleIDs)
    }

    private func handle(_ event: NSEvent, isLocal: Bool) {
        guard isEnabled else { return }
        if event.type == .leftMouseDown {
            if event.clickCount == 2 {
                dragStartLocation = nil
                dragStartTime = nil
                triggerLookup(maxLength: 80, delayNs: 110_000_000, isOwnApp: isLocal)
            } else if event.clickCount < 2 {
                let start = NSEvent.mouseLocation
                let startTime = Date()
                dragStartLocation = start
                dragStartTime = startTime
                dragIsLocal = isLocal
                if isLocal {
                    // SwiftUI 文本选择会进入跟踪循环吞掉 mouseUp，这里轮询鼠标释放作为兜底触发。
                    releasePollTask?.cancel()
                    releasePollTask = Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 60_000_000)
                        while !Task.isCancelled, (NSEvent.pressedMouseButtons & 1) != 0 {
                            try? await Task.sleep(nanoseconds: 40_000_000)
                        }
                        guard !Task.isCancelled, let self else { return }
                        guard self.dragStartLocation == start, self.dragStartTime == startTime else { return }
                        self.finishDrag(start: start, startTime: startTime, isLocal: true)
                    }
                }
            }
            return
        }
        if event.type == .leftMouseUp, let start = dragStartLocation, let startTime = dragStartTime {
            releasePollTask?.cancel()
            releasePollTask = nil
            finishDrag(start: start, startTime: startTime, isLocal: dragIsLocal)
        }
    }

    private func finishDrag(start: NSPoint, startTime: Date, isLocal: Bool) {
        dragStartLocation = nil
        dragStartTime = nil
        let end = NSEvent.mouseLocation
        let dx = abs(end.x - start.x)
        let dy = abs(end.y - start.y)
        let dist = hypot(dx, dy)
        let elapsed = Date().timeIntervalSince(startTime)
        // 鼠标拖拽划选超过 12pt 且持续 >= 0.12s，视为划选词句，自动弹出浮窗翻译
        if dist >= 12 && elapsed >= 0.12 {
            triggerLookup(maxLength: 1000, delayNs: 90_000_000, isOwnApp: isLocal)
        }
    }

    private func triggerLookup(maxLength: Int, delayNs: UInt64, isOwnApp: Bool) {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let bundleID = frontApp?.bundleIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier
        let targetIsOwn = isOwnApp || bundleID == ownBundleID
        if targetIsOwn && SelectionDragSuppression.isActive { return }
        if !targetIsOwn, let bundleID, PasswordManagerGuard.isExcluded(bundleID: bundleID) { return }
        if let bundleID, excludedBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) { return }
        // 划词只走系统原生选区 / 剪贴板回退；不做 OCR 兜底。需要辅助功能权限。
        guard AccessibilityPermission.isTrusted else { return }
        let now = Date()
        guard now.timeIntervalSince(lastTrigger) > 0.25 else { return }
        lastTrigger = now
        pendingTask?.cancel()
        pendingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled, let self, self.isEnabled else { return }
            if targetIsOwn && SelectionDragSuppression.isActive { return }
            let result = await self.selectionCapture.captureSelection(allowClipboardFallback: true)
            guard !Task.isCancelled, self.isEnabled else { return }
            if case .success(let capture) = result {
                let text = capture.text.trimmed
                guard !text.isEmpty, text.count <= maxLength else { return }
                self.onCapture(capture)
            }
        }
    }
}
