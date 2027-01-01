import AppKit
import Carbon.HIToolbox
import Foundation
import ShadowCore

/// 划词翻译协调器：注册全局热键（⌥D / ⌥G / ⌥V）、双击与拖选监听，并把捕获结果送入浮窗。
@MainActor
final class SelectionPanelCoordinator {
    static let shared = SelectionPanelCoordinator()

    let viewModel = SelectionPanelViewModel()
    private(set) var controller: SelectionPanelController!
    private let selectionCapture = SelectionCaptureService()
    private let screenshotController = ScreenshotController()
    private var monitor: DoubleClickLookupMonitor?
    private var started = false

    private init() {
        controller = SelectionPanelController(viewModel: viewModel)
        monitor = DoubleClickLookupMonitor(selectionCapture: selectionCapture) { [weak self] capture in
            let target = capture.bundleID.flatMap {
                NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
            } ?? NSWorkspace.shared.frontmostApplication
            self?.controller.show(capture: capture, targetApp: target)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        let manager = GlobalHotKeyManager.shared
        manager.unregisterAll()
        let option = UInt32(optionKey)
        manager.register(id: SelectionHotKeyID.selectionTranslation, keyCode: UInt32(kVK_ANSI_D), modifiers: option) { [weak self] in
            self?.triggerSelectionTranslation()
        }
        manager.register(id: SelectionHotKeyID.revision, keyCode: UInt32(kVK_ANSI_G), modifiers: option) { [weak self] in
            self?.triggerSelectionRevision()
        }
        manager.register(id: SelectionHotKeyID.clipboardTranslation, keyCode: UInt32(kVK_ANSI_V), modifiers: option) { [weak self] in
            self?.triggerClipboardTranslation()
        }
        manager.register(id: SelectionHotKeyID.screenshotTranslation, keyCode: UInt32(kVK_ANSI_S), modifiers: option) { [weak self] in
            self?.triggerScreenshotTranslation()
        }
        refreshPreferences()
    }

    func stop() {
        guard started else { return }
        started = false
        GlobalHotKeyManager.shared.unregisterAll()
        monitor?.stop()
        controller.hide()
    }

    func refreshPreferences() {
        monitor?.update(enabled: SelectionPreferences.doubleClickLookupEnabled, excludedBundleIDs: [])
    }

    // MARK: Triggers

    func triggerSelectionTranslation() {
        let targetApp = NSWorkspace.shared.frontmostApplication
        let allowClipboard = SelectionPreferences.clipboardFallbackEnabled
        Task { [weak self] in
            guard let self else { return }
            let result = await self.selectionCapture.captureSelection(allowClipboardFallback: allowClipboard)
            switch result {
            case .success(let capture):
                self.controller.show(capture: capture, targetApp: targetApp)
            case .failure(let error):
                self.handleCaptureFailure(error, targetApp: targetApp, revision: false)
            }
        }
    }

    func triggerSelectionRevision() {
        let targetApp = NSWorkspace.shared.frontmostApplication
        let allowClipboard = SelectionPreferences.clipboardFallbackEnabled
        Task { [weak self] in
            guard let self else { return }
            let result = await self.selectionCapture.captureSelection(allowClipboardFallback: allowClipboard)
            switch result {
            case .success(let capture):
                self.controller.showRevision(capture: capture, targetApp: targetApp)
            case .failure(let error):
                self.handleCaptureFailure(error, targetApp: targetApp, revision: true)
            }
        }
    }

    func triggerClipboardTranslation() {
        let targetApp = NSWorkspace.shared.frontmostApplication
        switch selectionCapture.captureFromPasteboard() {
        case .success(let capture):
            controller.show(capture: capture, targetApp: targetApp)
        case .failure:
            controller.showManual(targetApp: targetApp)
            viewModel.setError("剪贴板里没有可翻译的文本")
        }
    }

    func showManualPanel() {
        controller.showManual()
    }

    /// 应用内自绘字幕词块拖选后直接弹出翻译浮窗（无需等候系统选区/OCR）。
    func showSelectedText(_ text: String, sourceLabel: String = "划词") {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let capture = CaptureResult(
            text: clean,
            context: nil,
            source: .manual,
            appName: sourceLabel,
            bundleID: Bundle.main.bundleIdentifier,
            isTruncated: clean.count > 3000,
            capturedAt: Date()
        )
        controller.show(capture: capture, targetApp: NSWorkspace.shared.frontmostApplication)
    }

    /// ⌥S 截图取词：框选任意屏幕区域（视频字幕、图片、不可选中文本），Vision 本地 OCR 后进入划词浮窗。
    func triggerScreenshotTranslation() {
        let targetApp = NSWorkspace.shared.frontmostApplication
        screenshotController.begin { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let text):
                let capture = CaptureResult(
                    text: text,
                    context: nil,
                    source: .ocr,
                    appName: "截图 OCR",
                    bundleID: targetApp?.bundleIdentifier,
                    isTruncated: text.count > 3000,
                    capturedAt: Date()
                )
                if let targetApp, targetApp.bundleIdentifier != Bundle.main.bundleIdentifier {
                    targetApp.activate(options: [])
                }
                self.controller.show(capture: capture, targetApp: targetApp)
            case .failure(let error):
                if error is CancellationError { return }
                if let ocrError = error as? ScreenshotOCRError, ocrError == .permissionDenied { return }
                self.controller.showManual(targetApp: targetApp)
                self.viewModel.setError(error.localizedDescription)
            }
        }
    }

    private func handleCaptureFailure(_ error: CaptureError, targetApp: NSRunningApplication?, revision: Bool) {
        if error == .accessibilityNotTrusted {
            AccessibilityPermission.requestPrompt()
        }
        controller.showManual(targetApp: targetApp)
        viewModel.setError(Self.message(for: error))
        if revision {
            viewModel.isRevisionMode = true
        }
    }

    static func message(for error: CaptureError) -> String {
        switch error {
        case .accessibilityNotTrusted:
            return "未获得辅助功能权限。请在「系统设置 → 隐私与安全性 → 辅助功能」勾选 ShadowingTalk；下方可直接手动输入。"
        case .secureInputBlocked:
            return "当前为安全输入框或密码管理器，已阻止读取。"
        case .excludedApp:
            return "当前应用在排除列表中，已跳过划词。"
        case .noSelection:
            return "没有读到选中文本。请先选中文字，或使用剪贴板翻译（⌥V）；也可在下方手动输入。"
        case .timeout:
            return "读取选中文本超时，请重试。"
        case .userCancelled:
            return "已取消划词。"
        }
    }
}
