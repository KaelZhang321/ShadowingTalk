import SwiftUI

enum FlowAlignment {
    case leading, center
}

/// 流式换行布局（macOS 13+ 原生 Layout 协议），用于可点击逐词字幕与音变标签流。
/// 支持逐行水平居中（舞台中央字幕居中排布时使用 .center）。
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8
    var alignment: FlowAlignment = .leading

    private func rows(for subviews: Subviews, maxWidth: CGFloat) -> [[Int]] {
        var result: [[Int]] = []
        var current: [Int] = []
        var x: CGFloat = 0
        for (idx, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if !current.isEmpty && x + size.width > maxWidth {
                result.append(current)
                current = []
                x = 0
            }
            current.append(idx)
            x += size.width + spacing
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rowIndices = rows(for: subviews, maxWidth: maxWidth)
        var totalH: CGFloat = 0
        var maxRowW: CGFloat = 0
        for (ri, row) in rowIndices.enumerated() {
            var w: CGFloat = 0
            var h: CGFloat = 0
            for idx in row {
                let s = subviews[idx].sizeThatFits(.unspecified)
                w += s.width + (idx == row.last! ? 0 : spacing)
                h = max(h, s.height)
            }
            maxRowW = max(maxRowW, w)
            totalH += h + (ri == rowIndices.count - 1 ? 0 : rowSpacing)
        }
        let width = proposal.width ?? min(maxWidth, maxRowW)
        return CGSize(width: width, height: totalH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rowIndices = rows(for: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rowIndices {
            var rowW: CGFloat = 0
            var h: CGFloat = 0
            for idx in row {
                let s = subviews[idx].sizeThatFits(.unspecified)
                rowW += s.width + (idx == row.last! ? 0 : spacing)
                h = max(h, s.height)
            }
            var x: CGFloat = bounds.minX
            if alignment == .center {
                x = bounds.minX + max(0, (bounds.width - rowW) / 2)
            }
            for idx in row {
                let s = subviews[idx].sizeThatFits(.unspecified)
                subviews[idx].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: s.width, height: s.height))
                x += s.width + spacing
            }
            y += h + rowSpacing
        }
    }
}
