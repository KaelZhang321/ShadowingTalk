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
        case .recording, .annotations, .pairing, .progress, .expressions, .reviewSync, .sendToPhone: return "已上线"
        case .push: return "本地提醒已上线 · 远程 APNs v2.4"
        case .handoff, .lan: return "v2.4 规划中（P3）"
        }
    }
    var detail: String {
        switch self {
        case .recording: return "已支持按住录音、腾讯云 SOE-N 实时评分、36 柱真实声波包络、一键 A/B 连播对比与逐词音素分析。"
        case .annotations: return "已支持随课连读/弱读/变音标注、12MB 本机词库、有道词典发音，以及随课/在线 AI 句型与单词精讲（含离线缓存）。"
        case .pairing: return "登录账号已自动绑定个人专属云端凭据，支持查看已登录设备、一键下线其他设备与轮换云端访问令牌。"
        case .progress: return "已上线跨端双向同步：自动拉取与防抖推送课程进度、100LS 累计遍数（取最大值不回退）与多设备冲突选择。"
        case .expressions: return "已上线生词、短语、整句与课程收藏双向同步，兼容 Mac 词库结构并支持 30 天删除墓碑传播。"
        case .reviewSync: return "已上线与 Mac/服务端一致的 21 参数 FSRS-6 遗忘曲线排期、三档间隔预览与跨设备到期队列同步。"
        case .sendToPhone: return "Mac 课程详情页已上线「一键发送到手机」，支持后台断点续传下载与 SHA-256 完整性校验。"
        case .push: return "已上线每日跟读与 FSRS 到期本地智能提醒（达标自动跳过）；远程 APNs 课程更新推送规划在 v2.4。"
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
