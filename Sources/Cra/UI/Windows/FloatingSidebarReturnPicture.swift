import AppKit
import CraCore

/// The floating sidebar's picture in a window of its own, over the system's Picture in Picture window while a video on
/// Safari's engine comes back from it (PictureInPictureReturn, #1844). Drawn in the browser window (the default since
/// 20 Dec 2026), the sidebar has no window to lift: macOS grew the video over it again. For that moment, 2 s at most, the
/// browser window's own picture of the sidebar stands exactly over it, kept up to date, and lets clicks through.
@MainActor
final class FloatingSidebarReturnPicture {
    let window: NSPanel
    private weak var browserWindow: NSWindow?
    private let place: () -> NSRect
    private var refresh: Timer?

    /// What `window` shows in a screen rect. Harnesses, whose windows are never on screen, replace it.
    static var picture: (NSWindow, NSRect) -> CGImage? = { WindowColourProbe.picture(of: $0, in: $1) }

    /// Over `browserWindow` at `level`, where `place` says the sidebar is on screen, with its corners. nil when the window
    /// server has no picture of it.
    init?(over browserWindow: NSWindow, level: NSWindow.Level, radius: CGFloat, radii: WindowCorners?, place: @escaping () -> NSRect) {
        let frame = place()
        guard let image = Self.picture(browserWindow, frame) else { return nil }
        self.browserWindow = browserWindow
        self.place = place
        window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        // The sidebar itself is still there for VoiceOver.
        window.setAccessibilityElement(false)
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.layer?.cornerCurve = .continuous
        view.layer?.contentsGravity = .resize
        window.contentView = view
        if let layer = view.layer {
            LayerCorners.apply(layer, radii: radii ?? WindowCorners(uniform: Double(radius)), flipped: view.isFlipped)
        }
        show(image)
        browserWindow.addChildWindow(window, ordered: .above)
        window.level = level
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refresh = timer
    }

    private func show(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.contentView?.layer?.contents = image
        CATransaction.commit()
    }

    private func update() {
        guard let browserWindow else { end(); return }
        let frame = place()
        guard let image = Self.picture(browserWindow, frame) else { return }
        if window.frame != frame { window.setFrame(frame, display: false) }
        show(image)
    }

    func end() {
        refresh?.invalidate()
        refresh = nil
        window.parent?.removeChildWindow(window)
        window.orderOut(nil)
    }
}
