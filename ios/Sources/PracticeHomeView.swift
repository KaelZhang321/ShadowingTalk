import SwiftUI

/// Nexus 跟读 tab: a focused entry into the training workbench.
struct PracticeHomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.appReduceMotion) private var reduceMotion
    @Binding var tab: AppTab

    private var courses: [Material] {
        var ids = Set<String>()
        return (store.materials + store.visibleOffline.map(\.material))
            .filter { ids.insert($0.id).inserted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    private var continuation: Material? { store.lastMaterial ?? store.visibleOffline.first?.material }

    var body: some View {
        PageScroll(spacing: 22) {
            header
            if let material = continuation {
                continueCard(material)
            } else {
                emptyCard
            }
            modeRow
            courseList
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { if store.configured && !store.loading && store.materials.isEmpty { await store.refresh() } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SHADOWING STUDIO")
                .font(.caption2.weight(.bold)).tracking(2.2)
                .foregroundStyle(Brand.green)
            Text("跟读")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Brand.ink)
            Text("先听清，再开口。让每句话都变成你的表达。")
                .font(.subheadline).foregroundStyle(Brand.muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var modeRow: some View {
        HStack(spacing: 12) {
            modeCard("七步跟读", subtitle: "精听 · 拆解 · 跟读", icon: "waveform.path", color: Brand.green)
            modeCard("100LS 五阶段", subtitle: "盲听 · 字幕 · 片段 · 97 遍", icon: "repeat", color: Brand.violet)
        }
    }

    private func modeCard(_ title: String, subtitle: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(color)
                .frame(width: 38, height: 38)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
            Text(subtitle).font(.caption2).foregroundStyle(Brand.muted).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard).stroke(Brand.line, lineWidth: AppMetrics.hairline))
    }

    private func continueCard(_ material: Material) -> some View {
        let study = studyMaterial(material)
        let progress = store.progress[store.progressKey(study, scope: "__full__")] ?? LocalProgress()
        let step = min(max(0, progress.step), progress.track.names.count - 1)
        let usable = store.availability(for: material) != .textOnly && store.availability(for: material).isUsable

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("继续训练").font(.caption.weight(.bold)).tracking(1.4).foregroundStyle(Brand.green)
                Spacer()
                Text(progress.track.title).font(.caption2.weight(.bold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .foregroundStyle(progress.track.color)
                    .background(progress.track.color.opacity(0.14), in: Capsule())
            }
            Text(material.title).font(.title2.weight(.semibold)).foregroundStyle(Brand.ink)
            HStack(spacing: 12) {
                Label("第 \(step + 1) 步 · \(progress.track.names[step])", systemImage: "waveform")
                    .font(.footnote.weight(.medium)).foregroundStyle(Brand.muted)
                Spacer()
                Text("\(step + 1) / \(progress.track.names.count)")
                    .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Brand.muted)
            }
            ProgressView(value: Double(step + 1), total: Double(progress.track.names.count))
                .tint(progress.track.color)
            if usable {
                NavigationLink { PracticeView(material: study, section: nil, initialTrack: progress.track) } label: {
                    Label("进入跟读工作台", systemImage: "waveform.badge.mic")
                }.buttonStyle(PrimaryButtonStyle())
            } else {
                NavigationLink { MaterialDetail(material: material) } label: {
                    Label("查看课程并下载", systemImage: "arrow.down.circle")
                }.buttonStyle(PrimaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(
            LinearGradient(colors: [Brand.surface, progress.track.color.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(progress.track.color.opacity(0.28), lineWidth: AppMetrics.hairline))
        .shadow(color: progress.track.color.opacity(0.16), radius: 22, y: 10)
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "waveform.circle").font(.system(size: 34, weight: .light)).foregroundStyle(Brand.green)
            Text("还没有可训练的课程").font(.headline).foregroundStyle(Brand.ink)
            Text("在 Mac 上传课程后，这里会显示可离线跟读的内容。").font(.footnote).foregroundStyle(Brand.muted)
            Button("去学习库") { tab = .courses }.buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard).stroke(Brand.line, lineWidth: AppMetrics.hairline))
    }

    private var courseList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("选择课程").font(.title3.weight(.semibold)).foregroundStyle(Brand.ink)
                Spacer()
                Button("学习库 →") { tab = .courses }
                    .font(.footnote.weight(.medium)).foregroundStyle(Brand.green).frame(minHeight: AppMetrics.touch)
            }
            if courses.isEmpty {
                Text("连接资料库并刷新后，课程会出现在这里。").font(.footnote).foregroundStyle(Brand.muted)
            } else {
                VStack(spacing: 10) {
                    ForEach(courses) { material in
                        NavigationLink { MaterialDetail(material: material) } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14)
                                        .fill(LinearGradient(colors: [Brand.green.opacity(0.30), Brand.violet.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    Text(String(material.title.prefix(1)))
                                        .font(.system(size: 26, weight: .bold, design: .rounded))
                                        .foregroundStyle(Brand.ink)
                                }.frame(width: 64, height: 64)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(material.title).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                    Text("\(material.sections.count) 小节 · \(material.sentences.count) 句")
                                        .font(.caption).foregroundStyle(Brand.muted)
                                    if let track = store.preferredTrack(for: material) {
                                        Text(track.title).font(.caption2.weight(.semibold)).foregroundStyle(track.color)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Brand.surface, in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
                            .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard).stroke(Brand.line, lineWidth: AppMetrics.hairline))
                            .contentShape(RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
                        }.buttonStyle(PressScaleButtonStyle(scale: 0.98))
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: courses.count)
    }

    private func studyMaterial(_ material: Material) -> Material {
        if case .stale = store.availability(for: material) { return store.snapshot(for: material)?.material ?? material }
        return material
    }
}
