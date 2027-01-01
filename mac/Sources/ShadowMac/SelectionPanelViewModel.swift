import AppKit
import Foundation
import ShadowCore

extension Notification.Name {
    static let shadowSelectionClosePanel = Notification.Name("shadow.selection.closePanel")
}

/// 划词浮窗状态：翻译、逐词解读、Harper 本地语法纠错 + LanguageTool 可选增强、原文回填。
@MainActor
final class SelectionPanelViewModel: ObservableObject {
    @Published var query = ""
    @Published var contextSentence: String?
    @Published var sourceLabel = ""
    @Published var isManual = false
    @Published var isRevisionMode = false
    @Published var isPinned = false
    @Published var isLoadingTranslation = false
    @Published var isCheckingRevision = false
    @Published var translation: String?
    @Published var translationProviderLabel = ""
    @Published var wordInsight: WordInsight?
    @Published var revisionResult: RevisionResult?
    @Published var errorMessage: String?
    @Published var measuredContentHeight: CGFloat = 0
    @Published private(set) var captureSource: CaptureSource?

    private(set) var targetApplication: NSRunningApplication?
    private var generation = 0
    private var lookupTask: Task<Void, Never>?
    private var revisionTask: Task<Void, Never>?
    private let speechOwner = UUID()

    var revisionIssues: [RevisionIssue] { revisionResult?.issues ?? [] }

    /// 仅在文本来源支持原地替换时提供「替换原文」（OCR 截图与手动输入只复制修正句）。
    var allowsReplaceInOriginal: Bool {
        switch captureSource {
        case .accessibility, .clipboardHotkey, .pasteboardDirect: return true
        case .ocr, .manual, .none: return false
        }
    }

    var correctedText: String {
        RevisionEngine.applyAll(issues: revisionIssues, to: query)
    }

    var hasFixableIssues: Bool {
        revisionIssues.contains { !$0.replacements.isEmpty }
    }

    var isEnglish: Bool {
        LanguagePair.detect(for: query) == .enToZh
    }

    static func isWordLike(_ raw: String) -> Bool {
        let text = raw.trimmed
        guard !text.isEmpty, text.count <= 40 else { return false }
        if text.contains(where: { "。！？!?;；\n".contains($0) }) { return false }
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        return !tokens.isEmpty && tokens.count <= 3
    }

    // MARK: Lifecycle

    func show(capture: CaptureResult?, targetApp: NSRunningApplication? = nil) {
        resetState()
        targetApplication = targetApp ?? NSWorkspace.shared.frontmostApplication
        guard let capture else {
            isManual = true
            sourceLabel = "手动输入"
            return
        }
        captureSource = capture.source
        contextSentence = capture.context
        sourceLabel = capture.appName ?? "未知应用"
        query = capture.text
        let text = capture.text.trimmed
        guard !text.isEmpty else {
            isManual = true
            errorMessage = "没有读到选中文本，请手动输入"
            return
        }
        autoSpeakIfEnglish(text)
        startLookup()
    }

    func showManual(initialText: String = "", targetApp: NSRunningApplication? = nil) {
        resetState()
        targetApplication = targetApp ?? NSWorkspace.shared.frontmostApplication
        isManual = true
        sourceLabel = "手动输入"
        query = initialText
    }

    func beginManualEdit() {
        resetState(preserveTarget: true)
        isManual = true
        if sourceLabel.isEmpty { sourceLabel = "手动输入" }
    }

    func submitManual() {
        let text = query.trimmed
        guard !text.isEmpty else {
            errorMessage = "请输入要翻译或纠错的文字"
            return
        }
        isManual = false
        errorMessage = nil
        if isRevisionMode {
            runInPlaceRevision(text)
        } else {
            startLookup()
        }
    }

    func showRevision(capture: CaptureResult, targetApp: NSRunningApplication?) {
        resetState()
        targetApplication = targetApp
        captureSource = capture.source
        sourceLabel = capture.appName ?? "未知应用"
        query = capture.text
        isRevisionMode = true
        let text = capture.text.trimmed
        guard !text.isEmpty else {
            errorMessage = "没有读到选中文本"
            return
        }
        autoSpeakIfEnglish(text)
        runInPlaceRevision(text)
    }

    func startRevisionMode() {
        let text = query.trimmed
        guard !text.isEmpty else { return }
        isRevisionMode = true
        isManual = false
        runInPlaceRevision(text)
    }

    func switchToTranslationMode() {
        isRevisionMode = false
        startLookup()
    }

    // MARK: Translation + local lookup

    private func startLookup() {
        let text = query.trimmed
        guard !text.isEmpty else { return }
        generation += 1
        let token = generation
        lookupTask?.cancel()
        revisionTask?.cancel()
        isLoadingTranslation = true
        isCheckingRevision = false
        translation = nil
        wordInsight = nil
        revisionResult = nil
        errorMessage = nil

        let pair = LanguagePair.detect(for: text)
        let provider = TranslationPreferences.provider
        if pair == .enToZh && Self.isWordLike(text) {
            let deck = AppState.current?.deck
            let savedGlosses = (AppState.current?.srsDeck.all ?? [])
                .filter { $0.kind == "word" && !$0.front.isEmpty }
                .map { SavedGloss(term: $0.front, meaning: $0.back) }
            if let deck {
                wordInsight = WordInsightBuilder.build(deck: deck, raw: text, savedVocabulary: savedGlosses)
            }
        }

        let targetProvider = provider
        lookupTask = Task { [weak self] in
            do {
                let result = try await OnlineTranslateService.translate(text, provider: targetProvider, pair: pair)
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.translation = result.text
                    self.translationProviderLabel = result.provider.meaningSource.displayName
                    self.isLoadingTranslation = false
                }
            } catch {
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.errorMessage = error.localizedDescription
                    self.isLoadingTranslation = false
                }
            }
        }

        if pair == .enToZh {
            runRevisionCheck(text: text, token: token)
        }
    }

    private func runInPlaceRevision(_ text: String) {
        generation += 1
        let token = generation
        lookupTask?.cancel()
        revisionTask?.cancel()
        errorMessage = nil
        translation = nil
        wordInsight = nil
        isLoadingTranslation = false
        revisionResult = nil
        isCheckingRevision = true
        runRevisionCheck(text: text, token: token)
    }

    private func runRevisionCheck(text: String, token: Int) {
        isCheckingRevision = true
        let languageToolEnabled = SelectionPreferences.languageToolEnabled
        let endpoint = SelectionPreferences.languageToolEndpoint
        revisionTask = Task { [weak self] in
            // 1. 本地 Harper：毫秒级离线检查
            let harper = await Task.detached(priority: .userInitiated) {
                HarperLocalClient.check(text: text, language: "en-US")
            }.value
            await MainActor.run {
                guard let self, self.generation == token else { return }
                self.revisionResult = harper
            }
            // 2. 可选服务端 LanguageTool：与 Harper 结果合并，失败时保留本地结果
            if languageToolEnabled,
               let lt = try? await LanguageToolClient.check(text: text, language: "en-US", endpoint: endpoint) {
                let merged = RevisionResult(
                    originalText: text,
                    issues: RevisionEngine.mergeIssues([harper.issues, lt.issues]),
                    activeSources: [.harperLocal, .languageTool]
                )
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.revisionResult = merged
                    self.isCheckingRevision = false
                }
            } else {
                await MainActor.run {
                    guard let self, self.generation == token else { return }
                    self.isCheckingRevision = false
                }
            }
        }
    }

    func setError(_ message: String) {
        errorMessage = message
    }

    func setMeasuredContentHeight(_ height: CGFloat) {
        let rounded = ceil(height)
        guard abs(rounded - measuredContentHeight) > 0.5 else { return }
        measuredContentHeight = rounded
    }

    // MARK: Actions

    func applySingleAndReplace(issue: RevisionIssue, replacement: String) {
        let corrected = RevisionEngine.apply(issue: issue, replacement: replacement, to: query)
        if allowsReplaceInOriginal {
            replaceInOriginalApp(with: corrected)
        } else {
            copyToPasteboard(corrected)
        }
    }

    func replaceAllAndReplace() {
        let corrected = correctedText
        guard corrected != query else {
            copyToPasteboard(query)
            return
        }
        if allowsReplaceInOriginal {
            replaceInOriginalApp(with: corrected)
        } else {
            copyToPasteboard(corrected)
        }
    }

    func copyCorrected() {
        copyToPasteboard(correctedText)
    }

    func copyTranslation() {
        guard let translation, !translation.isEmpty else { return }
        copyToPasteboard(translation)
    }

    func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    func replaceInOriginalApp(with newText: String) {
        let pb = NSPasteboard.general
        let previousString = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(newText, forType: .string)

        NotificationCenter.default.post(name: .shadowSelectionClosePanel, object: nil)
        let target = targetApplication
        if let target, target.bundleIdentifier != Bundle.main.bundleIdentifier {
            target.activate(options: [])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard let target, target.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            let src = CGEventSource(stateID: .hidSystemState)
            let vDown = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
            vDown?.flags = .maskCommand
            let vUp = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
            vUp?.flags = .maskCommand
            vDown?.post(tap: .cghidEventTap)
            vUp?.post(tap: .cghidEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if let previousString {
                pb.clearContents()
                pb.setString(previousString, forType: .string)
            }
        }
    }

    func openInWordLookup() {
        let text = query.trimmed
        NotificationCenter.default.post(name: .shadowSelectionClosePanel, object: nil)
        AppState.current?.openWordLookup(with: text)
    }

    func togglePinned() {
        isPinned.toggle()
    }

    func close() {
        NotificationCenter.default.post(name: .shadowSelectionClosePanel, object: nil)
    }

    func collectCurrentWord() {
        guard let insight = wordInsight else { return }
        let key = insight.lemma.isEmpty ? insight.raw : insight.lemma
        _ = AppState.current?.toggleVocab(wordKey: key, atLabel: "划词翻译")
    }

    func speakSource() {
        let text = query.trimmed
        guard !text.isEmpty else { return }
        let chineseSource = LanguagePair.detect(for: text) == .zhToEn
        NaturalSpeechService.shared.speak(text, language: chineseSource ? "zh-CN" : "en-US", owner: speechOwner)
    }

    /// 划词浮窗出现时默认朗读一次英文原文（每个新选区只自动读一次；手动输入/中文不自动读）。
    private func autoSpeakIfEnglish(_ text: String) {
        guard LanguagePair.detect(for: text) == .enToZh else { return }
        NaturalSpeechService.shared.speak(text, language: "en-US", owner: speechOwner)
    }

    func speakTranslation() {
        guard let translation, !translation.isEmpty else { return }
        let isChineseTarget = LanguagePair.detect(for: query) == .enToZh
        NaturalSpeechService.shared.speak(translation, language: isChineseTarget ? "zh-CN" : "en-US", owner: speechOwner)
    }

    func speakCorrected() {
        let text = isRevisionMode ? correctedText : (translation ?? query)
        guard !text.isEmpty else { return }
        let chinese = LanguagePair.detect(for: query) == .enToZh ? false : true
        NaturalSpeechService.shared.speak(text, language: chinese ? "zh-CN" : "en-US", owner: speechOwner)
    }

    private func resetState(preserveTarget: Bool = false) {
        NaturalSpeechService.shared.stop(owner: speechOwner)
        generation += 1
        lookupTask?.cancel()
        revisionTask?.cancel()
        lookupTask = nil
        revisionTask = nil
        query = ""
        contextSentence = nil
        captureSource = nil
        if !preserveTarget { sourceLabel = "" }
        isManual = false
        isRevisionMode = false
        isPinned = false
        isLoadingTranslation = false
        isCheckingRevision = false
        translation = nil
        translationProviderLabel = ""
        wordInsight = nil
        revisionResult = nil
        errorMessage = nil
        if !preserveTarget { targetApplication = nil }
    }
}
