import SwiftUI

/// Parrot Shadowing 2.0 — Streaming-Style Media Library (3:4 Poster Grid, Continue Strip, Focus Search)
struct CoursesView: View {
    @EnvironmentObject private var store: LibraryStore
    @Binding var tab: AppTab
    @Binding var filter: CourseFilter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appReduceMotion) private var reduceMotion
    @AppStorage("settings.libraryGrid") private var isGrid = true
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var combined: [Material] {
        var seen = Set<String>()
        let all = store.materials + store.visibleOffline.map(\.material)
        return all.filter { seen.insert($0.id).inserted }.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var filtered: [Material] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return combined.filter { material in
            if !q.isEmpty {
                let matchesTitle = material.title.localizedCaseInsensitiveContains(q)
                let matchesSection = material.sections.contains { $0.title.localizedCaseInsensitiveContains(q) }
                let matchesSentence = material.sentences.contains {
                    $0.text.localizedCaseInsensitiveContains(q) || ($0.translation ?? "").localizedCaseInsensitiveContains(q)
                }
                guard matchesTitle || matchesSection || matchesSentence else { return false }
            }
            switch filter {
            case .all: return true
            case .studying: return store.progress.keys.contains { $0.contains(":\(material.id):") }
            case .downloaded:
                return material.media != nil && store.snapshot(for: material) != nil && store.availability(for: material).isUsable
            case .favorites:
                return store.isFavorite(material.id)
            case .fromMac: return !material.isDemo
            }
        }
    }

    private var emptyDescription: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "没有找到匹配内容，试试课程标题、小节或句子关键词。"
        }
        switch filter {
        case .all: return "还没有课程。在 Mac 上选择课程并发送到手机。"
        case .studying: return "还没有在学课程，开始跟读后会出现在这里。"
        case .downloaded: return "还没有离线课程，进入课程详情下载媒体后可离线训练。"
        case .favorites: return "还没有收藏课程。长按课程卡片或在课程详情点星标即可收藏。"
        case .fromMac: return "还没有来自 Mac 的课程，登录账号后会自动同步课程列表。"
        }
    }

    var body: some View {
        PageScroll(spacing: 20) {
            header
                .staggeredEntrance(0)
            searchField
                .staggeredEntrance(1)
            filterCapsules
                .staggeredEntrance(2)
            ConnectionStatus()
            if query.isEmpty, filter == .all, let active = store.lastMaterial {
                continueBanner(active)
                    .staggeredEntrance(3)
            }
            contentSection
                .staggeredEntrance(4)
        }
        .navigationTitle("学习库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { if store.configured { await store.refresh() } }
        .task { if store.configured && !store.loading && store.materials.isEmpty { await store.refresh() } }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("LIBRARY")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.8)
                    .foregroundStyle(Brand.cyan)
                Text("学习库")
                    .pageTitle()
                    .foregroundStyle(Brand.ink)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                Button {
                    withAnimation(AppMotion.springPop(reduceMotion)) {
                        isGrid.toggle()
                    }
                    Haptics.selection()
                } label: {
                    Image(systemName: isGrid ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .background(Brand.surface, in: Circle())
                        .overlay(Circle().stroke(Brand.cardLine, lineWidth: 0.75))
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                .accessibilityLabel(isGrid ? "切换为列表视图" : "切换为海报网格视图")

                NavigationLink { UploadGuide() } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.cyan)
                        .frame(width: 44, height: 44)
                        .background(Brand.surface, in: Circle())
                        .overlay(Circle().stroke(Brand.cardLine, lineWidth: 0.75))
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                .accessibilityLabel("上传课程指南")

                Button { Task { await store.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(width: 44, height: 44)
                        .background(Brand.surface, in: Circle())
                        .overlay(Circle().stroke(Brand.cardLine, lineWidth: 0.75))
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                .disabled(store.loading || !store.configured)
                .opacity((store.loading || !store.configured) ? 0.4 : 1)
                .accessibilityLabel("刷新学习库")
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Animated Focus Search Field (200ms)

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(searchFocused ? Brand.cyan : Brand.tertiary)
            TextField("搜索课程、小节、英文或译文…", text: $query)
                .focused($searchFocused)
                .font(.system(size: 15))
                .foregroundStyle(Brand.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { query = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Brand.tertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .frame(height: 48)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(searchFocused ? Brand.cyan : Brand.line, lineWidth: searchFocused ? 1.4 : 0.75)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: searchFocused)
    }

    // MARK: - Filter Capsules (Motion sliding spring indicator)

    private var filterCapsules: some View {
        SlidingPillBar(
            items: CourseFilter.allCases,
            selection: filter,
            activeFill: Brand.buttonFill,
            inactiveFill: Brand.surface,
            showInactiveBorder: true,
            scrollable: true,
            spacing: 8
        ) { item in
            filter = item
        } label: { item, selected in
            Text(item.rawValue)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? Brand.onPrimary : Brand.secondaryInk)
                .padding(.horizontal, 16)
                .frame(minHeight: 38)
        }
    }

    // MARK: - Continue Horizontal Media Strip (PRD §6.1)

    private func continueBanner(_ material: Material) -> some View {
        let track = store.preferredTrack(for: material) ?? .seven
        return VStack(alignment: .leading, spacing: 8) {
            Text("CONTINUE")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Brand.tertiary)
            NavigationLink { MaterialDetail(material: material) } label: {
                HStack(spacing: 14) {
                    CourseArtwork(title: material.title, seed: material.id, accent: track.color, size: CGSize(width: 56, height: 56), cornerRadius: 14)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(material.title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Brand.ink)
                            .lineLimit(1)
                        Text("\(track.title) · \(material.sentences.count) 句 · \(material.durationLabel)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Brand.secondaryInk)
                    }
                    Spacer()
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(track.color)
                }
                .tintedSurface(padding: 13, radius: 20, tint: track.softSurface)
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.98))
        }
    }

    // MARK: - Collection Content

    @ViewBuilder private var contentSection: some View {
        if store.loading {
            HStack(spacing: 10) {
                ProgressView().tint(Brand.cyan)
                Text("正在更新云库…").font(.system(size: 14)).foregroundStyle(Brand.muted)
            }
            .padding(.vertical, 6)
        }

        if !store.configured {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Brand.cyan)
                    .frame(width: 38, height: 38)
                    .background(Brand.selection, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("登录后自动同步云端课程").font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.ink)
                    Text("无需配置服务器，登录账号即可读取你的全部课程。").font(.system(size: 12)).foregroundStyle(Brand.muted).lineLimit(2)
                }
                Spacer(minLength: 4)
                NavigationLink("去登录") { AccountView() }
                    .buttonStyle(GhostButtonStyle())
            }
            .contentSurface(padding: 14, radius: 18)
        } else if store.connectionError != nil {
            statusBanner(
                icon: "wifi.exclamationmark",
                title: "云端自动重连中",
                subtitle: "离线课程仍可正常训练，恢复网络后将自动刷新。",
                buttonTitle: nil,
                action: nil
            )
        }

        if filtered.isEmpty && !store.loading {
            VStack(spacing: 14) {
                Image(systemName: query.isEmpty ? "square.grid.2x2" : "magnifyingglass")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Brand.cyan)
                Text(emptyDescription)
                    .font(.system(size: 14))
                    .foregroundStyle(Brand.muted)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                if !query.isEmpty || filter != .all {
                    Button("重置筛选") { query = ""; filter = .all }
                        .buttonStyle(SecondaryButtonStyle())
                        .frame(maxWidth: 160)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .contentSurface(padding: 20, radius: 18)
        } else if !filtered.isEmpty {
            Text("YOUR COLLECTION")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Brand.tertiary)

            if isGrid {
                // True 3:4 Portrait Media Poster Cards (PRD §6.3)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 16) {
                    ForEach(filtered) { material in
                        NavigationLink { MaterialDetail(material: material) } label: {
                            posterGridCard(material)
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.97))
                        .contextMenu { courseContextMenu(material) }
                    }
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filtered) { material in
                        NavigationLink { MaterialDetail(material: material) } label: {
                            listRow(material)
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.985))
                        .contextMenu { courseContextMenu(material) }
                    }
                }
            }
            Text("\(filtered.count) 门课程")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Brand.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
        }
    }

    private func posterGridCard(_ material: Material) -> some View {
        let accent = store.preferredTrack(for: material)?.color ?? Brand.cyan
        let phase = store.downloadPhase(for: material.id)
        let available = store.availability(for: material)
        let state = statusInfo(phase: phase, available: available)

        return ZStack(alignment: .bottomLeading) {
            CourseArtwork(
                title: material.title,
                seed: material.id,
                accent: accent,
                size: nil,
                cornerRadius: 20,
                showInitial: false
            )

            // Adaptive poster gradient scrim so title pops cleanly in both Light & Dark!
            LinearGradient(
                colors: [
                    Color.clear,
                    (scheme == .dark ? Color(hex: "080B12") : Color.white).opacity(0.35),
                    (scheme == .dark ? Color(hex: "080B12") : Color.white).opacity(0.95)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(String(material.title.prefix(1)).uppercased())
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(accent)
                        .frame(width: 36, height: 36)
                        .background(Brand.surface.opacity(scheme == .dark ? 0.82 : 0.90), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Spacer()
                    HStack(spacing: 4) {
                        Circle().fill(state.color).frame(width: 6, height: 6)
                        Text(state.short)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Brand.ink)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Brand.surface.opacity(scheme == .dark ? 0.82 : 0.90), in: Capsule())
                }
                Spacer(minLength: 0)
                Text(material.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(material.sentences.count) 句 · \(material.durationLabel)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.muted)
                    .lineLimit(1)
            }
            .padding(12)
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Brand.cardLine, lineWidth: 0.75)
        )
        .shadow(color: Brand.cardShadow, radius: 16, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func listRow(_ material: Material) -> some View {
        let accent = store.preferredTrack(for: material)?.color ?? Brand.cyan
        let phase = store.downloadPhase(for: material.id)
        let available = store.availability(for: material)
        let state = statusInfo(phase: phase, available: available)

        return HStack(spacing: 14) {
            CourseArtwork(
                title: material.title,
                seed: material.id,
                accent: accent,
                size: CGSize(width: 64, height: 64),
                cornerRadius: 14
            )
            VStack(alignment: .leading, spacing: 5) {
                Text(material.title)
                    .listTitle()
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(material.sections.count) 小节 · \(material.sentences.count) 句 · \(material.durationLabel)")
                    .font(.system(size: 12))
                    .foregroundStyle(Brand.muted)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(state.color).frame(width: 6, height: 6)
                    Text(state.full)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.color)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentSurface(padding: 12, radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private func courseContextMenu(_ material: Material) -> some View {
        let fav = store.isFavorite(material.id)
        Button {
            store.toggleFavorite(material.id)
            Haptics.selection()
        } label: {
            Label(fav ? "取消收藏课程" : "收藏课程", systemImage: fav ? "star.slash" : "star")
        }
        if store.connected && store.availability(for: material) != .ready && material.media != nil {
            Button { store.download(material) } label: {
                Label("下载到本机", systemImage: "arrow.down.circle")
            }
        }
        if let snapshot = store.snapshot(for: material) {
            Button(role: .destructive) { store.remove(snapshot) } label: {
                Label("移除本机离线文件", systemImage: "trash")
            }
        }
    }

    private func statusInfo(phase: DownloadPhase?, available: OfflineAvailability) -> (short: String, full: String, color: Color) {
        if let phase {
            switch phase {
            case .downloading(let v): return ("\(Int(v * 100))%", "下载中 \(Int(v * 100))%", Brand.cyan)
            case .verifying: return ("校验中", "正在校验 SHA-256", Brand.cyan)
            case .failed: return ("失败", "下载失败 · 可重试", Brand.red)
            }
        }
        switch available {
        case .ready: return ("已离线", "已下载 · 离线可用", Brand.success)
        case .stale(let v): return ("v\(v)", "离线 v\(v) · 可更新", Brand.amber)
        case .notDownloaded: return ("云端", "未下载", Brand.tertiary)
        case .textOnly: return ("文本", "仅文本 · 可预览", Brand.tertiary)
        }
    }

    private func statusBanner(icon: String, title: String, subtitle: String, buttonTitle: String?, action: (() -> Void)?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Brand.cyan)
                .frame(width: 38, height: 38)
                .background(Brand.selection, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.ink)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Brand.muted).lineLimit(2)
            }
            Spacer(minLength: 4)
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .contentSurface(padding: 14, radius: 18)
    }
}
