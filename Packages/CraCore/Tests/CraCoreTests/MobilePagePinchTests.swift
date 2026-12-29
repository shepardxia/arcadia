import CoreGraphics
@testable import CraCore
import Testing

/// What a pinch in on an iPhone page does (GitHub #2652).
struct MobilePagePinchTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func aPinchOpensTheTabRowWithPinchToSummarizeOff() {
        #expect(MobilePagePinch.action(pinchToSummarize: true, ai: .ready) == .summarize)
        for ai: MobileAIState in [.ready, .turnedOff, .preparing, .unsupported] {
            #expect(MobilePagePinch.action(pinchToSummarize: false, ai: ai) == .tabRow)
        }
    }

    /// The switch is on from the start and isn't shown on a phone that can't summarize (Victor, 25 Dec 2026).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func aPinchOpensTheTabRowOnAPhoneThatCantSummarize() {
        #expect(MobilePagePinch.action(pinchToSummarize: true, ai: .unsupported) == .tabRow)
        for ai: MobileAIState in [.turnedOff, .preparing] {
            #expect(MobilePagePinch.action(pinchToSummarize: true, ai: ai) == nil, "the switch shows there, and says summarize")
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func zoomingStaysThePages() {
        #expect(MobilePagePinch.starts(zoom: 1, minimumZoom: 1))
        #expect(!MobilePagePinch.starts(zoom: 1.5, minimumZoom: 1), "a zoomed page zooms back out")
        #expect(MobilePagePinch.starts(zoom: 0.4, minimumZoom: 0.4), "a wide page at its smallest isn't zoomed")
        #expect(MobilePagePinch.turn(scale: 1.05) == .apart, "pinching out zooms the page")
    }

    /// iOS asks whether a pinch may start before the fingers have moved: closing ones measured 1.000138.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func theFirstReadingOfAPinchDecidesNothing() {
        for scale: CGFloat in [0.999938, 1, 1.000138] { #expect(MobilePagePinch.turn(scale: scale) == nil) }
        #expect(MobilePagePinch.turn(scale: 0.95) == .together)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2652"))
    func thePageShrinksWithTheFingersAndASmallPinchFallsBack() {
        #expect(MobilePagePinch.rowProgress(scale: 1) == 0)
        #expect(MobilePagePinch.rowProgress(scale: 0.75) == 0.5)
        #expect(MobilePagePinch.rowProgress(scale: 0.5) == 1)
        #expect(MobilePagePinch.rowProgress(scale: 0.2) == 1)
        #expect(MobilePagePinch.rowProgress(scale: 1.3) == 0, "fingers apart again: the whole page")
        #expect(MobilePagePinch.commits(scale: 0.6))
        #expect(!MobilePagePinch.commits(scale: 0.9))
    }

    /// Two fingers a page keeps for itself (a game's joystick and camera, a map on a canvas) start no pinch to zoom in
    /// WebKit, and none of ours.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3013"))
    func fingersThePageKeepsAreNotOurs() {
        #expect(!MobilePagePinch.isOurs(pageCanZoom: true, pageZooms: false), "the page keeps them")
        #expect(MobilePagePinch.isOurs(pageCanZoom: true, pageZooms: true), "the page would zoom under them")
        #expect(MobilePagePinch.isOurs(pageCanZoom: false, pageZooms: false), "no pinch to zoom to wait for")
    }
}
