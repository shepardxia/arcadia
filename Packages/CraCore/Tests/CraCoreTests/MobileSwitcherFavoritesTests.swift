import CoreGraphics
import Foundation
import Testing
@testable import CraCore

/// Favorites over the iPhone's tab switcher (Discussion #781).
struct MobileSwitcherFavoritesTests {
    private static let discussion: Comment = "https://github.com/crabrowser/cra/discussions/781"

    private func favorites(_ urls: String...) -> MobileFavorites {
        var f = MobileFavorites()
        for url in urls { f.toggle(url: url, title: url) }
        return f
    }

    /// Off by default and for a file from before the setting: the tab switcher is Arc Search's.
    @Test func offUntilSwitchedOn() throws {
        #expect(!MobileSettings().favoritesInTabSwitcher, Self.discussion)
        #expect(!(try JSONDecoder().decode(MobileSettings.self, from: Data("{}".utf8))).favoritesInTabSwitcher)
        var on = MobileSettings()
        on.favoritesInTabSwitcher = true
        #expect(try JSONDecoder().decode(MobileSettings.self, from: JSONEncoder().encode(on)).favoritesInTabSwitcher)

        let f = favorites("https://a.example", "https://b.example")
        #expect(MobileSwitcherFavorites.sites(f, isOn: false).isEmpty, Self.discussion)
        #expect(MobileSwitcherFavorites.sites(f, isOn: true) == f.sites, "every favorite, in their own order")
    }

    /// The row stands between the status bar and the cards' titles on every upright iPhone and iPad, touching neither.
    @Test(arguments: [(CGSize(width: 393, height: 852), 59.0), (CGSize(width: 440, height: 956), 62), (CGSize(width: 375, height: 667), 20),
                      (CGSize(width: 1024, height: 1366), 24)])
    func betweenTheStatusBarAndTheTitles(screen: CGSize, safeTop: Double) throws {
        let row = try #require(MobileSwitcherFavorites.frame(in: screen, safeTop: safeTop), Self.discussion)
        let card = MobileTabCarousel.placement(relative: 0, in: screen).frame
        let titles = card.minY - MobileTabCarousel.headerGap - MobileTabCarousel.headerIconSide
        #expect(row.minY >= safeTop + MobileSwitcherFavorites.air - 0.5 && row.maxY <= titles - MobileSwitcherFavorites.air + 0.5)
        #expect(row.height == 44, "a whole finger's target")
        #expect(row.width == screen.width)
    }

    /// A phone on its side has no room over the cards: no row, and the cards stay where they are.
    @Test func noRowWithoutRoom() {
        #expect(MobileSwitcherFavorites.frame(in: CGSize(width: 852, height: 393), safeTop: 0, sideInsets: (59, 59)) == nil, Self.discussion)
    }

    /// In the middle while they fit, from the margin on once they don't.
    @Test func centredUntilTheyScroll() {
        #expect(MobileSwitcherFavorites.contentWidth(count: 0) == 0)
        #expect(MobileSwitcherFavorites.contentWidth(count: 3) == 156)
        #expect(MobileSwitcherFavorites.leading(count: 3, width: 393) == 118.5)
        #expect(MobileSwitcherFavorites.leading(count: 12, width: 393) == MobileSwitcherFavorites.sideMargin)
    }

    /// A site without an icon shows a letter of its own, not the globe every other one would.
    @Test func aSiteWithoutAnIconShowsItsLetter() {
        func letter(_ title: String, _ url: String = "https://www.example.com/") -> String? {
            MobileSwitcherFavorites.letter(for: MobileFavorites.Site(url: url, title: title))
        }
        #expect(letter("weather") == "W", Self.discussion)
        #expect(letter("(3) Inbox") == "3")
        #expect(letter("") == "E", "the host, without www.")
        #expect(letter("", "about:blank") == nil)
    }

    /// A tap goes to the site's open tab, the page on screen first, else the one picked last; never to a private one.
    @Test func aTapGoesToTheOpenTab() {
        let site = MobileFavorites.Site(url: "https://a.example", title: "A")
        let now = Date(timeIntervalSince1970: 1_000_000)
        func tab(_ url: String, picked: TimeInterval, incognito: Bool = false) -> MobileTab {
            var t = MobileTab(url: url, lastActive: now, isIncognito: incognito)
            t.lastPicked = now.addingTimeInterval(picked)
            return t
        }
        let older = tab("https://www.a.example/", picked: 0), newer = tab("https://a.example/", picked: 60)
        let secret = tab("https://a.example/", picked: 120, incognito: true), other = tab("https://b.example/", picked: 90)
        var document = MobileTabsDocument()
        document.tabs = [older, newer, secret, other]
        document.selected = other.id
        #expect(MobileSwitcherFavorites.openTab(for: site, in: document)?.id == newer.id, Self.discussion)
        document.selected = older.id
        #expect(MobileSwitcherFavorites.openTab(for: site, in: document)?.id == older.id, "the page on screen grows back")
        document.tabs = [secret, other]
        #expect(MobileSwitcherFavorites.openTab(for: site, in: document) == nil, "private tabs aren't given away")
    }
}
