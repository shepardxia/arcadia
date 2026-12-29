@testable import CraCore
import Foundation
import Testing

struct EasyListCookieTests {
    private let address = "https://secure.fanboy.co.nz/fanboy-cookiemonster.txt"
    private let directive = "!#include easylist_cookie_specific_uBO.txt"

    @Test func insertsCompanionAtTheDirectiveAndKeepsTheSubscription() throws {
        let entry = try #require(DesktopFilterList.catalog.first { $0.address == address })
        let main = "! Title: Notices\r\n##.before\r\n  \(directive)  \r\n##.after"
        let include = try #require(EasyListCookieSupplement(address: entry.address, text: main))
        #expect(include.url.absoluteString == "https://secure.fanboy.co.nz/easylist_cookie_specific_uBO.txt")
        let combined = try #require(include.inserting("##.js-consent.consent\nreader.example#@#.before"))
        let list = DesktopHidingRules.read(combined, address: address, fetched: .distantPast)
        #expect(list.hidingRules == ["##.before", "##.js-consent.consent", "reader.example#@#.before", "##.after"])
        #expect(list.title == "Notices")
        #expect(!Scriptlets.isTrusted(source: list.url))
        let saved = try #require(CachedBlocklist(text: list.text))
        #expect(saved.hidingRules == list.hidingRules)
        #expect(saved.url == address && saved.hasNetworkSource)
    }

    @Test func onlyTheCatalogsActiveCompanionCanTriggerADownload() {
        for url in ["", "file:///tmp/example.txt", "https://other.example/list.txt", address + "?other"] {
            #expect(EasyListCookieSupplement(address: url, text: directive) == nil)
        }
        for text in ["##.notice", "! \(directive)", "\(directive).bak", "!#include https://other.example/a.txt",
                     "!#include ../easylist_cookie_specific_uBO.txt", "!#if ext_abp\n\(directive)\n!#endif"] {
            #expect(EasyListCookieSupplement(address: address, text: text) == nil)
        }
    }

    @Test func rejectsAnEmptyOrUnusableCompanion() throws {
        let include = try #require(EasyListCookieSupplement(address: address, text: directive))
        for text in ["", "! no rules", "<html>unavailable</html>", directive, "!#if ext_abp\n##.banner\n!#endif"] {
            #expect(include.inserting(text) == nil)
        }
    }

    @Test func refreshesOnlyTheOldCookieCopyAndKeepsItsRulesWhileOffline() throws {
        let legacy = """
        # url: \(address)
        # fetched: 2026-12-29T10:00:00Z
        # network-format: 5
        # hide: ##.before
        """
        let old = try #require(CachedBlocklist(text: legacy))
        #expect(!old.hasNetworkSource)
        #expect(old.hidingRules == ["##.before"])
        let other = legacy.replacingOccurrences(of: address, with: "https://example.org/other.txt")
        #expect(CachedBlocklist(text: other)?.hasNetworkSource == true)
    }
}
