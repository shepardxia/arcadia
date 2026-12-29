import CraCore
import Foundation
import JavaScriptCore
import Testing

/// What an automatic update's restart waits for beyond the running downloads (#2909).
struct UpdateRestartHoldTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(.bug("https://github.com/crabrowser/cra/issues/2909"))
    func aDownloadThatJustEndedMayHaveANextOne() {
        #expect(UpdateRestartHold.downloadsSettling(lastEnded: now.addingTimeInterval(-5), now: now))
        #expect(UpdateRestartHold.downloadsSettling(lastEnded: now.addingTimeInterval(-599), now: now))
        #expect(!UpdateRestartHold.downloadsSettling(lastEnded: now.addingTimeInterval(-600), now: now))
        #expect(!UpdateRestartHold.downloadsSettling(lastEnded: nil, now: now))
    }

    @Test func aPageThatStaysIsLeftAloneForAWhile() {
        #expect(UpdateRestartHold.asksPages(heldAt: nil, now: now))
        #expect(!UpdateRestartHold.asksPages(heldAt: now.addingTimeInterval(-60), now: now))
        #expect(UpdateRestartHold.asksPages(heldAt: now.addingTimeInterval(-600), now: now))
    }

    /// The question itself, against a page's stand-in: `handler` is what its beforeunload does with the event.
    private func answer(touched: Bool, handler: String) -> String? {
        let js = JSContext()!
        js.evaluateScript("""
        var navigator = { userActivation: { hasBeenActive: \(touched) } };
        var document = { createEvent: () => ({ defaultPrevented: false, returnValue: '', initEvent() {}, preventDefault() { this.defaultPrevented = true; } }) };
        var window = { dispatchEvent(e) { (\(handler))(e); } };
        """)
        return js.evaluateScript(UpdateRestartHold.question)?.toString()
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2909"))
    func onlyAPageThatWouldAskToStayHoldsTheRestart() {
        #expect(UpdateRestartHold.wantsToStay(answer(touched: true, handler: "e => e.preventDefault()")))
        #expect(UpdateRestartHold.wantsToStay(answer(touched: true, handler: "e => { e.returnValue = 'Transfers will be lost.' }")))
        #expect(!UpdateRestartHold.wantsToStay(answer(touched: true, handler: "e => {}")), "a handler that lets the page go holds nothing")
        #expect(!UpdateRestartHold.wantsToStay(answer(touched: false, handler: "e => e.preventDefault()")), "never touched, as Chrome asks nothing")
        #expect(!UpdateRestartHold.wantsToStay(nil), "a page that doesn't answer")
    }
}
