import CraCore
import Testing

/// Pages shown in Cra's windows stop drawing while Cra is hidden (#1912).
struct AppHiddenPagesTests {
    /// Hidden (⌘H), a shown page's view is hidden as a background tab's is, so it draws nothing and its document is
    /// hidden, as in Chrome; shown again, it draws. A page in a video's own full-screen Space is left to that Space.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1912"))
    func aShownPageIsHiddenWhileCraIsHidden() {
        #expect(AppHiddenPages.viewHidden(appHidden: true, inOwnSpace: false))
        #expect(!AppHiddenPages.viewHidden(appHidden: false, inOwnSpace: false))
        #expect(!AppHiddenPages.viewHidden(appHidden: true, inOwnSpace: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2953"))
    func aShownPageIsHiddenWhileDisplaysSleepUntilBothClear() {
        #expect(AppHiddenPages.viewHidden(appHidden: false, displaysAsleep: true, inOwnSpace: false))
        #expect(AppHiddenPages.viewHidden(appHidden: true, displaysAsleep: true, inOwnSpace: false))
        #expect(AppHiddenPages.viewHidden(appHidden: true, displaysAsleep: false, inOwnSpace: false))
        #expect(!AppHiddenPages.viewHidden(appHidden: false, displaysAsleep: false, inOwnSpace: false))
        #expect(AppHiddenPages.viewHidden(appHidden: false, displaysAsleep: true, inOwnSpace: true))
        #expect(AppHiddenPages.viewHidden(appHidden: true, displaysAsleep: true, inOwnSpace: true))
        #expect(!AppHiddenPages.viewHidden(appHidden: true, displaysAsleep: false, inOwnSpace: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2953"))
    func displaySleepStateClassifiesOnlineDisplays() {
        #expect(AppHiddenPages.displaySleepState([]) == .unknown)
        #expect(AppHiddenPages.displaySleepState([true]) == .asleep)
        #expect(AppHiddenPages.displaySleepState([false]) == .awake)
        #expect(AppHiddenPages.displaySleepState([true, false]) == .awake)
        #expect(AppHiddenPages.displaySleepState([false, true]) == .awake)
        #expect(AppHiddenPages.displaySleepState([true, true]) == .asleep)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2953"))
    func nextDisplaySleepTransitionsSafely() {
        #expect(!AppHiddenPages.nextDisplaySleep(current: false, event: .initial(.unknown)))
        #expect(!AppHiddenPages.nextDisplaySleep(current: false, event: .initial(.awake)))
        #expect(AppHiddenPages.nextDisplaySleep(current: false, event: .initial(.asleep)))

        // macOS 27.0.1 delivers screensDidSleepNotification before CoreGraphics flips CGDisplayIsAsleep.
        #expect(AppHiddenPages.nextDisplaySleep(current: false, event: .didSleep))
        #expect(AppHiddenPages.nextDisplaySleep(current: true, event: .didSleep))

        #expect(!AppHiddenPages.nextDisplaySleep(current: true, event: .didWake))
        #expect(!AppHiddenPages.nextDisplaySleep(current: false, event: .didWake))

        // Premature recheck during CoreGraphics lag keeps asleep latched; settled awake clears it.
        #expect(AppHiddenPages.nextDisplaySleep(current: true, event: .recheck(.awake, settled: false)))
        #expect(AppHiddenPages.nextDisplaySleep(current: true, event: .recheck(.unknown, settled: true)))
        #expect(AppHiddenPages.nextDisplaySleep(current: true, event: .recheck(.asleep, settled: true)))
        #expect(!AppHiddenPages.nextDisplaySleep(current: true, event: .recheck(.awake, settled: true)))
        #expect(!AppHiddenPages.nextDisplaySleep(current: false, event: .recheck(.awake, settled: true)))
        #expect(!AppHiddenPages.nextDisplaySleep(current: false, event: .recheck(.asleep, settled: true)))
    }
}
