import SwiftUI
import AppKit
import AVFoundation
import ShadowCore

/// 跟读战报/打卡分享卡：统计今日练习、最高分原句、连续天数，导出 PNG 与「原句+留白」练习音频包。
struct ReportCardView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var data: ReportCardData? = nil
    @State private var userTitle = "今日影子跟读战报"
    @State private var statusMsg = ""
    @State private var audioPlayer: AVAudioPlayer? = nil
    @State private var exportingAudio = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("跟读战报分享卡").font(.system(size: 21, weight: .heavy)).foregroundStyle(Theme.heading)
                Spacer()
                Button("关闭") { dismiss() }.toyOutline(Theme.textSecondary, fontSize: 12)
            }
            .padding(20).background(Color.white)
            Divider().overlay(Theme.borderGray)

            ScrollView {
                VStack(spacing: 18) {
                    TextField("自定义卡片标题…", text: $userTitle)
                        .textFieldStyle(.roundedBorder).frame(width: 320)

                    if let d = data {
                        reportCard(d)
                            .frame(width: 560)
                    }

                    HStack(spacing: 12) {
                        Button("保存为 PNG 图片") { exportPNG() }.toyPrimary(Theme.brandGreen, fontSize: 13)
                        if data?.bestRecordingPath != nil {
                            Button(audioPlayer?.isPlaying == true ? "停止试听录音" : "试听我的最佳录音") { playBestRecording() }
                                .toyOutline(Theme.primaryBlueDark, fontSize: 13)
                        }
                        if let ps = app.activePractice, !ps.sentences.isEmpty {
                            Button(exportingAudio ? "正在导出练习包…" : "导出本课跟读留白音频包") {
                                exportDrillPackage(ps)
                            }
                            .toyOutline(Theme.violet, fontSize: 13)
                            .disabled(exportingAudio)
                        }
                    }
                    if !statusMsg.isEmpty {
                        Text(statusMsg).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center).textSelection(.enabled)
                    }
                }
                .padding(24).frame(maxWidth: .infinity)
            }
        }
        .frame(width: 680, height: 760)
        .background(Theme.warmCardBg.opacity(0.5))
        .onAppear { refreshData() }
        .onChange(of: userTitle) { _ in data?.userTitle = userTitle }
    }

    private func refreshData() {
        var d = ReportCardBuilder.make(progress: app.progress, attempts: app.attemptLog.records, growth: app.growth)
        d.userTitle = userTitle
        data = d
    }

    private func reportCard(_ d: ReportCardData) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.18))
                        .frame(width: 40, height: 40)
                        .overlay(Image(systemName: "waveform.and.mic").foregroundStyle(Color.white).font(.system(size: 20, weight: .bold)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ShadowingTalk · 影子跟读").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white.opacity(0.85))
                        Text(d.dateLabel).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Lv.\(app.growth.level)").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.greenTint)
                    Text("累计 \(app.growth.totalMinutes) 分钟").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.75))
                }
            }

            Text(d.userTitle).font(.system(size: 26, weight: .heavy)).foregroundStyle(.white)

            HStack(spacing: 12) {
                metricBox("今日专注", "\(d.focusMinutes)", "分钟")
                metricBox("练习句数", "\(d.practicedSentences)", "句")
                metricBox("平均分", d.scoredCount > 0 ? "\(d.averageScore)" : "—", d.scoredCount > 0 ? "分" : "未评分")
                metricBox("连续打卡", "\(d.streakDays)", "天")
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("我的最佳原句", systemImage: "star.fill")
                        .font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.orange)
                    Spacer()
                    if !d.bestSentence.isEmpty {
                        Text(d.bestScore > 0 ? "最高 \(d.bestScore) 分" : "代表句")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Theme.greenTint))
                    }
                }
                Text(d.bestSentence.isEmpty ? "今天再开口读一句，把最高分原句钉在这里。" : d.bestSentence)
                    .font(.system(size: 15.5, weight: .bold)).foregroundStyle(Theme.heading)
                    .fixedSize(horizontal: false, vertical: true)
                if !d.bestCourseLabel.isEmpty {
                    Text(d.bestCourseLabel).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.warmCardBg))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.warmCardStroke, lineWidth: 1))

            Text("盲听 · 单句循环 · 大声开口，把每一句话读成肌肉记忆")
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
        }
        .padding(28)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [Theme.brandGreenDark, Color(hex: 0x167D6B)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .shadow(color: Theme.brandGreenDark.opacity(0.2), radius: 14, x: 0, y: 8)
    }

    private func metricBox(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.78))
            Text(value).font(.system(size: 28, weight: .heavy)).foregroundStyle(.white)
            Text(unit).font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.12)))
    }

    private func playBestRecording() {
        guard let path = data?.bestRecordingPath else { return }
        if audioPlayer?.isPlaying == true {
            audioPlayer?.stop(); audioPlayer = nil
            return
        }
        let p = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            statusMsg = "原录音文件已不在本机目录（录音文件不随导出包永久保存）"
            return
        }
        audioPlayer = try? AVAudioPlayer(contentsOf: p)
        audioPlayer?.play()
    }

    private func exportPNG() {
        guard let d = data else { return }
        let renderer = ImageRenderer(content: reportCard(d))
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            statusMsg = "图片渲染失败，请重试"
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ShadowingTalk_跟读战报_\(Dates.ymd(Dates.today())).png"
        panel.allowedFileTypes = ["png"]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try png.write(to: url)
                statusMsg = "已保存战报图片：\(url.path)"
            } catch {
                statusMsg = "保存失败：\(error.localizedDescription)"
            }
        }
    }

    private func exportDrillPackage(_ s: PracticeSession) {
        guard let cur = s.curSentence else { return }
        // 以当前句起往后最多 30 句作为练习片段
        let startIdx = s.P.s
        let slice = s.sentences.dropFirst(startIdx).prefix(30)
        let items: [[String: Any]] = slice.map { ["startMs": $0.startMs, "endMs": $0.endMs, "text": $0.text, "zh": $0.zh] }
        _ = cur
        exportingAudio = true
        statusMsg = "正在拼接原句与跟读留白音频（原句 + 1.3 倍时长留白）…"
        Task {
            defer { exportingAudio = false }
            do {
                let res = try await APIClient.shared.exportDrill(app.localEngine.baseURL.isEmpty ? app.baseURL : app.localEngine.baseURL, vid: s.course.id, items: items)
                statusMsg = "已导出练习音频与字幕：\n\(res.m4a)\n\(res.srt)"
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: res.m4a)])
            } catch {
                statusMsg = "导出失败：\(error.localizedDescription)（请确认当前使用本机独立引擎且音频已下载）"
            }
        }
    }
}
