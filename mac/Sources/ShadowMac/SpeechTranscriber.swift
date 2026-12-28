import Foundation
import Speech
import ShadowCore

/// macOS 本机英文语音识别（SFSpeechRecognizer）：用于跟读后的词级匹配（识别漏读/多读/替换候选）与词片段时间定位。
/// 隐私与费用：优先 `requiresOnDeviceRecognition`（设备支持时完全离线、0 Token、不出本机）；
/// 不支持端侧识别时交由系统默认 Speech 服务。所有结果仅用于本机学习对照，明确标注「词识别匹配」而非音素评测。
enum SpeechTranscriber {
    static func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    private final class ResumeBox {
        let lock = NSLock()
        var resumed = false
        func tryResume(_ action: () -> Void) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if resumed { return false }
            resumed = true
            action()
            return true
        }
    }

    private final class TaskHolder {
        var task: SFSpeechRecognitionTask?
    }

    static func transcribe(wavPath: String, timeoutSeconds: Double = 22) async -> (tokens: [RecognizedToken], statusText: String) {
        let status = SFSpeechRecognizer.authorizationStatus()
        let granted: Bool
        if status == .authorized { granted = true }
        else if status == .notDetermined { granted = await requestAuthorization() }
        else { granted = false }

        guard granted else {
            return ([], "语音识别权限未开启（可在系统设置 → 隐私与安全性 → 语音识别开启）；当前展示波形节奏对照。")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            return ([], "本机英文语音识别暂不可用（未下载英文模型或服务离线）；当前展示波形节奏对照。")
        }

        let url = URL(fileURLWithPath: wavPath)
        guard FileManager.default.fileExists(atPath: wavPath) else {
            return ([], "录音文件不存在，无法做词匹配。")
        }

        // 优先端侧离线识别（隐私好、无网络延迟）；若端侧识别失败再自动回退系统默认识别通道一次
        let canOnDevice = recognizer.supportsOnDeviceRecognition
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = canOnDevice
        let first = await runTask(recognizer: recognizer, request: request, timeoutSeconds: timeoutSeconds)
        if first.0.isEmpty, canOnDevice {
            let fallbackReq = SFSpeechURLRecognitionRequest(url: url)
            fallbackReq.shouldReportPartialResults = false
            fallbackReq.requiresOnDeviceRecognition = false
            let second = await runTask(recognizer: recognizer, request: fallbackReq, timeoutSeconds: timeoutSeconds)
            if !second.0.isEmpty { return second }
        }
        return first
    }

    private static func runTask(recognizer: SFSpeechRecognizer, request: SFSpeechURLRecognitionRequest, timeoutSeconds: Double) async -> ([RecognizedToken], String) {
        return await withCheckedContinuation { cont in
            let box = ResumeBox()
            let holder = TaskHolder()

            let finish: ([RecognizedToken], String) -> Void = { tokens, note in
                let won = box.tryResume { cont.resume(returning: (tokens, note)) }
                if won {
                    holder.task?.cancel()
                    holder.task = nil
                }
            }

            holder.task = recognizer.recognitionTask(with: request) { result, error in
                if let result {
                    let tokens = result.bestTranscription.segments.compactMap { seg -> RecognizedToken? in
                        let text = seg.substring.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return nil }
                        let sMs = max(0, Int(round(seg.timestamp * 1000.0)))
                        let eMs = max(sMs + 20, Int(round((seg.timestamp + seg.duration) * 1000.0)))
                        return RecognizedToken(text: text, startMs: sMs, endMs: eMs)
                    }
                    if result.isFinal {
                        let note = recognizer.supportsOnDeviceRecognition
                            ? "本机离线语音识别（en-US）· 词匹配仅供参考，非音素级打分"
                            : "系统英文语音识别（en-US）· 词匹配仅供参考，非音素级打分"
                        finish(tokens, note)
                    }
                }
                if let error {
                    let note = "本机未识别出完整英文（\(Self.shortReason(error))）；当前展示波形节奏对照，可对照原声重录。"
                    finish([], note)
                }
            }

            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                finish([], "词匹配超时（> \(Int(timeoutSeconds)) 秒），已回退到叠加波形与节奏对照。")
            }
        }
    }

    private static func shortReason(_ error: Error) -> String {
        let ns = error as NSError
        return "错误 \(ns.code)"
    }
}
