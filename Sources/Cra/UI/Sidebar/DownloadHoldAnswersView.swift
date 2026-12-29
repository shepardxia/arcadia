import AppKit

/// A held download's Keep and Discard (#3051), on its row in the list over the Library button, on Library ▸ Downloads and
/// on a Little Window's card. Which of them show is CraCore's DownloadHold.
@MainActor
final class DownloadHoldAnswersView: NSView {
    private var download: DownloadList.Live?
    private var buttons: [(answer: DownloadHold.Answer, view: DownloadHoldButton)] = []

    init() {
        super.init(frame: .zero)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// What it takes across; its buttons are as wide as their words.
    var width: CGFloat {
        buttons.reduce(0) { $0 + $1.view.width } + DownloadHoldButtons.gap * CGFloat(max(0, buttons.count - 1))
    }

    /// Hidden for a download that isn't held. True when its buttons changed, so the row lays out again.
    @discardableResult
    func show(_ live: DownloadList.Live?, dark: Bool) -> Bool {
        let held = live.flatMap { if case .held(let hold) = $0.row { hold } else { nil } }
        download = held == nil ? nil : live
        let answers = held?.rowAnswers ?? []
        let changed = answers != buttons.map(\.answer)
        if changed {
            buttons.forEach { $0.view.removeFromSuperview() }
            buttons = answers.map { answer in
                let b = DownloadHoldButton(answer)
                b.onPress = { [weak self] in self?.press(answer) }
                addSubview(b)
                return (answer, b)
            }
            isHidden = answers.isEmpty
            needsLayout = true
        }
        for b in buttons { b.view.dark = dark }
        return changed
    }

    private func press(_ answer: DownloadHold.Answer) {
        guard let download else { return }
        DownloadHistory.shared.answer(download, answer)
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for b in buttons {
            b.view.frame = NSRect(x: x, y: 0, width: b.view.width, height: bounds.height)
            x = b.view.frame.maxX + DownloadHoldButtons.gap
        }
    }

    // MARK: Scenarios

    /// " answers=keep,discard" for a held download, nothing for another.
    var debugReadout: String { buttons.isEmpty ? "" : " answers=" + buttons.map { "\($0.answer)" }.joined(separator: ",") }

    /// The button, as a click sends it; false when the row doesn't offer that answer.
    func debugPress(_ name: String) -> Bool {
        guard let b = buttons.first(where: { "\($0.answer)" == name }) else { return false }
        b.view.onPress()
        return true
    }
}

/// One answer: its word on the row's hover wash, darker under the pointer.
@MainActor
private final class DownloadHoldButton: NSView, PointerHovering {
    var onPress: () -> Void = {}
    var dark = false { didSet { if dark != oldValue { refresh() } } }
    private let label = NSTextField.sidebarLabel(size: Design.TypeSize.tooltip, weight: .medium)
    private var down = false { didSet { if down != oldValue { refresh() } } }
    private(set) var pointerHovered = false { didSet { if pointerHovered != oldValue { refresh() } } }
    let width: CGFloat

    init(_ answer: DownloadHold.Answer) {
        label.stringValue = answer.title
        width = ceil(label.intrinsicContentSize.width) - 2 * SidebarText.inset + 2 * DownloadHoldButtons.padding
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = DownloadHoldButtons.corner
        layer?.cornerCurve = .continuous
        label.alignment = .center
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(DownloadMenu.title(answer.menuAction, kind: nil, fileName: ""))
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func refresh() {
        func color(_ f: Design.Ink.Fill) -> NSColor { NSColor(white: f.white, alpha: f.alpha) }
        label.textColor = color(Design.Ink.text(.primary, light: !dark))
        SidebarHoverFade.fill(color(DownloadHoldButtons.fill(hovered: pointerHovered || down, light: !dark)).cgColor, on: layer, fade: .button)
    }

    override func layout() {
        super.layout()
        let h = ceil(label.intrinsicContentSize.height)
        label.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
    }

    override func viewDidHide() { pointerHovered = false }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackPointer() }
    override func mouseEntered(with event: NSEvent) { pointerHovered = true }
    override func mouseExited(with event: NSEvent) { pointerHovered = false }
    func pointerHoverChecked(_ inside: Bool) { pointerHovered = inside }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) { down = true }
    override func mouseUp(with event: NSEvent) {
        defer { down = false }
        guard down, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPress()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}
