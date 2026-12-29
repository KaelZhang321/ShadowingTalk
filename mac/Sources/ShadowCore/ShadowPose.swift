import Foundation

// MARK: - 一键跟读「组合姿势」：盲听遮罩 + 单句循环 + 0.75x 三态合一，状态诚实

public struct ShadowPoseState: Equatable {
    public static let targetSpeed: Float = 0.75
    public private(set) var requested = false
    public var savedSpeed: Float = 1.0
    public var savedSubMode: SubtitleDisplayMode = .english
    public var savedLoop = false
    public var poseActiveBeforeExit = false
    public var lastAutoExitReason: String = ""

    public init() {}

    public func isActive(blind: Bool, loop: Bool, speed: Float) -> Bool {
        requested && blind && loop && abs(speed - Self.targetSpeed) < 0.005
    }

    public var isTemporarilyRevealedNonPersistent: Bool { true }

    /// 开启姿势：保存当前语速/字幕/循环快照，返回进入后应施加的目标状态。
    public mutating func enter(currentSpeed: Float, currentSubMode: SubtitleDisplayMode, currentLoop: Bool) -> (speed: Float, subMode: SubtitleDisplayMode, loop: Bool) {
        if !requested {
            savedSpeed = currentSpeed
            savedSubMode = currentSubMode
            savedLoop = currentLoop
        }
        requested = true
        lastAutoExitReason = ""
        return (Self.targetSpeed, .hidden, true)
    }

    /// 主动退出姿势：恢复进入前保存的语速与字幕/循环快照。
    public mutating func exitRestoring() -> (speed: Float, subMode: SubtitleDisplayMode, loop: Bool) {
        requested = false
        lastAutoExitReason = ""
        return (savedSpeed, savedSubMode, savedLoop)
    }

    /// 外部状态变化时调用：若用户手动改掉了三项之一，自动退出姿势且不残留「跟读中」假状态。
    /// 保留用户刚手动改过的语速/字幕，循环恢复进入前快照。
    public mutating func reconcileSimple(blind: Bool, loop: Bool, speed: Float) -> (speed: Float, subMode: SubtitleDisplayMode, loop: Bool)? {
        guard requested else { return nil }
        if blind && loop && abs(speed - Self.targetSpeed) < 0.005 { return nil }
        requested = false
        var reasons: [String] = []
        if !blind { reasons.append("字幕已打开") }
        if !loop { reasons.append("单句循环已关闭") }
        if abs(speed - Self.targetSpeed) >= 0.005 { reasons.append("语速已调整") }
        lastAutoExitReason = reasons.joined(separator: "、")
        let outSpeed = abs(speed - Self.targetSpeed) >= 0.005 ? speed : savedSpeed
        let outSub: SubtitleDisplayMode = blind ? savedSubMode : .english
        return (outSpeed, outSub, savedLoop)
    }

    /// 临时揭晓遮罩：盲听激活时某句 startMs 被点开；切句后调用方将 revealedStartMs 置 nil 即自动重遮。
    public static func shouldMaskSentence(isPoseActive: Bool, subMode: SubtitleDisplayMode, sentenceStartMs: Int, revealedStartMs: Int?) -> Bool {
        guard isPoseActive, subMode == .hidden else { return false }
        return revealedStartMs != sentenceStartMs
    }
}
