import AppKit
import Lottie

/// Arc's six 128-unit Library animations, drawn in the rail's 28 pt icon square.
@MainActor
final class LibraryRailIconView: NSView {
    let icon: LibraryRailIcon
    private var player: LibraryRailIcons.Player
    private var link: CADisplayLink?
    private let artwork: LottieAnimationView?
    /// The lines' colour, and what fills them (nil: nothing).
    var primary = NSColor.white { didSet { if primary != oldValue { tint(primary, layer: "primaryColor") } } }
    var secondary: NSColor? { didSet { if secondary != oldValue { tint(secondary ?? .clear, layer: "secondaryColor") } } }
    /// The frame drawn last, and how many were drawn since the last change, for cra://debug.
    private(set) var drawnFrame = LibraryRailIcons.hoverStart
    private(set) var framesSinceChange = 0

    init(icon: LibraryRailIcon) {
        self.icon = icon
        player = LibraryRailIcons.Player(icon)
        let name = icon == .media ? "screenshots" : icon.rawValue
        let animation = LottieAnimation.named(name, subdirectory: "library-animations")
        artwork = animation.map { LottieAnimationView(animation: $0, configuration: .init(renderingEngine: .mainThread)) }
        super.init(frame: .zero)
        wantsLayer = true
        if let artwork {
            addSubview(artwork)
            tint(primary, layer: "primaryColor")
            tint(.clear, layer: "secondaryColor")
            artwork.currentFrame = drawnFrame
        }
    }

    private func tint(_ color: NSColor, layer: String) {
        guard let artwork, let c = color.usingColorSpace(.sRGB) else { needsDisplay = true; return }
        let value = LottieColor(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: c.alphaComponent)
        artwork.setValueProvider(ColorValueProvider(value), keypath: AnimationKeypath(keypath: layer + ".**.Color"))
    }

    override func layout() {
        super.layout()
        let size = min(bounds.width, bounds.height) * LibraryRailTile.arcIconSize / LibraryRailIcons.canvas
        artwork?.frame = CGRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The page was picked: the icon plays to its selection's end. With Reduce Motion, or out of a
    /// window, it stays as it is (Arc plays nothing then).
    func playSelection() {
        framesSinceChange = 0
        guard !ReduceMotion.isOn, window != nil else {
            player.settle()
            showFrame(at: CACurrentMediaTime())
            return
        }
        player.selected(at: CACurrentMediaTime())
        if link == nil {
            let l = displayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        }
        showFrame(at: CACurrentMediaTime())
    }

    var isPlaying: Bool { link != nil }

    @objc private func step(_ link: CADisplayLink) {
        showFrame(at: link.targetTimestamp)
        if player.isSettled(at: link.targetTimestamp) {
            // Its last frame draws after this, a moment before targetTimestamp: it rests on selection-end all the same.
            player.finish()
            link.invalidate()
            self.link = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            link?.invalidate()
            link = nil
            player.settle()
            showFrame(at: CACurrentMediaTime())
        }
    }

    private func showFrame(at time: CFTimeInterval) {
        let frame = player.frame(at: time)
        if frame != drawnFrame || framesSinceChange == 0 { framesSinceChange += 1 }
        drawnFrame = frame
        if let artwork { artwork.currentFrame = frame } else { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard artwork == nil, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        let scale = min(bounds.width, bounds.height) / LibraryRailIcons.canvas
        ctx.translateBy(x: (bounds.width - LibraryRailIcons.canvas * scale) / 2, y: (bounds.height - LibraryRailIcons.canvas * scale) / 2)
        ctx.scaleBy(x: scale, y: scale)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        func cg(_ c: NSColor) -> CGColor { c.cgColor.converted(to: space, intent: .defaultIntent, options: nil) ?? c.cgColor }
        LibraryRailIcons.draw(icon, frame: drawnFrame, in: ctx, primary: cg(primary), secondary: secondary.map(cg))
        ctx.restoreGState()
    }

    /// For cra://debug?libraryRail: the frame drawn last, and in how many frames since it was last picked.
    var readout: String {
        String(format: "%@ frame=%.0f frames=%d", icon.rawValue, drawnFrame, framesSinceChange)
    }
}
