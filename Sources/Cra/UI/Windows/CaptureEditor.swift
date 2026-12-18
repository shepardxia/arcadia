import AppKit

/// Arc's image editor for a capture (Capture ▸ Edit, `EaselUI.ModalImageEditor`; #851), measured live on Arc 1.174:
/// the page goes dark under a black veil and the capture shows in a card in the middle, a point per pixel, with
/// Easel's seven tools at its bottom left (CaptureEditorLayout). Shapes, arrows, text, pictures and drawing go on it
/// as on an easel. A click on the dark page around the card puts the drawing into the capture and closes the editor;
/// Escape leaves it open, as in Arc.
@MainActor
final class CaptureEditorView: NSView, CaptureEditing {
    private let image: CGImage
    private let card = FlippedCardView()
    private let picture = CALayer()
    let sheet: EaselSheetView
    let toolbar = EaselToolbar()
    /// The editor closed: the capture with what was drawn on it, at the capture's own pixels.
    var onDone: (CGImage) -> Void = { _ in }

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
        setAccessibilityLabel("Edit Capture")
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
        sheet.frame = card.bounds
        toolbar.frame = CaptureEditorLayout.toolbar(in: c.size)
    }

    /// The sheet takes the keys, so a tool's letter picks it.
    func focus() { window?.makeFirstResponder(sheet) }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !card.frame.contains(p) { finish() }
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
        removeFromSuperview()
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
