import SwiftUI
import ShadowCore

struct CourseDetailView: View {
    @EnvironmentObject var app: AppState
    @State private var repairingCaptions = false
    @State private var captionRepairText = ""
    @State private var zhGenerating = false
    @State private var zhStatusText = ""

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
                                Button {
                                    app.startPractice(full: course, section: first)
                                } label: {
                                    Label(course.audioPlayable
                                          ? (app.learningTrack == .sevenStep ? "开始七步跟读" : "开始 100LS 练习")
                                          : "字幕学习（音频受限）",
                                          systemImage: app.learningTrack == .sevenStep ? "list.number" : "repeat.1.circle")
                                }
                                .toyPrimary(fontSize: 14)
                                .help("当前全站模式为「\(app.learningTrack.fullTitle)」，如需更换请回首页右上角切换")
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

                if course.isCustomImport {
                    SurfaceCard(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: "captions.bubble.fill").foregroundStyle(Theme.brandGreen)
                                Text("字幕与切句状态").font(.headline)
                                BrandBadge(text: course.captionVersion >= 2 ? "已词级对齐 v\(course.captionVersion)" : (course.captionsKind.isEmpty ? "字幕源待确认" : course.captionsKind),
                                           color: course.captionVersion >= 2 ? Theme.brandGreen : Theme.amber)
                            }
                            Text("字幕优先使用 YouTube 人工 CC（含词级时间轴）并与口播局部对齐；无官方字幕时用本机 faster-whisper 识别，句尾硬夹到下一句起音前，避免多带下一句单词。")
                                .font(.callout).foregroundStyle(.secondary)
                            if !captionRepairText.isEmpty {
                                Label(captionRepairText, systemImage: repairingCaptions ? "arrow.triangle.2.circlepath" : "info.circle")
                                    .font(.caption).foregroundStyle(Theme.brandGreenDark)
                            }
                            if !zhStatusText.isEmpty {
                                Label(zhStatusText, systemImage: "character.bubble.zh")
                                    .font(.caption).foregroundStyle(Theme.primaryBlueDark)
                            }
                            HStack(spacing: 12) {
                                Button {
                                    startRepairCaptions(course)
                                } label: {
                                    Label(repairingCaptions ? "正在重校字幕…" : "重新获取并重校字幕", systemImage: "arrow.clockwise")
                                }
                                .buttonStyle(.bordered).disabled(repairingCaptions)
                                Button {
                                    startZhTranslation(course)
                                } label: {
                                    Label(zhGenerating ? "正在生成中文字幕…" : "生成 / 补全中文字幕", systemImage: "globe")
                                }
                                .buttonStyle(.bordered).disabled(zhGenerating)
                                Text("100LS 第2遍会自动生成中文字幕").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    SurfaceCard(padding: 14) {
                        Text("本课共 \(course.sections.count) 个带逐句字幕与词级时间轴的小节（按「\(app.learningTrack.fullTitle)」模式学习），另有 \(course.restSections.count) 个原声区间工具（可用于循环泛听磨耳朵）。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }

                // 精编跟读小节
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(app.learningTrack.fullTitle) · 逐句字幕小节（\(course.sections.count) 节）").font(.title3.weight(.semibold))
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
                Button(app.learningTrack == .sevenStep ? (done ? "再练一遍" : "七步跟读") : "练本节") {
                    app.startPractice(full: course, section: sec)
                }.buttonStyle(.borderedProminent).tint(done ? Theme.teal : Theme.brandGreen)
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

    private func startRepairCaptions(_ course: Video) {
        repairingCaptions = true
        captionRepairText = "已提交字幕重校任务，正在优先拉取 YouTube 官方字幕并做词级对齐…"
        Task {
            do {
                let jobId = try await APIClient.shared.repairCaptions(app.baseURL, videoId: course.id)
                var done = false
                for _ in 0..<600 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if let j = try? await APIClient.shared.importJobStatus(app.baseURL, jobId: jobId) {
                        captionRepairText = j.message.isEmpty ? j.stage : j.message
                        if j.status == "done" {
                            done = true
                            captionRepairText = "字幕重校完成，正在刷新课程字幕…"
                            break
                        } else if j.status == "error" {
                            captionRepairText = "重校未完成：\(j.message)"
                            done = true
                            break
                        }
                    }
                }
                if done {
                    await app.refreshHealthAndCatalog()
                    await app.openCourse(course, origin: app.detailOrigin)
                }
            } catch {
                captionRepairText = "重校字幕失败：\(error.localizedDescription)"
            }
            repairingCaptions = false
        }
    }

    private func startZhTranslation(_ course: Video) {
        zhGenerating = true
        zhStatusText = "正在调用本机模型离线翻译中文字幕…"
        Task {
            do {
                var p = try await APIClient.shared.translateZh(app.baseURL, videoId: course.id)
                zhStatusText = "中文字幕：\(p.done)/\(max(1, p.total))"
                while p.running {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if let q = try? await APIClient.shared.fetchZhProgress(app.baseURL, videoId: course.id) {
                        p = q
                        zhStatusText = q.error.isEmpty ? "中文字幕：\(q.done)/\(max(1, q.total))" : "翻译提示：\(q.error)"
                    } else { break }
                }
                zhStatusText = "中文字幕已更新（\(p.done)/\(max(1, p.total)) 句），进入 100LS 第2遍即可查看。"
                await app.openCourse(course, origin: app.detailOrigin)
            } catch {
                zhStatusText = "中文字幕生成失败（请确认 Ollama 已安装运行及翻译模型）：\(error.localizedDescription)"
            }
            zhGenerating = false
        }
    }

    private func startSegmentOnly(_ course: Video, _ sec: CourseSection) {
        let fullSec = CourseSection(id: sec.id, n: sec.n, startMs: sec.startMs, endMs: sec.endMs,
                              startLabel: sec.startLabel, endLabel: sec.endLabel, durationSec: sec.durationSec,
                              sentenceCount: sec.sentenceCount, wpm: sec.wpm, level: sec.level,
                              levelBasis: sec.levelBasis, difficulty: sec.difficulty, changes: sec.changes, sentences: [])
        let session = PracticeSession(app: app, full: course, section: fullSec, mode: .freeListen)
        app.activePractice?.stopAll()
        app.activePractice = session
        app.detailCourse = course
        app.selection = .practice
        app.saveLastSession(LastSession(vid: course.id, sec: fullSec.n, s: 0, step: 0, quick: false, isRest: true, restIndex: 0))
        session.onEnter()
    }
}
