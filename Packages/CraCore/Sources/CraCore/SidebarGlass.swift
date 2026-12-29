import Foundation

/// Settings ▸ Tabs ▸ "Translucent sidebar" (not in Arc, Ideas #366): the sidebar, and the window's
/// ground around the pages, become a thin glass over what is behind the window, and the floating
/// sidebar a glass over the page it covers.
///
/// Arc draws a preset or imported theme opaque and a one-colour theme at `SpaceTheme.solidAlpha` over
/// its grey material, which passes about half of the desktop. The glass keeps the space's colours
/// but thinner, for every kind of theme, over a darker blur on a space set to Dark (a paler one on
/// Light, Auto as macOS shows; isDark), so the desktop shows through without the grey cast. A window
/// that isn't in front goes flat, as every other Cra sidebar does and as the glass does with Reduce
/// transparency (#2132: it had stayed glass, so an inactive window looked like the active one).
public enum SidebarGlass {
    /// The space colours' opacity over the glass: Arc's one-colour curve (SpaceTheme.solidAlpha) at
    /// 60 %, so a theme's intensity still reads as thicker or thinner glass: 0.11 to 0.44, and 0.37
    /// to 0.41 for the presets.
    public static func alpha(intensity: Double) -> Double { 0.6 * SpaceTheme.solidAlpha(intensity: intensity) }

    /// How much of a three-colour theme's drawing to keep `t` of the way down the window (0 top, 1 bottom), so the two
    /// layers together cover `alpha` of the glass there too. SpaceGradient.overlayLayerOpacity gives the third colour its
    /// share over Arc's material by covering more of it toward the bottom: over the glass's thin colours that came to
    /// 90 %, so dark glass was a pale sidebar with white text on it (GitHub #2979). 1 without a third colour.
    public static func overlayThinning(at t: Double, alpha: Double) -> Double {
        1 - SpaceGradient.overlayOpacity(at: t) * (1 - max(0, min(1, alpha)))
    }

    /// The mask over a sidebar's colours, from the window's top (location 0) to its bottom (1), or nil for none: the
    /// third colour's `thinning` in even steps (overlayThinning, mixed between two spaces on a swipe; empty for none)
    /// times the fade of a page's colour to `fadeBottom` (PageTint.glassFade).
    public static func mask(height: Double, fadeBottom: Double?, thinning: [Double]) -> [(location: Double, alpha: Double)]? {
        let thins = thinning.count > 1 && thinning.contains { $0 < 0.999 }
        guard thins || fadeBottom != nil else { return nil }
        let fade = fadeBottom.map { PageTint.glassFade(height: height, bottom: $0) }
        guard thins else { return fade }
        let steps = thinning.enumerated().map { (location: Double($0.offset) / Double(thinning.count - 1), alpha: $0.element) }
        guard let fade else { return steps }
        return Set(steps.map(\.location) + fade.map(\.location)).sorted().map { at in
            (at, value(of: steps, at: at) * value(of: fade, at: at))
        }
    }

    /// Between two stops, a straight line, as a gradient layer draws them.
    private static func value(of stops: [(location: Double, alpha: Double)], at t: Double) -> Double {
        guard let hi = stops.firstIndex(where: { $0.location >= t }) else { return stops.last?.alpha ?? 1 }
        guard hi > 0 else { return stops[0].alpha }
        let a = stops[hi - 1], b = stops[hi], d = b.location - a.location
        return d > 0 ? a.alpha + (b.alpha - a.alpha) * (t - a.location) / d : b.alpha
    }

    /// Under a dark theme: the blur behind dimmed 68 % toward black, a touch of lift. A preset like
    /// Phantom then reads about 55/255 over a white window and 10/255 over black: dark over anything,
    /// with the colours behind still showing (half dimmed, an earlier try, was mid-grey over white).
    public static let dark = SidebarBackdrop(source: .blur, dim: 0.68, liftTop: 0.02, liftBottom: 0.02)
    /// Under a light theme: the blur behind lifted 60 % toward white, barely dimmed.
    public static let light = SidebarBackdrop(source: .blur, dim: 0.04, liftTop: 0.6, liftBottom: 0.6)
    /// Reduce transparency: one flat fill, dark grey or near-white, under the space colour.
    public static let darkReduced = SidebarBackdrop(source: .none, dim: 1, liftTop: 0.12, liftBottom: 0.12)
    public static let lightReduced = SidebarBackdrop(source: .none, dim: 1, liftTop: 0.9, liftBottom: 0.9)

    /// Translucent sidebars use the theme's appearance for both the glass and its text.
    /// PageTint supplies the page's appearance and clears the browser override for tinted pages.
    public static func isDark(_ theme: SpaceTheme, systemDark: Bool, forcedDark: Bool? = nil) -> Bool {
        !SpaceTheme.isLight(theme.appearance, systemDark: systemDark, forcedDark: forcedDark)
    }

    /// What the docked sidebar's backdrop layer draws (ShellView). In full screen nothing is behind
    /// the window, so the desktop tint stands in for the capture, as in SidebarBackdrop.resolve.
    /// `active`: the window draws its active look (SidebarBackdrop.windowActive); inactive, the glass is
    /// its Reduce transparency fill, flat, as Cra's other sidebars go flat then (#2132).
    public static func backdrop(dark isDark: Bool, active: Bool = true, fullscreen: Bool, reduceTransparency: Bool,
                                tintAvailable: Bool) -> SidebarBackdrop {
        if reduceTransparency || !active { return isDark ? darkReduced : lightReduced }
        var b = isDark ? dark : light
        if fullscreen && tintAvailable { b.source = .desktopTint }
        return b
    }

    /// The white lift over the floating sidebar's blur (an NSVisualEffectView over the page). Arc's
    /// floating panel lifts a dark theme by 0.15, which greys the page under it; the glass doesn't.
    /// Reduce transparency makes the material opaque, so the lift is what Arc's would be.
    public static func floatingLift(dark: Bool, reduceTransparency: Bool, lift: Double) -> Double {
        if reduceTransparency { return SidebarBackdrop.floatingLift(dark: dark, reduceTransparency: true, lift: lift) }
        return dark ? 0 : lift
    }

    /// The grey the space colours are judged over for the palette's opaque tones (folder fills):
    /// about what the glass shows over a typical desktop.
    public static func ground(dark: Bool) -> Double { dark ? 0.1 : 0.8 }
}
