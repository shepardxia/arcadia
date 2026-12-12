import CraCore
import Testing

/// Arc space icons import as the same icon in Cra: emoji, and the Icon tab's glyphs as the SF Symbol
/// in the same slot of Cra's Icon tab, which used to come over as 🗂️.
struct ArcSpaceIconTests {
    static let any: (String) -> Bool = { _ in true }

    /// Arc's Icon tab has 56 glyphs (7 rows of 8), each once, including the 24 that folders can use.
    @Test
    func pickerHasArcsFiftySixGlyphs() {
        #expect(ArcSpaceIcon.picker.count == 56)
        #expect(Set(ArcSpaceIcon.picker.map(\.arc)).count == 56)
        #expect(SpaceIcon.pickerSymbols == ArcSpaceIcon.picker.map(\.symbol))
        #expect(Set(ArcSpaceIcon.picker.map(\.glyph)).count == 56)
        #expect(FolderSymbol.allCases.allSatisfy { $0.spaceSymbol.map(SpaceIcon.pickerSymbols.contains) == true })
    }

    @Test(arguments: [
        ("star", "star.fill"), ("flash", "bolt.fill"), ("planet", "globe.americas.fill"), ("cloudOutline", "cloud"),
        ("train", "tram.fill"), ("rss", "dot.radiowaves.up.forward"), ("search", "magnifyingglass"),
    ])
    func iconTabGlyphsBecomeTheirSymbol(arc: String, symbol: String) {
        #expect(ArcSpaceIcon.icon(["icon": arc], symbolExists: Self.any) == .symbol(symbol))
    }

    /// A glyph Cra has no symbol for (Arc's brand marks, a name from a later Arc) keeps an icon.
    @Test(arguments: ["github", "linear", "figma", "someFutureGlyph"])
    func unknownGlyphsGetTheFallback(arc: String) {
        #expect(ArcSpaceIcon.icon(["icon": arc], symbolExists: Self.any) == .emoji("🗂️"))
    }

    /// Emoji read as before: `emoji_v2` first (it holds ZWJ sequences the number can't), then the number.
    @Test
    func emojiReadAsBefore() {
        #expect(ArcSpaceIcon.icon(["emoji_v2": "🧑‍💻", "emoji": 11036], symbolExists: Self.any) == .emoji("🧑‍💻"))
        #expect(ArcSpaceIcon.icon(["emoji": 128038], symbolExists: Self.any) == .emoji("🐦"))
        #expect(ArcSpaceIcon.icon(nil, symbolExists: Self.any) == .none)
        #expect(ArcSpaceIcon.icon([:], symbolExists: Self.any) == .emoji("🗂️"))
    }

    /// Arc's `symbol` case names an SF Symbol: kept when macOS has it, the fallback otherwise.
    @Test
    func symbolCaseNeedsARealSymbol() {
        #expect(ArcSpaceIcon.icon(["symbol": "leaf.fill"], symbolExists: { $0 == "leaf.fill" }) == .symbol("leaf.fill"))
        #expect(ArcSpaceIcon.icon(["symbol": "no.such.symbol"], symbolExists: { $0 == "leaf.fill" }) == .emoji("🗂️"))
    }
}

/// Arc's planet, pizza and skull, which have no SF Symbol (GitHub #944).
struct ArcSpaceIconIoniconTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func arcsGlyphsWithoutAnSFSymbolAreDrawnFromIonicons() {
        // Stored as the stand-in in Arc's slot, so older Cra and the iPhone still draw something.
        #expect(ArcSpaceIcon.symbol(forArcIcon: "planet") == "globe.americas.fill")
        #expect(ArcSpaceIcon.symbol(forArcIcon: "pizza") == "birthday.cake.fill")
        #expect(ArcSpaceIcon.symbol(forArcIcon: "skull") == "theatermasks.fill")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "globe.americas.fill") == "planet")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "birthday.cake.fill") == "pizza")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "theatermasks.fill") == "skull")
        #expect(ArcSpaceIcon.ionicon(forSymbol: "star.fill") == nil)
        // Every stand-in is selectable in Arcadia's picker.
        for name in ArcSpaceIcon.ioniconStandIns.keys {
            #expect(ArcSpaceIcon.picker.contains { $0.symbol == name })
            #expect(SpaceIcon.pickerSymbols.contains(name))
        }
    }
}
