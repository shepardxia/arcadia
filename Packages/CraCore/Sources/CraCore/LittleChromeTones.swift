import Foundation

/// Little Arc's toolbar and destination menu follow the Mac's appearance. Only the
/// destination Space name takes its colour from the Space.
public struct LittleChromeTones: Equatable, Sendable {
    /// Arc 1.174.3's strip on a light Mac, left to right (2x window captures, 25 Nov 2026).
    public static let lightStripLeft = RGB(0xEB / 255, 0xEC / 255, 0xFE / 255)
    public static let lightStripRight = RGB(0xFE / 255, 0xF5 / 255, 0xF5 / 255)

    /// A colour laid over the strip: white or black at `alpha`, so it follows the strip's colour.
    public typealias Wash = ToolbarColor.Fill

    public var left: RGB
    public var right: RGB
    /// Whether the strip is light: dark ink on it, and the light "Open in" button and menu.
    public var light: Bool
    /// The address and the profile chip's name.
    public var text: RGB
    public var icon: RGB
    public var iconHot: RGB
    public var iconHover: Wash
    public var chip: Wash
    public var chipHover: Wash
    /// "Open in" and the chevron.
    public var label: RGB
    public var button: RGB
    public var buttonBorder: RGB
    public var buttonHover: RGB
    public var badge: RGB
    public var badgeText: RGB
    /// The menu's magnifier, ∧ and "No results".
    public var menuGlyph: RGB
    public var menuPlaceholder: RGB
    public var menuTitle: RGB
    /// The space's name in "Open in <Space>": its colour lightened on a dark button, darkened on a light one until it
    /// reads (Arc 1.174.3: a mint space's green as #0F7636 on the light button).
    public var spaceName: RGB
    public let padlock = RGB(233 / 255, 55 / 255, 0)

    /// A Little Window's strip: Little Arc's own for the appearance the window opened in (`openedDark`: the browser's,
    /// View ▸ Appearance included), never the page's colour. Arc takes the appearance as Little Arc opens and keeps it if
    /// it changes while open; a white page under Dark gave Cra a light strip (#1178, undoing #810's page colour).
    public init(openedDark: Bool, target theme: SpaceTheme) {
        self.init(target: theme, systemDark: openedDark)
    }

    public init(target theme: SpaceTheme, systemDark: Bool) {
        let dark = LittleStripTones(target: theme, systemDark: systemDark)
        light = !systemDark
        left = systemDark ? dark.left : Self.lightStripLeft
        right = systemDark ? dark.right : Self.lightStripRight
        guard light else {
            text = Self.rgb(217, 216, 219)
            icon = Self.rgb(110, 111, 128)
            iconHot = Self.rgb(170, 168, 180)
            // Arc's #413946 over the pill's #38394A.
            iconHover = Wash(white: 1, alpha: 0.05)
            chip = Wash(white: 1, alpha: 31 / 255)
            chipHover = Wash(white: 1, alpha: 46 / 255)
            label = Self.rgb(130, 131, 146)
            button = Self.rgb(5, 6, 39)
            buttonBorder = Self.rgb(29, 30, 57)
            buttonHover = Self.rgb(22, 23, 52)
            badge = Self.rgb(23, 24, 52)
            badgeText = Self.rgb(139, 140, 153)
            menuGlyph = Self.rgb(80, 81, 104)
            menuPlaceholder = Self.rgb(142, 143, 157)
            menuTitle = RGB.white.mixed(with: button, 0.18)
            spaceName = dark.spaceName
            return
        }
        // Arc 1.174.3, light Mac: the pill a faint grey over the strip, #2F3033 text, the button #FDFDFF with "Open in"
        // #919191, a #EEEEF0 badge with #888889 text and a #BFBEBF chevron; the menu #FDFDFF with a #F6F6F8
        // highlight, #313334 names, a #BFBFC0 magnifier and a #919192 placeholder. The hovers weren't measured.
        text = Self.rgb(0x2F, 0x30, 0x33)
        icon = Self.rgb(0xB3, 0xAD, 0xB0)
        iconHot = text
        iconHover = Wash(white: 0, alpha: 0.06)
        chip = Wash(white: 0, alpha: 0.05)
        chipHover = Wash(white: 0, alpha: 0.09)
        label = Self.rgb(0x91, 0x91, 0x91)
        button = Self.rgb(0xFD, 0xFD, 0xFF)
        buttonBorder = Self.rgb(0xE9, 0xE9, 0xEA)
        buttonHover = Self.rgb(0xF6, 0xF6, 0xF8)
        badge = Self.rgb(0xEE, 0xEE, 0xF0)
        badgeText = Self.rgb(0x88, 0x88, 0x89)
        menuGlyph = Self.rgb(0xBF, 0xBF, 0xC0)
        menuPlaceholder = Self.rgb(0x91, 0x91, 0x92)
        menuTitle = Self.rgb(0x31, 0x33, 0x34)
        let shown = theme.resolved(systemDark: systemDark)
        let c = HexColor.components(shown.accent ?? shown.colors.first ?? "#888888") ?? (0.5, 0.5, 0.5)
        let ink = AskOnPageTone.readable(c, on: (button.r, button.g, button.b), lighter: false)
        spaceName = RGB(ink.r, ink.g, ink.b)
    }

    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> RGB { RGB(Double(r) / 255, Double(g) / 255, Double(b) / 255) }
}
