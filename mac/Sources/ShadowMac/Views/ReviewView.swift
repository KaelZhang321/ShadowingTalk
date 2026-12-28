import SwiftUI
import ShadowCore

struct ReviewView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var player = SegmentPlayer()
    @State private var showUpcoming = false
    @State private var proxyCache: [String: String] = [:]
    @State private var playingKey: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("明日复习队列").font(.system(size: 26, weight: .bold))
                    Text("间隔节奏：1 → 3 → 7 → 15 天；连续记住 4 轮掌握移出，「忘了」回退一档今天再听。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("同时显示未到期条目", isOn: $showUpcoming).toggleStyle(.switch)
            }
            .padding(.horizontal, 26).padding(.top, 22)

            let today = Dates.today()
            let items = showUpcoming ? app.review.all : app.review.due(today)

            if items.isEmpty {
                EmptyStateView(icon: "calendar.badge.checkmark",
                               title: showUpcoming ? "复习队列是空的" : "今天没有到期的复习句块",
                               subtitle: "在跟读主屏点「加入明日复习」，明天就会以原声带读的形式出现在这里",
                               primaryTitle: "去语料册练一节", primaryAction: { app.selection = .shelf })
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(items.enumerated()), id: \.element.text) { _, it in
                            reviewCard(it, today: today)
                        }
                    }.padding(.horizontal, 26).padding(.bottom, 26)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { player.stop() }
    }

    private func reviewCard(_ it: ReviewItem, today: Int) -> some View {
        let due = it.dueDay <= today
        let label = app.review.label(it.text, today: today)
        return SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    BrandBadge(text: label, color: due ? Theme.orange : .secondary)
                    BrandBadge(text: "记忆档位 \(it.stage)/4", color: Theme.teal)
                    Spacer()
                    Button {
                        player.stop()
                        app.review.remove(it.text)
                        app.notifyStudyChange()
                    } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("从复习队列删除")
                }
                Text(it.text).font(.title3.weight(.medium)).textSelection(.enabled)
                HStack(spacing: 10) {
                    Button {
                        Task { await playOriginal(it) }
                    } label: {
                        Label(playingKey == it.text && player.isPlaying ? "停止播放" : "原声带读",
                              systemImage: playingKey == it.text && player.isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    }.buttonStyle(.bordered)

                    Spacer()
                    Button("忘了 · 今天再听") {
                        app.review.markAgain(it.text, today: today)
                        app.notifyStudyChange()
                        app.showToast("已回退一档，今天会再次提醒")
                    }.buttonStyle(.bordered)

                    Button("记住了") {
                        let mastered = app.review.markDone(it.text, today: today)
                        app.notifyStudyChange()
                        app.showToast(mastered ? "已掌握并移出队列 🎉".replacingOccurrences(of: " 🎉", with: "") : "已推进到下一间隔")
                    }.buttonStyle(.borderedProminent).tint(Theme.orange)
                }
            }
        }
    }

    private func playOriginal(_ it: ReviewItem) async {
        if playingKey == it.text && player.isPlaying { player.stop(); return }
        do {
            if proxyCache[it.vid] == nil {
                let info = try await APIClient.shared.stream(app.baseURL, it.vid)
                proxyCache[it.vid] = info.resolvedURLPath
            }
            guard let proxy = proxyCache[it.vid], let url = app.audioProxyURL(proxy) else { return }
            guard let full = await app.videoById(it.vid) else {
                app.showToast("找不到该复习句所属的课程字幕"); return
            }
            let sec = full.sections.first(where: { $0.n == it.sec }) ?? full.sections.first
            guard let sec else { app.showToast("该复习句所属小节暂无字幕"); return }
            let s = sec.sentences.first(where: { $0.text == it.text })
                ?? (sec.sentences.indices.contains(it.si) ? sec.sentences[it.si] : sec.sentences.first)
            guard let s else { return }
            playingKey = it.text
            player.prepareAndPlay(url: url, startMs: s.startMs, endMs: s.endMs, speed: 1.0) {}
        } catch {
            app.showToast("无法播放原声：\(error.localizedDescription)")
        }
    }
}
