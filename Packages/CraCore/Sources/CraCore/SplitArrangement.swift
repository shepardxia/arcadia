import CoreGraphics
import Foundation

/// A split's spatial layout. Leaves correspond, in order, to the sidebar item's children.
/// Weights belong to siblings in a single row or column, so dividing a leaf preserves its frame.
public indirect enum SplitArrangement: Codable, Equatable, Sendable {
    case pane
    case group(SplitOrientation, [Section])

    public struct Section: Codable, Equatable, Sendable {
        var weight: Double
        var content: SplitArrangement
    }

    // Store the tree in preorder. Deep layouts then use the same JSON nesting depth as a single row.
    private struct Branch: Codable {
        let axis: SplitOrientation
        let weights: [Double]
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        func write(_ node: Self) throws {
            switch node {
            case .pane: try values.encodeNil()
            case .group(let axis, let sections):
                try values.encode(Branch(axis: axis, weights: sections.map(\.weight)))
                for section in sections { try write(section.content) }
            }
        }
        try write(self)
    }

    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        func read() throws -> Self {
            if try values.decodeNil() { return .pane }
            let branch = try values.decode(Branch.self)
            guard branch.weights.count >= 2, branch.weights.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw DecodingError.dataCorruptedError(in: values, debugDescription: "Invalid split group")
            }
            return .group(branch.axis, try branch.weights.map { Section(weight: $0, content: try read()) })
        }
        self = try read()
        guard values.isAtEnd else { throw DecodingError.dataCorruptedError(in: values, debugDescription: "Extra split panes") }
    }

    public var axis: SplitOrientation? {
        if case .group(let axis, _) = self { return axis }
        return nil
    }

    public var paneCount: Int {
        switch self {
        case .pane: return 1
        case .group(_, let sections): return sections.reduce(0) { $0 + $1.content.paneCount }
        }
    }

    public var columns: Int {
        switch self {
        case .pane: return 1
        case .group(.horizontal, let sections): return sections.reduce(0) { $0 + $1.content.columns }
        case .group(.vertical, let sections): return sections.map { $0.content.columns }.max() ?? 1
        }
    }

    public static func strip(_ axis: SplitOrientation, weights: [Double]) -> Self {
        .group(axis, weights.map { Section(weight: $0, content: .pane) })
    }

    private func editingLeaf(_ index: Int, parent: SplitOrientation? = nil,
                             _ edit: (SplitOrientation?) -> Self?) -> Self? {
        switch self {
        case .pane: return index == 0 ? edit(parent) : self
        case .group(let axis, var sections):
            var local = index
            for i in sections.indices {
                let count = sections[i].content.paneCount
                if local < count {
                    if let child = sections[i].content.editingLeaf(local, parent: axis, edit) {
                        sections[i].content = child
                    } else {
                        sections.remove(at: i)
                        if sections.count < 2 { return sections.first?.content }
                    }
                    return .group(axis, sections)
                }
                local -= count
            }
            return self
        }
    }

    public func splitting(_ index: Int, along axis: SplitOrientation?) -> Self {
        editingLeaf(index) { parent in .strip(axis ?? parent ?? .horizontal, weights: [1, 1]) } ?? self
    }

    public func removing(_ index: Int) -> Self? { editingLeaf(index) { _ in nil } }

    public func transposed() -> Self {
        guard case .group(let axis, let sections) = self else { return self }
        return .group(axis == .horizontal ? .vertical : .horizontal,
                      sections.map { Section(weight: $0.weight, content: $0.content.transposed()) })
    }

    public func expanding(_ index: Int) -> Self {
        guard case .group(let axis, var sections) = self else { return self }
        var first = 0
        for i in sections.indices {
            let end = first + sections[i].content.paneCount
            let contains = (first..<end).contains(index)
            sections[i].weight = contains ? 1 : 0
            if contains { sections[i].content = sections[i].content.expanding(index - first) }
            first = end
        }
        return .group(axis, sections)
    }

    public struct Divider {
        fileprivate let path: [Int]
        fileprivate let index: Int
        fileprivate let strip: SplitPaneLayout
        public var axis: SplitOrientation { strip.orientation }
    }

    public struct Geometry {
        public var layout = SplitPaneLayout.Result()
        /// Ordered by the boundary between consecutive sidebar children.
        public var dividers: [Divider] = []
    }

    public func geometry(ids: [UUID], size: CGSize, scale: CGFloat = 2, gap: CGFloat = SplitPaneLayout.Constants.gap,
                         minimum: CGFloat = SplitPaneLayout.Constants.minimumPaneLength) -> Geometry {
        var result = Geometry()
        guard ids.count == paneCount else { return result }
        func place(_ node: Self, from first: Int, in bounds: CGRect, path: [Int], share: CGFloat) {
            switch node {
            case .pane:
                result.layout.frames[ids[first]] = bounds
                result.layout.factors[ids[first]] = share
            case .group(let axis, let sections):
                var start = first
                let starts = sections.map { section in
                    defer { start += section.content.paneCount }
                    return start
                }
                let panes = zip(starts, sections).map { SplitPaneLayout.Pane(id: ids[$0], factor: $1.weight) }
                var strip = SplitPaneLayout(panes: panes, orientation: axis, containerSize: bounds.size)
                // The outer strip keeps the same factors as the plain split it replaced.
                // Inside it, a stack's saved weights include each divider below its pane.
                if !path.isEmpty { strip.verticalDividers = .storedWeight }
                strip.backingScaleFactor = scale
                strip.gap = gap
                // A small tile must still leave room to drag its own divider.
                let length = axis == .horizontal ? bounds.width : bounds.height
                strip.minimumPaneLength = path.isEmpty ? minimum : min(minimum, length / (2 * CGFloat(sections.count)))
                let local = strip.compute()
                for (i, section) in sections.enumerated() {
                    let id = ids[starts[i]]
                    guard let frame = local.frames[id] else { continue }
                    place(section.content, from: starts[i], in: frame.offsetBy(dx: bounds.minX, dy: bounds.minY), path: path + [i],
                          share: share * (local.factors[id] ?? 0))
                    if i < local.gaps.count {
                        result.layout.gaps.append(local.gaps[i].offsetBy(dx: bounds.minX, dy: bounds.minY))
                        result.layout.gapAxes.append(axis)
                        result.dividers.append(Divider(path: path, index: i, strip: strip))
                    }
                }
            }
        }
        place(self, from: 0, in: CGRect(origin: .zero, size: size), path: [], share: 1)
        return result
    }

    /// Thumbnails and favorite tiles use top-left coordinates and smaller gutters.
    public func previewFrames(ids: [UUID], in bounds: CGRect, gap: CGFloat, scale: CGFloat = 2) -> [CGRect] {
        let frames = geometry(ids: ids, size: bounds.size, scale: scale, gap: gap, minimum: 0).layout.frames
        return ids.compactMap { frames[$0] }.map {
            CGRect(x: bounds.minX + $0.minX, y: bounds.maxY - $0.maxY, width: $0.width, height: $0.height)
        }
    }

    /// A directional move exchanges two visible slots. At a T-junction choose the closest
    /// overlapping neighbor, using sidebar order to break ties between equidistant panes.
    public static func neighbor(of id: UUID, along axis: SplitOrientation, before: Bool, ids: [UUID], frames: [UUID: CGRect]) -> UUID? {
        guard let from = frames[id] else { return nil }
        var best: (id: UUID, gap: CGFloat, offset: CGFloat)?
        for other in ids where other != id {
            guard let to = frames[other] else { continue }
            let gap: CGFloat, overlap: CGFloat, offset: CGFloat
            if axis == .horizontal {
                gap = before ? from.minX - to.maxX : to.minX - from.maxX
                overlap = min(from.maxY, to.maxY) - max(from.minY, to.minY)
                offset = abs(from.midY - to.midY)
            } else {
                gap = before ? to.minY - from.maxY : from.minY - to.maxY
                overlap = min(from.maxX, to.maxX) - max(from.minX, to.minX)
                offset = abs(from.midX - to.midX)
            }
            guard gap >= 0, overlap > 0 else { continue }
            if let best, (best.gap, best.offset) <= (gap, offset) { continue }
            best = (other, gap, offset)
        }
        return best?.id
    }

    /// A nil delta evens the two siblings sharing this divider (double-click).
    public func resizing(_ divider: Divider, by delta: CGFloat?) -> Self {
        let strip = divider.strip
        let factors = strip.dragging(dividerAfter: divider.index, by: delta).factors
        func update(_ node: Self, path: ArraySlice<Int>) -> Self {
            guard case .group(let axis, var sections) = node else { return node }
            if let i = path.first {
                guard sections.indices.contains(i) else { return node }
                sections[i].content = update(sections[i].content, path: path.dropFirst())
            } else {
                guard sections.count == strip.panes.count else { return node }
                for i in sections.indices { sections[i].weight = factors[strip.panes[i].id] ?? sections[i].weight }
            }
            return .group(axis, sections)
        }
        return update(self, path: divider.path[...])
    }
}

extension SplitData {
    /// Promote a legacy strip only when a specific pane is subdivided. Its saved sibling widths
    /// become the outer group's weights. Subsequent insertions split the adjacent leaf.
    public mutating func insertSlot(in panes: [UUID], at index: Int, beside anchor: Int?, along axis: SplitOrientation?) {
        if panes.count == 1 {
            if let axis { orientation = axis }
            return
        }
        guard panes.count > 1, arrangement != nil || axis != nil else { return }
        let tree: SplitArrangement
        if let arrangement, arrangement.paneCount == panes.count {
            tree = arrangement
        } else {
            let factors = SplitPaneLayout.normalizedFactors(ids: panes, stored: widthFactors)
            tree = .strip(orientation, weights: panes.map { factors[$0] ?? 0 })
        }
        let neighbor = anchor.flatMap { index == $0 || index == $0 + 1 ? $0 : nil } ?? max(0, index - 1)
        arrangement = tree.splitting(neighbor, along: axis)
    }
}

extension SidebarItem {
    public mutating func insertChild(_ child: UUID, at index: Int, beside anchor: UUID? = nil, along axis: SplitOrientation? = nil) {
        let at = min(max(0, index), children.count)
        if var split {
            split.insertSlot(in: children, at: at, beside: anchor.flatMap { children.firstIndex(of: $0) }, along: axis)
            data = .split(split)
        }
        children.insert(child, at: at)
    }
}
