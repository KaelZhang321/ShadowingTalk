import SwiftUI
import ShadowCore

struct CourseDetailView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    app.detailCourse = nil
                    app.detailError = nil
                    app.selection = app.detailOrigin
                } label: { Label("返回", systemImage: "chevron.left") }
                .buttonStyle(.borderless)
                Spacer()
                Button("换一门可播放课程") {
                    if let rec = app.recommendedPlayable(excludeId: app.detailCourse?.id) {
                        Task { await app.openCourse(rec, origin: .shelf) }
                    }
                }.buttonStyle(.link)
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 10)

            if app.detailLoading {
                VStack(spacing: 14) {
                    ProgressView()
                    Text("正在拉取课程逐句时间轴与字幕…").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = app.detailError {
                EmptyStateView(icon: "exclamationmark.triangle", title: "课程加载失败", subtitle: err,
                               primaryTitle: "重试", primaryAction: {
                                   if let c = app.catalog.first(where: { $0.id == app.progress.last.vid }) {
                                       Task { await app.openCourse(c) }
                                   }
                               },
                               secondaryTitle: "返回语料册", secondaryAction: { app.detailCourse = nil })
            } else if let course = app.detailCourse {
                content(course)
            }
        }
    }

    @ViewBuilder private func content(_ course: Video) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 课程信息头
                HStack(alignment: .top, spacing: 20) {
                    AsyncThumb(urlString: course.thumbnail, baseURL: app.baseURL)
                        .frame(width: 260)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(course.title).font(.title.weight(.bold))
                        Text("\(course.channel) · \(course.level) · \(course.wpm) wpm · 时长 \(course.duration) · 约 \(course.totalSentences) 句")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            BrandBadge(text: course.level, color: Theme.levelColor(course.level))
                            BrandBadge(text: course.topic.isEmpty ? "英语" : course.topic, color: Theme.violet)
                            if course.audioPlayable {
                                BrandBadge(text: course.audioSource == "bilibili" ? "哔哩哔哩音频源 · 可直接播放" : "音频源可播放", color: Theme.teal)
                            } else {
                                BrandBadge(text: "当前服务器无该课音频源", color: Theme.red)
                            }
                        }
                        HStack(spacing: 10) {
                            if let first = course.sections.first {
                                Button(course.audioPlayable ? "开始七步跟读" : "字幕跟读（音频受限）") {
                                    app.startPractice(full: course, section: first, mode: .sevenStep)
                                }
                                .toyPrimary(fontSize: 14)
                                Button {
                                    app.startPractice(full: course, section: first, mode: .freeListen)
                                } label: {
                                    Label("自由精听（AB/全文/精讲）", systemImage: "slider.horizontal.3")
                                }.toyOutline(Theme.primaryBlueDark, fontSize: 14)
                                Button {
                                    app.startPractice(full: course, section: first, mode: .ls100)
                                } label: {
                                    Label("100LS 听说", systemImage: "waveform.and.mic")
                                }.toyOutline(Theme.brandGreenDark, fontSize: 14)
                            }
                            if !course.audioPlayable {
                                Button("换一门可播放课程") {
                                    if let rec = app.recommendedPlayable(excludeId: course.id) {
                                        Task { await app.openCourse(rec, origin: .shelf) }
                                    }
                                }.buttonStyle(.bordered).controlSize(.large)
                            }
                        }.padding(.top, 4)
                    }
                    Spacer()
                }

                SurfaceCard(padding: 14) {
                    Text("全库课程均提供 \(course.sections.count) 个带逐句字幕与词级时间轴的精编小节（可完整七步跟读），以及 \(course.restSections.count) 个时间段区间（支持原声循环泛听，服务端未下发逐句字幕的区间如实标注、不伪造文本）。")
                        .font(.callout).foregroundStyle(.secondary)
                }

                // 精编跟读小节
                VStack(alignment: .leading, spacing: 10) {
                    Text("七步精编跟读小节（\(course.sections.count) 节）").font(.title3.weight(.semibold))
                    ForEach(Array(course.sections.enumerated()), id: \.element.id) { idx, sec in
                        previewRow(course, sec, idx)
                    }
                }

                // 区间泛听小节
                if !course.restSections.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("原声区间循环泛听（\(course.restSections.count) 节 · 无逐句字幕区间）").font(.title3.weight(.semibold))
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                            ForEach(Array(course.restSections.enumerated()), id: \.offset) { _, sec in
                                restRow(course, sec)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 30)
        }
    }

    private func previewRow(_ course: Video, _ sec: CourseSection, _ idx: Int) -> some View {
        let done = app.progress.isDone(course.id, sec.n)
        let sents = sec.sentences
        return SurfaceCard(padding: 14) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(Theme.orange.opacity(0.14)).frame(width: 42, height: 42)
                    Text("P\(idx + 1)").font(.headline).foregroundStyle(Theme.orange)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("第 \(sec.n) 节 · \(sec.startLabel)–\(sec.endLabel)").font(.body.weight(.semibold))
                        BrandBadge(text: "\(sents.count) 句 · \(sec.wpm) wpm", color: Theme.teal)
                        if !sec.difficulty.isEmpty { BrandBadge(text: sec.difficulty, color: .secondary) }
                        if done { Label("已完成", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.teal) }
                    }
                    Text(sents.first?.text ?? "点击开始跟读").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("自由精听") {
                    app.startPractice(full: course, section: sec, mode: .freeListen)
                }.buttonStyle(.bordered)
                Button("100LS") {
                    app.startPractice(full: course, section: sec, mode: .ls100)
                }.buttonStyle(.bordered)
                Button(done ? "再练一遍" : "七步跟读") {
                    app.startPractice(full: course, section: sec, mode: .sevenStep)
                }.buttonStyle(.borderedProminent).tint(done ? Theme.teal : Theme.orange)
            }
        }
    }

    private func restRow(_ course: Video, _ sec: CourseSection) -> some View {
        let done = app.progress.isDone(course.id, sec.n)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("第 \(sec.n) 节 · \(sec.startLabel)–\(sec.endLabel)").font(.callout.weight(.medium))
                    if done { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.teal) }
                }
                Text("\(sec.durationSec > 0 ? String(format: "%.0f", sec.durationSec) : "—")s · \(sec.wpm) wpm · \(sec.difficulty) · 区间泛听")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("区间精听") { startSegmentOnly(course, sec) }.buttonStyle(.bordered)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.stroke))
    }

    private func startSegmentOnly(_ course: Video, _ sec: CourseSection) {
        let fullSec = CourseSection(id: sec.id, n: sec.n, startMs: sec.startMs, endMs: sec.endMs,
                              startLabel: sec.startLabel, endLabel: sec.endLabel, durationSec: sec.durationSec,
                              sentenceCount: sec.sentenceCount, wpm: sec.wpm, level: sec.level,
                              levelBasis: sec.levelBasis, difficulty: sec.difficulty, changes: sec.changes, sentences: [])
        let session = PracticeSession(app: app, full: course, section: fullSec)
        app.activePractice?.stopAll()
        app.activePractice = session
        app.selection = .practice
        session.onEnter()
    }
}
