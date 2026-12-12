import AppKit

/// Arc's ModalImageEditor owns an in-memory Easel. Keep the editable objects for
/// this capture so opening Edit again can still move a previously drawn arrow.
@MainActor
final class CaptureImageEditor {
    private let source: Data
    private let size: CGSize
    private var document = Easel()
    private var pictures: [String: Data] = [:]

    init?(data: Data, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return nil }
        source = data
        self.size = size
    }

    func present(over host: NSView, completion: @escaping @MainActor (Data?) -> Void) {
        guard let original = NSBitmapImageRep(data: source)?.cgImage else { completion(nil); return }
        let image = NSImage(cgImage: original, size: size)
        let sheet = EaselSheetView(document: document, backdrop: image, transientPictures: pictures)
        let modal = EaselCaptureEditorView(frame: host.bounds, sheet: sheet, imageSize: size)
        modal.finish = { [weak modal] apply in
            guard let modal else { return }
            modal.window?.makeFirstResponder(sheet)
            var result: Data?
            if apply, sheet.document != self.document {
                if sheet.document.items.isEmpty {
                    result = self.source
                } else if let bitmap = sheet.captureBitmap(over: original) {
                    result = CaptureView.png(bitmap)
                }
                guard result != nil else { NSSound.beep(); return }
                self.document = sheet.document
                // Undo can still restore removed pictures until Done closes this sheet.
                // Only pictures used by the saved annotations are needed on the next edit.
                let used = Set(sheet.document.items.flatMap(Easel.files(of:)))
                self.pictures = sheet.transientPictures?.filter { used.contains($0.key) } ?? [:]
            }
            sheet.closeLives()
            modal.removeFromSuperview()
            completion(result)
        }
        modal.autoresizingMask = [.width, .height]
        host.addSubview(modal)
        modal.layoutSubtreeIfNeeded()
        modal.window?.makeFirstResponder(sheet)
    }
}

@MainActor
private final class EaselCaptureEditorView: NSView {
    private let sheet: EaselSheetView
    private let imageSize: CGSize
    private let canvas = NSView()
    private let toolbar = EaselToolbar()
    private let apply = NSButton(title: "Done", target: nil, action: nil)
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    var finish: ((Bool) -> Void)?

    init(frame: CGRect, sheet: EaselSheetView, imageSize: CGSize) {
        self.sheet = sheet
        self.imageSize = imageSize
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        canvas.wantsLayer = true
        canvas.layer?.cornerCurve = .continuous
        canvas.layer?.cornerRadius = 10
        canvas.layer?.masksToBounds = true
        canvas.addSubview(sheet)
        addSubview(canvas)
        addSubview(toolbar)
        toolbar.bind(to: sheet)
        for button in [cancel, apply] {
            button.bezelStyle = .rounded
            button.target = self
            button.action = #selector(choose(_:))
            button.sizeToFit()
            addSubview(button)
        }
        setAccessibilityElement(false)
        setAccessibilityIdentifier("modalImageEditor")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let margin: CGFloat = 16
        let top = max(apply.frame.height, cancel.frame.height) + 2 * margin
        let room = CGSize(width: max(1, bounds.width - 2 * margin),
                          height: max(1, bounds.height - top - EaselToolbarLayout.height - 2 * margin))
        let zoom = min(room.width / imageSize.width, room.height / imageSize.height, 1)
        let w = imageSize.width * zoom, h = imageSize.height * zoom
        canvas.frame = CGRect(x: (bounds.width - w) / 2, y: top + (room.height - h) / 2, width: w, height: h)
        sheet.frame = canvas.bounds
        sheet.bounds = CGRect(origin: .zero, size: imageSize)
        let tools = CGSize(width: EaselToolbarLayout.width, height: EaselToolbarLayout.height)
        let toolScale = min(1, room.width / tools.width)
        toolbar.frame = CGRect(x: (bounds.width - tools.width * toolScale) / 2,
                               y: bounds.height - tools.height * toolScale - margin,
                               width: tools.width * toolScale, height: tools.height * toolScale)
        toolbar.bounds = CGRect(origin: .zero, size: tools)
        apply.frame.origin = CGPoint(x: bounds.maxX - margin - apply.frame.width, y: margin)
        cancel.frame.origin = CGPoint(x: apply.frame.minX - 6 - cancel.frame.width, y: margin)
    }

    @objc private func choose(_ sender: NSButton) { finish?(sender === apply) }
    override func cancelOperation(_ sender: Any?) { finish?(false) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if command == .command, event.keyCode == 36 { finish?(true); return true }
        if command == .command, event.charactersIgnoringModifiers == "z", !(window?.firstResponder is NSTextView) {
            sheet.undo(nil); return true
        }
        if command == [.shift, .command], event.charactersIgnoringModifiers?.lowercased() == "z", !(window?.firstResponder is NSTextView) {
            sheet.redo(nil); return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
