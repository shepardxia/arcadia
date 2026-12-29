@testable import CraCore
import Foundation
import Testing

struct DesktopPageRulesTests {
    private let host = "reader.example"
    private let style = "reader.example##article:has-text(Promo):style(opacity:0)"
    private let trusted = "reader.example##+js(trusted-rpfr, before, after, resource)"

    @Test func aKeptSelectionRetainsEachSourcesTrustAndExceptions() throws {
        let list = CachedBlocklist(url: "https://lists.example/extra", fetched: .distantPast,
                                   hidingRules: [style, trusted, "##.banner", "reader.example##+js(set, saved, true)"],
                                   networkRules: ["||old.example^$popup", "||disabled.example^$popup", "/ordinary.js$script"])
        let mine = CachedBlocklist(url: "", fetched: .distantPast, hidingRules: ["reader.example#@#.banner", "reader.example##div:has-text(Offer)"],
                                   networkRules: ["||disabled.example^$popup,badfilter"])
        let rules = DesktopPageRules(adRegions: [], youTube: [], standardPopups: [], lists: [list], personal: mine)
        let encoded = try JSONEncoder().encode(rules)
        let restored = try JSONDecoder().decode(DesktopPageRules.self, from: encoded).compile()
        #expect(!String(decoding: encoded, as: UTF8.self).contains("ordinary.js"))
        #expect(restored.hiding.css(host: host).isEmpty)
        #expect(restored.hiding.css(host: "other.example").contains(".banner"))
        #expect(restored.scriptlets.calls(for: host) == [["set-constant", "saved", "true"]])
        #expect(restored.procedural.selectors(for: host) == ["div:has-text(Offer)"])
        #expect(restored.popups.blocks(url: "https://old.example/", opener: "https://reader.example/"))
        #expect(!restored.popups.blocks(url: "https://disabled.example/", opener: "https://reader.example/"))
    }

    @Test func builtInAndPersonalRulesStaySeparate() throws {
        let yt = CachedBlocklist(url: DesktopFilterList.ublockFiltersAddress, fetched: .distantPast,
                                 hidingRules: ["youtube.com##+js(json-prune, adSlots)", "other.example##.unrelated"])
        let mine = CachedBlocklist(url: "", fetched: .distantPast, hidingRules: [trusted, style])
        let rules = DesktopPageRules(adRegions: ["##.slot"], youTube: [yt], standardPopups: ["||pop.example^$popup"],
                                     lists: [], personal: mine)
        let current = try JSONDecoder().decode(DesktopPageRules.self, from: JSONEncoder().encode(rules)).compile()
        #expect(current.builtInCounts.0 == 1)
        #expect(current.addedCounts.0 == 1 && current.addedCounts.1 == 1)
        #expect(current.procedural.selectors(for: host).count == 1)
        #expect(current.scriptlets.calls(for: host).first?.first == "trusted-replace-fetch-response")
        #expect(current.popups.blocks(url: "https://pop.example/", opener: "https://reader.example/"))
        #expect(!current.hiding.css(host: "other.example").contains("unrelated"))
        let fallback = DesktopPageRules(adRegions: ["##.slot"], youTube: [yt], standardPopups: [], lists: [], personal: nil).compile()
        #expect(fallback.hiding.css(host: host).contains(".slot"))
        #expect(fallback.scriptlets.calls(for: host).isEmpty)
        #expect(fallback.procedural.selectors(for: host).isEmpty)
    }

    @Test func oldSnapshotsCannotGrantTrustToUnknownSources() {
        let old = DesktopPageRules(legacyHiding: [trusted, style, "##.banner", "reader.example##+js(set, saved, true)"]).compile()
        #expect(old.hiding.css(host: host).contains(".banner"))
        #expect(old.scriptlets.calls(for: host) == [["set-constant", "saved", "true"]])
        #expect(old.procedural.selectors(for: host).isEmpty)
        #expect(old.popups.isEmpty)
    }
}
