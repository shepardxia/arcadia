import CraCore
import Testing

@Suite("Key window mismatch")
struct KeyWindowMismatchTests {
    @Test("The app's key window that says it isn't key is told so", .bug("https://github.com/crabrowser/cra/issues/2585"))
    func tellsTheAppsKeyWindow() {
        let told = KeyWindowMismatch.tellsWindow(appActive: true, isAppsKeyWindow: true, saysItIsKey: false)
        #expect(told)
    }

    @Test("Every other window is left alone", .bug("https://github.com/crabrowser/cra/issues/2585"),
          arguments: [(true, true, true), (true, false, false), (false, true, false), (false, false, false)])
    func leavesOthers(appActive: Bool, isAppsKeyWindow: Bool, saysItIsKey: Bool) {
        let told = KeyWindowMismatch.tellsWindow(appActive: appActive, isAppsKeyWindow: isAppsKeyWindow, saysItIsKey: saysItIsKey)
        #expect(!told)
    }
}

@Suite("Key news before Cra is in front")
struct EarlyKeyNewsTests {
    @Test("A window told too early is told once more when Cra is in front", .bug("https://github.com/crabrowser/cra/issues/3060"))
    func toldOnceMore() {
        var news = EarlyKeyNews()
        news.told(saysItIsKey: false)
        let tooSoon = news.tellsAgain(appActive: false, saysItIsKey: false)
        let notYetKey = news.tellsAgain(appActive: true, saysItIsKey: false)
        let again = news.tellsAgain(appActive: true, saysItIsKey: true)
        let twice = news.tellsAgain(appActive: true, saysItIsKey: true)
        #expect(!tooSoon && !notYetKey)
        #expect(again)
        #expect(!twice, "once is enough")
    }

    @Test("Told in time, told again by AppKit, or no longer key: nothing to say", .bug("https://github.com/crabrowser/cra/issues/3060"))
    func nothingToSay() {
        var inTime = EarlyKeyNews()
        inTime.told(saysItIsKey: true)
        var byAppKit = EarlyKeyNews()
        byAppKit.told(saysItIsKey: false)
        byAppKit.told(saysItIsKey: true)
        var lost = EarlyKeyNews()
        lost.told(saysItIsKey: false)
        lost.lostKey()
        let said = [inTime.tellsAgain(appActive: true, saysItIsKey: true), byAppKit.tellsAgain(appActive: true, saysItIsKey: true),
                    lost.tellsAgain(appActive: true, saysItIsKey: true)]
        #expect(said == [false, false, false])
    }
}
