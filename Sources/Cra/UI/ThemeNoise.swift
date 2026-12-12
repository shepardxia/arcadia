import AppKit

enum NoiseTexture {
    static var image: NSImage { image(for: .grain) }

    static func image(for texture: SpaceThemeTexture) -> NSImage { tiles[texture]! }


    /// What the theme editor's dial shows in its centre.
    static func knob(_ texture: ThemeOverlay) -> NSImage { image(for: texture) }

    /// How much bigger than in the sidebar the dial's 41 pt centre draws a texture, so each reads there as Arc's knob
    /// pictures do: grain as it always was, sand's specks and denim's weave magnified.
    static func knobScale(_ texture: ThemeOverlay) -> CGFloat {
        switch texture {
        case .grain: return 0.5
        case .sand, .tweed: return 1
        case .denim: return 2
        }
    }

    /// How strongly each texture is laid over the gradient at full grain (multiplied over light themes, screened
    /// over dark ones), so a theme's grain amount reads about as strong whichever texture it has.
    static func strength(_ texture: ThemeOverlay, isDark: Bool) -> Double {
        switch texture {
        case .grain, .tweed: return isDark ? 0.1 : 0.09
        case .sand: return isDark ? 0.12 : 0.11
        case .denim: return isDark ? 0.14 : 0.13
        }
    }

    /// A seeded generator, so a texture is the same at every launch.
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A square grey tile of `points` pt at 2x, each pixel's grey from `grey(x, y)` (0...1, pixels from the top left).
    private static func tile(points: Int, _ grey: (Int, Int) -> Double) -> NSImage {
        let px = points * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: px * 4, bitsPerPixel: 32)!
        let data = rep.bitmapData!
        for y in 0..<px {
            for x in 0..<px {
                let v = UInt8(max(0, min(255, (grey(x, y) * 255).rounded())))
                let i = (y * px + x) * 4
                data[i] = v; data[i + 1] = v; data[i + 2] = v; data[i + 3] = 255
            }
        }
        rep.size = NSSize(width: points, height: points)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    /// Fine specks, mostly pale with darker ones among them and a few clumped together: coarser and lighter than
    /// grain, and with more contrast.
    static let sand: NSImage = {
        let points = 96, px = points * 2
        var rng = SplitMix(state: 1293_1)
        func speck() -> Double {
            Double.random(in: 0...1, using: &rng) < 0.68 ? Double.random(in: 0.78...1, using: &rng) : Double.random(in: 0.25...0.6, using: &rng)
        }
        // One speck a point (2 × 2 pixels), then clumps of two or three points here and there.
        var field = [Double](repeating: 0, count: px * px)
        for y in stride(from: 0, to: px, by: 2) {
            for x in stride(from: 0, to: px, by: 2) {
                let v = speck()
                for d in [(0, 0), (1, 0), (0, 1), (1, 1)] { field[(y + d.1) * px + x + d.0] = v }
            }
        }
        for _ in 0..<(px * px / 40) {
            let cx = Int.random(in: 0..<px, using: &rng), cy = Int.random(in: 0..<px, using: &rng), v = speck()
            for dy in 0..<3 { for dx in 0..<3 { field[((cy + dy) % px) * px + (cx + dx) % px] = v } }
        }
        return tile(points: points) { field[$1 * px + $0] }
    }()

    /// A 2/1 twill, light: threads rising to the right every 3 pt, a little unevenness along them and a fine grain
    /// over it. The period divides the tile, so it repeats without a seam.
    static let denim: NSImage = {
        let points = 96, px = points * 2, period = 6
        var rng = SplitMix(state: 1293_2)
        let threads = (0..<px).map { _ in Double.random(in: -0.02...0.02, using: &rng) }
        let fine = (0..<(px * px)).map { _ in Double.random(in: -0.05...0.05, using: &rng) }
        return tile(points: points) { x, y in
            let d = ((x - y) % period + period) % period
            let twill = d < 4 ? 0.9 : 0.74
            return twill + threads[(x + y) % px] + fine[y * px + x]
        }
    }()

    /// Soft blotches a few points across: two coarse random grids, smoothed and added, with fine grain over them.
    static let tweed: NSImage = {
        let points = 96, px = points * 2
        var rng = SplitMix(state: 1293_3)
        func layer(_ cells: Int) -> (Int, Int) -> Double {
            let grid = (0..<(cells * cells)).map { _ in Double.random(in: -1...1, using: &rng) }
            let step = Double(px) / Double(cells)
            func g(_ i: Int, _ j: Int) -> Double { grid[(j % cells) * cells + i % cells] }
            return { x, y in
                let fx = Double(x) / step, fy = Double(y) / step
                let i = Int(fx), j = Int(fy)
                let tx = fx - Double(i), ty = fy - Double(j)
                let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
                let top = g(i, j) + (g(i + 1, j) - g(i, j)) * sx
                let bottom = g(i, j + 1) + (g(i + 1, j + 1) - g(i, j + 1)) * sx
                return top + (bottom - top) * sy
            }
        }
        let broad = layer(12), small = layer(48)
        let fine = (0..<(px * px)).map { _ in Double.random(in: -0.05...0.05, using: &rng) }
        return tile(points: points) { x, y in 0.76 + 0.07 * broad(x, y) + 0.06 * small(x, y) + fine[y * px + x] }
    }()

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

    private var texture = ThemeOverlay.grain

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

    /// cra://debug?themeTexture=: the texture drawn over the theme (#1293).
    var debugTexture: ThemeOverlay { texture }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for tile in patterns.values { tile.frame = bounds }
        CATransaction.commit()
    }
}
