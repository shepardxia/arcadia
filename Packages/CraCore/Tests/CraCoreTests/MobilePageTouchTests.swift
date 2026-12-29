import CoreGraphics
import CraCore
import Foundation
import JavaScriptCore
import Testing

/// What a page on the iPhone keeps of a touch for itself: MapTap's globe zoomed out under a pinch and Summarize opened
/// over it (GitHub #3013).
struct MobilePageTouchTests {
    private func claim(_ own: [String] = [], page: [String] = [], cancelled: Bool = false) -> MobilePageTouch.Claim {
        MobilePageTouch.claim(own: own, page: page, cancelled: cancelled)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3013"))
    func aGameThatHandlesItsTouchesKeepsThem() {
        #expect(claim(["none"]) == [.drag, .pinch], "MapTap's canvas")
        #expect(claim(["pan-y", "none"]) == [.drag, .pinch], "an element inside one")
        #expect(claim(page: ["none"]) == [.drag, .pinch], "a game that fills its page")
        #expect(claim(cancelled: true) == [.drag, .pinch], "a page that cancels the touch as it starts")
        #expect(claim() == [], "an ordinary page")
    }

    /// `pan-y` on an element is a carousel's: it moves sideways itself. A pinch on it is nobody's but Cra's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3013"))
    func aCarouselKeepsItsDragsOnly() {
        #expect(claim(["pan-y"]) == .drag)
        #expect(claim(["pan-y pinch-zoom"]) == .drag)
        #expect(claim(["pan-x"]) == [] && claim(["pan-x pan-y"]) == [] && claim(["manipulation"]) == [])
    }

    /// A whole page that only forbids zooming or sliding about has no gesture of its own: swipes and pinches stay Cra's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/3013"))
    func aPageThatOnlyForbidsZoomingKeepsNothing() {
        #expect(claim(page: ["pan-x pan-y"]) == [] && claim(page: ["pan-y"]) == [])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3013"))
    func swipesAndPinchesLeaveWhatThePageKeeps() {
        func swipes(at x: CGFloat, _ claim: MobilePageTouch.Claim) -> Bool {
            MobileSwipe.pageSwipeStarts(at: x, width: 393, mode: .fromAnywhere, touches: 1, velocity: CGPoint(x: 600, y: 10),
                                        scrollers: [], claim: claim)
        }
        #expect(swipes(at: 200, []) && swipes(at: 200, .pinch))
        #expect(!swipes(at: 200, .drag))
        #expect(swipes(at: 10, [.drag, .pinch]), "the screen's edge always goes Back")
        #expect(MobileSwipe.pageKeepsSwipe(startedAt: 200, width: 393, claim: .drag))
        #expect(!MobileSwipe.pageKeepsSwipe(startedAt: 200, width: 393, claim: []))
        #expect(!MobileSwipe.pageKeepsSwipe(startedAt: 385, width: 393, claim: .drag))

        #expect(MobilePagePinch.starts(zoom: 1, minimumZoom: 1, claim: .drag))
        #expect(!MobilePagePinch.starts(zoom: 1, minimumZoom: 1, claim: [.drag, .pinch]))
    }

    /// The script on a made-up page: what it sends for a touch on `path`, innermost first.
    private func said(path: String, cancels: Bool = false) throws -> [MobilePageTouch.Claim] {
        let context = try #require(JSContext())
        context.evaluateScript("""
        var sent = [], later = [], listener;
        var window = { addEventListener: (name, run, options) => { if (name === 'touchstart' && options.passive) listener = run; },
                       webkit: { messageHandlers: { \(MobilePageTouch.messageName): { postMessage: body => sent.push(body) } } } };
        var setTimeout = run => later.push(run);
        var node = touchAction => ({ nodeType: 1, touchAction }), getComputedStyle = node => node;
        var document = { body: node('pan-x pan-y'), documentElement: node('auto'), nodeType: 9 };
        """)
        context.evaluateScript(MobilePageTouch.script)
        context.evaluateScript("""
        var event = { defaultPrevented: false, composedPath: () => \(path) };
        listener(event);
        event.defaultPrevented = \(cancels);
        later.forEach(run => run());
        """)
        #expect(context.exception == nil)
        let sent = try #require(context.objectForKeyedSubscript("sent")?.toArray())
        return sent.map(MobilePageTouch.claim(message:))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3013"))
    func theScriptReportsWhatIsUnderTheFinger() throws {
        #expect(try said(path: "[node('none'), node('auto'), document.documentElement, document, window]") == [[.drag, .pinch]])
        #expect(try said(path: "[node('auto'), node('pan-y'), document.documentElement, document, window]") == [.drag])
        #expect(try said(path: "[node('auto'), document.body, document.documentElement, document, window]") == [[]],
                "a page that forbids zooming keeps nothing")
        #expect(try said(path: "[node('auto'), node('manipulation'), document, window]").isEmpty, "an ordinary page says nothing")
        #expect(try said(path: "[node('auto'), document, window]", cancels: true) == [[.drag, .pinch]])
        #expect(MobilePageTouch.claim(message: "none") == [])
    }
}
