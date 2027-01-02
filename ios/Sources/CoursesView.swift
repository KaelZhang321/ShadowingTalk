import SwiftUI

/// Nexus Library tab: Shadowing Library.
struct CoursesView: View {
    @EnvironmentObject private var store: LibraryStore
    @Binding var tab: AppTab
    @Binding var filter: CourseFilter
    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var query = ""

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
            case .fromMac: return !material.isDemo
            }
        }
    }

    private var emptyDescription: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "没有找到匹配的素材。试试课程名、小节、英文句子或中文关键词。"
        }
        switch filter {
        case .all: return "还没有课程。在 Mac 上选一门课，点「发送到手机」。"
        case .studying: return "还没有在学课程。打开一门课开始跟读后，会出现在这里。"
        case .downloaded: return "还没有已下载可离线的课程。打开课程详情下载媒体后再练习。"
        case .fromMac: return "还没有来自 Mac 的课程。连接资料库或上传 Mac 课程后刷新。"
        }
    }

    var body: some View {
        PageScroll(spacing: 20) {
            header
            searchField
            filterCapsules
            stateSection
            footerSection
        }
        .navigationTitle("学习库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { if store.configured { await store.refresh() } }
        .task { if store.configured && !store.loading && store.materials.isEmpty { await store.refresh() } }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("SHADOWING LIBRARY")
                    .font(.caption2.weight(.bold)).tracking(2.2).foregroundStyle(Brand.green)
                Text("学习库")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.ink)
                Text("找到下一段想跟读的声音。")
                    .font(.subheadline).foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                NavigationLink { UploadGuide() } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.green)
                        .frame(width: 44, height: 44)
                        .background(Brand.surface, in: Circle())
                        .overlay(Circle().stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.95))
                .accessibilityLabel("上传指南")
                Button { Task { await store.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(width: 44, height: 44)
                        .background(Brand.surface, in: Circle())
                        .overlay(Circle().stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.95))
                .disabled(store.loading || !store.configured)
                .opacity((store.loading || !store.configured) ? 0.4 : 1)
                .accessibilityLabel("刷新学习库")
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.green)
            TextField("搜索标题、句子或关键词", text: $query)
                .font(.system(size: 15)).foregroundStyle(Brand.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !query.isEmpty {
                Button { withAnimation(.easeOut(duration: 0.18)) { query = "" } } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Brand.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, 14).padding(.trailing, query.isEmpty ? 14 : 2)
        .frame(height: 50)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
        .shadow(color: Color.black.opacity(0.10), radius: 12, x: 0, y: 5)
    }

    private var filterCapsules: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(CourseFilter.allCases) { item in
                    let selected = filter == item
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { filter = item }
                        Haptics.selection()
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selected ? Brand.green : Brand.muted)
                            .padding(.horizontal, 16).frame(minHeight: 42)
                            .background(selected ? Brand.selection : Brand.surface2, in: Capsule())
                            .overlay(Capsule().stroke(selected ? Brand.green.opacity(0.45) : Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
                            .shadow(color: selected ? Brand.green.opacity(0.22) : .clear, radius: 8, x: 0, y: 3)
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder private var stateSection: some View {
        ConnectionStatus()
        if store.loading {
            HStack(spacing: 10) {
                ProgressView().tint(Brand.green)
                Text("正在读取云库…").font(.subheadline).foregroundStyle(Brand.muted)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        }
        if !store.configured {
            nexusNoticeCard(icon: "link.badge.plus", title: "先连接私人资料库",
                            message: "配置服务根地址与访问令牌后，就能读到 Mac 上的真实课程、字幕与标注。",
                            actionTitle: "前往我的，配置服务") {
                tab = .profile
            }
        } else if store.connectionError != nil {
            nexusNoticeCard(icon: "wifi.exclamationmark", title: "云库自动重连中",
                            message: "暂时连接不上私人资料库，后台会自动重试；离线课程仍可使用。")
        } else if store.connected && store.materials.isEmpty {
            nexusNoticeCard(icon: "tray", title: "云库还没有课程",
                            message: "在 Mac 上选择课程并发送到手机，然后回来刷新。", actionTitle: "刷新") {
                Task { await store.refresh() }
            }
        }
        if filtered.isEmpty && !store.loading {
            VStack(spacing: 14) {
                Image(systemName: query.isEmpty ? "books.vertical" : "magnifyingglass")
                    .font(.system(size: 30, weight: .medium)).foregroundStyle(Brand.green)
                Text(emptyDescription)
                    .font(.subheadline).foregroundStyle(Brand.muted).multilineTextAlignment(.center)
                    .lineSpacing(4)
                if !query.isEmpty || filter != .all {
                    Button("清除搜索与筛选") { query = ""; filter = .all }.buttonStyle(SecondaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 16)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard, style: .continuous).stroke(Brand.line, lineWidth: AppMetrics.hairline))
        } else if !filtered.isEmpty {
            LazyVStack(spacing: 12) {
                ForEach(filtered) { material in
                    NavigationLink {
                        MaterialDetail(material: material)
                    } label: {
                        libraryCard(material)
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.985))
                }
            }
        }
    }

    private func libraryCard(_ material: Material) -> some View {
        let accent = store.preferredTrack(for: material)?.color ?? Brand.green
        let phase = store.downloadPhase(for: material.id)
        let available = store.availability(for: material)
        let initial = String(material.title.prefix(1))
        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.92), Brand.stageBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().fill(Color.white.opacity(0.12)).frame(width: 52, height: 52).blur(radius: 10).offset(x: 18, y: -20)
                Text(initial)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.96))
                VStack { Spacer(); HStack { Spacer(); Image(systemName: "play.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white.opacity(0.85)) } }.padding(9)
            }
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: AppMetrics.hairline))
            .shadow(color: accent.opacity(0.25), radius: 8, x: 0, y: 4)
            VStack(alignment: .leading, spacing: 5) {
                Text(material.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Brand.ink).lineLimit(2).multilineTextAlignment(.leading)
                Text(cardMeta(material))
                    .font(.system(size: 12)).foregroundStyle(Brand.muted).lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(stateColor(material, phase: phase, available: available)).frame(width: 6, height: 6)
                    Text(stateText(material, phase: phase, available: available))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(stateColor(material, phase: phase, available: available))
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted.opacity(0.8))
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Brand.surface, Brand.surface2.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
        .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func cardMeta(_ material: Material) -> String {
        let source = material.isDemo ? "原创文本" : "来自 Mac"
        let track = store.preferredTrack(for: material)?.title
        let duration = material.durationLabel
        return [track, source, "\(material.sentences.count) 句", duration.isEmpty ? nil : duration].compactMap { $0 }.joined(separator: " · ")
    }

    private func stateText(_ material: Material, phase: DownloadPhase?, available: OfflineAvailability) -> String {
        if let phase {
            switch phase {
            case .downloading(let value): return "下载中 \(Int(value * 100))%"
            case .verifying: return "校验中"
            case .failed: return "下载失败 · 可重试"
            }
        }
        switch available {
        case .textOnly: return "仅文本 · 可预览"
        case .ready: return "已下载 · 离线可用"
        case .stale(let version): return "离线 v\(version) · 可更新"
        case .notDownloaded: return "未下载 · 在线可听"
        }
    }

    private func stateColor(_ material: Material, phase: DownloadPhase?, available: OfflineAvailability) -> Color {
        if let phase {
            switch phase {
            case .failed: return Brand.red
            default: return Brand.info
            }
        }
        switch available {
        case .ready: return Brand.green
        case .stale: return Brand.amber
        case .notDownloaded: return Brand.muted
        case .textOnly: return Brand.muted
        }
    }

    private func nexusNoticeCard(icon: String, title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(Brand.green)
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Brand.ink)
            }
            Text(message).font(.system(size: 13)).foregroundStyle(Brand.muted).lineSpacing(4)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(SecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard, style: .continuous).stroke(Brand.line, lineWidth: AppMetrics.hairline))
    }

    private var footerSection: some View {
        VStack(spacing: 12) {
            HStack {
                Text("\(filtered.count) 门课程 · 来自 Mac 的资料库")
                    .font(.system(size: 12)).foregroundStyle(Brand.muted)
                Spacer()
                NavigationLink("上传方法") { UploadGuide() }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.green)
                    .frame(minHeight: 44)
            }
            Button {
                Task { await store.refresh() }
            } label: {
                Label("刷新真实云库", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(store.loading || !store.configured)
        }
    }
}
