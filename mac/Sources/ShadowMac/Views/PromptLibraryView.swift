import SwiftUI
import AppKit
import ShadowCore

/// Prompt 自定义功能库：卡片增删改/排序/重置、占位符说明与真实 LLM 试跑。
struct PromptLibraryView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedId: String? = nil
    @State private var isNew = false
    @State private var title = ""
    @State private var detail = ""
    @State private var promptBody = ""
    @State private var testSentence = ""
    @State private var testOutput = ""
    @State private var testRunning = false
    @State private var statusMsg = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Prompt 功能卡片库").font(.system(size: 21, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("把常用追问做成一键卡片：支持 {{sentence}} 占位符；不填则自动附在当前句后。卡片保存在本机，Key 不写入卡片。")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("完成") { dismiss() }.toyPrimary(Theme.brandGreen, fontSize: 13)
            }
            .padding(20)
            .background(Color.white)
            Divider().overlay(Theme.borderGray)

            HSplitView {
                leftList.frame(minWidth: 270, idealWidth: 290, maxWidth: 320)
                editor.frame(minWidth: 500)
            }
        }
        .frame(width: 960, height: 640)
        .onAppear {
            if selectedId == nil, let first = app.promptLibrary.items.first { select(first) }
            if testSentence.isEmpty, let s = app.activePractice?.curSentence { testSentence = s.text }
        }
    }

    private var leftList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("卡片（\(app.promptLibrary.items.count)）").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Button { startNew() } label: { Label("新建", systemImage: "plus") }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
            }
            .padding(12)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(app.promptLibrary.items.enumerated()), id: \.element.id) { idx, item in
                        let sel = !isNew && selectedId == item.id
                        HStack(spacing: 6) {
                            Button { select(item) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 5) {
                                        Text(item.title).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Theme.heading).lineLimit(1)
                                        if item.builtin {
                                            Text("内置").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                                                .padding(.horizontal, 4).padding(.vertical, 1).background(Capsule().fill(Theme.greenTint))
                                        }
                                    }
                                    Text(item.detail).font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                            VStack(spacing: 3) {
                                Button { move(item, delta: -1) } label: { Image(systemName: "chevron.up").font(.system(size: 9)) }
                                    .buttonStyle(.plain).disabled(idx == 0).opacity(idx == 0 ? 0.3 : 1)
                                Button { move(item, delta: 1) } label: { Image(systemName: "chevron.down").font(.system(size: 9)) }
                                    .buttonStyle(.plain).disabled(idx >= app.promptLibrary.items.count - 1).opacity(idx >= app.promptLibrary.items.count - 1 ? 0.3 : 1)
                            }
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(sel ? Theme.greenTint : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(sel ? Theme.brandGreen.opacity(0.4) : Theme.borderGray.opacity(0.6), lineWidth: 1))
                    }
                }.padding(.horizontal, 10)
            }
            Button {
                app.promptLibrary.resetToDefaults()
                app.savePromptLibraryNow()
                if let f = app.promptLibrary.items.first { select(f) }
                statusMsg = "已恢复 5 张内置默认卡片"
            } label: { Label("恢复默认内置卡片", systemImage: "arrow.counterclockwise") }
                .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                .padding(10)
        }
        .background(Color.white)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isNew ? "新建功能卡片" : "编辑功能卡片").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.heading)
                Spacer()
                if !isNew {
                    let curBuiltin = app.promptLibrary.items.first(where: { $0.id == selectedId })?.builtin ?? false
                    if curBuiltin {
                        Text("内置卡片可修改，点下方「恢复默认」还原")
                            .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                    } else {
                        Button {
                            app.promptLibrary.remove(id: selectedId ?? "")
                            app.savePromptLibraryNow()
                            if let f = app.promptLibrary.items.first { select(f) } else { startNew() }
                        } label: { Label("删除卡片", systemImage: "trash") }
                            .toyOutline(Theme.red, fontSize: 12)
                    }
                }
            }

            TextField("卡片名称（如：职场语气润色）", text: $title).textFieldStyle(.roundedBorder)
            TextField("一句话说明用途", text: $detail).textFieldStyle(.roundedBorder)
            Text("提示词内容").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
            TextEditor(text: $promptBody)
                .font(.system(size: 13))
                .frame(minHeight: 115)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.warmCardBg))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.warmCardStroke, lineWidth: 1))

            HStack(spacing: 10) {
                Button("保存卡片") { saveCard() }.toyPrimary(Theme.brandGreen, fontSize: 13)
                if !statusMsg.isEmpty { Text(statusMsg).font(.system(size: 11.5)).foregroundStyle(Theme.brandGreenDark) }
                Spacer()
            }

            Divider().padding(.vertical, 2)

            Text("试跑验证（真实调用当前配置的 LLM，不写入卡片库）").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
            TextField("输入测试英文句（可从当前练习句自动带入）", text: $testSentence).textFieldStyle(.roundedBorder)
            HStack {
                Button(testRunning ? "生成中…" : "用此句试跑卡片") { runTest() }
                    .toyPrimary(Theme.violet, fontSize: 12)
                    .disabled(testRunning || testSentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(testSentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                if testRunning { ProgressView().controlSize(.small) }
                Spacer()
                if !testOutput.isEmpty {
                    Button("复制结果") { copyText(testOutput); statusMsg = "已复制试跑结果" }
                        .buttonStyle(.plain).font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }
            }
            if !testOutput.isEmpty {
                ScrollView {
                    Text(testOutput).font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderGray, lineWidth: 1))
                .frame(maxHeight: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.warmCardBg.opacity(0.45))
    }

    private func select(_ item: PromptFeature) {
        isNew = false
        selectedId = item.id
        title = item.title
        detail = item.detail
        promptBody = item.prompt
    }

    private func startNew() {
        isNew = true
        selectedId = nil
        title = "我的新卡片"
        detail = "一句话说明它的用途"
        promptBody = "请围绕这句给出 3 个地道表达，并附中文解释：{{sentence}}"
    }

    private func move(_ item: PromptFeature, delta: Int) {
        _ = app.promptLibrary.move(id: item.id, by: delta)
        app.savePromptLibraryNow()
    }

    private func saveCard() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = promptBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !b.isEmpty else { statusMsg = "名称与提示词内容不能为空"; return }
        if isNew || selectedId == nil {
            if let added = app.promptLibrary.add(title: t, detail: detail, prompt: b) {
                app.savePromptLibraryNow()
                select(added)
                statusMsg = "已保存新卡片，练习页「对话 → Prompt 卡片」可直接一键运行"
            } else {
                statusMsg = "保存失败，请检查内容"
            }
        } else if let id = selectedId, app.promptLibrary.update(id: id, title: t, detail: detail, prompt: b) {
            app.savePromptLibraryNow()
            statusMsg = "卡片已保存"
        }
    }

    private func runTest() {
        let fake = PromptFeature(id: selectedId ?? "draft", title: title, detail: detail, prompt: promptBody, builtin: false)
        let rendered = PromptLibrary.renderPrompt(feature: fake, sentence: testSentence, zh: "", context: [])
        testRunning = true
        testOutput = ""
        Task {
            defer { testRunning = false }
            do {
                let r = try await APIClient.shared.ai(app.baseURL, kind: "custom", prompt: rendered,
                                                     systemPrompt: "你是英语私教，按用户要求直接给出清晰实用的排版内容。", maxTokens: 1000)
                testOutput = (r.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                testOutput = "调用失败：\(error.localizedDescription)"
            }
        }
    }

    private func copyText(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// 练习页右栏「对话」中的 Prompt 卡片子面板：一键对当前句运行卡片并展示结果。
struct PromptRunnerInlinePanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("点卡片立即作用于当前句").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { app.showPromptLibrarySheet = true } label: {
                    Label("管理卡片", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }.buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(app.promptLibrary.items) { f in
                        Button {
                            session.runPromptFeature(f)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.title).font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(session.activePromptTitle == f.title ? Color.white : Theme.heading)
                                Text(f.detail).font(.system(size: 10))
                                    .foregroundStyle(session.activePromptTitle == f.title ? Color.white.opacity(0.85) : Theme.textSecondary)
                            }
                            .padding(.horizontal, 11).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 11).fill(session.activePromptTitle == f.title ? Theme.brandGreen : Theme.greenTint.opacity(0.7)))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.brandGreen.opacity(0.25), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(session.promptLoading)
                    }
                }
            }

            if session.promptLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在用「\(session.activePromptTitle)」分析当前句…").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }.padding(12)
            }

            if !session.promptOutput.isEmpty {
                HStack {
                    Text(session.activePromptTitle).font(.system(size: 12.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.promptOutput, forType: .string)
                        app.showToast("已复制 Prompt 结果")
                    } label: { Label("复制", systemImage: "doc.on.doc") }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }
                ScrollView {
                    Text(session.promptOutput)
                        .font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.warmCardBg))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.warmCardStroke, lineWidth: 1))
                .frame(maxHeight: .infinity)
            } else if !session.promptLoading {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack").font(.system(size: 34)).foregroundStyle(Theme.brandGreen.opacity(0.5))
                    Text("选上方一张卡片，把这句话玩透").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    Text("也可以点右上角「管理卡片」添加你自己的专属 Prompt").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                }.frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
