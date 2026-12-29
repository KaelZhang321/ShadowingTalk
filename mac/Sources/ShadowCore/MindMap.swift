import Foundation

// MARK: - 课程思维导图（节点绑定真实句下标与时间码；支持 LLM JSON 生成 + 本地结构兜底，纯自研树布局）

public struct CourseChapter: Codable, Equatable {
    public var title: String
    public var startSec: Int
    public var endSec: Int
    public init(title: String, startSec: Int, endSec: Int) { self.title = title; self.startSec = startSec; self.endSec = endSec }

    enum CodingKeys: String, CodingKey { case title, startSec, endSec }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? "章节"
        startSec = (try? c.decode(Int.self, forKey: .startSec)) ?? 0
        endSec = (try? c.decode(Int.self, forKey: .endSec)) ?? 0
    }
}

public struct MindMapNode: Codable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var summary: String
    public var startMs: Int
    public var endMs: Int
    public var sentenceIndex: Int // 在传入的整课句子列表中的下标，-1 表示根节点未绑定
    public var children: [MindMapNode]

    public init(id: String = UUID().uuidString, title: String, summary: String = "",
                startMs: Int = 0, endMs: Int = 0, sentenceIndex: Int = -1, children: [MindMapNode] = []) {
        self.id = id; self.title = title; self.summary = summary
        self.startMs = startMs; self.endMs = endMs; self.sentenceIndex = sentenceIndex; self.children = children
    }

    enum CodingKeys: String, CodingKey { case id, title, summary, startMs, endMs, sentenceIndex, children }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? c.decode(String.self, forKey: .title)) ?? "未命名分支"
        id = (try? c.decode(String.self, forKey: .id)) ?? LessonBuilder.shortHash(title + String(describing: try? c.decode(Double.self, forKey: .startMs)))
        summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        startMs = (try? c.decode(Int.self, forKey: .startMs)) ?? 0
        endMs = (try? c.decode(Int.self, forKey: .endMs)) ?? startMs
        sentenceIndex = (try? c.decode(Int.self, forKey: .sentenceIndex)) ?? -1
        children = (try? c.decode([MindMapNode].self, forKey: .children)) ?? []
    }

    public var timeRangeLabel: String {
        sentenceIndex < 0 ? "" : "\(Fmt.fmtMs(startMs))–\(Fmt.fmtMs(max(startMs, endMs)))"
    }
}

public struct MindMapDocument: Codable, Equatable {
    public var videoId: String
    public var title: String
    public var source: String // ai / local
    public var promptVersion: String
    public var createdAt: Double
    public var root: MindMapNode

    public init(videoId: String, title: String, source: String, promptVersion: String = "mindmap-v1", createdAt: Double = Date().timeIntervalSince1970, root: MindMapNode) {
        self.videoId = videoId; self.title = title; self.source = source
        self.promptVersion = promptVersion; self.createdAt = createdAt; self.root = root
    }
}

public struct MindMapPlacedNode: Equatable, Identifiable {
    public var id: String
    public var node: MindMapNode
    public var depth: Int
    public var x: Double, y: Double, w: Double, h: Double
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
}

public enum MindMapBuilder {
    public static let promptVersion = "mindmap-v1"

    static let stopwords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "to", "of", "in", "on", "at", "for", "with", "is", "are", "was", "were",
        "be", "been", "i", "you", "we", "they", "he", "she", "it", "this", "that", "these", "those", "my", "your", "our",
        "their", "do", "does", "did", "have", "has", "had", "will", "would", "can", "could", "should", "so", "just", "about",
        "what", "how", "why", "when", "where", "who", "there", "here", "from", "by", "as", "if", "then", "than", "not", "up", "out"
    ]

    static func topKeywords(_ texts: [String], limit: Int = 3) -> [String] {
        var counts: [String: Int] = [:]
        var display: [String: String] = [:]
        for t in texts {
            for raw in t.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted) {
                guard raw.count >= 4, !stopwords.contains(raw) else { continue }
                counts[raw, default: 0] += 1
                if display[raw] == nil { display[raw] = raw.capitalized }
            }
        }
        return counts.sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }
            .prefix(limit).compactMap { display[$0.key] }
    }

    /// 本地结构导图：无 LLM 也能秒出可点击导图（章节/小节分组 → 高频主题 → 代表原句节点）。
    public static func localDocument(videoId: String, title: String, chapters: [CourseChapter] = [], sentences: [Sentence]) -> MindMapDocument {
        guard !sentences.isEmpty else {
            return MindMapDocument(videoId: videoId, title: title, source: "local",
                                   root: MindMapNode(id: "root", title: title))
        }
        var branches: [MindMapNode] = []
        if chapters.count >= 2 {
            for (ci, ch) in chapters.prefix(12).enumerated() {
                let cs = ch.startSec * 1000, ce = ch.endSec > ch.startSec ? ch.endSec * 1000 : Int.max
                let inside = sentences.enumerated().filter { $0.element.startMs >= cs && $0.element.startMs < ce }
                guard !inside.isEmpty else { continue }
                branches.append(makeBranch(id: "br_\(ci)", title: ch.title.isEmpty ? "第 \(ci + 1) 部分" : ch.title,
                                           items: inside.map { ($0.offset, $0.element) }, sentences: sentences))
            }
        }
        if branches.isEmpty {
            // 按时间跨度或 6 个小节一组聚合为 5~10 个分支
            let chunkCount = max(1, min(10, Int(ceil(Double(sentences.count) / 18.0))))
            let per = Int(ceil(Double(sentences.count) / Double(chunkCount)))
            for start in stride(from: 0, to: sentences.count, by: max(1, per)) {
                let end = min(sentences.count, start + per)
                let slice = Array(sentences[start..<end])
                let kw = topKeywords(slice.map(\.text), limit: 2)
                let label = kw.isEmpty ? "段落 \(start / max(1, per) + 1)" : kw.joined(separator: " · ")
                let items = Array(zip(start..<end, slice))
                branches.append(makeBranch(id: "br_\(start)", title: "\(label)", items: items, sentences: sentences))
            }
        }
        let root = MindMapNode(id: "root", title: title, summary: "共 \(sentences.count) 句 · 点击任意分支跳原句播放",
                               startMs: sentences[0].startMs, endMs: sentences.last!.endMs, sentenceIndex: 0, children: branches)
        return MindMapDocument(videoId: videoId, title: title, source: "local", root: root)
    }

    private static func makeBranch(id: String, title: String, items: [(Int, Sentence)], sentences: [Sentence]) -> MindMapNode {
        let st = items.first!.1.startMs, en = items.last!.1.endMs
        // 均匀取最多 4 个代表句作为叶节点
        let sampleCount = min(4, max(1, min(4, items.count)))
        var leaves: [MindMapNode] = []
        var used = Set<Int>()
        for k in 0..<sampleCount {
            let pick = sampleCount == 1 ? 0 : min(items.count - 1, k * (items.count - 1) / (sampleCount - 1))
            guard !used.contains(pick) else { continue }
            used.insert(pick)
            let (idx, s) = items[pick]
            let words = s.text.components(separatedBy: .whitespaces).prefix(9).joined(separator: " ")
            leaves.append(MindMapNode(id: "\(id)_n\(idx)", title: words + (s.text.components(separatedBy: .whitespaces).count > 9 ? "…" : ""),
                                      summary: s.zh, startMs: s.startMs, endMs: s.endMs, sentenceIndex: idx))
        }
        return MindMapNode(id: id, title: title, summary: "\(Fmt.fmtMs(st)) · \(items.count) 句",
                           startMs: st, endMs: en, sentenceIndex: items.first!.0, children: leaves)
    }

    public static func llmPrompt(title: String, sentences: [Sentence]) -> String {
        // 取样上限 120 句，每句带下标与秒数，让模型只引用真实存在的句下标
        let stepSize = max(1, Int(ceil(Double(sentences.count) / 120.0)))
        var lines: [String] = []
        for i in Swift.stride(from: 0, to: sentences.count, by: stepSize) {
            let s = sentences[i]
            lines.append("[\(i)] (\(s.startMs / 1000)s) \(s.text.prefix(140))")
        }
        return """
        请为下面这门英语课程/演讲生成结构思维导图，严格输出 JSON 对象（不要 Markdown 代码围栏，不要输出额外解释）：
        {"title":"课程中文或英文短标题","branches":[{"title":"一级主题（8-20字）","summary":"本部分讲了什么（30字内）","sentenceIndex":对应代表原句的下标整数,"children":[{"title":"二级要点（8-24字）","summary":"一句话补充（25字内）","sentenceIndex":对应原句下标整数}]}]}
        要求：3 到 7 个一级主题；每个一级主题 2 到 4 个二级要点；所有 sentenceIndex 必须严格使用输入方括号 [n] 里的真实整数下标，禁止编造；只引用原句内容，不编造剧情。
        课程标题：\(title)
        字幕句子：
        \(lines.joined(separator: "\n"))
        """
    }

    private struct RawNode: Decodable {
        var title: String?
        var summary: String?
        var sentenceIndex: Int?
        var startMs: Int?
        var children: [RawNode]?
    }

    public static func parseLLM(text: String, videoId: String, title: String, sentences: [Sentence]) -> MindMapDocument? {
        guard !sentences.isEmpty, let objData = JSONRepair.extractData(from: text),
              let obj = try? JSONSerialization.jsonObject(with: objData) as? [String: Any],
              let rawBranches = obj["branches"] as? [[String: Any]], !rawBranches.isEmpty else { return nil }

        func mapNode(_ dict: [String: Any], depth: Int, ordinal: Int) -> MindMapNode {
            let t = (dict["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "分支"
            let sum = (dict["summary"] as? String) ?? ""
            var idx = (dict["sentenceIndex"] as? NSNumber)?.intValue ?? (dict["sentenceIndex"] as? Int) ?? -1
            if idx < 0 || idx >= sentences.count {
                if let ms = (dict["startMs"] as? NSNumber)?.intValue ?? (dict["startMs"] as? Int) {
                    idx = nearestSentenceIndex(sentences, toMs: ms)
                } else {
                    idx = nearestSentenceIndexByText(sentences, title: t + " " + sum, fallback: min(sentences.count - 1, max(0, ordinal)))
                }
            }
            idx = max(0, min(sentences.count - 1, idx))
            let kidsRaw = dict["children"] as? [[String: Any]] ?? []
            let kids = kidsRaw.prefix(8).enumerated().map { mapNode($0.element, depth: depth + 1, ordinal: $0.offset) }
            let s = sentences[idx]
            return MindMapNode(id: "ai_d\(depth)_\(ordinal)_\(idx)_\(shortHash(t))", title: t.isEmpty ? s.text.prefix(18).description : t,
                               summary: sum, startMs: s.startMs, endMs: s.endMs,
                               sentenceIndex: depth == 0 ? -1 : idx, children: kids)
        }

        var branches = rawBranches.prefix(8).enumerated().map { mapNode($0.element, depth: 1, ordinal: $0.offset) }
        if branches.isEmpty { return nil }
        // 根节点 sentenceIndex = 0 便于点击根回到开头
        branches = branches.map { b in var c = b; if c.sentenceIndex < 0 { c.sentenceIndex = 0 }; return c }
        let rootTitle = (obj["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? title
        let root = MindMapNode(id: "root", title: rootTitle, summary: "AI 结构导图 · \(branches.count) 个主分支 · 点击跳原句",
                               startMs: sentences[0].startMs, endMs: sentences.last!.endMs, sentenceIndex: 0, children: branches)
        return MindMapDocument(videoId: videoId, title: title, source: "ai", root: root)
    }

    static func nearestSentenceIndex(_ s: [Sentence], toMs ms: Int) -> Int {
        s.indices.min(by: { abs(s[$0].startMs - ms) < abs(s[$1].startMs - ms) }) ?? 0
    }

    static func nearestSentenceIndexByText(_ s: [Sentence], title: String, fallback: Int) -> Int {
        let toks = Set(title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 4 && !stopwords.contains($0) })
        guard !toks.isEmpty else { return min(s.count - 1, max(0, fallback)) }
        var best = min(s.count - 1, max(0, fallback)), bestScore = 0
        for (i, sen) in s.enumerated() {
            let low = sen.text.lowercased()
            let score = toks.filter { low.contains($0) }.count
            if score > bestScore { bestScore = score; best = i }
        }
        return best
    }

    /// 横向树布局：叶子均分行高，父节点垂直居中于子树；返回节点矩形与画布尺寸（供原生贝塞尔连线绘制）。
    public static func layout(root: MindMapNode, nodeW: Double = 236, nodeH: Double = 76,
                              colGap: Double = 84, rowGap: Double = 20) -> (nodes: [MindMapPlacedNode], width: Double, height: Double) {
        var placed: [MindMapPlacedNode] = []
        var cursorY = rowGap
        let pitch = nodeH + rowGap

        @discardableResult
        func visit(_ n: MindMapNode, _ depth: Int) -> Double {
            let x = rowGap + Double(depth) * (nodeW + colGap)
            if n.children.isEmpty {
                let y = cursorY
                cursorY += pitch
                placed.append(MindMapPlacedNode(id: n.id, node: n, depth: depth, x: x, y: y, w: nodeW, h: nodeH))
                return y + nodeH / 2
            }
            var childMids: [Double] = []
            for c in n.children { childMids.append(visit(c, depth + 1)) }
            let midY = (childMids.first! + childMids.last!) / 2
            placed.append(MindMapPlacedNode(id: n.id, node: n, depth: depth, x: x, y: midY - nodeH / 2, w: nodeW, h: nodeH))
            return midY
        }

        _ = visit(root, 0)
        let maxX = placed.map { $0.x + $0.w }.max() ?? nodeW
        let maxY = placed.map { $0.y + $0.h }.max() ?? nodeH
        return (placed, maxX + rowGap * 2, max(360, maxY + rowGap * 2))
    }
}

