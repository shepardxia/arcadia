import CoreGraphics
import Testing
@testable import CraCore

/// Undocked DevTools open where their window was left and at its size.
struct DevToolsWindowFrameTests {
    let screen = CGRect(x: 0, y: 50, width: 1512, height: 900)
    let parent = CGRect(x: 100, y: 100, width: 1200, height: 800)

    private func opening(_ saved: CGRect?, on screens: [CGRect]? = nil) -> CGRect {
        DevToolsWindowFrame.opening(saved: saved, over: parent, screens: screens ?? [screen])
    }

    @Test func theFirstOneOpensOverTheWindowItInspects() {
        #expect(opening(nil) == CGRect(x: 260, y: 160, width: 960, height: 640))
        #expect(DevToolsWindowFrame.first(over: CGRect(x: 0, y: 0, width: 3000, height: 2000)).size == CGSize(width: 1100, height: 760))
    }

    @Test func itOpensWhereItWasLeftAtItsSize() {
        let left = CGRect(x: 60, y: 90, width: 1400, height: 500)
        #expect(opening(left) == left)
    }

    @Test func onASecondScreenItStaysThere() {
        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1300)
        let left = CGRect(x: 1600, y: 200, width: 1700, height: 1000)
        #expect(opening(left, on: [screen, second]) == left)
    }

    @Test func partlyOffTheScreenItMovesBackOn() {
        #expect(opening(CGRect(x: 1200, y: -100, width: 800, height: 500)) == CGRect(x: 712, y: 50, width: 800, height: 500))
        #expect(opening(CGRect(x: -300, y: 700, width: 800, height: 500)) == CGRect(x: 0, y: 450, width: 800, height: 500))
    }

    @Test func largerThanTheScreenItIsCutToIt() {
        #expect(opening(CGRect(x: 100, y: 0, width: 1800, height: 1200)) == screen)
    }

    @Test func withItsScreenGoneItKeepsItsSizeOverTheWindowItInspects() {
        #expect(opening(CGRect(x: 4000, y: 200, width: 1000, height: 600)) == CGRect(x: 200, y: 200, width: 1000, height: 600))
        #expect(opening(CGRect(x: 4000, y: 200, width: 1000, height: 600), on: []) == CGRect(x: 200, y: 200, width: 1000, height: 600))
    }

    @Test func aFrameReadsBackAsItWasSaved() {
        let f = CGRect(x: -1200.5, y: 40, width: 900, height: 610.5)
        #expect(DevToolsWindowFrame.frame(DevToolsWindowFrame.text(f)) == f)
    }

    @Test(arguments: ["", "1 2 3", "1 2 3 4 5", "a b c d", "0 0 0 400", "0 0 600 -1", "nan 0 600 400", "0 0 inf 400"])
    func anythingElseIsNoFrame(_ text: String) {
        #expect(DevToolsWindowFrame.frame(text) == nil)
    }
}
