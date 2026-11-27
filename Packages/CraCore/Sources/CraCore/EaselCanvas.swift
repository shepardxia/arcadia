import Foundation

extension Easel {
    /// Arc's editor and HTML viewer store frames in a 1000-point document.
    public static let pageWidth: Double = 1000

    /// How far the canvas zooms out and in (View ▸ Zoom Out/In, a pinch).
    public static let zoomRange: ClosedRange<Double> = 0.1...4

    /// The magnification for View's zoom level, a page's steps (⌘+ and ⌘− add and take 0.5, each 1.2×),
    /// held to `zoomRange`. Level 0 is actual size.
    public static func magnification(zoomLevel level: Double) -> Double {
        min(max(pow(1.2, level), zoomRange.lowerBound), zoomRange.upperBound)
    }

    /// The zoom level a magnification stands for: the inverse of `magnification(zoomLevel:)`.
    public static func zoomLevel(magnification m: Double) -> Double { log(max(m, 0.0001)) / log(1.2) }

    /// The visible page fits the pane. A board saved by the old free-scrolling canvas can
    /// include content above or beside the page. Keep its original coordinates in both views.
    public static func pageBounds(items: [Item]) -> Rect {
        var left = 0.0, top = 0.0, right = pageWidth, lowest = 0.0
        for item in items {
            let f = item.frame
            guard f.width >= 0, f.height >= 0,
                  abs(f.x) + f.width <= 1_000_000, abs(f.y) + f.height <= 1_000_000 else { continue }
            left = min(left, f.x)
            top = min(top, f.y)
            right = max(right, f.x + f.width)
            lowest = max(lowest, f.y + f.height)
        }
        let width = right - left
        let bottom = max(canvasHeight, lowest + width / 4)
        return Rect(x: left, y: top, width: width, height: bottom - top)
    }
}
