import AppKit
import QuartzCore

/// The theme's grain over the main window: a pattern Core Animation tiles, not a view that draws it. Drawn in
/// `draw(_:)` it held a window-sized backing store in the browser process, in half float on a wide-colour
/// display: the process's largest single allocation at one tab (16 Nov 2026).
@main
enum ThemeNoiseTests {
    private static var checks = 0

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        noWindowSizedBackingStore()
        textureIsTwoXOnAnyScreen()
        sameGrainAsTheDrawnPattern()
        blendAndOpacityPerTheme()
        zeroNoiseHidesAndClearsFilter()
        print("Theme noise: \(checks) checks passed")
    }

    private static func check(_ ok: Bool, _ what: String) {
        guard ok else {
            FileHandle.standardError.write("FAIL: \(what)\n".data(using: .utf8)!)
            exit(1)
        }
        checks += 1
    }

    /// In a window, displayed: nothing drawn into the layer (its contents stay empty), and no `draw(_:)` for
    /// AppKit to give a backing store to.
    @MainActor
    private static func noWindowSizedBackingStore() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        root.wantsLayer = true
        window.contentView = root
        let noise = ThemeNoiseView(frame: root.bounds)
        root.addSubview(noise)
        for texture in SpaceThemeTexture.allCases {
            noise.apply([texture: texture.strength])
            noise.needsDisplay = true
            window.displayIfNeeded()
            CATransaction.flush()
            check(noise.layer?.contents == nil, "no drawn contents (\(texture))")
        }
        let drawSel = #selector(NSView.draw(_:))
        check(class_getMethodImplementation(ThemeNoiseView.self, drawSel) == class_getMethodImplementation(NSView.self, drawSel),
              "ThemeNoiseView doesn't draw")
    }

    /// Both the 1× and 2× catalog renditions must occupy the same number of points.
    @MainActor
    private static func textureIsTwoXOnAnyScreen() {
        let sizes: [SpaceThemeTexture: Int] = [.grain: 155, .sand: 96, .denim: 300, .tweed: 128]
        for (texture, points) in sizes {
            let image = NoiseTexture.image(for: texture)
            check(image.size == CGSize(width: points, height: points), "\(texture) size")
            check(Set(image.representations.map(\.pixelsWide)) == [points, 2 * points], "\(texture) backing scales")
        }
    }

    /// Check the layer's tile period and pixel variation. Sand's 1× and 2× rasters are distinct.
    @MainActor
    private static func sameGrainAsTheDrawnPattern() {
        let size = CGSize(width: 240, height: 96)
        let noise = ThemeNoiseView(frame: NSRect(origin: .zero, size: size))
        noise.apply([.sand: 1])
        for scale: CGFloat in [1, 2] {
            let data = pixels(size, scale) { noise.layer!.render(in: $0) }
            let pitch = Int(96 * scale)
            let row = (0..<pitch * 2).map { data[$0 * 4] }
            check(Set(row).count > 6, "visible texture at \(scale)×")
            check(row.prefix(pitch).elementsEqual(row.suffix(pitch)), "96 pt sand tiles at \(scale)×")
        }
    }

    @MainActor
    private static func blendAndOpacityPerTheme() {
        let noise = ThemeNoiseView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        noise.apply([.denim: 0.60, .sand: 0.075])
        let opacities = noise.layer!.sublayers!.map(\.opacity).sorted()
        check(opacities == [0.075, 0.60], "both textures are visible during a swipe")
        noise.apply([.denim: 0.30])
        check(noise.layer!.sublayers!.map(\.opacity).sorted() == [0, 0.30], "swipe reaches the new texture")
        let spring = CASpringAnimation()
        spring.duration = 1
        noise.apply([.denim: 1], spring: spring)
        let denim = noise.layer!.sublayers!.first { $0.opacity == 1 }!
        noise.apply([.denim: 1], preserveSettle: true)
        check(denim.animation(forKey: "settle") != nil, "a layout pass keeps the texture settling")
        noise.apply([.denim: 1])
        check(denim.animation(forKey: "settle") == nil, "resuming a gesture immediately takes over the texture")
        check(noise.hitTest(NSPoint(x: 5, y: 5)) == nil, "clicks pass through")
    }

    @MainActor
    private static func zeroNoiseHidesAndClearsFilter() {
        let noise = ThemeNoiseView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        noise.apply(noise: 1, isDark: false)
        check(!noise.isHidden && noise.layer?.compositingFilter as? String == "multiplyBlendMode", "visible with blend at noise 1")
        noise.apply(noise: 0, isDark: false)
        check(noise.isHidden, "hidden at noise 0")
        check(noise.alphaValue == 0, "zero opacity at noise 0")
        check(noise.layer?.compositingFilter == nil, "compositing filter cleared at noise 0")
        noise.apply(noise: 0.5, isDark: true)
        check(!noise.isHidden && noise.layer?.compositingFilter as? String == "screenBlendMode", "restores blend when noise > 0")
        noise.setBlendActive(false, isDark: true)
        check(noise.isHidden && noise.layer?.compositingFilter == nil, "setBlendActive(false) hides and clears dark blend filter")
        noise.setBlendActive(true, isDark: true)
        check(!noise.isHidden && noise.layer?.compositingFilter as? String == "screenBlendMode", "setBlendActive(true) restores dark blend filter")
    }

    private static func pixels(_ size: NSSize, _ scale: CGFloat, _ draw: (CGContext) -> Void) -> [UInt8] {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: scale, y: scale)
        draw(ctx)
        return buf
    }
}
