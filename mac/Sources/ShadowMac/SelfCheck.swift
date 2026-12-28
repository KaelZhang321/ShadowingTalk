import Foundation
import AVFoundation
import AppKit
import ShadowCore

/// 命令行自检模式：在 .app 包内以 `--selfcheck` 运行，验证网络、字幕、取流和 AVPlayer 真实在线播放推进。
enum SelfCheck {
    @MainActor
    static func startAsyncIfRequested() -> Bool {
        guard CommandLine.arguments.contains("--selfcheck") else { return false }
        NSApp.setActivationPolicy(.prohibited)
        Task {
            let ok = await runAll()
            print(ok ? "SELF_CHECK_RESULT=PASS" : "SELF_CHECK_RESULT=FAIL")
            fflush(stdout)
            exit(ok ? 0 : 1)
        }
        return true
    }

    private static func check(_ cond: Bool, _ name: String, _ detail: String = "") {
        print("[\(cond ? "PASS" : "FAIL")] \(name)\(detail.isEmpty ? "" : ": \(detail)")")
        fflush(stdout)
    }

    @MainActor
    static func runAll() async -> Bool {
        let base = UserDefaults.standard.string(forKey: "shadow.serverBase") ?? AppDefaults.defaultBase
        var allOk = true

        do {
            let h = try await APIClient.shared.health(base)
            check(h.ok && h.videosReady > 0, "云端 /api/health", "videos=\(h.videosReady), biliMapped=\(h.biliMapped), playable=\(h.audioPlayableCount), llm=\(h.llm.configured)")
        } catch {
            check(false, "云端 /api/health", error.localizedDescription)
            return false
        }

        let cat: CatalogResponse
        do {
            cat = try await APIClient.shared.catalog(base)
            check(cat.videos.count >= 100, "云端 /api/catalog", "\(cat.videos.count) 门课程，meta 可播 \(cat.meta.audioPlayableCount)")
        } catch {
            check(false, "云端 /api/catalog", error.localizedDescription)
            return false
        }

        guard let playLite = cat.videos.first(where: { $0.audioPlayable }) else {
            check(false, "存在可播放课程")
            return false
        }
        check(true, "选择可播课程", "\(playLite.id) 《\(playLite.title)》 source=\(playLite.audioSource)")

        do {
            let full = try await APIClient.shared.video(base, playLite.id)
            let withS = full.sections.filter { !$0.sentences.isEmpty }
            check(!withS.isEmpty, "课程全文带字幕小节", "带字幕 \(withS.count) 节 / 区间 \(full.restSections.count) 节")
            guard let sec = withS.first, let sent = sec.sentences.first else {
                check(false, "首节首句非空"); return false
            }
            check(sent.words.count > 0, "首句词级时间轴", "\(sent.text) (\(sent.words.count) 词)")

            let info = try await APIClient.shared.stream(base, playLite.id)
            guard let url = URL(string: base + info.resolvedURLPath) else {
                check(false, "代理音频 URL 合法"); return false
            }
            check(true, "取流 /api/stream 返回代理地址", url.absoluteString)

            // 1) 音频下载到本机缓存
            let tCache0 = Date()
            guard let remoteURL = URL(string: base + info.resolvedURLPath) else { throw APIError.badURL }
            let localURL = try await AudioCacheManager.shared.cachedOrDownload(vid: playLite.id, fullProxyURL: remoteURL) { _, _, _ in }
            check(true, "课程音频缓存到本机（可离线秒开）", "用时 \(String(format: "%.1f", Date().timeIntervalSince(tCache0)))s，文件 \(localURL.lastPathComponent)")

            // 2) 本地 AVPlayer 读取时长 + 精确 seek + 播放推进验证
            let asset = AVURLAsset(url: localURL)
            let dur = try await asset.load(.duration)
            let durSec = CMTimeGetSeconds(dur)
            check(durSec.isFinite && durSec > 30, "本地 AVPlayer 读取时长", String(format: "%.2f 秒", durSec))

            let player = AVPlayer(url: localURL)
            let targetSec = Double(max(0, sent.startMs)) / 1000.0
            let tSeek0 = Date()
            let seeked = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                player.seek(to: CMTime(seconds: targetSec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { ok in
                    cont.resume(returning: ok)
                }
            }
            let seekCost = Date().timeIntervalSince(tSeek0)
            let actualSec = CMTimeGetSeconds(player.currentTime())
            check(seeked && abs(actualSec - targetSec) < 0.05, "本地 AVPlayer 精确 seek 到句首",
                  "目标 \(String(format: "%.3f", targetSec))s，实际 \(String(format: "%.3f", actualSec))s，耗时 \(String(format: "%.3f", seekCost))s")

            let tPlay0 = Date()
            player.defaultRate = 1.0
            player.play()
            var advanced = CMTimeGetSeconds(player.currentTime())
            while Date().timeIntervalSince(tPlay0) < 12 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                advanced = CMTimeGetSeconds(player.currentTime())
                if advanced > actualSec + 1.0 { break }
            }
            let playCost = Date().timeIntervalSince(tPlay0)
            let status = player.currentItem?.status.rawValue ?? -1
            check(status == 1 && advanced > actualSec + 1.0, "本地 AVPlayer 真实解码播放推进",
                  "播放后 \(String(format: "%.2f", playCost))s 内播放头推进 \(String(format: "%.3f", advanced - actualSec))s，item.status=\(status)")
            if !(status == 1 && advanced > actualSec + 1.0) { allOk = false }
            player.pause()
        } catch {
            check(false, "AVPlayer 在线流自检", error.localizedDescription)
            return false
        }

        // 词库与模板本地自检
        let deck = Deck.loadBundled()
        let info = WordResolver.resolve(deck, "schools")
        check(deck.entries == 721 && info.key == "school", "内置 Anki 词库加载与词形还原", "entries=\(deck.entries), schools→\(info.key ?? "nil")")

        return allOk
    }
}
