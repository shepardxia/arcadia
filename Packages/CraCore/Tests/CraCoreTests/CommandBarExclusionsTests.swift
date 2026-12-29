import CraCore
import Foundation
import Testing

struct CommandBarExclusionsTests {
    @Test func matchesHostAndSubdomainsNotLookalikes() {
        let rules = CommandBarExclusions(sites: ["HTTPS://WWW.Example.com/blog"])
        #expect(rules.excludesSite("https://example.com/"))
        #expect(rules.excludesSite("http://www.example.com:8080/a"))
        #expect(rules.excludesSite("https://news.example.com/a"))
        #expect(rules.excludesSite("https://example.com./"))
        #expect(!rules.excludesSite("https://notexample.com/"))
        #expect(!rules.excludesSite("https://example.com.other.net/"))
        #expect(!rules.excludesSite("https://other.net/?q=example.com"))
        #expect(!rules.excludesSite("file:///example.com"))
        #expect(!rules.excludesSite(nil))
    }

    @Test func normalizesDomainsAndRejectsInvalidInput() {
        #expect(CommandBarExclusions.domain(" https://WWW.Example.com/path ") == "example.com")
        #expect(CommandBarExclusions.domain("example.com:443/a") == "example.com")
        #expect(CommandBarExclusions.domain("https://caffè.example/") == "xn--caff-8oa.example")
        #expect(CommandBarExclusions.domain("javascript:alert(1)") == nil)
        #expect(CommandBarExclusions.domain("https://example.com@other.net/") == nil)
        #expect(CommandBarExclusions.domain("https://.example.com/") == nil)
        #expect(CommandBarExclusions.domain("https://foo..example.com/") == nil)
        #expect(CommandBarExclusions.domain("https://-example.com/") == nil)
        #expect(CommandBarExclusions.domain(" ") == nil)
        #expect(CommandBarExclusions.domain("http://127.0.0.1:8080/") == "127.0.0.1")
        #expect(CommandBarExclusions.domain("localhost") == "localhost")
    }

    @Test func subdomainAndLocalHostRulesStayNarrow() {
        let rules = CommandBarExclusions(sites: ["news.example.com", "127.0.0.1", "localhost"])
        #expect(rules.excludesSite("https://www.news.example.com/a"))
        #expect(!rules.excludesSite("https://example.com/a"))
        #expect(!rules.excludesSite("https://mail.example.com/a"))
        #expect(rules.excludesSite("http://127.0.0.1:8080/"))
        #expect(!rules.excludesSite("https://example.127.0.0.1/"))
        #expect(!rules.excludesSite("https://foo.localhost/"))
    }

    @Test("Never Suggest adds a website's host once, and has nothing to add on Cra's own pages")
    func neverSuggestAddsTheSiteOnce() {
        #expect(CommandBarExclusions.adding("https://www.example.com/a?b=c", to: ["other.net"]) == ["other.net", "example.com"])
        #expect(CommandBarExclusions.adding("https://example.com/", to: ["example.com"]) == nil)
        #expect(CommandBarExclusions.adding("https://news.example.com/", to: ["example.com"]) == nil, "its parent hides it already")
        #expect(CommandBarExclusions.adding("https://example.com/", to: ["news.example.com"]) == ["news.example.com", "example.com"])
        for page in ["chrome://settings/", "file:///tmp/a.html", "about:blank", "", nil] {
            #expect(CommandBarExclusions.adding(page, to: []) == nil)
        }
    }

    @Test("Site Controls' More menu has Never Suggest before All Site Settings, on a website only")
    func moreMenuRow() {
        #expect(SiteMoreMenu.groups(offersNeverSuggest: false) == SiteMoreMenu.groups)
        let rows = SiteMoreMenu.groups(offersNeverSuggest: true)
        #expect(rows.last == [.neverSuggest, .allSiteSettings])
        #expect(rows.flatMap { $0 }.filter { $0 != .neverSuggest } == SiteMoreMenu.groups.flatMap { $0 })
        #expect(SiteMoreMenu.Row.neverSuggest.title == "Never Suggest")
    }

    @Test func anExcludedSiteNeverCompletesTheName() {
        let pages = [("https://www.example.com/", 9), ("http://example.com:8080/", 5), ("https://example.org/", 2)]
            .compactMap { TypedCompletion.Page(url: $0.0, typedCount: $0.1) }
        #expect(TypedCompletion.lead(for: "exam", pages: pages)?.url == "https://www.example.com/")
        let rules = CommandBarExclusions(sites: ["example.com"])
        #expect(TypedCompletion.lead(for: "exam", pages: pages, excluding: rules)?.url == "https://example.org/")
        #expect(TypedCompletion.lead(for: "example.c", pages: pages, excluding: rules) == nil)
    }

    @Test func defaultsAndPersistence() throws {
        let decoder = JSONDecoder()
        var settings = try decoder.decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.commandBarExcludedSites.isEmpty)
        #expect(UsageStats.unreportedSettings.contains("commandBarExcludedSites"))
        #expect(!CommandBarExclusions(sites: settings.commandBarExcludedSites).excludesSite("https://example.com"))
        settings.commandBarExcludedSites = ["example.com"]
        let restored = try decoder.decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.commandBarExcludedSites == ["example.com"])
        #expect(CommandBarExclusions(sites: restored.commandBarExcludedSites).excludesSite("https://example.com/new-visit"))
        let damaged = try decoder.decode(AppSettings.self, from: Data(#"{"commandBarExcludedSites":"example.com","commandBarRows":9}"#.utf8))
        #expect(damaged.commandBarExcludedSites.isEmpty && damaged.commandBarRows == 9, "a list that can't be read costs no other setting")
        settings.commandBarExcludedSites.removeAll()
        #expect(!CommandBarExclusions(sites: settings.commandBarExcludedSites).excludesSite("https://example.com"))
    }
}
