import SwiftUI

struct MaterialDetail: View {
    @EnvironmentObject private var store: LibraryStore
    let material: Material
    @State private var track: LearningTrack = .seven
    @State private var loadedTrack = false

    var availability: OfflineAvailability { store.availability(for: material) }
    var study: Material {
        if case .stale = availability { return store.snapshot(for: material)?.material ?? material }
        return material
    }
    var primaryTitle: String {
        switch availability {
        case .textOnly: return "阅读文本与阶段预览"
        case .ready: return "开始全课"
        case .stale(let version): return "学习离线快照 v\(version)"
        case .notDownloaded: return "下载完成后开始全课"
        }
    }
    private var metaLine: String {
        let source = material.isDemo ? "原创无媒体" : "来自 Mac"
        let base = "\(source) · \(study.sections.count) 小节 · \(study.sentences.count) 句"
        return material.isDemo ? base : base + " · 云端 v\(material.version)"
    }
    var body: some View {
        PageScroll(spacing: 20) {
            cover
            VStack(alignment: .leading, spacing: 6) {
                Text(material.title).courseTitle().foregroundStyle(Brand.ink)
                Text(metaLine).footnoteText().foregroundStyle(Brand.muted)
            }
            trackPicker
            resource
            if case .stale(let version) = availability {
                Notice(text: "离线 v\(version) · 云端 v\(material.version)。更新后才会使用新字幕。更新期间仍可学习旧快照。")
            }
            if material.media == nil { Notice(text: "这门课只有文本，可阅读与预览，不计学习遍数。") }
            if study.sentences.isEmpty { Notice(text: "没有逐句字幕：已下载媒体仍可完整播放，不生成虚构的句子、译文或逐句完成记录。") }
            if material.media?.contentType == "video/mp4" { Notice(text: "视频文件首批仅播放音轨，暂不显示画面。") }
            sections
        }
        .safeAreaInset(edge: .bottom) { bottomCTA }
        .navigationTitle("课程详情").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loadedTrack else { return }
            loadedTrack = true
            track = store.preferredTrack(for: material) ?? .seven
        }
    }

    private var cover: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: AppMetrics.radiusStage).fill(Brand.stage)
            RadialGradient(colors: [track.color.opacity(0.38), .clear], center: .topTrailing, startRadius: 0, endRadius: 240)
                .clipShape(RoundedRectangle(cornerRadius: AppMetrics.radiusStage))
            Text(String(material.title.prefix(1)))
                .scaledFont(size: 110, weight: .light, design: .serif, relativeTo: .largeTitle)
                .foregroundStyle(track.color.opacity(0.26))
                .frame(maxWidth: 340, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 10)
            VStack(alignment: .leading, spacing: 6) {
                Text(material.isDemo ? "ORIGINAL TEXT" : "PRIVATE LIBRARY")
                    .font(.caption2.weight(.semibold)).tracking(1.8)
                    .foregroundStyle(Brand.stageSecondary)
                Spacer(minLength: 20)
                Text(material.title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Brand.stageText)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("Shadowing Studio")
                    .font(.caption.weight(.medium)).foregroundStyle(Brand.stageSecondary)
            }
            .padding(18)
        }
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: AppMetrics.radiusStage))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusStage).stroke(Color.white.opacity(0.08), lineWidth: AppMetrics.hairline))
        .shadow(color: track.color.opacity(0.22), radius: 18, x: 0, y: 10)
        .accessibilityHidden(true)
    }

    private var bottomCTA: some View {
        VStack(spacing: 6) {
            NavigationLink { PracticeView(material: study, section: nil, initialTrack: track) } label: {
                Text(primaryTitle)
            }.buttonStyle(PrimaryButtonStyle()).disabled(!availability.isUsable)
            Text("全课合并为一个学习单元，与小节进度分开保存。")
                .font(.caption2).foregroundStyle(Brand.muted)
        }
        .padding(.horizontal, AppMetrics.margin)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Brand.paper.opacity(0.94))
        .overlay(alignment: .top) { Rectangle().fill(Brand.line).frame(height: AppMetrics.hairline) }
    }

    private var trackPicker: some View {
        HStack(spacing: 10) {
            ForEach(LearningTrack.allCases) { value in
                let selected = value == track
                Button {
                    track = value; Haptics.selection()
                } label: {
                    Text(value.title).font(.subheadline.weight(.semibold))
                        .foregroundStyle(selected ? Color.white : Brand.ink)
                        .frame(maxWidth: .infinity, minHeight: AppMetrics.touch)
                        .background(selected ? value.color : Brand.surface, in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton))
                        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusButton).stroke(selected ? Color.clear : Brand.line, lineWidth: AppMetrics.hairline))
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("学习轨道")
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("也可以，从一小节开始").sectionTitle().foregroundStyle(Brand.ink).padding(.bottom, 6)
            ForEach(Array(study.sections.enumerated()), id: \.element.id) { index, section in
                NavigationLink { PracticeView(material: study, section: section, initialTrack: track) } label: {
                    HStack(spacing: 14) {
                        Text(String(format: "%02d", index + 1)).scaledFont(size: 22, weight: .regular, design: .serif, relativeTo: .title2)
                            .foregroundStyle(track.color.opacity(0.85))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(section.title).listTitle().foregroundStyle(Brand.ink)
                            Text(availability.isUsable ? "\(section.sentences.count) 句 · 本机独立进度" : "需先下载并校验媒体")
                                .footnoteText().foregroundStyle(Brand.muted)
                        }
                        Spacer()
                        Image(systemName: availability.isUsable ? "chevron.right" : "lock").font(.caption).foregroundStyle(Brand.muted)
                    }.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!availability.isUsable)
                Rectangle().fill(Brand.line).frame(height: AppMetrics.hairline)
            }
        }
    }

    private var resource: some View {
        PaperCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("音频与字幕").listTitle().foregroundStyle(Brand.ink)
                        Text(resourceSubtitle).footnoteText().foregroundStyle(Brand.muted)
                    }
                    Spacer(minLength: 8)
                    resourceBadge
                }
                resourceAction
                Rectangle().fill(Brand.line).frame(height: AppMetrics.hairline)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("连读与单词标注").listTitle().foregroundStyle(Brand.ink)
                        Text(material.hasStudyAnnotations
                             ? "随 Mac 课程数据提供词级时间与连读/弱读/变音提示（\(material.annotatedSentenceCount) 句）。精讲仍在 Mac 使用。"
                             : "这份课程未携带连读标注；精讲请在 Mac 使用。")
                            .footnoteText().foregroundStyle(Brand.muted).lineSpacing(3)
                    }
                    Spacer(minLength: 8)
                    Badge(material.hasStudyAnnotations ? "来自 Mac" : "在 Mac 使用", color: material.hasStudyAnnotations ? Brand.info : Brand.muted)
                }
                if material.media != nil {
                    Text("前台下载，请保持 App 打开；离开或锁屏不保证继续。校验通过后才加入本机资料。")
                        .font(.caption).foregroundStyle(Brand.muted).lineSpacing(3)
                }
            }
        }
    }
    private var resourceSubtitle: String {
        if let media = material.media {
            return "\(ByteCountFormatter.string(fromByteCount: media.bytes, countStyle: .file)) · 校验 SHA-256"
        }
        return "仅文本 · 无媒体"
    }
    @ViewBuilder private var resourceBadge: some View {
        if let phase = store.downloadPhase(for: material.id) {
            switch phase {
            case .downloading(let fraction): Badge("下载中 \(Int(fraction * 100))%", color: Brand.info)
            case .verifying: Badge("校验中", color: Brand.info)
            case .failed: Badge("下载失败", color: Brand.red)
            }
        } else {
            switch availability {
            case .textOnly: Badge("仅文本", color: Brand.muted)
            case .ready: Badge("已下载", color: Brand.green)
            case .stale(let version): Badge("离线 v\(version)", color: Brand.amber)
            case .notDownloaded: Badge("未下载", color: Brand.muted)
            }
        }
    }
    @ViewBuilder private var resourceAction: some View {
        if let phase = store.downloadPhase(for: material.id) {
            switch phase {
            case .downloading(let fraction):
                ProgressView(value: fraction).tint(Brand.green)
                Button("取消前台下载", role: .destructive) { store.cancelDownload(material.id) }.frame(minHeight: AppMetrics.touch)
            case .verifying:
                HStack { ProgressView().controlSize(.small); Text("正在校验长度与 SHA-256").font(.subheadline) }
            case .failed(let error):
                Text("下载失败：\(error)").footnoteText().foregroundStyle(Brand.red).lineSpacing(3)
                downloadButton("重新下载")
            }
        } else {
            switch availability {
            case .textOnly:
                Text("仅文本 · 不提供音频下载").footnoteText().foregroundStyle(Brand.muted)
            case .ready:
                Label("已下载 · 离线可用", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Brand.green)
            case .stale:
                downloadButton("下载云端更新")
            case .notDownloaded:
                downloadButton("下载到手机")
            }
        }
    }
    @ViewBuilder private func downloadButton(_ title: String) -> some View {
        if store.connected {
            Button(title) { store.download(material) }.buttonStyle(GhostButtonStyle())
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(store.connectionError == nil ? "尚未连接，连接后才能下载或更新。" : "云库连接失败，本机快照仍可用。").footnoteText().foregroundStyle(Brand.muted)
                NavigationLink("前往服务连接") { ConnectionView() }.font(.footnote.weight(.medium)).frame(minHeight: AppMetrics.touch)
            }
        }
    }
}
