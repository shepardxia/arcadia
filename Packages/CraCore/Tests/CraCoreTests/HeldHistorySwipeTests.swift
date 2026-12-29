import CoreGraphics
import CraCore
import Testing

struct HeldHistorySwipeTests {
    @Test(arguments: [BackForwardMenu.Direction.back, .forward])
    func everyPageCanBePickedInAShortWindowAtEitherEdge(direction: BackForwardMenu.Direction) {
        let count = BackForwardMenu.maxRows
        let back = direction == .back
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        // Steps tighten near the edge. Sweep the remaining surface in small increments.
        let room: CGFloat = 0.13 * 0.75
        for height: CGFloat in [96, 264, 540, 800] {
            for y in [0, screen.height - height] {
                let page = CGRect(x: 0, y: y, width: 1000, height: height)
                var swipe = HeldHistorySwipe(direction: direction, rows: count, inverted: true, startY: back ? 0.13 : 0.87)
                let track = swipe.layout(page: page, screen: screen).track
                var seen: [Int] = []
                for step in 0...100 {
                    let travel = CGPoint(x: 0, y: (back ? -1 : 1) * CGFloat(step) * room / 100)
                    swipe.travel = travel
                    guard let row = swipe.selected else {
                        Issue.record("Lost selection while sliding into the list")
                        break
                    }
                    if row == seen.last { continue }
                    seen.append(row)
                    let frame = swipe.layout(page: page, screen: screen).menu
                    #expect(page.contains(frame))
                    #expect(track.contains(frame))
                    let visible = swipe.visibleRows(height: frame.height, selected: row)
                    #expect(visible.contains(row))
                    for index in visible {
                        #expect(BackForwardMenu.Layout.fillRect(rows: visible.count).contains(BackForwardMenu.Layout.rowRect(index - visible.lowerBound)))
                    }
                }
                #expect(seen == (back ? Array((0..<count).reversed()) : Array(0..<count)))
            }
        }
    }

    @Test(arguments: [BackForwardMenu.Direction.back, .forward])
    func selectionUsesTheNearestDetentInBothDirections(direction: BackForwardMenu.Direction) {
        var swipe = HeldHistorySwipe(direction: direction, rows: 4, inverted: true)
        let sign: CGFloat = direction == .back ? -1 : 1
        func pick(_ distance: CGFloat) -> Int? {
            swipe.travel = .init(x: 0, y: sign * distance)
            return swipe.selected.map { direction == .back ? 3 - $0 : $0 }
        }
        // Small movements on the same side of a midpoint don't advance the list.
        #expect(pick(0.0399) == 0)
        #expect(pick(0.0401) == 1)
        #expect(pick(0.0402) == 1)
        #expect(pick(0.1199) == 1)
        #expect(pick(0.1201) == 2)
        #expect(pick(0.1199) == 1)
        #expect(pick(0.0399) == 0)
        // One fast sample can cross several rows. Reversing uses the same thresholds.
        #expect(pick(0.21) == 3)
        #expect(pick(0.21) == 3)
        #expect(pick(0.1999) == 2)
        #expect(pick(0.08) == 1)
    }

    @Test func theListGivesSlightlyThenSpringsIntoTheNextDetent() {
        var swipe = HeldHistorySwipe(direction: .forward, rows: 4, inverted: true)
        let page = CGRect(x: 0, y: 0, width: 900, height: 700)
        let height = BackForwardMenu.Layout.rowHeight
        let start = swipe.layout(page: page, screen: page).menu
        func displacement(_ distance: CGFloat) -> CGFloat {
            swipe.travel = .init(x: 0, y: distance)
            return (swipe.layout(page: page, screen: page).menu.minY - start.minY) / height
        }
        #expect((0.04...0.05).contains(displacement(0.0399)))
        #expect((0.95...0.96).contains(displacement(0.0401)))
        #expect(displacement(0.08) == 1)
        #expect((1.04...1.05).contains(displacement(0.1199)))
        #expect((1.95...1.96).contains(displacement(0.1201)))
        #expect((1.04...1.05).contains(displacement(0.1199)))
    }

    @Test func glidePreservesSubpixelMovementAndMomentumOnReversal() {
        var motion = HeldHistorySwipe.Motion(origin: .zero)
        let destination = CGPoint(x: 0.25, y: BackForwardMenu.Layout.rowHeight)
        motion.advance(towards: destination, by: 1.0 / 60)
        #expect(motion.origin.x > 0 && motion.origin.x < 0.25)
        let before = motion.origin.y
        motion.advance(towards: .zero, by: 1.0 / 120)
        #expect(motion.origin.y > before)
        motion.advance(towards: .zero, by: 0.3)
        #expect(motion.origin == .zero)
    }

    @Test(arguments: [60, 120])
    func aDetentCoversTheSameDistanceAtEitherRefreshRate(hz: Int) {
        let target = CGPoint(x: 1, y: 1)
        var motion = HeldHistorySwipe.Motion(origin: .zero)
        for frame in 1...hz / 2 {
            motion.advance(towards: target, by: 1.0 / Double(hz))
            #expect(motion.origin.y <= 1)
            if frame == hz / 20 { #expect((0.58...0.61).contains(motion.origin.y)) }
            if frame == hz / 10 { #expect((0.89...0.93).contains(motion.origin.y)) }
        }
        #expect(motion.origin == target)
    }

    @Test func aLiftWhileWaitingForHistoryInvalidatesTheDeadline() {
        var hold = HeldHistorySwipe.Hold()
        #expect(!hold.hasElapsed(at: 100))
        #expect(hold.update(at: 0, position: .zero, ready: true) == false)
        #expect(hold.hasElapsed(at: HeldHistorySwipe.Hold.delay))
        #expect(hold.update(at: 1, position: .zero, ready: false) == false)
        #expect(hold.deadline == nil)
        #expect(!hold.hasElapsed(at: 2))
    }

    @Test func samePagesAsTheButtonWithTheNearestAtTheGesture() {
        let history = """
        {"currentIndex":3,"entries":[
          {"id":1,"url":"https://a.com/","title":"A"},
          {"id":2,"url":"","title":"No address"},
          {"id":3,"url":"https://b.com/","title":"B"},
          {"id":4,"url":"https://c.com/","title":"C"},
          {"id":5,"url":"https://d.com/","title":"D"},
          {"id":6,"url":"https://e.com/","title":"E"}]}
        """
        let back = HeldHistorySwipe.rows(history: history, direction: .back)
        let forward = HeldHistorySwipe.rows(history: history, direction: .forward)
        #expect(back == Array(BackForwardMenu.rows(history: history, direction: .back).reversed()))
        #expect(forward == BackForwardMenu.rows(history: history, direction: .forward))
        #expect(back.map(\.entryID) == [1, 3])
        #expect(forward.map(\.entryID) == [5, 6])
    }

    @Test func thePageRatherThanTheWindowSetsTheEdgesAndTheMenuStaysOnScreen() {
        let screen = CGRect(x: 1500, y: -300, width: 1400, height: 900)
        let page = CGRect(x: 1760, y: -190, width: 900, height: 700)
        var back = HeldHistorySwipe(direction: .back, rows: 4, inverted: true)
        var forward = HeldHistorySwipe(direction: .forward, rows: 4, inverted: true)
        let left = back.layout(page: page, screen: screen).menu
        let right = forward.layout(page: page, screen: screen).menu
        #expect(left.minX > page.minX && left.maxX < page.midX)
        #expect(right.maxX < page.maxX && right.minX > page.midX)
        #expect(left.maxY - BackForwardMenu.Layout.rowRect(3).midY == page.midY)
        #expect(right.maxY - BackForwardMenu.Layout.rowRect(0).midY == page.midY)
        let low = page.offsetBy(dx: -360, dy: -400)
        let high = page.offsetBy(dx: 400, dy: 400)
        back.travel = .init(x: -1, y: 1)
        #expect(screen.contains(back.layout(page: low, screen: screen).menu))
        forward.travel = .init(x: 1, y: -1)
        #expect(screen.contains(forward.layout(page: high, screen: screen).menu))
    }

    @Test(arguments: [BackForwardMenu.Direction.back, .forward])
    func theListFollowsBothAxesUnderTheSameScreenPoint(direction: BackForwardMenu.Direction) {
        var swipe = HeldHistorySwipe(direction: direction, rows: 4, inverted: true)
        let page = CGRect(x: 50, y: 50, width: 900, height: 700)
        let sign: CGFloat = direction == .back ? 1 : -1
        func frame(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            swipe.travel = .init(x: x, y: -y * sign)
            return swipe.layout(page: page, screen: page).menu
        }
        let start = frame(0, 0)
        let drift = frame(0.02, 0.0175)
        #expect(drift.minX > start.minX && frame(-0.02, 0).minX < start.minX)
        #expect((start.minY - drift.minY) * sign > 0)
        #expect((start.minY - drift.minY) * sign < BackForwardMenu.Layout.rowHeight / 2)
        #expect((frame(0, -0.02).minY - start.minY) * sign > 0)
        for step in 0..<4 {
            let travel = CGFloat(step) * 0.08
            let row = direction == .back ? 3 - step : step
            #expect(abs(frame(0, travel).maxY - BackForwardMenu.Layout.rowRect(row).midY - page.midY) < 0.001)
            #expect(swipe.selected == row)
        }
        let end = frame(0, 0.24)
        #expect(abs(frame(0, 0.9).minY - end.minY) < BackForwardMenu.Layout.rowHeight)
    }

    @Test func onlyAPauseOnAReadySwipeCounts() {
        var hold = HeldHistorySwipe.Hold()
        #expect(hold.update(at: 0, position: .zero, ready: false) == false)
        #expect(hold.update(at: 1, position: .zero, ready: true) == false)
        #expect(hold.update(at: 1.4, position: .zero, ready: true) == false)
        // Still swiping. Start counting the pause from here, tolerate a little jitter.
        #expect(hold.update(at: 1.6, position: .init(x: 0.1, y: 0), ready: true) == false)
        #expect(hold.update(at: 2.099, position: .init(x: 0.102, y: 0), ready: true) == false)
        #expect(hold.update(at: 2.1, position: .init(x: 0.1, y: 0), ready: true) == true)
        #expect(hold.update(at: 2.4, position: .zero, ready: false) == false)
        #expect(hold.update(at: 2.5, position: .zero, ready: true) == false)
    }

    @Test func backStartsAtTheBottomAndSlidingDownPicksOlderPages() {
        var swipe = HeldHistorySwipe(direction: .back, rows: 4, inverted: true)
        swipe.travel = .zero
        #expect(swipe.selected == 3)
        swipe.travel = .init(x: 0, y: -0.02)
        #expect(swipe.selected == 3)
        swipe.travel = .init(x: 0, y: -0.04)
        #expect(swipe.selected == 2)
        swipe.travel = .init(x: 0, y: -0.12)
        #expect(swipe.selected == 1)
        swipe.travel = .init(x: 0, y: -0.8)
        #expect(swipe.selected == 0)
        swipe.travel = .init(x: 0, y: 0.07)
        #expect(swipe.selected == nil)
    }

    @Test func forwardStartsAtTheTopAndSlidingUpPicksNewerPages() {
        var swipe = HeldHistorySwipe(direction: .forward, rows: 3, inverted: true)
        swipe.travel = .zero
        #expect(swipe.selected == 0)
        swipe.travel = .init(x: 0, y: 0.04)
        #expect(swipe.selected == 1)
        swipe.travel = .init(x: 0, y: 0.6)
        #expect(swipe.selected == 2)
        swipe.travel = .init(x: 0, y: -0.1)
        #expect(swipe.selected == nil)
    }

    @Test(arguments: [true, false])
    func pullBackToClearThePickEvenWithOnePage(inverted: Bool) {
        let pull: CGFloat = inverted ? 0.041 : -0.041
        var back = HeldHistorySwipe(direction: .back, rows: 1, inverted: inverted)
        var forward = HeldHistorySwipe(direction: .forward, rows: 1, inverted: inverted)
        #expect(!back.cancels(travel: .init(x: -pull * 0.8, y: 0.08)))
        #expect(back.cancels(travel: .init(x: -pull, y: 0.08)))
        #expect(forward.cancels(travel: .init(x: pull, y: -0.08)))
        #expect(!forward.cancels(travel: .init(x: -pull, y: -0.08)))
        #expect(!back.cancels(travel: .init(x: 0, y: -0.08)))
        back.travel = .init(x: pull, y: 0)
        #expect(back.selected == 0)
        back.travel = .init(x: -pull, y: 0)
        #expect(back.selected == nil)
        forward.travel = .init(x: -pull, y: 0)
        #expect(forward.selected == 0)
        forward.travel = .init(x: pull, y: 0)
        #expect(forward.selected == nil)
        #expect(HeldHistorySwipe(direction: .back, rows: 0, inverted: inverted).selected == nil)
    }
}
