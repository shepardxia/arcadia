import CraCore
import Testing

/// The Little Window's system-appearance gradient, controls and destination menu.
struct LittleChromeTonesTests {
    static let space = SpaceTheme(colors: ["#D9F2E8"], intensity: 0.8, noise: 0, appearance: "auto", accent: "#D9F2E8")

    static func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
    static func contrast(_ a: RGB, _ b: RGB) -> Double { AskOnPageTone.contrast((a.r, a.g, a.b), (b.r, b.g, b.b)) }

    /// Measured on the same pages with macOS in both appearances.
    @Test
    func theStripFollowsMacOS() {
        let dark = LittleChromeTones(target: Self.space, systemDark: true)
        #expect(dark.left == LittleStripTones.stripLeft && dark.right == LittleStripTones.stripRight && !dark.light)
        let light = LittleChromeTones(target: Self.space, systemDark: false)
        #expect(Self.bytes(light.left) == [0xEB, 0xEC, 0xFE] && Self.bytes(light.right) == [0xFE, 0xF5, 0xF5] && light.light)
    }

    /// On its own strips the controls keep Arc's measured colours: the dark Little Arc's, and 1.174.3's light one.
    @Test
    func arcsOwnStripsKeepArcsColours() {
        let dark = LittleChromeTones(target: Self.space, systemDark: true)
        #expect(Self.bytes(dark.text) == [217, 216, 219] && Self.bytes(dark.button) == [5, 6, 39])
        #expect(Self.bytes(dark.label) == [130, 131, 146] && Self.bytes(dark.menuGlyph) == [80, 81, 104])
        #expect(dark.spaceName == LittleStripTones(target: Self.space, systemDark: true).spaceName)
        let light = LittleChromeTones(target: Self.space, systemDark: false)
        #expect(Self.bytes(light.text) == [0x2F, 0x30, 0x33] && Self.bytes(light.button) == [0xFD, 0xFD, 0xFF])
        #expect(Self.bytes(light.label) == [0x91, 0x91, 0x91] && Self.bytes(light.menuTitle) == [0x31, 0x33, 0x34])
    }

    /// The space's name reads on the light button in a dark shade of its colour, as Arc 1.174.3 draws it.
    @Test
    func theSpaceNameIsDarkenedOnALightButton() {
        let tones = LittleChromeTones(target: Self.space, systemDark: false)
        #expect(Self.contrast(tones.spaceName, tones.button) >= 4.5)
        let mint = SpaceTheme.hsb(0xD9 / 255, 0xF2 / 255, 0xE8 / 255).h
        #expect(abs(SpaceTheme.hsb(tones.spaceName.r, tones.spaceName.g, tones.spaceName.b).h - mint) < 0.02)
    }

    @Test
    func thePadlockIsArcsOrangeWhereItReads() {
        #expect(Self.bytes(LittleChromeTones(target: Self.space, systemDark: false).padlock) == [233, 55, 0])
        #expect(Self.bytes(LittleChromeTones(target: Self.space, systemDark: true).padlock) == [233, 55, 0])
    }

    /// Little Arc takes the browser's appearance as it opens, View ▸ Appearance included, and never the page: a white
    /// page gave Cra a light strip under Dark (#1178), where Arc's is its dark one. The strip is Arc's own for the
    /// appearance the window opened in, whatever the page reports.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1178"))
    func theStripTakesTheAppearanceItOpenedIn() {
        let dark = LittleChromeTones(openedDark: true, target: Self.space)
        #expect(!dark.light && dark.left == LittleStripTones.stripLeft && dark.right == LittleStripTones.stripRight)
        #expect(dark == LittleChromeTones(target: Self.space, systemDark: true))
        let light = LittleChromeTones(openedDark: false, target: Self.space)
        #expect(light.light && Self.bytes(light.left) == [0xEB, 0xEC, 0xFE] && Self.bytes(light.right) == [0xFE, 0xF5, 0xF5])
    }
}
