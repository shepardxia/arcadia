import CraCore
import Testing

/// What Chromium installed from an "External Extensions" descriptor is the person's extension, and listed.
struct ExternalInstallsTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/3080"))
    func theStoreHasWhatItServedForADescriptor() {
        let cases: [(entry: [String: Any]?, fromStore: Bool, why: String)] = [
            (["location": 6, "from_webstore": true], true, "the store's update URL"),
            (["location": 2, "from_webstore": true], true, "a .crx of a store extension"),
            (["location": 6, "from_webstore": false], false, "its maker's own update URL"),
            (["location": 2], false, "a .crx from elsewhere"),
            (["location": 1, "from_webstore": true], false, "the profile's own store install (WebStoreInstalls)"),
            (["location": 5, "from_webstore": true], false, "a component extension"),
            (["location": 10, "from_webstore": true], false, "a component extension Chromium fetched"),
            (["location": 8, "from_webstore": true], false, "a copy Cra loads from Extensions/"),
            (["from_webstore": true], false, "no location"),
            (nil, false, "not installed"),
        ]
        for c in cases {
            #expect(ExternalInstalls.isFromWebStore(settings: c.entry) == c.fromStore, "\(c.why)")
        }
    }
}
