import SwiftUI

/// Parrot Shadowing 2.0 — Practice Studio (Live Spherical Wave 0.8:1 Method Cards)
struct PracticeHomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appReduceMotion) private var reduceMotion
    @Binding var tab: AppTab

    @State private var selectedMethod: LearningTrack = .seven
    @State private var showCoursePicker = false
    @State private var isVisible = false
    @State private var pendingLaunchTarget: LaunchTarget?
    @State private var launchTarget: LaunchTarget?

    private struct LaunchTarget: Identifiable, Hashable {
        let id = UUID()
        let material: Material
        let track: LearningTrack
    }

    private var courses: [Material] {
        var ids = Set<String>()
        return (store.materials + store.visibleOffline.map(\.material))
            .filter { ids.insert($0.id).inserted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    private var continuation: Material? { store.lastMaterial ?? store.visibleOffline.first?.material }

    var body: some View {
        PageScroll(spacing: 26, accent: selectedMethod.color) {
            header
                .staggeredEntrance(0)
            methodSelector
                .staggeredEntrance(1)
            if let material = continuation {
                resumeSection(material)
                    .staggeredEntrance(2)
            }
            yourCoursesSection
                .staggeredEntrance(3)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: selectedMethod)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { if store.configured { await store.refresh() } }
        .navigationDestination(item: $launchTarget) { target in
            let study = studyMaterial(target.material)
            if store.availability(for: target.material) != .textOnly && store.availability(for: target.material).isUsable {
                PracticeView(material: study, section: nil, initialTrack: target.track)
            } else {
                MaterialDetail(material: target.material)
            }
        }
        .sheet(isPresented: $showCoursePicker, onDismiss: {
            if let pending = pendingLaunchTarget {
                pendingLaunchTarget = nil
                launchTarget = pending
            }
        }) {
            coursePickerSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task { if store.configured && !store.loading && store.materials.isEmpty { await store.refresh() } }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("PRACTICE STUDIO")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.8)
                    .foregroundStyle(selectedMethod.color)
                Text("跟读")
                    .pageTitle()
                    .foregroundStyle(Brand.ink)
            }
            Spacer()
            Button {
                Haptics.selection(); tab = .courses
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 44, height: 44)
                    .background(Brand.surface, in: Circle())
                    .overlay(Circle().stroke(Brand.cardLine, lineWidth: 0.75))
                    .shadow(color: Brand.cardShadow, radius: 10, y: 3)
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.94))
            .accessibilityLabel("搜索学习库")
        }
        .padding(.top, 4)
    }

    // MARK: - Tall 0.8:1 Live Soundwave Method Cards (PRD §5.2)

    private var methodSelector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SELECT YOUR METHOD")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Brand.tertiary)

            HStack(spacing: 12) {
                methodVisualCard(.seven)
                methodVisualCard(.hundred)
            }
        }
    }

    private func methodVisualCard(_ track: LearningTrack) -> some View {
        let isSelected = selectedMethod == track
        return Button {
            Haptics.selection()
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.80)) {
                selectedMethod = track
            }
            if courses.isEmpty {
                tab = .courses
            } else {
                showCoursePicker = true
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // Live animated 3D-feel spherical soundwave equalizer!
                ZStack {
                    SphericalWaveView(
                        accent: track.color,
                        secondary: track == .seven ? Brand.success : Brand.cyan,
                        active: isVisible && tab == .practice && isSelected,
                        particleRings: 3
                    )
                    .frame(height: 118)

                    Image(systemName: track == .seven ? "waveform" : "repeat")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(track.color)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                Spacer(minLength: 8)

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.englishTag)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.ink)
                    Text(track == .seven ? "七步渐进训练" : "沉浸式听说循环")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Brand.muted)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Text("选择课程")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(track.color)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(track.color)
                    }
                    .padding(.top, 6)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .aspectRatio(0.80, contentMode: .fit)
            .background(
                scheme == .dark
                    ? AnyShapeStyle(LinearGradient(
                        colors: [Brand.surface, track.color.opacity(isSelected ? 0.22 : 0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    : AnyShapeStyle(track.softSurface),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(isSelected ? track.color.opacity(scheme == .dark ? 0.60 : 0.42) : (scheme == .dark ? Brand.line : Color.clear), lineWidth: isSelected ? 1.4 : 0.75)
            )
            .shadow(color: isSelected ? track.color.opacity(scheme == .dark ? 0.26 : 0.14) : Brand.cardShadow, radius: isSelected ? 18 : 12, y: 6)
            .scaleEffect(isSelected ? 1.02 : 0.95)
            .opacity(isSelected ? 1.0 : 0.88)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.80), value: isSelected)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.97))
        .accessibilityLabel("\(track.title)，点按选择课程开始训练")
    }

    // MARK: - Resume Section

    private func resumeSection(_ material: Material) -> some View {
        let study = studyMaterial(material)
        let progress = store.progress[store.progressKey(study, scope: "__full__")] ?? LocalProgress()
        let step = min(max(0, progress.step), progress.track.names.count - 1)
        let usable = store.availability(for: material) != .textOnly && store.availability(for: material).isUsable
        let ratio = Double(step + 1) / Double(max(progress.track.names.count, 1))

        return VStack(alignment: .leading, spacing: 12) {
            Text("RESUME")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Brand.tertiary)

            Button {
                Haptics.selection()
                launchTarget = LaunchTarget(material: material, track: progress.track)
            } label: {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        CourseArtwork(
                            title: material.title,
                            seed: material.id,
                            accent: progress.track.color,
                            size: CGSize(width: 62, height: 62),
                            cornerRadius: 16
                        )
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Badge(progress.track.title, color: progress.track.color)
                                Text("\(step + 1) / \(progress.track.names.count)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(Brand.tertiary)
                            }
                            Text(material.title)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(Brand.ink)
                                .lineLimit(1)
                            Text(progress.track.names[step])
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Brand.muted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: usable ? "play.circle.fill" : "arrow.down.circle.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(progress.track.color)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Brand.surface2)
                            Capsule().fill(progress.track.color)
                                .frame(width: max(8, ratio * geo.size.width))
                        }
                    }
                    .frame(height: 5)
                }
                .floatingPanel(padding: 16, radius: 20, accent: progress.track.color)
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.98))
        }
    }

    // MARK: - Your Courses

    private var yourCoursesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("YOUR COURSES")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(Brand.tertiary)
                Spacer()
                Button {
                    tab = .courses
                } label: {
                    HStack(spacing: 3) {
                        Text("探索学习库")
                        Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Brand.cyan)
                    .frame(minHeight: 36)
                }
                .buttonStyle(PressScaleButtonStyle())
            }

            if courses.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("还没有可用课程")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                    Button("前往学习库") { tab = .courses }
                        .buttonStyle(PrimaryButtonStyle())
                }
                .contentSurface(padding: 16, radius: 18)
            } else {
                VStack(spacing: 10) {
                    ForEach(courses) { material in
                        NavigationLink { MaterialDetail(material: material) } label: {
                            courseRow(material)
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.985))
                    }
                }
            }
        }
    }

    private func courseRow(_ material: Material) -> some View {
        let track = store.preferredTrack(for: material) ?? selectedMethod
        let available = store.availability(for: material)
        let isReady = available == .ready
        return HStack(spacing: 14) {
            CourseArtwork(
                title: material.title,
                seed: material.id,
                accent: track.color,
                size: CGSize(width: 64, height: 64),
                cornerRadius: 14
            )
            VStack(alignment: .leading, spacing: 5) {
                Text(material.title)
                    .listTitle()
                    .foregroundStyle(Brand.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text("\(material.sentences.count) 句")
                    Text("·")
                    Text(material.durationLabel)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 4)
            Image(systemName: isReady ? "checkmark.circle.fill" : "arrow.down.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(isReady ? Brand.success : Brand.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentSurface(padding: 12, radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Method Course Picker Sheet

    private var coursePickerSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Badge(selectedMethod.title, color: selectedMethod.color)
                        Text("选择课程立即进入训练")
                            .font(.system(size: 13))
                            .foregroundStyle(Brand.muted)
                    }
                    .padding(.bottom, 4)

                    ForEach(courses) { material in
                        let usable = store.availability(for: material) != .textOnly && store.availability(for: material).isUsable
                        Button {
                            Haptics.selection()
                            pendingLaunchTarget = LaunchTarget(material: material, track: selectedMethod)
                            showCoursePicker = false
                        } label: {
                            HStack(spacing: 12) {
                                CourseArtwork(
                                    title: material.title,
                                    seed: material.id,
                                    accent: selectedMethod.color,
                                    size: CGSize(width: 52, height: 52),
                                    cornerRadius: 12
                                )
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(material.title)
                                        .listTitle()
                                        .foregroundStyle(Brand.ink)
                                        .lineLimit(1)
                                    Text(usable ? "离线就绪 · \(material.sentences.count) 句" : "需先下载 · \(material.sentences.count) 句")
                                        .font(.system(size: 12))
                                        .foregroundStyle(usable ? Brand.success : Brand.muted)
                                }
                                Spacer()
                                Image(systemName: usable ? "play.fill" : "arrow.down.circle")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(selectedMethod.color)
                            }
                            .contentSurface(padding: 12, radius: 16)
                            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.98))
                    }
                }
                .padding(20)
            }
            .background(PageBackdrop(accent: selectedMethod.color))
            .navigationTitle(selectedMethod.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { showCoursePicker = false }
                }
            }
        }
    }

    private func studyMaterial(_ material: Material) -> Material {
        if case .stale = store.availability(for: material) { return store.snapshot(for: material)?.material ?? material }
        return material
    }
}
