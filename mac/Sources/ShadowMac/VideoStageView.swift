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

    private weak var session: PracticeSession?
    private var videoOutput: AVPlayerItemVideoOutput?
    private var timer: Timer?
    private var started = false
    private var loadTask: Task<Void, Never>?
    private var wasAudioPlaying = false
    private var lastSeekWall = Date.distantPast
    private var lastFrameCI: CIImage?
    private var frameSeq = 0
    private var cachedMosaic: (key: String, image: CGImage)?
    private let ciContext = CIContext(options: [.cacheIntermediates: true])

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
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        started = false
        lastFrameCI = nil
        cachedMosaic = nil
        session?.disableOriginalVideoGate()
    }

    func retry() {
        loadTask?.cancel()
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        lastFrameCI = nil
        cachedMosaic = nil
        loadTask = Task { [weak self] in await self?.prepare() }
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
            guard let u = URL(string: base + rel) else { throw APIError.badURL }
            let asset = AVURLAsset(url: u)
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            let vo = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
            item.add(vo)
            videoOutput = vo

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
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled, item.status == .readyToPlay else { return }
            let targetSec = max(0, session.player.currentAbsMs / 1000.0)
            await avPlayer.seek(to: CMTime(seconds: targetSec, preferredTimescale: 60_000),
                                toleranceBefore: .zero, toleranceAfter: .zero)
            guard !Task.isCancelled else { return }
            lastFrameCI = nil
            cachedMosaic = nil
            // 等首帧实际可渲染到 AVPlayerLayer（最多 3 秒保护性兜底，极端解码环境也不会无限卡死）
            let frameDeadline = Date().addingTimeInterval(3.0)
            while !Task.isCancelled, !playerLayer.isReadyForDisplay, Date() < frameDeadline {
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
            guard !Task.isCancelled else { return }
            state = .ready
            session.videoGateBecameReady()
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed("原视频暂不可用：\(error.localizedDescription)（下方字幕与音频跟读不受影响）")
            session.videoGateFailed(error.localizedDescription)
        }
    }

    private func installTimer() {
        timer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func seekVideo(toSec sec: Double, exact: Bool) {
        lastSeekWall = Date()
        let t = CMTime(seconds: max(0, sec), preferredTimescale: 60_000)
        let tol = exact ? CMTime.zero : CMTime(seconds: 0.06, preferredTimescale: 600)
        avPlayer.seek(to: t, toleranceBefore: tol, toleranceAfter: tol)
    }

    private func tick() {
        guard state == .ready, let session else { return }
        var targetSec = max(0, session.player.currentAbsMs / 1000.0)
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
            if drift > 0.30 || (justStarted && drift > 0.06), now.timeIntervalSince(lastSeekWall) > 0.20 {
                seekVideo(toSec: targetSec, exact: justStarted)
            }
            if avPlayer.rate == 0 || session.player.isPreparing {
                if !session.player.isPreparing {
                    avPlayer.defaultRate = session.speed
                    avPlayer.playImmediately(atRate: session.speed)
                }
            } else if abs(avPlayer.rate - session.speed) > 0.01 {
                avPlayer.defaultRate = session.speed
                avPlayer.playImmediately(atRate: session.speed)
            }
            wasAudioPlaying = true
        } else {
            if avPlayer.rate != 0 || avPlayer.timeControlStatus == .playing {
                avPlayer.pause()
            }
            // 暂停或两句间隙：让画面定格在当前音频句对应时间轴位置
            if abs(vNow - targetSec) > 0.15, now.timeIntervalSince(lastSeekWall) > 0.35 {
                seekVideo(toSec: targetSec, exact: true)
            }
            wasAudioPlaying = false
        }
    }

    /// 拉取当前画面底部 heightFraction 区域并像素化（CIPixellate），供马赛克遮罩条显示
    func mosaicStrip(fraction: Double) -> CGImage? {
        guard state == .ready else { return nil }
        let t = avPlayer.currentTime()
        if let vo = videoOutput {
            if vo.hasNewPixelBuffer(forItemTime: t), let pb = vo.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
                lastFrameCI = CIImage(cvPixelBuffer: pb)
                frameSeq += 1
            } else if lastFrameCI == nil, let pb = vo.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
                lastFrameCI = CIImage(cvPixelBuffer: pb)
                frameSeq += 1
            }
        }
        guard let base = lastFrameCI else { return nil }
        let ext = base.extent
        guard ext.width > 8, ext.height > 8 else { return nil }
        let clampedFrac = CGFloat(min(0.6, max(0.03, fraction)))
        let stripH = (ext.height * clampedFrac).rounded(.toNearestOrAwayFromZero)
        let stripRect = CGRect(x: ext.minX, y: ext.minY, width: ext.width, height: max(8, stripH))
        let key = "\(frameSeq)_\(Int(clampedFrac * 10000))"
        if let c = cachedMosaic, c.key == key { return c.image }

        guard let f = CIFilter(name: "CIPixellate") else { return nil }
        f.setValue(base.clamped(to: stripRect), forKey: kCIInputImageKey)
        // 横向约 46 个像素块，彻底遮挡原片内嵌字幕的文字笔画
        let scale = max(10, Float(ext.width / 46))
        f.setValue(NSNumber(value: scale), forKey: "inputScale")
        f.setValue(CIVector(x: stripRect.midX, y: stripRect.midY), forKey: "inputCenter")
        guard let out = f.outputImage?.cropped(to: stripRect),
              let cg = ciContext.createCGImage(out, from: stripRect) else { return nil }
        cachedMosaic = (key, cg)
        return cg
    }

}

// MARK: - AVPlayerLayer 原生视图（无系统播放条覆盖，跟随外层圆角裁切）

private struct VideoLayerSurface: NSViewRepresentable {
    let controller: VideoSyncController

    func makeNSView(context: Context) -> LayerHostView {
        let v = LayerHostView()
        v.attach(playerLayer: controller.playerLayer)
        return v
    }

    func updateNSView(_ nsView: LayerHostView, context: Context) {
        if nsView.layer?.sublayers?.contains(controller.playerLayer) != true {
            nsView.attach(playerLayer: controller.playerLayer)
        }
        nsView.needsLayout = true
    }

    static func dismantleNSView(_ nsView: LayerHostView, coordinator: ()) {
        nsView.detachLayer()
    }

    final class LayerHostView: NSView {
        private weak var pl: AVPlayerLayer?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.black.cgColor
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func attach(playerLayer: AVPlayerLayer) {
            detachLayer()
            layer?.addSublayer(playerLayer)
            pl = playerLayer
            layoutSubtreeIfNeeded()
            needsLayout = true
        }

        func detachLayer() {
            pl?.removeFromSuperlayer()
            pl = nil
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

// MARK: - 视频舞台（原视频 + 底部马赛克遮罩 + 顶部轻量状态胶囊）

struct VideoStageView: View {
    @ObservedObject var session: PracticeSession
    @ObservedObject var controller: VideoSyncController
    @Binding var mosaicOn: Bool
    @Binding var mosaicHeight: Double // 0.05...0.45

    @State private var mosaicFrameTick = 0
    @State private var showHeightPreset = false
    @State private var spinDeg: Double = 0

    private let mosaicTimer = Timer.publish(every: 1.0 / 20.0, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Theme.stageBg, Theme.stageBg2], startPoint: .topLeading, endPoint: .bottomTrailing)

                switch controller.state {
                case .ready:
                    VideoLayerSurface(controller: controller)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()

                    if mosaicOn { mosaicOverlay(in: geo.size) }

                    // 暂停时中央轻量播放提示（不挡画面文字）
                    if !session.player.isPlaying && !session.P.recording {
                        Button { session.handlePrimary() } label: {
                            ZStack {
                                Circle().fill(Color.black.opacity(0.42)).frame(width: 64, height: 64)
                                Image(systemName: "play.fill").font(.system(size: 24, weight: .bold)).foregroundStyle(.white).offset(x: 2)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("空格键：播放 / 继续")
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
                case .failed(let msg):
                    placeholderState(icon: "video.slash", title: "原视频画面暂不可用", detail: msg + "\n已自动切换为纯音频跟读，可直接播放。", spin: false)
                        .overlay(alignment: .bottom) {
                            Button("重试加载视频") { controller.retry() }.toyOutline(.white, fontSize: 12).padding(.bottom, 14)
                        }
                case .idle:
                    placeholderState(icon: "play.tv", title: "原视频播放器就绪中", detail: "画面出来后自动同步开始播放", spin: true)
                }

                // 顶部浮层：当前句/100LS 状态 + 马赛克开关与高度快捷调节
                VStack {
                    HStack(alignment: .center, spacing: 8) {
                        Text(topBadgeTitle)
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                        Spacer(minLength: 6)
                        mosaicQuickControls
                    }
                    .padding(.horizontal, 12).padding(.top, 10)
                    Spacer(minLength: 0)
                }

                // 录音状态轻提示（位于视频左上角下方，不遮底部马赛克区）
                if session.recorder.isRecording {
                    HStack(spacing: 6) {
                        Circle().fill(Color.red).frame(width: 8, height: 8)
                        Text("录音中 \(String(format: "%.1f", Double(session.recorder.elapsedMs) / 1000.0))s")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.red.opacity(0.85)))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 48)
                }
            }
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color(hex: 0x1E293B), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.12), radius: 16, y: 6)
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
        .onReceive(mosaicTimer) { _ in
            guard mosaicOn else { return }
            mosaicFrameTick &+= 1
            _ = mosaicFrameTick
        }
    }

    private var topBadgeTitle: String {
        if session.mode == .ls100 {
            return "100LS · \(session.ls100StageTitle) · \(Fmt.fmtMs(session.player.isPlaying ? Int(session.player.currentAbsMs) : (session.curSentence?.startMs ?? 0)))"
        }
        if session.sentences.isEmpty { return "原视频泛听 · \(session.section.startLabel)" }
        let prefix = session.rangeDisplayIdx != nil ? "跟播第" : "第"
        return "\(prefix) \(session.displaySentenceIndex + 1) / \(session.sentences.count) 句 · \(Fmt.fmtMs(Int(session.player.currentAbsMs)))"
    }

    private func mosaicOverlay(in containerSize: CGSize) -> some View {
        let stripRect = MosaicMath.mosaicStripRect(containerW: Double(containerSize.width),
                                                  containerH: Double(containerSize.height),
                                                  ratio: Double(controller.aspectRatio),
                                                  fraction: mosaicHeight)
        // 触发随 timer 刷新：mosaicFrameTick 改变时重新取图
        let _ = mosaicFrameTick
        let img = controller.mosaicStrip(fraction: mosaicHeight)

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
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(Capsule().fill(mosaicOn ? Theme.brandGreen : Color.black.opacity(0.6)))
            }
            .buttonStyle(.plain)
            .help("遮盖原视频内嵌字幕（如视频自带硬字幕），高度可自定义")

            if mosaicOn {
                HStack(spacing: 6) {
                    Text("遮罩高度").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    Slider(value: $mosaicHeight, in: 0.05...0.45, step: 0.01)
                        .frame(width: 84).tint(Theme.brandGreen)
                        .controlSize(.mini)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(Color.black.opacity(0.62)))

                Button { showHeightPreset.toggle() } label: {
                    Text("\(Int(round(mosaicHeight * 100)))% ▾")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(Capsule().fill(Color.black.opacity(0.65)))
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
                        Text("从画面底部向上遮盖，专门盖住原视频自带的内嵌字幕。高度会自动记忆，切句与切课不用重调。")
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
