import Foundation

/// The space's colours in Arc's command bar (`CommandBar.SuggestionsView` takes its row theme from the
/// window's palette). Measured live on Arc 1.172.1 (9 Nov 2026, offline Arc, sRGB, Mac in Dark mode): the
/// bar uses the semantic palette of its own appearance, dark over a light space too. The selected row is
/// the palette's `focus` colour: (121,104,33) on a gold space, (70,77,219) on Arc's default theme, which
/// both fit `focus` at 0.86 over the panel where it sits on the page (≈ 28 grey) within 3/255 since `focus` is Arc's own mix
/// (#1971; 8/255 before).
/// The info badge right of the empty field is filled with `backgroundExtra` ((17,13,0), (5,6,39)).
public struct CommandBarTones: Equatable, Sendable {
    public var selection: ArcThemeData.Color
    public var badge: RGB

    public static let selectionAlpha = 0.86

    /// The tint over the bar's material (`.hudWindow` dark, `.popover` light). Arc's dark bar is
    /// see-through (#502): (26,26,26) over a black page, ≈ 47 over a white one, in between over photos. A
    /// neutral 26 grey at 0.85 over `.hudWindow` (27 over black, 169 over white) comes to 26 and 47, and
    /// keeps the ≈ 28 panel the selected row was fitted on over dark pages. Before, (46,45,45) at 0.97 held
    /// the bar at 45–50 over anything, which put the darkest theme's selected row below the bar.
    public static func panel(dark: Bool, centeredBrowser: Bool = false) -> ArcThemeData.Color {
        guard dark else { return ArcThemeData.Color(.white, 0.94) }
        // Arc 1.174's centered bar over matched black, middle grey and white stripes reads 22, 36 and 50.
        let gray = centeredBrowser ? 21.0 / 255 : 26.0 / 255
        return ArcThemeData.Color(RGB(gray, gray, gray), centeredBrowser ? 0.80 : 0.85)
    }

    public init(selection: ArcThemeData.Color, badge: RGB) { (self.selection, self.badge) = (selection, badge) }

    public init(shadedDark: RGB, shaded: RGB, midTone: RGB, tintedLight: RGB, dark: Bool) {
        let slots = Dictionary(ArcThemeData.palette(shadedDark: shadedDark, shaded: shaded, midTone: midTone,
                                                    tintedLight: tintedLight, dark: dark),
                               uniquingKeysWith: { a, _ in a })
        self.init(selection: ArcThemeData.Color(slots["focus"]?.rgb ?? shadedDark, Self.selectionAlpha),
                  badge: slots["backgroundExtra"]?.rgb ?? (dark ? .black : .white))
    }

    public init(theme: SpaceTheme, dark: Bool, centeredBrowser: Bool = false) {
        self.init(shadedDark: theme.shadedDark, shaded: theme.shaded, midTone: theme.midTone, tintedLight: theme.tintedLight, dark: dark)
        let saved = dark ? theme.savedPalette?.dark : theme.savedPalette?.light
        if let focus = saved?["focus"] {
            selection = ArcThemeData.Color(focus.rgb, focus.alpha)
        } else if dark && centeredBrowser && theme.shadedDark == SpaceTheme.defaultPrimaryColors["shadedDark"]?.rgb {
            // In the default Space, a 29-level change in the panel under the selected row
            // moves its fill by six levels. Keep the extended gamut of the Space color.
            selection = ArcThemeData.Color(RGB.white.mixed(with: theme.shadedDark, 0.80), 0.80)
        }
        if let extra = saved?["backgroundExtra"] { badge = extra.rgb }
    }
}
