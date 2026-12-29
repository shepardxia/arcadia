import Testing
@testable import CraCore

/// A video in Picture in Picture stays out while the browser window has the keyboard only for a link (KeyForLink).
@Suite struct KeyForLinkTests {
    private let link = 0x440, plain = 0x40

    @Test(.bug("https://github.com/crabrowser/cra/issues/3025"))
    func aWindowBehindTheOtherAppIsNotInUseWhileALinkArrives() {
        var key = KeyForLink()
        #expect(!key.holds(7))
        key.comingForward(activationFlags: link)
        #expect(key.holds(7), "AppKit can hand out the keyboard before the windows are put back")
        key.cameForward(putBehind: [7])
        #expect(key.holds(7))
        #expect(!key.holds(8), "a window nothing covered is in use")
        key.ended()
        #expect(!key.holds(7))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3025"))
    func comingForwardAnyOtherWayPutsTheWindowInUse() {
        var key = KeyForLink()
        key.comingForward(activationFlags: plain)
        #expect(!key.holds(7))
        // Picked in Mission Control: the link's flag, and nothing put behind.
        key.comingForward(activationFlags: link)
        key.cameForward(putBehind: [])
        #expect(!key.holds(7))
        // The next time counts afresh.
        key.comingForward(activationFlags: link)
        key.cameForward(putBehind: [7])
        key.comingForward(activationFlags: plain)
        #expect(!key.holds(7))
    }
}
