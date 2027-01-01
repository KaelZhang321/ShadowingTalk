import Foundation
import CFNetwork
import HarperFFI

/// 修订建议分类。
public enum RevisionCategory: String, Codable, Sendable, CaseIterable {
    case spelling
    case grammar
    case wordChoice
    case style

    public var displayName: String {
        switch self {
        case .spelling: return "拼写"
        case .grammar: return "语法"
        case .wordChoice: return "用词与搭配"
        case .style: return "风格与简洁"
        }
    }

    public var priority: Int {
        switch self {
        case .spelling: return 0
        case .grammar: return 1
        case .wordChoice: return 2
        case .style: return 3
        }
    }
}

/// 修订建议来源引擎（支持本地 Harper + 服务端 LanguageTool 双引擎融合）。
public enum RevisionSource: String, Codable, Sendable, Equatable {
    case harperLocal = "harper"
    case languageTool = "languagetool"

    public var displayName: String {
        switch self {
        case .harperLocal: return "本地 Harper"
        case .languageTool: return "LanguageTool"
        }
    }
}

/// 单条修订建议。
public struct RevisionIssue: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String
    /// UTF-16 字符偏移（与 LanguageTool / NSString 偏移保持一致）。
    public var offset: Int
    /// UTF-16 字符长度。
    public var length: Int
    public var originalText: String
    public var category: RevisionCategory
    public var message: String
    public var shortMessage: String
    public var replacements: [String]
    public var ruleID: String
    public var source: RevisionSource

    public init(id: String = UUID().uuidString,
                offset: Int,
                length: Int,
                originalText: String,
                category: RevisionCategory,
                message: String,
                shortMessage: String = "",
                replacements: [String],
                ruleID: String = "",
                source: RevisionSource) {
        self.id = id
        self.offset = offset
        self.length = length
        self.originalText = originalText
        self.category = category
        self.message = message
        self.shortMessage = shortMessage
        self.replacements = replacements
        self.ruleID = ruleID
        self.source = source
    }

    public var endOffset: Int { offset + length }
}

/// 一次修订检查的聚合结果。
public struct RevisionResult: Sendable, Equatable {
    public var originalText: String
    public var issues: [RevisionIssue]
    public var activeSources: [RevisionSource]
    public var checkedAt: Date

    public init(originalText: String,
                issues: [RevisionIssue],
                activeSources: [RevisionSource],
                checkedAt: Date = Date()) {
        self.originalText = originalText
        self.issues = issues
        self.activeSources = activeSources
        self.checkedAt = checkedAt
    }
}

/// 修订核心工具：区间去重合并与安全文本替换。
public enum RevisionEngine {
    /// 合并多个引擎（如本地 Harper + 服务端 LanguageTool）的建议，按偏移排序并对重叠区间去重。
    /// 当两处建议重叠时，优先保留 LanguageTool 或候选替换更完整的一条。
    public static func mergeIssues(_ lists: [[RevisionIssue]]) -> [RevisionIssue] {
        let flat = lists.flatMap { $0 }.filter { $0.length > 0 && $0.offset >= 0 }
        let sorted = flat.sorted { a, b in
            if a.offset != b.offset { return a.offset < b.offset }
            if a.source != b.source { return a.source == .languageTool }
            return a.replacements.count > b.replacements.count
        }
        var merged: [RevisionIssue] = []
        for item in sorted {
            if let last = merged.last, item.offset < last.endOffset {
                // 区间重叠：若新项来自 LanguageTool 且旧项来自 Harper，替换旧项
                if item.source == .languageTool && last.source == .harperLocal {
                    merged[merged.count - 1] = item
                }
                continue
            }
            merged.append(item)
        }
        return merged
    }

    /// 对原文应用单条修订建议（按 UTF-16 偏移安全替换）。
    public static func apply(issue: RevisionIssue, replacement: String, to text: String) -> String {
        let ns = text as NSString
        guard issue.offset >= 0, issue.offset + issue.length <= ns.length else { return text }
        return ns.replacingCharacters(in: NSRange(location: issue.offset, length: issue.length), with: replacement)
    }

    /// 对原文批量应用所有有候选替换项的非重叠建议（从右向左替换以保持偏移准确）。
    public static func applyAll(issues: [RevisionIssue], to text: String) -> String {
        let applicable = mergeIssues([issues]).filter { !$0.replacements.isEmpty }
        var current = text as NSString
        for issue in applicable.reversed() {
            guard issue.offset >= 0, issue.offset + issue.length <= current.length,
                  let rep = issue.replacements.first else { continue }
            current = current.replacingCharacters(
                in: NSRange(location: issue.offset, length: issue.length),
                with: rep
            ) as NSString
        }
        return current as String
    }

    /// 针对常见中式英语/时态错误的离线快速规则补充（<1ms），弥补通用拼写引擎对时态呼应的盲区。
    public static func localGrammarSupplement(text: String) -> [RevisionIssue] {
        let ns = text as NSString
        guard ns.length > 0 else { return [] }
        let lower = text.lowercased()
        var issues: [RevisionIssue] = []

        // 1. 句中独立小写 "i" → "I"
        if let regex = try? NSRegularExpression(pattern: #"\bi\b"#) {
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let word = ns.substring(with: m.range)
                if word == "i" {
                    issues.append(RevisionIssue(
                        id: "rule-cap-i-\(m.range.location)",
                        offset: m.range.location,
                        length: m.range.length,
                        originalText: word,
                        category: .spelling,
                        message: "第一人称代词“I”在英文中始终需要大写。",
                        shortMessage: "大小写",
                        replacements: ["I"],
                        ruleID: "LEXIFLOW_CAP_I",
                        source: .harperLocal
                    ))
                }
            }
        }

        // 2. 一般过去时时间标志 + 现在时 be 动词（如 "I am happy last year" → "was"）
        let pastMarkers = ["yesterday", "last year", "last month", "last week", "last night", "days ago", "weeks ago", "months ago", "years ago"]
        if pastMarkers.contains(where: { lower.contains($0) }) {
            if let regex = try? NSRegularExpression(pattern: #"\b(am|is|are)\b"#, options: .caseInsensitive) {
                for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let orig = ns.substring(with: m.range)
                    let rep: String
                    switch orig.lowercased() {
                    case "am", "is": rep = orig.first?.isUppercase == true ? "Was" : "was"
                    default: rep = orig.first?.isUppercase == true ? "Were" : "were"
                    }
                    issues.append(RevisionIssue(
                        id: "rule-past-be-\(m.range.location)",
                        offset: m.range.location,
                        length: m.range.length,
                        originalText: orig,
                        category: .grammar,
                        message: "句中包含过去时间状语（如 last year / yesterday），be 动词应使用过去式「\(rep)」。",
                        shortMessage: "时态一致",
                        replacements: [rep],
                        ruleID: "LEXIFLOW_PAST_TENSE_BE",
                        source: .harperLocal
                    ))
                }
            }
        }

        // 3. 第三人称单数主谓一致（he/she/it don't → doesn't, he/she/it are → is）
        if let regex = try? NSRegularExpression(pattern: #"\b(he|she|it)\s+(don't|are)\b"#, options: .caseInsensitive) {
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let verbRange = m.range(at: 2)
                let orig = ns.substring(with: verbRange)
                let rep = orig.lowercased() == "don't" ? "doesn't" : "is"
                issues.append(RevisionIssue(
                    id: "rule-sva-\(verbRange.location)",
                    offset: verbRange.location,
                    length: verbRange.length,
                    originalText: orig,
                    category: .grammar,
                    message: "第三人称单数主语（he / she / it）后应使用「\(rep)」。",
                    shortMessage: "主谓一致",
                    replacements: [rep],
                    ruleID: "LEXIFLOW_SVA_3SG",
                    source: .harperLocal
                ))
            }
        }

        // 4. 常见不可数名词误加复数 -s（informations, advices, equipments, homeworks, knowledges, furnitures）
        let uncountableMap: [String: String] = [
            "informations": "information",
            "advices": "advice",
            "equipments": "equipment",
            "homeworks": "homework",
            "knowledges": "knowledge",
            "furnitures": "furniture",
            "progresses": "progress"
        ]
        if let regex = try? NSRegularExpression(pattern: #"\b(informations|advices|equipments|homeworks|knowledges|furnitures|progresses)\b"#, options: .caseInsensitive) {
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let orig = ns.substring(with: m.range)
                if let rep = uncountableMap[orig.lowercased()] {
                    issues.append(RevisionIssue(
                        id: "rule-uncountable-\(m.range.location)",
                        offset: m.range.location,
                        length: m.range.length,
                        originalText: orig,
                        category: .grammar,
                        message: "「\(rep)」为不可数名词，通常不加复数 -s。",
                        shortMessage: "不可数名词",
                        replacements: [rep],
                        ruleID: "LEXIFLOW_UNCOUNTABLE",
                        source: .harperLocal
                    ))
                }
            }
        }

        return issues
    }
}

/// LanguageTool HTTP 客户端（支持官方公共 API 与自建 Docker 服务 `POST /v2/check`）。
public enum LanguageToolClient {
    public static let defaultEndpoint = "https://api.languagetool.org"

    public enum ClientError: LocalizedError {
        case invalidEndpoint
        case emptyText
        case httpError(Int)
        case invalidResponse

        public var errorDescription: String? {
            switch self {
            case .invalidEndpoint: return "LanguageTool 服务地址无效"
            case .emptyText: return "请输入需要修订的文本"
            case .httpError(let code):
                if code == 429 { return "LanguageTool 请求过于频繁（HTTP 429），可稍后再试或在设置中填写自建服务地址" }
                return "LanguageTool 服务返回异常（HTTP \(code)）"
            case .invalidResponse: return "LanguageTool 响应格式无法解析"
            }
        }
    }

    public static func check(text: String,
                             language: String = "auto",
                             endpoint: String = defaultEndpoint) async throws -> RevisionResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ClientError.emptyText }

        let base = endpoint.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlString = base.hasSuffix("/v2/check") ? base : "\(base)/v2/check"
        guard let url = URL(string: urlString) else { throw ClientError.invalidEndpoint }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ShadowingTalk/2.2.1", forHTTPHeaderField: "User-Agent")

        let encodedText = formEncode(text)
        let encodedLang = formEncode(language.isEmpty ? "auto" : language)
        req.httpBody = "text=\(encodedText)&language=\(encodedLang)&enabledOnly=false".data(using: .utf8)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        if let proxy = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [AnyHashable: Any] {
            config.connectionProxyDictionary = proxy
        }
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw ClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw ClientError.httpError(http.statusCode) }

        let issues = try parseResponse(data, originalText: text)
        return RevisionResult(originalText: text, issues: issues, activeSources: [.languageTool])
    }

    /// 纯函数解析 LanguageTool `/v2/check` JSON 响应，便于单元测试。
    public static func parseResponse(_ data: Data, originalText: String) throws -> [RevisionIssue] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let matches = root["matches"] as? [[String: Any]] else {
            throw ClientError.invalidResponse
        }
        let ns = originalText as NSString
        var results: [RevisionIssue] = []
        for (idx, m) in matches.enumerated() {
            guard let offset = m["offset"] as? Int,
                  let length = m["length"] as? Int,
                  offset >= 0, length > 0, offset + length <= ns.length else { continue }
            let orig = ns.substring(with: NSRange(location: offset, length: length))
            let message = (m["message"] as? String) ?? ""
            let shortMessage = (m["shortMessage"] as? String) ?? ""
            let reps: [String] = (m["replacements"] as? [[String: Any]] ?? [])
                .compactMap { $0["value"] as? String }
                .filter { !$0.isEmpty }
                .prefix(5)
                .map { $0 }

            let rule = m["rule"] as? [String: Any]
            let ruleID = (rule?["id"] as? String) ?? ""
            let issueType = (rule?["issueType"] as? String)?.lowercased() ?? ""
            let catID = ((rule?["category"] as? [String: Any])?["id"] as? String)?.uppercased() ?? ""
            let category = mapCategory(issueType: issueType, categoryID: catID)

            results.append(RevisionIssue(
                id: "lt-\(offset)-\(length)-\(idx)",
                offset: offset,
                length: length,
                originalText: orig,
                category: category,
                message: message,
                shortMessage: shortMessage,
                replacements: reps,
                ruleID: ruleID,
                source: .languageTool
            ))
        }
        return RevisionEngine.mergeIssues([results])
    }

    private static func mapCategory(issueType: String, categoryID: String) -> RevisionCategory {
        if issueType == "misspelling" || categoryID.contains("TYPO") || categoryID.contains("SPELL") {
            return .spelling
        }
        if issueType == "style" || issueType == "inconsistency" || categoryID.contains("STYLE") || categoryID.contains("REDUNDANCY") {
            return .style
        }
        if categoryID.contains("COLLOCATION") || categoryID.contains("CONFUSED") || categoryID.contains("SEMANTICS") {
            return .wordChoice
        }
        return .grammar
    }

    private static func formEncode(_ string: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }
}

/// 本地离线 Harper 英文语法/拼写检查器（Rust harper-core，Apache-2.0，<10ms 零网络）。
public enum HarperLocalClient {
    private struct RawIssue: Decodable {
        let offset: Int
        let length: Int
        let original: String
        let kind: String
        let message: String
        let replacements: [String]
    }

    /// 离线检查英文文本；dialect: "en-GB" 使用英式，其余默认美式。
    public static func check(text: String, language: String = "en-US") -> RevisionResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return RevisionResult(originalText: text, issues: [], activeSources: [.harperLocal])
        }
        let dialectCode: Int32 = (language == "en-GB") ? 1 : 0
        guard let rawPtr = text.withCString({ harper_lint_json($0, dialectCode) }) else {
            return RevisionResult(originalText: text, issues: [], activeSources: [.harperLocal])
        }
        defer { harper_free_string(rawPtr) }
        let jsonString = String(cString: rawPtr)
        guard let data = jsonString.data(using: .utf8),
              let rawItems = try? JSONDecoder().decode([RawIssue].self, from: data) else {
            return RevisionResult(originalText: text, issues: [], activeSources: [.harperLocal])
        }
        let issues: [RevisionIssue] = rawItems.enumerated().map { idx, item in
            RevisionIssue(
                id: "hp-\(item.offset)-\(item.length)-\(idx)",
                offset: item.offset,
                length: item.length,
                originalText: item.original,
                category: mapKind(item.kind),
                message: item.message,
                shortMessage: item.kind,
                replacements: item.replacements.filter { !$0.isEmpty },
                ruleID: "harper.\(item.kind.lowercased())",
                source: .harperLocal
            )
        }
        let supplement = RevisionEngine.localGrammarSupplement(text: text)
        return RevisionResult(
            originalText: text,
            issues: RevisionEngine.mergeIssues([issues, supplement]),
            activeSources: [.harperLocal]
        )
    }

    private static func mapKind(_ kind: String) -> RevisionCategory {
        let lower = kind.lowercased()
        if lower.contains("spell") || lower.contains("typo") { return .spelling }
        if lower.contains("word") || lower.contains("colloc") || lower.contains("egg") { return .wordChoice }
        if lower.contains("style") || lower.contains("readab") || lower.contains("enhanc") || lower.contains("redundan") { return .style }
        return .grammar
    }
}
