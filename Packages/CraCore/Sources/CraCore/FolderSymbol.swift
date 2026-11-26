/// The 24 symbols of Arc's folder icon picker, in its order (three rows of eight).
public enum FolderSymbol: String, Codable, CaseIterable {
    case star, bookmark, heart, bolt, triangle, asterisk, bell, lightbulb
    case chat, people, tools, egg, circle, moon, planet, leaf
    case cloud, paw, cutlery, airplane, music, video, code, skull

    /// Folders and Spaces have different names for some of the same Arc icons.
    public var spaceSymbol: String? {
        let name: String
        switch self {
        case .bolt: name = "flash"
        case .asterisk: name = "medical"
        case .bell: name = "notifications"
        case .lightbulb: name = "bulb"
        case .chat: name = "chatBubbleEllipses"
        case .tools: name = "construction"
        case .circle: name = "ellipse"
        case .cutlery: name = "restaurant"
        case .music: name = "musicalNote"
        default: name = rawValue
        }
        return ArcSpaceIcon.symbol(forArcIcon: name)
    }
}
