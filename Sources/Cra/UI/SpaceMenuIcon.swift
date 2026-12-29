import AppKit

/// Renders a Space's chosen picture, symbol or emoji beside its name in Space pickers.
@MainActor
enum SpaceMenuIcon {
    private static let cache = NSCache<NSString, NSImage>()
    /// A split's pictures by size: the same image each time, so a row or a tile that shows one isn't seen as changed.
    private static var pictures: [CGFloat: NSCache<NSData, NSImage>] = [:]

    /// A split's icon (#600): its emoji, symbol or picture; nil for none.
    static func image(for icon: SpaceIcon, size: CGFloat = 13) -> NSImage? {
        guard case .image(let data) = icon else { return image(emoji: icon.emoji, symbol: icon.symbol, size: size) }
        let cache = pictures[size] ?? NSCache()
        pictures[size] = cache
        if let hit = cache.object(forKey: data as NSData) { return hit }
        guard let image = SpaceIconImage.picture(data, points: ceil(size * 16 / 13)) else { return nil }
        cache.setObject(image, forKey: data as NSData)
        return image
    }

    static func image(for space: Space, size: CGFloat = 13) -> NSImage? {
        if let data = space.iconImage, !data.isEmpty {
            return SpaceIconImage.menuPicture(data, points: ceil(size * 16 / 13))
        }
        return image(emoji: space.emoji, symbol: space.symbol, size: size)
    }

    /// An emoji drawn in a 16 pt square, or a template SF Symbol (tinted by its view); nil for neither.
    /// `size` is the emoji's point size.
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
