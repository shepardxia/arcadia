import AppKit

/// How a player card's rows come in as it opens and go as it folds, Arc's way (PlayerCardMotion, #1818): they ride the
/// card's top edge and fade on their own curve. Arc's card and the artwork player share it: the artwork player had its
/// rows lit and in place while the card grew past them (#2878).
@MainActor
enum NowPlayingRide {
    private static let key = "playerTitleRide", drawerKey = "playerDrawerRide"

    static func stop(_ rows: [NSView]) { for r in rows { r.layer?.removeAnimation(forKey: key) } }

    /// Fades `rows` in (`open`) or out, `drop` points below their place at the folded end.
    static func run(_ rows: [NSView], open: Bool, drop: CGFloat, layout: NowPlayingTrayLayout) {
        fade(rows, in: open)
        for r in rows { ride(r, from: open ? -drop : 0, to: open ? 0 : -drop, open: open, layout: layout, key: key) }
    }

    /// The volume drawer opening or closing under a card's `contents` (#2878): they move with the card's top edge as it
    /// grows by the drawer, and the slider comes up from under the card's bottom edge with them. They were in their new
    /// place at once, and the slider with them, while the card was still growing.
    /// Closing, a picture of the slider goes down in its place: outside the card, AppKit drew it again blank.
    static func drawer(_ contents: NSView, slider: NSView, open: Bool, layout: NowPlayingTrayLayout) {
        let animated = contents.window != nil && !ReduceMotion.isOn
        let still = animated && !open ? NowPlayingStill(of: slider) : nil
        slider.isHidden = !open
        guard animated else { return }
        if let still {
            if !contents.isFlipped { still.frame.origin.y -= layout.drawerHeight }
            contents.addSubview(still)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { still?.removeFromSuperview() } }
        ride(contents, from: open ? -layout.drawerHeight : layout.drawerHeight, to: 0, open: open, layout: layout, key: drawerKey)
        CATransaction.commit()
    }

    /// Moves `row` from `from` to `to` points above its place. The ride is additive, so a layout during it keeps the row's
    /// place, and a fold with the drawer open adds up.
    private static func ride(_ row: NSView, from: CGFloat, to: CGFloat, open: Bool, layout: NowPlayingTrayLayout, key: String) {
        guard let layer = row.layer else { return }
        let c = open ? layout.openCurve : layout.closeCurve
        // Up is +y unless the row's parent is flipped.
        let up: CGFloat = row.superview?.isFlipped == true ? -1 : 1
        let ride = CABasicAnimation(keyPath: "position.y")
        ride.isAdditive = true
        ride.fromValue = from * up
        ride.toValue = to * up
        ride.duration = open ? layout.openDuration : layout.closeDuration
        ride.timingFunction = CAMediaTimingFunction(controlPoints: c.0, c.1, c.2, c.3)
        // Folded, the row stays down until it is shown again (out of sight by then).
        ride.fillMode = .forwards
        ride.isRemovedOnCompletion = to == 0
        layer.add(ride, forKey: key)
    }

    /// The title's own fade (PlayerCardMotion): in, it lags the card; out, it is gone in 70 ms.
    static func fade(_ rows: [NSView], in shown: Bool) {
        let fade = shown ? PlayerCardMotion.titleFadeIn : PlayerCardMotion.titleFadeOut
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = fade.duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: Float(fade.curve.x1), Float(fade.curve.y1),
                                                       Float(fade.curve.x2), Float(fade.curve.y2))
            rows.forEach { $0.animator().alphaValue = shown ? 1 : 0 }
        }
    }

    /// How far below their place a card's contents are drawn as the drawer moves them: "contents drop=21.4".
    static func contentsReadout(_ contents: NSView) -> String {
        guard let l = contents.layer else { return "contents drop=none" }
        let drop = ((l.presentation() ?? l).position.y - l.position.y) * (contents.superview?.isFlipped == true ? 1 : -1)
        return String(format: "contents drop=%.1f", drop == 0 ? 0 : Double(drop))
    }

    /// How lit a row is and how far below its place, as drawn: "alpha=0.38 drop=41.0".
    static func readout(_ row: NSView) -> String {
        guard let l = row.layer else { return "alpha=none" }
        let p = l.presentation() ?? l
        let drop = (p.position.y - l.position.y) * (row.superview?.isFlipped == true ? 1 : -1)
        return String(format: "alpha=%.2f drop=%.1f", Double(p.opacity), drop == 0 ? 0 : Double(drop))  // never "-0.0"
    }
}

/// A picture of a view, in its place: AppKit has nothing to draw again as the card folds past it. No clicks, and nothing
/// for VoiceOver.
final class NowPlayingStill: NSView {
    private let picture: CGImage

    init?(of view: NSView) {
        guard !view.isHidden, !view.bounds.isEmpty, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.cgImage else { return nil }
        picture = image
        super.init(frame: view.frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.contents = picture
        layer?.contentsGravity = .resize
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
