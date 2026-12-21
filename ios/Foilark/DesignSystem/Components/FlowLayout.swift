// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Wraps its children onto new lines when a line is full, like Compose's `FlowRow`. Children on a line are centred
/// vertically.
struct FlowLayout: Layout {
    var spacing: CGFloat = Spacing.sm
    var lineSpacing: CGFloat = Spacing.sm

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(maxWidth: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(maxWidth: bounds.width, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var lineWidth: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > maxWidth {
                size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            }
            let needed = lines[lines.count - 1].isEmpty ? size.width : lineWidth + spacing + size.width
            if needed > maxWidth, !lines[lines.count - 1].isEmpty {
                lines.append([(index, size)])
                lineWidth = size.width
            } else {
                lines[lines.count - 1].append((index, size))
                lineWidth = needed
            }
        }

        var frames = [CGRect](repeating: .zero, count: subviews.count)
        var y: CGFloat = 0
        var widest: CGFloat = 0
        for line in lines where !line.isEmpty {
            let height = line.map { $0.size.height }.max() ?? 0
            var x: CGFloat = 0
            for item in line {
                frames[item.index] = CGRect(
                    x: x, y: y + (height - item.size.height) / 2, width: item.size.width, height: item.size.height
                )
                x += item.size.width + spacing
            }
            widest = max(widest, x - spacing)
            y += height + lineSpacing
        }
        let totalHeight = max(0, y - lineSpacing)
        return (frames, CGSize(width: widest, height: totalHeight))
    }
}
