import CoreGraphics
import CraCore
import Foundation
import Testing

struct SplitArrangementTests {
    let ids = (0..<4).map { _ in UUID() }
    let size = CGSize(width: 1410, height: 810)

    @Test func divideRightThenBottomAndResizeOnlyThatBranch() throws {
        let row = SplitArrangement.strip(.horizontal, weights: [0.4, 0.6])
        let pair = row.geometry(ids: Array(ids.prefix(2)), size: size).layout.frames
        let stack = row.splitting(1, along: .vertical)
        let three = stack.geometry(ids: Array(ids.prefix(3)), size: size)
        let frames = three.layout.frames
        #expect(frames[ids[0]] == pair[ids[0]])
        #expect(frames[ids[1]] == CGRect(x: 570, y: 415, width: 840, height: 395))
        #expect(frames[ids[2]] == CGRect(x: 570, y: 0, width: 840, height: 405))
        #expect(three.layout.gapAxes == [.horizontal, .vertical])
        let tree = stack.splitting(2, along: .horizontal)
        let four = tree.geometry(ids: ids, size: size)
        #expect(four.layout.frames[ids[1]] == frames[ids[1]])
        #expect(four.layout.gaps.count == 3)
        #expect(four.layout.gapAxes == [.horizontal, .vertical, .horizontal])
        let dragged = tree.resizing(four.dividers[2], by: 45)
        let changed = dragged.geometry(ids: ids, size: size)
        #expect(changed.layout.frames[ids[0]] == pair[ids[0]])
        #expect(changed.layout.frames[ids[1]] == frames[ids[1]])
        #expect(changed.layout.frames[ids[2]]?.width == 460)
        #expect(changed.layout.frames[ids[3]]?.width == 370)
        #expect(dragged.resizing(changed.dividers[2], by: nil).geometry(ids: ids, size: size).layout == four.layout)
        #expect(dragged.removing(2)?.geometry(ids: Array(ids.prefix(3)), size: size).layout == three.layout)
        #expect(SplitArrangement.neighbor(of: ids[3], along: .vertical, before: true, ids: ids, frames: four.layout.frames) == ids[1])
        #expect(tree.transposed().transposed() == tree)
        let expanded = tree.expanding(3).geometry(ids: ids, size: size)
        #expect(try #require(expanded.layout.frames[ids[3]]).width > 460)
    }

    @Test func promoteAnOlderSavedSplitWithoutMovingItsOtherPane() throws {
        let (document, _) = try ModelFixtureTests.load("sidebar.json", as: SidebarDocument.self)
        let savedSplit = document.items.first(where: \.isSplit)
        var item = try #require(savedSplit)
        let original = try #require(item.split)
        let existing = item.children
        let saved = SplitPaneLayout.normalizedFactors(ids: existing, stored: original.widthFactors)
        let old = SplitPaneLayout(panes: existing.map { .init(id: $0, factor: saved[$0] ?? 0) },
                                  orientation: original.orientation, containerSize: size).compute()
        #expect(original.arrangement == nil)
        let axis: SplitOrientation = original.orientation == .horizontal ? .vertical : .horizontal
        item.insertChild(ids[0], at: 1, beside: existing[1], along: axis)
        let restored = try ModelFixtureTests.decoder.decode(SidebarItem.self, from: ModelFixtureTests.encoder.encode(item))
        #expect(restored.children == [existing[0], ids[0], existing[1]])
        let tree = try #require(restored.split?.arrangement)
        let frames = tree.geometry(ids: restored.children, size: size).layout.frames
        #expect(frames[existing[0]] == old.frames[existing[0]])
        let first = try #require(frames[ids[0]]), second = try #require(frames[existing[1]])
        #expect(first.union(second) == old.frames[existing[1]])
        #expect(axis == .vertical ? first.minY > second.maxY : first.maxX < second.minX)
    }

    @Test func deeplyNestedSplitsRoundTripAndTheSwitcherUsesTheirGeometry() throws {
        var tree = SplitArrangement.strip(.horizontal, weights: [1, 1])
        for i in 1...160 { tree = tree.splitting(i, along: i.isMultiple(of: 2) ? .horizontal : .vertical) }
        let saved = try JSONEncoder().encode(tree)
        #expect(try JSONDecoder().decode(SplitArrangement.self, from: saved) == tree)

        let three = Array(ids.prefix(3))
        let stack = SplitArrangement.strip(.horizontal, weights: [1, 1]).splitting(1, along: .vertical)
        let preview = SwitcherSplitLayout.paneFrames(in: CGSize(width: 158, height: 105), widths: [1, 1, 1], arrangement: stack, ids: three)
        #expect(preview[0].height == 97)
        #expect(preview[1].minX == preview[2].minX && preview[1].maxY < preview[2].minY)
    }
}
