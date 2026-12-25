import CoreGraphics
import Foundation

/// Pure layout for Arc-style split panes, after ARCUI.SplitViewControllerLayout:
/// each pane gets `widthFactor × (container − gaps)` along the main axis,
/// clamped to a minimum, with the dragger handles living in the gaps.
public struct SplitPaneLayout {
    public struct Pane: Equatable {
        public let id: UUID
        public var factor: CGFloat
        public init(id: UUID, factor: CGFloat) { self.id = id; self.factor = factor }
    }

    public struct Result: Equatable {
        /// Card frame per pane, in the container's coordinates.
        public var frames: [UUID: CGRect] = [:]
        /// Gap rects between consecutive panes (the dragger handle lives here), in pane order.
        public var gaps: [CGRect] = []
        public var gapAxes: [SplitOrientation] = []
        /// Factors after clamping to the minimum size; sum to 1.
        public var factors: [UUID: CGFloat] = [:]
        /// Panes kept out of sight while another is in full screen (`fullscreenPane`); their frames stay the split's.
        public var hidden: Set<UUID> = []
        /// What each gap divides, in `gaps` order: in one row or column every divider has the split's
        /// orientation and its index; a grid (`SplitGridLayout`) has both kinds.
        public var dividers: [Divider] = []
    }

    /// A divider between two panes: `axis` is the way the panes it divides sit (`.horizontal`, side by
    /// side, is dragged left and right), `index` the divider's place among that axis's dividers. In a
    /// stacked split (`SplitStackLayout`) `line` names the line whose panes it divides; nil between lines.
    public struct Divider: Equatable, Sendable {
        public var axis: SplitOrientation
        public var index: Int
        public var line: Int?
        public init(axis: SplitOrientation, index: Int, line: Int? = nil) { self.axis = axis; self.index = index; self.line = line }
    }

    public enum Constants {
        /// Gap between two pane cards; measured on Arc 1.170 at 2x: 20 px.
        public static let gap: CGFloat = 10
        /// Smallest pane along the main axis: Arc's minimumPaneWidth, 220 pt (1.172.2, the panes an
        /// Expand Current Split leaves at factor 0, in windows 1200 and 1728 pt wide). Stacked, a pane
        /// above a divider counts the divider in it.
        public static let minimumPaneLength: CGFloat = 220
        /// The handle reacts a little outside the visible gap (Arc: draggerHandleHitTargetOutset).
        public static let handleHitOutset: CGFloat = 4
        /// A divider let go this close to where its two panes are equal snaps them equal. It was 6 pt, too narrow to
        /// notice with nothing to feel (Discord, nvestor 8 Dec 2026); 12 pt with a haptic tick (`SplitSnapTick`).
        public static let snapDistance: CGFloat = 12
        /// The room a tab dragged over the page opens for itself (and gives back when the drag moves away or
        /// leaves) slides the panes on screen aside over 0.2 s, easing out (#1828: giladgd's Arc 1.177 recording
        /// at 44 fps, 16 Dec 2026, nine frames for each of five openings and closings). The pane a drop then
        /// adds lands in that room at once.
        public static let dropSlotDuration: Double = 0.2
        /// The slide's curve, as cubic Bézier control points: CAMediaTimingFunction's ease-out, the closest
        /// fit to the measured frames.
        public static let dropSlotCurve: [Double] = [0, 0, 0.58, 1]
        /// The card of a pane picked up by its bar grows in under the pointer, and shrinks away when it's let go (#2403).
        public static let paneCardDuration: Double = 0.14
    }

    public var panes: [Pane]
    public var orientation: SplitOrientation
    public var containerSize: CGSize
    public var backingScaleFactor: CGFloat = 2
    public var gap: CGFloat = Constants.gap
    /// A column counts its dividers toward minimums. Legacy nested layouts also stored them
    /// in their weights. Grids and stacks provide their own minimums.
    enum VerticalDividers { case minimum, storedWeight, separate }
    var verticalDividers: VerticalDividers = .minimum
    private var weightedDividers: Bool { orientation == .vertical && verticalDividers == .storedWeight }
    public var minimumPaneLength: CGFloat = Constants.minimumPaneLength
    /// The pane whose page is in full screen (a video's full-screen button), or nil (#1111).
    public var fullscreenPane: UUID?

    public init(panes: [Pane], orientation: SplitOrientation, containerSize: CGSize) {
        self.panes = panes
        self.orientation = orientation
        self.containerSize = containerSize
    }

    /// Arc's View ▸ Expand Current Split (1.172.2, measured 11 Nov 2026): the focused pane takes
    /// everything the others leave, and every other pane drops to the minimum. Arc stores it as the
    /// split's width factors (`itemWidthFactors` 1 and 0) and the layout's minimum does the rest, so
    /// it is not a mode: it shows in one frame, a second Expand changes nothing, expanding another
    /// pane swaps them, and a divider drag or a double-click on it takes the split out of it.
    public static func expanding(_ id: UUID, in ids: [UUID]) -> [UUID: CGFloat] {
        guard ids.contains(id) else { return [:] }
        return Dictionary(uniqueKeysWithValues: ids.map { ($0, $0 == id ? 1 : 0) })
    }

    /// Equal shares for panes without a stored factor; the stored ones keep
    /// their share of what is left (Arc stores only the dragged factors).
    public static func normalizedFactors(ids: [UUID], stored: [UUID: Double]) -> [UUID: CGFloat] {
        guard !ids.isEmpty else { return [:] }
        let known = ids.filter { stored[$0] != nil }
        let knownSum = known.reduce(0.0) { $0 + (stored[$1] ?? 0) }
        var out: [UUID: CGFloat] = [:]
        let unknown = ids.count - known.count
        // After a resize the saved panes already own the entire width. Each new
        // pane gets one equal share and the saved panes share the rest in proportion.
        if knownSum > 0, unknown == 0 || knownSum >= 1 - 1e-12 {
            let equalShare = 1 / CGFloat(ids.count)
            for id in ids {
                out[id] = stored[id].map { CGFloat($0 / knownSum) * CGFloat(known.count) * equalShare } ?? equalShare
            }
            return out
        }
        let remainder = unknown > 0 ? (1 - knownSum) / Double(unknown) : 0
        for id in ids { out[id] = CGFloat(stored[id] ?? remainder) }
        return out
    }

    /// Keep at least half of each equal slot for its pane when dividers would crowd the content.
    public static func fittedGap(_ preferred: CGFloat, in length: CGFloat, paneCount: Int) -> CGFloat {
        min(preferred, max(0, length) / (2 * CGFloat(max(1, paneCount))))
    }

    private var axisLength: CGFloat { orientation == .horizontal ? containerSize.width : containerSize.height }

    private var dividerLength: CGFloat { Self.fittedGap(gap, in: axisLength, paneCount: panes.count) }

    private var availableLength: CGFloat {
        weightedDividers ? max(0, axisLength) : max(0, axisLength - dividerLength * CGFloat(max(0, panes.count - 1)))
    }

    public func compute() -> Result {
        var result = Result()
        let n = panes.count
        guard n > 0 else { return result }
        let horizontal = orientation == .horizontal
        let total = availableLength
        let cross = horizontal ? containerSize.height : containerSize.width
        // Rows end on whole points. A page given half a point of height at 2x drew a point higher after each
        // window resize while its clicks stayed put, until a blank strip filled the pane's bottom (#1668).
        // Columns keep pixel alignment: a page's width doesn't drift.
        let scale = horizontal ? max(1, backingScaleFactor) : 1
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }

        // Clamp to the minimum, redistributing from the larger panes.
        var factors = panes.map { max(0, $0.factor) }
        let fsum = factors.reduce(0, +)
        if fsum <= 0 { factors = Array(repeating: 1 / CGFloat(n), count: n) } else { factors = factors.map { $0 / fsum } }
        var lengths = factors.map { $0 * total }
        let mins = minimumLengths(total: total)
        // Reserve panes that hit the minimum, then divide the remaining space
        // in the original ratio. A second pane can hit its minimum on that pass.
        var flexible = Array(panes.indices)
        var available = total
        while !flexible.isEmpty {
            let constrained = Set(flexible.filter { lengths[$0] < mins[$0] })
            guard !constrained.isEmpty else { break }
            for i in constrained { lengths[i] = mins[i]; available -= mins[i] }
            flexible.removeAll { constrained.contains($0) }
            let weight = flexible.reduce(CGFloat.zero) { $0 + factors[$1] }
            guard weight > 0 else { break }
            for i in flexible { lengths[i] = available * factors[i] / weight }
        }

        let gap = dividerLength
        var cursor: CGFloat = 0
        for (i, pane) in panes.enumerated() {
            let divider = i + 1 < n ? (weightedDividers ? min(gap, lengths[i]) : gap) : 0
            let cardLength = weightedDividers ? lengths[i] - divider : lengths[i]
            let start = snap(cursor)
            let end = i == n - 1 ? (horizontal ? containerSize.width : containerSize.height) : snap(cursor + cardLength)
            let frame: CGRect
            if horizontal {
                frame = CGRect(x: start, y: 0, width: max(0, end - start), height: cross)
            } else {
                // AppKit's y grows upward: the first pane sits at the top.
                frame = CGRect(x: 0, y: containerSize.height - end, width: cross, height: max(0, end - start))
            }
            result.frames[pane.id] = frame
            result.factors[pane.id] = total > 0 ? lengths[i] / total : 0
            if i < n - 1 {
                result.gapAxes.append(orientation)
                let gapStart = end
                let gapEnd = snap(cursor + cardLength + divider)
                if horizontal {
                    result.gaps.append(CGRect(x: gapStart, y: 0, width: gapEnd - gapStart, height: cross))
                } else {
                    result.gaps.append(CGRect(x: 0, y: containerSize.height - gapEnd, width: cross, height: gapEnd - gapStart))
                }
                result.dividers.append(Divider(axis: orientation, index: i))
            }
            cursor += cardLength + divider
        }
        // A page in full screen takes the whole area, as Chrome and Arc show only the page that asked (#1111). The others
        // keep their frames, out of sight, and the factors stay, so the split comes back as it was.
        if let full = fullscreenPane, result.frames[full] != nil {
            result.hidden = Set(panes.map(\.id)).subtracting([full])
            result.frames[full] = CGRect(origin: .zero, size: containerSize)
            result.gaps = []
            result.dividers = []
        }
        return result
    }

    /// Each pane's smallest length along the main axis. Side by side every pane keeps the minimum.
    /// Stacked, Arc counts the divider below a pane in its minimum (each stacked pane carries its own
    /// bottom handle): in a 1064 pt column an expanded middle pane left 210 above it and 220 below.
    /// With no room for the minimum, every pane gets an equal share.
    private func minimumLengths(total: CGFloat) -> [CGFloat] {
        let n = panes.count
        guard n > 0 else { return [] }
        guard minimumPaneLength <= total / CGFloat(n) else { return Array(repeating: max(0, total / CGFloat(n)), count: n) }
        guard orientation == .vertical, verticalDividers == .minimum else { return Array(repeating: minimumPaneLength, count: n) }
        return (0..<n).map { $0 == n - 1 ? minimumPaneLength : max(0, minimumPaneLength - dividerLength) }
    }

    /// Move the divider after pane `index` by `delta` points along the main
    /// axis, respecting minimum sizes; returns the new factors. Snaps to the
    /// centre when two panes would end up within `snapDistance` of equal.
    /// A nil `delta` is a double-click: the two panes share their room equally and the others stay, as in Arc (#2320).
    public func dragging(dividerAfter index: Int, by delta: CGFloat?, snapDistance: CGFloat = Constants.snapDistance) -> (factors: [UUID: CGFloat], snapped: Bool) {
        let n = panes.count
        guard index >= 0, index + 1 < n else { return (Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0.factor) }), false) }
        let total = availableLength
        guard total > 0 else { return (Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0.factor) }), false) }
        // From the lengths on screen: an expanded split stores 0 for its small panes, which show at
        // the minimum, so the divider moves from there instead of jumping.
        let shown = compute().factors
        var lengths = panes.map { (shown[$0.id] ?? $0.factor) * total }
        let mins = minimumLengths(total: total)
        var d = delta ?? (lengths[index + 1] - lengths[index]) / 2
        // Stacked panes' minimums differ: two at theirs snapped equal would take the rest from the other panes.
        let snapDistance = delta == nil ? 0 : snapDistance
        if lengths[index] + d < mins[index] { d = mins[index] - lengths[index] }
        if lengths[index + 1] - d < mins[index + 1] { d = lengths[index + 1] - mins[index + 1] }
        // A divider pinned against its limit did not move. Keep the saved proportions
        // so widening the window restores the split the user set.
        guard abs(d) > 1e-9 else { return (Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0.factor) }), false) }
        lengths[index] += d
        lengths[index + 1] -= d
        var snapped = false
        if n == 2 {
            let mid = total / 2
            if abs(lengths[0] - mid) < snapDistance { lengths = [mid, mid]; snapped = true }
        } else {
            let pairSum = lengths[index] + lengths[index + 1]
            if abs(lengths[index] - pairSum / 2) < snapDistance { lengths[index] = pairSum / 2; lengths[index + 1] = pairSum / 2; snapped = true }
        }
        var out: [UUID: CGFloat] = [:]
        for (i, p) in panes.enumerated() { out[p.id] = lengths[i] / total }
        return (out, snapped)
    }
}
