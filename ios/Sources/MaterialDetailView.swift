import SwiftUI

/// Parrot Shadowing 2.0 — Immersive Course Detail
struct MaterialDetail: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.colorScheme) private var scheme
    let material: Material
    @State private var track: LearningTrack = .seven
    @State private var loadedTrack = false
    @State private var isVisible = false

    var availability: OfflineAvailability { store.availability(for: material) }
    var study: Material {
        if case .stale = availability { return store.snapshot(for: material)?.material ?? material }
        return material
    }
    var primaryTitle: String {
        switch availability {
        case .textOnly: return "阅读与阶段预览"
        case .ready: return "开始全课训练"
        case .stale(let version): return "学习离线快照 v\(version)"
        case .notDownloaded: return "下载后开始训练"
        }
    }
    private var metaLine: String {
        let source = material.isDemo ? "原创文本" : "来自 Mac"
        return "\(source) · \(study.sections.count) 小节 · \(study.sentences.count) 句 · \(study.durationLabel)"
    }

    var body: some View {
        PageScroll(spacing: 22, accent: track.color) {
            heroCover
            trackSelector
            resourceStrip
            if case .stale(let version) = availability {
                Notice(text: "离线 v\(version) · 云端 v\(material.version)。更新完成后将切换到新字幕。")
            }
            if material.media == nil {
                Notice(text: "本课仅含文本，可阅读与阶段预览，不计训练遍数。")
            }
            if study.sentences.isEmpty {
                Notice(text: "无逐句字幕：离线媒体仍可完整播放，不生成虚构句子。")
            }
            if material.media?.contentType == "video/mp4" {
                Notice(text: "视频素材支持在训练台切换原视频画面与画中画（PiP）播放。")
            }
            sectionsList
        }
        .safeAreaInset(edge: .bottom) { bottomCTA }
        .navigationTitle("课程详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let fav = store.isFavorite(material.id)
                Button {
                    store.toggleFavorite(material.id)
                    Haptics.selection()
                } label: {
                    Image(systemName: fav ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(fav ? Brand.amber : Brand.ink)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: fav)
                }
                .accessibilityLabel(fav ? "取消收藏课程" : "收藏课程")
            }
        }
        .onAppear {
            isVisible = true
            guard !loadedTrack else { return }
            loadedTrack = true
            track = store.preferredTrack(for: material) ?? .seven
        }
        .onDisappear { isVisible = false }
    }

    // MARK: - Large Editorial Cover (~35% hero visual)

    private var heroCover: some View {
        ZStack(alignment: .bottomLeading) {
            CourseArtwork(
                title: material.title,
                seed: material.id,
                accent: track.color,
                size: nil,
                cornerRadius: 24,
                showInitial: false
            )
            SphericalWaveView(
                accent: track.color,
                secondary: track == .seven ? Brand.success : Brand.cyan,
                active: isVisible,
                particleRings: 2
            )
            .frame(width: 150, height: 150)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .offset(x: 24, y: -16)
            .opacity(0.65)

            LinearGradient(
                colors: [
                    Color.clear,
                    (scheme == .dark ? Color(hex: "080B12") : Color.white).opacity(0.94)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Badge(material.isDemo ? "ORIGINAL" : "MAC LIBRARY", color: track.color)
                    if material.hasStudyAnnotations {
                        Badge("含连读标注", color: Brand.success)
                    }
                    Spacer()
                    resourceBadge
                }
                Spacer(minLength: 28)
                Text(material.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(metaLine)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Brand.secondaryInk)
            }
            .padding(20)
        }
        .frame(height: 264)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Brand.cardLine, lineWidth: 0.75)
        )
        .shadow(color: Brand.cardShadow, radius: 16, y: 4)
        .staggeredEntrance(0)
    }

    // MARK: - Track Selector (Motion sliding spring indicator)

    private var trackSelector: some View {
        SlidingPillBar(
            items: LearningTrack.allCases,
            selection: track,
            activeFill: track.color,
            inactiveFill: Brand.surface,
            showInactiveBorder: true,
            scrollable: false,
            spacing: 10
        ) { value in
            track = value
        } label: { value, selected in
            HStack(spacing: 6) {
                Image(systemName: value == .seven ? "waveform" : "repeat")
                    .font(.system(size: 13, weight: .semibold))
                Text(value.title)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : Brand.ink)
            .frame(minHeight: AppMetrics.touch)
        }
    }

    // MARK: - Compact Resource & Download Bar

    private var resourceStrip: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: availability == .ready ? "checkmark.shield.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(availability == .ready ? Brand.success : track.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(resourceTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                    Text(resourceSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Brand.muted)
                }
                Spacer()
            }
            resourceAction
        }
        .contentSurface(padding: 15, radius: 16)
    }

    private var resourceTitle: String {
        switch availability {
        case .ready: return "离线媒体已校验"
        case .stale(let v): return "离线快照 v\(v) · 云端有新版本"
        case .textOnly: return "纯文本课程"
        case .notDownloaded: return "离线下载（支持后台断点续传）"
        }
    }

    private var resourceSubtitle: String {
        if let media = material.media {
            return "\(ByteCountFormatter.string(fromByteCount: media.bytes, countStyle: .file)) · 长度 + SHA-256 校验"
        }
        return "无媒体文件"
    }

    @ViewBuilder private var resourceBadge: some View {
        if let phase = store.downloadPhase(for: material.id) {
            switch phase {
            case .downloading(let fraction): Badge("\(Int(fraction * 100))%", color: Brand.cyan)
            case .verifying: Badge("校验中", color: Brand.cyan)
            case .failed: Badge("失败", color: Brand.red)
            }
        } else {
            switch availability {
            case .textOnly: Badge("纯文本", color: Brand.muted)
            case .ready: Badge("已离线", color: Brand.success)
            case .stale(let version): Badge("v\(version)", color: Brand.amber)
            case .notDownloaded: Badge("未下载", color: Brand.muted)
            }
        }
    }

    @ViewBuilder private var resourceAction: some View {
        if let phase = store.downloadPhase(for: material.id) {
            switch phase {
            case .downloading(let fraction):
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: fraction).tint(track.color)
                    HStack {
                        Text("支持后台下载与断点续传")
                            .font(.system(size: 11)).foregroundStyle(Brand.muted)
                        Spacer()
                        Button("取消", role: .destructive) { store.cancelDownload(material.id) }
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
            case .verifying:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(track.color)
                    Text("正在校验长度与 SHA-256…").font(.system(size: 13)).foregroundStyle(Brand.muted)
                }
            case .failed(let error):
                VStack(alignment: .leading, spacing: 8) {
                    Text(error).font(.system(size: 12)).foregroundStyle(Brand.red)
                    downloadButton("重新下载")
                }
            }
        } else {
            switch availability {
            case .textOnly, .ready:
                EmptyView()
            case .stale:
                downloadButton("下载云端更新")
            case .notDownloaded:
                downloadButton("下载到本机")
            }
        }
    }

    @ViewBuilder private func downloadButton(_ title: String) -> some View {
        if store.connected {
            Button(title) { store.download(material) }
                .buttonStyle(GhostButtonStyle(color: track.color))
        } else if store.configured {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(track.color)
                Text("云端自动连接中，连接后即可下载")
                    .font(.system(size: 12)).foregroundStyle(Brand.muted)
            }
        } else {
            HStack {
                Text("登录账号后即可下载本课")
                    .font(.system(size: 12)).foregroundStyle(Brand.muted)
                Spacer()
                NavigationLink("登录账号") { AccountView() }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.cyan)
            }
        }
    }

    // MARK: - Sections List

    private var sectionsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SECTIONS · 小节列表")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Brand.muted)

            VStack(spacing: 0) {
                ForEach(Array(study.sections.enumerated()), id: \.element.id) { index, section in
                    NavigationLink {
                        PracticeView(material: study, section: section, initialTrack: track)
                    } label: {
                        HStack(spacing: 14) {
                            Text(String(format: "%02d", index + 1))
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(track.color)
                                .frame(width: 30, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(section.title)
                                    .listTitle()
                                    .foregroundStyle(Brand.ink)
                                    .lineLimit(2)
                                Text(availability.isUsable ? "\(section.sentences.count) 句" : "需先下载媒体")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Brand.muted)
                            }
                            Spacer()
                            Image(systemName: availability.isUsable ? "play.circle" : "lock.fill")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(availability.isUsable ? track.color : Brand.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!availability.isUsable)

                    if index < study.sections.count - 1 {
                        Divider().overlay(Brand.line).padding(.leading, 58)
                    }
                }
            }
            .contentSurface(padding: 0, radius: 18)
        }
    }

    // MARK: - Sticky Bottom CTA

    private var bottomCTA: some View {
        VStack(spacing: 0) {
            if availability.isUsable {
                NavigationLink {
                    PracticeView(material: study, section: nil, initialTrack: track)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                        Text(primaryTitle)
                    }
                }
                .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
            } else if let phase = store.downloadPhase(for: material.id), case .downloading(let fraction) = phase {
                Button {} label: {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Brand.onPrimary)
                        Text("下载中 \(Int(fraction * 100))%…")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
                .disabled(true)
            } else if let phase = store.downloadPhase(for: material.id), case .verifying = phase {
                Button {} label: {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Brand.onPrimary)
                        Text("正在校验 SHA-256…")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
                .disabled(true)
            } else if store.connected {
                Button {
                    store.download(material)
                    Haptics.selection()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                        Text("下载并开始训练")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
            } else if !store.configured {
                NavigationLink {
                    AccountView()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                        Text("登录账号后下载")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
            } else {
                Button {} label: {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Brand.onPrimary)
                        Text("云端自动连接中…")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
                .disabled(true)
            }
        }
        .padding(.horizontal, AppMetrics.margin)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Brand.surface.opacity(0.96), ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Rectangle().fill(Brand.line).frame(height: AppMetrics.hairline) }
    }
}
