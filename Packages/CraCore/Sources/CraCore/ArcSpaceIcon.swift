import Foundation

/// An Arc space's icon, read from `customInfo.iconType` in Arc's StorableSidebar.json. Arc's
/// `IconType` has four cases: `emoji_v2` (a string, written beside the older numeric `emoji`), `icon`
/// (a name from the Icon tab of its picker, `SymbolIconType`, e.g. `{"icon": "star"}`) and `symbol`.
public enum ArcSpaceIcon {
    /// What an icon Cra can't read becomes: a space that had an icon keeps one (#252).
    public static let fallback = "🗂️"

    /// The 56 Icon-tab entries in sidebar order. The symbol keys are used by existing
    /// sidebar files. The glyphs are from the bundled Ionicons font.
    public static let picker: [(arc: String, symbol: String, glyph: String)] = [
        ("star", "star.fill", "\u{f53b}"), ("bookmark", "bookmark.fill", "\u{f193}"), ("heart", "heart.fill", "\u{f33d}"), ("flag", "flag.fill", "\u{f2da}"),
        ("flash", "bolt.fill", "\u{f2e3}"), ("triangle", "triangle.fill", "\u{f598}"), ("medical", "asterisk", "\u{f3f7}"), ("notifications", "bell.fill", "\u{f42d}"),
        ("bulb", "lightbulb.fill", "\u{f1a8}"), ("shapes", "triangle.circle.fill", "\u{f517}"), ("grid", "square.grid.2x2.fill", "\u{f31c}"),
        ("apps", "circle.grid.3x3.fill", "\u{f121}"), ("layers", "square.stack.3d.up.fill", "\u{f370}"), ("server", "cylinder.split.1x2.fill", "\u{f511}"),
        ("albums", "archivebox.fill", "\u{f10f}"), ("copy", "square.on.square.fill", "\u{f26b}"),
        ("folder", "folder.fill", "\u{f2f2}"), ("fileTrayFull", "tray.full.fill", "\u{f2c5}"), ("calendar", "calendar", "\u{f1b7}"), ("mail", "envelope.fill", "\u{f3e5}"),
        ("checkbox", "checkmark.square.fill", "\u{f1fc}"), ("document", "doc.fill", "\u{f286}"), ("book", "book.fill", "\u{f190}"),
        ("chatBubbleEllipses", "ellipsis.bubble.fill", "\u{f1f3}"),
        ("people", "person.2.fill", "\u{f451}"), ("terminal", "apple.terminal.fill", "\u{f565}"), ("construction", "wrench.and.screwdriver.fill", "\u{f262}"),
        ("square", "square.fill", "\u{f535}"), ("egg", "oval.portrait.fill", "\u{f29b}"), ("ellipse", "circle.fill", "\u{f29e}"), ("moon", "moon.fill", "\u{f40f}"),
        ("sunny", "sun.max.fill", "\u{f54d}"),
        ("planet", "globe.americas.fill", "\u{f472}"), ("leaf", "leaf.fill", "\u{f373}"), ("cloud", "cloud.fill", "\u{f23b}"), ("paw", "pawprint.fill", "\u{f448}"),
        ("bag", "basket.fill", "\u{f166}"), ("gift", "gift.fill", "\u{f2fe}"), ("bed", "bed.double.fill", "\u{f17b}"), ("restaurant", "fork.knife", "\u{f4e1}"),
        ("barbell", "dumbbell.fill", "\u{f15d}"), ("airplane", "airplane", "\u{f109}"), ("musicalNote", "music.note", "\u{f415}"),
        ("colorPallete", "paintpalette.fill", "\u{f259}"), ("video", "video.fill", "\u{f5a4}"), ("bandage", "bandage.fill", "\u{f157}"),
        ("code", "chevron.left.forwardslash.chevron.right", "\u{f24d}"), ("baseball", "baseball.fill", "\u{f163}"),
        ("cloudOutline", "cloud", "\u{f236}"), ("map", "map.fill", "\u{f3f1}"), ("bonfire", "flame.fill", "\u{f18d}"), ("pizza", "birthday.cake.fill", "\u{f46f}"),
        ("skull", "theatermasks.fill", "\u{f52c}"), ("receipt", "scroll.fill", "\u{f4ba}"), ("thumbsUp", "hand.thumbsup.fill", "\u{f571}"), ("train", "tram.fill", "\u{f586}"),
    ]

    /// Arc's planet, pizza, skull and shapes (a triangle over a circle) have no SF Symbol. A space keeps the stand-in's name from `picker`, which older Cra
    /// and the iPhone draw, and the Mac draws Arc's own Ionicons glyph for it, as Arc does (giladgd, #944). Keyed by the
    /// stand-in, valued by Arc's icon name.
    public static let ioniconStandIns: [String: String] = [
        "globe.americas.fill": "planet", "birthday.cake.fill": "pizza", "theatermasks.fill": "skull",
        "triangle.circle.fill": "shapes",
    ]

    /// Arc's icon name for a stored space symbol the Mac draws from Ionicons, nil for an SF Symbol.
    public static func ionicon(forSymbol name: String) -> String? { ioniconStandIns[name] }

    /// `SymbolIconType` names past the picker's 56. Arc's github, linear and figma are brand marks
    /// with no SF Symbol, so they are left to `fallback`.
    static let extra = ["rss": "dot.radiowaves.up.forward", "search": "magnifyingglass"]

    /// The SF Symbol for an Arc Icon-tab name, nil when Cra has none.
    public static func symbol(forArcIcon name: String) -> String? {
        picker.first { $0.arc == name }?.symbol ?? extra[name]
    }

}
