import SwiftUI
import AppKit

struct ImportLinkView: View {
    @EnvironmentObject var app: AppState

    private var model: CustomImportModel { app.importModel }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("添加自定义链接学习").font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("支持 YouTube、哔哩哔哩链接（也支持 BV 号 / YouTube ID）· 全程由本机内置引擎处理，无需连接任何外部服务器")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("关闭") { model.closeSheet() }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textSecondary)
            }

            HStack(spacing: 8) {
                TextField("粘贴 YouTube 或 B站视频链接…", text: Binding(get: { model.urlText }, set: { model.urlText = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, design: .monospaced))
                    .disabled(model.isRunning)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderGray))
                    .onSubmit { if !model.isRunning { model.start(url: model.urlText, app: app) } }

                Button("粘贴剪贴板") { pasteFromClipboard() }
                    .toyOutline(fontSize: 12).disabled(model.isRunning)
                if model.isRunning {
                    Button("取消任务") { model.cancelImport() }
                        .toyOutline(fontSize: 12)
                }
                Button(model.isRunning ? "导入中…" : "开始导入") { model.start(url: model.urlText, app: app) }
                    .toyPrimary(fontSize: 13).disabled(model.isRunning || model.urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            VStack(alignment: .leading, spacing: 7) {
                infoLine("link.badge.plus", "YouTube：自动拉取人工 CC / 自动字幕并做词级时间轴对齐与整句切分。需要本机网络可访问 YouTube（可在「设置 → 本机独立引擎」填代理）。")
                infoLine("tv.badge.wifi", "哔哩哔哩：国内直连。有英文字幕直接用；没有字幕时自动下载音频后调用 macOS 本机端侧语音识别生成字幕（首次请允许「语音识别」权限）。")
                infoLine("internaldrive", "导入后音频与字幕全部保存在本机、可离线学习；全部小节均带逐句字幕，并自动享受句尾波谷精剪（不会多出下一句首词）。关闭本窗口不会中断导入。")
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.skyLight.opacity(0.55)))

            if model.isRunning || !model.stageTitle.isEmpty || !model.errorMessage.isEmpty || !model.lastDoneMessage.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(model.stageTitle.isEmpty ? "准备中…" : model.stageTitle).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.heading)
                        Spacer()
                        Text("\(Int(model.progress * 100))%").font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(Theme.brandGreenDark)
                    }
                    ProgressView(value: min(1.0, max(0.0, model.progress)), total: 1.0)
                        .tint(model.errorMessage.isEmpty ? Theme.brandGreen : Theme.red)
                    if !model.message.isEmpty {
                        Text(model.message).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.errorMessage.isEmpty {
                        Text(model.errorMessage).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.red)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.07)))
                    } else if !model.lastDoneMessage.isEmpty {
                        Text(model.lastDoneMessage).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                    }
                    if !model.logLines.isEmpty {
                        ScrollViewReader { proxy in
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(model.logLines.enumerated()), id: \.offset) { idx, line in
                                        Text(line).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                                            .id(idx).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            .frame(height: 110)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.03)))
                            .onChange(of: model.logLines.count) { _ in
                                if !model.logLines.isEmpty { withAnimation { proxy.scrollTo(model.logLines.count - 1, anchor: .bottom) } }
                            }
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.borderGray))
            }

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(minWidth: 680, idealWidth: 720, minHeight: 430, idealHeight: 500)
        .background(ToyBackdrop())
    }

    private func infoLine(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brandGreenDark).frame(width: 16)
            Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.textPrimary.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pasteFromClipboard() {
        if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            model.urlText = s.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? s
        }
    }
}
