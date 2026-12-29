import CoreGraphics
import Foundation
import Testing
@testable import CraCore

/// A split favorite's tile: a cell per pane, or one with the split's own icon (Change Icon…).
struct FavoriteTileCellsTests {
    private let left = UUID(), right = UUID()

    @Test func aSplitWithItsOwnIconIsOneCell() {
        #expect(FavoriteTileCells.count(panes: 2, ownIcon: false) == 2)
        #expect(FavoriteTileCells.count(panes: 4, ownIcon: true) == 1)
        #expect(FavoriteTileCells.count(panes: 1, ownIcon: false) == 1)
    }

    @Test func aPressOpensThePaneUnderIt() {
        #expect(FavoriteTileCells.pressedPane(cell: 0, panes: [left, right], ownIcon: false, focus: right) == left)
        #expect(FavoriteTileCells.pressedPane(cell: 1, panes: [left, right], ownIcon: false, focus: left) == right)
        #expect(FavoriteTileCells.pressedPane(cell: 2, panes: [left, right], ownIcon: false, focus: left) == nil)
    }

    @Test func aPressOnTheSplitsOwnIconOpensThePaneLastInFocus() {
        #expect(FavoriteTileCells.pressedPane(cell: 0, panes: [left, right], ownIcon: true, focus: right) == right)
        #expect(FavoriteTileCells.pressedPane(cell: 0, panes: [left, right], ownIcon: true, focus: nil) == left)
        // The focused pane has left the split.
        #expect(FavoriteTileCells.pressedPane(cell: 0, panes: [left, right], ownIcon: true, focus: UUID()) == left)
    }
}
