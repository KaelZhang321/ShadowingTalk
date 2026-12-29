import Foundation
import AppKit
import ShadowCore

/// 学习模式切换与模式内子功能集成审计（`--mode-audit`）。
/// 在独立测试数据目录运行，不触碰用户正式 progress/prefs，使用合成课程与离线会话状态断言，秒级完成。
enum ModeAudit {
    @MainActor private static var failures = 0
    @MainActor private static var totalChecks = 0

    @MainActor
    private static func check(_ cond: Bool, _ name: String, _ detail: String = "") {
        totalChecks += 1
        if !cond { failures += 1 }
        print("[MODE_AUDIT \(cond ? "PASS" : "FAIL")] \(name)\(detail.isEmpty ? "" : ": \(detail)")")
        fflush(stdout)
    }

    private static func makeSentence(_ startMs: Int, _ text: String = "Hello world.") -> Sentence {
        let words = text.split(separator: " ").enumerated().map { WordItem(w: String($0.element), t: $0.offset * 300) }
        return Sentence(text: text, startMs: startMs, endMs: startMs + 1200, durMs: 1200,
                        words: words, changes: [], chunks: [], zh: "你好世界。")
    }

    private static func makeSection(_ n: Int, count: Int, baseMs: Int) -> CourseSection {
        let sents = (0..<count).map { makeSentence(baseMs + $0 * 2000, "Hello world number \($0 + 1).") }
        return CourseSection(id: "sec\(n)", n: n, startMs: baseMs, endMs: baseMs + count * 2000,
                             startLabel: "0:00", endLabel: "0:10", durationSec: Double(count * 2),
                             sentenceCount: sents.count, wpm: 130, level: "B1", levelBasis: "",
                             difficulty: "中等", changes: [], sentences: sents)
    }

    static func startIfRequested() -> Bool {
        guard CommandLine.arguments.contains("--mode-audit") else { return false }
        NSApp.setActivationPolicy(.prohibited)
        Task { @MainActor in
            let ok = await run()
            print(ok ? "MODE_AUDIT_RESULT=PASS" : "MODE_AUDIT_RESULT=FAIL")
            print("MODE_AUDIT_SUMMARY checks=\(totalChecks) failures=\(failures)")
            fflush(stdout)
            exit(ok ? 0 : 1)
        }
        return true
    }

    @MainActor
    private static func run() async -> Bool {
        failures = 0
        totalChecks = 0
        let defs = UserDefaults.standard
        let savedTrack = defs.object(forKey: "shadow.learningTrack")
        defer {
            if let savedTrack { defs.set(savedTrack, forKey: "shadow.learningTrack") }
            else { defs.removeObject(forKey: "shadow.learningTrack") }
        }

        let app = AppState()
        app.engineMode = "local"
        app.baseURL = "http://127.0.0.1:9" // 故意指向不可达端口：所有取流立即快速失败，绝不连生产服务

        let sec1 = makeSection(1, count: 5, baseMs: 10_000)
        let sec2 = makeSection(2, count: 5, baseMs: 30_000)
        let restSec = makeSection(101, count: 0, baseMs: 60_000)
        let course = Video(id: "audit_vid", videoId: "audit_vid", title: "模式审计课程", titleFull: "模式审计课程",
                           speaker: "", channel: "", duration: "1:20", durationSec: 80, viewsLabel: "", uploadDate: "",
                           category: "", level: "B1", wpm: 130, topic: "", topics: [], thumbnail: "", captionsKind: "cc",
                           levelBasis: "", totalSentences: 10, totalSections: 2, audioSource: "youtube", audioPlayable: true,
                           sections: [sec1, sec2], restSections: [restSec])

        // 1. 全局模式切换：应把当前练习会话无缝重建到新轨道同小节同句，而不是置 nil 让工作台变空白页
        app.learningTrack = .sevenStep
        defs.set("sevenStep", forKey: "shadow.learningTrack")
        let s1 = PracticeSession(app: app, full: course, section: sec1, resumeS: 2, mode: .sevenStep)
        app.activePractice = s1
        s1.P.s = 3
        app.setLearningTrack(.ls100)
        check(app.activePractice != nil, "切换全局轨道后保留活动练习会话（不置空）")
        check(app.activePractice?.mode == .ls100, "切换 100LS 后会话模式立即变为 ls100", "actual=\(String(describing: app.activePractice?.mode.rawValue))")
        check(app.activePractice?.section.n == sec1.n && app.activePractice?.P.s == 3,
              "切换轨道后保持同一小节与同一句位置", "sec=\(app.activePractice?.section.n ?? -1) s=\(app.activePractice?.P.s ?? -1)")
        check(app.activePractice.map { !$0.player.isPlaying } ?? false, "后台切轨道重建会话时不自动外放声音")

        // 即使偏好值已经是新轨道，但会话残留旧模式也要纠正
        if let rebuilt = app.activePractice { rebuilt.P.s = 2 }
        app.setLearningTrack(.ls100)
        check(app.activePractice?.mode == .ls100, "偏好同值但模式一致时保持稳定会话")

        // 反向 100LS -> 七步
        app.setLearningTrack(.sevenStep)
        check(app.activePractice?.mode == .sevenStep && app.activePractice?.section.n == sec1.n && app.activePractice?.P.s == 2,
              "100LS 切回七步保持课程小节与句子上下文")

        // 2. 区间自由精听会话切回带字幕普通小节 -> 必须服从全局轨道而非残留 freeListen
        let freeS = PracticeSession(app: app, full: course, section: sec1, resumeS: 0, mode: .freeListen)
        app.activePractice = freeS
        app.learningTrack = .ls100
        freeS.switchToSection(sec2)
        check(app.activePractice?.mode == .ls100 && app.activePractice?.section.n == sec2.n,
              "freeListen 会话切到普通小节回到全局 100LS 轨道", "actual=\(String(describing: app.activePractice?.mode.rawValue))")
        app.activePractice?.stopAll()

        // 3. 区间泛听小节的 LastSession.isRest 保存正确（否则「继续上次学习」找不到区间小节）
        let restS = PracticeSession(app: app, full: course, section: restSec, resumeS: 0, mode: .freeListen)
        app.activePractice = restS
        restS.stopAll()
        check(app.progress.last.isRest && app.progress.last.sec == restSec.n,
              "无字幕区间会话保存 LastSession.isRest = true", "isRest=\(app.progress.last.isRest) sec=\(app.progress.last.sec)")

        // 区间泛听主按钮文案不能写「本句」
        check(!restS.primaryButtonTitle.contains("本句"), "区间泛听主按钮文案不出现「本句」", "actual=\(restS.primaryButtonTitle)")

        // 4. 100LS 盲听阶段：临时亮英文核对后切下一句必须收回英文（C 查看只限本句）
        app.learningTrack = .ls100
        let lsS = PracticeSession(app: app, full: course, section: sec1, resumeS: 1, mode: .ls100)
        lsS.enterLS100Stage(LS100Stage.blindPass.rawValue, autoplay: false)
        lsS.setSubMode(.english)
        lsS.jumpToSentence(2)
        check(lsS.subMode == .hidden && lsS.ls100Progress.sentenceIndex == 2,
              "100LS 第1遍盲听临时亮英文后跳到下一句自动收回英文", "subMode=\(lsS.subMode.rawValue)")

        // 开着 AB 标记时切句仍必须遵守 100LS 字幕与 LS 进度规则（不能被自由精听分支绕过）
        lsS.setSubMode(.english)
        lsS.abLoopOn = true
        lsS.nextSentence()
        check(lsS.subMode == .hidden && lsS.ls100Progress.sentenceIndex == lsS.P.s,
              "100LS 盲听开启 AB 标记时切句仍走 LS100 字幕与进度规则", "subMode=\(lsS.subMode.rawValue) s=\(lsS.P.s) lsIdx=\(lsS.ls100Progress.sentenceIndex)")

        // 5. 100LS 切换阶段清理「选择循环区间」残留状态（否则进新阶段点播放变成选点）
        lsS.enterLS100Stage(LS100Stage.enSubtitle.rawValue, autoplay: false)
        lsS.beginLoopSelection()
        check(lsS.isSelectingLoopRange, "进入选区间后标志为 true（前置条件）")
        lsS.enterLS100Stage(LS100Stage.blindPass.rawValue, autoplay: false)
        check(!lsS.isSelectingLoopRange, "切换 100LS 阶段自动取消选区间模式，避免按钮串成选点")

        // 6. 离开练习页到后台：100LS 跟读倒计时窗口必须停表退出 speak 态，防止后台偷偷计遍并自动响起
        lsS.enterLS100Stage(LS100Stage.segmentDrill.rawValue, autoplay: false)
        lsS.lsPhase = .speak
        lsS.P.playing = false
        lsS.suspendAudioOnBackground()
        check(lsS.lsPhase != .speak && !lsS.player.isPlaying,
              "切走页面到后台时 100LS 跟读窗口停止倒计时并退出 speak 态", "lsPhase=\(lsS.lsPhase.rawValue)")
        lsS.stopAll()

        // 7. 七步难点勾选：进入新用户步骤时按默认初始化，同步骤内不覆盖用户手动勾选
        let s7 = PracticeSession(app: app, full: course, section: sec1, resumeS: 0, mode: .sevenStep)
        s7.jumpToStep(3)
        let default3 = s7.hardChecked
        s7.hardChecked = [0]
        s7.startStep() // 同一步骤刷新不应清掉用户手选
        check(s7.hardChecked == [0], "同一步骤内手动勾选难点不被刷新覆盖")
        s7.jumpToStep(5)
        check(s7.hardChecked != [0] && s7.hardChecked == default3 || s7.hardChecked.count > 1,
              "从第4步（弄懂原文）跳到第6步（单练难点）重新初始化难点勾选", "hard=\(s7.hardChecked.sorted())")

        check(!s7.P.recording && s7.mode == .sevenStep, "七步会话模式保持 sevenStep")
        s7.stopAll()

        // 9. resumeStep 恢复上次七步步骤、快练步骤自动对齐、字幕开关与步骤一致
        let sResume = PracticeSession(app: app, full: course, section: sec1, resumeS: 2, mode: .sevenStep,
                                      resumeStep: 4, autoplayOnEnter: false)
        check(sResume.P.step == 4 && sResume.P.s == 2 && !sResume.P.cc && sResume.subMode == .hidden,
              "恢复七步进度到第5步（不看原文跟读）：步骤、句索引、字幕全对齐", "step=\(sResume.P.step) sub=\(sResume.subMode.rawValue)")
        let sQuickResume = PracticeSession(app: app, full: course, section: sec1, resumeS: 2, quick: true, mode: .sevenStep,
                                           resumeStep: 4, autoplayOnEnter: false)
        check(sQuickResume.P.quick && sQuickResume.P.step == 2 && sQuickResume.subMode == .english,
              "快练模式恢复到非快练步骤时自动对齐到最近快练步骤（第3步同步朗读）", "step=\(sQuickResume.P.step)")
        let sR0 = PracticeSession(app: app, full: course, section: sec1, resumeS: 0, mode: .sevenStep,
                                  resumeStep: 0, autoplayOnEnter: false)
        check(sR0.P.step == 0 && sR0.subMode == .hidden, "恢复到第1步盲听时字幕默认隐藏")

        // 10. exitPracticeToShelf 清理会话引用，侧栏回工作台不会复用僵尸会话
        app.activePractice = sResume
        app.selection = .practice
        app.exitPracticeToShelf()
        check(app.activePractice == nil && app.selection == .shelf && app.detailCourse?.id == course.id,
              "退出练习到小节列表彻底清空 activePractice 并回到课程详情")

        // 11. 区间泛听（无字幕）会话切全局模式仍保持区间 freeListen；带字幕残留 freeListen 会话则重建回全局模式
        let restLive = PracticeSession(app: app, full: course, section: restSec, resumeS: 0, mode: .freeListen)
        app.activePractice = restLive
        app.learningTrack = .sevenStep
        app.setLearningTrack(.ls100)
        check(app.activePractice?.mode == .freeListen && app.learningTrack == .ls100,
              "无字幕区间泛听会话在切换全局轨道时保持区间工具属性")
        app.activePractice?.stopAll()

        let dirtyFree = PracticeSession(app: app, full: course, section: sec1, resumeS: 1, mode: .freeListen)
        app.activePractice = dirtyFree
        app.setLearningTrack(.ls100) // 同值但会话残留 freeListen
        check(app.activePractice?.mode == .ls100 && app.activePractice?.P.s == 1,
              "全局模式同值但残留 freeListen 会话时也能自愈为 100LS")

        // 12. 100LS 整节阶段禁用自由循环工具（开关均不生效、不弹选区间），第3步英文字幕阶段恢复可用
        app.learningTrack = .ls100
        let lsGuard = PracticeSession(app: app, full: course, section: sec1, resumeS: 0, mode: .ls100)
        for st in [LS100Stage.blindPass, .zhSubtitle, .blindHundred] {
            lsGuard.enterLS100Stage(st.rawValue, autoplay: false)
            lsGuard.toggleSingleLoopTool()
            lsGuard.toggleABLoop()
            lsGuard.beginLoopSelection()
            check(!lsGuard.canUseSentenceLoopTools && !lsGuard.loopCurrentSentence && !lsGuard.abLoopOn && !lsGuard.isSelectingLoopRange,
                  "100LS \(st.shortTitle) 禁止单句/AB/区间循环抢占整节流程")
        }
        lsGuard.enterLS100Stage(LS100Stage.enSubtitle.rawValue, autoplay: false)
        check(lsGuard.canUseSentenceLoopTools, "100LS 第3步英文字幕精学允许循环工具")
        lsGuard.beginLoopSelection()
        check(lsGuard.isSelectingLoopRange, "第3步允许进入句子区间选择")
        lsGuard.enterLS100Stage(LS100Stage.blindPass.rawValue, autoplay: false)
        check(!lsGuard.isSelectingLoopRange, "第3步选区间中途切回盲听自动取消选区间")

        // 13. 字幕显隐与词下释义在盲听/中文阶段不泄露英文；选句遵守阶段字幕
        lsGuard.enterLS100Stage(LS100Stage.blindPass.rawValue, autoplay: false)
        lsGuard.setSubMode(.hidden)
        lsGuard.toggleQueueGloss()
        check(lsGuard.subMode == .hidden, "盲听隐藏字幕下点词下释义不泄露英文")
        lsGuard.enterLS100Stage(LS100Stage.zhSubtitle.rawValue, autoplay: false)
        lsGuard.selectQueueSentence(2)
        check(lsGuard.subMode == .chinese, "第2遍中文字幕阶段点选其他卡片保持只显中文")
        lsGuard.toggleQueueGloss()
        check(lsGuard.subMode == .chinese, "第2遍中文字幕阶段点词下释义不误切英文")

        // 14. 暂停清理辅助试听定位标记；session.switchMode 原地模式切换清理循环与字幕
        lsGuard.previewSentenceStartMs = 123_456
        lsGuard.pausePlayback()
        check(lsGuard.previewSentenceStartMs == nil && lsGuard.P.paused, "暂停播放同时取消辅助原声试听标记并进入暂停态")

        let swS = PracticeSession(app: app, full: course, section: sec1, resumeS: 1, mode: .sevenStep, autoplayOnEnter: false)
        swS.loopCurrentSentence = true
        swS.abLoopOn = true
        swS.isSelectingLoopRange = true
        swS.switchMode(.ls100)
        check(swS.mode == .ls100 && !swS.loopCurrentSentence && !swS.abLoopOn && !swS.isSelectingLoopRange,
              "会话内 switchMode 切到 100LS 时彻底清理上一模式循环与选区间状态")
        swS.switchMode(.freeListen)
        check(swS.mode == .freeListen && swS.subMode != .hidden, "switchMode 切到自由精听恢复字幕与自由精听状态")
        swS.switchMode(.sevenStep)
        check(swS.mode == .sevenStep && swS.subMode == (Steps.CC[swS.P.step] ? (swS.subMode == .gloss ? .gloss : .english) : .hidden),
              "switchMode 切回七步按当前步骤恢复字幕显隐")
        swS.stopAll()

        // 15. 收藏与复习工具在各模式下都不改变字幕纯净或卡死状态
        let starLS = PracticeSession(app: app, full: course, section: sec1, resumeS: 0, mode: .ls100, autoplayOnEnter: false)
        starLS.enterLS100Stage(LS100Stage.blindHundred.rawValue, autoplay: false)
        starLS.toggleQueueStar(1)
        check(starLS.subMode == .hidden && starLS.cardNotices[1] != nil, "100LS 第5步收藏按钮发卡片回执且不改变隐藏字幕")
        starLS.toggleQueueStar(1) // 还原收藏，避免残留测试短语
        check(starLS.cardNotices[1] != nil, "取消收藏同样给出原位回执")
        starLS.stopAll()

        // 16. 播放时钟跟播：displaySentenceIndex 优先反映声音所在句；暂停自由精听跟播落定当前句，100LS 整节跟播不污染学习位置
        let ff = PracticeSession(app: app, full: course, section: sec1, resumeS: 0, mode: .freeListen, autoplayOnEnter: false)
        ff.P.s = 1
        ff.rangeDisplayIdx = 4
        check(ff.displaySentenceIndex == 4 && ff.displaySentence?.startMs == ff.sentences[4].startMs,
              "区间跟播时右侧当前句下标优先取正在发声句（displaySentenceIndex）")
        ff.pausePlayback()
        check(ff.rangeDisplayIdx == nil && ff.P.s == 4,
              "自由精听区间跟播中暂停：退出跟播且把当前选中句落定到刚听到的句子", "s=\(ff.P.s)")
        ff.stopRangeFollow()

        let lff = PracticeSession(app: app, full: course, section: sec1, resumeS: 1, mode: .ls100, autoplayOnEnter: false)
        lff.enterLS100Stage(LS100Stage.blindPass.rawValue, autoplay: false)
        lff.rangeDisplayIdx = 3
        check(lff.displaySentenceIndex == 3 && lff.subMode == .hidden, "100LS 盲听整节跟播右栏跟到第4句且字幕仍隐藏")
        lff.pausePlayback()
        check(lff.rangeDisplayIdx == nil && lff.P.s == 1 && lff.subMode == .hidden,
              "100LS 整节跟播暂停退出跟播但不篡改原书学习位置 P.s 与隐藏字幕", "s=\(lff.P.s)")
        lff.stopAll()
        ff.stopAll()

        // 17. 100LS 第2遍中文字幕就绪闸门：本节中文字幕未全部就绪时挂起播放，补齐后自动放行，暂停可取消
        var secZh = makeSection(3, count: 5, baseMs: 90_000)
        secZh.sentences[4].zh = ""
        let zhS = PracticeSession(app: app, full: course, section: secZh, resumeS: 0, mode: .ls100, autoplayOnEnter: false)
        zhS.enterLS100Stage(LS100Stage.zhSubtitle.rawValue, autoplay: false)
        check(zhS.sectionZhReadyCount == 4 && zhS.shouldHoldZhPlayback,
              "第2遍本节 4/5 句有中文时判定为未就绪并触发播放拦截")
        zhS.beginZhWaitForCurrentSection()
        check(zhS.waitingForZhSubtitles && !zhS.player.isPlaying && !zhS.P.playing && zhS.subMode == .chinese,
              "字幕未就绪进入等待态：暂停声音/画面且只显示中文字幕")
        check(!zhS.tryAutoStartAfterZhMerge() && zhS.waitingForZhSubtitles,
              "仍缺中文字幕句时轮询合并不触发自动起播")
        zhS.zhAllowPlayEarly = true
        check(!zhS.shouldHoldZhPlayback, "用户显式选择「不等字幕直接播放」后放行")
        zhS.zhAllowPlayEarly = false
        check(zhS.shouldHoldZhPlayback, "未放行状态恢复后仍继续等待字幕")
        zhS.section.sentences[4].zh = "你好世界第五句。"
        check(zhS.isCurrentSectionZhReady && zhS.tryAutoStartAfterZhMerge() && !zhS.waitingForZhSubtitles,
              "本节中文全部补齐后自动结束等待并放行起播")
        zhS.stopAll()
        zhS.section.sentences[2].zh = ""
        zhS.beginZhWaitForCurrentSection()
        check(zhS.waitingForZhSubtitles, "再次缺句可重新进入等待态")
        zhS.pausePlayback()
        check(!zhS.waitingForZhSubtitles, "用户主动暂停时取消字幕等待挂起，不后台自动偷播")
        zhS.stopAll()

        // 18. 原视频画面就绪闸门：画面未 readyToPlay/首帧未上屏时不先放声音，画面就绪自动续播，可取消/可显式放行/失败回退纯音频
        let vg = PracticeSession(app: app, full: course, section: sec1, resumeS: 0, mode: .ls100, autoplayOnEnter: false)
        vg.enterLS100Stage(LS100Stage.blindPass.rawValue, autoplay: false)
        check(!vg.shouldHoldOriginalVideo, "未挂载视频组件（默认 expected=false）时不触发画面闸门拦截")
        vg.videoGateLoadingStarted(expected: true)
        check(vg.shouldHoldOriginalVideo && vg.originalVideoPreparing && !vg.originalVideoReady,
              "原视频开始准备后进入未就绪态并开启画面闸门")
        vg.playLS100Range()
        check(vg.waitingForOriginalVideo && !vg.player.isPlaying && !vg.P.playing && vg.primaryButtonTitle == "画面准备中…",
              "画面准备中调用整节播放被挂起：不偷放声音且主按钮显示画面准备中")
        vg.pausePlayback()
        check(!vg.waitingForOriginalVideo, "画面等待中用户点暂停可取消挂起")
        vg.videoGateLoadingStarted(expected: true)
        var firedOnVideoReady = 0
        _ = vg.holdPlaybackForOriginalVideo { firedOnVideoReady += 1 }
        vg.videoGateBecameReady()
        check(firedOnVideoReady == 1 && !vg.waitingForOriginalVideo && !vg.shouldHoldOriginalVideo && vg.originalVideoReady,
              "原视频首帧就绪回调后一次性执行挂起的播放动作并撤掉闸门")
        vg.videoGateBecameReady()
        check(firedOnVideoReady == 1, "重复收到画面就绪回调不会重复起播")

        vg.videoGateLoadingStarted(expected: true)
        var cancelledFire = 0
        _ = vg.holdPlaybackForOriginalVideo { cancelledFire += 1 }
        vg.pausePlayback()
        vg.videoGateBecameReady()
        check(cancelledFire == 0 && !vg.waitingForOriginalVideo, "画面等待挂起被取消后即使画面随后就绪也不偷播")

        vg.videoGateLoadingStarted(expected: true)
        var earlyFire = 0
        _ = vg.holdPlaybackForOriginalVideo { earlyFire += 1 }
        vg.playIgnoringOriginalVideoGate()
        check(earlyFire == 1 && vg.videoAllowPlayEarly && !vg.shouldHoldOriginalVideo && !vg.waitingForOriginalVideo,
              "用户点「不等画面，先听声音」立即放行并本会话不再拦截")

        vg.videoAllowPlayEarly = false
        vg.videoGateLoadingStarted(expected: true)
        var failOpenFire = 0
        _ = vg.holdPlaybackForOriginalVideo { failOpenFire += 1 }
        vg.videoGateFailed("模拟视频下载失败")
        check(failOpenFire == 1 && !vg.originalVideoExpected && !vg.shouldHoldOriginalVideo && !vg.waitingForOriginalVideo,
              "原视频加载失败自动回退纯音频并执行挂起的播放，不无限卡死")
        vg.videoGateLoadingStarted(expected: false)
        check(!vg.shouldHoldOriginalVideo, "远程/不支持视频来源关闭画面期望后正常纯音频播放")
        vg.stopAll()

        print("MODE_AUDIT_DONE failures=\(failures)/\(totalChecks)")
        return failures == 0
    }
}
