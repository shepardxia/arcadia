import AppKit

/// The resting discs share one hover area. The standard buttons retain their actions,
/// accessibility and native hover symbols.
@MainActor
final class WindowButtonFaces: NSResponder {
    private let sidebar: Bool
    private var faces: [NSWindow.ButtonType: WindowButtonFace] = [:]
    private weak var host: NSView?
    private var tracking: NSTrackingArea?

    init(sidebar: Bool) {
        self.sidebar = sidebar
        super.init()
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(in window: NSWindow, visible: Bool) {
        guard let parent = window.contentView?.superview, visible else {
            if let tracking { host?.removeTrackingArea(tracking) }
            tracking = nil
            showNative(true)
            return
        }
        var group = NSRect.null
        for (type, color) in [(NSWindow.ButtonType.closeButton, NSColor.systemRed), (.miniaturizeButton, .systemYellow), (.zoomButton, .systemGreen)] {
            guard let button = window.standardWindowButton(type) else { continue }
            if faces[type]?.superview !== button {
                faces[type]?.removeFromSuperview()
                let face = WindowButtonFace(button: button, tint: color, sidebar: sidebar)
                button.addSubview(face)
                faces[type] = face
            }
            group = group.union(parent.convert(button.bounds, from: button))
        }
        guard !group.isNull, parent !== host || tracking?.rect != group else { return }
        if let tracking { host?.removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: group, options: [.activeAlways, .mouseEnteredAndExited], owner: self, userInfo: nil)
        host = parent
        tracking = area
        parent.addTrackingArea(area)
        showNative(group.contains(parent.convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) { showNative(true) }
    override func mouseExited(with event: NSEvent) { showNative(false) }

    private func showNative(_ show: Bool) {
        for face in faces.values {
            face.isHidden = show
        }
    }
}

/// Resting face of a standard window button. The native button handles presses, keyboard
/// access and its hover symbols, and hides or fades this face along with itself.
private final class WindowButtonFace: NSView {
    let sidebar: Bool
    let tint: NSColor

    init(button: NSButton, tint: NSColor, sidebar: Bool) {
        self.sidebar = sidebar
        self.tint = tint
        super.init(frame: button.bounds)
        autoresizingMask = [.width, .height]
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let disc = NSRect(x: bounds.midX - 7, y: bounds.midY - 7, width: 14, height: 14)
        let base: NSColor
        if sidebar {
            base = dark ? NSColor(hex: "#101022") : NSColor(hex: "#C0C1DB")
        } else {
            base = NSColor(dark ? LittleStripTones.stripLeft : LittleChromeTones.lightStripLeft)
        }
        let lightSidebar = sidebar && !dark
        let rim = base.blended(withFraction: lightSidebar ? 0.10 : 0.33, of: tint) ?? base
        let face = dark ? NSColor(hex: sidebar ? "#5A5A65" : "#6A6A74") : base.blended(withFraction: lightSidebar ? 0.10 : 0.24, of: .black) ?? base
        rim.setFill()
        NSBezierPath(ovalIn: disc).fill()
        face.setFill()
        NSBezierPath(ovalIn: disc.insetBy(dx: 0.75, dy: 0.75)).fill()
    }
}
