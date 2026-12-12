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
}
