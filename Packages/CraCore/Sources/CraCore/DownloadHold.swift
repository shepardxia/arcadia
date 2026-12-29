import CoreGraphics

/// Why Chromium holds a download that has all its bytes: it finishes only once someone keeps it (#3051). The raw values
/// are CraEngine.h's CraDownloadHold.
public enum DownloadHold: Int, CaseIterable, Equatable, Sendable {
    /// It came over http, or from a page that did.
    case insecure = 1
    case dangerous = 2
    /// A policy forbids it: Chrome offers no Keep for it, so neither does Cra.
    case blocked = 3

    /// The reason an engine gives. One this app doesn't know gets the strictest answer.
    public init(reason: Int) { self = DownloadHold(rawValue: reason) ?? .blocked }

    /// The row's status line.
    public var text: String {
        switch self {
        case .insecure: L10n.tr("Insecure download")
        case .dangerous: L10n.tr("Dangerous download")
        case .blocked: L10n.tr("Blocked download")
        }
    }

    public enum Answer: Equatable, Sendable {
        case keep, discard

        /// The row's button; the menu's item has the longer title (DownloadMenu).
        public var title: String { self == .keep ? L10n.tr("Keep") : L10n.tr("Discard") }
        public var menuAction: DownloadMenu.Action { self == .keep ? .keep : .discard }
    }

    /// What the row offers, left to right. Keeping a dangerous file takes the menu.
    public var rowAnswers: [Answer] { self == .insecure ? [.keep, .discard] : [.discard] }
    public var menuAnswers: [Answer] { self == .blocked ? [.discard] : [.keep, .discard] }
    /// Library ▸ Downloads' ••• on hover: only where its menu has more than the row, whose words need the room.
    public var showsMore: Bool { menuAnswers != rowAnswers }
}

/// The row's Keep and Discard (#3051). Arc has none: they take the ✕'s height, corner and inset (DownloadsTrayRow).
public enum DownloadHoldButtons {
    public static let height = DownloadsTrayRow.cancelBox
    public static let corner = DownloadsTrayRow.cancelCorner
    public static let padding: CGFloat = 8
    public static let gap: CGFloat = 4
    /// At rest a row's hover wash, so they read as buttons; under the pointer the Library row actions' 13 %.
    public static func fill(hovered: Bool, light: Bool) -> Design.Ink.Fill {
        hovered ? .init(white: light ? 0 : 1, alpha: 0.13) : Design.Ink.rowHover(light: light)
    }
}
