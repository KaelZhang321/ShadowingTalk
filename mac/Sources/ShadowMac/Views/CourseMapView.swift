import SwiftUI
import AppKit
import ShadowCore

/// 课程思维导图 + 时间轴大纲：节点点击跳原句播放/跟读；支持本地秒出导图与 AI 结构化导图。
struct CourseMapView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let course: Video
    /// 若从正在进行的会话打开，可直接跳转到会话内下标而不重建会话
    var practiceSession: PracticeSession? = nil

    @State private var mode = 0 // 0 思维导图 / 1 时间轴大纲
    @State private var fullCourse: Video? = nil
    @State private var doc: MindMapDocument? = nil
    @State private var loadingAI = false
    @State private var statusMsg = ""
    @State private var zoom: CGFloat = 1.0
    @State private var outlineQuery = ""

    init(course: Video, practiceSession: PracticeSession? = nil) {
        self.course = course
        self.practiceSession = practiceSession
        let sents = course.sections.flatMap(\.sentences)
        let chs = course.chapters.map { CourseChapter(title: $0.title, startSec: $0.startSec, endSec: $0.endSec) }
        // 创建视图时即用本地规则秒出结构导图（零网络、零闪烁），AI 精编与全文补齐随后台更新
        _doc = State(initialValue: sents.isEmpty ? nil : MindMapBuilder.localDocument(
            videoId: course.id, title: course.title, chapters: chs, sentences: sents))
    }

    private var allSentences: [Sentence] {
        (fullCourse ?? course).sections.flatMap(\.sentences)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider().overlay(Theme.borderGray)
            if mode == 0 {
                mindMapBody
            } else {
                outlineBody
            }
        }
        .frame(minWidth: 920, minHeight: 640)
        .background(Theme.warmCardBg.opacity(0.5))
        .task {
            if let cached = app.loadMindMap(vid: course.id), cached.source == "ai" {
                doc = cached
            }
            let initialCount = course.sections.flatMap(\.sentences).count
            let full = await app.videoById(course.id) ?? course
            fullCourse = full
            let sents = full.sections.flatMap(\.sentences)
            if doc == nil || (sents.count > initialCount && doc?.source == "local") {
                doc = buildLocalDoc(course: full, sentences: sents)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("课程结构导图").font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.heading)
                Text(course.title).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            HStack(spacing: 0) {
                modeBtn(0, "思维导图", "point.3.connected.trianglepath.dotted")
                modeBtn(1, "时间轴大纲", "list.bullet.rectangle")
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.borderGray, lineWidth: 1))

            if mode == 0 {
                Button {
                    rebuildLocal()
                } label: { Label("本地导图", systemImage: "wand.and.stars") }
                    .toyOutline(Theme.brandGreenDark, fontSize: 12)
                    .help("不消耗 Token，按章节/高频词与代表原句即时生成结构导图")
                Button {
                    generateAI()
                } label: {
                    Label(loadingAI ? "AI 梳理中…" : "AI 精编导图", systemImage: "sparkles")
                }
                .toyPrimary(Theme.violet, fontSize: 12)
                .disabled(loadingAI)
            }

            Button {
                exportMarkdownOutline()
            } label: { Label("导出大纲", systemImage: "square.and.arrow.up") }
                .toyOutline(Theme.primaryBlueDark, fontSize: 12)

            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    .frame(width: 30, height: 30).background(Circle().fill(Color.white))
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Color.white)
    }

    private func modeBtn(_ tag: Int, _ title: String, _ icon: String) -> some View {
        Button { mode = tag } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(mode == tag ? Theme.brandGreenDark : Theme.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(mode == tag ? Theme.greenTint : Color.clear))
        }.buttonStyle(.plain)
    }

    private func buildLocalDoc(course: Video, sentences: [Sentence]) -> MindMapDocument {
        let chs = course.chapters.map { CourseChapter(title: $0.title, startSec: $0.startSec, endSec: $0.endSec) }
        return MindMapBuilder.localDocument(videoId: course.id, title: course.title, chapters: chs, sentences: sentences)
    }

    private func rebuildLocal() {
        let sents = allSentences
        guard !sents.isEmpty else { statusMsg = "本课暂无字幕句子"; return }
        doc = buildLocalDoc(course: fullCourse ?? course, sentences: sents)
        statusMsg = "已生成本地结构导图（点击任意节点跳到对应时间码原句）"
        app.saveMindMap(doc!)
    }

    private func generateAI() {
        let sents = allSentences
        guard !sents.isEmpty else { statusMsg = "本课暂无字幕句子，无法生成 AI 导图"; return }
        loadingAI = true
        statusMsg = "AI 正在梳理课程主线与分支…（节点仍严格绑定真实句子时间码）"
        let c = fullCourse ?? course
        Task {
            defer { loadingAI = false }
            do {
                let r = try await APIClient.shared.ai(
                    app.baseURL, kind: "custom",
                    prompt: MindMapBuilder.llmPrompt(title: c.title, sentences: sents),
                    systemPrompt: "你是英语课程结构分析师。严格只输出用户要求的 JSON（含 title 与 branches 树，节点带 sentenceIndex 整数下标），不要输出其他文字。",
                    maxTokens: 3000)
                if let text = r.text, let parsed = MindMapBuilder.parseLLM(text: text, videoId: c.id, title: c.title, sentences: sents) {
                    doc = parsed
                    app.saveMindMap(parsed)
                    statusMsg = "AI 导图已生成并缓存 · 下次打开免 Token"
                } else {
                    statusMsg = "AI 返回结构不完整，已保留本地导图（可重试或点「本地导图」）"
                }
            } catch {
                statusMsg = "AI 生成失败（\(error.localizedDescription)），已保留本地导图"
            }
        }
    }

    // MARK: - 导图视图

    private func depthColor(_ depth: Int) -> Color {
        switch depth {
        case 0: return Theme.brandGreenDark
        case 1: return Theme.brandGreen
        case 2: return Theme.primaryBlue
        default: return Theme.violet
        }
    }

    private var mindMapBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "hand.tap.fill").foregroundStyle(Theme.brandGreen)
                Text("点击节点跳原句播放跟读 · 贝塞尔连线横向展开").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                if let d = doc {
                    BrandBadge(text: d.source == "ai" ? "AI 精编" : "本地结构", color: d.source == "ai" ? Theme.violet : Theme.brandGreen)
                }
                Spacer()
                if !statusMsg.isEmpty { Text(statusMsg).font(.system(size: 11.5)).foregroundStyle(Theme.brandGreenDark).lineLimit(1) }
                HStack(spacing: 6) {
                    Image(systemName: "minus.magnifyingglass").foregroundStyle(Theme.textSecondary)
                    Slider(value: $zoom, in: 0.7...1.35).frame(width: 100)
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(Color.white)

            if let root = doc?.root {
                let layout = MindMapBuilder.layout(root: root)
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        // 连线层
                        Canvas { ctx, _ in
                            let nodesByID = Dictionary(uniqueKeysWithValues: layout.nodes.map { ($0.id, $0) })
                            for node in layout.nodes {
                                guard let parent = findParent(of: node.id, in: root) ?? nil, let pn = nodesByID[parent.id] else { continue }
                                let startX = (pn.x + pn.w) * zoom
                                let startY = pn.midY * zoom
                                let endX = node.x * zoom
                                let endY = node.midY * zoom
                                var path = Path()
                                path.move(to: CGPoint(x: startX, y: startY))
                                let mid = (startX + endX) / 2
                                path.addCurve(to: CGPoint(x: endX, y: endY),
                                              control1: CGPoint(x: mid, y: startY), control2: CGPoint(x: mid, y: endY))
                                ctx.stroke(path, with: .color(depthColor(node.depth).opacity(0.35)), lineWidth: max(1.2, 3.0 - Double(node.depth) * 0.6))
                            }
                        }
                        .frame(width: layout.width * zoom + 60, height: layout.height * zoom + 60)

                        // 节点卡片层
                        ForEach(layout.nodes) { item in
                            mindNodeCard(item)
                                .position(x: (item.x + item.w / 2) * zoom, y: (item.y + item.h / 2) * zoom)
                        }
                    }
                    .frame(width: layout.width * zoom + 80, height: layout.height * zoom + 80, alignment: .topLeading)
                    .padding(20)
                }
                .background(
                    LinearGradient(colors: [Color.white, Theme.greenTint.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            } else {
                Spacer()
                Text("正在准备导图…").font(.title3).foregroundStyle(Theme.textSecondary).frame(maxWidth: .infinity)
                Spacer()
            }
        }
    }

    private func findParent(of childID: String, in node: MindMapNode) -> MindMapNode? {
        for c in node.children {
            if c.id == childID { return node }
            if let f = findParent(of: childID, in: c) { return f }
        }
        return nil
    }

    private func mindNodeCard(_ item: MindMapPlacedNode) -> some View {
        let n = item.node
        let color = depthColor(item.depth)
        let isRoot = item.depth == 0
        return Button {
            jumpToNode(n)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if n.startMs > 0 || n.sentenceIndex >= 0 {
                        Text(n.timeRangeLabel.isEmpty ? "时间码" : n.timeRangeLabel)
                            .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(isRoot ? Color.white.opacity(0.85) : color)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(isRoot ? Color.white.opacity(0.16) : color.opacity(0.12)))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.circle.fill").font(.system(size: 11)).foregroundStyle(isRoot ? Color.white.opacity(0.85) : color)
                }
                Text(n.title)
                    .font(.system(size: isRoot ? 14 : 12, weight: isRoot ? .heavy : .bold))
                    .foregroundStyle(isRoot ? Color.white : Theme.heading)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if !n.summary.isEmpty && item.depth <= 2 {
                    Text(n.summary)
                        .font(.system(size: 10)).foregroundStyle(isRoot ? Color.white.opacity(0.8) : Theme.textSecondary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(width: 236 * zoom, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isRoot ? Theme.brandGreenDark : Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isRoot ? Theme.brandGreenDark : color.opacity(0.28), lineWidth: 1.2))
            .shadow(color: Color.black.opacity(0.06), radius: 6, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .help(n.summary.isEmpty ? "点击跳转到原句播放跟读" : "\(n.summary)\n点击跳转到原句播放跟读")
    }

    private func jumpToNode(_ n: MindMapNode) {
        if n.sentenceIndex < 0 && n.startMs <= 0 { return }
        // 若当前正在本课练习会话中且句子列表一致，直接跳会话内下标播放原句，体验最顺滑
        if let s = practiceSession, s.course.id == course.id {
            let targetIdx: Int = {
                if n.sentenceIndex >= 0, n.sentenceIndex < s.sentences.count,
                   abs(s.sentences[n.sentenceIndex].startMs - n.startMs) < 3000 {
                    return n.sentenceIndex
                }
                return s.sentences.indices.min(by: { abs(s.sentences[$0].startMs - n.startMs) < abs(s.sentences[$1].startMs - n.startMs) }) ?? 0
            }()
            guard !s.sentences.isEmpty else { return }
            s.playFromTranscript(min(targetIdx, s.sentences.count - 1))
            app.showToast("已跳到 \(Fmt.fmtMs(n.startMs)) 播放本节点原句")
            return
        }
        let targetMs = n.startMs
        Task {
            await app.jumpToCourseSentence(vid: course.id, startMs: targetMs, endMs: n.endMs)
            dismiss()
        }
    }

    // MARK: - 时间轴大纲

    private var outlineBody: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
                    TextField("搜索大纲句子或中文…", text: $outlineQuery).textFieldStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.borderGray, lineWidth: 1))
                .frame(maxWidth: 320)
                Spacer()
                Text("共 \(allSentences.count) 句 · 点击任意句跳转").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            .padding(16)
            .background(Color.white)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                    let c = fullCourse ?? course
                    ForEach(c.sections, id: \.id) { sec in
                        let matched = sec.sentences.filter { s in
                            outlineQuery.isEmpty || s.text.localizedCaseInsensitiveContains(outlineQuery) || s.zh.localizedCaseInsensitiveContains(outlineQuery)
                        }
                        if !matched.isEmpty {
                            Section {
                                ForEach(matched) { s in
                                    outlineRow(s)
                                }
                            } header: {
                                HStack {
                                    Text("第 \(sec.n) 节 · \(Fmt.fmtMs(sec.startMs)) – \(Fmt.fmtMs(sec.endMs))")
                                        .font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.heading)
                                    Spacer()
                                    Text("\(sec.sentenceCount) 句").font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.greenTint))
                            }
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 20)
            }
        }
    }

    @ViewBuilder
    private func outlineRow(_ s: Sentence) -> some View {
        Button {
            if let ps = practiceSession, ps.course.id == course.id, !ps.sentences.isEmpty {
                ps.playFromTranscript(min(max(0, sentenceGlobalIndex(s)), ps.sentences.count - 1))
            } else {
                Task {
                    await app.jumpToCourseSentence(vid: course.id, startMs: s.startMs, endMs: s.endMs)
                    dismiss()
                }
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(Fmt.fmtMs(s.startMs))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.brandGreenDark)
                    .frame(width: 56, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.text).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !s.zh.isEmpty { Text(s.zh).font(.system(size: 12)).foregroundStyle(Theme.textSecondary) }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle").foregroundStyle(Theme.brandGreen)
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.borderGray.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func sentenceGlobalIndex(_ target: Sentence) -> Int {
        guard let ps = practiceSession else { return 0 }
        return ps.sentences.firstIndex(where: { $0.startMs == target.startMs }) ?? 0
    }

    private func exportMarkdownOutline() {
        let c = fullCourse ?? course
        var lines = ["# \(c.title) 跟读时间轴大纲", ""]
        for sec in c.sections {
            lines.append("## 第 \(sec.n) 节（\(Fmt.fmtMs(sec.startMs)) – \(Fmt.fmtMs(sec.endMs))）")
            for s in sec.sentences {
                lines.append("- [\(Fmt.fmtMs(s.startMs))] \(s.text)\(s.zh.isEmpty ? "" : " — \(s.zh)")")
            }
            lines.append("")
        }
        let text = lines.joined(separator: "\n")
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(c.title.prefix(28))_大纲.md"
        panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            try? text.data(using: .utf8)?.write(to: url)
            statusMsg = "已导出 Markdown 大纲到 \(url.lastPathComponent)"
        }
    }
}
