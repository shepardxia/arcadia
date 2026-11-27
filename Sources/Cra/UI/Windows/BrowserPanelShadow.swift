import AppKit

/// A noninteractive shadow over the browser page. Its clear center lets a translucent panel sample the page.
@MainActor
final class BrowserPanelShadow: NSPanel {
    enum Style { case commandBar, tabSwitcher }

    private let style: Style
    private let blur = CALayer()
    private let topEdge = CAShapeLayer()
    private let cutout = CAShapeLayer()
    private var drawnRect = NSRect.zero

    init(_ style: Style) {
        self.style = style
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        let host = NSView()
        host.wantsLayer = true
        blur.shadowColor = NSColor.black.cgColor
        blur.shadowOpacity = 0.5
        blur.shadowRadius = 50
        blur.shadowOffset = CGSize(width: 0, height: -25)
        host.layer?.addSublayer(blur)
        topEdge.fillColor = NSColor.black.withAlphaComponent(0.98).cgColor
        host.layer?.addSublayer(topEdge)
        cutout.fillRule = .evenOdd
        host.layer?.mask = cutout
        contentView = host
    }

    func place(under panel: NSPanel, inside browser: NSWindow) {
        let body = panel.frame
        let extent = body.insetBy(dx: -180, dy: -180).intersection(browser.frame)
        guard !extent.isEmpty else { dismiss(); return }
        let local = body.offsetBy(dx: -extent.minX, dy: -extent.minY)
        let appearance = style == .tabSwitcher ? panel.contentView?.effectiveAppearance ?? panel.effectiveAppearance : panel.effectiveAppearance
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if style == .tabSwitcher {
            blur.shadowOpacity = dark ? 0.625 : 0.18
            blur.shadowRadius = dark ? 48 : 24
            blur.shadowOffset = CGSize(width: 0, height: dark ? -24 : -10)
        }
        topEdge.isHidden = style != .commandBar || !dark
        if extent != frame || local != drawnRect {
            setFrame(extent, display: false)
            drawnRect = local
            let bounds = NSRect(origin: .zero, size: extent.size)
            let radius = style == .commandBar ? 12 : TabSwitcherMetrics.cornerRadius
            let outline = CGPath(roundedRect: local, cornerWidth: radius, cornerHeight: radius, transform: nil)
            blur.frame = bounds
            blur.shadowPath = outline
            if style == .commandBar {
                // The command bar hairline begins half a point above the input panel.
                topEdge.frame = bounds
                topEdge.path = CGPath(roundedRect: local.offsetBy(dx: 0, dy: 0.5), cornerWidth: 12, cornerHeight: 12, transform: nil)
            }
            let mask = CGMutablePath()
            mask.addRect(bounds)
            mask.addPath(outline)
            cutout.frame = bounds
            cutout.path = mask
        }
        CATransaction.commit()
        if parent !== panel {
            collectionBehavior = panel.collectionBehavior
            panel.addChildWindow(self, ordered: .below)
        }
    }

    func dismiss() {
        guard let parent else { return }
        parent.removeChildWindow(self)
        orderOut(nil)
    }
}
