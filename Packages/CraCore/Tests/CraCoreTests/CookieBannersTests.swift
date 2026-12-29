import CraCore
import Testing

/// Arc's "Block Cookie Banners": the consent managers' containers are hidden, nothing else.
struct CookieBannersTests {
    @Test(arguments: ["#onetrust-banner-sdk", "#CybotCookiebotDialog", "#didomi-host", ".qc-cmp2-container", "#usercentrics-root"])
    func hidesTheBigConsentManagers(selector: String) {
        #expect(CookieBanners.css.contains(selector))
    }

    @Test func givesClicksBackWithScrolling() {
        // A lock class can take the pointer too (Didomi's popup sets pointer-events: none on the body):
        // with the banner hidden, the page must still take clicks.
        let unlock = CookieBanners.css.components(separatedBy: "body.didomi-popup-open").dropFirst().first ?? ""
        let rule = unlock.prefix { $0 != "}" }
        #expect(rule.contains("overflow: auto !important"))
        #expect(rule.contains("pointer-events: auto !important"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2292"))
    func leavesABannerInsideAModalDialog() {
        // Cookiebot's Overlay layout puts its banner and underlay in a transparent dialog opened with
        // showModal(), and opens it again whenever it closes. Hidden, the banner left that empty dialog
        // over the page, so nothing took a click: the prompt has to stay.
        let hide = CookieBanners.css.prefix { $0 != "{" }
        #expect(hide.hasPrefix(":is(#onetrust-banner-sdk, "))
        #expect(hide.trimmingCharacters(in: .whitespaces).hasSuffix("):not(dialog:modal *)"))
        for s in CookieBanners.selectors { #expect(hide.contains(s)) }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2998"),
          arguments: ["html.sp-message-open", "body.didomi-popup-open", "body.cmplz-blocked-content", "body.cky-modal-open",
                      "body.onetrust-consent-sdk-open"])
    func unlockingBeatsTheManagersOwnLaterRule(lock: String) {
        // On the iPhone the stylesheet is the page's own, added first. Didomi adds `body.didomi-popup-open { overflow:
        // hidden !important }` later (cinema-arvor.fr): at equal specificity the later rule wins, and the page stays
        // locked. Each unlocking selector also names the root, which outweighs the manager's own.
        let unlock = CookieBanners.css.components(separatedBy: "visibility: hidden !important; }").last?.prefix { $0 != "{" } ?? ""
        let selector = unlock.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.contains(lock) }
        #expect(selector == (lock.hasPrefix("html") ? lock + ":root" : ":root " + lock))
    }

    @Test func hidesOnlyIdsClassesAndAttributes() {
        // No bare element selectors: they would hide parts of every page.
        for s in CookieBanners.selectors {
            #expect(s.hasPrefix("#") || s.hasPrefix(".") || s.hasPrefix("["), "\(s)")
        }
    }
}
