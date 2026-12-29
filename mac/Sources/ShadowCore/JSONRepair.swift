import Foundation

// MARK: - LLM JSON 容错流水线：代码围栏 → 平衡括号切片 → 常见格式修复 → JSON 解析

public enum JSONRepair {
    /// 从 LLM 输出中提取第一个完整 JSON 对象或数组，返回可解析的 Data。
    public static func extractData(from text: String) -> Data? {
        for candidate in candidates(from: text) {
            if let obj = try? JSONSerialization.jsonObject(with: Data(candidate.utf8), options: [.fragmentsAllowed]),
               obj is [Any] || obj is [String: Any] {
                return Data(candidate.utf8)
            }
        }
        return nil
    }

    public static func extractJSONObject(from text: String) -> [String: Any]? {
        guard let d = extractData(from: text) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    public static func extractJSONArray(from text: String) -> [[String: Any]]? {
        guard let d = extractData(from: text) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [[String: Any]]
    }

    private static func candidates(from text: String) -> [String] {
        var sources: [String] = []
        // 1) 优先 ```json 围栏，其次普通 ```
        let fencePattern = #"```(?:json|JSON)?\s*([\s\S]*?)```"#
        if let re = try? NSRegularExpression(pattern: fencePattern) {
            let full = NSRange(text.startIndex..., in: text)
            for m in re.matches(in: text, range: full) {
                if let r = Range(m.range(at: 1), in: text) { sources.append(String(text[r])) }
            }
        }
        sources.append(text)

        var out: [String] = []
        var seen = Set<String>()
        for src in sources {
            guard let s = balancedSlice(in: src) else { continue }
            if seen.insert(s).inserted { out.append(s) }
            if let rep = repairedCandidate(s), seen.insert(rep).inserted { out.append(rep) }
        }
        return out
    }

    /// 从第一个 { 或 [ 起扫描配对括号（忽略字符串与转义内部括号），返回闭合切片。
    public static func balancedSlice(in text: String) -> String? {
        guard let startIdx = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        var stack: [Character] = []
        var inString = false
        var escaped = false
        var i = startIdx
        while i < text.endIndex {
            let ch = text[i]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else {
                if ch == "\"" { inString = true }
                else if ch == "{" || ch == "[" { stack.append(ch) }
                else if ch == "}" || ch == "]" {
                    if let top = stack.last {
                        if (top == "{" && ch == "}") || (top == "[" && ch == "]") { stack.removeLast() }
                        else { return nil }
                    } else { return nil }
                    if stack.isEmpty { return String(text[startIdx...i]) }
                }
            }
            i = text.index(after: i)
        }
        return nil
    }

    /// 修复 LLM 常见 JSON 毛病：弯引号、字符串内裸换行、未转义内部双引号、尾逗号。
    public static func repairJSON(_ raw: String) -> String {
        let src = raw.replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
        var out = ""
        out.reserveCapacity(src.count)
        var inString = false
        var escaped = false
        let chars = Array(src)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inString {
                if escaped {
                    out.append(ch); escaped = false
                } else if ch == "\\" {
                    out.append(ch); escaped = true
                } else if ch == "\"" {
                    // 启发式：引号后跳过空白，若下一个字符不是 , : } ] 或 EOF，则视为字符串内部未转义引号
                    var j = i + 1
                    while j < chars.count, chars[j].isWhitespace { j += 1 }
                    if j >= chars.count || chars[j] == "," || chars[j] == ":" || chars[j] == "}" || chars[j] == "]" {
                        inString = false
                        out.append(ch)
                    } else {
                        out.append("\\\"")
                    }
                } else if ch == "\n" || ch == "\r" {
                    if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                    out.append("\\n")
                } else if ch == "\t" {
                    out.append("\\t")
                } else {
                    out.append(ch)
                }
            } else {
                if ch == "\"" { inString = true; out.append(ch) }
                else { out.append(ch) }
            }
            i += 1
        }
        // 清理尾逗号（不在字符串内）
        var cleaned = ""
        cleaned.reserveCapacity(out.count)
        inString = false; escaped = false
        let rc = Array(out)
        i = 0
        while i < rc.count {
            let ch = rc[i]
            if inString {
                cleaned.append(ch)
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
            } else if ch == "\"" {
                inString = true; cleaned.append(ch)
            } else if ch == "," {
                var j = i + 1
                while j < rc.count, rc[j].isWhitespace { j += 1 }
                if j < rc.count, rc[j] != "}" && rc[j] != "]" { cleaned.append(ch) }
            } else {
                cleaned.append(ch)
            }
            i += 1
        }
        return cleaned
    }

    private static func repairedCandidate(_ raw: String) -> String? {
        let r = repairJSON(raw)
        return r == raw ? nil : r
    }
}
