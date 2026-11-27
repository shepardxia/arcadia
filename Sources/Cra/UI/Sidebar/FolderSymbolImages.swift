import AppKit
import CoreText

extension FolderSymbol {
    var title: String {
        switch self {
        case .star: return "Star"
        case .bookmark: return "Bookmark"
        case .heart: return "Heart"
        case .bolt: return "Lightning"
        case .triangle: return "Triangle"
        case .asterisk: return "Asterisk"
        case .bell: return "Bell"
        case .lightbulb: return "Lightbulb"
        case .chat: return "Chat"
        case .people: return "People"
        case .tools: return "Tools"
        case .egg: return "Egg"
        case .circle: return "Circle"
        case .moon: return "Moon"
        case .planet: return "Planet"
        case .leaf: return "Leaf"
        case .cloud: return "Cloud"
        case .paw: return "Paw"
        case .cutlery: return "Cutlery"
        case .airplane: return "Airplane"
        case .music: return "Music"
        case .video: return "Video"
        case .code: return "Code"
        case .skull: return "Skull"
        }
    }

    var image: NSImage { IoniconImage.image(for: spaceSymbol!, points: 16)! }
}

/// The folder emblem and the Space picker both draw Arc's bundled Ionicons.
enum IoniconImage {
    private static let characters = Dictionary(uniqueKeysWithValues: ArcSpaceIcon.picker.map { ($0.symbol, $0.glyph) })
    private static let cache = NSCache<NSString, NSImage>()
    private static let font = BundledSymbolFont(named: "Ionicons")

    static func image(for symbol: String, points: CGFloat) -> NSImage? {
        guard let character = characters[symbol] else { return nil }
        let key = "\(symbol)@\(points)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let image = font.image(character, points: points)
        cache.setObject(image, forKey: key)
        return image
    }
}
