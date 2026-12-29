import SwiftUI
import AppKit

/// 悬浮迷你播放器：跨空间/全屏可见的 NSPanel，控制当前跟读会话而不抢主窗口焦点。
final class FloatingMiniPlayerController: ObservableObject {
    static let shared = FloatingMiniPlayerController()

    @Published private(set) var isVisible = false
    private var panel: NSPanel?
    /// 因打开小窗而被隐藏的主窗口引用（关闭小窗时逐一恢复）
    private var hiddenMainWindows: [NSWindow] = []
    private var closeObserver: NSObjectProtocol?

    private init() {}

    func toggle(app: AppState) {
        if isVisible { hide() } else { show(app: app) }
    }

    func show(app: AppState) {
        // 先记录主窗口位置用于小窗定位，然后隐藏主窗口（只隐藏窗口本身，不隐藏整个 App，避免连小窗一起隐藏）
        let mainWins = NSApp.windows.filter { !($0 is NSPanel) }
        let mainFrame = mainWins.first(where: { $0.isVisible && $0.frame.width > 600 })?.frame
            ?? mainWins.first(where: { $0.frame.width > 600 })?.frame

        if panel == nil {
            let size = NSSize(width: 392, height: 268)
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: FloatingMiniPlayerView(onClose: { [weak self] in self?.hide() }).environmentObject(app))
            hosting.frame = NSRect(origin: .zero, size: size)
            p.contentView = hosting
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { [weak self] _ in
                guard let self, self.isVisible else { return }
                DispatchQueue.main.async { self.hide() }
            }
            panel = p
        }

        // 必须先进入小窗可见态：某些 SwiftUI/AppKit 版本会在最后一个主窗 orderOut 时
        // 询问 applicationShouldTerminateAfterLastWindowClosed，提前标记可避免误退出。
        isVisible = true
        hiddenMainWindows.removeAll()
        for w in mainWins where w.isVisible {
            hiddenMainWindows.append(w)
            w.orderOut(nil)
        }

        if let p = panel {
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            if let f = mainFrame {
                // 放在原主窗口右上角偏内位置（若已超出屏幕则回到屏幕右上角）
                let x = min(f.maxX - 392 - 28, visible.maxX - 392 - 20)
                let y = min(f.maxY - 44, visible.maxY - 268 - 20)
                p.setFrameOrigin(NSPoint(x: max(visible.minX + 16, x), y: max(visible.minY + 24, y)))
            } else {
                p.setFrameOrigin(NSPoint(x: visible.maxX - 392 - 24, y: visible.maxY - 268 - 24))
            }
            p.orderFrontRegardless()
        }
        isVisible = true
    }

    func hide() {
        let wasVisible = isVisible
        // 恢复完成前仍保持 isVisible=true，避免面板隐藏的瞬间被当成「最后窗口关闭」。
        panel?.orderOut(nil)

        // 恢复被隐藏的主窗口并激活；如果没有记录（如测试环境自行创建），找回最大的非面板窗口
        let toRestore = hiddenMainWindows.isEmpty
            ? NSApp.windows.filter { !($0 is NSPanel) && $0.frame.width > 600 }.prefix(1).map { $0 }
            : hiddenMainWindows
        hiddenMainWindows.removeAll()
        guard wasVisible || !toRestore.isEmpty else {
            isVisible = false
            return
        }
        for w in toRestore where w.alphaValue > 0 {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        isVisible = false
    }
}

private struct FloatingMiniPlayerView: View {
    @EnvironmentObject var app: AppState
    var onClose: () -> Void
    @State private var speedPresetIndex = 1

    private let speedPresets: [Float] = [0.75, 1.0, 1.25, 1.5]

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [Theme.stageBg, Theme.stageBg2], startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.brandGreen.opacity(0.5), lineWidth: 1.2)

            if let s = app.activePractice {
                content(s)
            } else {
                VStack(spacing: 12) {
                    HStack {
                        Text("悬浮跟读小窗").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        closeButton
                    }
                    Spacer()
                    Text("当前没有进行中的跟读会话").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                    Button {
                        app.selection = .shelf
                        onClose()
                    } label: { Text("去选一门课").padding(.horizontal, 14).padding(.vertical, 6) }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .bold))
                        .background(Capsule().fill(Theme.brandGreen)).foregroundStyle(Color.white)
                    Spacer()
                }
                .padding(18)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func content(_ s: PracticeSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.circle.fill").foregroundStyle(Theme.greenTint)
                Text(s.course.title).font(.system(size: 12.5, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    onClose()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85)).frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                }.buttonStyle(.plain).help("关闭悬浮小窗并回到主窗口")
                closeButton
            }

            Button {
                if s.shadowPoseActive && s.revealedStartMs != s.curSentence?.startMs {
                    s.revealCurrentTemporarily()
                }
            } label: {
                Group {
                    if let cur = s.curSentence {
                        if s.shadowPoseActive && s.revealedStartMs != cur.startMs {
                            HStack(spacing: 8) {
                                Image(systemName: "eye.slash.fill")
                                Text("盲听遮罩中 · 点我临时揭晓本句").font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(Theme.greenTint.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text(cur.text)
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(2).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        Text("本区间为泛听区间").font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            .buttonStyle(.plain)

            HStack {
                Text("第 \(s.P.s + 1)/\(max(1, s.sentences.count)) 句")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
                if s.shadowPoseActive {
                    Text("跟读姿势 0.75x")
                        .font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.stageBg)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.greenTint))
                }
                Spacer()
            }

            HStack(spacing: 16) {
                miniCircleBtn("backward.fill", size: 38, active: false) { s.prevSentence() }
                miniCircleBtn(s.player.isPlaying ? "pause.fill" : "play.fill", size: 48, active: true) { s.togglePlay() }
                miniCircleBtn("forward.fill", size: 38, active: false) { s.nextSentence() }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                smallChip(s.shadowPoseActive ? "退出姿势" : "跟读姿势", icon: "headphones", active: s.shadowPoseActive) {
                    s.toggleShadowPose()
                }
                smallChip("循环", icon: "repeat.1", active: s.loopCurrentSentence) {
                    s.toggleSingleLoopTool()
                }
                Button {
                    let cur = s.speed
                    let next = speedPresets.first(where: { $0 > cur + 0.01 }) ?? speedPresets[0]
                    s.setSpeed(next)
                } label: {
                    Text(String(format: "%.2gx", s.speed))
                        .font(.system(size: 11.5, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 52, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.14)))
                }.buttonStyle(.plain).help("点击切换语速（手动改语速会自动退出跟读姿势）")
            }
        }
        .padding(18)
        .onChange(of: s.P.s) { _ in s.revealedStartMs = nil }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white.opacity(0.8)).frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }.buttonStyle(.plain).help("关闭悬浮小窗并恢复主窗口")
    }

    private func miniCircleBtn(_ icon: String, size: CGFloat, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(active ? Theme.brandGreenDark : Color.white)
                .frame(width: size, height: size)
                .background(Circle().fill(active ? Theme.greenTint : Color.white.opacity(0.14)))
        }.buttonStyle(.plain)
    }

    private func smallChip(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 11, weight: .bold))
                .foregroundStyle(active ? Theme.stageBg : Color.white)
                .padding(.horizontal, 9).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(active ? Theme.greenTint : Color.white.opacity(0.14)))
        }.buttonStyle(.plain)
    }

}
