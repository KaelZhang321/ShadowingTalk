import Foundation

// MARK: - 一键脱敏 AI 诊断报告（红线：绝不包含 API Key 原文）

public enum AIDiagnosticsReport {
    public static func build(
        appVersion: String,
        osDescription: String,
        endpoint: String,
        model: String,
        hasKey: Bool,
        httpStatus: Int?,
        latencyMs: Int?,
        requestID: String?,
        errorMessage: String,
        networkReachable: Bool?,
        engineMode: String,
        redactSecrets: [String] = [],
        now: Date = Date()
    ) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        let kindGuess: String = {
            if httpStatus == 401 || httpStatus == 403 {
                return hasKey ? "鉴权失败（Key 已携带，可能被拒绝或额度不足）" : "未携带 Key（hasKey=否）但上游拒绝：请检查本地 Keychain / 本机引擎配置是否已下发"
            }
            if let code = httpStatus, code == 404 { return "端点路径不存在（检查 base 是否漏了 /v1 或填成了网页地址）" }
            if let code = httpStatus, code >= 500 { return "上游服务异常（HTTP \(code)）" }
            let e = errorMessage.lowercased()
            if e.contains("timed out") || e.contains("timeout") { return "请求超时（检查 Ollama 是否已启动或模型冷启动过慢）" }
            if e.contains("could not connect") || e.contains("connection refused") || e.contains("offline") || networkReachable == false {
                return "连接失败（本机 Ollama 未启动、端口不对，或代理拦截了局域网地址）"
            }
            if e.contains("not_configured") || errorMessage.contains("尚未配置") { return "LLM 尚未配置" }
            return "未分类错误"
        }()

        var lines = [
            "ShadowingTalk AI 诊断报告",
            "时间(UTC): \(fmt.string(from: now))",
            "App 版本: \(appVersion)",
            "系统: \(osDescription)",
            "引擎模式: \(engineMode)",
            "Provider/端点: \(endpoint.isEmpty ? "(未填写)" : endpoint)",
            "模型: \(model.isEmpty ? "(未填写)" : model)",
            "当前网络可达: \(networkReachable.map { $0 ? "是" : "否" } ?? "未知")",
            "请求是否携带 Key: \(hasKey ? "是" : "否") (hasKey=\(hasKey))",
            "HTTP 状态码: \(httpStatus.map(String.init) ?? "无（未拿到 HTTP 响应）")",
            "耗时: \(latencyMs.map { "\($0) ms" } ?? "未知")",
            "Request ID: \(requestID?.isEmpty == false ? requestID! : "无")",
            "初步判断: \(kindGuess)",
            "错误摘要: \(errorMessage.prefix(600))"
        ]
        var joined = lines.joined(separator: "\n")
        for secret in redactSecrets where secret.count >= 4 {
            joined = joined.replacingOccurrences(of: secret, with: "<REDACTED>")
        }
        // 兜底：任何 Bearer xxx 或 sk- 样式长串也一并抹掉
        if let re = try? NSRegularExpression(pattern: #"(Bearer\s+)[A-Za-z0-9._\-]{8,}"#) {
            let ns = joined as NSString
            joined = re.stringByReplacingMatches(in: joined, range: NSRange(location: 0, length: ns.length), withTemplate: "$1<REDACTED>")
        }
        if let re = try? NSRegularExpression(pattern: #"sk-[A-Za-z0-9]{12,}"#) {
            let ns = joined as NSString
            joined = re.stringByReplacingMatches(in: joined, range: NSRange(location: 0, length: ns.length), withTemplate: "sk-<REDACTED>")
        }
        lines = joined.components(separatedBy: "\n")
        return lines.joined(separator: "\n")
    }

    /// 从 NSError / URLError 尽力提取状态码与请求 ID。
    public static func statusAndRequestID(from error: Error) -> (Int?, String?, Int?) {
        let ns = error as NSError
        var status: Int? = nil
        var rid: String? = nil
        if let resp = ns.userInfo["NSHTTPURLResponse"] as? HTTPURLResponse {
            status = resp.statusCode
            rid = resp.value(forHTTPHeaderField: "X-Request-Id") ?? resp.value(forHTTPHeaderField: "x-request-id")
        }
        // 部分自定义错误把状态码放进 userInfo 字符串描述，兜底解析 HTTP 401 等文本
        if status == nil, let m = error.localizedDescription.range(of: #"HTTP\s*(\d{3})"#, options: .regularExpression) {
            let digits = error.localizedDescription[m].filter(\.isNumber)
            status = Int(digits)
        }
        return (status, rid, nil)
    }
}
