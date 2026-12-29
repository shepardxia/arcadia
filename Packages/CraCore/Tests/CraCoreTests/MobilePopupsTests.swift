@testable import CraCore
import Foundation
import Testing

/// The iPhone doesn't open the ad tabs a page asks for (#2989). `BlockingTests` opens them in the app.
@Suite struct MobilePopupsTests {
    private let page = "https://streams.example/watch"
    private let ad = "https://cdn.popads.example/serve"
    private let popups = MobilePopups(rules: ["||popads.example^$popup", "@@||popads.example/ok^$popup"])

    @Test(.bug("https://github.com/crabrowser/cra/issues/2989"))
    func aListedTabIsStoppedWhereBlockAdsIsOn() {
        var options = MobileSiteOptions()
        #expect(popups.stops(ad, openedBy: page, with: options))
        #expect(!popups.stops("https://popads.example/ok", openedBy: page, with: options))
        #expect(!popups.stops("https://accounts.example/sign-in", openedBy: page, with: options))
        #expect(!popups.stops("about:blank", openedBy: page, with: options))
        #expect(!popups.stops(nil, openedBy: page, with: options))
        // A page with no address of its own, such as a blank tab that opens another.
        #expect(popups.stops(ad, openedBy: nil, with: options))
        #expect(!MobilePopups.none.stops(ad, openedBy: page, with: options))
        // Only Block Ads counts, and "Reload without ad blockers" has no options at all.
        options.blockTrackers = false
        #expect(popups.stops(ad, openedBy: page, with: options))
        options.blockAds = false
        #expect(!popups.stops(ad, openedBy: page, with: options))
        #expect(!popups.stops(ad, openedBy: page, with: nil))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2989"))
    func aTabThatOpensBlankIsCheckedWhereItGoes() {
        let origin = MobilePopupOrigin(opener: page, options: MobileSiteOptions())
        #expect(!origin.mayNotGo(to: "about:blank", by: popups))
        #expect(!origin.mayNotGo(to: "https://streams.example/go", by: popups))
        #expect(origin.mayNotGo(to: ad, by: popups))
        #expect(!MobilePopupOrigin(opener: page, options: nil).mayNotGo(to: ad, by: popups))
        // Until it shows a page: from then on it is a tab like any other.
        #expect(!MobilePopupOrigin.isPage(nil))
        #expect(!MobilePopupOrigin.isPage(""))
        #expect(!MobilePopupOrigin.isPage("about:blank"))
        #expect(MobilePopupOrigin.isPage("https://accounts.example/sign-in"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2989"))
    func anAddedListsPopupRulesAreFound() {
        let text = """
        ! Title: Mixed
        ||ads.example^
        ||popads.example^$popup
          /afu.php?zoneid=$POPUP,third-party
        example.com##.popup
        !#if env_chromium
        ||read.example^$popup
        !#else
        ||unread.example^$popup
        !#endif
        ||gone.example^$popup,badfilter
        @@||popads.example/ok^$popup
        """
        #expect(MobilePopups.rules(in: text) == [
            "||popads.example^$popup", "/afu.php?zoneid=$POPUP,third-party", "||read.example^$popup",
            "||gone.example^$popup,badfilter", "@@||popads.example/ok^$popup",
        ])
        #expect(MobilePopups.rules(in: text.replacingOccurrences(of: "\n", with: "\r\n")).count == 5)
        #expect(MobilePopups.rules(in: "0.0.0.0 popup.example\n").isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2989"))
    func easyListsPopupRulesComeWithBlockAds() {
        let easyList = "https://easylist.to/easylist/easylist.txt"
        var settings = MobileSettings()
        #expect(MobilePopups.sources(for: settings) == [easyList])
        // Added by the person: its pop-up rules count from there.
        settings.customBlocklists = [easyList]
        #expect(MobilePopups.sources(for: settings).isEmpty)
        settings.customBlocklists = ["https://lists.example/more.txt"]
        settings.siteDefaults.blockAds = false
        #expect(MobilePopups.sources(for: settings).isEmpty)
        // On for one site alone.
        settings.setOptions(MobileSiteOptions(), for: "streams.example")
        #expect(MobilePopups.sources(for: settings) == [easyList])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2989"))
    func theKeptRulesDontTakeAnAddedListsFile() {
        let address = StandardPopupRules.sources[0]
        let name = MobilePopups.keptFileName(for: address)
        #expect(name.hasSuffix(".popups.txt"))
        #expect(name != CustomBlocklist.cacheFileName(for: address))
        #expect(name != CachedBlocklistRules.fileName(for: address))
    }
}
