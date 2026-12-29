import Foundation

/// The tabs a page on the iPhone may not open (#2989). A tap anywhere on some pages opens an ad in a new tab, which
/// WebKit allows because a tap asked. Lists name those with `$popup` rules, which the Mac checks before it opens a tab
/// (`PopupFilters`); the iPhone does the same where Block Ads is on, with the rules of the added lists and, as Standard
/// does on the Mac (`StandardPopupRules`), EasyList's.
public struct MobilePopups: Sendable {
    public static let none = MobilePopups(rules: [])

    private let filters: PopupFilters

    /// `rules`: the pop-up rules of every list, exceptions among them (`rules(in:)`).
    public init(rules: [String]) {
        filters = PopupFilters(lines: rules)
    }

    /// Whether the page at `opener` may not open a tab at `url`. `options` are its site's; nil while the tab shows the
    /// site without blockers.
    public func stops(_ url: String?, openedBy opener: String?, with options: MobileSiteOptions?) -> Bool {
        guard let url, options?.blockAds == true else { return false }
        return filters.blocks(url: url, opener: opener ?? "")
    }

    /// The pop-up rules among a list's lines. The few lines that can be one, and the `!#if` lines around them, are
    /// picked out first: a big list has a hundred thousand others.
    public static func rules(in text: String) -> [String] {
        let candidates = text.split(whereSeparator: \.isNewline).filter {
            ListPageRules.isCondition($0.utf8) || PopupFilters.mentionsPopup(String($0))
        }
        return DesktopHidingRules.readStandard(candidates.joined(separator: "\n"), address: "", fetched: .distantPast,
                                               youTube: false, popups: true).networkRules
    }

    /// The lists fetched for their pop-up rules alone: none while no site has Block Ads on, and none the person added,
    /// whose pop-up rules count already.
    public static func sources(for settings: MobileSettings, from sources: [String] = StandardPopupRules.sources) -> [String] {
        settings.blocksAdsSomewhere ? sources.filter { !settings.customBlocklists.contains($0) } : []
    }

    /// Where such a list's rules are kept, apart from the copy of the same list a person adds.
    public static func keptFileName(for address: String) -> String {
        String(CustomBlocklist.cacheFileName(for: address).dropLast(".txt".count)) + ".popups.txt"
    }
}

/// A tab a page opened, until it shows a page of its own: many ads open a blank tab, or one at a redirect, and only then
/// go to the ad. Where it goes is checked against the page that opened it, as it was when it did.
public struct MobilePopupOrigin {
    private let opener: String?
    private let options: MobileSiteOptions?

    public init(opener: String?, options: MobileSiteOptions?) {
        self.opener = opener
        self.options = options
    }

    public func mayNotGo(to url: String?, by popups: MobilePopups) -> Bool {
        popups.stops(url, openedBy: opener, with: options)
    }

    /// Whether a tab that committed `url` shows a page: a blank one is still on its way.
    public static func isPage(_ url: String?) -> Bool {
        guard let url, !url.isEmpty else { return false }
        return !url.lowercased().hasPrefix("about:")
    }
}

public extension MobileSettings {
    /// Whether Block Ads is on for all sites or for any one of them.
    var blocksAdsSomewhere: Bool {
        siteDefaults.blockAds || siteOverrides.values.contains { $0.applied(to: siteDefaults).blockAds }
    }
}
