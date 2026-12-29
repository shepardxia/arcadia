import AppKit
import CryptoKit
import Foundation

// Importers read Arc's and Dia's on-disk stores (see docs/arc-reverse-engineering.md)
// into a neutral ImportPlan that the store applies.

struct ImportedItem {
    var customTitle: String?
    var pageTitle: String = ""
    var url: String?
    var split: ImportedSplit?

    var isTabGroup = false
    var isContainer: Bool { isFolder || isTabGroup || split != nil }
    var isFolder = false
    var children: [ImportedItem] = []
    var createdAt = Date()
    /// Cached favicon file in the source browser, if any.
    var faviconPath: String?
    /// A live folder's source and filter (Arc's GitHub live folder, #215): it keeps refreshing.
    var liveFolder: LiveFolderData?
    /// An imported folder's custom icon (Arc: `data.list.customInfo.iconType`).
    var folderIconPick: FolderIconPick? = nil
    /// The live item a tab in a live folder stands for (Arc: `liveItemID.url`).
    var liveItemURL: String?
    /// The source's list a favorite came from, when it isn't its space's (Arc: the Top Apps
    /// container a space shows or borrows). The favorites tile counts each list once.
    var favoritesList: String?
    var arcItemID: String?
    var referrerID: String?
    var activeBeforeCreationID: String?
    var unread = false
    var folderSymbol: FolderSymbol?
    var sessionTabID: Int32?
    var sessionHistory: PageHistory?
    var currentPage: (url: String, title: String)?
}

struct ImportedSplit {
    var orientation: SplitOrientation
    var focusIndex: Int?
    var widths: [Double?]
    var icon: SpaceIcon
}


struct ImportedSpace {
    var sourceID: String? = nil
    var title: String
    var emoji: String
    /// An SF Symbol shown instead of `emoji` (then empty): Arc's Icon-tab glyphs.
    var symbol: String? = nil
    var theme: SpaceTheme?
    /// The space's own favorites (Arc: the top apps of the space's profile).
    var favorites: [ImportedItem] = []
    var pinned: [ImportedItem] = []
    var today: [ImportedItem] = []
    /// The source browser's profile the space was on, when it is not Default (Arc, GitHub #131).
    var profile: ImportedProfile?
    /// The source's list `favorites` is, when spaces share it (Zen's Essentials, Yab's shared tiles);
    /// nil for the space's own. A favorite's own `favoritesList` comes first.
    var favoritesList: String?
    /// What the importer left out of this space, listed after the import.
    var skipped: [ImportSkip] = []
    /// The source profile folder the space's tabs come from, when `profile` doesn't say (Chrome's and
    /// Dia's spaces land on Default whatever their profile): its History's typed addresses come along (#809).
    var historyFolder: String? = nil

    /// The source profile folder whose History holds what was typed in this space.
    var historySource: String { historyFolder ?? profile?.folder ?? "Default" }
}

/// A source profile whose typed addresses an import brings (#809), and the Cra profile they go on (nil: Default).
struct ImportHistorySource: Hashable {
    var folder: String
    var profile: UUID?
}

/// A Chromium profile of the source browser: its folder under `User Data` and the name it shows.
struct ImportedProfile: Hashable {
    var folder: String
    var name: String
}

enum ImportedArchiveOrigin: Equatable {
    case spaceID(String), spaceTitle(String), littleArc, unassigned
}

struct ImportedArchiveEntry {
    var arcItemID: String? = nil
    var customTitle: String?
    var pageTitle: String
    var url: String
    var archivedAt: Date
    var reason: ArchiveReason
    var origin: ImportedArchiveOrigin
    /// Cached favicon file in the source browser, if any.
    var faviconPath: String? = nil
}

/// Arc stores a Space ID in an Air Traffic Control destination. An older Cra import
/// may have retained only the title, before importedArcSpaceID was saved.
struct ImportedRouteSpace {
    let id: String
    let legacyTitle: String?
}

enum ImportedLinkDestination {
    case mostRecentSpace
    case space(ImportedRouteSpace)
    case littleWindow(ImportedRouteSpace?)
}

struct ImportedLinkRoute {
    var match: LinkMatchStyle
    var text: String
    var destination: ImportedLinkDestination
}

/// The profile folder picked for a site in a Little Arc.
struct ImportedSiteProfile: Equatable {
    var site: String
    var folder: String
}

struct ImportedSettings {
    var autoArchive: AutoArchiveThreshold?
    var stayOnTop: Bool?
    var sidebarVisibleInNewWindows: Bool?
    var sidebarVisible: Bool?
    var newWindowSidebarWidth: Double?
    var sidebarWidth: Double?
    var showToolbar: Bool?
    var toolbarShowsFullURL: Bool?
    var sharedQuotesEnabled: Bool?
    var linkRoutes: [ImportedLinkRoute]?
    var defaultLinkDestination: ImportedLinkDestination?
    /// Arc's domainToProfilePreferences, by site, so two reads of one file are equal.
    var siteProfiles: [ImportedSiteProfile] = []
    /// Arc's switches it stored a value for (ArcHabitsImport, #1726), in that table's order.
    var habits: [ArcHabitsImport.Value] = []

    var isEmpty: Bool {
        autoArchive == nil && stayOnTop == nil && sidebarVisibleInNewWindows == nil && sidebarVisible == nil && sidebarWidth == nil && showToolbar == nil && toolbarShowsFullURL == nil && sharedQuotesEnabled == nil && linkRoutes == nil && defaultLinkDestination == nil
            && siteProfiles.isEmpty
    }
}

struct ImportPlan {
    var source: String
    var lastFocusedSpaceID: String?
    var collapsedPinnedSpaces: Set<String> = []
    /// A present key with no tabs means the folder is fully expanded.
    var expandedFolders: [String: [String]] = [:]
    var spaces: [ImportedSpace] = []
    /// Favorites that belong to no imported space; they go to the focused space.
    var favorites: [ImportedItem] = []
    var archive: [ImportedArchiveEntry] = []
    var settings = ImportedSettings()
    /// What the importer left out that belongs to no space it brings, listed after the import.
    var skipped: [ImportSkip] = []
    /// Archived tabs the importer left out, listed when the archive comes over.
    var archiveSkipped: [ImportSkip] = []
    /// Arc's ⌘T memory, what was picked for each text typed in its bar (#1726). No tile: like the typed addresses
    /// (#809), it comes with the import, and the log says how many.
    var commandBarPicks: [ImportedCommandBarPicks.Pick] = []
    /// Arc's Boosts (#1858), for BoostStore. No tile either.
    var boosts: [Boost] = []

    var tabCount: Int {
        func count(_ items: [ImportedItem]) -> Int { items.reduce(0) { $0 + ($1.isContainer ? count($1.children) : 1) } }
        return spaces.reduce(count(favorites)) { $0 + count($1.favorites) + count($1.pinned) + count($1.today) }
    }
    var folderCount: Int {
        func count(_ items: [ImportedItem]) -> Int { items.reduce(0) { $0 + ($1.isFolder ? ($1.split == nil ? 1 : 0) + count($1.children) : 0) } }
        return spaces.reduce(count(favorites)) { $0 + count($1.favorites) + count($1.pinned) + count($1.today) }
    }

    /// The plan restricted to what the user picked.
    func selecting(spaces: Set<Int>, favorites: Bool) -> ImportPlan {
        var p = self
        p.spaces = spaces.sorted().compactMap { $0 < self.spaces.count ? self.spaces[$0] : nil }
        if !favorites {
            p.favorites = []
            // What was left out of the favorites of no space goes with them.
            p.skipped.removeAll { $0.kind == .favorites }
        }
        return p
    }

    /// What the import counts and lists, a tile each: the spaces' pinned and Today tabs, the
    /// favorites, the archive when it comes over, and the skips that go with them. Favorites of no
    /// space are a list of their own ("").
    func report(includeArchive: Bool) -> ImportReports {
        func urls(_ items: [ImportedItem]) -> [String] { items.flatMap { $0.isContainer ? urls($0.children) : [$0.url].compactMap { $0 } } }
        let lists = spaces.enumerated().map { i, sp in sp.favoritesList.map { "list " + $0 } ?? "space \(i)" }
        let favorites = urls(favorites).map { (list: "", url: $0) } + spaces.indices.flatMap { i in
            spaces[i].favorites.flatMap { item in urls([item]).map { (list: item.favoritesList.map { "list " + $0 } ?? lists[i], url: $0) } }
        }
        let skips = spaces.indices.flatMap { i in spaces[i].skipped.map { (list: $0.favoritesList.map { "list " + $0 } ?? lists[i], skip: $0) } }
            + (skipped + (includeArchive ? archiveSkipped : [])).map { (list: "", skip: $0) }
        return ImportReports(tabs: spaces.reduce(0) { $0 + $1.itemCount }, favorites: favorites, archive: includeArchive ? archive.count : 0, skipped: skips)
    }
}

extension ImportedSpace {
    var itemCount: Int {
        func count(_ items: [ImportedItem]) -> Int { items.reduce(0) { $0 + ($1.isContainer ? count($1.children) : 1) } }
        return count(pinned) + count(today)
    }
}

enum ImportError: LocalizedError {
    case notFound(String)
    case unreadableSpaces(String)
    case unreadableSpacesAndTabs(String)
    case unreadableSidebar(String)
    var errorDescription: String? {
        switch self {
        case .notFound(let s): return L10n.tr("\(s) data was not found on this Mac.")
        case .unreadableSpaces(let s): return L10n.tr("Could not read \(s)'s spaces.")
        case .unreadableSpacesAndTabs(let s): return L10n.tr("Could not read \(s)'s spaces and tabs.")
        case .unreadableSidebar(let s): return L10n.tr("Could not read \(s)'s sidebar.")
        }
    }
}

private func refDate(_ v: Any?) -> Date {
    if let d = v as? Double { return Date(timeIntervalSinceReferenceDate: d) }
    return Date()
}

/// Arc stores `[id, object, id, object…]` for ordered dictionaries.
private func pairs(_ list: Any?) -> [(String, [String: Any])] {
    guard let arr = list as? [Any] else { return [] }
    var out: [(String, [String: Any])] = []
    var i = 0
    while i + 1 < arr.count {
        if let id = arr[i] as? String, let obj = arr[i + 1] as? [String: Any] { out.append((id, obj)); i += 2 }
        else { i += 1 }
    }
    return out
}

/// Arc wraps an enum case's value as `{case: {_0: value}}`.
private func tagged<T>(_ value: Any?, _ key: String) -> T? {
    ((value as? [String: Any])?[key] as? [String: Any])?["_0"] as? T
}

// MARK: - Arc

enum ArcImporter {
    /// CRA_ARC_DIR points a test instance at a made-up profile (Tests/Fixtures/Arc).
    static let supportDir = ProcessInfo.processInfo.environment["CRA_ARC_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Arc", isDirectory: true)

    static var isAvailable: Bool { FileManager.default.fileExists(atPath: supportDir.appendingPathComponent("StorableSidebar.json").path) }

    /// Arc's account cache, where its Boosts are (ArcBoostsImport): beside `supportDir`, not in it. Under CRA_ARC_DIR it
    /// is the fixture's own.
    static var accountCache: URL {
        let root = ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil ? supportDir : supportDir.deletingLastPathComponent()
        return root.appendingPathComponent("firestore/Arc/bcny-arc-server/main", isDirectory: true)
    }

    /// Arc's Chromium profiles: Default and "Profile <n>", one per profile a space can be on.
    static var userData: URL { supportDir.appendingPathComponent("User Data", isDirectory: true) }

    /// Arc's View ▸ Show Toolbar (topBarURLEnabled, off by default); nil when Arc never stored it.
    static var showsToolbar: Bool? {
        preference("topBarURLEnabled") as? Bool
    }

    /// Arc's "Show Full URL" on the toolbar address (off by default); nil when Arc never stored it.
    static var showsFullURL: Bool? {
        preference("toolbarShowFullURLsEnabledPreference") as? Bool
    }

    /// Arc's domainToProfilePreferences: site → profile folder ("Default", "Profile 1"), written when a
    /// profile is picked in a Little Arc. Under CRA_ARC_DIR it is the fixture's
    /// company.thebrowser.Browser.plist, so a test never reads this Mac's Arc.
    static var siteProfileFolders: [String: String] {
        let key = "domainToProfilePreferences"
        return preference(key) as? [String: String] ?? [:]
    }

    /// The preferences Arc's switches are read from (ArcHabitsImport.arcKeys, #1726). Under CRA_ARC_DIR they are the
    /// fixture's company.thebrowser.Browser.plist, like siteProfileFolders, so a test never reads this Mac's Arc.
    static var habitPreferences: [String: Any] {
        if ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil {
            let plist = NSDictionary(contentsOf: supportDir.appendingPathComponent("company.thebrowser.Browser.plist"))
            return ArcHabitsImport.arcKeys.reduce(into: [:]) { out, key in out[key] = plist?[key] }
        }
        let defaults = UserDefaults(suiteName: "company.thebrowser.Browser")
        return ArcHabitsImport.arcKeys.reduce(into: [:]) { out, key in out[key] = defaults?.object(forKey: key) }
    }

    /// The editor's pad for a space imported from Arc (#1330): the dots Arc's own editor shows, from its file; nil for
    /// a theme with its own pad, or when Arc isn't here or none of its spaces has these colours. Read when Edit Theme
    /// Color… opens, so a launch never reads Arc's file for it.
    static func pad(for theme: SpaceTheme) -> ThemePad? {
        guard theme.key == nil, !theme.solid,
              let data = try? Data(contentsOf: supportDir.appendingPathComponent("StorableSidebar.json")) else { return nil }
        return ArcThemeImport.pad(for: theme, inSidebar: data)
    }

    private static func preference(_ key: String) -> Any? {
        if ProcessInfo.processInfo.environment["CRA_ARC_DIR"] != nil {
            return NSDictionary(contentsOf: supportDir.appendingPathComponent("company.thebrowser.Browser.plist"))?[key]
        }
        return UserDefaults(suiteName: "company.thebrowser.Browser")?.object(forKey: key)
    }

    /// With `favicons` (a User Data folder, for an import), a tab Arc's caches have no icon for takes its
    /// host's from the Favicons databases there. Rebuild from Arc reads only the spaces and skips them.
    static func plan(favicons userData: URL? = nil) throws -> ImportPlan {
        let url = supportDir.appendingPathComponent("StorableSidebar.json")
        guard let data = try? Data(contentsOf: url) else { throw ImportError.notFound("Arc") }
        var plan = try plan(sidebar: data)
        if let userData {
            ImportFavicons.attach(to: &plan, folder: "cra-arc-favicons", from: ImportSource.Kind.arc.iconStores(dataDir: userData))
            plan.boosts = boosts()
        }
        return plan
    }

    private struct SessionItem: Hashable {
        let folder: String
        let id: String
    }

    private static func sessionPages() -> [SessionItem: (url: String, title: String)] {
        let file = supportDir.appendingPathComponent("StorableSessionRestorationData.json")
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let mapping = root["mapping"] as? [String: Any], let entries = mapping["keysToValues"] as? [Any] else { return [:] }
        var profiles: [String: [Int32: ImportedItem]] = [:]
        var pages: [SessionItem: (url: String, title: String)] = [:]
        var ambiguous = Set<SessionItem>()
        for index in stride(from: 0, to: entries.count - 1, by: 2) {
            guard let key = entries[index] as? [String: Any], let item = key["itemId"] as? String,
                  let number = entries[index + 1] as? Int32, let browser = key["browser"] as? [String: Any],
                  let context = browser["contextID"] as? [String: Any],
                  let kind = context["contextType"] as? [String: Any], kind["normal"] != nil,
                  let profile = context["profile"] as? [String: Any] else { continue }
            let folder = profile["default"] != nil ? "Default" : ImportProfileMap.arcProfileFolder(profile)
            guard let folder, folder != ".", folder != "..", !folder.contains("/") else { continue }
            if profiles[folder] == nil {
                let rows = ChromiumImporter.openTabs(profile: userData.appendingPathComponent(folder), includeHistory: false)
                profiles[folder] = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.sessionTabID.map { ($0, row) } })
            }
            guard let row = profiles[folder]?[number], let url = row.url else { continue }
            let owner = SessionItem(folder: folder, id: item)
            if let existing = pages[owner], existing.url != url { ambiguous.insert(owner) }
            pages[owner] = (url, row.pageTitle)
        }
        for id in ambiguous { pages[id] = nil }
        return pages
    }

    /// Arc's Boosts, from a copy of its account cache: a running Arc holds the folder's lock and replaces files in it.
    private static func boosts() -> [Boost] {
        let files = FileManager.default
        guard files.fileExists(atPath: accountCache.path) else { return [] }
        let copy = files.temporaryDirectory.appendingPathComponent("cra-arc-boosts-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: copy) }
        do { try files.copyItem(at: accountCache, to: copy) } catch {
            CraLog.note("import: Arc's boosts not read: \(error.localizedDescription)")
            return []
        }
        return ArcBoostsImport.boosts(in: copy)
    }

    /// The plan from a StorableSidebar.json's contents, a StorableArchiveItems.json's and a
    /// StorableCommandBarAdditionalRanking.json's (favicons and profiles still come from `supportDir`).
    static func plan(sidebar data: Data,
                     archive: Data? = try? Data(contentsOf: supportDir.appendingPathComponent("StorableArchiveItems.json")),
                     ranking: Data? = try? Data(contentsOf: supportDir.appendingPathComponent("StorableCommandBarAdditionalRanking.json"))) throws -> ImportPlan {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sidebar = root["sidebar"] as? [String: Any],
              let containers = sidebar["containers"] as? [[String: Any]] else { throw ImportError.unreadableSidebar("Arc") }
        var plan = ImportPlan(source: "Arc")
        // ⌘T's picks (#1726), whatever the sidebar holds; a file that is missing or damaged brings none.
        plan.commandBarPicks = ranking.map(ImportedCommandBarPicks.picks(fromArcRanking:)) ?? []
        // A file can hold an older spaces container ahead of the real one, one untitled space with an
        // empty Today (#749): take the one holding the most items, the first of equals.
        guard let main = containers.filter({ $0["spaces"] != nil })
            .max(by: { pairs($0["items"]).count < pairs($1["items"]).count }) else { return plan }
        // A damaged file can list an id twice: the later entry wins, as when Arc decodes it.
        let items = Dictionary(pairs(main["items"]), uniquingKeysWith: { _, later in later })
        let currentPages = sessionPages()
        var sourceFolder = "Default"
        var spaceTitleByID: [String: String] = [:]
        // What `convert` leaves out, taken by the list being converted.
        var refused: [ImportSkip] = []

        func icon(_ record: [String: Any]) -> SpaceIcon {
            let type = (record["customInfo"] as? [String: Any])?["iconType"] as? [String: Any]
            return ArcSpaceIcon.icon(type, symbolExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
        }

        var ancestors = Set<String>()
        func convert(_ id: String) -> ImportedItem? {
            guard ancestors.insert(id).inserted else { return nil }
            defer { ancestors.remove(id) }
            guard let it = items[id], let dataDict = it["data"] as? [String: Any] else { return nil }
            let custom = it["title"] as? String
            let created = refDate(it["createdAt"])
            let childIDs = it["childrenIds"] as? [String] ?? []
            if let tab = dataDict["tab"] as? [String: Any] {
                guard let u = tab["savedURL"] as? String, ImportedAddress.keeps(u) else {
                    ImportSkip.leftOut(tab["savedURL"] as? String, title: custom ?? tab["savedTitle"] as? String ?? "").map { refused.append($0) }
                    return nil
                }
                return ImportedItem(customTitle: custom, pageTitle: tab["savedTitle"] as? String ?? "", url: u, createdAt: created,
                                    faviconPath: faviconFile(forItemID: id), liveItemURL: tagged(tab["liveItemID"], "url"),
                                    arcItemID: id, referrerID: tab["referrerID"] as? String,
                                    activeBeforeCreationID: tab["activeTabBeforeCreationID"] as? String, unread: it["isUnread"] as? Bool ?? false,
                                    currentPage: currentPages[SessionItem(folder: sourceFolder, id: id)])
            }
            if let list = dataDict["list"] as? [String: Any] {
                let symbol = icon(list).symbol.flatMap { name in FolderSymbol.allCases.first { $0.spaceSymbol == name } }
                let iconType = (list["customInfo"] as? [String: Any])?["iconType"] as? [String: Any]
                let folderIcon = FolderIconPick.fromArcIconType(iconType, symbolExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
                return ImportedItem(customTitle: custom, pageTitle: custom ?? "Folder", url: nil, isFolder: true,
                                    children: childIDs.compactMap(convert), createdAt: created,
                                    liveFolder: liveFolder(list["automaticLiveFolderData"]), folderIconPick: folderIcon, arcItemID: id, folderSymbol: symbol)
            }
            if let layout = dataDict["splitView"] as? [String: Any] {
                let panes = childIDs.compactMap { id in convert(id).map { (id, $0) } }
                guard panes.count > 1 else { return panes.first?.1 }
                if panes.contains(where: { $0.1.url == nil }) {
                    return ImportedItem(customTitle: custom ?? "Split", isFolder: true, children: panes.map { $0.1 }, createdAt: created)
                }
                let raw = layout["itemWidthFactors"] as? [Any] ?? []
                var widths: [String: Double] = [:]
                for index in stride(from: 0, to: raw.count - 1, by: 2) {
                    if let id = raw[index] as? String, let width = raw[index + 1] as? Double, width.isFinite, width >= 0 {
                        widths[id] = width
                    }
                }
                let split = ImportedSplit(orientation: (layout["layoutOrientation"] as? String).flatMap(SplitOrientation.init(rawValue:)) ?? .horizontal,
                                          focusIndex: panes.firstIndex { $0.0 == layout["focusItemID"] as? String },
                                          widths: panes.map { widths[$0.0] }, icon: icon(layout))
                return ImportedItem(customTitle: custom, pageTitle: "Split", split: split, children: panes.map { $0.1 }, createdAt: created)
            }
            if let group = dataDict["tabGroup"] as? [String: Any] {
                let children = childIDs.compactMap(convert)
                guard !children.isEmpty else { return nil }
                return ImportedItem(customTitle: custom, pageTitle: group["title"] as? String ?? "Untitled",
                                    isTabGroup: true, children: children, createdAt: created)
            }
            return nil
        }

        // Each space is on a Chromium profile in User Data, named as Arc's space menu shows it.
        let profileNames = ChromiumImporter.profileNames(userData: userData)

        // Favorites (topApps): one container per profile, shared by that profile's spaces.
        var favoritesByProfile: [(profile: NSDictionary, id: String, items: [ImportedItem])] = []
        var allFavorites: [ImportedItem] = []
        var favoritesSkipped: [String: [ImportSkip]] = [:]
        for (id, it) in items {
            guard let d = it["data"] as? [String: Any], let c = d["itemContainer"] as? [String: Any],
                  let type = c["containerType"] as? [String: Any], let top = type["topApps"] as? [String: Any] else { continue }
            sourceFolder = ImportProfileMap.arcProfileFolder(top["_0"]) ?? "Default"
            let favs = (it["childrenIds"] as? [String] ?? []).compactMap(convert).map { var f = $0; f.favoritesList = id; return f }
            // A favorite left out goes with every space that shows its list, and is listed once.
            favoritesSkipped[id] = refused.map { var s = $0; s.kind = .favorites; s.favoritesList = id; return s }
            refused = []
            allFavorites += favs
            if let profile = top["_0"] as? NSDictionary {
                favoritesByProfile.append((profile, id, favs))
            }
        }

        for (sid, space) in pairs(main["spaces"]) {
            let title = space["title"] as? String ?? "Space"
            spaceTitleByID[sid] = title
            // An emoji, an Icon-tab glyph as Cra's symbol in that slot, or no icon (a dot, #252).
            let icon = icon(space)
            var pinnedID: String?, todayID: String?
            if let ids = space["containerIDs"] as? [Any] {
                var i = 0
                while i + 1 < ids.count {
                    if let k = ids[i] as? String, let v = ids[i + 1] as? String {
                        if k == "pinned" { pinnedID = v } else if k == "unpinned" { todayID = v }
                    }
                    i += 2
                }
            }
            // A space without a theme is Arc's default dark purple, close to Ink. Not the next
            // preset: that shifted every later space onto another colour (issue #30).
            var sp = ImportedSpace(sourceID: sid, title: title, emoji: icon.emoji, symbol: icon.symbol, theme: ArcThemeImport.theme(from: space) ?? SpaceThemeVariants.defaultSpace)
            let profile = space["profile"] as? NSDictionary
            let own = favoritesByProfile.first { $0.profile.isEqual(profile) }
            sp.profile = ImportProfileMap.arcProfileFolder(space["profile"]).map { ImportedProfile(folder: $0, name: profileNames[$0] ?? $0) }
            sourceFolder = sp.profile?.folder ?? "Default"
            func borrowedFavorite(_ item: ImportedItem) -> ImportedItem {
                var copy = item
                copy.currentPage = item.arcItemID.flatMap { currentPages[SessionItem(folder: sourceFolder, id: $0)] }
                copy.children = item.children.map(borrowedFavorite)
                return copy
            }
            sp.favorites = own?.items ?? allFavorites.map(borrowedFavorite)
            sp.skipped = own.map { favoritesSkipped[$0.id] ?? [] } ?? favoritesSkipped.keys.sorted().flatMap { favoritesSkipped[$0] ?? [] }
            if let p = pinnedID, let c = items[p] { sp.pinned = (c["childrenIds"] as? [String] ?? []).compactMap(convert) }
            if let t = todayID, let c = items[t] { sp.today = (c["childrenIds"] as? [String] ?? []).compactMap(convert) }
            sp.skipped += refused
            refused = []
            plan.spaces.append(sp)
        }

        // Archive
        if let adata = archive,
           let aroot = try? JSONSerialization.jsonObject(with: adata) as? [String: Any],
           let aitems = aroot["items"] as? [Any] {
            for case let e as [String: Any] in aitems {
                guard let si = e["sidebarItem"] as? [String: Any], let d = si["data"] as? [String: Any],
                      let tab = d["tab"] as? [String: Any] else { continue }
                guard let u = tab["savedURL"] as? String, ImportedAddress.keeps(u) else {
                    let title = si["title"] as? String ?? tab["savedTitle"] as? String ?? ""
                    ImportSkip.leftOut(tab["savedURL"] as? String, title: title, kind: .archive).map { plan.archiveSkipped.append($0) }
                    continue
                }
                let reason: ArchiveReason
                switch e["reason"] as? String {
                case "auto": reason = .auto
                case "clearButton", "clearTabGroup": reason = .clear
                default: reason = .manual
                }
                let src = e["source"] as? [String: Any]
                let origin: ImportedArchiveOrigin
                if let id = tagged(src, "space") as String? ?? (src == nil ? e["spaceID_legacy"] as? String : nil) {
                    origin = .spaceID(id)
                } else {
                    origin = src?["littleArc"] != nil ? .littleArc : .unassigned
                }
                plan.archive.append(ImportedArchiveEntry(arcItemID: si["id"] as? String, customTitle: si["title"] as? String,
                                                         pageTitle: tab["savedTitle"] as? String ?? "", url: u,
                                                         archivedAt: refDate(e["archivedAt"]), reason: reason, origin: origin,
                                                         faviconPath: (si["id"] as? String).flatMap { faviconFile(forItemID: $0, in: "ArchiveItemsFaviconCache") }))
            }
            plan.archive.sort { $0.archivedAt > $1.archivedAt }
            // As many as Cra's archive keeps (#614), as the Crest import takes; the older ones are listed as left out.
            if plan.archive.count > ArchiveLimit.kept {
                plan.archiveSkipped += plan.archive[ArchiveLimit.kept...].map {
                    ImportSkip(title: $0.customTitle ?? $0.pageTitle, url: $0.url, reason: .olderArchive(limit: ArchiveLimit.kept), kind: .archive)
                }
                plan.archive.removeLast(plan.archive.count - ArchiveLimit.kept)
            }
        }

        // Settings
        if let wdata = try? Data(contentsOf: supportDir.appendingPathComponent("StorableWindows.json")),
           let wroot = try? JSONSerialization.jsonObject(with: wdata) as? [String: Any] {
            let prefs = wroot["sidebarViewPreferences"] as? [String: Any]
            let windows = wroot["windows"] as? [[String: Any]] ?? []
            plan.lastFocusedSpaceID = wroot["lastFocusedSpaceID"] as? String ?? windows.first?["focusedSpaceID"] as? String
            let focusedWindow = plan.lastFocusedSpaceID.flatMap { id in windows.first { $0["focusedSpaceID"] as? String == id } }
            plan.settings.stayOnTop = focusedWindow?["stayOnTop"] as? Bool
            plan.settings.newWindowSidebarWidth = prefs?["sidebarWidth"] as? Double
            plan.settings.sidebarWidth = focusedWindow?["sidebarWidth"] as? Double ?? plan.settings.newWindowSidebarWidth
            func sidebarVisible(in record: [String: Any]?) -> Bool? {
                switch record?["sidebarMode"] as? String {
                case "anchored": return true
                case "noChrome": return false
                default: return nil
                }
            }
            plan.settings.sidebarVisibleInNewWindows = sidebarVisible(in: prefs)
            plan.settings.sidebarVisible = sidebarVisible(in: focusedWindow) ?? plan.settings.sidebarVisibleInNewWindows
            if let window = focusedWindow {
                plan.collapsedPinnedSpaces = Set(window["spacesWithCollapsedPinnedSections"] as? [String] ?? [])
                for (id, state) in pairs(window["expandedItems"]) {
                    if state["expanded"] != nil {
                        plan.expandedFolders[id] = []
                    } else if let peek = state["peeked"] as? [String: Any], let tabs = peek["_0"] as? [String], !tabs.isEmpty {
                        plan.expandedFolders[id] = tabs
                    }
                }
            }
        }
        if let threshold = preference("autoArchiveTimeThreshold") as? String {
            plan.settings.autoArchive = AutoArchiveThreshold(rawValue: threshold)
        }
        plan.settings.showToolbar = showsToolbar
        plan.settings.toolbarShowsFullURL = showsFullURL
        plan.settings.sharedQuotesEnabled = preference("shareQuoteLinkEnabledPreference") as? Bool
        plan.settings.siteProfiles = siteProfileFolders.sorted { $0.key < $1.key }.map { ImportedSiteProfile(site: $0.key, folder: $0.value) }
        plan.settings.habits = ArcHabitsImport.values(in: habitPreferences)
        if let ldata = try? Data(contentsOf: supportDir.appendingPathComponent("StorableLinkRouting.json")),
           let lroot = try? JSONSerialization.jsonObject(with: ldata) as? [String: Any] {
            plan.settings.defaultLinkDestination = linkDestination(lroot["defaultDestination"], spaceTitles: spaceTitleByID)
            if let rules = lroot["rules"] as? [[String: Any]] {
                let routes = rules.compactMap { linkRoute($0, spaceTitles: spaceTitleByID) }
                if rules.isEmpty || !routes.isEmpty { plan.settings.linkRoutes = routes }
            }
        }
        return plan
    }

    /// Arc's `automaticLiveFolderData` for a GitHub folder: `dataSource {github: {}}`, `filter
    /// {github: {_0: {attributes, hiddenRepositories [{owner, name}]}}}`, `hiddenItems [{url: {_0}}]`.
    /// Its `lastFetch` stays behind, so the folder refreshes as soon as Cra runs (#215).
    static func liveFolder(_ value: Any?) -> LiveFolderData? {
        guard let data = value as? [String: Any], (data["dataSource"] as? [String: Any])?["github"] != nil else { return nil }
        var live = LiveFolderData()
        if let filter: [String: Any] = tagged(data["filter"], "github") {
            if let bits = filter["attributes"] as? Int { live.filter.attributes = GitHubLiveFilter.Attributes(rawValue: bits).intersection(.all) }
            live.filter.hiddenRepositories = (filter["hiddenRepositories"] as? [[String: Any]] ?? []).compactMap { r in
                guard let owner = r["owner"] as? String, let name = r["name"] as? String else { return nil }
                return "\(owner)/\(name)"
            }
        }
        live.hiddenItems = (data["hiddenItems"] as? [Any] ?? []).compactMap { tagged($0, "url") }
        return live
    }

    /// One Air Traffic Control rule: `sourceComponents[0].componentType.urlMatch` is
    /// `{_0: {contains: {}} | {matches: {}}, _1: text}`.
    private static func linkRoute(_ rule: [String: Any], spaceTitles: [String: String]) -> ImportedLinkRoute? {
        guard let dest = linkDestination(rule["destination"], spaceTitles: spaceTitles),
              let component = (rule["sourceComponents"] as? [[String: Any]])?.first,
              let type = component["componentType"] as? [String: Any],
              let urlMatch = type["urlMatch"] as? [String: Any],
              let text = urlMatch["_1"] as? String else { return nil }
        let style: LinkMatchStyle = (urlMatch["_0"] as? [String: Any])?["matches"] != nil ? .equals : .contains
        return ImportedLinkRoute(match: style, text: text, destination: dest)
    }

    private static func linkDestination(_ value: Any?, spaceTitles: [String: String]) -> ImportedLinkDestination? {
        guard let d = value as? [String: Any] else { return nil }
        func space(in payload: [String: Any]) -> ImportedRouteSpace? {
            guard let profile = payload["_0"] as? [String: Any],
                  let target = profile["space"] as? [String: Any], let id = target["_0"] as? String else { return nil }
            let title = spaceTitles[id]
            let uniqueTitle = title.flatMap { name in
                spaceTitles.values.filter { $0.caseInsensitiveCompare(name) == .orderedSame }.count == 1 ? name : nil
            }
            return ImportedRouteSpace(id: id, legacyTitle: uniqueTitle)
        }
        if let little = d["littleArc"] as? [String: Any] { return .littleWindow(space(in: little)) }
        guard let main = d["space"] as? [String: Any] else { return nil }
        return space(in: main).map(ImportedLinkDestination.space) ?? .mostRecentSpace
    }

    /// Arc caches favicons as 32x32 PNGs named md5(item id): the sidebar's in SidebarItemsFaviconCache,
    /// archived tabs' in ArchiveItemsFaviconCache.
    static func faviconFile(forItemID id: String, in cache: String = "SidebarItemsFaviconCache") -> String? {
        let digest = Insecure.MD5.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        let path = supportDir.appendingPathComponent("\(cache)/\(digest)").path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
}

// MARK: - Dia

enum DiaImporter {
    /// CRA_DIA_DIR points a test instance at a made-up profile (Tests/Fixtures/Dia).
    static let supportDir = ProcessInfo.processInfo.environment["CRA_DIA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dia", isDirectory: true)
    static var userData: URL { supportDir.appendingPathComponent("User Data", isDirectory: true) }

    static var isAvailable: Bool {
        FileManager.default.fileExists(atPath: supportDir.appendingPathComponent("StorableProfileContainers.json").path) || hasEncryptedSidebar
    }

    /// Dia 1.55 and later: the sidebar is in encrypted tabs.db files, read with the Keychain secret.
    static var hasEncryptedSidebar: Bool { hasEncryptedSidebar(userData: userData) }
    static func hasEncryptedSidebar(userData: URL) -> Bool { !DiaSidebar.databases(userData: userData).isEmpty }

    /// With the "Dia Safe Storage" secret the spaces come from Dia's sidebar database; without
    /// it (or from an older Dia) from the files Dia kept before 1.55, which no longer follow
    /// the sidebar: the open tabs as of then and the bookmarks bar. A secret that opens no
    /// sidebar database throws rather than fall back to those stale files. The sidebar database and
    /// favicons come from `userData`, the older files and the archive from `dir`.
    static func plan(secret: String? = nil, supportDir dir: URL = DiaImporter.supportDir, userData: URL = DiaImporter.userData) throws -> ImportPlan {
        guard isAvailable else { throw ImportError.notFound("Dia") }
        var plan = ImportPlan(source: "Dia")
        if let secret, hasEncryptedSidebar(userData: userData) {
            plan.spaces = DiaSidebar.spaces(userData: userData, rootKey: ChromiumCrypto.key(fromSecret: secret))
            if plan.spaces.isEmpty { throw ImportError.unreadableSpacesAndTabs("Dia") }
        } else {
            addLegacySidebar(to: &plan, supportDir: dir, userData: userData)
        }
        addArchive(to: &plan, supportDir: dir)
        ImportFavicons.attach(to: &plan, folder: "cra-dia-favicons", from: ImportSource.Kind.dia.iconStores(dataDir: userData))
        return plan
    }

    private static func addLegacySidebar(to plan: inout ImportPlan, supportDir: URL, userData: URL) {
        // Open tabs and the favorites container.
        if let data = try? Data(contentsOf: supportDir.appendingPathComponent("StorableProfileContainers.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let containers = root["containers"] as? [[String: Any]] {
            var openTabs: [ImportedItem] = [], openSkipped: [ImportSkip] = []
            for c in containers {
                let idInfo = c["id"] as? [String: Any]
                let kind = idInfo?["container"] as? [String: Any]
                let isFavorites = kind?["favorites"] != nil
                for tab in c["tabs"] as? [[String: Any]] ?? [] {
                    guard let contents = tab["contents"] as? [[String: Any]] else { continue }
                    for content in contents {
                        guard let variant = content["variant"] as? [String: Any], let web = variant["webContent"] as? [String: Any],
                              let w = web["_0"] as? [String: Any], let url = w["url"] as? String else { continue }
                        guard ImportedAddress.keeps(url) else {
                            let skip = ImportSkip.leftOut(url, title: w["title"] as? String ?? "", kind: isFavorites ? .favorites : .tabs)
                            if isFavorites { plan.skipped += [skip].compactMap { $0 } } else { openSkipped += [skip].compactMap { $0 } }
                            continue
                        }
                        let item = ImportedItem(pageTitle: w["title"] as? String ?? "", url: url, createdAt: refDate(tab["creationDate"]))
                        if isFavorites { plan.favorites.append(item) } else { openTabs.append(item) }
                    }
                }
            }
            if !openTabs.isEmpty { plan.spaces.append(ImportedSpace(title: "Dia", emoji: "🌀", theme: nil, today: openTabs, skipped: openSkipped)) }
            else { plan.skipped += openSkipped }
        }

        // Bookmarks: Dia keeps imported Arc spaces as folders on the bookmarks bar.
        let profiles = (try? FileManager.default.contentsOfDirectory(atPath: userData.path)) ?? []
        for prof in profiles where prof == "Default" || prof.hasPrefix("Profile ") {
            let bm = supportDir.appendingPathComponent("User Data/\(prof)/Bookmarks")
            guard let data = try? Data(contentsOf: bm), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let roots = root["roots"] as? [String: Any], let bar = roots["bookmark_bar"] as? [String: Any] else { continue }
            // The tile a bookmark left out is listed on: favorites for the bar's own and its Favorites folder's.
            var kind = ImportKind.tabs, refused: [ImportSkip] = []
            func convert(_ node: [String: Any]) -> ImportedItem? {
                let name = node["name"] as? String ?? ""
                if node["type"] as? String == "url", let u = node["url"] as? String, ImportedAddress.keeps(u) {
                    return ImportedItem(customTitle: name.isEmpty ? nil : name, pageTitle: name, url: u)
                }
                if node["type"] as? String == "url" { ImportSkip.leftOut(node["url"] as? String, title: name, kind: kind).map { refused.append($0) } }
                if node["type"] as? String == "folder" {
                    let kids = (node["children"] as? [[String: Any]] ?? []).compactMap(convert)
                    return ImportedItem(customTitle: name, pageTitle: name, url: nil, isFolder: true, children: kids)
                }
                return nil
            }
            // A row goes with the space its bookmark's folder becomes, else with the plan.
            func file(_ skips: [ImportSkip], in space: String?) {
                if let i = space.flatMap({ t in plan.spaces.firstIndex { $0.title == t } }) { plan.spaces[i].skipped += skips } else { plan.skipped += skips }
            }
            for child in bar["children"] as? [[String: Any]] ?? [] {
                kind = child["type"] as? String == "url" || (child["name"] as? String)?.lowercased() == "favorites" ? .favorites : .tabs
                refused = []
                guard let item = convert(child) else { file(refused, in: nil); continue }
                if item.isFolder {
                    if item.pageTitle.lowercased() == "favorites" { plan.favorites.append(contentsOf: item.children.filter { !$0.isFolder }) }
                    else if !item.children.isEmpty {
                        if let i = plan.spaces.firstIndex(where: { $0.title == item.pageTitle }) { plan.spaces[i].pinned.append(contentsOf: item.children) }
                        else { plan.spaces.append(ImportedSpace(title: item.pageTitle, emoji: "📁", theme: nil, pinned: item.children)) }
                    }
                    file(refused, in: kind == .favorites || item.children.isEmpty ? nil : item.pageTitle)
                } else {
                    plan.favorites.append(item)
                    file(refused, in: nil)
                }
            }
            kind = .tabs
            refused = []
            if let other = roots["other"] as? [String: Any], let kids = (other["children"] as? [[String: Any]])?.compactMap(convert), !kids.isEmpty {
                plan.spaces.append(ImportedSpace(title: L10n.tr("Other Bookmarks"), emoji: "🔖", theme: nil, pinned: kids))
                file(refused, in: L10n.tr("Other Bookmarks"))
            } else {
                file(refused, in: nil)
            }
        }
    }

    private static func addArchive(to plan: inout ImportPlan, supportDir: URL) {
        // Auto-archive store (best effort; shape varies between Dia versions).
        if let data = try? Data(contentsOf: supportDir.appendingPathComponent("StorableAutoArchive.json")),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let containers = root["containers"] as? [[String: Any]] {
            for c in containers {
                for t in c["archivedTabs"] as? [[String: Any]] ?? [] {
                    if let (url, title) = firstURL(in: t) {
                        plan.archive.append(ImportedArchiveEntry(customTitle: nil, pageTitle: title, url: url,
                                                                 archivedAt: refDate(t["archivedAt"] ?? t["archiveDate"] ?? t["date"]), reason: .auto, origin: .spaceTitle("Dia")))
                    } else if let (url, title) = anyURL(in: t), let skip = ImportSkip.notAWebPage(url, title: title, kind: .archive) {
                        plan.archiveSkipped.append(skip)
                    }
                }
            }
        }
    }

    private static func firstURL(in obj: Any) -> (String, String)? {
        if let d = obj as? [String: Any] {
            if let u = d["url"] as? String, u.hasPrefix("http") { return (u, d["title"] as? String ?? "") }
            for v in d.values { if let r = firstURL(in: v) { return r } }
        } else if let a = obj as? [Any] {
            for v in a { if let r = firstURL(in: v) { return r } }
        }
        return nil
    }

    /// The first address of any scheme, for an archived tab `firstURL` finds none in.
    private static func anyURL(in obj: Any) -> (String, String)? {
        if let d = obj as? [String: Any] {
            if let u = d["url"] as? String { return (u, d["title"] as? String ?? "") }
            return d.values.lazy.compactMap(anyURL).first
        }
        return (obj as? [Any])?.lazy.compactMap(anyURL).first
    }
}

// MARK: - Applying

extension SidebarStore {
    private struct LegacyEvent: Hashable {
        var url: String
        var second: Double
        init(_ url: String, _ date: Date) {
            self.url = url
            self.second = date.timeIntervalSinceReferenceDate.rounded(.down)
        }
    }

    struct ImportResult {
        var spaces = 0; var tabs = 0; var folders = 0; var archived = 0; var spaceIDs: [UUID] = []
        var preferredSpaceID: UUID?
        /// The Cra profile each source profile of an imported space landed in.
        var profiles = ImportProfileMap()
        /// The source profiles of the imported spaces, each with the Cra profile its typed addresses go on (#809).
        var historySources: [ImportHistorySource] = []
        /// How much of the plan is in Cra, and what was left out, a tile each.
        var report = ImportReports(tabs: 0, favorites: [], archive: 0, skipped: [])
        /// How many of Cra's switches took Arc's value (#1726); none when they already had it.
        var habits = 0
    }

    /// Add a plan to the sidebar. Like Dia, every imported space is a new one (importing
    /// twice gives two of each), so people pick what to keep; a taken title gets a number
    /// ("JYSK 2"). Favorites on the current space skip URLs it already has. `replacing`
    /// spaces (a fresh install's empty one) are deleted afterwards and don't take titles.
    @discardableResult
    func apply(_ plan: ImportPlan, includeArchive: Bool, includeSettings: Bool, replacing: [UUID] = [], favoritesIn space: Space? = nil) -> ImportResult {
        var result = ImportResult()
        // A tab or favorite Cra already has (an earlier import, the same address twice here) counts as copied.
        result.report = plan.report(includeArchive: includeArchive)

        // A pinned tab that has navigated still counts as present via its home URL.
        func existingURLs(under container: UUID) -> Set<String> {
            Set(tabs(under: container).flatMap { [$0.tab?.url, $0.tab?.savedURL].compactMap { $0 } })
        }

        // Each host's favicon first, for every item (also ones skipped as duplicates): what
        // suggestions and a tab imported with no icon show.
        func file(_ key: String) -> URL { AppPaths.favicons.appendingPathComponent(FaviconCache.fileName(key)) }
        func copyFavicon(_ src: String?, url: String?) {
            guard let src, let key = url.flatMap(FaviconKey.key(for:)) else { return }
            let dst = file(key)
            if !FileManager.default.fileExists(atPath: dst.path) {
                try? FileManager.default.copyItem(atPath: src, toPath: dst.path)
            }
        }
        func copyFavicons(_ items: [ImportedItem]) {
            for it in items {
                if it.isContainer { copyFavicons(it.children) } else { copyFavicon(it.faviconPath, url: it.url) }
            }
        }
        copyFavicons(plan.favorites)
        for sp in plan.spaces { copyFavicons(sp.favorites); copyFavicons(sp.pinned); copyFavicons(sp.today) }
        if includeArchive { for e in plan.archive { copyFavicon(e.faviconPath, url: e.url) } }

        // The icon the other browser had for this very tab, under the tab's own key (FaviconKey, #211).
        // Arc keeps one per sidebar item, so a Google Doc and a Sheet come with different ones; under
        // the host alone they all showed one icon, and that of whichever page there loaded last (#673).
        func ownIconKey(_ src: String?, url: String?, tabID: UUID) -> String? {
            guard let src, let site = url.flatMap(FaviconKey.key(for:)) else { return nil }
            let key = FaviconKey.key(site: site, tabID: tabID)
            let dst = file(key)
            return (try? FileManager.default.copyItem(atPath: src, toPath: dst.path)) != nil ? key : nil
        }

        var importedTabs: [String: [UUID]] = [:]
        var relatedTabs: [(id: UUID, referrer: String?, previous: String?)] = []
        func insertTab(_ it: ImportedItem, url: String, parent: UUID, pinned: Bool) -> UUID {
            var tab = SidebarItem.tab(url, title: it.pageTitle, parent: parent)
            tab.title = it.customTitle
            tab.isUnread = it.unread
            tab.createdAt = it.createdAt
            // An open tab was alive in the other browser: auto-archive counts from the import,
            // not from when the tab was made (Dia keeps tabs for weeks with auto-clean off).
            if var t = tab.tab {
                if pinned { t.makeCurrentPageHome() }
                if let page = it.currentPage {
                    t.url = page.url
                    if !pinned { t.savedURL = page.url }
                    if !page.title.isEmpty { t.noteTitle(page.title, pinned: pinned) }
                }
                t.timeLastActiveAt = pinned ? it.createdAt : clock.now
                if self.items[parent]?.isLiveFolder == true { t.liveItemURL = it.liveItemURL }
                if let key = ownIconKey(it.faviconPath, url: it.url, tabID: tab.id) { t.faviconKey = key }
                tab.data = .tab(t)
            }
            insertItem(tab, into: parent, at: nil)
            if let history = it.sessionHistory {
                PageHistoryStore.shared.save(history, for: tab.id, profileDirectory: profileDirectoryName(item: tab.id))
            }
            if let source = it.arcItemID { importedTabs[source, default: []].append(tab.id) }
            if it.referrerID != nil || it.activeBeforeCreationID != nil {
                relatedTabs.append((tab.id, it.referrerID, it.activeBeforeCreationID))
            }
            result.tabs += 1
            return tab.id
        }

        func restoreFolder(_ source: ImportedItem, folder: UUID) {
            guard let id = source.arcItemID, let peeked = plan.expandedFolders[id] else { return }
            let disclosure: FolderDisclosure
            if peeked.isEmpty {
                disclosure = .expanded
            } else {
                let descendants = Set(tabs(under: folder).map(\.id))
                let mapped = peeked.compactMap { importedTabs[$0]?.first(where: descendants.contains) }
                guard !mapped.isEmpty else { return }
                disclosure = .peeked(mapped)
            }
            updateWindow(lastNormalWindowID) { $0[folder: folder] = disclosure }
        }

        var folderIDs: [UUID: [String: UUID]] = [:]
        func insert(_ items: [ImportedItem], into parent: UUID, skip: Set<String>, pinned: Bool) {
            var skip = skip
            var priorTabs = !skip.isEmpty && items.contains { $0.arcItemID != nil } ? children(of: parent).filter(\.isTab) : []
            var priorFolders = items.contains { $0.isFolder && $0.arcItemID != nil } ? children(of: parent).filter(\.isFolder) : []
            var priorSplits = items.contains { $0.split != nil } ? children(of: parent).filter(\.isSplit) : []
            for it in items {
                if let live = it.liveFolder {
                    insertLiveFolder(it, live, into: parent, pinned: pinned)
                } else if it.isTabGroup, case .today? = self.items[parent]?.container {
                    var group = SidebarItem.tabGroup(it.customTitle ?? it.pageTitle, parent: parent)
                    group.createdAt = it.createdAt
                    insertItem(group, into: parent, at: nil)
                    insert(it.children, into: group.id, skip: [], pinned: false)
                } else if let layout = it.split {
                    let urls = it.children.compactMap(\.url)
                    if let index = priorSplits.firstIndex(where: { row in
                        row.title == it.customTitle && children(of: row.id).map { $0.tab?.savedURL ?? $0.tab?.url } == urls
                    }) {
                        let existing = priorSplits.remove(at: index)
                        for (pane, id) in zip(it.children.filter { $0.url != nil }, existing.children) {
                            if let source = pane.arcItemID { importedTabs[source, default: []].append(id) }
                        }
                        continue
                    }
                    var row = SidebarItem.split(parent: parent)
                    row.createdAt = it.createdAt
                    row.title = it.customTitle
                    insertItem(row, into: parent, at: nil)
                    var data = SplitData()
                    data.icon = layout.icon
                    data.orientation = layout.orientation
                    for (index, pane) in it.children.enumerated() {
                        guard let url = pane.url else { continue }
                        let id = insertTab(pane, url: url, parent: row.id, pinned: pinned)
                        if let width = layout.widths[index] { data.widthFactors[id] = width }
                        if index == layout.focusIndex { data.focusTabID = id }
                    }
                    self.items[row.id]?.data = .split(data)
                } else if it.isFolder || it.isTabGroup {
                    let name = it.customTitle ?? it.pageTitle
                    if folderIDs[parent] == nil {
                        let existing = children(of: parent).compactMap { $0.isFolder ? ($0.title ?? "", $0.id) : nil }
                        folderIDs[parent] = Dictionary(existing, uniquingKeysWith: { first, _ in first })
                    }
                    let folder: SidebarItem
                    if it.arcItemID != nil, let index = priorFolders.firstIndex(where: { $0.title == name }) {
                        folder = priorFolders.remove(at: index)
                    } else if it.arcItemID == nil, let id = folderIDs[parent]?[name], let existing = self.items[id] {
                        folder = existing
                    } else {
                        folder = createFolder(named: name, in: parent, open: false)
                        self.items[folder.id]?.folderSymbol = it.folderSymbol
                        if it.arcItemID == nil { folderIDs[parent]?[name] = folder.id }
                        result.folders += 1
                    }
                    if let pick = it.folderIconPick, self.items[folder.id]?.folderIconPick == nil {
                        self.items[folder.id]?.folderIconPick = pick
                    }
                    insert(it.children, into: folder.id, skip: existingURLs(under: folder.id), pinned: pinned)
                    restoreFolder(it, folder: folder.id)
                } else if let url = it.url {
                    if let source = it.arcItemID {
                        // Match each existing sibling once. Another row or nested pane can have the same URL.
                        func matches(_ row: SidebarItem) -> Bool { row.tab?.savedURL == url || row.tab?.url == url }
                        if let index = priorTabs.firstIndex(where: { matches($0) && $0.title == it.customTitle })
                            ?? priorTabs.firstIndex(where: matches) {
                            importedTabs[source, default: []].append(priorTabs.remove(at: index).id)
                            continue
                        }
                    } else {
                        guard !skip.contains(url) else { continue }
                        if self.items[parent]?.isTabGroup != true { skip.insert(url) }
                    }
                    _ = insertTab(it, url: url, parent: parent, pinned: pinned)
                }
            }
        }

        @discardableResult
        func insertTab(_ it: ImportedItem, into parent: UUID, pinned: Bool) -> UUID {
            var tab = SidebarItem.tab(it.url ?? "", title: it.pageTitle, parent: parent)
            tab.title = it.customTitle
            tab.createdAt = it.createdAt
            // An open tab was alive in the other browser: auto-archive counts from the import,
            // not from when the tab was made (Dia keeps tabs for weeks with auto-clean off).
            if var t = tab.tab {
                t.timeLastActiveAt = pinned ? it.createdAt : clock.now
                if self.items[parent]?.isLiveFolder == true { t.liveItemURL = it.liveItemURL }
                if let key = ownIconKey(it.faviconPath, url: it.url, tabID: tab.id) { t.faviconKey = key }
                tab.data = .tab(t)
            }
            insertItem(tab, into: parent, at: nil)
            result.tabs += 1
            return tab.id
        }

        // A space has one GitHub live folder: importing again fills the one it has.
        func insertLiveFolder(_ it: ImportedItem, _ live: LiveFolderData, into parent: UUID, pinned: Bool) {
            guard let sid = self.spaceID(ofItem: parent), !isIncognito(space: sid) else { return }
            let folder: SidebarItem
            if let existing = self.liveFolder(live.source, inSpace: sid) {
                folder = existing
            } else {
                let name = it.customTitle ?? it.pageTitle
                folder = createFolder(named: name, in: parent, open: false)
                if folderIDs[parent]?[name] == nil { folderIDs[parent]?[name] = folder.id }
                self.items[folder.id]?.liveFolder = live
                result.folders += 1
            }
            // A child that stands for no live item stays out, a folder with every tab in it.
            func tabs(_ item: ImportedItem) -> [ImportedItem] { item.isContainer ? item.children.flatMap(tabs) : [item] }
            for tab in it.children.filter({ $0.liveItemURL == nil }).flatMap(tabs) {
                result.report[.tabs].copied -= 1
                if let url = tab.url { result.report[.tabs].skipped.append(ImportSkip(title: tab.customTitle ?? tab.pageTitle, url: url, reason: .notALiveItem)) }
            }
            insert(it.children.filter { $0.liveItemURL != nil }, into: folder.id, skip: existingURLs(under: folder.id), pinned: pinned)
            restoreFolder(it, folder: folder.id)
        }

        let favoritesSpace = space ?? focusedSpace
        let moveFavoritesToFirstImport = !plan.spaces.isEmpty && replacing.contains(favoritesSpace.id)
        if !moveFavoritesToFirstImport {
            let current = favoritesSpace.favoritesContainerID
            insert(plan.favorites, into: current, skip: existingURLs(under: current), pinned: true)
        }

        // Arc archive entries and routing destinations refer to the original Space ID.
        var importedIDs: [String: UUID] = [:]
        for space in orderedSpaces where !replacing.contains(space.id) {
            if let id = space.importedArcSpaceID { importedIDs[id] = space.id }
        }
        var imported: [String: UUID] = [:]
        func spaceID(titled title: String) -> UUID? {
            imported[title.lowercased()] ?? orderedSpaces.first { $0.title.caseInsensitiveCompare(title) == .orderedSame }?.id
        }
        func freeTitle(_ title: String) -> String {
            let taken = Set(orderedSpaces.filter { !replacing.contains($0.id) }.map { $0.title.lowercased() })
            guard taken.contains(title.lowercased()) else { return title }
            var n = 2
            while taken.contains("\(title) \(n)".lowercased()) { n += 1 }
            return "\(title) \(n)"
        }

        // A source profile's spaces go on the Cra profile of its name; the rest stay on Default.
        for sp in plan.spaces {
            let space = createSpace(title: freeTitle(sp.title), emoji: sp.emoji, symbol: sp.symbol, theme: sp.theme, focus: false, importedArcSpaceID: sp.sourceID)
            if let source = sp.profile {
                let folder = result.profiles.folders[source.folder] ?? importedProfile(browser: plan.source, folder: source.folder, name: source.name).directoryName
                result.profiles.folders[source.folder] = folder
                if let p = profiles.first(where: { $0.directoryName == folder }) { setProfile(p.id, forSpace: space.id) }
            } else {
                result.profiles.folders["Default"] = "Default"
            }
            let history = ImportHistorySource(folder: sp.historySource, profile: self.space(space.id)?.profileID)
            if !result.historySources.contains(history) { result.historySources.append(history) }
            result.spaces += 1
            result.spaceIDs.append(space.id)
            if let id = sp.sourceID { importedIDs[id] = space.id }
            if imported[sp.title.lowercased()] == nil { imported[sp.title.lowercased()] = space.id }
            // With shared favorites (#154) the profile picks which list the space shows.
            let favorites = self.space(space.id)?.favoritesContainerID ?? space.favoritesContainerID
            if moveFavoritesToFirstImport && result.spaces == 1 {
                insert(plan.favorites, into: favorites, skip: existingURLs(under: favorites), pinned: true)
            }
            insert(sp.favorites, into: favorites, skip: existingURLs(under: favorites), pinned: true)
            insert(sp.pinned, into: space.pinnedContainerID, skip: existingURLs(under: space.pinnedContainerID), pinned: true)
            insert(sp.today, into: space.todayContainerID, skip: existingURLs(under: space.todayContainerID), pinned: false)
        }
        // Arc records opener relationships by item ID. A link can precede its opener
        // in the sidebar, so resolve both only after every Space has been imported.
        for relation in relatedTabs {
            guard var tab = items[relation.id]?.tab else { continue }
            let space = self.spaceID(ofItem: relation.id)
            let profile = profileDirectoryName(item: relation.id)
            func resolve(_ source: String?) -> UUID? {
                guard let source, let choices = importedTabs[source] else { return nil }
                if let space, let local = choices.first(where: { $0 != relation.id && isInSpace($0, space) }) { return local }
                return choices.first { $0 != relation.id && profileDirectoryName(item: $0) == profile }
            }
            tab.referrerID = resolve(relation.referrer)
            tab.activeTabBeforeCreationID = resolve(relation.previous)
            items[relation.id]?.data = .tab(tab)
        }
        let newSpaces = Set(result.spaceIDs)
        if let source = plan.lastFocusedSpaceID, let id = importedIDs[source], newSpaces.contains(id) {
            result.preferredSpaceID = id
        }
        let collapsed = Set(plan.collapsedPinnedSpaces.compactMap { importedIDs[$0] }).intersection(newSpaces)
        if !collapsed.isEmpty {
            updateWindow(lastNormalWindowID) { window in
                window.collapsedPinnedSpaces = (window.collapsedPinnedSpaces ?? []).union(collapsed)
            }
        }
        for id in replacing { deleteSpace(id) }

        if includeArchive {
            var merged = archive
            var arcIDs: [String: Int] = [:]
            // Older imports only retained URL and timestamp. Disk persistence rounds to seconds.
            var legacyEvents: [LegacyEvent: [Int]] = [:]
            for (index, entry) in archive.enumerated() {
                if let id = entry.importedArcItemID {
                    arcIDs[id] = index
                } else if let url = entry.item.tab?.url {
                    legacyEvents[LegacyEvent(url, entry.archivedAt), default: []].append(index)
                }
            }
            let knownURLs = Set(archive.compactMap { $0.item.tab?.url })
            for e in plan.archive {
                let sid: UUID?
                switch e.origin {
                case .spaceID(let id): sid = importedIDs[id]
                case .spaceTitle(let title): sid = spaceID(titled: title)
                case .littleArc, .unassigned: sid = nil
                }
                let little: Bool? = e.origin == .littleArc ? true : nil
                if let id = e.arcItemID {
                    if let index = arcIDs[id] ?? legacyEvents[LegacyEvent(e.url, e.archivedAt)]?.popLast() {
                        let legacy = merged[index].importedArcItemID == nil
                        merged[index].importedArcItemID = id
                        merged[index].fromLittleWindow = little
                        merged[index].reason = e.reason
                        if let sid, let destination = self.spaces[sid],
                           legacy || merged[index].sourceSpaceID.flatMap({ self.spaces[$0] }) == nil {
                            merged[index].sourceSpaceID = sid
                            merged[index].sourceProfileKey = CommandBarProfileScope.key(destination.profileID)
                        } else if little == true {
                            merged[index].sourceSpaceID = nil
                        }
                        arcIDs[id] = index
                        continue
                    }
                    arcIDs[id] = merged.count
                } else if knownURLs.contains(e.url) {
                    continue
                }
                var item = SidebarItem.tab(e.url, title: e.pageTitle, parent: nil)
                item.title = e.customTitle
                if var t = item.tab, let key = ownIconKey(e.faviconPath, url: e.url, tabID: item.id) {
                    t.faviconKey = key
                    item.data = .tab(t)
                }
                var entry = ArchivedItem(archivedAt: e.archivedAt, reason: e.reason, sourceSpaceID: sid,
                                         wasPinned: false, item: item, fromLittleWindow: little)
                entry.importedArcItemID = e.arcItemID
                merged.append(entry)
                result.archived += 1
            }
            replaceImportedArchive(merged)
        }

        if includeSettings {
            if let a = plan.settings.autoArchive { settings.autoArchive = a }
            if let visible = plan.settings.sidebarVisibleInNewWindows { prefs.sidebarVisibleInNewWindows = visible }
            if let enabled = plan.settings.stayOnTop { updateWindow(lastNormalWindowID) { $0.stayOnTop = enabled } }
            if let visible = plan.settings.sidebarVisible {
                updateWindow(lastNormalWindowID) { $0.sidebarVisible = visible }
            }
            if let width = plan.settings.sidebarWidth {
                setSidebarWidth(width, in: lastNormalWindowID, newWindowDefault: plan.settings.newWindowSidebarWidth ?? prefs.sidebarWidth)
            }
            if let t = plan.settings.showToolbar { settings.showToolbar = t }
            if let f = plan.settings.toolbarShowsFullURL { settings.toolbarShowsFullURL = f }
            // Arc's switches (#1726), on a copy: setting `settings` saves it and runs its hooks, so only when one changed.
            var switches = settings
            result.habits = ArcHabitsImport.apply(plan.settings.habits, to: &switches)
            if result.habits > 0 {
                settings = switches
                CraLog.note("import: \(result.habits) of Arc's switches")
            }
            if let enabled = plan.settings.sharedQuotesEnabled { settings.sharedQuotesEnabled = enabled }
            func routeSpace(_ source: ImportedRouteSpace) -> UUID? {
                if let id = importedIDs[source.id] { return id }
                guard let title = source.legacyTitle else { return nil }
                let legacy = orderedSpaces.filter {
                    $0.importedArcSpaceID == nil && !isIncognito(space: $0.id) && $0.title.caseInsensitiveCompare(title) == .orderedSame
                }
                return legacy.count == 1 ? legacy[0].id : nil
            }
            func destination(_ d: ImportedLinkDestination) -> LinkDestination {
                switch d {
                case .mostRecentSpace: return .mostRecentSpace
                case .littleWindow(let space): return .littleWindow(space: space.flatMap(routeSpace))
                case .space(let space): return routeSpace(space).map(LinkDestination.space) ?? .mostRecentSpace
                }
            }
            if let d = plan.settings.defaultLinkDestination { settings.defaultLinkDestination = destination(d) }
            if let routes = plan.settings.linkRoutes {
                let seed = LinkRoute.googleMeet
                if settings.linkRoutes.count == 1, let only = settings.linkRoutes.first,
                   only.text == seed.text, only.match == seed.match, only.destination == seed.destination {
                    // The initial Meet shortcut must not precede or override Arc's first matching rule.
                    settings.linkRoutes = routes.map { LinkRoute(match: $0.match, text: $0.text, destination: destination($0.destination)) }
                } else {
                    for r in routes where !settings.linkRoutes.contains(where: { $0.match == r.match && $0.text == r.text }) {
                        settings.linkRoutes.append(LinkRoute(match: r.match, text: r.text, destination: destination(r.destination)))
                    }
                }
            }
            // Little Arc's profile per site, on the Cra profile its folder became; a folder no imported
            // space is on has no Cra profile, and its sites follow the window used last.
            func profile(folder: String) -> RememberedProfile? {
                if folder == "Default" { return RememberedProfile(id: nil) }
                return result.profiles.folders[folder].flatMap { dir in profiles.first { $0.directoryName == dir } }.map { RememberedProfile(id: $0.id) }
            }
            prefs.siteProfiles.adopt(Dictionary(plan.settings.siteProfiles.compactMap { pick in profile(folder: pick.folder).map { (pick.site, $0) } },
                                                uniquingKeysWith: { a, _ in a }))
        }
        // Arc's ⌘T memory (#1726) joins what Cra's bar learned; importing again adds nothing.
        let picks = adoptCommandBarPicks(plan.commandBarPicks)
        if picks > 0 { CraLog.note("import: \(picks) command bar picks") }
        touchAfterImport()
        return result
    }

    /// After an import (#809): what was typed in the source browser's profiles (Chromium History's typed
    /// counts, Firefox's and Zen's typed visits, #1341) goes into history.json on the Cra profiles their
    /// spaces landed on, so ⌘T completes a site's name as it did there; the pages visited there last go with them,
    /// without a typed count, so ⌘T's history rows know them as the other browser's did (ImportedVisitHistory, #1761).
    /// The Histories are read off the main thread; `done` hears how many entries changed.
    func importTypedHistory(userData: URL, sources: [ImportHistorySource], kind: ImportSource.Kind = .chromium,
                            done: (@MainActor (Int) -> Void)? = nil) {
        // A folder name read from the other browser's files is only ever one folder under `userData`.
        let sources = sources.filter { !$0.folder.isEmpty && !$0.folder.contains("/") && $0.folder != "." && $0.folder != ".." }
        guard !sources.isEmpty else { done?(0); return }
        Self.wholeHistory.copying += 1
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let rows = sources.map { (source: $0, rows: kind.history(dataDir: userData, folder: $0.folder)) }
            defer {
                // Then the whole history, for the profiles' Chromium history (#1726): after `done`, so nothing about the
                // import waits for it, a file per source profile that the engine takes in on its history thread.
                let folder = AppPaths.file(WholeHistoryImport.folder)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var copied = 0
                for source in sources {
                    let job = WholeHistoryImport.Job(profile: source.profile)
                    if kind.copyWholeHistory(dataDir: userData, folder: source.folder, to: folder.appendingPathComponent(job.fileName)) { copied += 1 }
                }
                // A history the browser keeps of its own (Yab's, #2108) goes to the first space's profile.
                if let first = sources.first {
                    let job = WholeHistoryImport.Job(profile: first.profile)
                    if kind.copyOwnHistory(dataDir: userData, to: folder.appendingPathComponent(job.fileName)) { copied += 1 }
                }
                // Done copying before the engine is handed a file, in the same block: a launch's clean-up between the two
                // took the next half-written copy for one still being written and left it.
                DispatchQueue.main.async { [weak self] in
                    Self.wholeHistory.copying -= 1
                    if copied > 0 { self?.takeWholeHistory() }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Merged into Cra's own history, so that is read first.
                self.waitForSecondaryLoad()
                var changed = 0, visited = 0
                for (source, rows) in rows {
                    let entries = ImportedTypedHistory.merging(rows.typed, into: self.history, profile: source.profile)
                    self.adoptHistory(entries)
                    changed += entries.count
                    // After the typed ones, so a page both typed and visited keeps its typed count.
                    let pages = ImportedVisitHistory.merging(rows.visited, into: self.history, profile: source.profile)
                    self.adoptHistory(pages)
                    visited += pages.count
                }
                if changed > 0 { CraLog.note("import: \(changed) typed addresses into history") }
                if visited > 0 { CraLog.note("import: \(visited) visited pages into history") }
                changed += visited
                done?(changed)
            }
        }
    }

    /// Hands the next whole-history file of the data folder to the engine (WholeHistoryImport, #1726), and the one after
    /// once it's in, one at a time; a file stays until the engine has every row, so one left by a quit goes in at the
    /// next launch (`atLaunch` also clears copies a quit cut short before it). Files for a profile that's gone are removed.
    func takeWholeHistory(atLaunch: Bool = false) {
        let handoff = Self.wholeHistory
        guard !handoff.taking, let engine = handoff.engine else { return }
        let fm = FileManager.default
        let folder = AppPaths.file(WholeHistoryImport.folder)
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        // An import begun at once (the first launch's) may still be writing its copy: a half-written one is a quit's only
        // while nothing is copying.
        if atLaunch && handoff.copying == 0 {
            for name in names where name.hasSuffix(".part") { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        }
        let jobs = WholeHistoryImport.jobs(fileNames: names, knownProfiles: Set(profiles.map(\.id)))
        for name in jobs.drop { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        guard let job = jobs.run.first else { return }
        handoff.taking = true
        let file = folder.appendingPathComponent(job.fileName)
        engine(file, WholeHistoryImport.engineQuery, profilePath(profile: job.profile)) { [weak self] added in
            guard let self else { return }
            handoff.taking = false
            guard WholeHistoryImport.finished(engineAnswer: added) else {
                CraLog.note("import: the whole history goes into the profile's Chromium history at the next launch")
                return
            }
            try? fm.removeItem(at: file)
            CraLog.note(added >= 0 ? "import: \(added) pages into the profile's Chromium history" : "import: a whole history the engine couldn't read")
            self.takeWholeHistory()
        }
    }

    /// What hands whole-history files to the engine, held here and not in the store's @Observable body.
    static let wholeHistory = WholeHistoryHandoff()

    /// The Cra profile a source profile becomes: one already there of the same name is reused, so
    /// importing again (or rebuilding from Arc) doesn't add "Work" twice.
    private func importedProfile(named name: String) -> BrowserProfile {
        profiles.first { $0.name == name } ?? createProfile(name: name)
    }

    // MARK: Rebuild from Arc (GitHub #131)

    /// Spaces an import from before Cra kept Arc's profiles left on Default, that Arc has on a
    /// profile of their own (matched by name).
    func arcProfileMoves(_ plan: ImportPlan) -> [ArcProfileRebuild.Move] {
        let cra = orderedSpaces.map { ArcProfileRebuild.CraSpace(id: $0.id, title: $0.title, movable: $0.profileID == nil && !isIncognito(space: $0.id), sourceID: $0.importedArcSpaceID) }
        let arc = plan.spaces.map { ArcProfileRebuild.ArcSpace(title: $0.title, folder: $0.profile?.folder, name: $0.profile?.name ?? "Default", sourceID: $0.sourceID) }
        return ArcProfileRebuild.moves(cra: cra, arc: arc)
    }

    /// Puts each space on the Cra profile its Arc profile becomes; what Arc's profiles map to.
    @discardableResult
    func applyArcProfileMoves(_ moves: [ArcProfileRebuild.Move]) -> ImportProfileMap {
        var map = ImportProfileMap(folders: ["Default": "Default"])
        for m in moves where spaces[m.spaceID] != nil {
            let profile = map.folders[m.folder].flatMap { f in profiles.first { $0.directoryName == f } } ?? importedProfile(browser: "Arc", folder: m.folder, name: m.profileName)
            map.folders[m.folder] = profile.directoryName
            setProfile(profile.id, forSpace: m.spaceID)
        }
        return map
    }
}

/// The engine's side of WholeHistoryImport (#1726), for SidebarStore.takeWholeHistory.
@MainActor
final class WholeHistoryHandoff {
    /// Imports a whole-history file into a profile's Chromium history (CraEngineRuntime.importHistory): the file, the
    /// query to read it with, the profile's path, and what the engine answers. Set by the app; the store tests stand in.
    var engine: ((_ file: URL, _ query: String, _ profilePath: String?, _ done: @escaping @MainActor (Int) -> Void) -> Void)?
    /// A file is with the engine.
    var taking = false
    /// Imports still writing their copies.
    var copying = 0
}
