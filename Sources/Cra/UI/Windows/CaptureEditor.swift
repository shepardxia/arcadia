import AppKit

/// Arc's image editor for a capture (Capture ▸ Edit, `EaselUI.ModalImageEditor`; #851), measured live on Arc 1.174:
/// the page goes dark under a black veil and the capture shows in a card in the middle, a point per pixel, with
/// Easel's seven tools at its bottom left (CaptureEditorLayout). Shapes, arrows, text, pictures and drawing go on it
/// as on an easel. A click on the dark page around the card puts the drawing into the capture and closes the editor;
/// Escape leaves it open, as in Arc. The card comes out of the capture and goes back into it (CaptureEditorMotion, #2154).
@MainActor
final class CaptureEditorView: NSView, CaptureEditing {
    private let image: CGImage
    private let card = FlippedCardView()
    private let picture = CALayer()
    let sheet: EaselSheetView
    let toolbar = EaselToolbar()
    /// The editor closed: the capture with what was drawn on it, at the capture's own pixels.
    var onDone: (CGImage) -> Void = { _ in }
    /// Where the capture shows; nil: the editor comes and goes at once.
    private var capture: NSRect?
    /// The card is on its way back into the capture.
    private(set) var isClosing = false

    init(frame: NSRect, image: CGImage) {
        self.image = image
        sheet = EaselSheetView(document: Easel(title: ""), transientPictures: [:])
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0, alpha: CaptureEditorLayout.veil).cgColor
        card.wantsLayer = true
        card.layer?.cornerRadius = CaptureEditorLayout.cornerRadius
        card.layer?.masksToBounds = true
        picture.contents = image
        picture.contentsGravity = .resize
        card.layer?.addSublayer(picture)
        sheet.editsImage = true
        card.addSubview(sheet)
        toolbar.showsDuplicate = false
        card.addSubview(toolbar)
        addSubview(card)
        toolbar.bind(to: sheet)
        setAccessibilityLabel(L10n.tr("Edit Capture"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var cardFrame: NSRect { card.frame }

    override func layout() {
        super.layout()
        let c = CaptureEditorLayout.card(pixels: CGSize(width: image.width, height: image.height), in: bounds.size)
        card.frame = c
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = card.bounds
        CATransaction.commit()
        let bar = CaptureEditorLayout.toolbar(in: c.size)
        toolbar.frame = bar
        sheet.avoidedRect = bar
        sheet.frame = card.bounds
    }

    /// The sheet takes the keys, so a tool's letter picks it.
    func focus() { window?.makeFirstResponder(sheet) }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !card.frame.contains(p) { finish() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return isClosing && hit != nil ? self : hit
    }

    func open(from capture: NSRect) {
        self.capture = capture
        isClosing = false
        glide(out: true)
    }

    /// cra://debug?captureEditor=: "type:<text>" types it in a new text box in the middle of the capture, "done" is the click
    /// beside the card. Then "from=40,40 320x200 card=…  gliding=0 text=0,0 320x58 ink=#FFFFFF lines=2".
    func debug(_ command: String) -> String {
        if command.hasPrefix("type:") { sheet.debugType(String(command.dropFirst(5))) }
        if command == "done" { finish() }
        func words(_ r: NSRect) -> String { "\(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))" }
        let gliding = card.layer?.animation(forKey: "glide") != nil
        return "from=\(capture.map(words) ?? "-") card=\(words(card.frame)) gliding=\(gliding ? 1 : 0) \(sheet.debugText)"
    }

    /// The card between the capture and the middle, and the veil with it. False when there is nothing to show it on.
    @discardableResult
    private func glide(out: Bool) -> Bool {
        guard let capture, window != nil, !ReduceMotion.isOn, let layer, let moving = card.layer, card.frame.width > 0 else { return false }
        let at = CGPoint(x: (moving.position.x - card.frame.minX) / card.frame.width, y: (moving.position.y - card.frame.minY) / card.frame.height)
        let o = CaptureEditorMotion.offset(of: card.frame, over: capture, anchor: at)
        let over = CATransform3DScale(CATransform3DMakeTranslation(o.dx, o.dy, 0), o.scaleX, o.scaleY, 1)
        let clear = NSColor.clear.cgColor, veil = NSColor(white: 0, alpha: CaptureEditorLayout.veil).cgColor
        // Interrupted, each goes on from where it is.
        let card = moving.animation(forKey: "glide") == nil ? nil : moving.presentation()?.transform
        let dark = layer.animation(forKey: "glide") == nil ? nil : layer.presentation()?.backgroundColor
        moving.add(Self.spring("transform", from: NSValue(caTransform3D: card ?? (out ? over : CATransform3DIdentity)),
                               to: NSValue(caTransform3D: out ? CATransform3DIdentity : over), stays: !out), forKey: "glide")
        layer.add(Self.spring("backgroundColor", from: dark ?? (out ? clear : veil), to: out ? veil : clear, stays: !out), forKey: "glide")
        return true
    }

    private static func spring(_ key: String, from: Any, to: Any, stays: Bool) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: key)
        (spring.mass, spring.stiffness, spring.damping) = (1, CaptureEditorMotion.stiffness, CaptureEditorMotion.friction)
        (spring.fromValue, spring.toValue) = (from, to)
        spring.duration = spring.settlingDuration
        if stays { (spring.fillMode, spring.isRemovedOnCompletion) = (.forwards, false) }
        return spring
    }

    private func stopGlide() {
        card.layer?.removeAnimation(forKey: "glide")
        layer?.removeAnimation(forKey: "glide")
    }

    // Escape, and keys the sheet doesn't take, stay in the editor rather than ending the capture.
    override func keyDown(with event: NSEvent) {}
    override func cancelOperation(_ sender: Any?) {}

    /// Puts the drawing into the capture and closes (the click on the dark page, or the test hook).
    func finish() {
        guard superview != nil else { return }
        window?.makeFirstResponder(sheet)
        sheet.clearPicks()
        guard let edited = sheet.document.items.isEmpty ? image : sheet.captureBitmap(over: image) else {
            NSSound.beep()
            return
        }
        sheet.closeLives()
        guard glide(out: false) else { return close(with: edited) }
        isClosing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + CaptureEditorMotion.duration) { [weak self] in
            // The capture may have ended meanwhile (discard).
            guard let self, self.isClosing else { return }
            self.close(with: edited)
        }
    }

    private func close(with edited: CGImage) {
        isClosing = false
        removeFromSuperview()
        stopGlide()
        onDone(edited)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if keys == .command, event.keyCode == 36 { finish(); return true }
        if !(window?.firstResponder is NSTextView), event.charactersIgnoringModifiers?.lowercased() == "z" {
            if keys == .command { sheet.undo(nil); return true }
            if keys == [.shift, .command] { sheet.redo(nil); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class FlippedCardView: NSView {
    override var isFlipped: Bool { true }
}
