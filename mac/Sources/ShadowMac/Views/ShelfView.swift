import SwiftUI
import ShadowCore

struct ShelfView: View {
    @EnvironmentObject var app: AppState

    @State private var query = ""
    @State private var onlyPlayable = false
    @State private var onlyCustom = false
    @State private var onlyLocalVideo = false
    @State private var levelFilter = "全部"
    @State private var topicFilter = "全部主题"
    @State private var channelFilter = "全部频道"
    @State private var sortMode = 0 // 0 在学→收藏智能排序, 1 wpm升, 2 wpm降, 3 时长短优先, 5 最近学习优先
    @State private var scopeFilter = 0 // 0 全部 / 1 正在学 / 2 我的收藏 / 3 最近学习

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
                        app.showLocalVideoUploadSheet = true
                    } label: {
                        Label("上传视频", systemImage: "video.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brandGreen)
                    .help("上传本地 MP4 / MOV / M4V 视频，自动生成字幕、中文翻译、逐句语法精讲与思维导图")
                    Button {
                        app.showMaterialImportSheet = true
                    } label: {
                        Label("导入材料", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.brandGreen)
                    .help("导入 TXT/EPUB/SRT/本地音视频转跟读课，文本自动合成离线朗读音频")
                    Button {
                        app.showExampleSearchSheet = true
                    } label: {
                        Label("全库搜句", systemImage: "text.magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    Button {
                        app.importModel.openSheet()
                    } label: {
                        Label(app.importModel.isRunning ? "导入中…" : "添加链接", systemImage: "plus.link")
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.primaryBlueDark)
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
                    Toggle("本地视频", isOn: $onlyLocalVideo)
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
                        Text("在学 → 收藏优先").tag(0)
                        Text("最近学习优先").tag(5)
                        Text("语速慢 → 快").tag(1)
                        Text("语速快 → 慢").tag(2)
                        Text("时长短 → 长").tag(3)
                    }.frame(width: 150).labelsHidden()
                }

                HStack(spacing: 12) {
                    Picker("课程范围", selection: $scopeFilter) {
                        Text("全部课程").tag(0)
                        Text("正在学 (\(app.courseLibrary.markedIDsSorted().count))").tag(1)
                        Text("我的收藏 (\(app.courseLibrary.favoriteIDsSorted().count))").tag(2)
                        Text("最近学习").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 470)
                    if scopeFilter != 0 || sortMode != 0 {
                        Button("恢复智能排序") {
                            scopeFilter = 0
                            sortMode = 0
                        }.font(.caption.weight(.semibold)).buttonStyle(.borderless).foregroundStyle(Theme.brandGreenDark)
                    }
                    Spacer()
                    Text("默认按「我在学 → 我收藏 → 其他」排序").font(.caption2).foregroundStyle(Theme.textSecondary)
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
            if onlyCustom && !v.isCustomImport { return false }
            if onlyLocalVideo && !v.isLocalVideo { return false }
            if levelFilter != "全部" && v.level != levelFilter { return false }
            if topicFilter != "全部主题" && v.topic != topicFilter && !v.topics.contains(topicFilter) { return false }
            if channelFilter != "全部频道" && v.channel != channelFilter { return false }
            switch scopeFilter {
            case 1: if (app.courseLibrary.markedSection(for: v.id) ?? 0) <= 0 { return false }
            case 2: if !app.courseLibrary.isFavorite(v.id) { return false }
            case 3: if (app.courseLibrary.entry(for: v.id)?.lastStudiedAt ?? 0) <= 0 { return false }
            default: break
            }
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
        case 5:
            list.sort { (app.courseLibrary.entry(for: $0.id)?.lastStudiedAt ?? 0) > (app.courseLibrary.entry(for: $1.id)?.lastStudiedAt ?? 0) }
        default:
            if scopeFilter == 3 {
                list.sort { (app.courseLibrary.entry(for: $0.id)?.lastStudiedAt ?? 0) > (app.courseLibrary.entry(for: $1.id)?.lastStudiedAt ?? 0) }
            } else {
                list = CourseLibraryData.sortedVideos(list, using: app.courseLibrary)
            }
        }
        return list
    }
}

struct CourseCardView: View {
    @EnvironmentObject var app: AppState
    let video: Video
    var onTap: () -> Void
    @State private var hovering = false
    @State private var showRenameSheet = false

    var body: some View {
        let done = app.progress.doneCount(video.id)
        let totalSec = max(1, video.sections.count)
        let entry = app.courseLibrary.entry(for: video.id)
        let markedSec = entry?.markedSection ?? 0
        let isMarked = markedSec > 0
        let isFav = entry?.favorite ?? false
        let lastAt = entry?.lastStudiedAt ?? 0
        let lastSec = entry?.lastStudiedSec ?? 0
        let borderColor: Color = isMarked ? Theme.brandGreen : (isFav ? Theme.yellow.opacity(0.75) : (hovering ? Theme.orange.opacity(0.7) : Theme.stroke))
        let borderWidth: CGFloat = (isMarked || hovering) ? 1.8 : (isFav ? 1.5 : 1)

        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topLeading) {
                    AsyncThumb(urlString: video.thumbnail, baseURL: app.baseURL)
                    HStack(spacing: 5) {
                        BrandBadge(text: video.level.isEmpty ? "B1" : video.level, color: Theme.levelColor(video.level), filled: true)
                        if video.isLocalVideo {
                            BrandBadge(text: "本地视频", color: Theme.violet, onDark: true)
                        } else if video.audioPlayable {
                            BrandBadge(text: video.audioSource == "bilibili" ? "B站源 · 可播" : "可播放", color: Theme.teal, onDark: true)
                        } else {
                            BrandBadge(text: "字幕练习", color: Color.white, onDark: true)
                        }
                        Spacer()
                    }
                    .padding(8)
                    .padding(.trailing, 42)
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
                    if let enrich = app.enrichmentStatus(for: video), !enrich.isComplete, !enrich.summaryLabel.isEmpty {
                        HStack(spacing: 5) {
                            if enrich.isEnriching {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: enrich.needsAI ? "sparkles" : "pause.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(enrich.needsAI ? Theme.amber : Theme.violet)
                            }
                            Text(enrich.summaryLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(enrich.needsAI ? Theme.orangeDeep : Theme.violet)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    if isMarked || lastAt > 0 {
                        HStack(spacing: 5) {
                            if isMarked {
                                BrandBadge(text: "正在学 P\(markedSec)", color: Theme.brandGreen, filled: true)
                            } else {
                                BrandBadge(text: "最近学习", color: Theme.orange)
                            }
                            if lastAt > 0 {
                                let rel = CourseLibraryData.relativeTimeLabel(lastAt)
                                Text(lastSec > 0 ? "\(rel) · 学到 P\(lastSec)" : rel)
                                    .font(.caption2).foregroundStyle(Theme.textSecondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(height: 20, alignment: .leading)
                    }
                    HStack(spacing: 8) {
                        Text("\(video.wpm) wpm").font(.caption2).foregroundStyle(.secondary)
                        Text("·").font(.caption2).foregroundStyle(.secondary)
                        Text("\(video.sections.count) 节精编").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        if done > 0 {
                            Text("已练 \(done)/\(totalSec)").font(.caption2).foregroundStyle(Theme.teal)
                        }
                    }
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.softGray)
                        Capsule().fill(Theme.teal)
                            .frame(width: done <= 0 ? 0 : max(5, 240 * Double(done) / Double(totalSec)))
                    }
                    .frame(height: 4)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(borderColor, lineWidth: borderWidth))
            .shadow(color: Color.black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 12 : 6, y: 3)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button {
                app.toggleFavoriteCourse(video.id)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isFav ? Theme.yellow : Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(0.94)))
                    .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1)
            }
            .buttonStyle(.plain)
            .padding(.top, 11).padding(.trailing, 11)
            .help(isFav ? "取消收藏本课" : "收藏本课（收藏后首页与语料册优先展示）")
        }
        .contextMenu {
            Button(isFav ? "取消收藏本课" : "收藏本课") { app.toggleFavoriteCourse(video.id) }
            if isMarked {
                Button("取消「正在学」标记") { app.clearStudyMark(video.id) }
            } else {
                Button("标记正在学（第 \(lastSec > 0 ? lastSec : 1) 节）") {
                    app.markCourseStudying(video.id, section: lastSec > 0 ? lastSec : 1)
                }
            }
            if isMarked || lastAt > 0 {
                Divider()
                Button(isMarked ? "直接练「正在学」第 \(markedSec) 节" : "直接继续上次小节") {
                    Task { await app.startMarkedStudy(video) }
                }
            }
            if video.isCustomImport {
                Divider()
                Button("重命名课程…") {
                    showRenameSheet = true
                }
            }
            if video.isLocalVideo && !video.localVideoPath.isEmpty {
                Divider()
                Button("在 Finder 中显示视频文件") {
                    let u = URL(fileURLWithPath: video.localVideoPath)
                    if FileManager.default.fileExists(atPath: u.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([u])
                    } else {
                        app.showToast("未找到视频文件，可在课程详情页重新定位")
                    }
                }
            }
        }
        .sheet(isPresented: $showRenameSheet) {
            RenameCourseSheet(course: video)
                .environmentObject(app)
        }
        .onHover { hovering = $0 }
    }
}
