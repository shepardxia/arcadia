import Foundation

/// Settings ▸ Design ▸ Command Bar ▸ "Dialogs in the space’s color" (Discussion #1571, ikoshura; not in Arc, whose sheets are
/// always navy and purple). Off by default.
///
/// Every colour of Arc's sheet keeps its luminance and takes the space's hue, so what is written on the card and on its
/// buttons reads exactly as well as on Arc's: contrast depends on luminance alone. A grey space gives a grey sheet. The
/// red Delete stays red, white stays white.
extension DialogPalette {
    /// The colour a space's dialogs take: its theme's first colour that has a hue, so a gradient of a grey and a colour
    /// takes the colour; the first one when all are grey, nil for a theme with none.
    public static func color(of theme: SpaceTheme) -> RGB? {
        let colors = theme.colors.compactMap(HexColor.components).map { RGB($0.r, $0.g, $0.b) }
        return colors.first { chroma($0) >= fullChroma / 2 } ?? colors.first
    }

    /// Arc's sheet in `color`'s hue; as it is without one (the setting off, no space to take it from).
    public func tinted(by color: RGB?) -> DialogPalette {
        guard let color else { return self }
        var p = self
        p.tint = color
        for path in Self.tintedPaths { p[keyPath: path] = p.shade(self[keyPath: path]) }
        p.secondaryLip = secondaryLip.map(p.shade)
        return p
    }

    /// One of Arc's colours that the palette doesn't name, on this sheet: `c` itself unless the sheet is tinted.
    public func shade(_ c: RGB) -> RGB {
        guard let tint else { return c }
        return Self.recoloured(c, hue: ToastTones.hsl(tint).h, share: min(1, Self.chroma(tint) / Self.fullChroma))
    }

    /// Every colour but the red Delete's.
    private static var tintedPaths: [WritableKeyPath<DialogPalette, RGB>] {
        [\.card, \.title, \.body, \.label, \.labelDisabled, \.secondaryFill, \.secondaryEdge, \.secondaryBadge, \.secondaryKey,
         \.secondaryKeyDisabled, \.accentFill, \.accentEdge, \.accentBadge, \.accentLip, \.fieldFill, \.fieldEdge, \.fieldText,
         \.checkboxFill, \.checkboxLabel, \.arrow, \.listFill]
    }

    /// How far apart a colour's strongest and weakest channels are for it to count as fully coloured: a pastel does, a
    /// near-white, a grey and a near-black only in part.
    static let fullChroma = 0.12

    static func chroma(_ c: RGB) -> Double { max(c.r, c.g, c.b) - min(c.r, c.g, c.b) }

    /// `c` at another hue with `share` of its saturation, `most` at the most, its HSL lightness moved until its luminance
    /// is `c`'s again.
    static func recoloured(_ c: RGB, hue: Double, share: Double, most: Double = 1) -> RGB {
        let saturation = min(ToastTones.hsl(c).s, most) * share, wanted = luminance(c)
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if luminance(ToastTones.rgb(h: hue, s: saturation, l: middle)) < wanted { low = middle } else { high = middle }
        }
        return ToastTones.rgb(h: hue, s: saturation, l: (low + high) / 2)
    }

    static func luminance(_ c: RGB) -> Double { AskOnPageTone.luminance((c.r, c.g, c.b)) }
}
