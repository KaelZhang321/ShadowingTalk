import SwiftUI
import ShadowCore

struct LoopSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: PracticeSession
    @State private var draft = LoopConfig()

    private let descs = [
        "字幕关闭，只听节奏语调",
        "mumbling：只跟节奏，不求清楚",
        "看原文与音频同时读",
        "延迟 0.5–1 秒紧跟（第 4 步「弄懂原文」在中间）"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("复读遍数配置").font(.title2.weight(.bold))
                Spacer()
                Text("每句共 \(draft.total) 遍自动步骤").font(.callout).foregroundStyle(Theme.orange)
            }

            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LoopConfig.NAMES[i]).font(.headline)
                        Text(descs[i]).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { draft.inc(i, -1) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    Text("\(draft.get(i)) 遍").font(.body.weight(.semibold)).frame(width: 46)
                    Button { draft.inc(i, 1) } label: { Image(systemName: "plus.circle") }.buttonStyle(.borderless)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("快捷配方").font(.headline)
                ForEach(LoopConfig.PRESETS, id: \.1) { name, csv in
                    Button {
                        _ = draft.applyPreset(csv)
                    } label: {
                        HStack {
                            Text(name).foregroundStyle(.primary)
                            Spacer()
                            if draft.csv == csv { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.teal) }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(draft.csv == csv ? Theme.teal.opacity(0.13) : Color.primary.opacity(0.04)))
                    }.buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(.bordered)
                Button("保存并应用") {
                    session.updateLoopCfg(draft)
                    dismiss()
                }.buttonStyle(.borderedProminent).tint(Theme.orange)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear { draft = session.loopCfg }
    }
}

struct AISentenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: PracticeSession

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.aiIsDeep ? "AI 深解（语法 · 连读 · 吞音）" : "AI 整句解析").font(.title2.weight(.bold))
                    Text(session.aiTag).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if session.aiLoading { ProgressView().controlSize(.small) }
                Button { session.aiIsDeep ? session.aiDeepAnalysis() : session.aiExplainSentence() } label: { Label("重新解析", systemImage: "arrow.clockwise") }
                    .buttonStyle(.bordered).disabled(session.aiLoading)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(20).background(Theme.surface)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !session.aiErr.isEmpty {
                        Label(session.aiErr, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(Theme.amber)
                            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Theme.amber.opacity(0.12)))
                    }
                    if let s = session.curSentence {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(s.text).font(.title3.weight(.semibold)).textSelection(.enabled)
                            if !s.zh.isEmpty {
                                Text(s.zh).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.orange.opacity(0.1)))
                    }

                    ForEach(session.aiSections) { sec in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(sec.h).font(.headline).foregroundStyle(Theme.orangeDeep)
                            Text(sec.t).font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.stroke))
                    }

                    DisclosureGroup("查看提示词原文", isExpanded: $session.aiShowPrompt) {
                        Text(session.aiPromptText)
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised))
                    }.font(.caption).foregroundStyle(.secondary)
                }.padding(20)
            }

            HStack {
                if let s = session.curSentence {
                    Button { session.previewSentenceAudio(s) } label: { Label("试听本句原声", systemImage: "play.circle") }
                        .buttonStyle(.bordered)
                }
                Spacer()
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 620)
        .background(Theme.surface2)
    }
}

struct SummarySheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let session: PracticeSession

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 62)).foregroundStyle(Theme.teal)
            VStack(spacing: 6) {
                Text(session.fullCourseMode ? "整课完整学习完成" : (session.P.quick ? "快练 3 步完成" : "本节七步练习完成")).font(.title.weight(.bold))
                Text(session.course.title).font(.headline).foregroundStyle(.secondary).lineLimit(1)
                if session.fullCourseMode {
                    Text("全课完整模式 · 不分小节 · 共 \(session.sentences.count) 句")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.violet)
                }
            }

            SurfaceCard(padding: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    if session.fullCourseMode {
                        Text("完整视频 · \(session.section.startLabel)–\(session.section.endLabel)").font(.body.weight(.semibold))
                        Text("\(session.sentences.count) 个完整句子 · 整课作为一个完整学习单元已学完").font(.callout).foregroundStyle(.secondary)
                        Text("已标记整课完整模式完成（不会拆分或篡改各小节完成状态）；也可选择「留在本句精练」自由回看。")
                            .font(.caption).foregroundStyle(.tertiary)
                    } else {
                        Text("第 \(session.section.n) 节 · \(session.section.startLabel)–\(session.section.endLabel)").font(.body.weight(.semibold))
                        Text("\(session.sentences.count) 个精编句子 · 遍数配方 \(session.loopCfg.slash) · 已计入「已完成小节」")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("「下一句」会继续留在本节循环练；想练新内容推荐「练下一节」，系统按难易交替挑选。")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }

            VStack(spacing: 10) {
                if let next = session.nextSectionCandidate {
                    Button {
                        dismiss()
                        session.switchToSection(next)
                    } label: {
                        Label("练下一节：第 \(next.n) 节（\(next.difficulty) · \(next.wpm) wpm）", systemImage: "arrow.right.circle.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, 4)
                    }.buttonStyle(.borderedProminent).tint(Theme.orange).controlSize(.large)
                }
                HStack(spacing: 12) {
                    if session.fullCourseMode {
                        Button("再从头学一遍全课") {
                            dismiss()
                            session.restartFullCourseFromBeginning()
                        }.buttonStyle(.borderedProminent).tint(Theme.violet)
                    }
                    Button(session.fullCourseMode ? "重练最后一句" : "再练一遍本节") {
                        dismiss()
                        session.P.reset(s: session.fullCourseMode ? max(0, session.sentences.count - 1) : 0, step: 0)
                        session.summaryOpen = false
                        session.startStep()
                    }.buttonStyle(.bordered)
                    Button("留在本句精练") { dismiss() }.buttonStyle(.bordered)
                    Button("回小节列表") {
                        dismiss()
                        app.exitPracticeToShelf()
                    }.buttonStyle(.bordered)
                }
            }
        }
        .padding(28)
        .frame(width: 560)
    }
}
