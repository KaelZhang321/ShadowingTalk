import SwiftUI
import ShadowCore

/// 全库例句搜索：跨课程/自定义课检索真实例句，支持原声试听与一键跳去跟读。
struct ExampleSearchView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = SegmentPlayer()

    @State private var query = ""
    @State private var scope = "all"
    @State private var results: [ExampleSearchHit] = []
    @State private var total = 0
    @State private var searching = false
    @State private var status = ""
    @State private var playingId: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("全库例句搜索").font(.system(size: 21, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("在所有课程与你导入的材料里找句型/生词真实用例，点一下直接听原句、跳去跟读")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("关闭") { dismiss() }.toyOutline(Theme.textSecondary, fontSize: 12)
            }
            .padding(20).background(Color.white)

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.brandGreen)
                    TextField("输入英文单词、短语或句型（如 give it a shot）", text: $query)
                        .textFieldStyle(.plain)
                        .onSubmit { runSearch() }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 11).fill(Theme.warmCardBg))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.warmCardStroke, lineWidth: 1))

                Picker("", selection: $scope) {
                    Text("全部课程").tag("all")
                    Text("我的导入").tag("custom")
                }.pickerStyle(.segmented).frame(width: 180)

                Button(searching ? "搜索中…" : "搜索") { runSearch() }
                    .toyPrimary(Theme.brandGreen, fontSize: 13)
                    .disabled(searching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16).background(Color.white)

            if !status.isEmpty {
                Text(status).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 20).padding(.bottom, 8)
            }

            Divider().overlay(Theme.borderGray)
            if results.isEmpty && !searching {
                VStack(spacing: 16) {
                    Spacer(minLength: 18)
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 34)).foregroundStyle(Theme.brandGreen)
                    Text("搜一个表达，找到它在真实课程里的所有用法")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.heading)
                    Text("试试下面的高频句型（点击立即搜索），或输入你自己的生词/短语")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    FlowLayout(spacing: 10, rowSpacing: 10, alignment: .center) {
                        ForEach(["look forward to", "give it a shot", "make a difference", "on the other hand", "keep in mind", "it depends"], id: \.self) { s in
                            Button {
                                query = s
                                runSearch()
                            } label: {
                                Text(s).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                            }
                            .toyOutline(Theme.brandGreenDark, fontSize: 12.5)
                        }
                    }
                    .frame(maxWidth: 560)
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(results) { hit in
                        SurfaceCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    BrandBadge(text: hit.custom ? "我的导入" : (hit.level.isEmpty ? "课程" : hit.level), color: hit.custom ? Theme.violet : Theme.brandGreen)
                                    Text(hit.courseTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                                    Text("第 \(hit.sectionN) 节 · \(Fmt.fmtMs(hit.startMs))")
                                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                                    Spacer()
                                    Button {
                                        toggleAudio(hit)
                                    } label: {
                                        Label(playingId == hit.id ? "停止" : "原声试听",
                                              systemImage: playingId == hit.id ? "stop.circle.fill" : "play.circle.fill")
                                            .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                                    }.buttonStyle(.plain)

                                    Button {
                                        dismiss()
                                        Task { await app.jumpToCourseSentence(vid: hit.vid, startMs: hit.startMs, endMs: hit.endMs) }
                                    } label: {
                                        Label("跳去跟读", systemImage: "arrow.right.circle.fill")
                                            .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                                    }.buttonStyle(.plain)
                                }
                                Text(highlighted(hit.text))
                                    .font(.system(size: 15, weight: .semibold))
                                if !hit.zh.isEmpty {
                                    Text(hit.zh).font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                    }
                }.padding(20)
            }
        }
        .frame(width: 860, height: 640)
        .background(Theme.warmCardBg.opacity(0.4))
        .onDisappear { player.stop() }
    }

    private func highlighted(_ text: String) -> AttributedString {
        var attr = AttributedString(text)
        for token in query.split(separator: " ") where token.count >= 2 {
            let t = String(token)
            let ns = text as NSString
            var searchRange = NSRange(location: 0, length: ns.length)
            while true {
                let r = ns.range(of: t, options: .caseInsensitive, range: searchRange)
                if r.location == NSNotFound { break }
                if let rr = Range(r, in: text), let ar = Range(rr, in: attr) {
                    attr[ar].foregroundColor = Theme.brandGreenDark
                    attr[ar].backgroundColor = Color(hex: 0xFFF3C4)
                }
                searchRange = NSRange(location: r.location + r.length, length: ns.length - (r.location + r.length))
            }
        }
        return attr
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searching = true
        status = "正在检索课程字幕…"
        Task {
            defer { searching = false }
            do {
                let searchBase = (app.engineMode == "local" && !app.localEngine.baseURL.isEmpty) ? app.localEngine.baseURL : app.baseURL
                let res = try await APIClient.shared.searchExamples(searchBase, query: q, scope: scope, limit: 120)
                results = res.items
                total = res.total
                status = res.total > results.count ? "共命中 \(res.total) 句，显示前 \(results.count) 句" : "共找到 \(res.total) 条例句"
            } catch {
                status = "搜索失败：\(error.localizedDescription)"
            }
        }
    }

    private func toggleAudio(_ hit: ExampleSearchHit) {
        if playingId == hit.id {
            player.stop(); playingId = nil
            return
        }
        let base = hit.vid.hasPrefix("imp_") && !app.localEngine.baseURL.isEmpty ? app.localEngine.baseURL : app.baseURL
        if LocalEngine.isNativeMode(base) {
            playingId = hit.id
            Task {
                do {
                    let info = try await APIClient.shared.stream(base, hit.vid)
                    guard let url = app.audioProxyURL(info.resolvedURLPath) else { return }
                    await MainActor.run {
                        player.prepareAndPlay(url: url, startMs: hit.startMs, endMs: hit.endMs, speed: 1.0) {
                            playingId = nil
                        }
                    }
                } catch {
                    await MainActor.run {
                        playingId = nil
                        app.showToast("试听失败：\(error.localizedDescription)")
                    }
                }
            }
            return
        }
        guard let url = URL(string: APIClient.shared.normalizeBase(base) + "/api/audio/\(hit.vid)") else { return }
        playingId = hit.id
        player.prepareAndPlay(url: url, startMs: hit.startMs, endMs: hit.endMs, speed: 1.0) {}
    }
}
