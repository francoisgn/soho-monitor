import SwiftUI

/// Chips that wrap onto as many lines as needed. Each chip is measured once per layout invalidation (the layout
/// cache), not once in `sizeThatFits` and again in `placeSubviews` (#107).
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    struct Cache {
        var sizes: [CGSize]
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        refresh(&cache, subviews: subviews)
        let rows = arrange(width: proposal.width ?? .infinity, sizes: cache.sizes)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        refresh(&cache, subviews: subviews)
        var y = bounds.minY
        for row in arrange(width: bounds.width, sizes: cache.sizes) {
            var x = bounds.minX
            // `index` counts from 0 in `cache.sizes`; the subviews collection may start elsewhere.
            for index in row.indices {
                let size = cache.sizes[index]
                let subview = subviews[subviews.index(subviews.startIndex, offsetBy: index)]
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    /// A cache that does not match the subviews (never seen, but indexing it would trap) is measured again.
    private func refresh(_ cache: inout Cache, subviews: Subviews) {
        if cache.sizes.count != subviews.count { cache = makeCache(subviews: subviews) }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, sizes: [CGSize]) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, size) in sizes.enumerated() {
            let last = rows[rows.count - 1]
            if !last.indices.isEmpty, last.width + spacing + size.width > width {
                rows.append(Row())
            }
            let current = rows[rows.count - 1]
            rows[rows.count - 1].width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            rows[rows.count - 1].height = max(current.height, size.height)
            rows[rows.count - 1].indices.append(index)
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
