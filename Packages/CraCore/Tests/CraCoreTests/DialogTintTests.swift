import Foundation
import Testing
@testable import CraCore

/// Dialogs in the space's colour (Discussion #1571).
struct DialogTintTests {
    private static let discussion: Comment = "https://github.com/crabrowser/cra/discussions/1571"
    private static let teal = RGB(0.10, 0.62, 0.60), pastelPink = RGB(0.953, 0.776, 0.839), yellow = RGB(0.98, 0.85, 0.20)
    private func ratio(_ a: RGB, _ b: RGB) -> Double { AskOnPageTone.contrast((a.r, a.g, a.b), (b.r, b.g, b.b)) }
    private func hue(_ c: RGB) -> Double { ToastTones.hsl(c).h }

    /// Off, the default, is Arc's sheet to the last digit, and a file from before the setting reads as off.
    @Test func offIsArcsSheet() throws {
        for dark in [true, false] {
            let arc = DialogPalette(dark: dark)
            #expect(arc.tinted(by: nil) == arc && arc.tint == nil, Self.discussion)
            #expect(arc.shade(RGB(0.2, 0.3, 0.9)) == RGB(0.2, 0.3, 0.9))
        }
        #expect(!AppSettings().dialogsInSpaceColor)
        #expect(!(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))).dialogsInSpaceColor)
        var on = AppSettings()
        on.dialogsInSpaceColor = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).dialogsInSpaceColor)
        #expect(UsageStats.reportedSettings.contains("dialogsInSpaceColor"))
    }

    /// The card and the default button take the space's hue.
    @Test(arguments: [teal, pastelPink, yellow]) func theSheetTakesTheSpacesHue(_ color: RGB) {
        for dark in [true, false] {
            let p = DialogPalette(dark: dark).tinted(by: color)
            #expect(abs(hue(p.accentFill) - hue(color)) < 0.01, Self.discussion)
            #expect(abs(hue(p.card) - hue(color)) < 0.01)
            #expect(p != DialogPalette(dark: dark))
        }
    }

    /// Text reads as well as on Arc's own sheet, whatever the colour: bright yellow and a pastel too.
    @Test(arguments: [teal, pastelPink, yellow]) func textReadsAsWellAsOnArcs(_ color: RGB) {
        for dark in [true, false] {
            let arc = DialogPalette(dark: dark), p = arc.tinted(by: color)
            let pairs: [(KeyPath<DialogPalette, RGB>, KeyPath<DialogPalette, RGB>)] = [
                (\.title, \.card), (\.body, \.card), (\.label, \.secondaryFill), (\.secondaryKey, \.secondaryBadge), (\.fieldText, \.fieldFill),
            ]
            for (ink, ground) in pairs {
                #expect(abs(ratio(p[keyPath: ink], p[keyPath: ground]) - ratio(arc[keyPath: ink], arc[keyPath: ground])) < 0.05, Self.discussion)
            }
            #expect(ratio(.white, p.accentFill) > 4.5)
        }
    }

    /// Delete stays red.
    @Test func deleteStaysRed() {
        let arc = DialogPalette.dark, p = arc.tinted(by: Self.teal)
        #expect(p.destructiveFill == arc.destructiveFill && p.destructiveLip == arc.destructiveLip, Self.discussion)
    }

    /// A grey space gives a grey sheet, not a red one (a grey's hue reads as 0).
    @Test func aGreySpaceGivesAGreySheet() {
        let p = DialogPalette.dark.tinted(by: RGB(0.5, 0.5, 0.5))
        for c in [p.card, p.accentFill, p.secondaryFill] { #expect(DialogPalette.chroma(c) < 0.001, Self.discussion) }
    }

    /// The first of a gradient's colours that has a hue; grey only when all are, and none for a theme without colours.
    @Test func aGradientGivesItsFirstRealColour() {
        func theme(_ c: [String]) -> SpaceTheme { SpaceTheme(colors: c, intensity: 0.8, noise: 0, appearance: "auto") }
        #expect(DialogPalette.color(of: theme(["#808080", "#1A9E99"])) == HexColor.components("#1A9E99").map { RGB($0.r, $0.g, $0.b) }, Self.discussion)
        #expect(DialogPalette.color(of: theme(["#1A9E99", "#F05030"])) == HexColor.components("#1A9E99").map { RGB($0.r, $0.g, $0.b) })
        #expect(DialogPalette.color(of: theme(["#808080"])) == HexColor.components("#808080").map { RGB($0.r, $0.g, $0.b) })
        #expect(DialogPalette.color(of: theme([])) == nil)
    }
}
