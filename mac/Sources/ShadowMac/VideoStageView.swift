import Foundation
import SwiftUI
import AppKit
import AVFoundation
import CoreImage
import Combine
import CoreMedia
import ShadowCore

// MARK: - 原视频静音跟随器：以 SegmentPlayer 的绝对音频时钟为主时钟（精剪 WAV / 单句循环 / 倍速均精确对齐）

@MainActor
final class VideoSyncController: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading(String)
        case ready
        case failed(String)
    }

    let avPlayer = AVPlayer()
    let playerLayer: AVPlayerLayer
    @Published private(set) var state: LoadState = .idle
    @Published private(set) var aspectRatio: CGFloat = 16.0 / 9.0
    @Published private(set) var mosaicImage: CGImage? = nil

    private weak var session: PracticeSession?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var timer: Timer?
    private var started = false
    private var loadTask: Task<Void, Never>?
    private var wasAudioPlaying = false
    private var lastSeekWall = Date.distantPast
    private var videoSeeking = false
    private var seekToken = 0
    private var mosaicEnabled = false
    private var mosaicFraction: Double = 0.15
    private var lastMosaicWall = Date.distantPast
    private var mosaicRenderInFlight = false
    private let mosaicQueue = DispatchQueue(label: "shadow.video.mosaic", qos: .userInteractive)
    private let ciContext = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: false])

    init(session: PracticeSession) {
        self.session = session
        let l = AVPlayerLayer(player: avPlayer)
        l.videoGravity = .resizeAspect
        self.playerLayer = l
        avPlayer.isMuted = true
        avPlayer.automaticallyWaitsToMinimizeStalling = false
    }

    func start() {
        guard !started else { return }
        started = true
        installTimer()
        loadTask = Task { [weak self] in await self?.prepare() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        loadTask?.cancel()
        loadTask = nil
        seekToken += 1
        videoSeeking = false
        avPlayer.pause()
        detachVideoOutput(from: avPlayer.currentItem)
        avPlayer.replaceCurrentItem(with: nil)
        started = false
        mosaicImage = nil
        session?.disableOriginalVideoGate()
    }

    func retry() {
        loadTask?.cancel()
        seekToken += 1
        videoSeeking = false
        avPlayer.pause()
        detachVideoOutput(from: avPlayer.currentItem)
        avPlayer.replaceCurrentItem(with: nil)
        mosaicImage = nil
        loadTask = Task { [weak self] in await self?.prepare() }
    }

    /// 仅在开启马赛克遮罩时才挂载 AVPlayerItemVideoOutput，关闭时完全零拷贝硬件解码，彻底消除 1080p 本地电影卡顿。
    func updateMosaicConfig(enabled: Bool, fraction: Double) {
        let changedEnabled = (mosaicEnabled != enabled)
        let changedFrac = abs(mosaicFraction - fraction) > 0.002
        mosaicEnabled = enabled
        mosaicFraction = fraction
        if !enabled {
            detachVideoOutput(from: avPlayer.currentItem)
            mosaicImage = nil
            return
        }
        if changedEnabled, let item = avPlayer.currentItem {
            attachVideoOutput(to: item)
        }
        if changedEnabled || changedFrac {
            scheduleMosaicRender(force: true)
        }
    }

    private func attachVideoOutput(to item: AVPlayerItem) {
        guard videoOutput == nil else { return }
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        let vo = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
        item.add(vo)
        videoOutput = vo
    }

    private func detachVideoOutput(from item: AVPlayerItem?) {
        if let vo = videoOutput, let item {
            item.remove(vo)
        }
        videoOutput = nil
    }

    private func prepare() async {
        guard let session else { return }
        // TTS/纯音频导入材料没有 YouTube/B站原视频：直接关闭画面闸门，走纯音频播放，不去请求不存在的在线视频
        if session.course.audioSource == "tts" || session.course.noOriginalVideo {
            state = .failed("纯音频课程（无原视频画面），可直接听朗读音频跟读")
            session.videoGateLoadingStarted(expected: false)
            return
        }
        let base = APIClient.shared.normalizeBase(session.app.baseURL)
        guard LocalEngine.isLocalhostURL(base) else {
            state = .failed("原视频画面仅在本机独立引擎模式下提供（当前为远程音频服务，下方字幕与全部跟读操作照常可用）")
            session.videoGateLoadingStarted(expected: false)
            return
        }
        session.videoGateLoadingStarted(expected: true)
        state = .loading("正在准备原视频（首次从视频源下载并缓存到本机，完成后永久离线可看）…")
        do {
            let rel = try await APIClient.shared.prepareLocalVideo(base, session.course.id)
            guard !Task.isCancelled else { return }
            let resolvedURL: URL?
            if rel.hasPrefix("file://") || rel.hasPrefix("http://") || rel.hasPrefix("https://") {
                resolvedURL = URL(string: rel)
            } else if rel.hasPrefix("/") && FileManager.default.fileExists(atPath: rel) {
                resolvedURL = URL(fileURLWithPath: rel)
            } else {
                resolvedURL = URL(string: base + rel)
            }
            guard let u = resolvedURL else { throw APIError.badURL }
            let asset = AVURLAsset(url: u)
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            if mosaicEnabled {
                attachVideoOutput(to: item)
            }

            if let tracks = try? await asset.loadTracks(withMediaType: .video),
               let track = tracks.first,
               let sz = try? await track.load(.naturalSize) {
                let w = abs(sz.width), h = abs(sz.height)
                if w > 0, h > 0 { aspectRatio = w / h }
            }
            guard !Task.isCancelled else { return }
            avPlayer.isMuted = true
            avPlayer.replaceCurrentItem(with: item)

            // 不能只 replaceCurrentItem 就标 .ready：必须等 AVPlayerItem 真正 readyToPlay 并完成首帧定位
            let statusDeadline = Date().addingTimeInterval(20)
            while !Task.isCancelled, item.status != .readyToPlay {
                if item.status == .failed {
                    if let e = item.error { throw e }
                    throw APIError.http(500, "视频解码器初始化失败")
                }
                if Date() > statusDeadline {
                    throw APIError.http(504, "原视频流加载超时，请点重试加载视频")
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            guard !Task.isCancelled, item.status == .readyToPlay else { return }
            // 直接定位到本节/本句真实起点（不再先 seek 到 0.0s 黑屏再二次重定位）
            let targetSec = max(0, session.initialVideoStartSec)
            await avPlayer.seek(to: CMTime(seconds: targetSec, preferredTimescale: 60_000),
                                toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            mosaicImage = nil
            // 等首帧实际可渲染到 AVPlayerLayer（最多 2 秒保护性兜底）
            let frameDeadline = Date().addingTimeInterval(2.0)
            while !Task.isCancelled, !playerLayer.isReadyForDisplay, Date() < frameDeadline {
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
            guard !Task.isCancelled else { return }
            state = .ready
            if mosaicEnabled { scheduleMosaicRender(force: true) }
            session.videoGateBecameReady()
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed("原视频暂不可用：\(error.localizedDescription)（下方字幕与音频跟读不受影响）")
            session.videoGateFailed(error.localizedDescription)
        }
    }

    private func installTimer() {
        timer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func seekVideo(toSec sec: Double, exact: Bool) {
        // 严禁在上一个 H.264 关键帧解码 seek 未完成时反复打断重 seek（否则 1080p 大电影陷入无限解码卡死）
        if videoSeeking && Date().timeIntervalSince(lastSeekWall) < 1.5 { return }
        videoSeeking = true
        lastSeekWall = Date()
        seekToken += 1
        let myTok = seekToken
        let t = CMTime(seconds: max(0, sec), preferredTimescale: 60_000)
        let tol = exact ? CMTime.zero : CMTime(seconds: 0.06, preferredTimescale: 600)
        avPlayer.seek(to: t, toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.seekToken == myTok else { return }
                self.videoSeeking = false
                if self.mosaicEnabled { self.scheduleMosaicRender(force: true) }
            }
        }
    }

    private func tick() {
        guard state == .ready, let session else { return }
        var targetSec = max(0, session.initialVideoStartSec)
        let vNow = CMTimeGetSeconds(avPlayer.currentTime())
        guard vNow.isFinite else { return }
        if let d = avPlayer.currentItem?.duration {
            let ds = CMTimeGetSeconds(d)
            if ds.isFinite, ds > 1 { targetSec = min(targetSec, max(0, ds - 0.05)) }
        }
        let audioActive = session.player.isPlaying && !session.player.isSeeking
        let now = Date()

        if audioActive {
            let drift = abs(vNow - targetSec)
            let justStarted = !wasAudioPlaying
            if !videoSeeking {
                if justStarted && drift > 0.08 && now.timeIntervalSince(lastSeekWall) > 0.25 {
                    seekVideo(toSec: targetSec, exact: true)
                } else if !justStarted && drift > 0.45 && now.timeIntervalSince(lastSeekWall) > 0.85 {
                    seekVideo(toSec: targetSec, exact: false)
                }
            }
            if avPlayer.rate == 0 {
                if !session.player.isPreparing {
                    avPlayer.defaultRate = session.speed
                    avPlayer.playImmediately(atRate: session.speed)
                }
            } else if abs(avPlayer.rate - session.speed) > 0.01 {
                avPlayer.defaultRate = session.speed
                avPlayer.playImmediately(atRate: session.speed)
            }
            wasAudioPlaying = true
            if mosaicEnabled { scheduleMosaicRender(force: false) }
        } else {
            if avPlayer.rate != 0 || avPlayer.timeControlStatus == .playing {
                avPlayer.pause()
            }
            // 暂停或两句间隙：让画面定格在当前音频句对应时间轴位置
            if !videoSeeking && abs(vNow - targetSec) > 0.18 && now.timeIntervalSince(lastSeekWall) > 0.50 {
                seekVideo(toSec: targetSec, exact: true)
            }
            wasAudioPlaying = false
        }
    }

    /// 异步后台低分辨率（1/4 缩放，仅需 1/16 像素算力）渲染底部马赛克条，上限 10fps，绝不阻塞主线程与视频解码。
    private func scheduleMosaicRender(force: Bool) {
        guard state == .ready, mosaicEnabled, !mosaicRenderInFlight else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastMosaicWall) < 0.10 { return }
        guard let vo = videoOutput else { return }
        let t = avPlayer.currentTime()
        let hasNew = vo.hasNewPixelBuffer(forItemTime: t)
        guard force || hasNew else { return }
        guard let pb = vo.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return }

        lastMosaicWall = now
        mosaicRenderInFlight = true
        let frac = CGFloat(min(0.6, max(0.03, mosaicFraction)))
        let ctx = ciContext
        mosaicQueue.async { [weak self] in
            let full = CIImage(cvPixelBuffer: pb)
            let ext = full.extent
            guard ext.width > 8, ext.height > 8 else {
                Task { @MainActor [weak self] in self?.mosaicRenderInFlight = false }
                return
            }
            let stripH = max(8, (ext.height * frac).rounded(.toNearestOrAwayFromZero))
            let stripRect = CGRect(x: ext.minX, y: ext.minY, width: ext.width, height: stripH)
            let cropped = full.cropped(to: stripRect)
            // 先缩到最多 420px 宽再像素化（1080p 像素量直降 20 倍，肉眼马赛克效果完全一致但零卡顿）
            let downScale = min(1.0, 420.0 / max(1.0, ext.width))
            let small = cropped.transformed(by: CGAffineTransform(scaleX: downScale, y: downScale))
            let smallRect = small.extent
            let blockSize = max(5.0, Float(smallRect.width / 46.0))
            let cgImg: CGImage? = {
                guard let f = CIFilter(name: "CIPixellate") else { return nil }
                f.setValue(small.clamped(to: smallRect), forKey: kCIInputImageKey)
                f.setValue(NSNumber(value: blockSize), forKey: "inputScale")
                f.setValue(CIVector(x: smallRect.midX, y: smallRect.midY), forKey: "inputCenter")
                guard let out = f.outputImage?.cropped(to: smallRect) else { return nil }
                return ctx.createCGImage(out, from: smallRect)
            }()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.mosaicRenderInFlight = false
                if let cgImg, self.mosaicEnabled {
                    self.mosaicImage = cgImg
                }
            }
        }
    }

}

// MARK: - AVPlayerLayer 原生视图（支持主窗口与全屏窗口共享同一 AVPlayer 零闪烁同步渲染）

private struct VideoLayerSurface: NSViewRepresentable {
    let controller: VideoSyncController
    var isPrimary: Bool = true

    func makeNSView(context: Context) -> LayerHostView {
        let v = LayerHostView()
        if isPrimary {
            v.attach(playerLayer: controller.playerLayer, ownsLayer: false)
        } else {
            let mirror = AVPlayerLayer(player: controller.avPlayer)
            mirror.videoGravity = .resizeAspect
            v.attach(playerLayer: mirror, ownsLayer: true)
        }
        return v
    }

    func updateNSView(_ nsView: LayerHostView, context: Context) {
        if isPrimary {
            if nsView.layer?.sublayers?.contains(controller.playerLayer) != true {
                nsView.attach(playerLayer: controller.playerLayer, ownsLayer: false)
            }
        } else if nsView.currentPlayerLayer?.player !== controller.avPlayer {
            let mirror = AVPlayerLayer(player: controller.avPlayer)
            mirror.videoGravity = .resizeAspect
            nsView.attach(playerLayer: mirror, ownsLayer: true)
        }
        nsView.needsLayout = true
    }

    static func dismantleNSView(_ nsView: LayerHostView, coordinator: ()) {
        nsView.detachLayer()
    }

    final class LayerHostView: NSView {
        private var ownedLayer: AVPlayerLayer?
        private weak var pl: AVPlayerLayer?

        var currentPlayerLayer: AVPlayerLayer? { pl }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.black.cgColor
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func attach(playerLayer: AVPlayerLayer, ownsLayer: Bool) {
            detachLayer()
            layer?.addSublayer(playerLayer)
            pl = playerLayer
            ownedLayer = ownsLayer ? playerLayer : nil
            layoutSubtreeIfNeeded()
            needsLayout = true
        }

        func detachLayer() {
            ownedLayer?.player = nil
            pl?.removeFromSuperlayer()
            pl = nil
            ownedLayer = nil
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pl?.frame = bounds
            CATransaction.commit()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            layout()
        }
    }
}

// MARK: - 无边框全屏视频窗口控制器（支持全屏实时马赛克开关与高度调节 + 视频内字幕与查词）

private final class FullscreenVideoWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class FullscreenVideoWindowController: ObservableObject {
    @Published private(set) var isPresented = false

    private var window: FullscreenVideoWindow?
    private var keyMonitor: Any?
    private var savedPresentationOptions: NSApplication.PresentationOptions?

    func toggle(
        session: PracticeSession,
        controller: VideoSyncController,
        app: AppState,
        mosaicOn: Binding<Bool>,
        mosaicHeight: Binding<Double>,
        liaisonMarksOn: Binding<Bool>,
        segmentDrillGlossOn: Binding<Bool>,
        onScoreBadgeTap: @escaping () -> Void
    ) {
        if isPresented {
            close()
        } else {
            open(
                session: session,
                controller: controller,
                app: app,
                mosaicOn: mosaicOn,
                mosaicHeight: mosaicHeight,
                liaisonMarksOn: liaisonMarksOn,
                segmentDrillGlossOn: segmentDrillGlossOn,
                onScoreBadgeTap: onScoreBadgeTap
            )
        }
    }

    func open(
        session: PracticeSession,
        controller: VideoSyncController,
        app: AppState,
        mosaicOn: Binding<Bool>,
        mosaicHeight: Binding<Double>,
        liaisonMarksOn: Binding<Bool>,
        segmentDrillGlossOn: Binding<Bool>,
        onScoreBadgeTap: @escaping () -> Void
    ) {
        close()
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let win = FullscreenVideoWindow(
            contentRect: frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.backgroundColor = .black
        win.isOpaque = true
        win.hasShadow = false
        win.isReleasedWhenClosed = false
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.setFrame(frame, display: true)

        let root = FullscreenVideoRootView(
            session: session,
            controller: controller,
            mosaicOn: mosaicOn,
            mosaicHeight: mosaicHeight,
            liaisonMarksOn: liaisonMarksOn,
            segmentDrillGlossOn: segmentDrillGlossOn,
            onClose: { [weak self] in self?.close() },
            onScoreBadgeTap: { [weak self] in
                self?.close()
                onScoreBadgeTap()
            }
        )
        .environmentObject(app)

        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        win.contentView = host

        savedPresentationOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = win
        isPresented = true

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak session] event in
            guard let self, self.isPresented, let session else { return event }
            if event.window !== self.window { return event }
            if session.selectedWord != nil { return event }
            if let fr = self.window?.firstResponder, fr is NSTextView { return event }

            switch event.keyCode {
            case 53: // Esc 退出全屏
                self.close()
                return nil
            case 49: // Space 播放/暂停
                session.playFromVideoCenter()
                return nil
            case 123: // ← 上一句
                session.prevSentence()
                return nil
            case 124: // → 下一句
                session.nextSentence()
                return nil
            default:
                let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
                let mods = event.modifierFlags.intersection([.command, .control, .option])
                if mods.isEmpty {
                    if ch == "f" {
                        self.close()
                        return nil
                    } else if ch == "c" {
                        session.toggleCc()
                        return nil
                    } else if ch == "m" {
                        mosaicOn.wrappedValue.toggle()
                        return nil
                    } else if ch == "s" {
                        session.startShadowRecording(playOriginalFirst: true)
                        return nil
                    } else if ch == "r" {
                        session.replay()
                        return nil
                    }
                }
                return event
            }
        }
    }

    func close() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let prev = savedPresentationOptions {
            NSApp.presentationOptions = prev
            savedPresentationOptions = nil
        }
        if let win = window {
            win.orderOut(nil)
            win.contentView = nil
            window = nil
        }
        if isPresented {
            isPresented = false
        }
    }

    deinit {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

private struct FullscreenVideoRootView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession
    @ObservedObject var controller: VideoSyncController
    @Binding var mosaicOn: Bool
    @Binding var mosaicHeight: Double
    @Binding var liaisonMarksOn: Bool
    @Binding var segmentDrillGlossOn: Bool
    let onClose: () -> Void
    let onScoreBadgeTap: () -> Void

    var body: some View {
        VideoStageView(
            session: session,
            controller: controller,
            mosaicOn: $mosaicOn,
            mosaicHeight: $mosaicHeight,
            liaisonMarksOn: $liaisonMarksOn,
            segmentDrillGlossOn: $segmentDrillGlossOn,
            isFullscreen: true,
            onToggleFullscreen: onClose,
            onScoreBadgeTap: onScoreBadgeTap
        )
        .environmentObject(app)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .sheet(item: $session.selectedWord) { ctx in
            WordCardSheet(ctx: ctx, session: session)
                .environmentObject(app)
        }
    }
}

// MARK: - 视频舞台（原视频 + 底部马赛克遮罩 + 视频内部字幕与全部功能区 + 底部马赛克开关/全屏条）

struct VideoStageView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession
    @ObservedObject var controller: VideoSyncController
    @ObservedObject private var player: SegmentPlayer
    @Binding var mosaicOn: Bool
    @Binding var mosaicHeight: Double // 0.05...0.45
    @Binding var liaisonMarksOn: Bool
    @Binding var segmentDrillGlossOn: Bool
    var isFullscreen: Bool = false
    var onToggleFullscreen: (() -> Void)? = nil
    var onScoreBadgeTap: (() -> Void)? = nil

    @State private var subtitleContentHeight: CGFloat = 54
    @State private var subtitlePanelWidthFactor: CGFloat = CGFloat(AppSettings.double("shadow.subtitlePanelWidthFactor", default: 1.0))
    @State private var subtitlePanelHeightFactor: CGFloat = CGFloat(AppSettings.double("shadow.subtitlePanelHeightFactor", default: 0.0))
    @State private var panelMeasuredSize: CGSize = .zero
    @State private var dragStartPanelHeight: CGFloat? = nil
    @State private var dragStartPanelWidth: CGFloat? = nil
    @State private var showSubtitleLegend = false
    @State private var subtitleTextSelectionMode = false
    @State private var showHeightPreset = false
    @State private var spinDeg: Double = 0

    private static let fullscreenSpeedPresets: [Double] = [0.6, 0.75, 0.85, 1.0, 1.15, 1.3, 1.5]

    init(
        session: PracticeSession,
        controller: VideoSyncController,
        mosaicOn: Binding<Bool>,
        mosaicHeight: Binding<Double>,
        liaisonMarksOn: Binding<Bool>,
        segmentDrillGlossOn: Binding<Bool>,
        isFullscreen: Bool = false,
        onToggleFullscreen: (() -> Void)? = nil,
        onScoreBadgeTap: (() -> Void)? = nil
    ) {
        _session = ObservedObject(wrappedValue: session)
        _controller = ObservedObject(wrappedValue: controller)
        _player = ObservedObject(wrappedValue: session.player)
        _mosaicOn = mosaicOn
        _mosaicHeight = mosaicHeight
        _liaisonMarksOn = liaisonMarksOn
        _segmentDrillGlossOn = segmentDrillGlossOn
        self.isFullscreen = isFullscreen
        self.onToggleFullscreen = onToggleFullscreen
        self.onScoreBadgeTap = onScoreBadgeTap
    }

    var body: some View {
        let cornerR: CGFloat = isFullscreen ? 0 : 24
        return GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Theme.stageBg, Theme.stageBg2], startPoint: .topLeading, endPoint: .bottomTrailing)

                switch controller.state {
                case .ready:
                    VideoLayerSurface(controller: controller, isPrimary: !isFullscreen)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { onToggleFullscreen?() }

                    if mosaicOn { mosaicOverlay(in: geo.size) }

                    // 暂停时中央轻量播放提示（向上微移，避开底部视频内字幕卡）
                    if !player.isPlaying && !session.P.recording {
                        Button { session.playFromVideoCenter() } label: {
                            ZStack {
                                Circle().fill(Color.black.opacity(0.45)).frame(width: isFullscreen ? 76 : 62, height: isFullscreen ? 76 : 62)
                                Image(systemName: "play.fill").font(.system(size: isFullscreen ? 28 : 23, weight: .bold)).foregroundStyle(.white).offset(x: 2)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, isFullscreen ? 150 : 120)
                        .help("空格键：播放 / 继续（双击画面可切换全屏）")
                    }
                case .loading(let msg):
                    VStack(spacing: 14) {
                        placeholderState(icon: "arrow.down.circle", title: "正在准备原视频画面",
                                         detail: msg + (session.waitingForOriginalVideo ? "\n声音已为你挂起，画面出来后自动同步开始播放，不会先响声音。" : "\n画面就绪后再同步播放。"), spin: true)
                        HStack(spacing: 12) {
                            Button("重新加载画面") { controller.retry() }.toyOutline(.white, fontSize: 11.5)
                            if session.shouldHoldOriginalVideo || session.waitingForOriginalVideo {
                                Button("不等画面，先听声音") { session.playIgnoringOriginalVideoGate() }
                                    .toyOutline(Theme.brandGreen, fontSize: 11.5)
                            }
                        }
                    }
                    .padding(.bottom, 120)
                case .failed(let msg):
                    let missingLocal = session.course.isLocalVideo && (msg.contains("LOCAL_VIDEO_MISSING") || (!session.course.localVideoPath.isEmpty && !FileManager.default.fileExists(atPath: session.course.localVideoPath)))
                    let detailMsg = missingLocal
                        ? "未找到原视频文件（原路径：\(session.course.localVideoPath)）。\n你可以重新定位移动后的视频文件，或直接继续纯音频跟读。"
                        : msg + "\n已自动切换为纯音频跟读，可直接播放。"
                    VStack(spacing: 12) {
                        placeholderState(icon: "video.slash",
                                         title: missingLocal ? "本地原视频文件未找到" : "原视频画面暂不可用",
                                         detail: detailMsg, spin: false)
                        HStack(spacing: 10) {
                            if missingLocal {
                                Button("重新定位视频文件…") {
                                    let panel = NSOpenPanel()
                                    panel.allowsMultipleSelection = false
                                    panel.canChooseDirectories = false
                                    panel.allowedFileTypes = ["mp4", "mov", "m4v"]
                                    panel.message = "重新选择本地视频文件「\(session.course.title)」"
                                    if panel.runModal() == .OK, let url = panel.url {
                                        Task {
                                            let ok = await session.app.relinkLocalVideo(course: session.course, newURL: url)
                                            if ok { controller.retry() }
                                        }
                                    }
                                }.toyPrimary(Theme.brandGreen, fontSize: 12)
                            }
                            Button("重试加载视频") { controller.retry() }.toyOutline(.white, fontSize: 12)
                        }
                    }
                    .padding(.bottom, 130)
                case .idle:
                    placeholderState(icon: "play.tv", title: "原视频播放器就绪中", detail: "画面出来后自动同步开始播放", spin: true)
                        .padding(.bottom, 120)
                }

                // 顶部浮层：左状态胶囊 + 中录音提示 + 右全屏切换键
                VStack {
                    HStack(alignment: .center, spacing: 8) {
                        Text(topBadgeTitle)
                            .font(.system(size: isFullscreen ? 12.5 : 11, weight: .heavy))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Color.black.opacity(0.55)))

                        if session.recorder.isRecording {
                            HStack(spacing: 6) {
                                Circle().fill(Color.red).frame(width: 8, height: 8)
                                Text("录音中 \(String(format: "%.1f", Double(session.recorder.elapsedMs) / 1000.0))s")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Color.red.opacity(0.85)))
                        }

                        Spacer(minLength: 6)

                        if let onToggleFullscreen {
                            Button(action: onToggleFullscreen) {
                                Label(isFullscreen ? "退出全屏 (Esc)" : "全屏",
                                      systemImage: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: isFullscreen ? 12 : 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Capsule().fill(Color.black.opacity(0.62)))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                            .help(isFullscreen ? "退出全屏（快捷键 Esc 或 F，双击画面也可退出）" : "全屏播放视频（支持马赛克开关、字幕与查词，快捷键双击画面）")
                        }
                    }
                    .padding(.horizontal, isFullscreen ? 20 : 12)
                    .padding(.top, isFullscreen ? 16 : 10)
                    Spacer(minLength: 0)
                }

                // 底部浮层（视频内部）：上方是完整字幕功能区，紧贴下方是马赛克开关与全屏控制条
                VStack(spacing: 6) {
                    Spacer(minLength: 0)

                    let hPad: CGFloat = isFullscreen ? 24 : 10
                    let baseMaxW: CGFloat = min(isFullscreen ? 1080 : CGFloat.greatestFiniteMagnitude,
                                                max(360, geo.size.width - hPad * 2))
                    let minW: CGFloat = min(420, baseMaxW)
                    let widthF = min(1.0, max(0.45, Double(subtitlePanelWidthFactor)))
                    let panelW = max(minW, min(baseMaxW, baseMaxW * CGFloat(widthF)))
                    let maxPanelH = max(200, geo.size.height - (isFullscreen ? 92 : 78))
                    let rawManualH: CGFloat? = subtitlePanelHeightFactor > 0.001
                        ? min(maxPanelH, max(180, CGFloat(subtitlePanelHeightFactor) * geo.size.height))
                        : nil
                    let poseReveal = session.displaySentence != nil && session.revealedStartMs == session.displaySentence?.startMs
                    let panelExpanded = session.subMode != .hidden || poseReveal || session.shadowPoseActive
                    let manualH: CGFloat? = panelExpanded ? rawManualH : nil

                    VStack(spacing: 0) {
                        inVideoSubtitlePanel(containerWidth: geo.size.width, manualHeight: manualH)
                        bottomMosaicAndStageBar
                    }
                    .frame(width: panelW, height: manualH)
                    .background(.ultraThinMaterial)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: SubtitlePanelSizeKey.self, value: g.size)
                    })
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
                    .overlay(alignment: .top) {
                        subtitleTopResizeHandle(geo: geo, maxHeight: maxPanelH)
                    }
                    .overlay(alignment: .leading) {
                        subtitleSideResizeHandle(leading: true, baseMaxW: baseMaxW)
                    }
                    .overlay(alignment: .trailing) {
                        subtitleSideResizeHandle(leading: false, baseMaxW: baseMaxW)
                    }
                }
                .padding(.horizontal, isFullscreen ? 24 : 10)
                .padding(.bottom, isFullscreen ? 16 : 9)
            }
            .onPreferenceChange(SubtitlePanelSizeKey.self) { size in
                if abs(panelMeasuredSize.width - size.width) > 0.5 || abs(panelMeasuredSize.height - size.height) > 0.5 {
                    panelMeasuredSize = size
                }
            }
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: cornerR, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                .strokeBorder(isFullscreen ? Color.clear : Color(hex: 0x1E293B), lineWidth: 1)
        )
        .shadow(color: isFullscreen ? .clear : Color.black.opacity(0.12), radius: 16, y: 6)
        .onAppear {
            controller.updateMosaicConfig(enabled: mosaicOn, fraction: mosaicHeight)
            if !isFullscreen {
                controller.start()
            }
        }
        .onDisappear {
            if !isFullscreen {
                controller.stop()
            }
            persistSubtitlePanelSize(post: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .subtitlePanelSizeChanged)) { _ in
            reloadSubtitlePanelSizeFromSettings()
        }
        .onChange(of: mosaicOn) { _, newVal in
            controller.updateMosaicConfig(enabled: newVal, fraction: mosaicHeight)
        }
        .onChange(of: mosaicHeight) { _, newVal in
            controller.updateMosaicConfig(enabled: mosaicOn, fraction: newVal)
        }
        .onChange(of: session.displaySentenceIndex) { _ in
            session.phraseSelection.clearSelection()
        }
    }

    private var topBadgeTitle: String {
        if session.mode == .ls100 {
            return "100LS · \(session.ls100StageTitle) · \(Fmt.fmtMs(player.isPlaying ? Int(player.currentAbsMs) : (session.curSentence?.startMs ?? 0)))"
        }
        if session.sentences.isEmpty { return "原视频泛听 · \(session.section.startLabel)" }
        let prefix = session.rangeDisplayIdx != nil ? "跟播第" : "第"
        return "\(prefix) \(session.displaySentenceIndex + 1) / \(session.sentences.count) 句 · \(Fmt.fmtMs(Int(player.currentAbsMs)))"
    }

    private var sentencesLabel: String {
        session.sentences.isEmpty
            ? "区间泛听"
            : (session.rangeDisplayIdx != nil
               ? "跟播第 \(session.displaySentenceIndex + 1)/\(session.sentences.count) 句 · \(Fmt.fmtMs(session.displaySentence?.startMs ?? 0))"
               : "第 \(session.P.s + 1)/\(session.sentences.count) 句 · \(Fmt.fmtMs(session.curSentence?.startMs ?? 0))")
    }

    // MARK: - 视频内部字幕功能区（原下方字幕卡全部功能上移至马赛克控制条正上方）

    @ViewBuilder
    private func inVideoSubtitlePanel(containerWidth: CGFloat, manualHeight: CGFloat? = nil) -> some View {
        let s = session.displaySentence
        let poseRevealed = (s != nil) && session.revealedStartMs != nil && session.revealedStartMs == s?.startMs
        let showText = session.subMode != .hidden || poseRevealed
        let absElapsed = player.currentAbsMs - Double(session.subtitleDelayMs) - Double(s?.startMs ?? 0)
        let activeWord = (player.isPlaying && showText) ? (s?.wordIndexAt(elapsedMs: absElapsed) ?? -1) : -1
        let maxPanelW: CGFloat = isFullscreen ? min(1080, max(640, containerWidth - 48)) : .infinity

        if !showText && !session.shadowPoseActive {
            // 盲听 / 隐藏字幕模式：收成单行半透明黑胶囊，把绝大部分视频画面还给用户
            HStack(spacing: 8) {
                Text(sentencesLabel)
                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.brandGreen)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                Text(session.mode == .ls100 && session.lsPhase == .speak
                     ? "盲跟复述中 · 字幕暂隐（按 C 查看）"
                     : (s != nil ? "字幕已隐藏 · 本句 \(s!.words.count) 词 · \(String(format: "%.1f", Double(s!.durMs) / 1000.0))s · 按 C 或点眼睛显示" : "无逐句字幕区间泛听"))
                    .font(.system(size: isFullscreen ? 12.5 : 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
                Spacer(minLength: 4)
                scoreBadgeView
                Button { session.toggleCc() } label: {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 26)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.16)))
                }.buttonStyle(.plain).help("显示字幕 (C)")
                Button { session.startShadowRecording(playOriginalFirst: true) } label: {
                    Image(systemName: session.P.recording ? "stop.circle.fill" : "mic.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 26)
                        .background(RoundedRectangle(cornerRadius: 8).fill(session.P.recording ? Theme.red : Theme.brandGreen))
                }.buttonStyle(.plain).help("听原声后跟读录音评分 (S)")
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(maxWidth: maxPanelW)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.black.opacity(0.64)))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
        } else {
            VStack(alignment: .leading, spacing: 5) {
                // 顶行：句号 + 选短语 + 状态文案 + 评分徽章
                HStack(spacing: 7) {
                    Text(sentencesLabel)
                        .font(.system(size: isFullscreen ? 11 : 10, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.brandGreenDark)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(Capsule().fill(Theme.greenTint))
                    Button { session.togglePhraseSelectionMode() } label: {
                        Label(session.phraseSelection.modeEnabled ? "退出选短语" : "选短语", systemImage: "text.badge.plus")
                            .font(.system(size: isFullscreen ? 10.5 : 9.5, weight: .bold))
                            .foregroundStyle(session.phraseSelection.modeEnabled ? Color.white : Theme.primaryBlueDark)
                            .padding(.horizontal, 7).padding(.vertical, 2.5)
                            .background(Capsule().fill(session.phraseSelection.modeEnabled ? Theme.primaryBlue : Color(hex: 0xEFF6FF)))
                    }
                    .buttonStyle(.plain)
                    .help("开启后点句首与句尾两个词框出连续多词短语；单点仍查单词（也可按住 Shift 连点）")
                    Button { subtitleTextSelectionMode.toggle() } label: {
                        Label(subtitleTextSelectionMode ? "退出划选" : "划选", systemImage: "text.cursor")
                            .font(.system(size: isFullscreen ? 10.5 : 9.5, weight: .bold))
                            .foregroundStyle(subtitleTextSelectionMode ? Color.white : Theme.brandGreenDark)
                            .padding(.horizontal, 7).padding(.vertical, 2.5)
                            .background(Capsule().fill(subtitleTextSelectionMode ? Theme.brandGreen : Theme.greenTint.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    .help("开启后字幕变为可拖拽选择的文本；选中后按 ⌥D 划词翻译/查词，或 ⌘C 复制")
                    Text(session.lapLabel)
                        .font(.system(size: isFullscreen ? 11 : 10, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    scoreBadgeView
                }

                // 主字幕区 + 右侧显隐与跟读麦克风按钮
                HStack(alignment: manualHeight != nil ? .top : .center, spacing: 10) {
                    if let s {
                        if showText {
                            if session.subMode == .chinese {
                                if s.zh.isEmpty {
                                    zhSubtitleWaitingBlock
                                } else {
                                    Text(s.zh)
                                        .font(.system(size: min(isFullscreen ? 26 : 21, max(15, session.fontSize * (isFullscreen ? 0.85 : 0.70))), weight: .bold))
                                        .foregroundStyle(Theme.heading)
                                        .lineLimit(manualHeight != nil ? 10 : 3)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            } else {
                                let isDrill = session.mode == .ls100 && session.ls100Progress.lsStage == .segmentDrill
                                let showWordGloss = session.subMode == .gloss || (session.subMode == .english && isDrill && segmentDrillGlossOn)
                                let baseFs: CGFloat = showWordGloss
                                    ? min(isFullscreen ? 21 : 17.5, max(14, (s.words.count > 18 ? 13.5 : session.fontSize * (isFullscreen ? 0.72 : 0.60))))
                                    : min(isFullscreen ? 23 : 18.5, max(14, (s.words.count > 22 ? 14 : session.fontSize * (isFullscreen ? 0.76 : 0.62))))
                                let zhExtra: CGFloat = (session.showChineseUnderEnglish && !s.zh.isEmpty) ? (isFullscreen ? 32 : 27) : 0
                                ScrollView(.vertical, showsIndicators: false) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if subtitleTextSelectionMode {
                                            Text(s.text)
                                                .font(.system(size: baseFs, weight: .semibold))
                                                .foregroundStyle(Theme.heading)
                                                .textSelection(.enabled)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.vertical, 2)
                                        } else {
                                            LiaisonSubtitleView(
                                                sentence: s,
                                                deck: app.deck,
                                                showGloss: showWordGloss,
                                                showLiaison: liaisonMarksOn,
                                                fontSize: baseFs,
                                                activeWord: activeWord,
                                                collectedForms: app.srsDeck.collectedSurfaceForms,
                                                selectedIndices: session.phraseSelection.sentenceIndex == session.displaySentenceIndex ? session.phraseSelection.indices : [],
                                                onTapWord: { raw, idx in
                                                    session.handleWordTap(raw, wordIdx: idx, sentIdx: session.displaySentenceIndex, sentence: s)
                                                },
                                                onTapPhrase: { phrase in
                                                    session.selectedWord = WordCardContext(raw: phrase, ctxS: s, ctxSi: session.displaySentenceIndex, ctxWi: 0)
                                                }
                                            )
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        if session.showChineseUnderEnglish && !s.zh.isEmpty {
                                            Text(s.zh)
                                                .font(.system(size: min(isFullscreen ? 17 : 14, max(11.5, baseFs * 0.74)), weight: .semibold))
                                                .foregroundStyle(Theme.textSecondary)
                                                .lineLimit(manualHeight != nil ? 8 : 2)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .textSelection(.enabled)
                                                .padding(.top, 1)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(GeometryReader { contentGeo in
                                        Color.clear.preference(key: SubtitleContentHeightKey.self, value: contentGeo.size.height)
                                    })
                                }
                                .onPreferenceChange(SubtitleContentHeightKey.self) { height in
                                    if abs(subtitleContentHeight - height) > 0.5 { subtitleContentHeight = height }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: manualHeight == nil ? min(max(32, subtitleContentHeight), (showWordGloss ? (isFullscreen ? 124 : 94) : (isFullscreen ? 88 : 64)) + zhExtra) : nil)
                                .frame(maxHeight: manualHeight != nil ? .infinity : nil, alignment: .topLeading)
                            }
                        } else if session.shadowPoseActive {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("跟读姿势进行中 · 盲听遮罩 + 单句循环 + 0.75x", systemImage: "headphones")
                                    .font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                                HStack(spacing: 8) {
                                    Text("手动改语速、字幕或循环任一设置会自动退出姿势并恢复其余项")
                                        .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                                    Button { session.revealCurrentTemporarily() } label: {
                                        Label("临时揭晓本句", systemImage: "eye.fill")
                                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                            .padding(.horizontal, 9).padding(.vertical, 4)
                                            .background(Capsule().fill(Theme.brandGreenDark))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    } else {
                        Text("本小节为无逐句字幕区间泛听，可循环播放整段区间。")
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }

                    Spacer(minLength: 4)

                    VStack(spacing: 5) {
                        Button { session.toggleCc() } label: {
                            Image(systemName: session.subMode == .hidden ? "eye.slash.fill" : "eye.fill")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(session.subMode == .hidden ? Theme.textSecondary : Theme.brandGreenDark)
                                .frame(width: 30, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8).fill(session.subMode == .hidden ? Theme.softGray : Theme.greenTint))
                        }.buttonStyle(.plain).help("显示 / 隐藏字幕 (C)")
                        Button { session.startShadowRecording(playOriginalFirst: true) } label: {
                            Image(systemName: session.P.recording ? "stop.circle.fill" : "mic.fill")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(Color.white)
                                .frame(width: 30, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8).fill(session.P.recording ? Theme.red : Theme.brandGreen))
                        }.buttonStyle(.plain).help("听原声后跟读录音评分 (S)")
                    }
                }
                .frame(maxHeight: manualHeight != nil ? .infinity : nil, alignment: .top)

                // 底行：连读图例 + 词下中文 / 连读标注开关
                if showText, session.subMode != .chinese, session.subMode != .hidden {
                    HStack(spacing: 7) {
                        Button { showSubtitleLegend.toggle() } label: {
                            Label("标注图例", systemImage: "info.circle")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showSubtitleLegend) {
                            LiaisonLegendBar(compact: true, showGloss: session.subMode == .gloss || segmentDrillGlossOn)
                                .padding(12)
                        }
                        Spacer(minLength: 4)
                        if session.mode == .ls100 && session.ls100Progress.lsStage == .segmentDrill {
                            Button { segmentDrillGlossOn.toggle() } label: {
                                Text(segmentDrillGlossOn ? "词下中文：开" : "词下中文：关")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(segmentDrillGlossOn ? Theme.brandGreenDark : Theme.textSecondary)
                                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                                    .background(Capsule().fill(segmentDrillGlossOn ? Theme.greenTint : Theme.softGray))
                            }
                            .buttonStyle(.plain)
                            .help("第4步片段循环：切换是否在英文单词正下方显示中文短释义")
                        }
                        Button { session.toggleChineseUnderEnglish() } label: {
                            Text(session.showChineseUnderEnglish ? "中文翻译：开" : "中文翻译：关")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(session.showChineseUnderEnglish ? Theme.primaryBlueDark : Theme.textSecondary)
                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                .background(Capsule().fill(session.showChineseUnderEnglish ? Theme.skyLight : Theme.softGray))
                        }
                        .buttonStyle(.plain)
                        .help("在英文字幕下方显示中文字幕翻译（默认关闭）")
                        Button { liaisonMarksOn.toggle() } label: {
                            Text(liaisonMarksOn ? "连读标注：开" : "连读标注：关")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(liaisonMarksOn ? Color(hex: 0x7C5CBF) : Theme.textSecondary)
                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                .background(Capsule().fill(liaisonMarksOn ? Color(hex: 0xF1EDFA) : Theme.softGray))
                        }
                        .buttonStyle(.plain)
                        .help("显示 / 关闭绿浪线连读、紫线变音、红字母不完全爆破与绿词重读标注")
                    }
                } else if session.subMode == .chinese, !session.zhProgressText.isEmpty {
                    Text(session.zhProgressText).font(.system(size: 10)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }

                if session.phraseSelection.count > 0, let cur = session.displaySentence {
                    PhraseSelectionBar(session: session, sentence: cur)
                }
            }
            .padding(.horizontal, isFullscreen ? 16 : 12)
            .padding(.vertical, isFullscreen ? 10 : 8)
            .frame(maxWidth: maxPanelW, maxHeight: manualHeight != nil ? .infinity : nil, alignment: .topLeading)
            .background(Color.white.opacity(0.90))
        }
    }

    // MARK: - 字幕区手动拖拽调宽高（顶部/左右边缘手柄，双击恢复默认并持久化）

    private func persistSubtitlePanelSize(post: Bool = true) {
        AppSettings.set(Double(subtitlePanelWidthFactor), forKey: "shadow.subtitlePanelWidthFactor")
        AppSettings.set(Double(subtitlePanelHeightFactor), forKey: "shadow.subtitlePanelHeightFactor")
        if post {
            NotificationCenter.default.post(name: .subtitlePanelSizeChanged, object: nil)
        }
    }

    private func reloadSubtitlePanelSizeFromSettings() {
        let w = CGFloat(AppSettings.double("shadow.subtitlePanelWidthFactor", default: 1.0))
        let h = CGFloat(AppSettings.double("shadow.subtitlePanelHeightFactor", default: 0.0))
        if abs(w - subtitlePanelWidthFactor) > 0.001 { subtitlePanelWidthFactor = w }
        if abs(h - subtitlePanelHeightFactor) > 0.0001 { subtitlePanelHeightFactor = h }
    }

    private func resetSubtitlePanelSize() {
        subtitlePanelWidthFactor = 1.0
        subtitlePanelHeightFactor = 0
        persistSubtitlePanelSize()
    }


    private func subtitleTopResizeHandle(geo: GeometryProxy, maxHeight: CGFloat) -> some View {
        let currentH = panelMeasuredSize.height > 80 ? panelMeasuredSize.height : 180
        return Capsule()
            .fill(Color(hex: 0x64748B).opacity(0.55))
            .frame(width: 42, height: 4)
            .frame(width: 72, height: 18)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragStartPanelHeight == nil { dragStartPanelHeight = currentH }
                        let start = dragStartPanelHeight ?? currentH
                        let newH = min(maxHeight, max(180, start - value.translation.height))
                        subtitlePanelHeightFactor = newH / max(1, geo.size.height)
                    }
                    .onEnded { _ in
                        dragStartPanelHeight = nil
                        persistSubtitlePanelSize()
                    }
            )
            .onTapGesture(count: 2) {
                subtitlePanelHeightFactor = 0
                persistSubtitlePanelSize()
            }
            .onContinuousHover { phase in
                switch phase {
                case .active: NSCursor.resizeUpDown.set()
                case .ended: NSCursor.arrow.set()
                }
            }
            .help("上下拖动调整字幕区高度 · 双击恢复自动高度")
    }

    private func subtitleSideResizeHandle(leading: Bool, baseMaxW: CGFloat) -> some View {
        let sign: CGFloat = leading ? -1 : 1
        let currentW = panelMeasuredSize.width > 80 ? panelMeasuredSize.width : max(360, baseMaxW * subtitlePanelWidthFactor)
        let minW = min(420, baseMaxW)
        return RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(Color(hex: 0x64748B).opacity(0.45))
            .frame(width: 3, height: 30)
            .frame(width: 10)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragStartPanelWidth == nil { dragStartPanelWidth = currentW }
                        let start = dragStartPanelWidth ?? currentW
                        let newW = min(baseMaxW, max(minW, start + sign * value.translation.width * 2))
                        subtitlePanelWidthFactor = newW / max(1, baseMaxW)
                    }
                    .onEnded { _ in
                        dragStartPanelWidth = nil
                        persistSubtitlePanelSize()
                    }
            )
            .onTapGesture(count: 2) {
                subtitlePanelWidthFactor = 1.0
                persistSubtitlePanelSize()
            }
            .onContinuousHover { phase in
                switch phase {
                case .active: NSCursor.resizeLeftRight.set()
                case .ended: NSCursor.arrow.set()
                }
            }
            .help("左右拖动调整字幕区宽度 · 双击恢复全宽")
    }

    @ViewBuilder
    private var scoreBadgeView: some View {
        if let soe = session.currentSOEResult {
            Button { onScoreBadgeTap?() } label: {
                Label("SOE \(soe.overallInt) 分 · \(soe.grade)", systemImage: "star.circle.fill")
                    .font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.heading)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(Capsule().fill(Theme.yellow))
            }.buttonStyle(.plain)
        } else if let sc = session.lastScore {
            Button { onScoreBadgeTap?() } label: {
                Label(sc.valid ? "\(sc.total) 分" : sc.grade, systemImage: "star.circle.fill")
                    .font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.heading)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(Capsule().fill(Theme.yellow))
            }.buttonStyle(.plain)
        }
    }

    private var zhSubtitleWaitingBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if session.zhWaitError.isEmpty {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Theme.orangeAccent)
                }
                Text(session.zhWaitError.isEmpty ? "中文字幕准备中 · 字幕未齐前视频暂不播放" : "中文字幕生成遇到问题")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(session.zhWaitError.isEmpty ? Theme.brandGreenDark : Color(hex: 0xB45309))
                Text("\(session.sectionZhReadyCount)/\(session.section.sentences.count) 句")
                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Theme.greenTint))
            }
            Text(session.zhWaitError.isEmpty
                 ? (session.zhProgressText.isEmpty ? "正在优先翻译当前小节中文字幕，就绪后自动开始第2遍播放。" : session.zhProgressText)
                 : session.zhWaitError)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { session.startZhTranslationAndPolling(forceRetry: true) } label: {
                    Label("重试翻译", systemImage: "arrow.clockwise").font(.system(size: 10.5, weight: .bold))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark)
                Button { session.playZhAnywayIgnoringSubtitles() } label: {
                    Text("不等字幕，直接播放本节 ›").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Color.white)
                        .padding(.horizontal, 9).padding(.vertical, 3.5)
                        .background(Capsule().fill(Theme.brandGreen))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 底部马赛克控制与全屏播放控制条（位于字幕区正下方）

    private var bottomMosaicAndStageBar: some View {
        HStack(spacing: 8) {
            mosaicQuickControls

            Spacer(minLength: 6)

            if subtitlePanelHeightFactor > 0.001 || subtitlePanelWidthFactor < 0.998 {
                Button { resetSubtitlePanelSize() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
                .help("恢复字幕区默认宽高（也可双击字幕区边缘手柄）")
            }

            if isFullscreen {
                let transportActive = player.isPlaying || (player.isPreparing && session.P.playing)
                HStack(spacing: 6) {
                    Button { session.prevSentence() } label: {
                        Image(systemName: "backward.end.fill").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white).frame(width: 28, height: 26)
                            .background(Circle().fill(Color.white.opacity(0.16)))
                    }.buttonStyle(.plain).help("上一句 (←)")

                    Button {
                        if transportActive { session.pausePlayback() } else { session.playFromVideoCenter() }
                    } label: {
                        Image(systemName: ModePolicy.transportCenterIcon(isPlaying: transportActive)).font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.brandGreenDark).frame(width: 30, height: 28)
                            .background(Circle().fill(Theme.brandGreen))
                    }.buttonStyle(.plain).help(transportActive ? "暂停 (空格)" : "播放 / 继续 (空格)")

                    Button { session.nextSentence() } label: {
                        Image(systemName: "forward.end.fill").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white).frame(width: 28, height: 26)
                            .background(Circle().fill(Color.white.opacity(0.16)))
                    }.buttonStyle(.plain).help("下一句 (→)")

                    Menu {
                        Button("英文原文") { session.setSubMode(.english) }
                        Button("词下释义") { session.setSubMode(.gloss) }
                        Button("中文字幕") { session.setSubMode(.chinese) }
                        Button("隐藏字幕") { session.setSubMode(.hidden) }
                        Divider()
                        Button(session.showChineseUnderEnglish ? "关闭英文下中文翻译" : "显示英文下中文翻译") {
                            session.toggleChineseUnderEnglish()
                        }
                    } label: {
                        Text(session.subMode == .chinese ? "中文" : (session.subMode == .gloss ? "词下" : (session.subMode == .hidden ? "字幕关" : "英文")))
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                    }
                    .menuStyle(.borderlessButton).fixedSize()

                    Menu {
                        ForEach(Self.fullscreenSpeedPresets, id: \.self) { v in
                            Button(String(format: "%.2gx 倍速", v)) { session.setSpeed(Float(v)) }
                        }
                    } label: {
                        Text(String(format: "%.2gx", session.speed))
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            } else if let onToggleFullscreen {
                Button(action: onToggleFullscreen) {
                    Label("全屏播放", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 5.5)
                        .background(Capsule().fill(Color.black.opacity(0.62)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("全屏观看视频（全屏下马赛克与字幕同样生效）")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Color.black.opacity(0.82))
    }

    private func mosaicOverlay(in containerSize: CGSize) -> some View {
        let stripRect = MosaicMath.mosaicStripRect(containerW: Double(containerSize.width),
                                                  containerH: Double(containerSize.height),
                                                  ratio: Double(controller.aspectRatio),
                                                  fraction: mosaicHeight)
        let img = controller.mosaicImage

        return ZStack(alignment: .topLeading) {
            if let img {
                Image(decorative: img, scale: 1.0)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: stripRect.width, height: stripRect.height)
            } else {
                Canvas { ctx, size in
                    let cols = 46, rows = 6
                    let cw = size.width / CGFloat(cols), ch = size.height / CGFloat(rows)
                    for r in 0..<rows {
                        for c in 0..<cols {
                            let shade = Double((r * 17 + c * 31) % 7) / 7.0
                            ctx.fill(Path(CGRect(x: CGFloat(c) * cw, y: CGFloat(r) * ch, width: cw + 0.5, height: ch + 0.5)),
                                     with: .color(Color(hue: 0.08, saturation: 0.05, brightness: 0.25 + shade * 0.35)))
                        }
                    }
                }
                .frame(width: stripRect.width, height: stripRect.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .offset(x: stripRect.minX, y: stripRect.minY)
        .allowsHitTesting(false)
    }

    private var mosaicQuickControls: some View {
        HStack(spacing: 6) {
            Button { mosaicOn.toggle() } label: {
                Label(mosaicOn ? "马赛克开" : "马赛克关", systemImage: mosaicOn ? "eye.slash.fill" : "eye")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(mosaicOn ? Theme.brandGreenDark : Color.white)
                    .padding(.horizontal, 9).padding(.vertical, 5.5)
                    .background(Capsule().fill(mosaicOn ? Theme.brandGreen : Color.white.opacity(0.18)))
            }
            .buttonStyle(.plain)
            .help("遮盖原视频内嵌字幕（快捷键 M，普通与全屏均实时生效）")

            if mosaicOn {
                Button { showHeightPreset.toggle() } label: {
                    Text("遮罩 \(Int(round(mosaicHeight * 100)))% ▾")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 5.5)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                .help("点击选择精确百分比预设")
                .popover(isPresented: $showHeightPreset, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("马赛克遮罩高度").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.heading)
                            Spacer()
                            Text("\(Int(round(mosaicHeight * 100)))%")
                                .font(.system(size: 14, weight: .heavy, design: .monospaced)).foregroundStyle(Theme.brandGreenDark)
                        }
                        Slider(value: $mosaicHeight, in: 0.05...0.45, step: 0.01)
                            .tint(Theme.brandGreen)
                        HStack(spacing: 6) {
                            ForEach([10, 14, 18, 22, 28, 34], id: \.self) { pct in
                                Button("\(pct)%") { mosaicHeight = Double(pct) / 100.0 }
                                    .toyOutline(abs(mosaicHeight - Double(pct) / 100.0) < 0.005 ? Theme.brandGreenDark : Theme.textSecondary, fontSize: 11)
                            }
                        }
                        Text("从画面底部向上遮盖，专门盖住原视频自带的内嵌字幕。高度会自动记忆，切句、切课与全屏均同步生效。")
                            .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                    }
                    .padding(14)
                    .frame(width: 320)
                    .background(Color.white)
                }
            }
        }
    }

    private func placeholderState(icon: String, title: String, detail: String, spin: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: spin ? "arrow.triangle.2.circlepath" : icon)
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(Theme.brandGreen)
                .rotationEffect(.degrees(spin ? spinDeg : 0))
                .onAppear {
                    guard spin else { return }
                    spinDeg = 0
                    withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { spinDeg = 360 }
                }
            Text(title).font(.system(size: 15, weight: .heavy)).foregroundStyle(.white)
            if !detail.isEmpty {
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.72))
                    .multilineTextAlignment(.center).lineLimit(4).padding(.horizontal, 40)
            }
        }
    }
}

private struct SubtitleContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 54
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct SubtitlePanelSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

extension Notification.Name {
    static let subtitlePanelSizeChanged = Notification.Name("shadow.subtitlePanelSizeChanged")
}
