@testable import CraCore
import Foundation
import Testing

/// "Little Window in the space’s color" reaches the tips, the toast, ⌥⌘N's card and the Extensions menu too (#3059).
struct LittleFixedTonesTests {
    static func color(_ colors: [String]) -> RGB? {
        LittleChromeTones.color(of: SpaceTheme(colors: colors, intensity: 0.7, noise: 0, appearance: "auto"), systemDark: true)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3059"), arguments: [["#1A9E99"], ["#E63333"], ["#F8D558"], ["#6E9A72"], ["#808080"]])
    func everyColourKeepsArcsLuminance(colors: [String]) {
        let tinted = LittleFixedTones.arc.tinted(by: Self.color(colors))
        for path in LittleFixedTones.paths {
            #expect(abs(DialogPalette.luminance(tinted[keyPath: path]) - DialogPalette.luminance(LittleFixedTones.arc[keyPath: path])) < 0.001)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3059"))
    func theyTakeTheSpacesHueAndGreyInAGreySpace() {
        let teal = LittleFixedTones.arc.tinted(by: Self.color(["#1A9E99"]))
        for c in [teal.tip, teal.toastTop, teal.cardBar, teal.menuHighlight] { #expect(abs(ToastTones.hsl(c).h * 360 - 178) < 6, "\(c)") }
        let grey = LittleFixedTones.arc.tinted(by: Self.color(["#8A8A8A"]))
        for path in LittleFixedTones.paths { #expect(DialogPalette.chroma(grey[keyPath: path]) < 0.001) }
        #expect(LittleFixedTones.arc.tinted(by: nil) == .arc)
    }

    /// ⌥⌘N's card in Light mode, whose colours are the light strip's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3059"))
    func theLightCardTakesTheSpacesHueAndStaysReadable() {
        let theme = SpaceTheme(colors: ["#1A9E99"], intensity: 0.7, noise: 0, appearance: "auto")
        let arc = LittleCard.LightTones(theme: theme), teal = LittleCard.LightTones(theme: theme, tint: Self.color(["#1A9E99"]))
        #expect(arc == LittleCard.LightTones(theme: theme, tint: nil))
        for c in [teal.bar, teal.border, teal.close] { #expect(abs(ToastTones.hsl(c).h * 360 - 178) < 6, "\(c)") }
        #expect(AskOnPageTone.contrast((teal.secondary.r, teal.secondary.g, teal.secondary.b), (teal.close.r, teal.close.g, teal.close.b))
            >= AskOnPageTone.minimumContrast)
    }
}
