import AppKit

/// Address selection and caret colours follow the Space. Give the address its own editor
/// so switching fields leaves the window's shared editor in its system colours.
final class AddressTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { AddressCell.self }
        set {}
    }

    private final class AddressCell: NSTextFieldCell {
        private lazy var editor: NSTextView = {
            let view = NSTextView(frame: .zero)
            view.isFieldEditor = true
            return view
        }()

        override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
    }
}
