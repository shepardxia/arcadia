import Foundation

/// The pane count policy shared by split commands, menus and drop targets.
public enum SplitPaneLimit {
    /// Arc's most panes in one split.
    public static let arc = 4
    /// Every representable pane count is allowed with “More than four panes in a split” on.
    public static let more = Int.max

    /// The most panes a split holds, with "More than four panes in a split" `morePanes`.
    public static func maximum(morePanes: Bool) -> Int { morePanes ? more : arc }

    /// Whether a split of `panes` takes one more.
    public static func canAdd(to panes: Int, morePanes: Bool) -> Bool { panes < maximum(morePanes: morePanes) }

    /// Where a link asked for in Split View goes.
    public enum LinkPlace: Equatable, Sendable {
        /// A new pane of the split.
        case pane
        /// A tab behind the page, where a ⌘-clicked link's goes, under "Cannot Add New Pane".
        case tabBehind
    }

    /// Where a link asked for in Split View from a split of `panes` (1: a tab on its own) goes: a pane while the split
    /// takes one more, else a tab behind the page. Arc 1.178 opens an Option-clicked link in a split of four so, with its
    /// "Cannot Add New Pane" (measured 16 Dec 2026, #1771); Cra said that and opened nothing.
    public static func link(into panes: Int, morePanes: Bool) -> LinkPlace {
        canAdd(to: panes, morePanes: morePanes) ? .pane : .tabBehind
    }
}
