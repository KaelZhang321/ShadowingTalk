import Foundation

/// 03 规格 §7.4 的联动状态文案。当前构建不会产生任何“已同步”状态：
/// 配对、进度同步与冲突处理仍是 P1 待开发；UI 只使用 `.localOnly`。
enum LinkageStatus: Equatable {
    case localOnly
    case synced(deviceName: String, minutesAgo: Int)
    case syncing
    case offline(pending: Int)
    case pending(Int)
    case conflict(macSentence: Int, localSentence: Int)
    case unpaired
    case pairingExpired
    case revoked

    var headline: String {
        switch self {
        case .localOnly: return "本机学习 · 尚未支持跨端同步"
        case .synced(let name, let minutes): return "已与「\(name)」同步 · \(minutes) 分钟前"
        case .syncing: return "正在同步学习进度…"
        case .offline: return "当前离线，学习记录将在联网后同步"
        case .pending(let count): return "有 \(count) 项记录待同步"
        case .conflict(let mac, _): return "这门课在 Mac 上学到了第 \(mac) 句，比这里更新"
        case .unpaired: return "连接 Mac，让课程和进度保持一致"
        case .pairingExpired: return "二维码已过期（10 分钟有效）"
        case .revoked: return "此手机已在 Mac 上取消配对"
        }
    }

    var actionTitle: String? {
        switch self {
        case .pending: return "立即同步"
        case .conflict: return "从 Mac 的位置继续"
        case .unpaired: return "扫码连接"
        case .pairingExpired: return "在 Mac 上刷新"
        case .revoked: return "重新扫码"
        case .localOnly, .synced, .syncing, .offline: return nil
        }
    }

    var conflictAlternative: String? {
        if case .conflict = self { return "保留这里的进度" }
        return nil
    }

    var isImplemented: Bool { self == .localOnly }

    /// Test-only enumeration of specified states (the build never creates synced states).
    static var allCasesForCheck: [LinkageStatus] {
        [.localOnly, .synced(deviceName: "Mac", minutesAgo: 0), .syncing, .offline(pending: 0), .pending(0), .conflict(macSentence: 0, localSentence: 0), .unpaired, .pairingExpired, .revoked]
    }
}

enum LinkageCapability: String, CaseIterable, Identifiable {
    case pairing, sendToPhone, annotations, progress, reviewSync, expressions, handoff, push, lan, recording
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pairing: return "配对与设备令牌"
        case .sendToPhone: return "从 Mac 发送到手机"
        case .annotations: return "精讲与连读标注随课"
        case .progress: return "学习进度续学与冲突选择"
        case .reviewSync: return "FSRS 复习同步"
        case .expressions: return "生词、短语与收藏同步"
        case .handoff: return "Handoff"
        case .push: return "后台推送"
        case .lan: return "局域网快传"
        case .recording: return "录音与发音评估"
        }
    }
    var stateLabel: String {
        switch self {
        case .sendToPhone: return "上传与下载可用 · Mac 按钮待开发"
        case .pairing, .annotations, .progress: return "P1 待开发"
        case .reviewSync, .expressions: return "P2 待开发"
        case .handoff, .push, .lan, .recording: return "P3 待开发"
        }
    }
    var detail: String {
        switch self {
        case .pairing: return "Mac 展示二维码，手机扫码换取可撤销设备令牌（当前仅静态单令牌）。"
        case .sendToPhone: return "云库上传工具可传课程与字幕，手机可下载；Mac 内「发送到手机」按钮尚未实现。"
        case .annotations: return "Cloud v1 字幕尚不含精讲、连读与词义字段，暂无可随课下载的标注。"
        case .progress: return "当前学习位置只保存在本机；与 Mac 合并、冲突选择尚未实现。"
        case .reviewSync: return "Mac 已有 FSRS 接口；手机尚未接入，也未做多用户隔离。"
        case .expressions: return "本机收藏不上传，双向同步与删除传播尚未实现。"
        case .handoff: return "需要同一 Apple ID，规划为辅助入口，不是主同步方式。"
        case .push: return "课程更新与复习提醒推送尚未实现。"
        case .lan: return "同局域网 Bonjour 快速传输尚未实现。"
        case .recording: return "手机不录音、不评分；录音对比与发音评估规划在后续阶段。"
        }
    }
}

/// Screen-visible current capability. Kept separate from `LinkageStatus` so tests can
/// validate all specified copy without any build pretending sync is live.
enum LinkageEnvironment {
    static let current: LinkageStatus = .localOnly
    static func copy(for status: LinkageStatus) -> String { status.headline }
}
