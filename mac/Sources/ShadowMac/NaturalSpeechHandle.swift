import Foundation

/// Compatibility handle for existing word/phrase/review call sites.
@MainActor
final class NaturalSpeechHandle {
    private let owner = UUID()
    var rate: Float = 165
    var language = "en-US"
    private(set) var isSpeaking = false
    func startSpeaking(_ text: String) {
        stopSpeaking()
        isSpeaking = true
        NaturalSpeechService.shared.speak(text, language: language, rate: Double(rate), owner: owner,
            onCancel: { [weak self] in self?.isSpeaking = false },
            completion: { [weak self] in self?.isSpeaking = false })
    }
    func stopSpeaking() {
        NaturalSpeechService.shared.stop(owner: owner)
        isSpeaking = false
    }
}
