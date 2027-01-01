import AppKit
import ScreenCaptureKit
import CoreGraphics
import ShadowCore

/// 截图翻译：截取所有显示器 → 全屏框选 → 裁剪 → Vision OCR → 交给浮窗翻译/查词。
@MainActor
final class ScreenshotController: NSObject {
    private var windows: [OverlayWindow] = []
    private var captures: [CGDirectDisplayID: CGImage] = [:]
    private var completion: ((Result<String, Error>) -> Void)?
    private var isActive = false

    func begin(completion: @escaping (Result<String, Error>) -> Void) {
        guard !isActive else { return }
        isActive = true
        self.completion = completion

        if !ScreenCapturePermission.isGranted {
            let _ = ScreenCapturePermission.request()
            let alert = NSAlert()
            alert.messageText = "需要屏幕录制权限"
            alert.informativeText = "截图翻译需要读取屏幕内容进行本地文字识别。请前往系统设置 → 隐私与安全性 → 屏幕录制，授权 ShadowingTalk 后重试。截图仅在本机内存中处理，不会上传或保存。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            if alert.runModal() == .alertFirstButtonReturn {
                ScreenCapturePermission.openSystemSettings()
            }
            finish(.failure(ScreenshotOCRError.permissionDenied))
            return
        }

        Task { [weak self] in
            do {
                let images = try await Self.captureAllDisplays()
                self?.presentOverlays(images: images)
            } catch {
                self?.finish(.failure(error))
            }
        }
    }

    private static func captureAllDisplays() async throws -> [CGDirectDisplayID: CGImage] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var images: [CGDirectDisplayID: CGImage] = [:]
        for display in content.displays {
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = display.width
            config.height = display.height
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            images[display.displayID] = image
        }
        return images
    }

    private func presentOverlays(images: [CGDirectDisplayID: CGImage]) {
        captures = images
        for screen in NSScreen.screens {
            let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            let window = OverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.setFrame(screen.frame, display: true)
            window.level = .screenSaver
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.ignoresMouseEvents = false
            window.isReleasedWhenClosed = false

            let view = SelectionOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onSelection = { [weak self] rect in
                self?.finishSelection(screen: screen, viewRect: rect, displayID: displayID)
            }
            view.onCancel = { [weak self] in
                self?.cancel()
            }
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(view)
            windows.append(window)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finishSelection(screen: NSScreen, viewRect: CGRect, displayID: CGDirectDisplayID) {
        guard let image = captures[displayID] else {
            finish(.failure(ScreenshotOCRError.recognitionFailed("未获取到屏幕图像")))
            return
        }
        closeOverlays()
        let scaleX = CGFloat(image.width) / max(screen.frame.width, 1)
        let scaleY = CGFloat(image.height) / max(screen.frame.height, 1)
        // SelectionOverlayView 为 flipped 视图：viewRect 原点在左上，与 CGImage 裁剪坐标一致。
        let pixelRect = CGRect(
            x: (viewRect.minX * scaleX).rounded(.down),
            y: (viewRect.minY * scaleY).rounded(.down),
            width: max(1, (viewRect.width * scaleX).rounded()),
            height: max(1, (viewRect.height * scaleY).rounded())
        ).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !pixelRect.isEmpty, let cropped = image.cropping(to: pixelRect) else {
            finish(.failure(ScreenshotOCRError.noText))
            return
        }
        Task { [weak self] in
            do {
                let result = try await ScreenshotOCRRecognizer.recognize(image: cropped)
                let text = Self.joinLines(result.lines.map(\.text))
                self?.finish(text.isEmpty ? .failure(ScreenshotOCRError.noText) : .success(text))
            } catch {
                self?.finish(.failure(error))
            }
        }
    }

    private static func joinLines(_ lines: [String]) -> String {
        var output = ""
        for line in lines {
            let trimmed = line.trimmed
            guard !trimmed.isEmpty else { continue }
            if output.isEmpty {
                output = trimmed
            } else if let last = output.last, let first = trimmed.first,
                      isCJK(last) || isCJK(first) {
                output += trimmed
            } else {
                output += " " + trimmed
            }
        }
        return output.trimmed
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
            || (0x3400...0x4DBF).contains(scalar.value)
            || (0x3040...0x30FF).contains(scalar.value)
            || (0xAC00...0xD7AF).contains(scalar.value)
    }

    private func cancel() {
        closeOverlays()
        finish(.failure(CancellationError()))
    }

    private func closeOverlays() {
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        captures.removeAll()
    }

    private func finish(_ result: Result<String, Error>) {
        guard isActive else { return }
        isActive = false
        let callback = completion
        completion = nil
        callback?(result)
    }
}

// MARK: - Overlay window & view

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class SelectionOverlayView: NSView {
    var onSelection: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        if let rect = selectionRect {
            let path = NSBezierPath(rect: bounds)
            path.appendRect(rect)
            path.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.36).setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            let border = NSBezierPath(rect: rect)
            border.lineWidth = 1.5
            border.stroke()
            let size = rect.size
            if size.width > 4, size.height > 4 {
                let label = "\(Int(size.width)) × \(Int(size.height))"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor.white
                ]
                let textSize = (label as NSString).size(withAttributes: attrs)
                let origin = NSPoint(x: rect.minX + 8, y: max(rect.minY - textSize.height - 6, 8))
                let background = NSBezierPath(roundedRect: NSRect(origin: origin, size: CGSize(width: textSize.width + 10, height: textSize.height + 4)),
                                              xRadius: 4, yRadius: 4)
                NSColor.black.withAlphaComponent(0.65).setFill()
                background.fill()
                (label as NSString).draw(at: NSPoint(x: origin.x + 5, y: origin.y + 2), withAttributes: attrs)
            }
        } else {
            NSColor.black.withAlphaComponent(0.36).setFill()
            bounds.fill()
            let hint = "拖动框选需要识别与翻译的区域 · Esc 取消"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = (hint as NSString).size(withAttributes: attrs)
            let origin = NSPoint(x: (bounds.width - size.width) / 2, y: 56)
            let pill = NSBezierPath(roundedRect: NSRect(x: origin.x - 14, y: origin.y - 8, width: size.width + 28, height: size.height + 16),
                                    xRadius: 10, yRadius: 10)
            NSColor.black.withAlphaComponent(0.66).setFill()
            pill.fill()
            (hint as NSString).draw(at: origin, withAttributes: attrs)
        }
    }

    private var selectionRect: CGRect? {
        guard let startPoint, let currentPoint else { return nil }
        let rect = CGRect(
            x: min(startPoint.x, currentPoint.x),
            y: min(startPoint.y, currentPoint.y),
            width: abs(currentPoint.x - startPoint.x),
            height: abs(currentPoint.y - startPoint.y)
        )
        return rect.intersection(bounds)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        startPoint = point
        currentPoint = point
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        guard let rect = selectionRect, rect.width >= 8, rect.height >= 8 else {
            startPoint = nil
            currentPoint = nil
            needsDisplay = true
            return
        }
        let callback = onSelection
        onSelection = nil
        callback?(rect)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }
}
