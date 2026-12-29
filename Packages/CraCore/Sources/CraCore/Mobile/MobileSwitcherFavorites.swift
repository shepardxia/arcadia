import CoreGraphics
import Foundation

/// App Settings ▸ Favorites in Tab Switcher (Discussion #781, not in Arc Search, which shows favorites only under the empty
/// search field): the sites kept with "Favorite in App" as a row of icons over the tab switcher's cards. Off until switched
/// on.
public enum MobileSwitcherFavorites {
    /// A site's tile, which is what a finger hits, and the icon in it.
    public static let tileSide: CGFloat = 44
    public static let iconSide: CGFloat = 24
    public static let cornerRadius: CGFloat = 12
    public static let spacing: CGFloat = 12
    /// The row's ends stop this far from the screen's edges while it doesn't scroll.
    public static let sideMargin: CGFloat = 18
    /// The least air between the row and the status bar over it and the cards' titles under it.
    public static let air: CGFloat = 4

    /// The sites the row shows: none with the setting off.
    public static func sites(_ favorites: MobileFavorites, isOn: Bool) -> [MobileFavorites.Site] { isOn ? favorites.sites : [] }

    /// Where the row goes: in the middle of the strip between the status bar and the cards' titles, across the width inside
    /// the side insets. Nil where the strip can't hold it (a phone on its side): the cards keep their place, as without it.
    public static func frame(in screen: CGSize, safeTop: CGFloat, sideInsets: (left: CGFloat, right: CGFloat) = (0, 0),
                             page: CGSize? = nil) -> CGRect? {
        let card = MobileTabCarousel.placement(relative: 0, in: screen, sideInsets: sideInsets, page: page).frame
        let titles = card.minY - MobileTabCarousel.headerGap - MobileTabCarousel.headerIconSide
        guard titles - safeTop >= tileSide + 2 * air else { return nil }
        return CGRect(x: sideInsets.left, y: ((safeTop + titles - tileSide) / 2).rounded(),
                      width: screen.width - sideInsets.left - sideInsets.right, height: tileSide)
    }

    /// How wide `count` tiles are, side by side.
    public static func contentWidth(count: Int) -> CGFloat {
        count > 0 ? CGFloat(count) * tileSide + CGFloat(count - 1) * spacing : 0
    }

    /// The room left of the first tile in a row `width` wide: the tiles stand in the middle while they fit, else they start
    /// at the margin and the row scrolls.
    public static func leading(count: Int, width: CGFloat) -> CGFloat {
        max(sideMargin, (width - contentWidth(count: count)) / 2)
    }

    /// What a tile shows for a site without an icon: the first letter or digit of its title, else of its address's host; nil
    /// when neither has one. A row of the same globe wouldn't tell the sites apart, and the row has no titles.
    public static func letter(for site: MobileFavorites.Site) -> String? {
        let host = URL(string: site.url)?.host.map(MobileSettings.siteKey) ?? ""
        return (site.title + host).first { $0.isLetter || $0.isNumber }.map { L10n.uppercased(String($0)) }
    }

    /// The open tab a tap goes to, or nil to open the site in a new one: the page on screen too, whose card grows back,
    /// where the search drawer opens a second one (`tabToSwitchTo(forPinned:incognito:)`). Never a private tab.
    public static func openTab(for site: MobileFavorites.Site, in document: MobileTabsDocument) -> MobileTab? {
        let page = MobileSuggestions.pageKey(site.url)
        let showing = document.tabs.filter { !$0.isIncognito && MobileSuggestions.pageKey($0.url) == page }
        return showing.first { $0.id == document.selected } ?? showing.max { $0.lastPicked < $1.lastPicked }
    }
}
