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
    case recording, annotations, pairing, progress, expressions, reviewSync, sendToPhone, push, handoff, lan
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recording: return "录音与发音评估"
        case .annotations: return "连读标注、词典与 AI 精讲"
        case .pairing: return "账号凭据与多设备管理"
        case .progress: return "学习进度跨端续学与冲突选择"
        case .expressions: return "生词、短语与收藏双向同步"
        case .reviewSync: return "FSRS-6 科学复习同步"
        case .sendToPhone: return "从 Mac 一键发送到手机"
        case .push: return "学习与复习提醒推送"
        case .handoff: return "Handoff 跨设备接力"
        case .lan: return "局域网快传"
        }
    }
    var stateLabel: String {
        switch self {
        case .recording: return "已上线"
        case .annotations: return "连读/词典已上线 · AI 精讲 v2.2"
        case .pairing: return "账号自动绑定已上线 · 设备管理 v2.3"
        case .progress, .expressions: return "v2.1 规划中（P0）"
        case .reviewSync: return "v2.2 规划中（P1）"
        case .sendToPhone, .push: return "v2.3 规划中（P2）"
        case .handoff, .lan: return "v2.4 规划中（P3）"
        }
    }
    var detail: String {
        switch self {
        case .recording: return "已支持按住录音、腾讯云 SOE-N 实时评分、36 柱真实声波包络、一键 A/B 连播对比与逐词音素分析。"
        case .annotations: return "已支持随课连读/弱读/变音标注、12MB 本机词库与有道词典查词发音；AI 句型精讲规划在 v2.2 接入。"
        case .pairing: return "登录账号已自动绑定个人专属云端凭据，无需扫码或手动填令牌；多设备会话查看与吊销规划在 v2.3。"
        case .progress: return "服务端同步接口与快照结构已就绪，iOS 学习进度合并、自动续学与冲突选择规划在 v2.1 落地。"
        case .expressions: return "当前生词、短语与整句保存在本机；跨端双向同步与软删除传播规划在 v2.1 落地。"
        case .reviewSync: return "Mac 与服务端已运行 21 参数 FSRS-6 模型；iOS 间隔排期调度与跨端到期队列规划在 v2.2 落地。"
        case .sendToPhone: return "云端课程上传与手机离线 SHA-256 下载已可用；Mac 端原生界面「一键发送到手机」按钮规划在 v2.3。"
        case .push: return "每日学习/复习本地提醒规划在 v2.3，课程更新远程 APNs 推送规划在 v2.4。"
        case .handoff: return "同 Apple ID 下从 Mac 一键接力到 iPhone 继续训练，规划在 v2.4。"
        case .lan: return "同局域网 Bonjour 直传大视频与音频，规划在 v2.4。"
        }
    }
}

/// Screen-visible current capability. Kept separate from `LinkageStatus` so tests can
/// validate all specified copy without any build pretending sync is live.
enum LinkageEnvironment {
    static let current: LinkageStatus = .localOnly
    static func copy(for status: LinkageStatus) -> String { status.headline }
}
