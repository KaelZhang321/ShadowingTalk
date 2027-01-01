import Foundation
import ShadowCore

/// 纯 Swift 原生跟读留白练习包导出器（替代 Python `text_material.export_drill_m4a`）。
/// 把选定句子按「过零点微吸附 + 防爆音微淡化原句 PCM + 开口留白」全程以无压缩 `pcm_s16le` 拼接，
/// 最后仅执行一次 AAC 编码成标准 `.m4a` 并同步生成同名 `.srt`（彻底消除逐段编码导致的累计 priming 漂移）。
enum NativeDrillExporter {
    static let sampleRate = 22_050

    struct DrillItem {
        var startMs: Int
        var endMs: Int
        var text: String
        var zh: String
    }

    static func export(sourceAudioURL: URL, items: [DrillItem], outDir: URL,
                       gapRatio: Double = 1.3, minGapMs: Int = 1600) async throws -> (m4a: String, srt: String) {
        guard FileManager.default.fileExists(atPath: sourceAudioURL.path), !items.isEmpty else {
            throw APIError.http(400, "课程本地音频不存在或导出句子为空")
        }
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
            let work = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("parrot_drill_\(UUID().uuidString.prefix(8))", isDirectory: true)
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: work) }

            let fullWav = work.appendingPathComponent("full.wav")
            try runAfconvert(args: ["-f", "WAVE", "-d", "LEI16@\(sampleRate)", "-c", "1", sourceAudioURL.path, fullWav.path])
            let fullPCM = try readWAVPCM(url: fullWav)
            let totalSamples = fullPCM.count / 2
            let fullFloat: [Float] = fullPCM.withUnsafeBytes { raw in
                raw.bindMemory(to: Int16.self).map { Float($0) / 32768.0 }
            }

            var combinedPCM = Data()
            var srtEntries: [(Int, Int, Int, String, String)] = []
            var cursorMs = 0
            var idx = 1

            for (itemIdx, it) in items.enumerated() {
                let st = max(0, it.startMs)
                let en = max(st + 200, it.endMs)
                let rawS0 = min(totalSamples, st * sampleRate / 1000)
                let rawS1 = min(totalSamples, en * sampleRate / 1000)
                guard rawS1 > rawS0 else { continue }
                // 首尾 ±5ms 过零点微吸附 + 按邻句紧贴程度自适应 4ms / 12ms 防爆音微淡化
                let zcMargin = max(8, sampleRate * 5 / 1000)
                let s0 = AlignmentRefinement.snapSampleToZeroCrossing(
                    samples: fullFloat, centerIdx: rawS0,
                    minIdx: max(0, rawS0 - zcMargin), maxIdx: min(rawS1 - 1, rawS0 + zcMargin)
                )
                let s1 = max(s0 + 1, AlignmentRefinement.snapSampleToZeroCrossing(
                    samples: fullFloat, centerIdx: rawS1,
                    minIdx: max(s0 + 1, rawS1 - zcMargin), maxIdx: min(totalSamples - 1, rawS1 + zcMargin)
                ))
                let sliceFloat = Array(fullFloat[s0..<s1])
                let durMs = Int((Double(sliceFloat.count) * 1000.0 / Double(sampleRate)).rounded())
                if durMs < 120 { continue }

                let gapPrev = itemIdx > 0 ? max(0, it.startMs - items[itemIdx - 1].endMs) : 1_000
                let gapNext = itemIdx + 1 < items.count ? max(0, items[itemIdx + 1].startMs - it.endMs) : 1_000
                let faded = SentenceBoundaryRefiner.applyAsymmetricMicroFade(
                    samples: sliceFloat, sampleRate: sampleRate,
                    fadeInMs: gapPrev < 40 ? 12.0 : 4.0,
                    fadeOutMs: gapNext < 40 ? 12.0 : 4.0
                )
                var segPCM = Data(capacity: faded.count * 2)
                for sample in faded {
                    let clamped = max(-1.0, min(1.0, sample))
                    var le = Int16(clamped * 32767.0).littleEndian
                    withUnsafeBytes(of: &le) { segPCM.append(contentsOf: $0) }
                }

                combinedPCM.append(segPCM)
                srtEntries.append((idx, cursorMs, cursorMs + durMs, it.text, it.zh))
                idx += 1
                cursorMs += durMs

                let gapMs = max(minGapMs, Int((Double(durMs) * gapRatio).rounded()))
                let gapBytes = (sampleRate * gapMs / 1000) * 2
                combinedPCM.append(Data(count: gapBytes))
                cursorMs += gapMs
            }

            guard !combinedPCM.isEmpty else {
                throw APIError.http(400, "没有可导出的有效句子音频")
            }

            let drillWav = work.appendingPathComponent("drill.wav")
            try writeMono16BitWAV(pcm: combinedPCM, sampleRate: sampleRate, to: drillWav)

            let df = DateFormatter(); df.dateFormat = "yyyyMMdd_HHmmss"
            let baseName = "跟读练习_\(df.string(from: Date()))_\(UUID().uuidString.prefix(4).lowercased())"
            let outM4a = outDir.appendingPathComponent("\(baseName).m4a")
            let outSrt = outDir.appendingPathComponent("\(baseName).srt")

            try runAfconvert(args: ["-f", "m4af", "-d", "aac", "-b", "64000", drillWav.path, outM4a.path])

            var srtText = ""
            for (i, a, b, en, zh) in srtEntries {
                srtText += "\(i)\n\(formatSRTTime(a)) --> \(formatSRTTime(b))\n\(en)\n\(zh)\n\n"
            }
            try srtText.write(to: outSrt, atomically: true, encoding: .utf8)
            return (outM4a.path, outSrt.path)
        }.value
    }

    static func runAfconvert(args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw APIError.http(500, "音频转码失败：\(msg.prefix(180))")
        }
    }

    static func readWAVPCM(url: URL) throws -> Data {
        let raw = try Data(contentsOf: url)
        guard raw.count > 44, String(data: raw.subdata(in: 0..<4), encoding: .ascii) == "RIFF" else {
            throw APIError.http(500, "无效 WAV 文件")
        }
        var pos = 12
        while pos + 8 <= raw.count {
            let cid = String(data: raw.subdata(in: pos..<(pos + 4)), encoding: .ascii) ?? ""
            let csize = Int(raw.subdata(in: (pos + 4)..<(pos + 8)).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian })
            if cid == "data" {
                let end = min(raw.count, pos + 8 + csize)
                return raw.subdata(in: (pos + 8)..<end)
            }
            pos += 8 + csize + (csize & 1)
        }
        throw APIError.http(500, "WAV 中未找到 PCM data 块")
    }

    static func writeMono16BitWAV(pcm: Data, sampleRate: Int, to url: URL) throws {
        var header = Data()
        let byteRate = UInt32(sampleRate * 2)
        let dataSize = UInt32(pcm.count)
        let chunkSize = UInt32(36 + pcm.count)
        func appendU32(_ v: UInt32) { var le = v.littleEndian; header.append(Data(bytes: &le, count: 4)) }
        func appendU16(_ v: UInt16) { var le = v.littleEndian; header.append(Data(bytes: &le, count: 2)) }

        header.append(Data("RIFF".utf8))
        appendU32(chunkSize)
        header.append(Data("WAVE".utf8))
        header.append(Data("fmt ".utf8))
        appendU32(16)
        appendU16(1) // PCM
        appendU16(1) // Mono
        appendU32(UInt32(sampleRate))
        appendU32(byteRate)
        appendU16(2) // BlockAlign
        appendU16(16) // BitsPerSample
        header.append(Data("data".utf8))
        appendU32(dataSize)
        header.append(pcm)
        try header.write(to: url, options: .atomic)
    }

    static func pcmMs(_ byteCount: Int, sampleRate: Int = sampleRate) -> Int {
        Int((Double(byteCount) / 2.0 / Double(sampleRate) * 1000.0).rounded())
    }

    private static func formatSRTTime(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let h = clamped / 3_600_000
        let m = (clamped / 60_000) % 60
        let s = (clamped / 1000) % 60
        let rem = clamped % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, rem)
    }
}
