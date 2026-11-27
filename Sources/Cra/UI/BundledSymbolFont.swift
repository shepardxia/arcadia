import AppKit
import CoreText

/// A font-backed template keeps its vector outlines at every display scale.
struct BundledSymbolFont {
    private let font: CGFont

    init(named name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "fonts"),
              let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider) else {
            preconditionFailure("Missing or invalid icon font: \(name)")
        }
        self.font = font
    }

    func image(_ character: String, points: CGFloat) -> NSImage {
        let face = CTFontCreateWithGraphicsFont(font, points, nil, nil) as NSFont
        let text = NSAttributedString(string: character, attributes: [.font: face, .foregroundColor: NSColor.black])
        let image = NSImage(size: NSSize(width: points, height: points), flipped: false) { bounds in
            let size = text.size()
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
            return true
        }
        image.isTemplate = true
        return image
    }
}

enum IcoMoonSymbols {
    private static let font = BundledSymbolFont(named: "IcoMoon")
    private static let search = font.image("\u{e9cc}", points: 14)
    private static let globe = font.image("\u{e978}", points: 14)
    static let findSearch = font.image("\u{e9cc}", points: 15)
    static let littleToolbarSearch = font.image("\u{e9cc}", points: 16)
    static let littleToolbarCopy = font.image("\u{e98a}", points: 16)

    static func commandBarImage(_ name: String) -> NSImage? {
        switch name {
        case "magnifyingglass": return search
        case "globe": return globe
        default: return nil
        }
    }
}
