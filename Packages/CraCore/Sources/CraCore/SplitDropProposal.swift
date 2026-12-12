import CoreGraphics
import Foundation

/// A tab dragged from the sidebar onto the page makes a split where it is let go, as in Arc
/// (`SplitViewController` takes the drop over the window's contents: `DropTarget.insertContent`,
/// `ProposedDropTargetInfo`). Cra also takes external URLs at pane edges.
/// While the drag is over the panes, Arc opens an empty pane, the drop region, where the tab
/// would go, and the other panes make room for it.
public enum SplitDropProposal {
    /// The insertion slot, the cut's axis, and the pane to subdivide.
    public struct Insert: Equatable, Sendable {
        public var index: Int
        public var orientation: SplitOrientation

        /// For a drop inside an existing split, the pane that gives up part of its rectangle.
        public var anchor: UUID?

        public init(index: Int, orientation: SplitOrientation, anchor: UUID? = nil) {
            self.anchor = anchor
            self.index = index
            self.orientation = orientation
        }
    }

    /// Arc's most panes in one split (`SplitPaneLimit`; a drop asks for the limit in use).
    public static let maximumPanes = SplitPaneLimit.arc

    /// Next to the sidebar the drag still belongs to it: Arc offers nothing over the page's first
    /// 25 pt there and opens the region by 50 (1.173.1, measured with a real drag; 40 splits it).
    public static let sidebarSideBand: CGFloat = 40

    /// What a drop does: a new pane, or the page takes a pane's place (Arc's `DropTarget`
    /// `.insertContent` and `.replaceContent`).
    public enum Target: Equatable, Sendable {
        case insert(Insert)
        /// The pane at `index` gives its place to the dropped page and goes back to the sidebar.
        case replace(index: Int)

        public var insert: Insert? { if case .insert(let i) = self { i } else { nil } }
    }

    /// In a split, how far in from a pane's side its edge reaches, as a share of its length:
    /// Arc opened the region 20 pt from a pane's side and replaced the pane a quarter in (145 pt
    /// of 578); a fifth splits it.
    public static let paneEdgeShare: CGFloat = 0.2

    /// An external URL offers a split only this close to a pane's edge (Arc takes no page link over
    /// the page). Everywhere else the page keeps it, so a link or an address still drops into a
    /// page's text field, and a pane is never replaced by one.
    public static let linkEdgeBand: CGFloat = 60

    /// What a drag at `point` proposes, in the panes' coordinates (AppKit's, y up), or nil when it
    /// proposes nothing there and the page keeps the drag.
    /// - `ids`, `frames`: the panes in order and where they are without the drop region.
    /// - `region`: where the region is now, laid out for `current`, the proposal shown now.
    /// - `sidebarSide`: the sidebar sits against the area's edge (docked, not floating): its left
    ///   one, or its right one with `sidebarOn: .right` (#464).
    /// - `link`: a link, not a tab: only a pane's edges take it (`linkEdgeBand`).
    /// - `paneLimit`: the pane limit from the user's split settings.
    ///
    /// Arc 1.173.1, measured: on a lone page the edge nearest the pointer decides, its left or
    /// right side by side, its top or bottom stacked. Within a split, all four edges subdivide
    /// the targeted pane. Its center offers replacement for a tab dragged from the sidebar. The
    /// region, once open, keeps the drag while the pointer stays on it, so it doesn't flip back
    /// and forth as the panes make room for it.
    public static func propose(at point: CGPoint, ids: [UUID], frames: [UUID: CGRect], orientation: SplitOrientation,
                               area: CGRect, region: CGRect?, current: Target?, sidebarSide: Bool, sidebarOn side: SidebarSide = .left,
                               link: Bool = false, paneLimit: Int = SplitPaneLimit.arc) -> Target? {
        guard !ids.isEmpty, area.contains(point) else { return nil }
        if sidebarSide, side.place(point, in: area).x < area.minX + sidebarSideBand { return nil }
        let full = ids.count >= paneLimit
        // The pane under the pointer, or in a gap the nearest one.
        let gap = SplitPaneLayout.Constants.gap
        guard let (index, f) = ids.enumerated().compactMap({ i, id in frames[id].map { (i, $0) } })
            .min(by: { distance(point, $0.1) < distance(point, $1.1) }), distance(point, f) <= gap else { return nil }
        guard let edge = nearestEdge(point, in: f) else { return nil }
        let band = min(edge.extent * paneEdgeShare, link ? linkEdgeBand : .greatestFiniteMagnitude)
        let insert = Insert(index: index + edge.insert.index, orientation: edge.insert.orientation, anchor: ids.count == 1 ? nil : ids[index])
        if !full, let held = current?.insert, let region, region.insetBy(dx: -gap / 2, dy: -gap / 2).contains(point) {
            // Hold the preview while its panes move, but allow reaching a different edge of the
            // original pane (e.g. crossing its left half on the way to its top).
            if edge.distance <= band, (ids.count == 1 || held.anchor == ids[index] && held.orientation != insert.orientation) {
                return .insert(insert)
            }
            return current
        }
        if ids.count == 1 {
            guard !full, !link || edge.distance <= linkEdgeBand else { return nil }
            return .insert(insert)
        }
        if edge.distance < band { return full ? nil : .insert(insert) }
        return link ? nil : .replace(index: index)
    }

    /// A lone page's edge nearest `point`: the region it opens, how far away it is, and the page's
    /// extent across that edge (its width for the sides, its height for the top and bottom).
    private static func nearestEdge(_ point: CGPoint, in f: CGRect) -> (insert: Insert, distance: CGFloat, extent: CGFloat)? {
        let edges: [(Insert, CGFloat, CGFloat)] = [
            (Insert(index: 0, orientation: .horizontal), point.x - f.minX, f.width),
            (Insert(index: 1, orientation: .horizontal), f.maxX - point.x, f.width),
            (Insert(index: 0, orientation: .vertical), f.maxY - point.y, f.height),
            (Insert(index: 1, orientation: .vertical), point.y - f.minY, f.height),
        ]
        return edges.min(by: { $0.1 < $1.1 }).map { ($0.0, $0.1, $0.2) }
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }

    /// The panes with the drop region among them: it takes an even share, 1/(n+1), and the
    /// others keep their proportions in what is left.
    public static func panes(_ panes: [SplitPaneLayout.Pane], inserting id: UUID, at insert: Insert) -> [SplitPaneLayout.Pane] {
        let n = CGFloat(panes.count)
        let sum = panes.reduce(0) { $0 + $1.factor }
        var out = panes.map { SplitPaneLayout.Pane(id: $0.id, factor: sum > 0 ? $0.factor / sum * n / (n + 1) : 1 / (n + 1)) }
        out.insert(SplitPaneLayout.Pane(id: id, factor: 1 / (n + 1)), at: min(max(0, insert.index), out.count))
        return out
    }
}
