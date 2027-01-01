import SwiftUI
import ShadowCore

// MARK: - 波浪线 / 下划线绘制（参考连读教学配图：绿浪线=辅音+元音连读，紫线=变音同化，浅直线=意群）

struct WavyLineShape: Shape {
    var amplitude: CGFloat = 1.8
    var wavelength: CGFloat = 7.0

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let midY = rect.midY
        let width = rect.width
        guard width > 2 else { return p }
        p.move(to: CGPoint(x: rect.minX, y: midY))
        let steps = max(8, Int(width * 2))
        for i in 1...steps {
            let x = rect.minX + width * CGFloat(i) / CGFloat(steps)
            let y = midY + sin(CGFloat(i) / CGFloat(steps) * (width / wavelength) * 2 * .pi) * amplitude
            p.addLine(to: CGPoint(x: x, y: y))
        }
        return p
    }
}

private struct LiaisonWordFramesKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

// MARK: - 逐词上下对照字幕（英文单词在上，中文短释义直接在正下方 + 连读颜色标注）

struct LiaisonSubtitleView: View {
    let sentence: Sentence
    let deck: Deck
    var showGloss: Bool = true
    var showLiaison: Bool = true
    var fontSize: CGFloat = 16
    var activeWord: Int = -1
    var maxWidth: CGFloat? = nil
    var collectedForms: Set<String> = []
    var selectedIndices: Set<Int> = []
    var onTapWord: ((String, Int) -> Void)? = nil
    var onTapPhrase: ((String) -> Void)? = nil

    @State private var dragRange: ClosedRange<Int>? = nil
    @State private var dragAnchor: Int? = nil
    @State private var wordFrames: [Int: CGRect] = [:]

    private var tokens: [String] {
        sentence.words.isEmpty
            ? sentence.text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            : sentence.words.map { $0.w }
    }

    private var analysis: LiaisonAnalysis {
        SubtitleCoach.analyze(s: sentence, deck: deck)
    }

    var body: some View {
        let toks = tokens
        let styles = analysis.words
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: showGloss ? 4.5 : 4, rowSpacing: showGloss ? 5 : 4, alignment: .leading) {
                ForEach(Array(toks.enumerated()), id: \.offset) { idx, raw in
                    let st = idx < styles.count ? styles[idx] : nil
                    wordCell(raw: raw, idx: idx, st: st)
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: LiaisonWordFramesKey.self,
                                                   value: [idx: geo.frame(in: .named("liaisonText"))])
                        })
                }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .named("liaisonText"))
                    .onChanged { value in handleDragChanged(value.location, toks: toks) }
                    .onEnded { value in handleDragEnded(value.location, toks: toks) }
            )
            if showGloss {
                let pairs = correspondenceItems(tokens: toks)
                if !pairs.isEmpty {
                    FlowLayout(spacing: 6, rowSpacing: 3, alignment: .leading) {
                        ForEach(pairs, id: \.0) { pair in
                            Button {
                                onTapPhrase?(pair.0)
                            } label: {
                                HStack(spacing: 5) {
                                    Text(pair.0).font(.system(size: max(10, fontSize * 0.62), weight: .semibold)).foregroundStyle(Theme.textPrimary)
                                    Text(pair.1).font(.system(size: max(9.5, fontSize * 0.58), weight: .heavy)).foregroundStyle(Color(hex: 0x0E8C8C))
                                }
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color(hex: 0xECFDF5)))
                                .overlay(Capsule().strokeBorder(Color(hex: 0x99F6E4), lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                            .help("固定搭配 / 意群整体对应：点击「\(pair.0)」查看短语解析或收藏")
                        }
                    }
                }
            }
        }
        .coordinateSpace(name: "liaisonText")
        .onPreferenceChange(LiaisonWordFramesKey.self) { frames in
            if wordFrames != frames { wordFrames = frames }
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
    }

    private func wordIndex(at point: CGPoint, toks: [String]) -> Int? {
        guard !toks.isEmpty, !wordFrames.isEmpty else { return nil }
        if let hit = wordFrames.first(where: { $0.value.insetBy(dx: -3, dy: -3).contains(point) })?.key {
            return hit
        }
        return wordFrames.min(by: { lhs, rhs in
            let ldx = max(lhs.value.minX - point.x, 0, point.x - lhs.value.maxX)
            let ldy = max(lhs.value.minY - point.y, 0, point.y - lhs.value.maxY)
            let rdx = max(rhs.value.minX - point.x, 0, point.x - rhs.value.maxX)
            let rdy = max(rhs.value.minY - point.y, 0, point.y - rhs.value.maxY)
            return ldx * ldx + ldy * ldy < rdx * rdx + rdy * rdy
        })?.key
    }

    private func handleDragChanged(_ location: CGPoint, toks: [String]) {
        if dragAnchor == nil {
            guard let hit = wordFrames.first(where: { $0.value.insetBy(dx: -5, dy: -5).contains(location) })?.key else { return }
            dragAnchor = hit
        }
        guard let anchor = dragAnchor, let cur = wordIndex(at: location, toks: toks) else { return }
        dragRange = min(anchor, cur)...max(anchor, cur)
    }

    private func handleDragEnded(_ location: CGPoint, toks: [String]) {
        defer { dragAnchor = nil }
        guard let range = dragRange,
              range.lowerBound >= 0, range.upperBound < toks.count else { return }
        let selected = toks[range].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else { return }
        SelectionDragSuppression.suppress(1.0)
        SelectionPanelCoordinator.shared.showSelectedText(selected, sourceLabel: "划词")
    }

    private func wordCell(raw: String, idx: Int, st: WordLiaisonStyle?) -> some View {
        let isActive = idx == activeWord
        let greenWord = showLiaison && (st?.isKeyWord ?? false)
        let wordColor: Color = greenWord ? Color(hex: 0x1B8A3E) : Color(hex: 0x1E293B)
        let showLink = showLiaison && (st?.linkUnderline ?? false)
        let showPurple = showLiaison && (st?.purpleUnderline ?? false)
        let showWeak = showLiaison && (st?.weakUnderline ?? false) && !showLink && !showPurple
        let showChunk = showLiaison && (st?.chunkUnderline ?? false) && !showLink && !showPurple
        let cleanTok = SrsDeck.cleanSurfaceToken(raw)
        let isCollected = cleanTok.count >= 2 && collectedForms.contains(cleanTok)
        let isSelected = selectedIndices.contains(idx)
        let isDragSelected = dragRange?.contains(idx) ?? false

        return Button {
            dragRange = nil
            onTapWord?(raw, idx)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                englishText(raw: raw,
                            redTail: showLiaison ? (st?.unreleasedSuffixLen ?? 0) : 0,
                            redLetterIndices: showLiaison ? (st?.unreleasedLetterIndices ?? []) : [],
                            baseColor: wordColor)
                    .font(.system(size: fontSize, weight: isActive || greenWord ? .heavy : .bold))
                    .padding(.horizontal, isActive ? 3 : 1)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(
                        isDragSelected ? Color(hex: 0x3B82F6).opacity(0.32)
                            : (isSelected ? Color(hex: 0x99F6E4).opacity(0.85)
                                : (isActive ? Color(hex: 0xFEF08A).opacity(0.85)
                                    : (isCollected ? Color(hex: 0xFDE68A).opacity(0.62) : Color.clear)))))

                // 连线层（紧贴英文下方；绿浪线向两侧延伸衔接相邻词，形成连续浪线）
                ZStack(alignment: .leading) {
                    if showLink {
                        Color.clear.frame(height: 5)
                            .overlay(WavyLineShape(amplitude: 1.7, wavelength: 7.5)
                                .stroke(Color(hex: 0x1F9D55), lineWidth: 1.9)
                                .padding(.horizontal, -4.2))
                    } else if showPurple {
                        Capsule().fill(Color(hex: 0x7C5CBF)).frame(height: 2.4).padding(.horizontal, 1)
                    } else if showWeak {
                        Capsule().fill(Theme.amber).frame(height: 1.8).padding(.horizontal, 1)
                    } else if showChunk {
                        Rectangle().fill(Color(hex: 0xCBD5E1)).frame(height: 1.2)
                    }
                }
                .frame(height: showLiaison ? 5 : 0)

                if showGloss {
                    Text(st?.gloss.isEmpty == false ? st!.gloss : " ")
                        .font(.system(size: max(10, fontSize * 0.62), weight: .semibold))
                        .foregroundStyle(Color(hex: 0x0E8C8C))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(height: 13, alignment: .topLeading)
                }
            }
            .padding(.horizontal, 1.5)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 5).fill(isDragSelected ? Color(hex: 0x3B82F6).opacity(0.14) : (isSelected ? Color(hex: 0x2DD4BF).opacity(0.22) : (isActive ? Theme.greenTint.opacity(0.55) : Color.clear))))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isDragSelected ? Color(hex: 0x2563EB) : (isSelected ? Color(hex: 0x14B8A6) : Color.clear), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            // 语音停顿标记：音频里该词与后词之间有明显停顿，提示此处断开读
            if showLiaison && (st?.pauseAfter ?? false) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color(hex: 0x94A3B8))
                    .frame(width: 2.5, height: max(10, fontSize * 0.78))
                    .offset(x: 3.2)
                    .allowsHitTesting(false)
            }
        }
        .help(helpText(raw: raw, st: st, isCollected: isCollected))
    }

    private func helpText(raw: String, st: WordLiaisonStyle?, isCollected: Bool) -> String {
        var parts: [String] = []
        if isCollected {
            parts.append("「\(raw)」已在复习牌组中（奶油黄底标记）· 点击查看词卡")
        } else if let t = st?.tip, !t.isEmpty {
            parts.append(t)
        } else {
            parts.append("点击「\(raw)」查看词卡")
        }
        if let ev = st?.audioEvidence, !ev.isEmpty {
            parts.append("语音证据：" + ev)
        }
        if let d = st?.speechDurMs, d > 0 {
            parts.append("音频时长 \(d)ms")
        }
        return parts.joined(separator: "\n")
    }

    /// 短语整体对应条：优先固定搭配（如 Good morning ↔ 早上好），再补充不重叠的句内意群
    private func correspondenceItems(tokens: [String]) -> [(String, String)] {
        var out: [(String, String)] = []
        var covered = Set<Int>()
        for m in WordGlossEngine.matchedPhrases(in: tokens) {
            out.append((m.text, m.zh))
            for i in m.range { covered.insert(i) }
            if out.count >= 3 { return out }
        }
        for ch in sentence.chunks {
            let ws = ch.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard ws.count >= 2 else { continue }
            // 与已覆盖区间有重叠的意群跳过，避免重复显示
            _ = covered
            if out.contains(where: { $0.0.lowercased().contains(ch.lowercased()) || ch.lowercased().contains($0.0.lowercased()) }) { continue }
            let gloss = WordGlossEngine.phraseGloss(deck: deck, text: ch)
            if !gloss.isEmpty { out.append((ch, gloss)) }
            if out.count >= 3 { break }
        }
        return out
    }

    /// 词尾不完全爆破：把最后一个（或连续最后几个）字母标红，保留尾部标点原色
    private func englishText(raw: String, redTail: Int, redLetterIndices: [Int], baseColor: Color) -> Text {
        let chars = Array(raw)
        guard !chars.isEmpty else { return Text(raw).foregroundColor(baseColor) }
        let red = Color(hex: 0xE5484D)
        // 优先按音素判定出的字母序号标红（跳过哑音 e、只标真正不完全爆破的辅音字母）
        if !redLetterIndices.isEmpty {
            let redSet = Set(redLetterIndices)
            var letterOrdinal = -1
            var output = Text("")
            for ch in chars {
                if ch.isLetter { letterOrdinal += 1 }
                let piece = Text(String(ch))
                output = output + (redSet.contains(letterOrdinal) ? piece.foregroundColor(red) : piece.foregroundColor(baseColor))
            }
            return output
        }
        guard redTail > 0 else { return Text(raw).foregroundColor(baseColor) }
        var letterPositions: [Int] = []
        for (i, ch) in chars.enumerated() where ch.isLetter {
            letterPositions.append(i)
        }
        guard !letterPositions.isEmpty else { return Text(raw).foregroundColor(baseColor) }
        let take = min(redTail, max(1, letterPositions.count - 1))
        let startPos = letterPositions[letterPositions.count - take]
        return Text(String(chars[0..<startPos])).foregroundColor(baseColor)
            + Text(String(chars[startPos...])).foregroundColor(red)
    }
}

// MARK: - 连读标注图例（精简胶囊栏，可放进字幕卡底部）

struct LiaisonLegendBar: View {
    var compact: Bool = true
    var showGloss: Bool = true

    private let green = Color(hex: 0x1F9D55)
    private let purple = Color(hex: 0x7C5CBF)
    private let red = Color(hex: 0xE5484D)
    private let kwGreen = Color(hex: 0x1B8A3E)
    private let glossTeal = Color(hex: 0x0E8C8C)

    var body: some View {
        FlowLayout(spacing: compact ? 10 : 12, rowSpacing: 3, alignment: .leading) {
            legendItem(detail: SubtitleCoach.legend()[0].detail) {
                HStack(spacing: 4) {
                    WavyLineShape(amplitude: 1.5, wavelength: 6.5).stroke(green, lineWidth: 1.8).frame(width: 24, height: 5)
                    Text("连读").font(.system(size: compact ? 9.5 : 11, weight: .semibold)).foregroundStyle(Color(hex: 0x15803D))
                }
            }
            legendItem(detail: SubtitleCoach.legend()[1].detail) {
                HStack(spacing: 4) {
                    Capsule().fill(purple).frame(width: 16, height: 2.5)
                    Text("变音同化").font(.system(size: compact ? 9.5 : 11, weight: .semibold)).foregroundStyle(purple)
                }
            }
            legendItem(detail: SubtitleCoach.legend()[2].detail) {
                HStack(spacing: 3) {
                    (Text("an").foregroundColor(Color(hex: 0x475569)) + Text("d").foregroundColor(red))
                        .font(.system(size: compact ? 10.5 : 12, weight: .heavy))
                    Text("不完全爆破").font(.system(size: compact ? 9.5 : 11, weight: .semibold)).foregroundStyle(Color(hex: 0xB91C1C))
                }
            }
            legendItem(detail: SubtitleCoach.legend()[3].detail) {
                HStack(spacing: 3) {
                    Text("harmony").font(.system(size: compact ? 10 : 12, weight: .heavy)).foregroundStyle(kwGreen)
                    Text("重读词").font(.system(size: compact ? 9.5 : 11, weight: .semibold)).foregroundStyle(kwGreen.opacity(0.85))
                }
            }
            if showGloss {
                legendItem(detail: SubtitleCoach.legend()[4].detail) {
                    Text("词下中文释义").font(.system(size: compact ? 9.5 : 11, weight: .semibold)).foregroundStyle(glossTeal)
                }
            }
            legendItem(detail: SubtitleCoach.legend().last(where: { $0.lineStyle == "pause" })?.detail ?? "灰色竖线：音频中两词之间有明显停顿，跨停顿不连读。") {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1).fill(Color(hex: 0x94A3B8)).frame(width: 2.5, height: 11)
                    Text("语音停顿").font(.system(size: compact ? 9.5 : 11, weight: .semibold)).foregroundStyle(Color(hex: 0x64748B))
                }
            }
            legendItem(detail: "已加入生词 / 短语复习牌组的单词，以奶油黄底色高亮；点击可查看词卡或取消星标") {
                Text("已收生词")
                    .font(.system(size: compact ? 9.5 : 11, weight: .bold))
                    .foregroundStyle(Color(hex: 0x92400E))
                    .padding(.horizontal, 3)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0xFDE68A).opacity(0.75)))
            }
        }
    }

    private func legendItem<D: View>(detail: String, @ViewBuilder content: () -> D) -> some View {
        content()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color(hex: 0xF8FAFC)))
            .overlay(Capsule().strokeBorder(Color(hex: 0xE2E8F0), lineWidth: 0.8))
            .help(detail)
    }
}
