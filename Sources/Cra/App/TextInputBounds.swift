import AppKit
import Carbon

/// An input method may ask a text field about the character at the caret, and at the end of the text or in an empty
/// field there is none (#2976, Doubao). AppKit answers "which glyph is it" by reading an attribute there without
/// checking the position (`-[NSTextInputContext handleTSMEvent:completionHandler:]`): NSRangeException, which other Mac
/// apps get logged and Chrome's NSApplicationCrashOnExceptions turns into a crash. The text AppKit's handler gets here
/// has no attribute outside itself, so the input method is told there is none.
@MainActor
enum TextInputBounds {
    private static let selector = NSSelectorFromString("attributedStringWithCompletionHandler:")
    private typealias Reply = @convention(block) (NSAttributedString?) -> Void
    private typealias AskIMP = @convention(c) (AnyObject, Selector, @escaping Reply) -> Void
    private static var installed = false

    /// False when AppKit's method is gone or changed, and nothing is taken over.
    @discardableResult
    static func install() -> Bool {
        if installed { return true }
        guard let m = class_getInstanceMethod(NSTextInputContext.self, selector),
              let types = method_getTypeEncoding(m), String(cString: types) == "v24@0:8@?16" else { return false }
        let original = unsafeBitCast(method_getImplementation(m), to: AskIMP.self)
        let block: @convention(block) (AnyObject, @escaping Reply) -> Void = { context, reply in
            original(context, selector) { text in reply(text.map(BoundedText.init(text:))) }
        }
        method_setImplementation(m, imp_implementationWithBlock(block))
        installed = true
        return true
    }

    /// Asks `editor` for the font or the glyph of the character at `index` as macOS asks for an input method (Carbon's
    /// document access events, to AppKit's own handler), and says what came back. For the tests and cra://debug.
    static func debugAsk(_ what: String, of editor: NSTextView, at index: Int) -> String {
        let font = what == "font", handle = NSSelectorFromString("handleTSMEvent:completionHandler:")
        guard let context = editor.inputContext, context.responds(to: handle) else { return "nobody to ask" }
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassTSMDocumentAccess),
                    UInt32(font ? kEventTSMDocumentAccessGetFont : kEventTSMDocumentAccessGetGlyphInfo), 0, 0, &event)
        guard let event else { return "no event" }
        defer { ReleaseEvent(event) }
        var location: CFIndex = index, attributes: UInt32 = 3, limit = CFRange(location: index, length: 1)
        SetEventParameter(event, EventParamName(kEventParamTSMDocAccessSendCharacterIndex), EventParamType(typeCFIndex),
                          MemoryLayout<CFIndex>.size, &location)
        SetEventParameter(event, EventParamName(kEventParamTSMDocAccessRequestedCharacterAttributes),
                          EventParamType(typeUInt32), MemoryLayout<UInt32>.size, &attributes)
        SetEventParameter(event, EventParamName(kEventParamTSMDocAccessSendCharacterRange), EventParamType(typeCFRange),
                          MemoryLayout<CFRange>.size, &limit)
        typealias HandleIMP = @convention(c) (AnyObject, Selector, EventRef, @escaping @convention(block) (Bool) -> Void) -> Void
        var answered = false
        unsafeBitCast(context.method(for: handle), to: HandleIMP.self)(context, handle, event) { _ in answered = true }
        var value: UnsafeRawPointer?
        let status = GetEventParameter(event, EventParamName(font ? kEventParamTSMDocAccessReplyCTFontRef : kEventParamTSMDocAccessReplyCTGlyphInfoRef),
                                       EventParamType(font ? typeCTFontRef : typeCTGlyphInfoRef), nil,
                                       MemoryLayout<UnsafeRawPointer>.size, nil, &value)
        return "\(answered ? "answered" : "no answer"), \(status == noErr && value != nil ? "a" : "no") \(what)"
    }
}

/// `text` itself, not a copy, with no attribute at a position outside it where Foundation raises.
private final class BoundedText: NSAttributedString {
    private let text: NSAttributedString

    init(text: NSAttributedString) {
        self.text = text
        super.init()
    }

    required init?(coder: NSCoder) { nil }
    required init?(pasteboardPropertyList propertyList: Any, ofType type: NSPasteboard.PasteboardType) { nil }

    override var string: String { text.string }
    override var length: Int { text.length }

    override func attributes(at location: Int, effectiveRange range: NSRangePointer?) -> [NSAttributedString.Key: Any] {
        text.attributes(at: location, effectiveRange: range)
    }

    override func attribute(_ name: NSAttributedString.Key, at location: Int, longestEffectiveRange range: NSRangePointer?,
                            in limit: NSRange) -> Any? {
        guard location >= 0, location < length, limit.location >= 0, limit.length >= 0,
              limit.location <= location, limit.length <= length - limit.location else {
            range?.pointee = NSRange(location: NSNotFound, length: 0)
            return nil
        }
        return text.attribute(name, at: location, longestEffectiveRange: range, in: limit)
    }
}
