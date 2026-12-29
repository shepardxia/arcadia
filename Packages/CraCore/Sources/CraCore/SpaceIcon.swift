import Foundation

/// A space's icon: an emoji, an SF Symbol from the Icon tab (Arc's 56 plus Cra's extras), a picture
/// the user chose, or none (Remove Icon). sidebar.json keeps it as `emoji`, `symbol` and
/// `iconImage`, never more than one: a symbol or picture leaves `emoji` empty.
public enum SpaceIcon: Hashable, Sendable {
    case emoji(String)
    case symbol(String)
    /// PNG bytes of a user-chosen picture, scaled small by the app.
    case image(Data)
    case none

    /// What New Space starts with.
    public static let newSpace = SpaceIcon.emoji("🌱")

    /// The stored fields: a picture wins over a symbol, and a symbol over an emoji beside it.
    public init(emoji: String, symbol: String?, image: Data? = nil) {
        if let image, !image.isEmpty { self = .image(image) }
        else if let symbol, !symbol.isEmpty { self = .symbol(symbol) } else if emoji.isEmpty { self = .none } else { self = .emoji(emoji) }
    }

    /// `Space.emoji`: empty for a symbol, a picture or no icon.
    public var emoji: String {
        if case .emoji(let e) = self { return e }
        return ""
    }

    /// `Space.symbol`.
    public var symbol: String? {
        if case .symbol(let s) = self { return s }
        return nil
    }

    /// `Space.iconImage`.
    public var image: Data? {
        if case .image(let d) = self { return d }
        return nil
    }
}

extension Space {
    /// Reading and writing both fields at once, so an emoji and a symbol never stack (#205).
    public var icon: SpaceIcon {
        get { SpaceIcon(emoji: emoji, symbol: symbol, image: iconImage) }
        set {
            emoji = newValue.emoji
            symbol = newValue.symbol
            // It described the picture that goes; the caller says it again for the new one (SpaceIconImage.setPicture).
            if iconImage != newValue.image { iconImageTinted = nil }
            iconImage = newValue.image
        }
    }

    /// The name as a menu lists it: the emoji first when there is one, so a space with a symbol,
    /// a picture or no icon (a dot in the dock) has no gap in front of its name.
    public var labeled: String { emoji.isEmpty ? title : "\(emoji) \(title)" }
}

extension TabCustomIcon {
    /// The cache key's prefix for a pick from Change Icon…'s picker (#640); nil for Remove, which goes back to
    /// the site's icon.
    public static func keyPrefix(for icon: SpaceIcon) -> String? {
        switch icon {
        case .emoji: emojiPrefix
        case .symbol: symbolPrefix
        case .image: imagePrefix
        case .none: nil
        }
    }

    /// What a new key for `icon` starts with, a fresh UUID after it: its kind, then the emoji or the symbol's name, so
    /// Change Icon… can open on what was picked ("custom-symbol-star.fill-<uuid>"). nil for Remove.
    public static func keyStart(for icon: SpaceIcon) -> String? {
        switch icon {
        case .emoji(let emoji): "\(emojiPrefix)\(emoji)-"
        case .symbol(let name): "\(symbolPrefix)\(name)-"
        case .image, .none: keyPrefix(for: icon)
        }
    }

    /// The emoji or symbol a key was made for (`keyStart`). `.none` for a picture, and for a key from before keys said it.
    public static func pick(of key: String) -> SpaceIcon {
        guard let prefix = [emojiPrefix, symbolPrefix].first(where: { key.hasPrefix($0) }),
              UUID(uuidString: String(key.suffix(36))) != nil else { return .none }
        let name = key.dropFirst(prefix.count).dropLast(36)
        guard name.count > 1, name.hasSuffix("-") else { return .none }
        return prefix == emojiPrefix ? .emoji(String(name.dropLast())) : .symbol(String(name.dropLast()))
    }

    /// A new key of the same kind and pick as `key`, for a copy of its picture: a group's Duplicate gives its copy a
    /// picture of its own (TabGroupEdits.Duplicate.icons), so a later pick on either one throws away only its own.
    public static func copyKey(of key: String) -> String {
        let start = keyStart(for: pick(of: key)) ?? [emojiPrefix, symbolPrefix].first { key.hasPrefix($0) } ?? imagePrefix
        return start + UUID().uuidString.lowercased()
    }
}

extension ArcSpaceIcon {
    /// The icon of an Arc space with this `iconType`. No `iconType` is Remove Icon in Arc, a dot in
    /// its dock, and stays icon-less (#252). `symbolExists` says whether macOS has an SF Symbol of
    /// that name, for Arc's `symbol` case, which names one directly.
    public static func icon(_ iconType: [String: Any]?, symbolExists: (String) -> Bool) -> SpaceIcon {
        guard let iconType else { return .none }
        if let e = iconType["emoji_v2"] as? String { return SpaceIcon(emoji: e, symbol: nil) }
        if let code = iconType["emoji"] as? Int, let scalar = UnicodeScalar(code) { return .emoji(String(Character(scalar))) }
        if let name = iconType["icon"] as? String, let symbol = symbol(forArcIcon: name) { return .symbol(symbol) }
        if let name = iconType["symbol"] as? String, !name.isEmpty, symbolExists(name) { return .symbol(name) }
        return .emoji(fallback)
    }
}

extension SpaceIcon {
    public static let pickerSymbols = ArcSpaceIcon.picker.map(\.symbol)
}
