import Foundation

/// The pages Arc pins in the expanded Arc Basics folder after setup.
public enum ArcBasicsPage: String, CaseIterable, Sendable {
    case guide = "https://arc.net/welcome-to-arc"
    case resources = "https://resources.arc.net/"
    case importHelp = "https://resources.arc.net/hc/en-us/articles/19335089616791-Import-Bookmarks-Logins-History-Extensions-from-Your-Previous-Browser"
    case videos = "https://www.youtube.com/@TheBrowserCompany/videos"
    case newsletter = "https://browsercompany.substack.com/archive"
    case social = "https://twitter.com/arcinternet"

    public var title: String {
        switch self {
        case .guide: "Getting Started"
        case .resources: "Arc Resources"
        case .importHelp: "Import Logins & Bookmarks"
        case .videos: "The Browser Company"
        case .newsletter: "Keeping Tabs"
        case .social: "Arc"
        }
    }

    public var artwork: String? {
        switch self {
        case .guide: "GettingStartedFavicon"
        case .resources: "ResourcesFavicon"
        case .importHelp: "ImportFavicon"
        case .videos: "YouTubeFavicon"
        case .newsletter: "SubstackFavicon"
        case .social: nil
        }
    }

    /// A host-scoped cache key keeps the two resources.arc.net images distinct and still
    /// lets a build without the catalog fall back to the site's downloaded icon.
    private static let keys: [Self: String] = Dictionary(uniqueKeysWithValues: allCases.compactMap { page in
        guard let host = FaviconKey.key(for: page.rawValue) else { return nil }
        return (page, host + "#" + (page.artwork ?? "ArcSocialEmoji"))
    })
    public static let pagesByIconKey = Dictionary(uniqueKeysWithValues: keys.map { ($0.value, $0.key) })

    static func initialIcon(for url: String, stored: String?) -> String? {
        let page = url == "about:arc101" ? Self.guide : Self(rawValue: url)
        guard let page, let key = keys[page], stored == nil || stored == FaviconKey.siteKey(of: key) else { return stored }
        return key
    }
}
