import Foundation

/// Arc keeps the open tab in sight when it sits in a closed folder (GitHub #85). Arc 1.171, 2 Nov
/// 2026: picking such a tab (from the command bar, say) leaves the folders closed and lists the
/// tab one level under the outermost closed one, whose glyph gets three dots; Arc's window state
/// keeps it as `expandedItems: [folder: .peeked([tab ids])]`. Opening that folder shows all of it
/// again; closing it keeps only the open tab in sight, as a closed folder always does.
public enum FolderPeek {
    /// The folder a tab is listed under while it is open: the outermost closed one among its
    /// folders, which run from the outermost in. Nil when they are all open.
    public static func host<ID: Hashable>(folders: [ID], isExpanded: (ID) -> Bool) -> ID? {
        folders.first { !isExpanded($0) }
    }

    /// The peeks once `tab` is open; tabs already peeked stay, as in Arc.
    public static func opening<ID: Hashable>(_ tab: ID, folders: [ID], isExpanded: (ID) -> Bool,
                                             peeks: [ID: [ID]]) -> [ID: [ID]] {
        guard let host = host(folders: folders, isExpanded: isExpanded), peeks[host]?.contains(tab) != true else { return peeks }
        var out = peeks
        out[host, default: []].append(tab)
        return out
    }

    /// The peeks once `folder` opens (nothing to keep in sight) or closes (only the open tab,
    /// when it is inside).
    public static func expanding<ID: Hashable>(_ folder: ID, _ expanded: Bool, openTabInside: ID?,
                                               peeks: [ID: [ID]]) -> [ID: [ID]] {
        var out = peeks
        out[folder] = expanded ? nil : openTabInside.map { [$0] }
        return out
    }

    /// Arc treats a peeked folder as already showing children. Clicking it closes it down
    /// to the current tab. A closed folder with no visible children opens.
    public static func clickOpens(expanded: Bool, peeked: Bool = false) -> Bool { !expanded && !peeked }

    /// The peeks once `tab` closes (⌘W) or leaves the sidebar.
    public static func removing<ID: Hashable>(_ tab: ID, peeks: [ID: [ID]]) -> [ID: [ID]] {
        var out: [ID: [ID]] = [:]
        for (folder, tabs) in peeks {
            let kept = tabs.filter { $0 != tab }
            if !kept.isEmpty { out[folder] = kept }
        }
        return out
    }

    /// The rows a closed folder lists under itself: its peeked tabs that are still inside it,
    /// in sidebar order (`tabsInside`, nested folders included).
    public static func listed<ID: Hashable>(in folder: ID, peeks: [ID: [ID]], tabsInside: [ID]) -> [ID] {
        guard let peeked = peeks[folder], !peeked.isEmpty else { return [] }
        let wanted = Set(peeked)
        return tabsInside.filter(wanted.contains)
    }

    /// The tabs a closed folder or group keeps in sight (Discussion #1031): its peeked ones (`listed`), and with Settings ▸
    /// General ▸ "Show loaded tabs in closed folders" on every tab inside it whose page is loaded as well, in sidebar order
    /// (`tabsInside`, nested folders included). A tab put to sleep goes back inside until it loads again. Off is Arc's:
    /// only the peeked ones, and `tabsInside` isn't read. The sidebar's rows and the tabs ⌘W hands over to both come from
    /// here, so a close never skips a row in sight.
    public static func shown<ID: Hashable>(peeked: [ID], showsLoaded: Bool, isLoaded: (ID) -> Bool, tabsInside: () -> [ID]) -> [ID] {
        guard showsLoaded else { return peeked }
        let kept = Set(peeked)
        return tabsInside().filter { kept.contains($0) || isLoaded($0) }
    }

    /// What Arc's − on a closed folder ("Close This Folder", #1493) closes with one press: the tabs it keeps in sight
    /// (`shown`) and every other tab inside it whose page is loaded, in sidebar order (`tabsInside`, nested folders
    /// included). Arc keeps only the open tab in sight, but its − closes the folder's other open tabs as well (gdHabits'
    /// recording, 14 Dec 2026), so none of them comes into sight in its place and asks for another press.
    public static func closedByMinus<ID: Hashable>(inSight: [ID], isLoaded: (ID) -> Bool, tabsInside: [ID]) -> [ID] {
        let kept = Set(inSight)
        return tabsInside.filter { kept.contains($0) || isLoaded($0) }
    }
}

/// A missing entry is a fully closed folder. Arc stores this map in each window's expandedItems.
public enum FolderDisclosure: Codable, Equatable {
    case expanded
    case peeked([UUID])

    public var peekedTabs: [UUID] {
        if case .peeked(let tabs) = self { return tabs }
        return []
    }
}

public extension WindowSession {
    subscript(folder id: UUID) -> FolderDisclosure? {
        get {
            if folders.expandedFolders.contains(id) { return .expanded }
            return folders.peekedFolders[id].map(FolderDisclosure.peeked)
        }
        set {
            folders.setExpanded(id, newValue == .expanded, tabGroup: false)
            if case .peeked(let tabs) = newValue { folders.peekedFolders[id] = tabs }
            else { folders.peekedFolders[id] = nil }
        }
    }

    mutating func peek(tab: UUID, in ancestors: [UUID]) {
        guard let host = FolderPeek.host(folders: ancestors, isExpanded: { self[folder: $0] == .expanded }) else { return }
        var tabs = self[folder: host]?.peekedTabs ?? []
        guard !tabs.contains(tab) else { return }
        tabs.append(tab)
        self[folder: host] = .peeked(tabs)
    }

    mutating func removePeekedTab(_ id: UUID, from ancestors: [UUID]) {
        for folder in ancestors {
            guard case .peeked(let tabs) = self[folder: folder], tabs.contains(id) else { continue }
            let kept = tabs.filter { $0 != id }
            self[folder: folder] = kept.isEmpty ? nil : .peeked(kept)
        }
    }

    mutating func copyFolderDisclosure(_ copies: [UUID: UUID]) {
        for (original, copy) in copies {
            switch self[folder: original] {
            case .expanded: self[folder: copy] = .expanded
            case .peeked(let tabs):
                let mapped = tabs.compactMap { copies[$0] }
                if !mapped.isEmpty { self[folder: copy] = .peeked(mapped) }
            case nil: break
            }
        }
    }
}
