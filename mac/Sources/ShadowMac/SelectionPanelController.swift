import AppKit
import Combine
import SwiftUI
import ShadowCore

/// 无标题栏的悬浮划词面板：不抢焦点（手动输入时除外）、随鼠标定位、点击外部自动收起。
@MainActor
final class SelectionPanelController: NSObject, NSWindowDelegate {
    let viewModel: SelectionPanelViewModel
    private let panel: SelectionFloatingPanel
    private var cancellables = Set<AnyCancellable>()
    private var outsideClickMonitor: Any?
    private var lastSize: NSSize = .zero
    private var lastOrigin: NSPoint?
    private var justShown = false

    init(viewModel: SelectionPanelViewModel) {
        self.viewModel = viewModel
        panel = SelectionFloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 220),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.delegate = self
        panel.isFloatingPanel = true
        panel.level = .floating
        // 不使用 .transient：划词通常发生在其他应用前台时，面板必须在本应用非活跃时也保持可见。
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.contentViewController = NSHostingController(rootView: SelectionCardView(viewModel: viewModel))

        viewModel.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async { [weak self] in
                    self?.refreshLayout(forcePosition: false)
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .shadowSelectionClosePanel)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.hide() }
            .store(in: &cancellables)
    }

    // MARK: Show / Hide

    func show(capture: CaptureResult?, targetApp: NSRunningApplication? = nil) {
        justShown = true
        viewModel.show(capture: capture, targetApp: targetApp)
        presentPanel(manual: viewModel.isManual)
    }

    func showRevision(capture: CaptureResult, targetApp: NSRunningApplication? = nil) {
        justShown = true
        viewModel.showRevision(capture: capture, targetApp: targetApp)
        presentPanel(manual: false)
    }

    func showManual(initialText: String = "", targetApp: NSRunningApplication? = nil) {
        justShown = true
        viewModel.showManual(initialText: initialText, targetApp: targetApp)
        presentPanel(manual: true)
    }

    func showManual() {
        showManual(initialText: "", targetApp: nil)
    }

    private func presentPanel(manual: Bool) {
        refreshLayout(forcePosition: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        if manual { panel.makeKey() }
        installOutsideClickMonitor()
    }

    func hide() {
        removeOutsideClickMonitor()
        if panel.isVisible {
            panel.orderOut(nil)
        }
        panel.alphaValue = 1
    }

    // MARK: Layout

    private var desiredWidth: CGFloat {
        (viewModel.isRevisionMode || !viewModel.revisionIssues.isEmpty) ? 440 : 340
    }

    private func refreshLayout(forcePosition: Bool) {
        guard panel.isVisible || justShown else { return }
        let width = desiredWidth
        let measured = viewModel.measuredContentHeight
        let height: CGFloat
        if measured > 0 {
            height = min(560, max(120, measured))
        } else {
            height = viewModel.isManual ? 200 : 240
        }
        // 首次测量完成后再定位一次，避免初始占位高度导致浮窗遮住选区。
        let reposition = forcePosition || (justShown && measured > 0)
        if justShown && measured > 0 { justShown = false }

        var origin: NSPoint
        if reposition || lastOrigin == nil {
            origin = positionNearMouse(size: NSSize(width: width, height: height))
        } else {
            let current = panel.frame
            // 保持浮窗顶部位置不变，高度增长时向下展开。
            let top = current.maxY
            origin = NSPoint(x: current.minX, y: top - height)
        }
        // 尺寸变化后仍把窗口限制在当前屏幕可见区域内。
        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        origin.x = min(max(origin.x, visible.minX + 8), max(visible.minX + 8, visible.maxX - width - 8))
        origin.y = min(max(origin.y, visible.minY + 8), max(visible.minY + 8, visible.maxY - height - 8))
        lastOrigin = origin
        if abs(origin.x - panel.frame.minX) < 0.5, abs(origin.y - panel.frame.minY) < 0.5,
           abs(width - lastSize.width) < 0.5, abs(height - lastSize.height) < 0.5 {
            return
        }
        lastSize = NSSize(width: width, height: height)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
    }

    private func positionNearMouse(size: NSSize) -> NSPoint {
        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 12
        var x = cursor.x + 14
        if x + size.width > visible.maxX - margin {
            x = cursor.x - size.width - 14
        }
        x = min(max(x, visible.minX + margin), visible.maxX - size.width - margin)
        var y = cursor.y - size.height - 14
        if y < visible.minY + margin {
            y = cursor.y + 16
        }
        y = min(max(y, visible.minY + margin), visible.maxY - size.height - margin)
        return NSPoint(x: x, y: y)
    }

    // MARK: Outside click

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel.isVisible else { return }
                guard !self.viewModel.isPinned else { return }
                let point = NSEvent.mouseLocation
                if !self.panel.frame.contains(point) {
                    self.hide()
                }
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }
}

private final class SelectionFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
