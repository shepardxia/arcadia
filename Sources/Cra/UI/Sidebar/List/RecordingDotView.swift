import AppKit
import CraCore

/// Arc's recording dot (ARCUI.RecordingDotIndicatorAppKit, RecordingDot): a white disc with a red one on it, a hairline of
/// the white showing round the red, and the red fading over the white and back for as long as the page records.
final class RecordingDotView: NSView {
    private let disc = CALayer()
    private let red = CALayer()

    /// Made at the room the dot takes in the row; the disc is centred on it and reaches a little past it.
    init() {
        let room = CGFloat(RecordingDot.diameter)
        super.init(frame: NSRect(x: 0, y: 0, width: room, height: room))
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        for (part, size, color) in [(disc, RecordingDot.discDiameter, NSColor.white), (red, RecordingDot.redDiameter, NSColor.red)] {
            part.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            part.position = middle
            part.cornerRadius = CGFloat(size) / 2
            part.backgroundColor = color.cgColor
            layer?.addSublayer(part)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    var isPulsing: Bool { red.animation(forKey: "pulse") != nil }

    /// Arc's pulse while the dot shows in a window; still, the red whole, under Reduce Motion.
    func syncPulse() {
        let pulse = window != nil && !ReduceMotion.isOn
        guard pulse != isPulsing else { return }
        guard pulse else { red.removeAnimation(forKey: "pulse"); return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = RecordingDot.pulseOpacity
        a.toValue = 1
        a.duration = RecordingDot.pulseHalfPeriod
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.autoreverses = true
        a.repeatAsAmbient()
        red.add(a, forKey: "pulse")
    }

    /// For the harness: the discs from the back, as drawn, and the red's pulse.
    var debugParts: [CALayer] { [disc, red] }
}
