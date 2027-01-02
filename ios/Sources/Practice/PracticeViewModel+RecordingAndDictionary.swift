import AVFoundation
import Foundation
import SwiftUI

extension PracticeViewModel {
    // MARK: - Recording, SOE Evaluation & One-Tap A/B Comparison

    func recordPressBegan() {
        guard !recordPressActive, !recorder.isEvaluating else { return }
        guard recorder.isRecording || !playDisabled else { return }
        recordPressActive = true
        if !recorder.isRecording {
            startRecordingFlow()
            Haptics.selection()
        }
    }

    func recordPressEnded() {
        guard recordPressActive else { return }
        recordPressActive = false
        guard recorder.isRecording else { return }
        if recorder.elapsed < 0.35 {
            _ = recorder.stop()
            recorder.discardRecording()
            message = "按住麦克风说话，松开结束录音并评分。"
            Haptics.warning()
        } else {
            finishRecordingAndEvaluate()
        }
    }

    func accessibilityToggleRecord() {
        if recorder.isRecording { finishRecordingAndEvaluate() }
        else { recordPressActive = true; startRecordingFlow(pressRequired: false) }
    }

    private func startRecordingFlow(pressRequired: Bool = true) {
        guard canTrain, let current else {
            recordPressActive = false
            message = "当前阶段不能录音：请确认媒体已下载并处于可训练阶段。"; return
        }
        guard !recorder.isEvaluating else { recordPressActive = false; return }
        stopAndClear()
        recordingRefText = current.text
        let startSec = Double(current.startMs) / 1000
        let endSec = Double(current.endMs) / 1000
        latestRecordingStart = startSec
        latestRecordingEnd = endSec
        originalWaveform = []
        if let mediaURL = store?.localURL(for: material) {
            Task.detached(priority: .utility) {
                let bars = await SOERecorder.extractMediaEnvelope(url: mediaURL, startSec: startSec, endSec: endSec, count: 36)
                await MainActor.run { [weak self] in self?.originalWaveform = bars }
            }
        }
        Task { @MainActor in
            let granted = await SOERecorder.requestPermission()
            guard granted else {
                recordPressActive = false
                message = "麦克风权限未开启。请到 iPhone「设置 → 隐私与安全性 → 麦克风」允许「鹦鹉跟读」。"
                return
            }
            if pressRequired && !recordPressActive { return }
            if !pressRequired && recorder.isRecording { return }
            do {
                audio.invalidateAudioSession()
                try recorder.start(maxDuration: 20)
                interruptionNotice = nil
                updateLiveActivity()
                Haptics.selection()
            } catch {
                recordPressActive = false
                message = "无法开始录音：\(error.localizedDescription)"
            }
        }
    }

    func finishRecordingAndEvaluate() {
        guard !recorder.isEvaluating else { return }
        recordPressActive = false
        let recSecs = Int(recorder.elapsed.rounded())
        guard let url = recorder.stop() else { message = "没有生成录音文件，请重试。"; return }
        audio.invalidateAudioSession()
        if recSecs > 0 { store?.recordPractice(seconds: recSecs, sentences: 1) }
        updateLiveActivity()
        let refText = recordingRefText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refText.isEmpty else { message = "本句没有英文台词，无法评分。"; return }
        guard let store else { return }
        recorder.isEvaluating = true
        soeEvalTask?.cancel()
        soeEvalTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.soeEvalTask = nil }
            do {
                let config = try store.configuration()
                let audioBase64: String = try await Task.detached(priority: .userInitiated) {
                    let wav = try Data(contentsOf: url)
                    return wav.base64EncodedString()
                }.value
                try Task.checkCancellation()
                let result = try await CloudAPI.evaluateSOE(
                    configuration: config,
                    refText: refText,
                    audioBase64: audioBase64
                )
                try Task.checkCancellation()
                self.latestEvaluation = result
                self.latestRecordingURL = url
                self.recorder.isEvaluating = false
                Haptics.success()
                self.sheet = .soe
            } catch is CancellationError {
                self.recorder.isEvaluating = false
            } catch {
                guard !Task.isCancelled else {
                    self.recorder.isEvaluating = false
                    return
                }
                self.recorder.isEvaluating = false
                Haptics.warning()
                self.message = "评分失败：\(error.localizedDescription)"
            }
        }
    }

    func cancelSOEEvaluation(silent: Bool = false) {
        let wasEvaluating = recorder.isEvaluating || soeEvalTask != nil
        soeEvalTask?.cancel()
        soeEvalTask = nil
        recorder.isEvaluating = false
        if wasEvaluating && !silent {
            Haptics.selection()
        }
    }

    func toggleSOEOriginalPlayback() {
        stopABCompare()
        if audio.playing { stopAndClear(); Haptics.selection(); return }
        recorder.stopPlayback(); stopAndClear()
        guard latestRecordingEnd > latestRecordingStart else { message = "本句没有可播放的原声片段。"; return }
        Haptics.selection()
        audio.play(from: latestRecordingStart, to: latestRecordingEnd, full: false, loop: false)
    }

    func toggleSOERecordingPlayback() {
        stopABCompare()
        if recorder.isPlayingRecording { recorder.stopPlayback(); Haptics.selection(); return }
        stopAndClear(); recorder.stopPlayback(); Haptics.selection()
        recorder.playRecording()
    }

    /// One-tap A/B Continuous Comparison: Original -> 0.35s breath -> My Recording!
    func toggleABCompare() {
        if isABComparing {
            stopABCompare()
            stopAndClear()
            recorder.stopPlayback()
            Haptics.selection()
            return
        }
        guard latestRecordingEnd > latestRecordingStart else {
            message = "本句没有可播放的原声片段。"
            return
        }
        recorder.stopPlayback()
        stopAndClear()
        isABComparing = true
        abAwaitingOriginalEnd = true
        Haptics.selection()
        audio.play(from: latestRecordingStart, to: latestRecordingEnd, full: false, loop: false)
    }

    func handleABOriginalFinished() {
        abAwaitingOriginalEnd = false
        guard isABComparing else { return }
        abCompareTask?.cancel()
        abCompareTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled, self.isABComparing else { return }
            self.recorder.playRecording { [weak self] in
                Task { @MainActor in self?.isABComparing = false }
            }
        }
    }

    func stopABCompare() {
        abCompareTask?.cancel()
        abCompareTask = nil
        abAwaitingOriginalEnd = false
        isABComparing = false
    }

    func recordAgainFromSheet() {
        sheet = nil; stopABCompare(); recorder.stopPlayback(); stopAndClear(); updateLiveActivity()
    }

    // MARK: - Dictionary & Saved Expressions

    func openGlossary(_ word: String, hints: [Material.PronunciationChange] = [], resetHistory: Bool) {
        guard !isRecordingBusy else { message = "请先结束录音与评分，再查词。"; return }
        let cleaned = word.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return }
        if audio.playing { audio.pause(); updateLiveActivity() }
        if resetHistory { glossaryHistory = [] }
        else if !glossaryWord.isEmpty && glossaryWord.caseInsensitiveCompare(cleaned) != .orderedSame { glossaryHistory.append(glossaryWord) }
        wordSpeaker.stop(); youdaoDetail = nil; youdaoError = nil; youdaoLoading = false
        glossaryWord = cleaned; glossaryHints = hints; collectionFeedback = nil
        sheet = .glossary
        wordSpeaker.speak(cleaned)
        triggerYoudaoLookup(force: false)
    }

    func popGlossaryHistory() {
        guard let previous = glossaryHistory.popLast() else { return }
        wordSpeaker.stop(); youdaoDetail = nil; youdaoError = nil; youdaoLoading = false
        glossaryWord = previous; glossaryHints = []; collectionFeedback = nil
        wordSpeaker.speak(previous)
        triggerYoudaoLookup(force: false)
    }

    func triggerYoudaoLookup(force: Bool) {
        youdaoTask?.cancel()
        let word = glossaryWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { youdaoDetail = nil; youdaoLoading = false; youdaoError = nil; return }
        if !force, let detail = youdaoDetail, detail.word.caseInsensitiveCompare(word) == .orderedSame, !detail.isEmpty { return }
        if youdaoDetail?.word.caseInsensitiveCompare(word) != .orderedSame { youdaoDetail = nil }
        youdaoLoading = true; youdaoError = nil
        youdaoTask = Task { @MainActor [weak self] in
            let detail = await YoudaoDictionaryClient.shared.lookupEnglish(word: word)
            guard let self, !Task.isCancelled, self.glossaryWord.caseInsensitiveCompare(word) == .orderedSame else { return }
            self.youdaoLoading = false
            if let detail, !detail.isEmpty { self.youdaoDetail = detail }
            else { self.youdaoError = "有道词典暂时无法查询，可参考本机词库或重试。" }
        }
    }

    func save(text: String, kind: SavedExpression.Kind, translation: String?) {
        guard let saved else { return }
        let added = saved.add(kind: kind, text: text, translation: translation, sourceTitle: material.title)
        let feedback = added ? "已加入本机\(kind.title)收藏。" : "空白或重复表达未加入。"
        if sheet == .words || sheet == .glossary { collectionFeedback = feedback } else { message = feedback }
    }
}
