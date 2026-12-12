import CraCore
import Foundation
import Testing

struct EaselCanvasExtentTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/580"))
    func pageFitsContentWithoutMovingStoredItems() {
        #expect(Easel.pageBounds(items: []) == .init(x: 0, y: 0, width: 1000, height: 2436))
        let low = Easel.Item(kind: .rectangle, frame: .init(x: 20, y: 3000, width: 80, height: 130))
        #expect(Easel.pageBounds(items: [low]) == .init(x: 0, y: 0, width: 1000, height: 3380))
        let legacy = Easel.Item(kind: .ellipse, frame: .init(x: -500, y: -80, width: 2500, height: 200))
        #expect(Easel.pageBounds(items: [legacy, low]) == .init(x: -500, y: -80, width: 2500, height: 3835))
        let invalid = Easel.Item(kind: .rectangle, frame: .init(x: .nan, y: 0, width: 500, height: 500))
        #expect(Easel.pageBounds(items: [invalid, low]) == Easel.pageBounds(items: [low]))
    }

    /// GitHub #580: View ▸ Zoom In and Out step the canvas as they step a page (1.2× a step, ⌘0 back to
    /// actual size), between a tenth and four times.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/580"))
    func zoomStepsLikeAPage() {
        #expect(Easel.magnification(zoomLevel: 0) == 1)
        #expect(abs(Easel.magnification(zoomLevel: 1) - 1.2) < 1e-9)
        #expect(Easel.magnification(zoomLevel: -40) == 0.1)
        #expect(Easel.magnification(zoomLevel: 40) == 4)
        #expect(abs(Easel.zoomLevel(magnification: 1.2 * 1.2) - 2) < 1e-9)
    }
}
