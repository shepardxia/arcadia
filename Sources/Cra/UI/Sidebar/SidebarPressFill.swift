import AppKit

/// The hover fill of a sidebar button, on a layer of its own under the glyph, so a press can shrink it about its middle as
/// Arc's does (#1750, CraCore SidebarButtonPress). The view's own layer kept the fill before, where a scale would have
/// taken the glyph along and turned about the view's corner.
@MainActor
final class SidebarPressFill {
    let layer = CALayer()
    private(set) var pressed = false
    /// The window of a tab close button sets the pixel grid for the fill's vertical edges.
    weak var verticalAlignmentView: NSView?

    init(in host: NSView) {
        host.wantsLayer = true
        layer.cornerCurve = .continuous
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "cornerRadius": NSNull(), "transform": NSNull()]
        host.layer?.insertSublayer(layer, at: 0)
    }

    enum GlassPart { case single, left, right }

    /// Keep a rim around each side of a split capsule. Single buttons fill their circle.
    @discardableResult
    func placeOnGlass(in bounds: CGRect, part: GlassPart = .single) -> CGFloat {
        var highlight = bounds
        if part != .single {
            let inset: CGFloat = 4
            highlight = bounds.insetBy(dx: 0, dy: inset)
            highlight.size.width -= inset
            if part == .left { highlight.origin.x += inset }
        }
        // The narrow Reload menu gets a circle centred on its chevron.
        let height = min(highlight.width, highlight.height)
        highlight.origin.y = bounds.midY - height / 2
        highlight.size.height = height
        place(in: highlight, corner: height / 2)
        return highlight.midX - bounds.midX
    }

    /// Over the host's whole bounds, with its corners.
    func place(in bounds: CGRect, corner: CGFloat) {
        var fill = bounds
        if let view = verticalAlignmentView {
            let aligned = view.backingAlignedRect(bounds, options: .alignAllEdgesNearest)
            fill.origin.y = aligned.minY
            fill.size.height = aligned.height
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(origin: .zero, size: fill.size)
        layer.position = CGPoint(x: fill.midX, y: fill.midY)
        layer.cornerRadius = corner
        CATransaction.commit()
    }

    /// Glass controls scale together. The classic controls shrink their fill or the whole button (#1750).
    func press(_ on: Bool, animated: Bool = true, scaling target: CALayer? = nil, glass: SidebarControlGlass? = nil) {
        guard on != pressed else { return }
        pressed = on
        if let glass {
            glass.setPressed(on, animated: animated)
        } else if let target {
            Self.scaleButton(target, pressed: on, animated: animated)
        } else {
            Self.move(layer, keyPath: "transform.scale", to: SidebarButtonPress.scale(pressed: on), animated: animated)
        }
    }

    /// The backing layer keeps its anchor. Translate the transform so the button scales about its centre.
    static func scaleButton(_ layer: CALayer, pressed: Bool, animated: Bool) {
        scaleButton(layer, to: CGFloat(SidebarButtonPress.scale(pressed: pressed)), animated: animated)
    }

    static func scaleButton(_ layer: CALayer, to scale: CGFloat, animated: Bool, centreOffset: CGFloat = 0,
                            spring: CASpringAnimation? = nil) {
        let x = (0.5 - layer.anchorPoint.x) * layer.bounds.width + centreOffset
        let y = (0.5 - layer.anchorPoint.y) * layer.bounds.height
        let target = CATransform3DMakeAffineTransform(
            CGAffineTransform(translationX: x * (1 - scale), y: y * (1 - scale)).scaledBy(x: scale, y: scale))
        guard !CATransform3DEqualToTransform(layer.transform, target) else { return }
        let shown = layer.presentation()?.transform ?? layer.transform
        animate(layer, keyPath: "transform", from: NSValue(caTransform3D: shown), to: NSValue(caTransform3D: target),
                animated: animated, spring: spring)
    }

    /// Sets a transform's scale or translation, easing there from what shows now.
    static func move(_ layer: CALayer, keyPath: String, to value: Double, animated: Bool, spring: CASpringAnimation? = nil) {
        let shown = (layer.presentation()?.value(forKeyPath: keyPath) as? NSNumber)?.doubleValue
            ?? (layer.value(forKeyPath: keyPath) as? NSNumber)?.doubleValue ?? value
        animate(layer, keyPath: keyPath, from: NSNumber(value: shown), to: NSNumber(value: value), animated: animated, spring: spring)
    }

    private static func animate(_ layer: CALayer, keyPath: String, from shown: NSObject, to value: NSObject, animated: Bool, spring: CASpringAnimation? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        layer.removeAnimation(forKey: keyPath)
        if animated, !ReduceMotion.isOn, shown != value {
            let a = spring ?? CABasicAnimation()
            a.keyPath = keyPath
            a.fromValue = shown
            a.toValue = value
            a.duration = spring?.settlingDuration ?? SidebarButtonPress.duration
            a.timingFunction = CAMediaTimingFunction(name: spring == nil ? .easeOut : .linear)
            layer.add(a, forKey: keyPath)
        }
        CATransaction.commit()
    }

    /// Scenarios (cra://debug?boxCorners=<label>, #3076): the fill's corner over its shorter side, "<r>/<side>".
    var debugCorner: String { String(format: "%.0f/%.0f", layer.cornerRadius, min(layer.bounds.width, layer.bounds.height)) }

    /// Scenarios (#1750): the effective fill scale, whether the fill or the whole button shrinks.
    var debugScale: String {
        String(format: "%.2f", Double(layer.transform.m11 * (layer.superlayer?.transform.m11 ?? 1)))
    }
}
