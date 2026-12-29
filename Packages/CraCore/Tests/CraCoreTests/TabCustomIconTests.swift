import CraCore
import Foundation
import Testing

/// Change Icon… on a favorite or a tab: Arc's Emoji | Icon picker (GitHub #640).
struct TabCustomIconTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/640"))
    func eachPickHasAKeyOfItsOwnAndRemoveGoesBackToTheSite() {
        #expect(TabCustomIcon.keyPrefix(for: .emoji("🍕")) == "custom-emoji-")
        #expect(TabCustomIcon.keyPrefix(for: .symbol("star.fill")) == "custom-symbol-")
        #expect(TabCustomIcon.keyPrefix(for: .image(Data([1]))) == "custom-")
        #expect(TabCustomIcon.keyPrefix(for: .none) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/640"))
    func onlyASymbolFollowsTheSpacesTheme() {
        #expect(TabCustomIcon.followsTheme(key: "custom-symbol-1"))
        #expect(!TabCustomIcon.followsTheme(key: "custom-emoji-1"))
        #expect(!TabCustomIcon.followsTheme(key: "custom-1"))
    }

    /// Change Icon… opens on the icon there is, so a key says which emoji or symbol it was made for, and a copy's says
    /// the same. A key from before that, and a picture's, say none, and the picker opens at its start.
    @Test func aKeySaysWhatWasPicked() throws {
        let id = UUID().uuidString.lowercased()
        for icon in [SpaceIcon.emoji("🍕"), .emoji("👩‍👩‍👧‍👦"), .symbol("envelope.open.fill")] {
            let start = try #require(TabCustomIcon.keyStart(for: icon))
            #expect(try start.hasPrefix(#require(TabCustomIcon.keyPrefix(for: icon))), "its kind reads as before")
            #expect(TabCustomIcon.pick(of: start + id) == icon)
            let copy = TabCustomIcon.copyKey(of: start + id)
            #expect(copy != start + id && TabCustomIcon.pick(of: copy) == icon)
            #expect(!TabCustomIcon.isPicture(key: start + id))
        }
        for old in ["custom-emoji-" + id, "custom-symbol-" + id, "custom-emoji-trip", "custom-" + id, "example.com"] {
            #expect(TabCustomIcon.pick(of: old) == .none)
        }
        #expect(TabCustomIcon.keyStart(for: .image(Data([1]))) == "custom-" && TabCustomIcon.keyStart(for: .none) == nil)
        #expect(TabCustomIcon.isPicture(key: "custom-" + id) && !TabCustomIcon.isPicture(key: "example.com"))
    }
}
