import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var saved: SavedExpressionStore
    @Environment(\.appReduceMotion) private var reduceMotion
    @Binding var tab: AppTab
    @Binding var filter: CourseFilter
    @State private var showReview = false

    var continuation: Material? { store.lastMaterial ?? store.visibleOffline.first?.material }
    var recent: [Material] {
        var ids = Set<String>()
        return Array((store.materials + store.visibleOffline.map(\.material))
            .filter { ids.insert($0.id).inserted }
            .sorted { $0.updatedAt > $1.updatedAt }.prefix(3))
    }
    func studyMaterial(_ material: Material) -> Material {
        if case .stale = store.availability(for: material) { return store.snapshot(for: material)?.material ?? material }
        return material
    }


    var body: some View {
        PageScroll(spacing: 22) {
            if let material = continuation {
                continuationCard(material)
            } else {
                emptyState
            }
            statsRow
            reviewRow
            recentSection
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showReview) { ReviewView(tab: $tab) }
        .task { if store.configured && !store.loading && store.materials.isEmpty { await store.refresh() } }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: continuation?.id)
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86), value: saved.count)
    }

    // MARK: - Continue card

    private func continuationCard(_ material: Material) -> some View {
        let study = studyMaterial(material)
        let progress = store.progress[store.progressKey(study, scope: "__full__")] ?? LocalProgress()
        let step = min(max(0, progress.step), progress.track.names.count - 1)
        let available = store.availability(for: material)
        let track = progress.track

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Circle()
                    .fill(track.color.opacity(0.18))
                    .frame(width: 210, height: 210)
                    .blur(radius: 22)
                    .offset(x: 96, y: -112)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 7) {
                        Badge(track.title, color: track.color)
                        if let version = available.offlineVersion { Badge("离线快照 v\(version)", color: Brand.amber) }
                        if material.isDemo { Badge("原创文本", color: Brand.muted) }
                        else { Badge("来自 Mac", color: Brand.info) }
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("继续学习 · CONTINUE")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.5)
                            .foregroundStyle(Brand.muted)
                        Text(material.title)
                            .scaledFont(size: 24, weight: .semibold, relativeTo: .title2)
                            .foregroundStyle(Brand.ink)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            Image(systemName: "circle.fill")
                                .font(.system(size: 5))
                                .foregroundStyle(track.color)
                            Text("\(track.title) · 第 \(step + 1) 步 · \(track.names[step])")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Brand.muted)
                        }
                    }

                    if track == .seven && TrainingPolicy.sevenTarget(step: step) > 0 {
                        let target = TrainingPolicy.sevenTarget(step: step)
                        let value = min(progress.sevenLaps, target)
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text("本步骤进度")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Brand.muted)
                                Spacer()
                                Text("\(value) / \(target) 遍")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(track.color)
                            }
                            progressBar(Double(value) / Double(max(target, 1)), color: track.color)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.right.circle.fill")
                                .foregroundStyle(track.color)
                            Text("下一步：\(step + 1 < track.names.count ? track.names[step + 1] : "完成本轮")")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Brand.muted)
                        }
                        .padding(.vertical, 2)
                    }

                    if available != .textOnly && available.isUsable {
                        NavigationLink {
                            PracticeView(material: study, section: nil, initialTrack: track)
                        } label: {
                            HStack(spacing: 8) {
                                Text("继续学习")
                                Image(systemName: "play.fill").font(.footnote.weight(.bold))
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    } else {
                        NavigationLink {
                            MaterialDetail(material: material)
                        } label: {
                            Text(material.media == nil ? "阅读文本与阶段预览" : "查看并下载本课")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                    Text(available != .textOnly && available.isUsable ? "学习位置仅保存在本机 · 尚未跨端同步" : "下载并校验本机媒体后，才会开启全课学习。")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                        .lineSpacing(3)
                }
                .padding(20)
            }
        }
        .background(
            LinearGradient(
                colors: [Brand.surface, Brand.surface.opacity(0.96), track.color.opacity(0.13)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 26)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26)
                .stroke(
                    LinearGradient(
                        colors: [track.color.opacity(0.42), Brand.line.opacity(0.8)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 26))
        .shadow(color: track.color.opacity(0.18), radius: 20, x: 0, y: 10)
    }

    private func progressBar(_ value: Double, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [color, color.opacity(0.72)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, min(1, value)) * proxy.size.width)
            }
        }
        .frame(height: 7)
        .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.85), value: value)
        .accessibilityHidden(true)
    }

    // MARK: - Stats

    private var downloadedCount: Int {
        store.visibleOffline.filter { store.availability(for: $0.material).isUsable }.count
    }
    private var stepCount: Int {
        guard let material = continuation else { return 0 }
        let study = studyMaterial(material)
        return store.progress[store.progressKey(study, scope: "__full__")]?.step ?? 0
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            statCard(title: "离线课程", value: "\(downloadedCount)", unit: "门", icon: "arrow.down.circle.fill", tint: Brand.info) {
                filter = .downloaded
                tab = .courses
            }
            statCard(title: "表达收藏", value: "\(saved.count)", unit: "条", icon: "bookmark.fill", tint: Brand.amber) {
                tab = .review
            }
            statCard(title: "学习阶段", value: "\(stepCount + 1)", unit: "步", icon: "chart.bar.fill", tint: Brand.green) {
                tab = .courses
            }
        }
    }

    private func statCard(title: String, value: String, unit: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ZStack {
                        Circle().fill(tint.opacity(0.13))
                        Image(systemName: icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                    .frame(width: 28, height: 28)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .lastTextBaseline, spacing: 2) {
                    Text(value)
                        .scaledFont(size: 24, weight: .bold, design: .rounded, relativeTo: .title2)
                        .monospacedDigit()
                        .foregroundStyle(Brand.ink)
                    Text(unit)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Brand.muted)
                }
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Brand.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [Brand.surface, tint.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 18)
            )
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.035), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value) \(unit)")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 20)
                    .fill(LinearGradient(colors: [Brand.green.opacity(0.28), Brand.surface], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 150, height: 118)
                    .rotationEffect(.degrees(-5))
                RoundedRectangle(cornerRadius: 20)
                    .fill(LinearGradient(colors: [Brand.surface, Brand.amber.opacity(0.18)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: "waveform")
                                .font(.title2)
                                .foregroundStyle(Brand.green)
                            Text("Speak it,\nmake it yours.")
                                .scaledFont(size: 16, weight: .semibold, design: .serif, relativeTo: .headline)
                                .foregroundStyle(Brand.ink)
                                .lineSpacing(2)
                        }
                        .padding(16),
                        alignment: .leading
                    )
                    .frame(width: 170, height: 118)
                    .rotationEffect(.degrees(4))
                    .offset(x: 28, y: -10)
                    .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 6)
            }
            .frame(height: 124)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 7) {
                Text("先找到想说的内容。")
                    .scaledFont(size: 24, weight: .semibold, relativeTo: .title2)
                    .foregroundStyle(Brand.ink)
                Text("连接自己的资料库，或在 Mac 上传课程后刷新；课程、字幕与标注会保持一致。")
                    .listSub()
                    .foregroundStyle(Brand.muted)
                    .lineSpacing(4)
            }
            Button("浏览课程") { tab = .courses }.buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 10) {
                NavigationLink {
                    MaterialDetail(material: .demo)
                } label: {
                    Label("原创文本预览", systemImage: "text.book.closed")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: AppMetrics.touch)
                }
                .buttonStyle(SecondaryButtonStyle())
                Button {
                    tab = .profile
                } label: {
                    Label("连接资料库", systemImage: "link")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: AppMetrics.touch)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Brand.line.opacity(0.85), lineWidth: AppMetrics.hairline))
        .shadow(color: Color.black.opacity(0.05), radius: 16, x: 0, y: 7)
    }

    // MARK: - Review

    private var reviewRow: some View {
        Button { showReview = true } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Brand.amber.opacity(0.15))
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.amber)
                }
                .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text("本机表达回顾")
                        .listTitle()
                        .foregroundStyle(Brand.ink)
                    Text("\(saved.count) 条收藏 · 非 FSRS 到期队列")
                        .footnoteText()
                        .foregroundStyle(Brand.muted)
                }
                Spacer(minLength: 8)
                Text("\(saved.count)")
                    .scaledFont(size: 30, weight: .bold, design: .rounded, relativeTo: .title)
                    .monospacedDigit()
                    .foregroundStyle(Brand.green)
                ZStack {
                    Circle().fill(Brand.green.opacity(0.10))
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Brand.green)
                }
                .frame(width: 28, height: 28)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(
                LinearGradient(colors: [Brand.surface, Brand.amber.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 20)
            )
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.035), radius: 10, x: 0, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.975))
        .accessibilityHint("打开本机表达回顾")
    }

    // MARK: - Recent

    @ViewBuilder private var recentSection: some View {
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("最近课程")
                        .sectionTitle()
                        .foregroundStyle(Brand.ink)
                    Spacer()
                    Button {
                        filter = .downloaded
                        tab = .courses
                    } label: {
                        HStack(spacing: 3) {
                            Text("查看全部")
                            Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Brand.green)
                        .frame(minHeight: AppMetrics.touch)
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                }
                VStack(spacing: 10) {
                    ForEach(recent) { material in
                        NavigationLink {
                            MaterialDetail(material: material)
                        } label: {
                            recentCard(material)
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.985))
                    }
                }
            }
        }
    }

    private func recentCard(_ material: Material) -> some View {
        let track = store.preferredTrack(for: material)
        let color = track?.color ?? Brand.green
        let state = stateBadge(for: material)
        return HStack(spacing: 14) {
            CoverThumb(title: material.title, accent: color)
            VStack(alignment: .leading, spacing: 5) {
                Text(material.title)
                    .listTitle()
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                Text("\(track?.title ?? "七步跟读") · \(material.sections.count) 小节 · \(material.sentences.count) 句")
                    .font(.footnote)
                    .foregroundStyle(Brand.muted)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(state.1).frame(width: 5, height: 5)
                    Text(state.0)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(state.1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(Brand.muted.opacity(0.8))
                .accessibilityHidden(true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
        .shadow(color: Color.black.opacity(0.03), radius: 8, x: 0, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 20))
    }

    private func stateBadge(for material: Material) -> (String, Color) {
        if let phase = store.downloadPhase(for: material.id) {
            switch phase {
            case .downloading(let value): return ("下载中 \(Int(value * 100))%", Brand.info)
            case .verifying: return ("校验中", Brand.info)
            case .failed: return ("下载失败 · 可重试", Brand.red)
            }
        }
        switch store.availability(for: material) {
        case .textOnly: return ("原创文本 · 无媒体", Brand.muted)
        case .ready: return ("已下载 · 离线可用", Brand.green)
        case .stale(let version): return ("离线 v\(version) · 云端更新", Brand.amber)
        case .notDownloaded: return ("未下载 · 需连接云库", Brand.muted)
        }
    }
}
