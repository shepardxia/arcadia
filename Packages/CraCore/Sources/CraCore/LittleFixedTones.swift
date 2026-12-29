import Foundation

/// The Little Window's colours that Arc keeps the same in every space: its hover tips, its toast, ⌥⌘N's dark card and the
/// highlighted row of the dark Extensions menu. With "Little Window in the space’s color" on they take the space's hue as
/// the strip does (`LittleChromeTones.tinted`): before, they stayed navy and purple beside a tinted strip (#3059).
public struct LittleFixedTones: Equatable, Sendable {
    // Hover tips (measured): navy pill, lavender-white text, pale key caps with blue glyphs.
    public var tip = rgb(10, 13, 75)
    public var tipText = rgb(222, 223, 253)
    public var tipBorder = rgb(34, 37, 93)
    public var tipCap = rgb(211, 212, 253)
    public var tipCapGlyph = rgb(40, 46, 252)
    /// Arc's toast in a Little Arc ("Copied Current URL", 1.171, 3 Nov 2026, sRGB): deeper than the
    /// default dark theme's in a browser window, the same in every space.
    /// Not measured on Arc 1.177's toast (#1531): kept as a gradient of its own over no fill.
    public var toastTop = rgb(41, 18, 77)
    public var toastBottom = rgb(33, 16, 61)
    public var toastEdge = rgb(33, 14, 66)
    /// ⌥⌘N's card (Arc 1.172.1, 10 Nov 2026, 2x captures attached to #337): the bar #14141C to #17141B
    /// with a #4B4A50 hairline round it, the divider #2C2B32, the ✕ a #28262D tile with a #9C9A9E glyph.
    /// Below a bar that shrank to its rows the window shows dark navy at the top left (about #0D0B1B)
    /// running to plum at the bottom right (about #1C0A20), with grain that isn't drawn here.
    public var cardBar = rgb(0x15, 0x14, 0x1C)
    public var cardBarBorder = rgb(0x4B, 0x4A, 0x50)
    public var cardDivider = rgb(0x2C, 0x2B, 0x32)
    public var cardClose = rgb(0x28, 0x26, 0x2D)
    public var cardCloseGlyph = rgb(0x9C, 0x9A, 0x9E)
    public var cardTopLeft = rgb(0x0D, 0x0B, 0x1B)
    public var cardBottomRight = rgb(0x1C, 0x0A, 0x20)
    public var menuHighlight = LittleExtensionsMenu.darkHighlight

    /// Arc's.
    public static let arc = LittleFixedTones()

    /// These in `color`'s hue (`LittleChromeTones.color(of:systemDark:)`), each as light as it was; as they are without one.
    public func tinted(by color: RGB?) -> LittleFixedTones {
        guard let color else { return self }
        let shade = LittleChromeTones.shade(color)
        var t = self
        for path in Self.paths { t[keyPath: path] = shade(self[keyPath: path]) }
        return t
    }

    static var paths: [WritableKeyPath<LittleFixedTones, RGB>] {
        [\.tip, \.tipText, \.tipBorder, \.tipCap, \.tipCapGlyph, \.toastTop, \.toastBottom, \.toastEdge, \.cardBar, \.cardBarBorder,
         \.cardDivider, \.cardClose, \.cardCloseGlyph, \.cardTopLeft, \.cardBottomRight, \.menuHighlight]
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> RGB { RGB(r / 255, g / 255, b / 255) }
}
