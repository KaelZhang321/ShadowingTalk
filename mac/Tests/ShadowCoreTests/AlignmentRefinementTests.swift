import XCTest
@testable import ShadowCore

final class AlignmentRefinementTests: XCTestCase {
    private let sr = 16_000

    private func makeWaveform(durationMs: Int, bursts: [(Int, Int, Float)], noiseAmp: Float = 0.001) -> [Float] {
        let n = durationMs * sr / 1000
        var out = [Float](repeating: 0, count: n)
        var seed: UInt64 = 987654321
        for i in 0..<n {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let u = Float(Int64(bitPattern: seed >> 32) % 2000) / 2000.0
            out[i] = u * noiseAmp
        }
        for (a, b, amp) in bursts {
            let i0 = max(0, a * sr / 1000)
            let i1 = min(n, b * sr / 1000)
            for i in i0..<i1 {
                let t = Double(i - i0) / Double(sr)
                out[i] = amp * Float(sin(2.0 * Double.pi * 240.0 * t))
            }
        }
        return out
    }

    func testRepairAlignedTokensBiasClampSilenceFilterOverlapAndZeroDur() {
        // 构造波形：
        // - [100, 130) ms 为纯静音（幻觉短词应被剔除）
        // - [300, 335) ms 有真实人声（短词 "a" 必须保留）
        // - [500, 1500) ms 有连续人声
        let wav = makeWaveform(durationMs: 2_000, bursts: [(300, 335, 0.25), (500, 1500, 0.30)], noiseAmp: 0.0005)
        let raw: [NativeWordToken] = [
            NativeWordToken(text: "ghost", startMs: 140, endMs: 170),  // 扣除 +40ms bias -> [100, 130) 静音区 30ms -> 剔除
            NativeWordToken(text: "a", startMs: 340, endMs: 375),      // 扣除 +40ms bias -> [300, 335) 有声 35ms -> 保留
            NativeWordToken(text: "hello", startMs: 540, endMs: 940),  // -> [500, 900)
            NativeWordToken(text: "world", startMs: 840, endMs: 1140), // -> [800, 1100) 与 hello 重叠 -> 中点 850
            NativeWordToken(text: "zero", startMs: 1140, endMs: 1140), // -> [1100, 1100) 零时长碰撞，右侧有空闲
            NativeWordToken(text: "tight", startMs: 1540, endMs: 1740),// -> [1500, 1700)
            NativeWordToken(text: "pinched", startMs: 1740, endMs: 1740), // -> [1700, 1700) 夹在 tight 与 end 之间，无空隙 -> 借用邻词
            NativeWordToken(text: "end", startMs: 1740, endMs: 2200),  // -> [1700, 2000) 钳制到 2000ms
        ]

        let repaired = AlignmentRefinement.repairAlignedTokens(
            tokens: raw,
            audioDurMs: 2_000,
            biasOffsetMs: 40,
            minWordDurMs: 40,
            dropShortArtifactMs: 50,
            samples: wav,
            sampleRate: sr
        )

        // ghost 被剔除，真实发声短词 "a" 保留
        XCTAssertFalse(repaired.contains { $0.text == "ghost" })
        XCTAssertTrue(repaired.contains { $0.text == "a" })

        // 全局钳制与严格单调非重叠
        for i in 0..<repaired.count {
            XCTAssertGreaterThanOrEqual(repaired[i].startMs, 0)
            XCTAssertLessThanOrEqual(repaired[i].endMs, 2_000)
            XCTAssertGreaterThan(repaired[i].endMs, repaired[i].startMs, "token \(repaired[i].text) must have positive duration")
            if i > 0 {
                XCTAssertGreaterThanOrEqual(repaired[i].startMs, repaired[i - 1].endMs)
            }
        }

        // 重叠中点检查：hello 与 world 应在 850ms 附近无缝衔接
        if let hello = repaired.first(where: { $0.text == "hello" }),
           let world = repaired.first(where: { $0.text == "world" }) {
            XCTAssertEqual(hello.endMs, 850)
            XCTAssertEqual(world.startMs, 850)
        } else {
            XCTFail("Expected hello and world tokens")
        }
    }

    func testPackVadSegmentsMergesAndSplitsLongSpeechAtEnergyValley() {
        // 构造 42 秒音频：在 32.0s–32.4s 埋入一个明显的 400ms 能量谷，其余持续发声
        let totalMs = 42_000
        let wav = makeWaveform(
            durationMs: totalMs,
            bursts: [(0, 32_000, 0.35), (32_400, 42_000, 0.35)],
            noiseAmp: 0.0005
        )
        // 给定整段超长语音（> 35s），应在 [30s, 35s] 内找到 32.0–32.4s 的能量谷拆分
        let chunks = AlignmentRefinement.packVadSegments(
            segments: [SpeechSegmentMs(startMs: 0, endMs: totalMs)],
            audioDurMs: totalMs,
            samples: wav,
            sampleRate: sr,
            maxChunkMs: 35_000,
            maxMergeGapMs: 2_000,
            chunkPadMs: 80
        )
        XCTAssertEqual(chunks.count, 2)
        XCTAssertGreaterThanOrEqual(chunks[0].endMs, 31_950)
        XCTAssertLessThanOrEqual(chunks[0].endMs, 32_450)
        XCTAssertLessThanOrEqual(chunks[0].endMs, chunks[1].startMs + 1)

        // 短间隔合并测试
        let merged = AlignmentRefinement.packVadSegments(
            segments: [
                SpeechSegmentMs(startMs: 1_000, endMs: 5_000),
                SpeechSegmentMs(startMs: 6_000, endMs: 10_000), // gap = 1s <= 2s -> 合并
                SpeechSegmentMs(startMs: 15_000, endMs: 20_000), // gap = 5s > 2s -> 独立块
            ],
            audioDurMs: 22_000,
            samples: nil,
            maxChunkMs: 35_000,
            maxMergeGapMs: 2_000,
            chunkPadMs: 80
        )
        XCTAssertEqual(merged.count, 2)
        XCTAssertLessThanOrEqual(merged[0].startMs, 1_000)
        XCTAssertGreaterThanOrEqual(merged[0].endMs, 10_000)
        XCTAssertGreaterThanOrEqual(merged[1].startMs, merged[0].endMs)
    }

    func testAdaptiveSpeechVadDetectsSpeechAndSkipsSilence() {
        let wav = makeWaveform(
            durationMs: 5_000,
            bursts: [(500, 1_800, 0.35), (3_000, 4_200, 0.35)],
            noiseAmp: 0.001
        )
        let segs = AlignmentRefinement.detectAdaptiveSpeechSegments(
            samples: wav, sampleRate: sr, minSpeechMs: 250, minSilenceMs: 200, speechPadMs: 30
        )
        XCTAssertEqual(segs.count, 2)
        XCTAssertLessThanOrEqual(abs(segs[0].startMs - 500), 80)
        XCTAssertLessThanOrEqual(abs(segs[0].endMs - 1_800), 80)
        XCTAssertLessThanOrEqual(abs(segs[1].startMs - 3_000), 80)
        XCTAssertLessThanOrEqual(abs(segs[1].endMs - 4_200), 80)
    }

    func testSplitSentencesZhEnAndMapSentencesToTokens() {
        let text = "Dr. Smith said pi is 3.14. Don't stop! 你好世界。这真的很棒？！"
        let sents = AlignmentRefinement.splitSentencesZhEn(text)
        XCTAssertEqual(sents.count, 4)
        XCTAssertTrue(sents[0].contains("Dr. Smith") && sents[0].contains("3.14."))
        XCTAssertEqual(sents[1], "Don't stop!")
        XCTAssertEqual(sents[2], "你好世界。")
        XCTAssertEqual(sents[3], "这真的很棒？！")

        // 模拟去标点强对齐器词元输出（含尾部多出一个 token 测试兜底不丢声）
        let toks: [NativeWordToken] = [
            NativeWordToken(text: "dr", startMs: 0, endMs: 120),
            NativeWordToken(text: "smith", startMs: 130, endMs: 300),
            NativeWordToken(text: "said", startMs: 310, endMs: 450),
            NativeWordToken(text: "pi", startMs: 460, endMs: 580),
            NativeWordToken(text: "is", startMs: 590, endMs: 680),
            NativeWordToken(text: "314", startMs: 690, endMs: 920),
            NativeWordToken(text: "don't", startMs: 1000, endMs: 1200),
            NativeWordToken(text: "stop", startMs: 1210, endMs: 1450),
            NativeWordToken(text: "你", startMs: 1600, endMs: 1700),
            NativeWordToken(text: "好", startMs: 1710, endMs: 1800),
            NativeWordToken(text: "世", startMs: 1810, endMs: 1900),
            NativeWordToken(text: "界", startMs: 1910, endMs: 2050),
            NativeWordToken(text: "这", startMs: 2200, endMs: 2300),
            NativeWordToken(text: "真", startMs: 2310, endMs: 2400),
            NativeWordToken(text: "的", startMs: 2410, endMs: 2500),
            NativeWordToken(text: "很", startMs: 2510, endMs: 2600),
            NativeWordToken(text: "棒", startMs: 2610, endMs: 2750),
            NativeWordToken(text: "啊", startMs: 2760, endMs: 2860), // 未在文本中的尾词，应保留在末句
        ]
        let mapped = AlignmentRefinement.mapSentencesToTokens(sentences: sents, tokens: toks)
        XCTAssertEqual(mapped.count, 4)
        XCTAssertEqual(mapped[0].tokens.first?.text, "dr")
        XCTAssertEqual(mapped[0].tokens.last?.text, "314")
        XCTAssertEqual(mapped[1].tokens.map(\.text), ["don't", "stop"])
        XCTAssertEqual(mapped[3].tokens.last?.text, "啊")
    }

    func testBuildAsymmetricClipsNeverBleedsIntoTightNextSentence() {
        // 句 1 结束于 1500ms，句 2 紧贴 1520ms 开始（仅 20ms 缝隙），句 3 紧贴 2800ms（0ms 缝隙）
        let wav = makeWaveform(
            durationMs: 4_000,
            bursts: [(300, 1_500, 0.35), (1_520, 2_800, 0.35), (2_800, 3_600, 0.35)],
            noiseAmp: 0.0008
        )
        let mapped: [(text: String, tokens: [NativeWordToken])] = [
            ("First sentence here.", [
                NativeWordToken(text: "First", startMs: 300, endMs: 650),
                NativeWordToken(text: "sentence", startMs: 660, endMs: 1_100),
                NativeWordToken(text: "here.", startMs: 1_120, endMs: 1_500),
            ]),
            ("Second fast sentence.", [
                NativeWordToken(text: "Second", startMs: 1_520, endMs: 1_900),
                NativeWordToken(text: "fast", startMs: 1_920, endMs: 2_300),
                NativeWordToken(text: "sentence.", startMs: 2_320, endMs: 2_800),
            ]),
            ("Third zero gap.", [
                NativeWordToken(text: "Third", startMs: 2_800, endMs: 3_100),
                NativeWordToken(text: "zero", startMs: 3_110, endMs: 3_350),
                NativeWordToken(text: "gap.", startMs: 3_360, endMs: 3_600),
            ]),
        ]
        let clips = AlignmentRefinement.buildAsymmetricClips(
            mapped: mapped, audioDurMs: 4_000, samples: wav, sampleRate: sr
        )
        XCTAssertEqual(clips.count, 3)

        // 数学约束：句 1 裁剪终点绝不能越过 1500 + 20/2 = 1510ms，绝不吞句 2 首词
        XCTAssertLessThanOrEqual(clips[0].cutEndMs, 1_510)
        XCTAssertGreaterThanOrEqual(clips[1].cutStartMs, 1_510)
        XCTAssertTrue(clips[0].needsTightFadeOut())
        XCTAssertTrue(clips[1].needsTightFadeIn())

        // 0ms 零间隙处：句 2 cutEnd == 2800，句 3 cutStart == 2800，且触发紧贴淡化
        XCTAssertLessThanOrEqual(clips[1].cutEndMs, 2_800)
        XCTAssertGreaterThanOrEqual(clips[2].cutStartMs, 2_800)
        XCTAssertTrue(clips[1].needsTightFadeOut())
        XCTAssertTrue(clips[2].needsTightFadeIn())
    }

    func testMergeShortSentenceClipsRespectsGapAndMaxDur() {
        let clips = [
            AsymmetricSentenceClip(idx: 0, text: "Hello everyone.", rawStartMs: 100, rawEndMs: 1_200, cutStartMs: 80, cutEndMs: 1_240, gapPrevMs: 100, gapNextMs: 120),
            AsymmetricSentenceClip(idx: 1, text: "Yeah.", rawStartMs: 1_320, rawEndMs: 1_620, cutStartMs: 1_260, cutEndMs: 1_700, gapPrevMs: 120, gapNextMs: 900),
            AsymmetricSentenceClip(idx: 2, text: "Wait!", rawStartMs: 2_520, rawEndMs: 2_880, cutStartMs: 2_440, cutEndMs: 2_980, gapPrevMs: 900, gapNextMs: 1_000),
        ]
        let merged = AlignmentRefinement.mergeShortSentenceClips(clips: clips)
        // "Yeah."（300ms，gap=120ms <= 350ms）应并入句 0；"Wait!"（360ms，左右均 >= 900ms）应保持独立
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].text, "Hello everyone. Yeah.")
        XCTAssertEqual(merged[1].text, "Wait!")
    }

    func testAssembleFromWordTokensTightGapNoBleedAndStarterWordBreak() {
        // 句 1 与句 2 紧贴 20ms，且句 2 后有 580ms 停顿接起句词 "But"（无句号）
        let tokens: [NativeWordToken] = [
            NativeWordToken(text: "we", startMs: 100, endMs: 260),
            NativeWordToken(text: "started", startMs: 270, endMs: 650),
            NativeWordToken(text: "early.", startMs: 660, endMs: 1_000),
            // 仅 20ms 间隙紧接下一句（旧代码 +140ms 会吞掉 1020..1140ms 的 "then"！）
            NativeWordToken(text: "then", startMs: 1_020, endMs: 1_250),
            NativeWordToken(text: "things", startMs: 1_260, endMs: 1_550),
            NativeWordToken(text: "changed", startMs: 1_560, endMs: 1_900),
            // 580ms 停顿 + 起句词 "But" -> 应自动断句
            NativeWordToken(text: "but", startMs: 2_480, endMs: 2_680),
            NativeWordToken(text: "we", startMs: 2_700, endMs: 2_860),
            NativeWordToken(text: "kept", startMs: 2_880, endMs: 3_120),
            NativeWordToken(text: "going.", startMs: 3_140, endMs: 3_550),
        ]
        let v = NativeSubtitlePipeline.assembleFromWordTokens(
            vid: "imp_tight", title: "Tight Test", channel: "本地视频",
            tokens: tokens, captionsKind: "Parakeet", audioSource: "local"
        )
        let sents = v?.sections.flatMap(\.sentences) ?? []
        XCTAssertEqual(sents.count, 3)
        // 句 1 绝不吞入 1020ms 的 "then"
        XCTAssertLessThanOrEqual(sents[0].endMs, 1_010)
        XCTAssertGreaterThanOrEqual(sents[1].startMs, 1_010)
        // 词尾时间戳 WordItem.e 被准确保留
        XCTAssertNotNil(sents[0].words.last?.e)
        XCTAssertTrue(sents[2].text.hasPrefix("But "))
    }

    func testSentenceBoundaryRefinerUsesRealLastWordEndAndAsymmetricFade() {
        let wav = makeWaveform(
            durationMs: 3_000,
            bursts: [(500, 1_200, 0.35), (1_400, 2_200, 0.35)],
            noiseAmp: 0.0008
        )
        let b = SentenceBoundaryRefiner.refine(
            samples: wav, sampleRate: sr,
            windowStartMs: 0, approxStartMs: 500, approxEndMs: 1_280,
            nextApproxStartMs: 1_400, wordCount: 4,
            lastWordStartMs: 950, lastWordText: "done",
            lastWordEndMs: 1_200, prevApproxEndMs: 490
        )
        XCTAssertTrue(b.tightStart)
        XCTAssertFalse(b.tightEnd)
        XCTAssertGreaterThanOrEqual(b.startMs, 495)
        XCTAssertLessThan(b.endMs, 1_390)

        let flat = [Float](repeating: 0.8, count: sr / 5) // 200ms
        let asym = SentenceBoundaryRefiner.applyAsymmetricMicroFade(
            samples: flat, sampleRate: sr, fadeInMs: 12.0, fadeOutMs: 4.0
        )
        XCTAssertEqual(asym.first ?? 1, 0, accuracy: 1e-5)
        XCTAssertEqual(asym.last ?? 1, 0, accuracy: 1e-5)
        // 12ms = 192 samples，在 100 采样处仍处于淡入斜坡（< 0.7）
        XCTAssertLessThan(asym[100], 0.7)
        // 尾端 4ms = 64 samples，距尾 100 采样处不受淡出影响（== 0.8）
        XCTAssertEqual(asym[asym.count - 100], 0.8, accuracy: 1e-5)
    }

    func testSynthetic2000msSyncCalibrationFixture() {
        // 2.000s 合成基准夹具：0–2.000s 静音，[2.000s, 2.050s) 1kHz 嘟声，2.050–4.000s 静音
        let samples = AlignmentRefinement.makeSyntheticSyncFixtureSamples(
            totalDurationMs: 4_000, beepStartMs: 2_000, beepDurMs: 50, sampleRate: sr
        )
        // 经过标准 16kHz mono PCM16 WAV 编解码闭环
        let wavData = AudioSignal.makeWavData(samples: samples, sampleRate: sr)
        guard let parsed = AudioSignal.parseWavPCM16(wavData) else {
            XCTFail("Failed to roundtrip 16kHz PCM WAV")
            return
        }
        XCTAssertEqual(parsed.sampleRate, sr)

        // 在 2.000s 切入 [2.000s, 3.000s) 切片并测量嘟声实际落点（理想 ≈ 0ms，要求 |Δt| <= 15ms）
        let cutStartSample = 2_000 * sr / 1000
        let cutEndSample = 3_000 * sr / 1000
        let cutSlice = Array(parsed.samples[cutStartSample..<cutEndSample])
        guard let onsetMs = AlignmentRefinement.measureBeepOnsetMs(samples: cutSlice, sampleRate: sr, amplitudeThreshold: 0.05) else {
            XCTFail("Failed to detect synthetic 1kHz beep")
            return
        }
        XCTAssertLessThanOrEqual(abs(onsetMs), 15.0, "Synthetic 2.000s sync residual offset \(onsetMs)ms exceeded 15ms")

        // 同时验证过零点吸附在 2.000s 嘟声起音前的静音谷中能稳定锁在 2.000s 附近（误差 <= 15ms）
        let snappedStart = AlignmentRefinement.snapToEnergyValleyAndZeroCrossing(
            samples: parsed.samples, sampleRate: sr, windowStartMs: 0,
            targetMs: 2_000, minMs: 1_960, maxMs: 2_000
        )
        XCTAssertLessThanOrEqual(abs(snappedStart - 2_000), 15)
    }

    func testBuildAsymmetricClipsCapsSearchWindowAcrossLongMovieIntroSilence() {
        // 复现真实电影片头场景：0~10s 纯数字静音（RMS=0），10~25s 背景音乐（RMS≈0.02），
        // 句 1 位于 20_000..22_000ms，句 2 位于 45_000..47_000ms（中间 23s 间隙 + 末尾 10s 纯静音）。
        // 修复前 minMs = rs - halfPrev（10s 宽）会把句 1 起点拉回 10s 处静音，偏差高达 10~19 秒！
        let totalMs = 55_000
        let totalN = totalMs * sr / 1000
        var wav = [Float](repeating: 0, count: totalN)
        // 10s~48s 铺一层持续背景音乐（振幅 0.02），0~10s 与 48~55s 保持纯数字静音 0.0
        for i in (10_000 * sr / 1000)..<(48_000 * sr / 1000) {
            wav[i] = 0.02 * Float(sin(2.0 * Double.pi * 220.0 * Double(i) / Double(sr)))
        }
        // 在句 1 [20s, 22s] 与句 2 [45s, 47s] 叠加清晰人声能量（振幅 0.35）
        for (a, b) in [(20_000, 22_000), (45_000, 47_000)] {
            for i in (a * sr / 1000)..<(b * sr / 1000) {
                wav[i] += 0.35 * Float(sin(2.0 * Double.pi * 440.0 * Double(i) / Double(sr)))
            }
        }

        let mapped: [(text: String, tokens: [NativeWordToken])] = [
            ("Hello everyone today.", [
                NativeWordToken(text: "Hello", startMs: 20_000, endMs: 20_500),
                NativeWordToken(text: "everyone", startMs: 20_600, endMs: 21_300),
                NativeWordToken(text: "today.", startMs: 21_400, endMs: 22_000),
            ]),
            ("Welcome to Zootopia.", [
                NativeWordToken(text: "Welcome", startMs: 45_000, endMs: 45_600),
                NativeWordToken(text: "to", startMs: 45_700, endMs: 46_000),
                NativeWordToken(text: "Zootopia.", startMs: 46_100, endMs: 47_000),
            ]),
        ]

        let clips = AlignmentRefinement.buildAsymmetricClips(
            mapped: mapped, audioDurMs: totalMs, samples: wav, sampleRate: sr,
            maxPadBeforeMs: 80, maxPadAfterMs: 100
        )
        XCTAssertEqual(clips.count, 2)
        // 严格约束：无论片头/间奏多长，cutStartMs 只能落在 [rs - 80, rs]，cutEndMs 只能落在 [re, re + 100]
        XCTAssertGreaterThanOrEqual(clips[0].cutStartMs, 20_000 - 80)
        XCTAssertLessThanOrEqual(clips[0].cutStartMs, 20_000)
        XCTAssertGreaterThanOrEqual(clips[0].cutEndMs, 22_000)
        XCTAssertLessThanOrEqual(clips[0].cutEndMs, 22_000 + 100)

        XCTAssertGreaterThanOrEqual(clips[1].cutStartMs, 45_000 - 80)
        XCTAssertLessThanOrEqual(clips[1].cutStartMs, 45_000)
        XCTAssertGreaterThanOrEqual(clips[1].cutEndMs, 47_000)
        XCTAssertLessThanOrEqual(clips[1].cutEndMs, 47_000 + 100)
    }

    func testAssembleFromWordTokensBreaksLongSilenceEvenWithFewWords() {
        // 复现真实电影场景：3 个零散词相隔 20 秒与 25 秒（之前因 cur.count < 3 未断句，被拼成 49 秒单句！）
        let tokens: [NativeWordToken] = [
            NativeWordToken(text: "You.", startMs: 10_000, endMs: 10_500),
            NativeWordToken(text: "yeah.", startMs: 30_000, endMs: 30_450),
            NativeWordToken(text: "We", startMs: 55_000, endMs: 55_300),
            NativeWordToken(text: "made", startMs: 55_350, endMs: 55_700),
            NativeWordToken(text: "it.", startMs: 55_750, endMs: 56_100),
        ]
        let v = NativeSubtitlePipeline.assembleFromWordTokens(
            vid: "imp_long_gap", title: "Long Gap Test", channel: "本地视频",
            tokens: tokens, captionsKind: "Parakeet", audioSource: "local"
        )
        let sents = v?.sections.flatMap(\.sentences) ?? []
        XCTAssertEqual(sents.count, 3)
        for s in sents {
            XCTAssertLessThan(s.durMs, 3_000, "Sentence '\(s.text)' should not span long silence (\(s.durMs)ms)")
        }
    }

    func testVideoAudioTrackIDCodableBackwardCompatibility() throws {
        // 旧 JSON 缺少 audioTrackID 时默认解码为 0，新 JSON 带 audioTrackID 时完整往返
        let legacyJSON = #"{"id":"imp_v1","videoId":"imp_v1","title":"Demo","durationSec":60}"#
        let decodedLegacy = try JSONDecoder().decode(Video.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.audioTrackID, 0)

        var updated = decodedLegacy
        updated.audioTrackID = 5
        let reencoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(Video.self, from: reencoded)
        XCTAssertEqual(roundTripped.audioTrackID, 5)
    }
}
