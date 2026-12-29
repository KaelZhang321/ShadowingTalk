import Foundation

// MARK: - 公开数学规范 FSRS-6（权重来自官方默认参数；纯 Swift 独立实现，关闭随机模糊保证跨端结果一致）

public enum SrsRating: Int, Codable, CaseIterable {
    case again = 1 // 不认识
    case hard = 2  // 模糊
    case good = 3  // 认识

    public var title: String {
        switch self {
        case .again: return "不认识"
        case .hard: return "模糊"
        case .good: return "认识"
        }
    }

    public var shortcut: String { "\(rawValue)" }
}

public struct FSRSReviewResult: Equatable {
    public var stability: Double
    public var difficulty: Double
    public var dueDay: Int
    public var intervalSeconds: Double
    public var retrievabilityBefore: Double

    public init(stability: Double, difficulty: Double, dueDay: Int, intervalSeconds: Double, retrievabilityBefore: Double) {
        self.stability = stability; self.difficulty = difficulty; self.dueDay = dueDay
        self.intervalSeconds = intervalSeconds; self.retrievabilityBefore = retrievabilityBefore
    }
}

public struct FSRS6Engine {
    public static let defaultParameters: [Double] = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
        1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542
    ]
    public static let stabilityMin = 0.001

    public var w: [Double]
    public var desiredRetention: Double
    public var maximumIntervalDays: Int

    public init(parameters: [Double] = FSRS6Engine.defaultParameters, desiredRetention: Double = 0.9, maximumIntervalDays: Int = 36500) {
        self.w = parameters.count == 21 ? parameters : FSRS6Engine.defaultParameters
        self.desiredRetention = min(0.99, max(0.5, desiredRetention))
        self.maximumIntervalDays = max(1, maximumIntervalDays)
    }

    public var decay: Double { -w[20] }
    public var factor: Double { pow(0.9, 1.0 / decay) - 1.0 }

    public func clampS(_ s: Double) -> Double { max(s, Self.stabilityMin).isFinite ? max(s, Self.stabilityMin) : Self.stabilityMin }
    public func clampD(_ d: Double) -> Double { min(10.0, max(1.0, d)) }

    /// 可提取度 R(t, S) = (1 + FACTOR * t / S) ^ DECAY
    public func retrievability(elapsedDays: Double, stability: Double) -> Double {
        guard stability > 0 else { return 0 }
        return pow(1.0 + factor * max(0, elapsedDays) / stability, decay)
    }

    public func initialStability(_ rating: SrsRating) -> Double { clampS(w[rating.rawValue - 1]) }

    public func initialDifficulty(_ rating: SrsRating, clamp: Bool = true) -> Double {
        let d = w[4] - exp(w[5] * Double(rating.rawValue - 1)) + 1.0
        return clamp ? clampD(d) : d
    }

    public func nextIntervalDaysExact(_ stability: Double) -> Double {
        let days = (clampS(stability) / factor) * (pow(desiredRetention, 1.0 / decay) - 1.0)
        return min(Double(maximumIntervalDays), max(0.0, days))
    }

    public func nextIntervalDaysRounded(_ stability: Double) -> Int {
        min(maximumIntervalDays, max(1, Int(nextIntervalDaysExact(stability).rounded())))
    }

    public func shortTermStability(_ s: Double, rating: SrsRating) -> Double {
        let increase = exp(w[17] * (Double(rating.rawValue) - 3.0 + w[18])) * pow(clampS(s), -w[19])
        let eff = rating == .again ? increase : max(1.0, increase)
        return clampS(s * eff)
    }

    public func nextDifficulty(_ d: Double, rating: SrsRating) -> Double {
        let delta = -w[6] * Double(rating.rawValue - 3)
        let damped = d + (10.0 - d) * delta / 9.0
        let meanReversion = w[7] * initialDifficulty(.good, clamp: false) + (1.0 - w[7]) * damped
        return clampD(meanReversion)
    }

    public func nextForgetStability(d: Double, s: Double, r: Double) -> Double {
        let longTerm = w[11] * pow(d, -w[12]) * (pow(s + 1.0, w[13]) - 1.0) * exp((1.0 - r) * w[14])
        // 遗忘后稳定度不得超过遗忘前 S（与 py-fsrs FSRS-6 及 Python srs_store.py 保持一致）
        return clampS(min(clampS(s), longTerm))
    }

    public func nextRecallStability(d: Double, s: Double, r: Double, rating: SrsRating) -> Double {
        let hardPenalty = rating == .hard ? w[15] : 1.0
        let easyBonus = rating == .good ? w[16] : 1.0
        return clampS(s * (1.0 + exp(w[8]) * (11.0 - d) * pow(s, -w[9]) * (exp((1.0 - r) * w[10]) - 1.0) * hardPenalty * easyBonus))
    }

    /// 计算某档评分后的记忆参数与间隔秒数（Again 为当轮重学间隔 10 分钟，dueDay 仍为今天）。
    public func review(stability: Double, difficulty: Double, lastReviewDay: Int, today: Int, rating: SrsRating) -> FSRSReviewResult {
        let isNew = lastReviewDay <= 0 || stability <= 0
        let elapsed = isNew ? 0 : max(0, today - lastReviewDay)
        let r = isNew ? 1.0 : retrievability(elapsedDays: Double(elapsed), stability: stability)
        var s: Double
        var d: Double
        if isNew {
            s = initialStability(rating)
            d = initialDifficulty(rating)
        } else if elapsed < 1 {
            s = shortTermStability(stability, rating: rating)
            d = nextDifficulty(difficulty, rating: rating)
        } else {
            s = rating == .again ? nextForgetStability(d: difficulty, s: stability, r: r)
                : nextRecallStability(d: difficulty, s: stability, r: r, rating: rating)
            d = nextDifficulty(difficulty, rating: rating)
        }
        let intervalSec: Double
        let dueDay: Int
        if rating == .again {
            intervalSec = 600 // 10 分钟后再见；当轮内还会由 SrsSession 提前插回
            dueDay = today
        } else {
            let exactDays = nextIntervalDaysExact(s)
            intervalSec = max(3600, exactDays * 86_400.0)
            dueDay = today + nextIntervalDaysRounded(s)
        }
        return FSRSReviewResult(stability: s, difficulty: d, dueDay: dueDay, intervalSeconds: intervalSec, retrievabilityBefore: r)
    }

    /// 一次算齐三档预览，保证展示与测试中间隔严格单调：again < hard < good。
    public func previewAll(stability: Double, difficulty: Double, lastReviewDay: Int, today: Int) -> [SrsRating: FSRSReviewResult] {
        let a = review(stability: stability, difficulty: difficulty, lastReviewDay: lastReviewDay, today: today, rating: .again)
        var h = review(stability: stability, difficulty: difficulty, lastReviewDay: lastReviewDay, today: today, rating: .hard)
        var g = review(stability: stability, difficulty: difficulty, lastReviewDay: lastReviewDay, today: today, rating: .good)
        // 极个别短间隔参数下 Hard/Good 可能同时触发最小步长，此处保证单调预览差
        if h.intervalSeconds <= a.intervalSeconds { h.intervalSeconds = a.intervalSeconds + 3600 }
        if g.intervalSeconds <= h.intervalSeconds { g.intervalSeconds = h.intervalSeconds + 3600 }
        _ = a
        return [.again: a, .hard: h, .good: g]
    }

    public static func intervalLabel(seconds: Double) -> String {
        if seconds < 3600 { return "\(max(1, Int(seconds / 60))) 分钟" }
        let days = seconds / 86_400.0
        if days < 1.0 { return String(format: "%.1f 小时", seconds / 3600.0) }
        if abs(days.rounded() - days) < 0.06 { return "\(Int(days.rounded())) 天" }
        return String(format: "%.1f 天", days)
    }
}
