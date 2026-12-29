@testable import CraCore
import Foundation
import Testing

/// "Little Window in the space’s color" (Discussion #1806): Arc's strip in the space's hue, as easy to read as Arc's.
struct LittleChromeTintTests {
    static func theme(_ colors: [String], accent: String? = nil) -> SpaceTheme {
        SpaceTheme(colors: colors, intensity: 0.7, noise: 0, appearance: "auto", accent: accent)
    }

    static func tones(_ theme: SpaceTheme, dark: Bool) -> LittleChromeTones {
        LittleChromeTones(openedDark: dark, target: theme).tinted(by: LittleChromeTones.color(of: theme, systemDark: dark))
    }

    static func hue(_ c: RGB) -> Double { ToastTones.hsl(c).h * 360 }

    @Test(arguments: [["#1A9E99"], ["#E63333"], ["#F8D558"], ["#3139FB"], ["#FFFFFF"], ["#000000"], ["#808080"]], [true, false])
    func everyColourKeepsArcsLuminance(colors: [String], dark: Bool) {
        let theme = Self.theme(colors)
        let arc = LittleChromeTones(openedDark: dark, target: theme), tinted = Self.tones(theme, dark: dark)
        for path in [\LittleChromeTones.left, \.right, \.text, \.icon, \.label, \.button, \.badge, \.badgeText, \.menuTitle, \.menuGlyph] {
            #expect(abs(DialogPalette.luminance(tinted[keyPath: path]) - DialogPalette.luminance(arc[keyPath: path])) < 0.001)
        }
        #expect(tinted.light == arc.light, "a dark strip stays dark in any space (#1178)")
        #expect(tinted.padlock == arc.padlock && tinted.spaceName == arc.spaceName)
    }

    @Test(arguments: [true, false])
    func theStripAndTheButtonTakeTheSpacesHue(dark: Bool) {
        let teal = Self.tones(Self.theme(["#1A9E99"]), dark: dark)
        for c in [teal.left, teal.right, teal.button] { #expect(abs(Self.hue(c) - 178) < 3, "\(c)") }
        let red = Self.tones(Self.theme(["#E63333"]), dark: dark)
        #expect(red.left != teal.left && red.button != teal.button)
    }

    @Test func aMutedSpaceKeepsAMutedStrip() {
        let green = Self.tones(Self.theme(["#6E9A72"]), dark: false)
        #expect(DialogPalette.chroma(green.left) < 0.1, "without the limit #C0FCC6, a neon mint: \(green.left)")
        #expect(abs(Self.hue(green.left) - 125) < 5)
    }

    @Test func aGreySpaceGivesAGreyStrip() {
        let grey = Self.tones(Self.theme(["#8A8A8A"]), dark: true)
        for c in [grey.left, grey.right, grey.button] { #expect(DialogPalette.chroma(c) < 0.001) }
    }

    /// The accent first, as everywhere Cra needs one colour of a space; in a gradient of a grey and a colour, the colour;
    /// of a theme with a light and a dark half, the half that shows.
    @Test func whichColourOfTheSpaceItIs() throws {
        let accent = try #require(LittleChromeTones.color(of: Self.theme(["#1A9E99"], accent: "#E63333"), systemDark: true))
        #expect(abs(accent.r - 0xE6 / 255.0) < 0.001)
        let gradient = try #require(LittleChromeTones.color(of: Self.theme(["#808080", "#1A9E99"]), systemDark: true))
        #expect(abs(gradient.g - 0x9E / 255.0) < 0.001)
        let halves = SpaceTheme(light: Self.theme(["#F8D558"]), dark: Self.theme(["#2861B3"]))
        #expect(LittleChromeTones.color(of: halves, systemDark: true) != LittleChromeTones.color(of: halves, systemDark: false))
    }

    @Test func offByDefaultAndWithoutAColourItIsArcsStrip() throws {
        let tones = LittleChromeTones(openedDark: true, target: Self.theme(["#1A9E99"]))
        #expect(tones.tinted(by: nil) == tones)
        #expect(!AppSettings().littleWindowInSpaceColor)
        #expect(try !JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).littleWindowInSpaceColor)
        var on = AppSettings()
        on.littleWindowInSpaceColor = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).littleWindowInSpaceColor)
    }
}
