import AppKit

/// What an input method asks a native text field about a character, sent as macOS sends it (Carbon's document access
/// events) to AppKit's own handler. A process of its own per question: on unfixed code AppKit raises.
@main
enum TextInputBoundsTests {
    private static var checks = 0

    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--ask") { return ask(arguments[i + 1], text: arguments[i + 2], at: Int(arguments[i + 3])!) }
        anInputMethodMayAskPastTheEndOfTheText()
        print("Text input bounds: \(checks) checks passed")
    }

    // promise: #2976
    @MainActor
    private static func anInputMethodMayAskPastTheEndOfTheText() {
        for (text, index) in [("", 0), ("ab", 2), ("ab", 3), ("花束", 2)] {
            check(run("glyph", text, index) == "answered, no glyph", "glyph at \(index) of \"\(text)\"")
            check(run("font", text, index) == "answered, a font", "font at \(index) of \"\(text)\"")
        }
        check(run("glyph", "ab", 1) == "answered, no glyph", "a plain character has no glyph of its own")
        check(run("glyph", "special", 1) == "answered, a glyph", "a character's own glyph is still told")
        check(run("font", "ab", 1) == "answered, a font", "a character's font is still told")
    }

    @MainActor
    private static func ask(_ what: String, text: String, at index: Int) {
        _ = NSApplication.shared
        guard TextInputBounds.install() else { return print("AppKit's method changed") }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .titled, backing: .buffered, defer: false)
        let field = NSTextField(string: text)
        field.allowsEditingTextAttributes = true
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        let editor = field.currentEditor() as! NSTextView
        if text == "special" {
            let font = NSFont.systemFont(ofSize: 13)
            let glyph = NSGlyphInfo(cgGlyph: 5, for: font, baseString: "p")!
            editor.textStorage?.addAttributes([.glyphInfo: glyph, .font: font], range: NSRange(location: 1, length: 1))
        }
        print(TextInputBounds.debugAsk(what, of: editor, at: index))
    }

    private static func run(_ what: String, _ text: String, _ index: Int) -> String {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--ask", what, text, String(index)]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "did not start: \(error)" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return "crashed (\(process.terminationStatus))" }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func check(_ passed: Bool, _ what: String) {
        guard passed else {
            print("FAILED: \(what)")
            exit(1)
        }
        checks += 1
    }
}
