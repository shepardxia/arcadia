import AppKit
import Observation

/// Overlay state shown on top of the web content: link status, find bar.
@MainActor
@Observable
final class OverlayState {
    var status = ""
    var findVisible = false
    var findQuery = "" {
        didSet {
            guard findQuery != oldValue else { return }
            findMatchCount = nil
            findActiveMatch = 0
            onFindQueryChange?(findQuery)
        }
    }
    /// Synchronous, so Return cannot use a previous query while Observation is pending.
    var onFindQueryChange: ((String) -> Void)?
    var findFocusToken = 0
    /// Find in page results ("2/7" in the bar); nil until the page answers.
    var findMatchCount: Int?
    var findActiveMatch = 0
}

/// The link under the pointer, bottom left over the page, as Arc's link preview (#689): a black
/// capsule with the address in dim 12 pt text, and while ⇧, ⌥ or ⌘ is held what a click will do
/// ("Open <address> in Peek"), the address bright (LinkPreview). AppKit: it changes on every link
/// the pointer crosses.
final class StatusBubbleView: NSView {
    /// Measured on the reporter's Arc screenshots (2x): 24 pt tall, 1 pt border at white 20 % on
    /// black, 12 pt medium text 9 pt in from each end, dim text at 179/255 and the address white.
    static let height: CGFloat = 24
    static let padding: CGFloat = 9
    private static let pageInset: CGFloat = 10
    static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let dim = NSColor(srgbRed: 179.0 / 255, green: 179.0 / 255, blue: 179.0 / 255, alpha: 1)
    static let bright = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    private let overlay: OverlayState
    private let bubble = CALayer()
    private let label = NSTextField.sidebarLabel(size: 12, weight: .medium)
    /// Settings ▸ Links' Shift-click Peek for this window's pages.
    var littleWindowOnOptionCommandClick: () -> Bool = { false }
    var peekOnShiftClick: () -> Bool = { true }
    /// Settings ▸ Links ▸ "⌥⇧-click opens tab in group" takes a ⌥⇧-click in the page shown.
    var optionShiftOpensTab: () -> Bool = { false }
    private var modifiers: NSEvent.ModifierFlags = []
    private var flagsMonitor: Any?
    private(set) var text = LinkPreview.Text(lead: "", emphasis: "", trail: "")

    init(overlay: OverlayState) {
        self.overlay = overlay
        super.init(frame: .zero)
        wantsLayer = true
        alphaValue = 0
        bubble.backgroundColor = NSColor.black.cgColor
        bubble.cornerRadius = Self.height / 2
        bubble.cornerCurve = .circular
        bubble.shadowColor = NSColor.black.cgColor
        bubble.shadowOpacity = 0.14
        bubble.shadowRadius = 6
        bubble.shadowOffset = .zero
        bubble.borderWidth = 1
        bubble.borderColor = NSColor(white: 1, alpha: 0.2).cgColor
        label.lineBreakMode = .byTruncatingMiddle
        layer?.addSublayer(bubble)
        addSubview(label)
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func observe() {
        let status = withObservationTracking { overlay.status } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        // The keys held as the pointer comes onto a link, then each change while it is shown.
        if !status.isEmpty, flagsMonitor == nil {
            modifiers = NSEvent.modifierFlags
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in
                self?.modifiers = e.modifierFlags
                self?.render()
                return e
            }
        } else if status.isEmpty, let monitor = flagsMonitor {
            NSEvent.removeMonitor(monitor)
            flagsMonitor = nil
        }
        render()
    }

    private func render() {
        let status = overlay.status
        text = LinkPreview.text(status, modifiers: modifiers.rawValue, peekOnShiftClick: peekOnShiftClick(),
                                littleWindowOnOptionCommandClick: littleWindowOnOptionCommandClick())
        setVisible(!status.isEmpty)
        guard !status.isEmpty else { return } // Keep the last label on screen during fade-out.
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let shown = NSMutableAttributedString()
        for (part, color) in [(text.lead, Self.dim), (text.emphasis, Self.bright), (text.trail, Self.dim)] where !part.isEmpty {
            shown.append(NSAttributedString(string: part, attributes: [.font: Self.font, .foregroundColor: color, .paragraphStyle: paragraph]))
        }
        label.attributedStringValue = shown
        needsLayout = true
    }

    private func setVisible(_ visible: Bool) {
        let target: CGFloat = visible ? 1 : 0
        guard alphaValue != target else { return }
        label.setAccessibilityElement(visible)
        let opacity = layer?.presentation()?.opacity ?? Float(alphaValue)
        // The label and capsule fade as one. Resuming from the on-screen opacity also
        // handles the pointer crossing a second link while the first is fading out.
        alphaValue = target
        guard let layer else { return }
        layer.removeAnimation(forKey: "linkVisibility")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity
        fade.toValue = target
        fade.duration = 0.25
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0, 0.25, 1)
        layer.add(fade, forKey: "linkVisibility")
    }

    override func layout() {
        super.layout()
        let s = label.attributedStringValue.size()
        let w = min(ceil(s.width) + 2 * Self.padding, max(0, bounds.width - 2 * Self.pageInset))
        let h = Self.height
        let inset = Self.pageInset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubble.frame = NSRect(x: inset, y: inset, width: w, height: h)
        bubble.shadowPath = CGPath(roundedRect: bubble.bounds, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil)
        CATransaction.commit()
        let th = ceil(s.height)
        label.frame = NSRect(x: inset + Self.padding - SidebarText.inset, y: inset + (h - th) / 2,
                             width: max(0, w - 2 * Self.padding) + 2 * SidebarText.inset, height: th)
    }

    /// For scenarios (#689): what the preview shows, its parts and its capsule.
    func readout(_ label: String) -> String {
        let shown = !overlay.status.isEmpty
        return "Cra link preview \(label): shown=\(shown ? "yes" : "no") text=\(text.string) bright=\(text.emphasis.isEmpty ? "-" : text.emphasis)"
            + " height=\(Int(bubble.frame.height)) radius=\(Int(bubble.cornerRadius)) fill=\(bubble.backgroundColor == NSColor.black.cgColor ? "black" : "other")"
    }
}

/// Find in page, top trailing over the page: glyph, field, "2/7", previous, next, close.
final class FindBarView: NSView, NSTextFieldDelegate {
    private let overlay: OverlayState
    private let onFind: (String, Bool) -> Void   // query, forward
    private let onClose: () -> Void
    // Arc's BaseAssets PopoverBackground and FindInPageError, sampled in sRGB.
    private static let errorInk = NSColor(srgbRed: 0.8584, green: 0.0994, blue: 0.1613, alpha: 1)
    private let card = NSView()
    private let glyph = NSImageView()
    private let field = NSTextField()
    private let count = NSTextField.sidebarLabel(size: 11)
    /// ▲, ▼, ✕.
    private var buttons: [FindBarButton] = []
    private var lastFocusToken = 0
    private var wasVisible = false

    init(overlay: OverlayState, onFind: @escaping (String, Bool) -> Void, onClose: @escaping () -> Void) {
        self.overlay = overlay
        self.onFind = onFind
        self.onClose = onClose
        super.init(frame: .zero)
        card.wantsLayer = true
        card.layer?.cornerRadius = 5
        addSubview(card)
        updateCardColor()
        glyph.image = IcoMoonSymbols.findSearch
        glyph.contentTintColor = .secondaryLabelColor
        glyph.imageScaling = .scaleNone
        addSubview(glyph)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = "Find in page..."
        field.setAccessibilityLabel("Find in page")
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        addSubview(field)
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        addSubview(count)
        let controls: [(String, String, () -> Void)] = [
            ("chevron.up", "Previous match", { [weak self] in self?.step(forward: false) }),
            ("chevron.down", "Next match", { [weak self] in self?.step(forward: true) }),
            ("xmark", "Close", { [weak self] in self?.onClose() })
        ]
        for (symbol, label, action) in controls {
            let button = FindBarButton(symbol: symbol, label: label, weight: .semibold, onPress: action)
            buttons.append(button)
            addSubview(button)
        }
        observe()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateCardColor()
    }

    private func updateCardColor() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        card.layer?.backgroundColor = (dark
            ? NSColor(srgbRed: 0.0745, green: 0.1110, blue: 0.1942, alpha: 1)
            : NSColor(srgbRed: 0.9791, green: 0.9842, blue: 1, alpha: 1)).cgColor
    }

    private func step(forward: Bool) {
        onFind(overlay.findQuery, forward)
    }

    private func observe() {
        let (visible, query, matches, active, token) = withObservationTracking {
            (overlay.findVisible, overlay.findQuery, overlay.findMatchCount, overlay.findActiveMatch, overlay.findFocusToken)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
        for v in subviews { v.isHidden = !visible }
        if field.stringValue != query { field.stringValue = query }
        for button in buttons.dropLast() { button.isHidden = !visible || query.isEmpty || (matches ?? 0) == 0 }
        if let matches, !query.isEmpty {
            count.stringValue = matches == 0 ? "NOT FOUND" : "\(active)/\(matches)"
            count.textColor = matches == 0 ? Self.errorInk : .secondaryLabelColor
            count.isHidden = !visible
        } else {
            count.stringValue = ""
            count.isHidden = true
        }
        // Ask on Page's card stands in for the bar while its setting is on: its field takes the keys.
        if visible, !isHidden, !wasVisible || token != lastFocusToken { window?.makeFirstResponder(field) }
        wasVisible = visible
        lastFocusToken = token
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if overlay.findVisible, !isHidden { window?.makeFirstResponder(field) }
    }

    func controlTextDidChange(_ obj: Notification) {
        overlay.findQuery = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            onFind(overlay.findQuery, !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false))
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose()
            return true
        default:
            return false
        }
    }

    override func layout() {
        super.layout()
        card.frame = bounds
        let h = bounds.height
        var x = bounds.width - 3
        for button in buttons.reversed() where !button.isHidden {
            x -= 26
            button.frame = NSRect(x: x, y: (h - 26) / 2, width: 26, height: 26)
        }
        x -= 4
        if !count.isHidden {
            let w = ceil(count.attributedStringValue.size().width)
            count.frame = NSRect(x: x - w - SidebarText.inset, y: (h - 14) / 2, width: w + 2 * SidebarText.inset, height: 14)
            x -= w + 6
        }
        glyph.frame = NSRect(x: 3, y: (h - 26) / 2, width: 26, height: 26)
        let fx: CGFloat = 32
        let fh = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: fx - SidebarText.inset, y: (h - fh) / 2, width: max(0, x - fx + 2 * SidebarText.inset), height: fh)
    }
}

extension FindBarView {
    /// For `cra://debug?findBar=`: the ✕'s square and whether its hover fill shows.
    var closeReadout: String {
        guard let close = buttons.last else { return "close=none" }
        return "close=\(Int(close.frame.width))x\(Int(close.frame.height)) inset=\(Int(bounds.maxX - close.frame.maxX)) hover=\(close.showsHoverFill ? 1 : 0)"
    }

    /// For `cra://debug?findBarHit=`: what a click `dx`, `dy` points (y down) from the ✕'s centre lands on, as AppKit
    /// hit-tests it in the bar; `press` presses the button it hit, as the click would.
    func hit(dx: CGFloat, dy: CGFloat, press: Bool) -> String {
        guard let close = buttons.last else { return "none" }
        let at = NSPoint(x: close.frame.midX + dx, y: close.frame.midY + (isFlipped ? dy : -dy))
        guard let superview, let view = hitTest(convert(at, to: superview)) else { return "none" }
        let names = ["previous", "next", "close"]
        guard let i = buttons.firstIndex(where: { view === $0 || view.isDescendant(of: $0) }) else {
            return view === field || view.isDescendant(of: field) ? "field" : "bar"
        }
        if press { buttons[i].performClick(nil) }
        return names[i]
    }

    /// For scenarios: the pointer over a button, as its tracking area would say (synthetic events don't move it).
    func debugHover(_ index: Int?) {
        for (i, b) in buttons.enumerated() { b.debugSetHovered(i == index) }
    }
}

/// The find bar's ▲, ▼ and ✕ as Arc draws its ✕ (FindBarButtons): a 26 pt square around the glyph that takes the
/// click, and while the pointer is in it a faint rounded fill behind the glyph. The cursor stays the arrow, and the
/// fill comes and goes at once, as Arc's.
final class FindBarButton: NSButton {
    private let onPress: () -> Void
    private var hoverArea: NSTrackingArea?
    private var hovered = false {
        didSet { if hovered != oldValue { updateFill() } }
    }
    var showsHoverFill: Bool { layer?.backgroundColor != nil }

    init(symbol: String, label: String, weight: NSFont.Weight = .regular, onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        image = SidebarSymbols.image(symbol, size: 13, weight: weight)
        contentTintColor = .labelColor
        setButtonType(.momentaryChange)
        target = self
        action = #selector(fire)
        setAccessibilityLabel(label)
        wantsLayer = true
        layer?.cornerRadius = FindBarButtons.cornerRadius
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func fire() { onPress() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
        // The bar moved or came back under a pointer that stood still: no entered or exited event says so.
        if let window {
            hovered = !isHiddenOrHasHiddenAncestor && bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func viewDidHide() {
        super.viewDidHide()
        hovered = false
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFill()
    }
    // The bar's panel may not be key: the first click still presses.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func debugSetHovered(_ on: Bool) { hovered = on }

    private func updateFill() {
        let fill = FindBarButtons.hoverFill(dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = hovered ? NSColor(white: fill.white, alpha: fill.alpha).cgColor : nil
        CATransaction.commit()
    }
}

/// The find bar's own window, just the bar's size, over the page windows. The
/// page-sized overlay panel can't take key and would swallow every click on the page.
final class FindBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: CraMetrics.findBarSize),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        hidesOnDeactivate = false
    }
}
