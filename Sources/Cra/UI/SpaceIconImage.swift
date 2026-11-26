import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Draws the Space's icon, including pictures saved by earlier versions of Cra.
@MainActor
enum SpaceIconImage {
    private static let pixels = 96
    private static let cache = NSCache<NSData, NSImage>()

    /// The icon at `points` square, in full colour (never a template, so no tint reaches it).
    static func image(_ data: Data, points: CGFloat) -> NSImage? {
        let key = data as NSData
        let base: NSImage
        if let hit = cache.object(forKey: key) { base = hit } else {
            guard isStoredPicture(data), let made = NSImage(data: data) else { return nil }
            cache.setObject(made, forKey: key)
            base = made
        }
        guard let copy = base.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: points, height: points)
        copy.isTemplate = false
        return copy
    }

    /// Only decode the small PNGs used for stored Space pictures.
    static func isStoredPicture(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        return w > 0 && h > 0 && w <= 4 * pixels && h <= 4 * pixels
    }

    /// A space's icon image: its picture, else its symbol (a template the caller tints). `points` is
    /// the symbol's size; a picture fills its square, so it is drawn a quarter larger, about what an
    /// emoji of that size covers.
    static func glyph(for space: Space, points: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
        if let data = space.iconImage, !data.isEmpty { return image(data, points: (points * 1.25).rounded()) }
        return space.symbol.flatMap { symbol($0, points: points, weight: weight) }
    }

    static func symbol(_ name: String, points: CGFloat, weight: NSFont.Weight = .medium) -> NSImage? {
        IoniconImage.image(for: name, points: points) ?? SidebarSymbols.image(name, size: points, weight: weight)
    }
}
