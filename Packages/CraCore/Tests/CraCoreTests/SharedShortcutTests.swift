import CraCore
import Testing

struct SharedShortcutTests {
    /// ⌘G (Find Next) or ⇧⌘G (Find Previous) shared with New Group with Tab runs New Group with
    /// Tab while groupable sidebar rows are picked and Find is closed, and stays Find Next /
    /// Find Previous otherwise (#2368).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2368"), arguments: [
        // Picked rows, Find closed, browser window: New Group with Tab wins and bypasses the menu bar.
        (["findNext", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false),
         "newGroupWithTab", true),
        (["findPrevious", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false),
         "newGroupWithTab", true),
        // Nothing picked, Find closed: Find stays in front.
        (["findNext", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: false, findOpen: false, littleWindowInFront: false),
         "findNext", false),
        // Rows picked while Find is open: Find stays in front.
        (["findNext", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: true, littleWindowInFront: false),
         "findNext", false),
        (["findPrevious", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: true, littleWindowInFront: false),
         "findPrevious", false),
        // Little Window or Peek in front (even if rows are picked in the browser behind it): Find stays in front.
        (["findNext", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: true),
         "findNext", false),
        // Shared with a non-Find command (e.g. Close Tab or Pin Tab, which act on picks themselves): first command stays.
        (["closeTab", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false),
         "closeTab", false),
        (["pinTab", "newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false),
         "pinTab", false),
        // Unique shortcut on New Group with Tab: runs even with nothing picked, without bypassing the menu bar.
        (["newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: false, findOpen: false, littleWindowInFront: false),
         "newGroupWithTab", false),
        (["newGroupWithTab"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: true, littleWindowInFront: false),
         "newGroupWithTab", false),
        // Single Find match or empty match list.
        (["findNext"], SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false),
         "findNext", false),
        ([], SharedShortcut.Context(canGroupPickedRows: true, findOpen: false, littleWindowInFront: false),
         nil, false),
    ] as [([String], SharedShortcut.Context, String?, Bool)])
    func sharedNewGroupWithTabResolvesByContext(matching: [String], context: SharedShortcut.Context,
                                                expected: String?, bypasses: Bool) {
        let chosen = SharedShortcut.pick(from: matching, context: context)
        #expect(chosen == expected)
        if let chosen {
            #expect(SharedShortcut.bypassesMenuBar(chosen: chosen, matching: matching) == bypasses)
        }
    }

    /// Keys the user gave a command (`own`) run it before a command listed earlier that has them by default.
    @Test(arguments: [
        (["addRightSplit", "recentTab"], ["recentTab"], "recentTab", true),
        // Both have the keys by default, or the user gave them to both: the first command stays.
        (["addRightSplit", "recentTab"], [], "addRightSplit", false),
        (["addRightSplit", "recentTab"], ["addRightSplit", "recentTab"], "addRightSplit", false),
        (["addRightSplit", "recentTab"], ["addRightSplit"], "addRightSplit", false),
        // New Group with Tab has no default, so its keys are always the user's: picked rows decide for it, as before.
        (["findNext", "newGroupWithTab"], ["newGroupWithTab"], "findNext", false),
        (["closeTab", "newGroupWithTab"], ["newGroupWithTab"], "closeTab", false),
        (["findNext", "newGroupWithTab", "recentTab"], ["newGroupWithTab", "recentTab"], "recentTab", true),
    ] as [([String], Set<String>, String, Bool)])
    func theUsersOwnKeysComeBeforeADefault(matching: [String], own: Set<String>, expected: String, bypasses: Bool) {
        #expect(SharedShortcut.pick(from: matching, own: own, context: .init()) == expected)
        #expect(SharedShortcut.bypassesMenuBar(chosen: expected, matching: matching) == bypasses)
    }

    @Test func pickedRowsStillGroupOnASharedFindKey() {
        #expect(SharedShortcut.pick(from: ["findNext", "newGroupWithTab"], own: ["newGroupWithTab"],
                                    context: .init(canGroupPickedRows: true)) == "newGroupWithTab")
    }
}
