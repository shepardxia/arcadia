import CraCore
import UIKit

/// The favorites over the tab switcher's cards (`MobileSwitcherFavorites`, Discussion #781): an icon a site, scrolling
/// sideways when they don't fit.
final class SwitcherFavoritesRow: UIScrollView {
    var picked: ((MobileFavorites.Site) -> Void)?
    private var tiles: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        alwaysBounceHorizontal = false
        contentInsetAdjustmentBehavior = .never
        accessibilityIdentifier = "switcher-favorites"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A drag that starts on a tile scrolls the row.
    override func touchesShouldCancel(in view: UIView) -> Bool { true }

    func show(_ sites: [(site: MobileFavorites.Site, icon: UIImage?)]) {
        tiles.forEach { $0.removeFromSuperview() }
        tiles = sites.enumerated().map { index, content in
            let tile = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.picked?(content.site) })
            tile.backgroundColor = Palette.barControlFill
            tile.layer.cornerRadius = MobileSwitcherFavorites.cornerRadius
            tile.layer.cornerCurve = .continuous
            let letter = content.icon == nil ? MobileSwitcherFavorites.letter(for: content.site) : nil
            tile.setTitle(letter, for: .normal)
            tile.setTitleColor(Palette.primaryText, for: .normal)
            tile.titleLabel?.font = .systemFont(ofSize: 20, weight: .semibold)
            let icon = UIImageView(image: letter == nil ? Self.drawn(content.icon) ?? UIImage(systemName: "globe") : nil)
            icon.contentMode = .scaleAspectFit
            icon.tintColor = Palette.primaryText
            let inset = (MobileSwitcherFavorites.tileSide - MobileSwitcherFavorites.iconSide) / 2
            icon.frame = CGRect(x: inset, y: inset, width: MobileSwitcherFavorites.iconSide, height: MobileSwitcherFavorites.iconSide)
            tile.addSubview(icon)
            tile.accessibilityLabel = content.site.title.isEmpty ? content.site.url : content.site.title
            tile.accessibilityIdentifier = "switcher-favorite-\(index)"
            addSubview(tile)
            return tile
        }
        isHidden = tiles.isEmpty
        setNeedsLayout()
    }

    /// A dark colourless mark takes the text's colour, as over the cards.
    private static func drawn(_ icon: UIImage?) -> UIImage? {
        guard let icon, FaviconStore.isMark(icon) else { return icon }
        return icon.withRenderingMode(.alwaysTemplate)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = MobileSwitcherFavorites.tileSide, leading = MobileSwitcherFavorites.leading(count: tiles.count, width: bounds.width)
        for (index, tile) in tiles.enumerated() {
            tile.frame = CGRect(x: leading + CGFloat(index) * (side + MobileSwitcherFavorites.spacing), y: 0, width: side, height: side)
        }
        contentSize = CGSize(width: 2 * leading + MobileSwitcherFavorites.contentWidth(count: tiles.count), height: bounds.height)
    }
}
