import AppKit

/// Renders a Space's chosen picture, symbol or emoji beside its name in Space pickers.
@MainActor
enum SpaceMenuIcon {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for space: Space, size: CGFloat = 13) -> NSImage? {
        if let data = space.iconImage, !data.isEmpty {
            return SpaceIconImage.image(data, points: ceil(size * 16 / 13), template: space.tintsIconImage)
        }
        return image(emoji: space.emoji, symbol: space.symbol, size: size)
    }

    /// An emoji drawn in a 16 pt square, or a template SF Symbol (tinted by its view); nil for neither.
    /// A split's icon (#600) uses it too, `size` being the emoji's point size.
    static func image(emoji: String, symbol: String?, size: CGFloat = 13) -> NSImage? {
        if let symbol, !symbol.isEmpty {
            let image = SpaceIconImage.symbol(symbol, points: size)
            image?.isTemplate = true
            return image
        }
        guard !emoji.isEmpty else { return nil }
        let key = "\(emoji)@\(size)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let image = NSImage(emoji: emoji, pointSize: size)
        cache.setObject(image, forKey: key as NSString)
        return image
    }
}
