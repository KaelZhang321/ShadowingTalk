import SwiftUI
import AppKit

/// 多格式材料导入：TXT/MD/EPUB/SRT/VTT/本地音视频 → 本机引擎 TTS 拼轨或音轨提取 + 字幕对齐。
struct MaterialImportView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var kind = "text" // text / epub / srt / media
    @State private var title = ""
    @State private var textContent = ""
    @State private var voice = "Samantha"
    @State private var rate = 150.0
    @State private var fileURL: URL? = nil
    @State private var srtURL: URL? = nil
    @State private var srtPreviewName = ""
    @State private var localError = ""
    @State private var submitted = false
    @State private var wasRunning = false

    private let voices = [
        ("Samantha", "Samantha（美式女声 · 推荐）"),
        ("Alex", "Alex（美式男声）"),
        ("Fred", "Fred（美式清晰）"),
        ("Daniel", "Daniel（英式男声）"),
        ("Karen", "Karen（澳式女声）"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("导入学习材料").font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("文本/电子书自动合成离线朗读音频（精确逐句计时）；字幕与本地音视频直接转成完整跟读课。导入后会同步进入书架，电视端也能学。")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .toyOutline(Theme.textSecondary, fontSize: 12)
                    .disabled(app.importModel.isRunning && kind != "")
            }
            .padding(20).background(Color.white)
            Divider().overlay(Theme.borderGray)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("材料类型", selection: $kind) {
                        Text("粘贴英文文本").tag("text")
                        Text("TXT / MD 文件").tag("txt")
                        Text("EPUB 电子书").tag("epub")
                        Text("SRT / VTT 字幕").tag("srt")
                        Text("本地音视频").tag("media")
                    }
                    .pickerStyle(.segmented)
                    .disabled(app.importModel.isRunning)

                    SurfaceCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                Text("课程标题").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.heading)
                                TextField("留空则自动取文件名或首句", text: $title).textFieldStyle(.roundedBorder)
                            }

                            if kind == "text" {
                                Text("粘贴英文文章、演讲稿或字幕文本（直接粘贴 SRT 内容也会自动识别时间轴）：")
                                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                TextEditor(text: $textContent)
                                    .font(.system(size: 13))
                                    .frame(minHeight: 170)
                                    .padding(6)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.warmCardBg))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.warmCardStroke, lineWidth: 1))
                                Text("已输入 \(textContent.count) 字符").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                            } else {
                                filePickerRow
                                if kind == "media" {
                                    HStack(spacing: 10) {
                                        Button("附带同集 SRT 字幕（可选）") { pickSRT() }
                                            .toyOutline(Theme.primaryBlueDark, fontSize: 12)
                                            .disabled(app.importModel.isRunning)
                                        Text(srtURL?.lastPathComponent ?? "未附带字幕：将优先用本机 Whisper，再回退 macOS 语音识别")
                                            .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                                    }
                                }
                            }

                            if kind != "media" {
                                HStack(spacing: 14) {
                                    Text("朗读音色").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textPrimary)
                                    Picker("", selection: $voice) {
                                        ForEach(voices, id: \.0) { v in Text(v.1).tag(v.0) }
                                    }.frame(width: 250)
                                    Text(String(format: "语速 %.0f wpm", rate)).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                    Slider(value: $rate, in: 100...200, step: 5).frame(width: 140)
                                }
                            } else {
                                HStack(spacing: 10) {
                                    Text("导入 MP4 / MOV / M4V 本地视频（支持大文件、HEVC 画面与自动生成全课语法精讲）：")
                                        .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                                    Spacer(minLength: 0)
                                    Button("使用新版「上传本地视频」") {
                                        dismiss()
                                        app.showLocalVideoUploadSheet = true
                                    }
                                    .toyOutline(Theme.brandGreenDark, fontSize: 11.5)
                                }
                            }
                        }
                    }

                    if !localError.isEmpty || !app.importModel.errorMessage.isEmpty {
                        Text(localError.isEmpty ? app.importModel.errorMessage : localError)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.red)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.red.opacity(0.08)))
                    }

                    if submitted || app.importModel.isRunning {
                        SurfaceCard(padding: 16) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(app.importModel.stageTitle.isEmpty ? "准备中…" : app.importModel.stageTitle)
                                        .font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.heading)
                                    Spacer()
                                    Text("\(Int(app.importModel.progress * 100))%").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                                    if app.importModel.isRunning {
                                        Button("取消等待") { app.importModel.cancelImport() }
                                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.red)
                                    }
                                }
                                ProgressView(value: app.importModel.progress)
                                Text(app.importModel.message).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).textSelection(.enabled)
                            }
                        }
                    }

                    HStack {
                        Button(startButtonTitle) { submit() }
                            .toyPrimary(Theme.brandGreen, fontSize: 14)
                            .disabled(app.importModel.isRunning)
                            .opacity(app.importModel.isRunning ? 0.55 : 1)
                        Spacer()
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 760, height: 650)
        .background(Theme.warmCardBg.opacity(0.4))
        .onChange(of: app.importModel.isRunning) { running in
            if wasRunning && !running && !app.importModel.lastDoneVideoId.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { dismiss() }
            }
            wasRunning = running
        }
    }

    private var startButtonTitle: String {
        switch kind {
        case "text": return "合成语音并开始学习"
        case "txt": return "导入 TXT 并合成朗读课"
        case "epub": return "解析电子书并生成课程"
        case "srt": return "按字幕时间轴生成朗读课"
        default: return "提取音轨并生成听说课"
        }
    }

    private var filePickerRow: some View {
        HStack(spacing: 10) {
            Button(pickButtonTitle) { pickMainFile() }
                .toyOutline(Theme.primaryBlueDark, fontSize: 12)
                .disabled(app.importModel.isRunning)
            Text(fileURL?.lastPathComponent ?? "尚未选择文件").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
        }
    }

    private var pickButtonTitle: String {
        switch kind {
        case "txt": return "选择 TXT / MD"
        case "epub": return "选择 EPUB"
        case "srt": return "选择 SRT / VTT"
        default: return "选择音视频"
        }
    }

    private func allowedExts() -> [String] {
        switch kind {
        case "txt": return ["txt", "md", "text"]
        case "epub": return ["epub"]
        case "srt": return ["srt", "vtt"]
        default: return ["mp3", "m4a", "wav", "aiff", "mp4", "mov", "m4v", "aac"]
        }
    }

    private func pickMainFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedFileTypes = allowedExts()
        guard panel.runModal() == .OK, let u = panel.url else { return }
        fileURL = u
        if title.isEmpty { title = u.deletingPathExtension().lastPathComponent }
        if kind == "srt", let raw = try? String(contentsOf: u, encoding: .utf8) ?? String(contentsOfFile: u.path, encoding: .isoLatin1) {
            srtPreviewName = u.lastPathComponent
            // 同目录同名视频存在时自动提示可切换本地音视频
            localError = ""
            _ = raw
        }
    }

    private func pickSRT() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedFileTypes = ["srt", "vtt"]
        if panel.runModal() == .OK { srtURL = panel.url }
    }

    private func submit() {
        localError = ""
        var payload: [String: Any] = [:]
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty { payload["title"] = cleanTitle }

        switch kind {
        case "text":
            let t = textContent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { localError = "请先粘贴要学习的英文文本"; return }
            payload["kind"] = "text"
            payload["text"] = t
        case "txt", "srt":
            guard let u = fileURL else { localError = "请先选择文件"; return }
            guard let raw = (try? String(contentsOf: u, encoding: .utf8)) ?? (try? String(contentsOf: u, encoding: .isoLatin1)) else {
                localError = "文件读取失败（编码不是 UTF-8 或纯文本）"; return
            }
            payload["kind"] = kind == "srt" ? "srt" : "text"
            payload["text"] = raw
        case "epub":
            guard let u = fileURL, let data = try? Data(contentsOf: u) else { localError = "请先选择 EPUB 文件"; return }
            guard data.count < 64_000_000 else { localError = "文件超过 64MB，请先用较小章节文件"; return }
            payload["kind"] = "epub"
            payload["fileBase64"] = data.base64EncodedString()
        default:
            guard let u = fileURL, let data = try? Data(contentsOf: u) else { localError = "请先选择音视频文件"; return }
            guard data.count < 65_000_000 else { localError = "当前文件超过 65MB，请先剪成单课片段（建议 15 分钟以内）再导入"; return }
            payload["kind"] = "media"
            payload["fileBase64"] = data.base64EncodedString()
            payload["fileName"] = u.lastPathComponent
            if let s = srtURL, let st = try? String(contentsOf: s, encoding: .utf8) {
                payload["srt"] = st
            } else if srtPreviewName.isEmpty == false, let sibling = siblingSRT(for: u) {
                payload["srtPath"] = sibling.path
            } else if let sibling = siblingSRT(for: u) {
                // 本地音视频自动发现同目录同名 .srt
                if let raw = try? String(contentsOf: sibling, encoding: .utf8) { payload["srt"] = raw }
            }
        }
        payload["voice"] = voice
        payload["rate"] = Int(rate)
        submitted = true
        app.importModel.startMaterial(payload: payload, app: app)
    }

    private func siblingSRT(for media: URL) -> URL? {
        let srt = media.deletingPathExtension().appendingPathExtension("srt")
        if FileManager.default.fileExists(atPath: srt.path) { return srt }
        let en = media.deletingPathExtension().appendingPathExtension("en.srt")
        return FileManager.default.fileExists(atPath: en.path) ? en : nil
    }
}
