import Foundation

/// Settings ▸ Tabs & Links ▸ Views ▸ "Little Window in the space’s color" (Discussion #1806, ikoshura and floydnant; not in Arc,
/// whose Little Arc is the same in every space, #549). Off by default.
///
/// As for dialogs (DialogTint): every colour of Arc's strip, its "Open in" button and menu keeps its luminance and takes
/// the space's hue, so all of it reads as well as on Arc's, and a dark strip stays dark, a light one light (#1178).
extension LittleChromeTones {
    /// The colour a space gives its Little Windows: the accent it was given, else its theme's first colour with a hue.
    public static func color(of theme: SpaceTheme, systemDark: Bool) -> RGB? {
        let shown = theme.resolved(systemDark: systemDark)
        if let accent = shown.accent.flatMap(HexColor.components) { return RGB(accent.r, accent.g, accent.b) }
        return DialogPalette.color(of: shown)
    }

    /// These tones in `color`'s hue; as they are without one. The padlock keeps its orange, and the space's name is in
    /// the space's colour already. No tone is more saturated than the space's colour: Arc's near-white light strip is nearly
    /// fully saturated, which made a muted green space's strip neon.
    public func tinted(by color: RGB?) -> LittleChromeTones {
        guard let color else { return self }
        let shade = Self.shade(color)
        var t = self
        for path in Self.tintedPaths { t[keyPath: path] = shade(self[keyPath: path]) }
        return t
    }

    /// What puts one of Arc's colours in `color`'s hue, for the strip and the rest of the window (LittleFixedTones).
    static func shade(_ color: RGB) -> (RGB) -> RGB {
        let (hue, saturation, _) = ToastTones.hsl(color)
        let share = min(1, DialogPalette.chroma(color) / DialogPalette.fullChroma)
        return { DialogPalette.recoloured($0, hue: hue, share: share, most: saturation) }
    }

    private static var tintedPaths: [WritableKeyPath<LittleChromeTones, RGB>] {
        [\.left, \.right, \.text, \.icon, \.iconHot, \.label, \.button, \.buttonBorder, \.buttonHover, \.badge, \.badgeText,
         \.menuGlyph, \.menuPlaceholder, \.menuTitle]
    }
}
