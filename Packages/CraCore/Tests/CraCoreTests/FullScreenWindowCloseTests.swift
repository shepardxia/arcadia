import CraCore
import Testing

struct FullScreenWindowCloseTests {
    /// A window in full screen closes at once on every macOS, and the user is back in the full-screen window they opened it
    /// from. On macOS 27 it left full screen first, for a black Space the sidebar's hidden windows kept (#1238), and closed
    /// on the desktop, which stayed in front.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2813"), arguments: [15, 26, 27, 28])
    func aWindowInFullScreenClosesAtOnce(macOSMajor: Int) {
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, macOSMajor: macOSMajor) == .close)
        #expect(FullScreenWindowClose(fullScreen: false, leavingToClose: false, macOSMajor: macOSMajor) == .close)
    }

    /// Still sliding into full screen on macOS 27, it waits until it is in, leaves and closes then; a second close waits too.
    @Test(.bug(id: "crash-close-entering-full-screen"), .bug("https://github.com/crabrowser/cra/issues/2813"))
    func aWindowOnItsWayIntoFullScreenOnMacOS27LeavesItFirst() {
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, entering: true, macOSMajor: 27) == .leaveFullScreenFirst)
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: true, entering: true, macOSMajor: 27) == .waitForExit)
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, entering: true, macOSMajor: 26) == .close)
        #expect(FullScreenWindowClose(fullScreen: false, leavingToClose: false, entering: true, macOSMajor: 27) == .close)
    }

    /// On macOS 26 AppKit's own close takes the Space away: the window closes at once, as before. Scenarios there
    /// take the macOS 27 way to try it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1238"))
    func onMacOS26TheWindowClosesAtOnce() {
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, macOSMajor: 26) == .close)
        #expect(FullScreenWindowClose(fullScreen: false, leavingToClose: false, macOSMajor: 26) == .close)
        #expect(FullScreenWindowClose(fullScreen: true, leavingToClose: false, macOSMajor: 26, alwaysLeaveFirst: true) == .leaveFullScreenFirst)
    }

    /// The wait for the way out has an end, past AppKit's animation.
    @Test func theWaitEnds() {
        #expect(FullScreenWindowClose.longestWait >= 1 && FullScreenWindowClose.longestWait <= 5)
    }
}
