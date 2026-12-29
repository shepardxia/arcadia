import CoreGraphics
import CraCore
import Testing

/// Which changes of a page's room it is told its size for again (`MobilePageRoom`).
struct MobilePageRoomTests {
    private let upright = CGSize(width: 402, height: 874)
    private let onItsSide = CGSize(width: 874, height: 402)

    /// Turned either way one side gets shorter, and WebKit's own `resize` came with that side's old length.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3011"))
    func aTurnedPageIsToldItsSizeAgain() {
        #expect(MobilePageRoom.tellsSizeAgain(from: upright, to: onItsSide))
        #expect(MobilePageRoom.tellsSizeAgain(from: onItsSide, to: upright))
        #expect(MobilePageRoom.script.contains("dispatchEvent(new Event('resize'))"))
    }

    /// An iPad window made narrower or lower is the same case.
    @Test func aSmallerWindowIsToldToo() {
        #expect(MobilePageRoom.tellsSizeAgain(from: CGSize(width: 1194, height: 834), to: CGSize(width: 590, height: 834)))
        #expect(MobilePageRoom.tellsSizeAgain(from: CGSize(width: 1194, height: 834), to: CGSize(width: 1194, height: 600)))
    }

    /// Nothing is sent for a page's first layout, the same room, a larger one, or a view with no room.
    @Test func nothingIsSentWhenNoSideGotShorter() {
        #expect(!MobilePageRoom.tellsSizeAgain(from: nil, to: upright))
        #expect(!MobilePageRoom.tellsSizeAgain(from: upright, to: upright))
        #expect(!MobilePageRoom.tellsSizeAgain(from: upright, to: CGSize(width: 402.1, height: 873.9)))
        #expect(!MobilePageRoom.tellsSizeAgain(from: CGSize(width: 590, height: 834), to: CGSize(width: 1194, height: 834)))
        #expect(!MobilePageRoom.tellsSizeAgain(from: .zero, to: upright))
        #expect(!MobilePageRoom.tellsSizeAgain(from: upright, to: .zero))
    }
}
