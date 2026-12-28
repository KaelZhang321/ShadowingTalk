import SwiftUI
import ShadowCore

struct ShelfView: View {
    @EnvironmentObject var app: AppState

    @State private var query = ""
    @State private var onlyPlayable = false
    @State private var onlyCustom = false
    @State private var levelFilter = "全部"
    @State private var topicFilter = "全部主题"
    @State private var channelFilter = "全部频道"
    @State private var sortMode = 0 // 0 默认, 1 wpm升, 2 wpm降, 3 时长短优先, 4 完成进度少优先

    private let cols = [GridItem(.adaptive(minimum: 265, maximum: 360), spacing: 16)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 标题与筛选工具栏
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("在线语料册").font(.system(size: 26, weight: .bold))
                    Text("\(filtered.count) / \(app.catalog.count) 门").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        app.importModel.openSheet()
                    } label: {
                        Label(app.importModel.isRunning ? "导入中…" : "添加链接", systemImage: "plus.link")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brandGreen)
                    if app.catalogLoading { ProgressView().controlSize(.small) }
                    Button {
                        app.detailCourse = nil
                        Task { await app.refreshHealthAndCatalog() }
                    } label: { Label("刷新目录", systemImage: "arrow.clockwise") }
                        .buttonStyle(.bordered)
                }

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索标题、讲师、频道或主题…", text: $query)
                            .textFieldStyle(.plain)
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
                    .frame(maxWidth: 360)

                    Toggle("仅看可播放音频", isOn: $onlyPlayable)
                        .toggleStyle(.checkbox)
                    Toggle("我导入的", isOn: $onlyCustom)
                        .toggleStyle(.checkbox)

                    Picker("难度", selection: $levelFilter) {
                        ForEach(["全部", "A1", "A2", "B1", "B2", "C1"], id: \.self) { Text($0).tag($0) }
                    }.frame(width: 100).labelsHidden()

                    Picker("主题", selection: $topicFilter) {
                        Text("全部主题").tag("全部主题")
                        ForEach(topics, id: \.self) { Text($0).tag($0) }
                    }.frame(width: 150).labelsHidden()

                    Picker("频道", selection: $channelFilter) {
                        Text("全部频道").tag("全部频道")
                        ForEach(channels, id: \.self) { Text($0).tag($0) }
                    }.frame(width: 180).labelsHidden()

                    Picker("排序", selection: $sortMode) {
                        Text("默认顺序").tag(0)
                        Text("语速慢 → 快").tag(1)
                        Text("语速快 → 慢").tag(2)
                        Text("时长短 → 长").tag(3)
                    }.frame(width: 130).labelsHidden()
                }
            }
            .padding(.horizontal, 24).padding(.top, 20)

            if let err = app.catalogError, app.catalog.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 40)).foregroundStyle(Theme.red)
                    Text("语料目录加载失败").font(.headline)
                    Text(err).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("重新加载") { Task { await app.refreshHealthAndCatalog() } }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(30)
            } else {
                ScrollView {
                    LazyVGrid(columns: cols, spacing: 16) {
                        ForEach(filtered) { v in
                            CourseCardView(video: v) {
                                Task { await app.openCourse(v, origin: .shelf) }
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 8).padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var topics: [String] { Array(Set(app.catalog.map { $0.topic }.filter { !$0.isEmpty })).sorted() }
    private var channels: [String] { Array(Set(app.catalog.map { $0.channel }.filter { !$0.isEmpty })).sorted() }

    private var filtered: [Video] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var list = app.catalog.filter { v in
            if onlyPlayable && !v.audioPlayable { return false }
            if onlyCustom && !v.id.hasPrefix("imp_") { return false }
            if levelFilter != "全部" && v.level != levelFilter { return false }
            if topicFilter != "全部主题" && v.topic != topicFilter && !v.topics.contains(topicFilter) { return false }
            if channelFilter != "全部频道" && v.channel != channelFilter { return false }
            if !q.isEmpty {
                let hay = "\(v.title) \(v.titleFull) \(v.channel) \(v.topic) \(v.speaker)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
        switch sortMode {
        case 1: list.sort { $0.wpm < $1.wpm }
        case 2: list.sort { $0.wpm > $1.wpm }
        case 3: list.sort { $0.durationSec < $1.durationSec }
        default: break
        }
        return list
    }
}

struct CourseCardView: View {
    @EnvironmentObject var app: AppState
    let video: Video
    var onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        let done = app.progress.doneCount(video.id)
        let totalSec = max(1, video.sections.count)

        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topLeading) {
                    AsyncThumb(urlString: video.thumbnail, baseURL: app.baseURL)
                    HStack {
                        BrandBadge(text: video.level.isEmpty ? "B1" : video.level, color: Theme.levelColor(video.level), filled: true)
                        Spacer()
                        if video.audioPlayable {
                            BrandBadge(text: video.audioSource == "bilibili" ? "B站源 · 可播" : "可播放", color: Theme.teal, onDark: true)
                        } else {
                            BrandBadge(text: "字幕练习", color: Color.white, onDark: true)
                        }
                    }
                    .padding(8)
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text(video.duration)
                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.black.opacity(0.65)))
                        }.padding(8)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(video.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(height: 36, alignment: .top)
                    Text("\(video.channel) · \(video.topic)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 8) {
                        Text("\(video.wpm) wpm").font(.caption2).foregroundStyle(.secondary)
                        Text("·").font(.caption2).foregroundStyle(.secondary)
                        Text("\(video.sections.count) 节精编").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        if done > 0 {
                            Text("已练 \(done)/\(totalSec)").font(.caption2).foregroundStyle(Theme.teal)
                        }
                    }
                    ProgressView(value: Double(done), total: Double(totalSec))
                        .tint(Theme.teal).scaleEffect(y: 0.6)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(hovering ? Theme.orange.opacity(0.7) : Theme.stroke, lineWidth: hovering ? 1.8 : 1))
            .shadow(color: Color.black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 12 : 6, y: 3)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
