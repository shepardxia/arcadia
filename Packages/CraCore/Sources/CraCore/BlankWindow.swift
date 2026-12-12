import Foundation

/// Arc's Blank Window (File ▸ Blank Window, ⌃⌘N; GitHub #220): a normal (not incognito) window whose
/// sidebar is its own, on the profile of the space it was opened from (#954). Arc keeps it as a `standalone` sidebar container keyed by the window
/// (`sidebarContext: standalone` in StorableWindows.json, `{standalone: <window id>}` in
/// StorableSidebar.json) beside the global one every other window shares. Seen in Arc 1.172
/// (6 Nov 2026): the header reads "This Window", there are no favorites, no pinned section and no
/// space icons, the command bar opens, and closing the window removes its container. Its + does
/// nothing. "Move to…" lists the spaces; picking one moves the window's tabs to the top of that
/// space's Today, opens its open tab in the main window and closes the Blank Window.
/// Cra gives the window a space of its own that no space list shows (`Space.standaloneWindowID`).
public enum BlankWindow {
    /// The sidebar header, Arc's words.
    public static let title = "This Window"

    /// Standalone windows follow the system. Arc's dark sidebar shows the default two-stop
    /// background through the window material, even though the sidebar has no Space picker.
    private static let previousLight = SpaceTheme(colors: ["#DCDBF3", "#E6E3EF"], intensity: 0.9, noise: 0.08, appearance: "light")
    public static let theme: SpaceTheme = {
        var dark = SpaceThemeVariants.colourless(intensity: 1, noise: 0, appearance: "dark")
        dark.background?.intensity = 1
        var light = SpaceThemeVariants.colourless(intensity: 0.5, noise: 0, appearance: "light")
        light.vibrant = true
        return SpaceTheme(light: light, dark: dark)
    }()
    private static let previousTheme = SpaceTheme(light: previousLight, dark: SpaceTheme(colors: ["#222337", "#2B273A"], intensity: 0.9, noise: 0.08, appearance: "dark"))

    public static func restoredTheme(_ saved: SpaceTheme) -> SpaceTheme {
        if saved == previousTheme { return theme }
        // Prior releases paired the same dark variant with a fixed lavender light background.
        var previous = SpaceTheme(light: previousLight, dark: theme.resolved(systemDark: true))
        if let palette = saved.savedPalette {
            guard palette == theme.savedPalette || palette == SpaceTheme.SavedPalette(primary: SpaceTheme.defaultPrimaryColors, light: [:], dark: [:]) else { return saved }
            previous.savedPalette = palette
        }
        return saved == previous ? theme : saved
    }

    /// The space a new Blank Window shows, with its three containers. `profileID` is the profile of the
    /// space it was opened from (nil: Default): Arc 1.174.3 saves a Blank Window opened from a space on a
    /// second profile with that profile, and one from a space on Default with Default (#954, discussion #728).
    public static func space(window: UUID, at date: Date, id: UUID = UUID(), profileID: UUID? = nil) -> (space: Space, containers: [SidebarItem]) {
        let favorites = SidebarItem.container(.favorites(spaceID: id))
        let pinned = SidebarItem.container(.pinned(spaceID: id))
        let today = SidebarItem.container(.today(spaceID: id))
        let space = Space(id: id, title: title, emoji: "", theme: theme, favoritesContainerID: favorites.id,
                          pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: date,
                          profileID: profileID, standaloneWindowID: window)
        return (space, [favorites, pinned, today])
    }

    /// The order of the spaces a sidebar lists, from a saved file: the saved order, then any
    /// space the order missed. A Blank Window's space is never listed.
    public static func spaceOrder(saved: [UUID], spaces: [Space]) -> [UUID] {
        let listed = spaces.filter { $0.standaloneWindowID == nil }
        var remaining = Set(listed.map(\.id))
        var order = saved.filter { remaining.remove($0) != nil }
        for space in listed where remaining.remove(space.id) != nil { order.append(space.id) }
        return order
    }

    /// Blank Windows' spaces whose window is not among the saved windows (windows.json lost or
    /// reset, or a crash between the two files): they go, as the window would have taken them.
    public static func orphans(spaces: [Space], windows: [WindowSession]) -> Set<UUID> {
        Set(spaces.compactMap { s in
            guard let wid = s.standaloneWindowID else { return nil }
            return windows.contains { $0.id == wid && $0.focusedSpaceID == s.id } ? nil : s.id
        })
    }
}
