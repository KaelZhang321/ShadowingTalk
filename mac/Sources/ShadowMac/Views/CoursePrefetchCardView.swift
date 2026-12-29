import SwiftUI
import ShadowCore

/// 课程详情页「学习素材与智能预取」卡片：展示本课音频缓存、服务端缓存与中文、后续课程预取状态与开关。
struct CoursePrefetchCardView: View {
    @EnvironmentObject var app: AppState
    let course: Video
    @ObservedObject var prefetch: CoursePrefetchManager

    private var st: CoursePrefetchManager.CoursePrefetchStatus { prefetch.status(for: course.id) }
    private var sc: CourseCacheStatus { prefetch.serverCache[course.id] ?? CourseCacheStatus() }
    private var zhDone: Int { CourseDirectory.zhReadyCount(course.sections) }
    private var zhTotal: Int { max(course.totalSentences, CourseDirectory.sentenceCount(course.sections)) }

    var body: some View {
        SurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Theme.primaryBlue.opacity(0.12)).frame(width: 36, height: 36)
                        Image(systemName: "bolt.horizontal.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.primaryBlue)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("学习素材与智能预取").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                            if st.running {
                                BrandBadge(text: "后台处理中", color: Theme.primaryBlue)
                            } else if st.audioCached {
                                BrandBadge(text: "音频已就绪", color: Theme.brandGreen)
                            }
                        }
                        Text("开始学习后，后台自动缓存本课音频与字幕，并按学习列表顺序预取后续课程的音频与课程数据。")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        prefetch.runNow(course: course, includeNext: prefetch.prefetchNextEnabled)
                    } label: {
                        Label(st.running ? "正在预取…" : "立即预取", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.bordered)
                    .disabled(st.running)
                }

                HStack(spacing: 8) {
                    Label(st.audioCached ? "本机音频已缓存" : (st.audioText.isEmpty ? "本机音频待缓存（开始学习自动缓存）" : st.audioText),
                          systemImage: st.audioCached ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(.caption).foregroundStyle(st.audioCached ? Theme.brandGreenDark : Theme.textSecondary)
                    if st.audioFraction > 0 && st.audioFraction < 1 {
                        ProgressView(value: st.audioFraction).frame(width: 110)
                    }
                    Spacer()
                    if sc.serverAudioCached {
                        BrandBadge(text: sc.serverAudioMB > 0 ? String(format: "服务端音频已落地 %.0f MB", sc.serverAudioMB) : "服务端音频已就绪", color: Theme.brandGreen)
                    }
                    if sc.overrideCached {
                        BrandBadge(text: "已用自定义素材", color: Theme.primaryBlue)
                    }
                }

                if !st.zhText.isEmpty {
                    Text(st.zhText).font(.caption).foregroundStyle(Theme.brandGreenDark)
                } else if zhTotal > 0 {
                    Text(CoursePrefetchPlanner.zhStatusLabel(done: zhDone, total: zhTotal, running: false))
                        .font(.caption).foregroundStyle(zhDone >= zhTotal ? Theme.brandGreenDark : Theme.textSecondary)
                }

                if !st.nextCoursesText.isEmpty {
                    Label(st.nextCoursesText, systemImage: "forward.frame").font(.caption).foregroundStyle(Theme.primaryBlueDark)
                }

                HStack(spacing: 18) {
                    Toggle("自动预取当前课", isOn: $prefetch.autoPrefetchEnabled).font(.caption)
                    Toggle("预取后续课程", isOn: $prefetch.prefetchNextEnabled).font(.caption)
                    HStack(spacing: 5) {
                        Text("数量").font(.caption).foregroundStyle(Theme.textSecondary)
                        Stepper("\(prefetch.prefetchCount) 门", value: $prefetch.prefetchCount, in: 0...5)
                            .font(.caption).frame(width: 110)
                    }
                    Spacer()
                }
            }
        }
        .onAppear {
            // 进入课程详情且尚未跑过状态时，刷新一次服务端缓存状态
            Task { await prefetch.refreshServerStatus(vid: course.id) }
        }
    }
}
