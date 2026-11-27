import AppKit

enum NoiseTexture {
    static var image: NSImage { image(for: .grain) }

    static func image(for texture: SpaceThemeTexture) -> NSImage { tiles[texture]! }

    private static let tiles = Dictionary(uniqueKeysWithValues: SpaceThemeTexture.allCases.map { texture in
        let image = NSImage()
        for scale in [1, 2] {
            let name = texture.rawValue + (scale == 2 ? "@2x" : "")
            guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "theme-textures"),
                  let data = try? Data(contentsOf: url), let rep = NSBitmapImageRep(data: data) else { preconditionFailure("Missing theme texture: \(name)") }
            let points = CGFloat(rep.pixelsWide) / CGFloat(scale)
            rep.size = NSSize(width: points, height: points)
            image.size = rep.size
            image.addRepresentation(rep)
        }
        return (texture, image)
    })
}

/// The backdrop tiles are small Core Animation patterns, including while the window resizes.
final class ThemeNoiseView: NSView {
    /// The docked and floating backdrops both belong to the same browser window.
    var ownerActive: Bool? { didSet { activityChanged() } }
    private var patterns: [SpaceThemeTexture: CALayer] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window { NotificationCenter.default.removeObserver(self, name: nil, object: window) }
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(activityChanged), name: name, object: newWindow)
            }
        }
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); activityChanged() }

    @objc private func activityChanged() {
        let active = ownerActive ?? window.map { $0.isKeyWindow || $0.isMainWindow } ?? true
        alphaValue = active ? 1 : 0.25
    }

    func apply(_ opacities: [SpaceThemeTexture: Double], spring: CASpringAnimation? = nil, preserveSettle: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for texture in SpaceThemeTexture.allCases {
            let target = Float(opacities[texture] ?? 0)
            guard target > 0 || patterns[texture] != nil else { continue }
            let tile: CALayer
            if let old = patterns[texture] {
                tile = old
            } else {
                tile = CALayer()
                tile.frame = bounds
                tile.opacity = 0
                tile.backgroundColor = NSColor(patternImage: NoiseTexture.image(for: texture)).cgColor
                layer?.addSublayer(tile)
                patterns[texture] = tile
            }
            if preserveSettle && tile.opacity == target { continue }
            let start = tile.presentation()?.opacity ?? tile.opacity
            tile.opacity = target
            if let animation = spring?.copy() as? CASpringAnimation, start != target {
                animation.keyPath = "opacity"
                animation.fromValue = start
                animation.toValue = target
                tile.add(animation, forKey: "settle")
            } else {
                tile.removeAnimation(forKey: "settle")
            }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for tile in patterns.values { tile.frame = bounds }
        CATransaction.commit()
    }
}
