import ActivityKit
import Foundation

/// Shared between the app and the Live Activity widget extension.
public struct ShadowingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var stepTitle: String
        public var sentenceText: String
        public var translation: String?
        public var sentenceIndex: Int
        public var sentenceTotal: Int
        public var isPlaying: Bool
        public var isRecording: Bool
        public var progress: Double
        public var updatedAt: Date

        public init(stepTitle: String,
                    sentenceText: String,
                    translation: String? = nil,
                    sentenceIndex: Int,
                    sentenceTotal: Int,
                    isPlaying: Bool,
                    isRecording: Bool,
                    progress: Double,
                    updatedAt: Date = Date()) {
            self.stepTitle = stepTitle
            self.sentenceText = sentenceText
            self.translation = translation
            self.sentenceIndex = sentenceIndex
            self.sentenceTotal = sentenceTotal
            self.isPlaying = isPlaying
            self.isRecording = isRecording
            self.progress = progress
            self.updatedAt = updatedAt
        }
    }

    public var courseTitle: String
    public var trackTitle: String

    public init(courseTitle: String, trackTitle: String) {
        self.courseTitle = courseTitle
        self.trackTitle = trackTitle
    }
}
