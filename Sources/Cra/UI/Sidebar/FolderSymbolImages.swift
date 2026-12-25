import AppKit
import CoreText

extension FolderSymbol {
    var title: String {
        switch self {
        case .star: return L10n.tr("Star")
        case .bookmark: return L10n.tr("Bookmark")
        case .heart: return L10n.tr("Heart")
        case .bolt: return L10n.tr("Lightning")
        case .triangle: return L10n.tr("Triangle")
        case .asterisk: return L10n.tr("Asterisk")
        case .bell: return L10n.tr("Bell")
        case .lightbulb: return L10n.tr("Lightbulb")
        case .chat: return L10n.tr("Chat")
        case .people: return L10n.tr("People")
        case .tools: return L10n.tr("Tools")
        case .egg: return L10n.tr("Egg")
        case .circle: return L10n.tr("Circle")
        case .moon: return L10n.tr("Moon")
        case .planet: return L10n.tr("Planet")
        case .leaf: return L10n.tr("Leaf")
        case .cloud: return L10n.tr("Cloud")
        case .paw: return L10n.tr("Paw")
        case .cutlery: return L10n.tr("Cutlery")
        case .airplane: return L10n.tr("Airplane")
        case .music: return L10n.tr("Music")
        case .video: return L10n.tr("Video")
        case .code: return L10n.tr("Code")
        case .skull: return L10n.tr("Skull")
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
