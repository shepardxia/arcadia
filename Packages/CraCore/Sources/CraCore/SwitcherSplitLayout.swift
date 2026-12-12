import CoreGraphics
import Foundation

/// A split's card in the tab switcher (#554), measured on Arc 1.172 (18 Nov 2026, 2× capture):
/// the thumbnail's rectangle becomes a dark frame and each pane's own thumbnail sits in it, 4 pt
/// in from its edges and 4 pt apart. The fractions apply along the split's axis.
public enum SwitcherSplitLayout {
    public static let inset: CGFloat = 4
    public static let gap: CGFloat = 4

    /// The panes' rectangles inside a frame of `size` (origin top left), on half points so
    /// they land on device pixels at 2×. Arc stores the shares for either orientation as width factors.
    public static func paneFrames(in size: CGSize, widths: [CGFloat], orientation: SplitOrientation = .horizontal,
                                  arrangement: SplitArrangement? = nil, ids: [UUID] = []) -> [CGRect] {
        if let arrangement, !ids.isEmpty, arrangement.paneCount == ids.count {
            return arrangement.previewFrames(ids: ids, in: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset), gap: gap)
        }
        guard !widths.isEmpty else { return [] }
        let total = widths.reduce(0) { $0 + max($1, 0) }
        let shares = total > 0 ? widths.map { max($0, 0) / total } : widths.map { _ in 1 / CGFloat(widths.count) }
        let horizontal = orientation == .horizontal
        let length = horizontal ? size.width : size.height
        let cross = horizontal ? size.height : size.width
        let usable = max(0, length - 2 * inset)
        let gap = SplitPaneLayout.fittedGap(Self.gap, in: usable, paneCount: shares.count)
        let inner = usable - gap * CGFloat(shares.count - 1)
        let breadth = max(0, cross - 2 * inset)
        func half(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }
        var frames: [CGRect] = []
        var start: CGFloat = 0
        for (i, share) in shares.enumerated() {
            let end = i == shares.count - 1 ? inner : start + inner * share
            let low = half(inset + start + gap * CGFloat(i)), high = half(inset + end + gap * CGFloat(i))
            let span = max(0, high - low)
            frames.append(horizontal ? CGRect(x: low, y: inset, width: span, height: breadth)
                                     : CGRect(x: inset, y: low, width: breadth, height: span))
            start = end
        }
        return frames
    }

    /// The width-to-height ratio a pane's thumbnail is taken at, so it fills its place on the card.
    public static func paneAspect(in size: CGSize, widths: [CGFloat], pane: Int, orientation: SplitOrientation = .horizontal,
                                  arrangement: SplitArrangement? = nil, ids: [UUID] = []) -> CGFloat? {
        let frames = paneFrames(in: size, widths: widths, orientation: orientation, arrangement: arrangement, ids: ids)
        guard frames.indices.contains(pane), frames[pane].height > 0, frames[pane].width > 0 else { return nil }
        return frames[pane].width / frames[pane].height
    }
}
