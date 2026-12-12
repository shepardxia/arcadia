import Foundation
import Observation

/// The single source of truth for spaces, tabs, folders, favorites, the
/// archive and window preferences. Mutations here are what Arc's
/// SidebarDataStore mutations do; persistence mirrors its Storable*.json files.
@MainActor
@Observable
final class SidebarStore {
    // MARK: State

    private(set) var spaces: [UUID: Space] = [:]
    /// The stored theme of a space whose theme an editor is previewing (`previewTheme`): what
    /// goes to disk until the editor saves, and what Cancel or Escape puts back.
    @ObservationIgnored private var storedThemes: [UUID: SpaceTheme] = [:]
    private(set) var spaceOrder: [UUID] = []
    /// Profiles besides Default, in the order they were made.
    private(set) var profiles: [BrowserProfile] = []
    /// The Default profile's name once renamed (#666); nil shows "Default".
    private(set) var defaultProfileName: String?
    /// Arc's favorites per profile, with Share Favorites on (#154): the list each profile's
    /// spaces show. One stays while no space uses its profile.
    private(set) var profileFavorites: [ProfileFavorites] = []
    /// Observed item by item (ItemTable): a view re-renders when an item it read changes.
    let items = ItemTable()
    private(set) var archive: [ArchivedItem] = [] { didSet { archiveChanged = true } }
    /// archive.json is by far the largest file; it is written only when the archive changed.
    @ObservationIgnored private var archiveChanged = false
    var prefs = WindowPrefs() {
        didSet {
            prefsStore.save(prefs.withoutIncognito)
            notifyItemReaders(of: oldValue)
        }
    }
    var settings = AppSettings() {
        didSet {
            // Deliver the disable edge inline, including master-switch/replacement and same-turn off/on.
            if oldValue.askOnPage && !settings.askOnPage {
                NotificationCenter.default.post(name: AskOnPage.disabledNotification, object: self)
            }
            settingsStore.save(settings)
            changedHere()
            if settings.tidyDownloads != oldValue.tidyDownloads { tidyDownloadsChanged(settings.tidyDownloads) }
            if settings.tidyTabs != oldValue.tidyTabs { tidyTabsChanged(settings.tidyTabs) }
            if settings.fiveSecondPreviews != oldValue.fiveSecondPreviews { fiveSecondPreviewsChanged(settings.fiveSecondPreviews) }
            if settings.tidyTabTitles != oldValue.tidyTabTitles { tidyTabTitlesChanged(settings.tidyTabTitles) }
        }
    }
    @ObservationIgnored var fiveSecondPreviewsChanged: (Bool) -> Void = { _ in }
    private(set) var history: [String: HistoryEntry] = [:]
    private var rankings = ProfileRankings()
    func ranking(for profile: UUID?) -> RankingData { rankings[profile] }
    /// Bumped on every structural change; cheap way for AppKit code to observe.
    private(set) var revision = 0
    /// The browser window that menu commands, new tabs and the command bar act on:
    /// the one the user is in (AppDelegate follows the key window).
    @ObservationIgnored var activeWindowID = UUID() {
        didSet { if !isStandalone(window: activeWindowID) { lastNormalWindowID = activeWindowID } }
    }
    /// The normal window in use last: where links from other apps and the Library go
    /// while an incognito or Blank Window is in front.
    @ObservationIgnored private(set) var lastNormalWindowID = UUID()
    /// Spaces of incognito windows. Not in `spaceOrder`, never saved.
    private(set) var incognitoSpaceIDs: Set<UUID> = []
    /// Spaces of Blank Windows (BlankWindow, #220): saved with the window, in no space list.
    private(set) var blankSpaceIDs: Set<UUID> = []
    /// Per window, the tab shown before the selected one: a close goes back to it (CloseSuccessor).
    /// Not saved: after a relaunch it has no page, so Arc wouldn't go back to it either.
    @ObservationIgnored private var previousTab: [UUID: UUID] = [:]
    /// Per window and space, the pinned row a collapsed pinned section keeps in sight (PinnedPeek).
    /// Not saved, like Arc's peekedPinnedSidebarItemID. Observed: the collapsed list draws it.
    private var pinnedPeeks: [UUID: [UUID: UUID]] = [:]
    /// Whether a tab's page is loaded; AppDelegate asks the windows' browser managers.
    @ObservationIgnored var hasPage: (UUID) -> Bool = { _ in true }
    /// A tab came into a space's pinned tabs from elsewhere (⌘D, a drag, a menu): Tidy Tab Titles
    /// may give it a shorter name (TidyTitlesService).
    @ObservationIgnored var tabPinned: (UUID) -> Void = { _ in }
    /// A page Chrome keeps out of incognito was opened from an incognito window and went to this
    /// normal window instead (#412): AppDelegate brings that window to the front.
    @ObservationIgnored var pageLeftIncognito: (UUID) -> Void = { _ in }
    /// Synchronous so an off/on change in one actor turn cannot revive an older download name.
    @ObservationIgnored var tidyDownloadsChanged: (Bool) -> Void = { _ in }
    @ObservationIgnored var tidyTabsChanged: (Bool) -> Void = { _ in }
    @ObservationIgnored var tidyTabsSpaceRemoved: (UUID) -> Void = { _ in }
    /// The UI window performing a synchronous tree edit; nested edits restore their caller's origin.
    @ObservationIgnored private(set) var pinningWindowID: UUID?

    func withPinningWindow(_ windowID: UUID, _ change: () -> Void) {
        let previous = pinningWindowID
        pinningWindowID = windowID
        defer { pinningWindowID = previous }
        change()
    }

    /// Settings replacement and Turn Off Max must invalidate any outstanding title generation.
    @ObservationIgnored var tidyTabTitlesChanged: (Bool) -> Void = { _ in }
    @ObservationIgnored var liveFolderChanged: (UUID) -> Void = { _ in }
    @ObservationIgnored private var liveFolderVersions: [UUID: UUID] = [:]

    // MARK: Persistence

    private let sidebarFile = JSONStore<SidebarDocument>("sidebar.json")
    private let archiveFile = JSONStore<[ArchivedItem]>("archive.json")
    private let prefsStore = JSONStore<WindowPrefs>("windows.json")
    private let settingsStore = JSONStore<AppSettings>("settings.json")
    private let historyFile = JSONStore<[HistoryEntry]>("history.json")
    private let rankingFile = JSONStore<ProfileRankings>("commandbar.json")
    /// Every date the store stamps or compares (AppComposition passes the app's clock).
    @ObservationIgnored let clock: Scheduler

    private static func freshSidebar() -> SidebarDocument {
        // The ringed planet is the Ionicons glyph stored under this Space icon key.
        SidebarDocument.fresh(title: "Space 1", icon: .symbol("globe.americas.fill"))
    }

    init(clock: Scheduler? = nil) {
        self.clock = clock ?? LiveScheduler.shared
        let doc = sidebarFile.load(or: Self.freshSidebar)
        for var s in doc.spaces {
            // An Auto theme saved before #677 gets today's dark half: its colours as Arc keeps them, not darkened.
            if let theme = SpaceThemeVariants.upgradedDarkHalf(s.theme) { s.theme = theme }
            if s.standaloneWindowID != nil {
                s.theme = BlankWindow.restoredTheme(s.theme)
                blankSpaceIDs.insert(s.id)
            }
            spaces[s.id] = s
        }
        profiles = doc.profiles ?? []
        defaultProfileName = doc.defaultProfileName
        profileFavorites = doc.profileFavorites ?? []
        spaceOrder = BlankWindow.spaceOrder(saved: doc.spaceOrder, spaces: doc.spaces)
        for it in doc.items { items[it.id] = it }
        let savedArchive = archiveFile.load(or: { [] })
        archive = normalizedArchive(savedArchive)
        archiveChanged = archive != savedArchive
        prefs = prefsStore.load(or: { WindowPrefs() })
        var loaded = settingsStore.load(or: { AppSettings() })
        loaded.migrateToolbarDefault(arcShowsToolbar: ArcImporter.showsToolbar)
        if loaded.pendingSuggestionOptOuts == nil {
            let keys = ["Default"] + profiles.map { $0.id.uuidString }
            loaded.pendingSuggestionOptOuts = loaded.searchSuggestions ? [] : Set(keys)
            settingsStore.save(loaded)
        }
        settings = loaded
        for h in historyFile.load(or: { [] }) { history[h.url] = h }
        // A Blank Window's space without its window goes; repair drops what was in it.
        for sid in BlankWindow.orphans(spaces: Array(spaces.values), windows: prefs.windows) {
            spaces[sid] = nil
            blankSpaceIDs.remove(sid)
        }
        repair()
        if prefs.windows.isEmpty { prefs.windows = [WindowSession()] }
        for i in prefs.windows.indices {
            let window = prefs.windows[i]
            let focused = window.focusedSpaceID.flatMap { spaces[$0] }
            if focused == nil || focused?.standaloneWindowID.map({ $0 != window.id }) == true {
                prefs.windows[i].focusedSpaceID = spaceOrder.first
            }
        }
        activeWindowID = prefs.windows[0].id
        lastNormalWindowID = prefs.windows.first { !isStandalone(window: $0.id) }?.id ?? activeWindowID
        migrateWindowSidebarPreferences()
        splitSharedFavorites(doc.favoritesContainerID)
        rankings = rankingFile.load(or: { ProfileRankings() })
        if let legacy = rankings.legacy {
            rankings = ProfileRankings()
            if profiles.isEmpty {
                rankings[nil] = legacy
            } else {
                for (id, dates) in legacy.recentlySwitchedToTabs where items[id] != nil {
                    rankings[profileID(item: id)].recentlySwitchedToTabs[id] = dates
                }
                for (query, url) in legacy.queriesToSelected {
                    guard let owners = history[url]?.profiles, owners.count == 1, let owner = owners.first else { continue }
                    rankings.dataByProfile[owner, default: RankingData()].queriesToSelected[query] = url
                }
            }
            rankingFile.saveNow(rankings)
        }
        // Lists as the setting has them, also in a file an older Cra or a hand edit wrote.
        settings.sharedFavorites ? shareFavorites() : unshareFavorites()
        for session in prefs.windows {
            let valid = session.selectedTabPerSpace.filter { space, tab in
                guard let owner = spaces[space], items[tab]?.isTab == true else { return false }
                if let windowID = owner.standaloneWindowID {
                    return windowID == session.id && isInSpace(tab, space)
                }
                // A shared Favorite can stay open after an ordinary Space switches profiles.
                return isInSpace(tab, space) || profileList(ofItem: tab) != nil
            }
            if valid.count != session.selectedTabPerSpace.count {
                updateWindow(session.id) { $0.selectedTabPerSpace = valid }
            }
        }
    }

    private func migrateWindowSidebarPreferences() {
        let collapsed = prefs.collapsedPinnedSpaces
        let dismissed = prefs.favoritesEmptyStateDismissed
        guard !collapsed.isEmpty || !dismissed.isEmpty || !prefs.expandedFolders.isEmpty || !prefs.peekedFolders.isEmpty else { return }
        var keys = Set(profileFavorites.filter { dismissed.contains($0.containerID) }.map { CommandBarProfileScope.key($0.profileID) })
        for space in spaces.values where dismissed.contains(space.favoritesContainerID) {
            keys.insert(CommandBarProfileScope.key(space.profileID))
        }
        var migrated = prefs
        for i in migrated.windows.indices where !migrated.windows[i].isIncognito {
            for id in prefs.expandedFolders where migrated.windows[i][folder: id] == nil {
                migrated.windows[i][folder: id] = .expanded
            }
            for (id, tabs) in prefs.peekedFolders where !tabs.isEmpty && migrated.windows[i][folder: id] == nil {
                migrated.windows[i][folder: id] = .peeked(tabs)
            }
            if !collapsed.isEmpty { migrated.windows[i].collapsedPinnedSpaces = (migrated.windows[i].collapsedPinnedSpaces ?? []).union(collapsed) }
            if !keys.isEmpty { migrated.windows[i].dismissedFavoritesProfiles = (migrated.windows[i].dismissedFavoritesProfiles ?? []).union(keys) }
        }
        migrated.expandedFolders.removeAll()
        migrated.peekedFolders.removeAll()
        migrated.collapsedPinnedSpaces.removeAll()
        migrated.favoritesEmptyStateDismissed.removeAll()
        prefs = migrated
        prefsStore.saveNow(migrated.withoutIncognito)
    }

    /// Make sure every space has its containers and no item points at a
    /// parent that is gone.
    func repair() {
        for (id, var space) in spaces {
            if items[space.favoritesContainerID] == nil {
                let c = SidebarItem.container(.favorites(spaceID: id), id: space.favoritesContainerID)
                items[c.id] = c
            }
            if items[space.pinnedContainerID] == nil {
                let c = SidebarItem.container(.pinned(spaceID: id), id: space.pinnedContainerID)
                items[c.id] = c
            }
            if items[space.todayContainerID] == nil {
                let c = SidebarItem.container(.today(spaceID: id), id: space.todayContainerID)
                items[c.id] = c
            }
            // A profile that is gone: the space falls back to Default (Arc does the same).
            if let p = space.profileID, !profiles.contains(where: { $0.id == p }) { space.profileID = nil }
            spaces[id] = space
        }
        // No space a window can list (none, or only Blank Windows' own).
        if spaceOrder.isEmpty {
            let doc = Self.freshSidebar()
            for s in doc.spaces { spaces[s.id] = s }
            spaceOrder = doc.spaceOrder
            for it in doc.items { items[it.id] = it }
        }
        // Containers of a space that is gone, with everything in them: an incognito window's,
        // which updateTab used to write to disk. Its tabs never showed in a space again, but
        // the command bar offered them in normal windows. They go before the orphan pass below
        // would move them into a space.
        func drop(_ root: UUID) {
            var pending = [root]
            while let id = pending.popLast() {
                guard let item = items[id] else { continue }
                items[id] = nil
                // A stale child list may still name a tab that moved to a surviving Space.
                pending.append(contentsOf: item.children.filter { items[$0]?.parentID == id })
            }
        }
        for (id, it) in items.all {
            guard let sid = it.container?.spaceID, spaces[sid] == nil, sid != ContainerKind.sharedFavoritesSpaceID else { continue }
            drop(id)
        }
        // Drop children references that do not resolve and orphans.
        for (id, var it) in items.all {
            it.children = it.children.filter { items[$0] != nil && items[$0]?.parentID == id }
            items[id] = it
        }
        for (id, it) in items.all where it.container == nil {
            if let p = it.parentID, let parent = items[p], parent.children.contains(id) { continue }
            // Orphan: put it in the first space's today list rather than losing it.
            if let space = spaceOrder.first.flatMap({ spaces[$0] }) {
                var fixed = it
                fixed.parentID = space.todayContainerID
                items[id] = fixed
                items[space.todayContainerID]?.children.append(id)
            }
        }
    }

    /// Favorites used to be one set every space shared. Each space gets its own
    /// copy of that set so nothing disappears anywhere; the focused space keeps
    /// the original tabs, other spaces get copies.
    private func splitSharedFavorites(_ sharedID: UUID?) {
        guard let sharedID, let shared = items[sharedID] else { return }
        for sid in spaceOrder {
            guard let space = spaces[sid] else { continue }
            var copies: [UUID: UUID] = [:]
            for child in shared.children {
                if sid == focusedSpaceID {
                    items[child]?.parentID = space.favoritesContainerID
                    items[space.favoritesContainerID]?.children.append(child)
                } else {
                    copySubtree(child, into: space.favoritesContainerID, copies: &copies)
                }
            }
            // A favorite open in this space stays open: it is now this space's copy.
            for i in prefs.windows.indices {
                prefs.windows[i].copyFolderDisclosure(copies)
                if let sel = prefs.windows[i].selectedTabPerSpace[sid], let copy = copies[sel] { prefs.windows[i].selectedTabPerSpace[sid] = copy }
            }
        }
        items[sharedID] = nil
        touch()
    }

    private func copySubtree(_ id: UUID, into parent: UUID, copies: inout [UUID: UUID]) {
        guard var it = items[id] else { return }
        let kids = it.children
        it.id = UUID()
        it.parentID = parent
        it.children = []
        copies[id] = it.id
        items[it.id] = it
        items[parent]?.children.append(it.id)
        for k in kids { copySubtree(k, into: it.id, copies: &copies) }
        if var split = it.split {
            split.focusTabID = split.focusTabID.flatMap { copies[$0] }
            split.widthFactors = Dictionary(uniqueKeysWithValues: split.widthFactors.compactMap { id, factor in
                copies[id].map { ($0, factor) }
            })
            items[it.id]?.data = .split(split)
        }
    }

    func save() {
        sidebarFile.save(document)
        if archiveChanged {
            archiveChanged = false
            archiveFile.save(archive)
        }
    }

    func saveAll() {
        sidebarFile.saveNow(document)
        archiveFile.saveNow(archive)
        prefsStore.saveNow(prefs.withoutIncognito)
        settingsStore.saveNow(settings)
        historyFile.saveNow(Array(history.values))
        rankingFile.saveNow(rankings)
    }

    private func touch() {
        pruneEmptyGroups()
        revision &+= 1
        save()
        changedHere()
    }

    /// Told, at once, of every change to the sidebar or the settings: sync writes its bundle a few
    /// seconds after the last one instead of at its next 30-second look (#598).
    @ObservationIgnored var onChange: [@MainActor () -> Void] = []
    private func changedHere() { for f in onChange { f() } }

    // MARK: Windows

    private func windowIndex(_ id: UUID?) -> Int {
        prefs.windows.firstIndex { $0.id == (id ?? activeWindowID) } ?? prefs.windows.firstIndex { $0.id == activeWindowID } ?? 0
    }

    /// windows.json restores front to back. Only an actual window focus changes that order.
    func windowBecameFront(_ id: UUID) {
        guard let index = prefs.windows.firstIndex(where: { $0.id == id }) else { return }
        activeWindowID = id
        guard index != 0, !prefs.windows[index].isIncognito else { return }
        var windows = prefs.windows
        let front = windows.remove(at: index)
        windows.insert(front, at: 0)
        prefs.windows = windows
    }

    /// A window's state; an unknown id (a window that is gone) reads as the active window.
    func window(_ id: UUID? = nil) -> WindowSession { prefs.windows[windowIndex(id)] }

    /// No-op for a window that is gone.
    func updateWindow(_ id: UUID?, _ change: (inout WindowSession) -> Void) {
        guard let i = prefs.windows.firstIndex(where: { $0.id == (id ?? activeWindowID) }) else { return }
        var w = prefs.windows[i]
        change(&w)
        guard w != prefs.windows[i] else { return }
        // Whatever changes what the window shows (a pick, a close, a space switch), the tab it
        // showed is the one a close goes back to (CloseSuccessor; Arc counts space switches too).
        let shown = { (s: WindowSession) in s.focusedSpaceID.flatMap { s.selectedTabPerSpace[$0] } }
        if shown(w) != shown(prefs.windows[i]) { previousTab[w.id] = shown(prefs.windows[i]) }
        // A pinned tab coming on screen is the one its collapsed section keeps in sight; a
        // favorite or a Today tab leaves the one before (Arc's peekedPinnedSidebarItemID).
        var peeks = pinnedPeeks[w.id] ?? [:]
        for (sid, tab) in w.selectedTabPerSpace where prefs.windows[i].selectedTabPerSpace[sid] != tab {
            peeks[sid] = PinnedPeek.showing(pinnedRow: pinnedRow(of: tab, in: sid), peek: peeks[sid])
        }
        if peeks != (pinnedPeeks[w.id] ?? [:]) { pinnedPeeks[w.id] = peeks }
        prefs.windows[i] = w
    }

    /// The row a tab draws in a space's pinned section (the tab, or the split holding it); nil
    /// when it isn't pinned there.
    private func pinnedRow(of tab: UUID, in sid: UUID) -> UUID? {
        guard let row = splitContaining(tab) ?? items[tab], rootContainer(of: row.id) == .pinned(spaceID: sid) else { return nil }
        return row.id
    }

    /// Every row a space's pinned section can draw, in sidebar order: tabs and splits, the ones
    /// in folders included.
    private func pinnedRows(in space: Space) -> [UUID] {
        var out: [UUID] = []
        func walk(_ id: UUID) {
            for c in children(of: id) {
                if c.isTab || c.isSplit { out.append(c.id) } else { walk(c.id) }
            }
        }
        walk(space.pinnedContainerID)
        return out
    }

    /// A new window on `spaceID` with nothing open yet (never on another window's own space).
    func addWindow(spaceID: UUID, frame: String?) -> WindowSession {
        let w = WindowSession(focusedSpaceID: isStandalone(space: spaceID) ? spaceOrder.first : spaceID, frame: frame,
                              sidebarVisible: prefs.sidebarVisibleInNewWindows)
        prefs.windows.append(w)
        return w
    }

    func sidebarWidth(in windowID: UUID) -> Double {
        window(windowID).sidebarWidth ?? prefs.sidebarWidth
    }

    func setSidebarWidth(_ width: Double, in windowID: UUID, newWindowDefault: Double) {
        let previous = prefs.sidebarWidth
        let next = SidebarWidth.clamped(newWindowDefault)
        // Older sessions and newly opened windows inherit the default until it changes.
        var windows = prefs.windows
        for i in windows.indices {
            if windows[i].id == windowID { windows[i].sidebarWidth = SidebarWidth.clamped(width) }
            else if next != previous && windows[i].sidebarWidth == nil { windows[i].sidebarWidth = previous }
        }
        if windows != prefs.windows { prefs.windows = windows }
        if next != previous { prefs.sidebarWidth = next }
    }

    /// The sidebar hidden or shown by choice (⌘S, a drag of its edge): the window's, and what a new window
    /// opens with from now on, as in Arc (#644). The Library bringing a hidden sidebar out is no choice.
    func chooseSidebar(visible: Bool, window id: UUID) {
        updateWindow(id) { $0.sidebarVisible = visible }
        if prefs.sidebarVisibleInNewWindows != visible { prefs.sidebarVisibleInNewWindows = visible }
    }

    /// Arc's "When opening Arc, restore windows from previous session" turned off: launch keeps
    /// one window, the one in use last (a normal one when that was a Blank or incognito window).
    func keepOnlyActiveWindow() {
        let keep = prefs.windows.first { $0.id == activeWindowID && !isStandalone(window: $0.id) }
            ?? prefs.windows.first { !isStandalone(window: $0.id) } ?? prefs.windows.first
        guard let keep else { return }
        for w in prefs.windows where w.id != keep.id { removeWindow(w.id) }
        activeWindowID = keep.id
    }

    /// The last window is never removed: closing it only hides it. An incognito or Blank
    /// Window's tabs go with it (not to the Library): Arc drops a Blank Window's sidebar.
    func removeWindow(_ id: UUID) {
        guard prefs.windows.count > 1, let gone = prefs.windows.first(where: { $0.id == id }) else { return }
        let own = isStandalone(window: id) ? gone.focusedSpaceID : nil
        prefs.windows.removeAll { $0.id == id }
        pinnedPeeks[id] = nil
        previousTab[id] = nil
        if lastNormalWindowID == id, let normal = prefs.windows.first(where: { !isStandalone(window: $0.id) }) {
            lastNormalWindowID = normal.id
        }
        if activeWindowID == id { activeWindowID = prefs.windows.first { !isStandalone(window: $0.id) }?.id ?? prefs.windows[0].id }
        if let sid = own, let space = spaces[sid] {
            invalidateTidySpace(sid)
            var ids = Set<UUID>()
            collectSubtree(of: space, into: &ids)
            for i in ids { items[i] = nil }
            spaces[sid] = nil
            incognitoSpaceIDs.remove(sid)
            blankSpaceIDs.remove(sid)
            touch()
        }
    }

    /// Arc's Blank Window (⌃⌘N, #220): a window in the normal profile with a sidebar of its
    /// own, "This Window", that none of the spaces' tabs show in. Saved and restored with it.
    func addBlankWindow(frame: String?) -> WindowSession {
        var w = WindowSession(frame: frame, sidebarVisible: prefs.sidebarVisibleInNewWindows)
        let (space, containers) = BlankWindow.space(window: w.id, at: clock.now)
        for c in containers { items[c.id] = c }
        spaces[space.id] = space
        blankSpaceIDs.insert(space.id)
        w.focusedSpaceID = space.id
        prefs.windows.append(w)
        touch()
        return w
    }

    /// A torn-off tab (#219) moves into a Blank Window's tabs and opens there; the window it left
    /// loses it, as in Arc (no other tab opens in its place). A new Blank Window takes the tab's
    /// profile, so its page stays signed in and isn't loaded again elsewhere (#288; Arc keeps the
    /// window on the space's profile).
    func moveToBlankWindow(_ id: UUID, window: UUID) {
        let sid = focusedSpaceID(window: window)
        guard isBlank(space: sid), let space = spaces[sid], items[id]?.isTab == true else { return }
        if children(of: space.todayContainerID).isEmpty {
            let profile = profileID(item: id)
            spaces[sid]?.profileID = profile
        }
        moveItem(id, to: space.todayContainerID, index: 0)
        guard items[id]?.parentID == space.todayContainerID else { return }
        tookTab(id, into: window, open: true)
    }

    /// A torn-off pinned tab (#219) stays where it is, in its folder too, and the Blank Window opens the same
    /// address as a tab of its own (TabTearOff.copiesTab, Arc 1.174.2). The window takes the tab's profile (#288).
    func copyToBlankWindow(_ id: UUID, window: UUID) {
        let sid = focusedSpaceID(window: window)
        guard isBlank(space: sid), let space = spaces[sid], let tab = items[id]?.tab else { return }
        if children(of: space.todayContainerID).isEmpty {
            let profile = profileID(item: id)
            spaces[sid]?.profileID = profile
        }
        createTab(url: tab.url, title: tab.savedTitle, in: sid, parent: space.todayContainerID, index: 0, window: window)
    }

    /// A tab that came into a window's list from another window (a tear-off, or a drop on its
    /// sidebar): windows that had it open in another space let it go, and it opens here if it
    /// was open there (Arc showed a dropped tab in the window it was dropped on) or `open` says
    /// so. Windows on the same space keep it open (#4).
    func tookTab(_ id: UUID, into window: UUID, open: Bool = false) {
        let sid = focusedSpaceID(window: window)
        guard isInSpace(id, sid) else { return }
        var wasOpen = open
        for w in prefs.windows where w.id != window {
            for (s, tab) in w.selectedTabPerSpace where tab == id && s != sid && !isInSpace(id, s) {
                wasOpen = wasOpen || w.focusedSpaceID == s
                updateWindow(w.id) { $0.selectedTabPerSpace[s] = nil }
            }
        }
        if wasOpen { selectTab(id, window: window) }
    }

    /// A Blank Window's "Move to…" (Arc 1.172): its tabs go to the top of the space's Today in
    /// their order and the window lets them go. Returns the tab it had open, which AppDelegate
    /// opens in the main window before it closes the Blank Window.
    @discardableResult
    func moveBlankWindowTabs(_ window: UUID, toSpace sid: UUID) -> UUID? {
        let own = focusedSpaceID(window: window)
        guard isBlank(space: own), let blank = spaces[own], let target = spaces[sid], !isStandalone(space: sid) else { return nil }
        let open = selectedTabID(in: own, window: window)
        // Move bottom to top so each insertion at zero preserves the visible order.
        for row in children(of: blank.todayContainerID).reversed() {
            moveItem(row.id, to: target.todayContainerID, index: 0, movingBlankWindow: true)
        }
        let movedSelection = open.flatMap { isInSpace($0, sid) ? $0 : nil }
        if movedSelection != nil { updateWindow(window) { $0.selectedTabPerSpace[own] = nil } }
        touch()
        return movedSelection
    }

    func isBlank(space id: UUID?) -> Bool { id.map(blankSpaceIDs.contains) ?? false }
    /// A space only its own window shows: an incognito or Blank Window's.
    func isStandalone(space id: UUID?) -> Bool { isIncognito(space: id) || isBlank(space: id) }
    func isBlank(window id: UUID?) -> Bool {
        guard let w = prefs.windows.first(where: { $0.id == (id ?? activeWindowID) }), let sid = w.focusedSpaceID else { return false }
        return spaces[sid]?.standaloneWindowID == w.id
    }
    /// A window showing only a space of its own (incognito or Blank): no space list, no paging.
    func isStandalone(window id: UUID?) -> Bool { window(id).isIncognito || isBlank(window: id) }

    /// Arc's New Incognito Window: a window with a space of its own whose tabs load
    /// in an off-the-record profile and are never written anywhere. That is `profileID`'s, the profile
    /// of the space it was opened from, as each Chrome profile has its own incognito (GitHub #620): its
    /// extensions and their "Allow in Incognito". nil or a profile that is gone: Default's.
    func addIncognitoWindow(frame: String?, profileID: UUID? = nil) -> WindowSession {
        let id = UUID()
        let favorites = SidebarItem.container(.favorites(spaceID: id))
        let pinned = SidebarItem.container(.pinned(spaceID: id))
        let today = SidebarItem.container(.today(spaceID: id))
        for c in [favorites, pinned, today] { items[c.id] = c }
        spaces[id] = Space(id: id, title: "Incognito", emoji: "", theme: .incognito, favoritesContainerID: favorites.id,
                           pinnedContainerID: pinned.id, todayContainerID: today.id, createdAt: clock.now,
                           profileID: profile(profileID)?.id)
        incognitoSpaceIDs.insert(id)
        let w = WindowSession(focusedSpaceID: id, frame: frame, sidebarVisible: prefs.sidebarVisibleInNewWindows, isIncognito: true)
        prefs.windows.append(w)
        return w
    }

    func isIncognito(space id: UUID?) -> Bool { id.map(incognitoSpaceIDs.contains) ?? false }
    func isIncognito(item id: UUID) -> Bool { isIncognito(space: spaceID(ofItem: id)) }

    /// A private window owns its Space. Regular Spaces and Blank Windows can exchange tabs.
    func canMoveItem(_ id: UUID, toSpace destination: UUID) -> Bool {
        guard let source = spaceID(ofItem: id) else { return false }
        return source == destination || (!isIncognito(space: source) && !isIncognito(space: destination))
    }

    func allowsSidebarCommand(_ command: String, window: UUID) -> Bool {
        switch command {
        case "editSpace", "deleteSpace", "nextSpace", "previousSpace", "manageSpaces", "changeProfile":
            return !isStandalone(window: window)
        case "pinTab", "favoriteTab", "newFolder", "resetTab":
            return !isBlank(space: focusedSpaceID(window: window))
        case "newProfile", "newEasel":
            return !self.window(window).isIncognito
        default:
            return true
        }
    }

    /// The spaces a window pages between: an incognito or Blank Window has only its own.
    func pagedSpaces(window id: UUID?) -> [Space] {
        let w = window(id)
        if isStandalone(window: w.id), let s = w.focusedSpaceID.flatMap({ spaces[$0] }) { return [s] }
        return orderedSpaces
    }

    /// The tabs a window may show and the command bar may offer there: an incognito or Blank
    /// Window's own tabs, or every tab of the spaces.
    func profileTabs(window id: UUID?) -> [SidebarItem] {
        profileTabs(fromSpace: focusedSpaceID(window: id))
    }

    func profileTabs(fromSpace sid: UUID) -> [SidebarItem] {
        if isStandalone(space: sid), let s = spaces[sid] {
            return tabs(under: s.favoritesContainerID) + tabs(under: s.pinnedContainerID) + tabs(under: s.todayContainerID)
        }
        // Not the favorites of a profile no space uses (#154): nothing shows them. Walked space by space, each
        // container once (spaces can share one favorites list), not a parent walk per tab: at 5,000 tabs that
        // was most of ⌘T's first keystroke (#617). The same tabs; allTabs() had no order either.
        var walked = Set<UUID>()
        var out: [SidebarItem] = []
        func walk(_ id: UUID, depth: Int) {
            guard depth < 64 else { return }
            for c in children(of: id) {
                if c.isTab { out.append(c) } else { walk(c.id, depth: depth + 1) }
            }
        }
        for (sid, s) in spaces where !isStandalone(space: sid) {
            for c in [s.favoritesContainerID, s.pinnedContainerID, s.todayContainerID] where walked.insert(c).inserted {
                walk(c, depth: 0)
            }
        }
        return out
    }

    private func collectSubtree(of space: Space, into ids: inout Set<UUID>) {
        func walk(_ id: UUID) {
            ids.insert(id)
            for c in items[id]?.children ?? [] { walk(c) }
        }
        for c in [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID] { walk(c) }
    }

    // MARK: Lookup

    var orderedSpaces: [Space] { spaceOrder.compactMap { spaces[$0] } }
    /// Arc's single-space mode: one space and the header turned off. Incognito and Blank Windows keep theirs.
    /// Arc's "Allow websites to get your theme data": the `:root` rule a tab's pages get, from its
    /// space's theme in the scheme pages see (View ▸ Appearance, else the Mac's); nil when off or
    /// incognito.
    /// Arc's "Block Cookie Banners": the stylesheet a tab's pages get, nil while it's off.
    func cookieBannerCSS(item id: UUID) -> String? { settings.blockCookieBanners ? CookieBanners.css : nil }

    func themeDataCSS(item id: UUID, systemDark: Bool) -> String? {
        guard settings.shareThemeWithWebsites, !isIncognito(item: id),
              let theme = spaceID(ofItem: id).flatMap({ spaces[$0]?.theme }) else { return nil }
        let dark = settings.websiteAppearance == .dark || (settings.websiteAppearance == .automatic && systemDark)
        return ":root { " + ArcThemeData.declarations(theme: theme, dark: dark) + " }"
    }

    func hidesSpaceHeader(_ id: UUID) -> Bool {
        isIncognito(space: id) || (!settings.showSpaceHeaderOnSingleSpace && spaceOrder.count == 1 && !isStandalone(space: id))
    }
    func focusedSpaceID(window id: UUID?) -> UUID {
        window(id).focusedSpaceID.flatMap { spaces[$0] != nil ? $0 : nil } ?? spaceOrder.first!
    }
    func focusedSpace(window id: UUID?) -> Space { spaces[focusedSpaceID(window: id)] ?? orderedSpaces.first! }
    var focusedSpaceID: UUID { focusedSpaceID(window: nil) }
    var focusedSpace: Space { focusedSpace(window: nil) }

    func item(_ id: UUID) -> SidebarItem? { items[id] }
    func space(_ id: UUID) -> Space? { spaces[id] }

    func children(of id: UUID) -> [SidebarItem] {
        (items[id]?.children ?? []).compactMap { items[$0] }
    }

    /// Depth-first list of every tab under a container or folder.
    func tabs(under id: UUID) -> [SidebarItem] {
        var out: [SidebarItem] = []
        func walk(_ id: UUID) {
            for c in children(of: id) {
                if c.isTab { out.append(c) } else if c.isFolder || c.isSplit { walk(c.id) }
            }
        }
        walk(id)
        return out
    }

    func tabCount(under id: UUID) -> Int {
        lazyTabs(under: id).reduce(0) { count, _ in count + 1 }
    }

    func allTabs() -> [SidebarItem] { items.values.filter { $0.isTab } }

    /// Both MCP discovery and direct ID access use the same private-tab boundary.
    func mcpTab(_ id: UUID) -> SidebarItem? {
        guard let item = items[id], item.isTab, !isIncognito(item: id),
              spaceID(ofItem: id) != nil else { return nil }
        return item
    }

    /// Tab rows of a space's pinned and today lists in sidebar order, open
    /// folders included (what a ⇧-click range spans).
    func listedTabIDs(in spaceID: UUID, window: UUID? = nil) -> [UUID] {
        guard let space = spaces[spaceID] else { return [] }
        var out: [UUID] = []
        func append(_ item: SidebarItem) {
            if item.isTab { out.append(item.id) }
            else if item.isFolder, isExpanded(item.id, window: window) {
                children(of: item.id).forEach(append)
            } else if item.isFolder {
                out.append(contentsOf: peekedTabs(in: item.id, window: window).map(\.id))
            }
        }
        listedPinnedItems(in: space, window: window).forEach(append)
        children(of: space.todayContainerID).forEach(append)
        return out
    }

    /// The top-level pinned rows a space's list draws. Collapsed, only the pinned row of the open
    /// tab stays, and the one last open after a favorite or a Today tab is picked (PinnedPeek).
    func listedPinnedItems(in space: Space, window: UUID? = nil) -> [SidebarItem] {
        guard isPinnedCollapsed(space.id, window: window) else { return children(of: space.pinnedContainerID) }
        let open = selectedTabID(in: space.id, window: window).flatMap { pinnedRow(of: $0, in: space.id) }
        let peek = pinnedPeeks[self.window(window).id]?[space.id]
        return PinnedPeek.listed(open: open, peek: peek, pinnedRows: pinnedRows(in: space)).compactMap { items[$0] }
    }

    /// Every tab of a space, favorites + pinned + today, in sidebar order, each pane of a split
    /// on its own (⌘1…⌘9 count a split once: `numberedTabs`).
    func visibleTabs(in spaceID: UUID) -> [SidebarItem] {
        guard let space = spaces[spaceID] else { return [] }
        return tabs(under: space.favoritesContainerID) + tabs(under: space.pinnedContainerID) + tabs(under: space.todayContainerID)
    }

    /// `visibleTabs(in:).count`, counted no further than `limit`: the Tabs menu only needs to know
    /// whether Next and Previous Tab have somewhere to go (#622), and listing 5,000 tabs took 9 ms
    /// on every check of the menu.
    func visibleTabCount(in spaceID: UUID, upTo limit: Int) -> Int {
        guard let space = spaces[spaceID], limit > 0 else { return 0 }
        var count = 0
        func walk(_ id: UUID) -> Bool {
            for child in items[id]?.children ?? [] {
                guard let c = items[child] else { continue }
                if c.isTab { count += 1; if count >= limit { return true } }
                else if c.isFolder || c.isSplit, walk(c.id) { return true }
            }
            return false
        }
        _ = [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID].contains(where: walk)
        return count
    }

    /// What ⌘1…⌘9 go to, one entry per sidebar item (Arc: "Go to Sidebar Item N"): a split is
    /// one item, opened on the pane focused last as a click on its row does, so a split favorite
    /// takes one number. Folders open or closed list their tabs, as before.
    func numberedTab(_ number: Int, in spaceID: UUID, window: UUID? = nil) -> UUID? {
        guard (1...9).contains(number), let space = spaces[spaceID] else { return nil }
        let selected = selectedTabID(in: spaceID, window: window)
        let fromEnd = number == 9
        var remaining = fromEnd ? 1 : number

        func find(in ids: [UUID]) -> UUID? {
            for offset in ids.indices {
                let id = ids[fromEnd ? ids.count - 1 - offset : offset]
                guard let item = items[id] else { continue }
                if item.isFolder || item.container != nil {
                    if let match = find(in: item.children) { return match }
                    continue
                }
                let tab = item.isSplit ? focusedPane(of: item, selected: selected) : (item.isTab ? id : nil)
                guard let tab else { continue }
                remaining -= 1
                if remaining == 0 { return tab }
            }
            return nil
        }
        return find(in: [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID])
    }

    /// The pane a split opens on: the one focused last, else its first.
    func focusedPane(of split: SidebarItem, selected: UUID?) -> UUID? {
        if let selected, split.children.contains(selected) { return selected }
        return split.split?.focusTabID.flatMap { split.children.contains($0) ? $0 : nil } ?? split.children.first
    }

    /// Which container an item ultimately lives in.
    func rootContainer(of id: UUID) -> ContainerKind? { rootContainerItem(of: id)?.container }

    private func rootContainerItem(of id: UUID) -> SidebarItem? {
        var cur = items[id]
        var hops = 0
        while let c = cur, hops < 64 {
            if c.container != nil { return c }
            guard let p = c.parentID else { return nil }
            cur = items[p]
            hops += 1
        }
        return nil
    }

    /// The space an item is in. Shared favorites (#154) are in every space of their profile:
    /// then it's the window's space when that is one of them, else the first.
    func spaceID(ofItem id: UUID, window: UUID? = nil) -> UUID? {
        guard let root = rootContainerItem(of: id), let kind = root.container else { return nil }
        guard case .favorites(let owner) = kind, owner == ContainerKind.sharedFavoritesSpaceID else { return kind.spaceID }
        if let focused = untrackedWindow(window).focusedSpaceID, spaces[focused]?.favoritesContainerID == root.id { return focused }
        return spaceOrder.first { spaces[$0]?.favoritesContainerID == root.id }
    }

    /// Whether a space lists the item: its own, or favorites it shares.
    func isInSpace(_ id: UUID, _ sid: UUID) -> Bool {
        guard let root = rootContainerItem(of: id)?.id, let s = spaces[sid] else { return false }
        return [s.favoritesContainerID, s.pinnedContainerID, s.todayContainerID].contains(root)
    }

    /// The spaces that show an item: one, every space on its profile for a shared favorite, or
    /// none for one on a profile no space uses.
    func spaceIDs(ofItem id: UUID) -> [UUID] {
        guard let root = rootContainerItem(of: id), let kind = root.container else { return [] }
        guard case .favorites(let owner) = kind, owner == ContainerKind.sharedFavoritesSpaceID else { return [kind.spaceID] }
        return spaceOrder.filter { spaces[$0]?.favoritesContainerID == root.id }
    }

    func isPinned(_ id: UUID) -> Bool {
        switch rootContainer(of: id) {
        case .pinned, .favorites: return true
        default: return false
        }
    }

    func isFavorite(_ id: UUID) -> Bool {
        if case .favorites? = rootContainer(of: id) { return true }
        return false
    }

    func selectedTabID(in spaceID: UUID, window: UUID? = nil) -> UUID? {
        guard let id = self.window(window).selectedTabPerSpace[spaceID], items[id]?.isTab == true else { return nil }
        return id
    }
    func selectedTabID(window: UUID?) -> UUID? {
        isMakingSpace(window: window) ? nil : selectedTabID(in: focusedSpaceID(window: window), window: window)
    }

    /// Windows showing Arc's Create a Space page. Such a window shows the new space's empty page,
    /// not the page of the space it was opened on, so it has no selected tab and no panes until the
    /// page is left; what each space has selected is untouched.
    var windowsMakingSpace: Set<UUID> = []
    func isMakingSpace(window: UUID?) -> Bool {
        !windowsMakingSpace.isEmpty && windowsMakingSpace.contains(window ?? activeWindowID)
    }
    func selectedTab(window: UUID?) -> SidebarItem? { selectedTabID(window: window).flatMap { items[$0] } }
    var selectedTabID: UUID? { selectedTabID(window: nil) }
    var selectedTab: SidebarItem? { selectedTab(window: nil) }

    // MARK: Tabs

    @discardableResult
    func createTab(url: String, title: String = "", in spaceID: UUID? = nil, pinned: Bool = false,
                   select: Bool = true, parent: UUID? = nil, index: Int? = nil, window: UUID? = nil,
                   referrer: UUID? = nil) -> SidebarItem {
        var sid = spaceID ?? focusedSpaceID(window: window), window = window, parent = parent, index = index
        // Chrome's Settings, Extensions, History and password pages never load in incognito: as in
        // Chrome they open in the normal window in use last, which comes to the front (#412).
        let leavesIncognito = isIncognito(space: sid) && !IncognitoPages.allows(url)
        if leavesIncognito {
            window = lastNormalWindowID
            sid = focusedSpaceID(window: lastNormalWindowID)
            parent = nil
            index = nil
        }
        let space = spaces[sid] ?? focusedSpace(window: window)
        let requestedParent = parent ?? (pinned ? space.pinnedContainerID : space.todayContainerID)
        let parentID = liveFolder(containing: requestedParent) == nil ? requestedParent : space.todayContainerID
        var tab = SidebarItem.tab(url, title: title, parent: parentID)
        tab.data = .tab({
            var t = TabData(url: url, title: title)
            if !title.isEmpty, isPinned(parentID) { t.makeCurrentPageHome() }
            t.activeTabBeforeCreationID = selectedTabID(in: sid, window: window)
            t.referrerID = leavesIncognito ? nil : referrer
            // A background tab joins ⌃Tab's recent tabs when opened, as in Arc.
            if !select { t.timeLastActiveAt = clock.now }
            return t
        }())
        tab.isUnread = !select
        items[tab.id] = tab
        var p = items[parentID]!
        let at = index ?? (settings.newTabsAtTop && !pinned ? 0 : p.children.count)
        p.insertChild(tab.id, at: at)
        items[parentID] = p
        if select { selectTab(tab.id, window: window) } else { touch() }
        if leavesIncognito, let window {
            activeWindowID = window
            pageLeftIncognito(window)
        }
        return tab
    }

    /// Links from Today go directly below their source row, including links from a split pane.
    /// A background link can follow earlier links from the same source when that preference is enabled.
    func createLinkTab(_ url: String, from source: UUID?, background: Bool, window: UUID?) -> SidebarItem {
        let space = source.flatMap { spaceID(ofItem: $0, window: window) }
        let slot = source.flatMap { id in
            LinkTabPlacement.belowSource(id, afterEarlierLinks: background && settings.backgroundTabsBelowCurrent) { items[$0] }
        }
        return createTab(url: url, in: space, select: !background, parent: slot?.parent,
                         index: slot?.index, window: window, referrer: source)
    }

    /// What Back does on tab `id`, whose page `canGoBack` or not: a tab a link opened, with no
    /// page behind, closes to the tab it came from while that one is still in the sidebar (#273).
    /// `swipe`: a two-finger swipe back over the page asks (#370).
    func backStep(_ id: UUID, canGoBack: Bool, swipe: Bool = false, window: UUID? = nil) -> BackToReferrer.Step {
        // Toolbar refreshes ask for every visible pane. Page history needs no sidebar lookup.
        if canGoBack { return .history }
        guard let referrer = items[id]?.tab?.referrerID, items[referrer]?.isTab == true else { return .none }
        guard let source = spaceID(ofItem: referrer, window: window),
              let destination = spaceID(ofItem: id, window: window) else { return .none }
        // Back closes this tab only if its window can actually select the opener.
        if source != destination && (isStandalone(space: source) || isStandalone(space: destination)) { return .none }
        let inSplit = splitContaining(id) != nil, pinned = isPinned(id)
        return swipe
            ? BackToReferrer.swipeBack(pageCanGoBack: canGoBack, tab: id, referrer: referrer, inSplit: inSplit, pinned: pinned)
            : BackToReferrer.step(canGoBack: canGoBack, tab: id, referrer: referrer, inSplit: inSplit, pinned: pinned)
    }

    /// Back's `.close`: the tab goes to the archive like ⌘W and `referrer` is shown in `window`.
    func closeToReferrer(_ id: UUID, referrer: UUID, window: UUID?) {
        archiveTab(id, reason: .manual, window: window)
        selectTab(referrer, window: window)
    }

    /// Favorites closed with ⌘W whose pages kept running (#740): ⌃Tab leaves them out until they're picked again,
    /// as in Arc (RecentTabOrder.listsPane, #784). Not saved: a relaunch unloads them anyway.
    var favoritesClosedWithCmdW: Set<UUID> = []

    func selectTab(_ id: UUID?, window: UUID? = nil, in requestedSpace: UUID? = nil) {
        var w = self.window(window).id
        // A space's tab picked while an incognito or Blank Window is in front (a link from
        // another app, the Library) opens in the last normal window.
        if window == nil, let id, isStandalone(window: w), spaceID(ofItem: id) != focusedSpaceID(window: w) { w = lastNormalWindowID }
        let focused = focusedSpaceID(window: w)
        guard let id else {
            updateWindow(w) { $0.selectedTabPerSpace[focused] = nil }
            touch()
            return
        }
        guard items[id]?.isTab == true else { return }
        // A shared Favorite can be selected in any Space that lists it. Little Arc
        // supplies its Open In destination even when the receiving window shows another Space.
        let sid = requestedSpace.flatMap { isInSpace(id, $0) ? $0 : nil } ?? spaceID(ofItem: id, window: w) ?? focused
        // Incognito and Blank Windows show only their own tabs, and only there.
        guard isStandalone(window: w) ? sid == focused : !isStandalone(space: sid) else { return }
        updateWindow(w) {
            $0.focusedSpaceID = sid
            $0.selectedTabPerSpace[sid] = id
        }
        favoritesClosedWithCmdW.remove(id)
        noteShown(id, window: w)
        if !isIncognito(space: sid) {
            let profile = profileID(space: sid)
            var dates = rankings[profile].recentlySwitchedToTabs[id] ?? []
            dates.append(clock.now)
            if dates.count > 10 { dates.removeFirst(dates.count - 10) }
            rankings[profile].recentlySwitchedToTabs[id] = dates
            rankingFile.save(rankings)
        }
        touch()
    }

    /// A tab coming on screen, picked or handed the selection by a close: it's read and last
    /// active now (Arc clears the unread mark either way).
    private func noteShown(_ id: UUID, window: UUID) {
        guard var it = items[id] else { return }
        it.isUnread = false
        if var t = it.tab { t.timeLastActiveAt = clock.now; it.data = .tab(t) }
        items[id] = it
        // Selecting a pane focuses it inside its split (Arc: focusItemID).
        if let p = it.parentID, var split = items[p], var s = split.split {
            s.focusTabID = id
            s.timeLastActiveAt = clock.now
            split.data = .split(s)
            items[p] = split
        }
        // In a closed folder the tab shows under the outermost closed one (Arc, GitHub #85).
        let ancestors = folderChain(of: id)
        if !ancestors.isEmpty { updateWindow(window) { $0.peek(tab: id, in: ancestors) } }
    }

    func updateTab(_ id: UUID, url: String? = nil, title: String? = nil) {
        guard var it = items[id], var t = it.tab else { return }
        if let url, !url.isEmpty, url != "about:blank" {
            t.url = url
            // A pinned tab that never had a page (a new pane of a pinned split) takes its first one as home.
            if !isPinned(id) || t.savedURL.isEmpty || t.savedURL == "about:blank" { t.savedURL = url }
            t.faviconKey = FaviconKey.key(after: t.faviconKey, goingTo: url)
        }
        if let liveURL = t.liveItemURL, LiveItemPage.shows(t.url, item: liveURL) {
            if let parentID = it.parentID,
               let item = items[parentID]?.liveFolder?.plugin?.snapshot?.items.first(where: { $0.url == liveURL }) {
                t.savedTitle = item.title
            }
        } else if let title {
            t.noteTitle(title, pinned: isPinned(id))
        }
        // Pages report titles and addresses over and over while they load, and every write to
        // `items` re-renders the sidebar's lists: only real changes are written.
        guard t != it.tab else { return }
        let wasEmpty = it.isEmptyTab
        it.data = .tab(t)
        items[id] = it
        // The window's layout (refresh) only depends on a tab becoming or ceasing to be an
        // empty pane; the rows and the toolbar observe the tab themselves.
        if it.isEmptyTab != wasEmpty { revision &+= 1 }
        // The document leaves incognito windows' tabs out.
        sidebarFile.save(document, delay: 2)
    }

    func setPageHeading(_ heading: String?, for id: UUID) {
        guard var item = items[id], var tab = item.tab, tab.pageHeading != heading, tab.liveItemURL == nil else { return }
        tab.pageHeading = heading
        item.data = .tab(tab)
        items[id] = item
        if !isIncognito(item: id) { sidebarFile.save(document, delay: 2) }
    }

    /// The tab's page loaded its own icon, cached under `key` (#211).
    func setFaviconKey(_ id: UUID, _ key: String) {
        guard var it = items[id], var t = it.tab, t.faviconKey != key else { return }
        t.faviconKey = key
        it.data = .tab(t)
        items[id] = it
        // Rows and the toolbar observe the tab; the window's layout doesn't change.
        sidebarFile.save(document, delay: 2)
    }

    /// Only saved: nothing on screen reads it back until the tab's page is made again. Incognito
    /// tabs are never restored, so they keep none.
    func setThemeColor(_ id: UUID, _ hex: String) {
        guard !isIncognito(item: id), var it = items[id], var t = it.tab, t.themeColor != hex else { return }
        t.themeColor = hex
        it.data = .tab(t)
        items[id] = it
        sidebarFile.save(document, delay: 2)
    }

    func markUnread(_ id: UUID, _ unread: Bool = true) {
        guard var it = items[id] else { return }
        it.isUnread = unread
        items[id] = it
        revision &+= 1
    }

    func setMuted(_ id: UUID, _ muted: Bool) {
        guard var it = items[id], var t = it.tab else { return }
        t.muted = muted
        it.data = .tab(t)
        items[id] = it
        touch()
    }

    func rename(_ id: UUID, to title: String?) {
        guard var it = items[id] else { return }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        it.title = (trimmed?.isEmpty ?? true) ? nil : trimmed
        items[id] = it
        touch()
    }

    /// Pinned tabs have a home URL. Reset returns there (Arc: resetTab).
    func resetPinnedTab(_ id: UUID, window: UUID? = nil) -> String? {
        guard var it = items[id], var t = it.tab, isPinned(id) else { return nil }
        if t.url != t.savedURL, let key = FaviconKey.pinnedHome(t.savedURL, tabID: id) {
            t.faviconKey = key
        }
        t.returnHome()
        it.data = .tab(t)
        items[id] = it
        // Closed, it no longer shows under a closed folder or a collapsed pinned section (Arc).
        let owner = untrackedWindow(window).id
        let ancestors = folderChain(of: id)
        if !ancestors.isEmpty { updateWindow(owner) { $0.removePeekedTab(id, from: ancestors) } }
        let row = splitContaining(id)?.id
        if let prior = pinnedPeeks[owner] {
            let kept = prior.compactMapValues { PinnedPeek.closing(id, rowOfClosed: row, peek: $0) }
            if prior != kept { pinnedPeeks[owner] = kept }
        }
        touch()
        return t.savedURL
    }

    /// Make the current page the pinned home (Arc: replacePinnedTab).
    func setPinnedHomeToCurrent(_ id: UUID) {
        guard var it = items[id], var t = it.tab else { return }
        t.makeCurrentPageHome()
        it.data = .tab(t)
        items[id] = it
        touch()
    }

    /// Edit Pinned URL…: a new pinned URL for a pinned tab or favorite (#54). A tab
    /// on its pinned page goes with it; one navigated away keeps its page until Back to Pinned Page.
    @discardableResult
    func setPinnedURL(_ id: UUID, to url: String) -> Bool {
        guard var it = items[id], var t = it.tab, isPinned(id), t.liveItemURL == nil else { return false }
        if t.url == t.savedURL, t.url != url {
            t.url = url
            t.savedTitle = ""
            t.faviconKey = FaviconKey.key(for: url)
        }
        if t.savedURL != url { t.homeTitle = nil }
        t.savedURL = url
        it.data = .tab(t)
        items[id] = it
        touch()
        return true
    }

    /// Arc's Duplicate (#600, checked in Arc 1.173.1): a copy of the tab's page right after it, in
    /// the same list (a pinned tab's copy is pinned), left in the background. A favorite's copy is a
    /// Today tab where new tabs go, and a split pane's copy goes right below its split, not into it as
    /// one pane more. Every Duplicate, the menu bar's and the command bar's too, leaves it in the
    /// background, as Arc's do; `select` opens it (the folder preview's).
    @discardableResult
    func duplicateTab(_ id: UUID, window: UUID? = nil, select: Bool = false) -> SidebarItem? {
        guard let it = items[id], let t = it.tab, var parent = it.parentID else { return nil }
        let space = spaceID(ofItem: id, window: window)
        let copy: SidebarItem
        if isFavorite(id) {
            copy = createTab(url: t.url, title: t.savedTitle, in: space, select: select, window: window)
        } else {
            var after = id
            if let split = items[parent], split.isSplit, let outer = split.parentID { (after, parent) = (split.id, outer) }
            let idx = (items[parent]?.children.firstIndex(of: after) ?? 0) + 1
            copy = createTab(url: t.url, title: t.savedTitle, in: space, pinned: false,
                             select: select, parent: parent, index: idx, window: window)
        }
        guard !select else { return copy }
        markDuplicateRead(copy.id)
        return items[copy.id]
    }

    /// Arc saves a duplicate (and a Favorite's separated page, #801) read and never visited (isUnread false, no timeLastActiveAt): no unread
    /// dot, and not among ⌃Tab's recent tabs, unlike a tab a link opens in the background.
    func markDuplicateRead(_ id: UUID) {
        guard var it = items[id], var t = it.tab else { return }
        t.timeLastActiveAt = nil
        it.data = .tab(t)
        it.isUnread = false
        items[id] = it
        touch()
    }

    /// Arc's Duplicate on a split's menu (#600, Arc 1.173.1): a new split right after this one, in the
    /// same list, with a new tab for each pane's page in order, its orientation and sizes, left in the
    /// background and saved read. A favorite split's copy goes to Today where new tabs go, as a
    /// favorite tab's does.
    @discardableResult
    func duplicateSplit(_ id: UUID, window: UUID? = nil) -> SidebarItem? {
        guard let original = items[id], let data = original.split, var parent = original.parentID,
              var at = items[parent]?.children.firstIndex(of: id).map({ $0 + 1 }) else { return nil }
        if isFavorite(id) {
            let space = spaceID(ofItem: id, window: window).flatMap { spaces[$0] } ?? focusedSpace(window: window)
            parent = space.todayContainerID
            at = settings.newTabsAtTop ? 0 : (items[parent]?.children.count ?? 0)
        }
        var split = SidebarItem.split(parent: parent)
        split.title = original.title
        var copies: [UUID: UUID] = [:]
        for pane in original.children {
            guard let t = items[pane]?.tab else { continue }
            var copy = SidebarItem.tab(t.url, title: t.savedTitle, parent: split.id)
            copy.title = items[pane]?.title
            copy.data = .tab({
                var c = TabData(url: t.url, title: t.savedTitle)
                if isPinned(parent) { c.makeCurrentPageHome() }
                c.faviconKey = t.faviconKey
                c.activeTabBeforeCreationID = selectedTabID(window: window)
                return c
            }())
            items[copy.id] = copy
            split.children.append(copy.id)
            copies[pane] = copy.id
        }
        guard !split.children.isEmpty, items[parent] != nil else { return nil }
        var s = SplitData()
        s.arrangement = data.arrangement
        s.orientation = data.orientation
        s.emoji = data.emoji
        s.symbol = data.symbol
        s.widthFactors = Dictionary(uniqueKeysWithValues: data.widthFactors.compactMap { k, v in copies[k].map { ($0, v) } })
        split.data = .split(s)
        items[split.id] = split
        items[parent]!.children.insert(split.id, at: min(at, items[parent]!.children.count))
        touch()
        return items[split.id]
    }

    // MARK: Import helpers

    func insertItem(_ item: SidebarItem, into parent: UUID, at index: Int?) {
        var it = item
        it.parentID = parent
        items[it.id] = it
        guard var p = items[parent] else { return }
        p.insertChild(it.id, at: index ?? p.children.count)
        items[parent] = p
    }

    /// A Little Window closed: its page goes to the Library like a closed tab
    /// (Arc archives Little Arcs with source `littleArc`). It never had a
    /// sidebar slot, so restoration prefers the focused Space on its profile.
    func archiveLittleWindowPage(url: String, title: String, reason: ArchiveReason = .manual, profile: UUID? = nil) {
        let it = SidebarItem.tab(url, title: title, parent: nil)
        var entry = ArchivedItem(archivedAt: clock.now, reason: reason, sourceSpaceID: nil, wasPinned: false, item: it, fromLittleWindow: true)
        entry.sourceProfileKey = CommandBarProfileScope.key(profile)
        archive.insert(entry, at: 0)
        if ArchiveLimit.overflow(archive.count) > 0 { archive.removeLast(ArchiveLimit.overflow(archive.count)) }
        touch()
    }

    /// Older archive records name a Space but lack a profile. Preserve the association
    /// while the Space still exists, before it can be reassigned or removed.
    private func normalizedArchive(_ entries: [ArchivedItem]) -> [ArchivedItem] {
        var result = entries
        var seen = Set<UUID>()
        for i in entries.indices {
            let entry = entries[i]
            // Sidebar and Archive save separately. Keep both pages if an interrupted
            // restore left an archived snapshot with an ID the sidebar already uses.
            if items[entry.id] != nil || !seen.insert(entry.id).inserted {
                result[i].item.id = UUID()
            }
            if entry.sourceProfileKey == nil, let id = entry.sourceSpaceID, let space = spaces[id] {
                result[i].sourceProfileKey = CommandBarProfileScope.key(space.profileID)
            }
        }
        return result
    }

    func replaceImportedArchive(_ entries: [ArchivedItem]) {
        let entries = normalizedArchive(entries)
        guard entries != archive else { return }
        archive = entries.sorted { $0.archivedAt > $1.archivedAt }
    }

    func touchAfterImport() { touch() }

    /// Posted with the store once `replace(document:)` has put a synced sidebar in: the browser
    /// managers put each live page's own address back (BrowserManager.reassertLivePages).
    static let documentReplaced = Notification.Name("CraSidebarDocumentReplaced")

    /// The sidebar another Mac wrote to the sync folder (SettingsSyncService), in place of this
    /// one's: spaces, items, profiles and profile favorites. Incognito and Blank Windows keep their
    /// spaces; they are this Mac's windows, never in a synced document (`SidebarDocument.forSync`).
    /// Repaired like a file at launch, so a profile the other Mac deleted leaves its spaces on
    /// Default, and a window whose space is gone shows the first.
    func replace(document synced: SidebarDocument) {
        let previousAskProfiles = askProfileOwnership(of: allTabs().map(\.id))
        let previousSpaceProfiles = spaces.mapValues(\.profileID)
        defer {
            let changedSpaces = Set(previousSpaceProfiles.keys.filter { previousSpaceProfiles[$0]! != spaces[$0]?.profileID })
            notifyAskProfileChanges(previousAskProfiles, spaces: changedSpaces)
        }
        let doc = synced.forSync()
        var kept = Set<UUID>()
        for sid in incognitoSpaceIDs.union(blankSpaceIDs) { if let s = spaces[sid] { collectSubtree(of: s, into: &kept) } }
        for id in items.all.keys where !kept.contains(id) { items[id] = nil }
        for (id, _) in spaces where !isStandalone(space: id) { invalidateTidySpace(id); spaces[id] = nil }
        storedThemes = [:]
        previousTab = [:]
        for s in doc.spaces { spaces[s.id] = s }
        profiles = doc.profiles ?? []
        defaultProfileName = doc.defaultProfileName
        profileFavorites = doc.profileFavorites ?? []
        spaceOrder = BlankWindow.spaceOrder(saved: doc.spaceOrder, spaces: doc.spaces)
        for it in doc.items where !kept.contains(it.id) { items[it.id] = it }
        repair()
        var windows = prefs.windows
        for i in windows.indices where !isStandalone(window: windows[i].id) {
            if windows[i].focusedSpaceID.flatMap({ spaces[$0] }) == nil { windows[i].focusedSpaceID = spaceOrder.first }
            windows[i].selectedTabPerSpace = windows[i].selectedTabPerSpace.filter { spaces[$0.key] != nil && items[$0.value] != nil }
        }
        prefs.windows = windows
        splitSharedFavorites(doc.favoritesContainerID)
        settings.sharedFavorites ? shareFavorites() : unshareFavorites()
        touch()
        NotificationCenter.default.post(name: Self.documentReplaced, object: self)
    }

    /// What goes to disk: everything but incognito windows' spaces and tabs. Blank Windows'
    /// spaces go too, outside `spaceOrder`.
    var document: SidebarDocument { document(withItems: true) }

    /// What `document` is made of: the same key, the same document, without building its items
    /// (sync looks every 30 seconds and encodes the sidebar again only when this changed, #615).
    /// Every item write moves `items.changeCount`; the rest is small and compared as it is.
    struct DocumentKey: Equatable {
        var itemChanges: Int
        var rest: SidebarDocument
        var incognito: Set<UUID>
    }

    var documentKey: DocumentKey {
        DocumentKey(itemChanges: items.changeCount, rest: document(withItems: false), incognito: incognitoSpaceIDs)
    }

    private func document(withItems: Bool) -> SidebarDocument {
        var hidden = Set<UUID>()
        if withItems {
            for sid in incognitoSpaceIDs { if let s = spaces[sid] { collectSubtree(of: s, into: &hidden) } }
        }
        // A theme still being previewed goes to disk as it was stored.
        let saved = storedThemes.isEmpty ? orderedSpaces : orderedSpaces.map { s in
            var s = s
            if let t = storedThemes[s.id] { s.theme = t }
            return s
        }
        let blank = blankSpaceIDs.compactMap { spaces[$0] }.sorted { $0.createdAt < $1.createdAt }
        let kept: [SidebarItem] = !withItems ? [] : hidden.isEmpty ? Array(items.values) : items.values.filter { !hidden.contains($0.id) }
        return SidebarDocument(version: 1, spaceOrder: spaceOrder, spaces: saved + blank, items: kept,
                               profiles: profiles, profileFavorites: profileFavorites.isEmpty ? nil : profileFavorites,
                               defaultProfileName: defaultProfileName)
    }

    /// The tab switcher's list (⌃Tab): a space's most recently used tabs, newest first
    /// (Arc shows five, the current tab first), a split as one card (#554).
    func recentCards(in sid: UUID, limit: Int, window: UUID? = nil) -> [RecentTabOrder.Card] {
        // A tab opened in the background since is newer than the current one, which still comes first.
        Array(RecentTabOrder.cards(recentEntries(in: sid), current: selectedTabID(in: sid, window: window)).prefix(limit))
    }

    /// ⌃⌥Tab (#467, not in Arc): the recent tabs of every space the window can show, its own tab
    /// first. An incognito or Blank Window has only its own space.
    func recentCardsInAllSpaces(limit: Int, window: UUID? = nil) -> [RecentTabOrder.Card] {
        let w = self.window(window).id
        let focused = focusedSpaceID(window: w)
        let sids = isStandalone(window: w) ? [focused] : spaceOrder.filter { !isStandalone(space: $0) }
        let current = selectedTabID(in: focused, window: w)
        return Array(RecentTabOrder.cards(sids.flatMap(recentEntries(in:)), current: current).prefix(limit))
    }

    /// The tabs ⌃Tab's cards open, one per card.
    func recentTabs(in sid: UUID, limit: Int, window: UUID? = nil) -> [UUID] {
        recentCards(in: sid, limit: limit, window: window).map(\.opens)
    }

    func recentTabsInAllSpaces(limit: Int, window: UUID? = nil) -> [UUID] {
        recentCardsInAllSpaces(limit: limit, window: window).map(\.opens)
    }

    private func recentEntries(in sid: UUID) -> [RecentTabOrder.Entry] {
        visibleTabs(in: sid).map { t in
            RecentTabOrder.Entry(id: t.id, lastActive: t.tab?.timeLastActiveAt,
                                 split: t.parentID.flatMap { items[$0]?.isSplit == true ? $0 : nil })
        }
    }

    // MARK: Tree moves

    /// Detach an item from its parent without deleting it.
    private func detach(_ id: UUID) {
        guard let it = items[id], let p = it.parentID, var parent = items[p] else { return }
        if var split = parent.split, !split.widthFactors.isEmpty, parent.children.contains(id) {
            // Resolve implicit widths before removing a pane. Its old share must not
            // be assigned entirely to whichever remaining pane has no saved width.
            var shares = SplitPaneLayout.normalizedFactors(ids: parent.children, stored: split.widthFactors)
            shares.removeValue(forKey: id)
            let total = shares.values.reduce(0, +)
            split.widthFactors = total > 0 ? shares.mapValues { Double($0 / total) } : [:]
            parent.data = .split(split)
        }
        if var split = parent.split, let tree = split.arrangement, let index = parent.children.firstIndex(of: id) {
            split.arrangement = tree.removing(index)
            split.orientation = split.arrangement?.axis ?? split.orientation
            parent.data = .split(split)
        }
        parent.children.removeAll { $0 == id }
        items[p] = parent
    }

    func isDescendant(_ candidate: UUID, of ancestor: UUID) -> Bool {
        var cur = items[candidate]?.parentID
        var hops = 0
        while let c = cur, hops < 64 {
            if c == ancestor { return true }
            cur = items[c]?.parentID
            hops += 1
        }
        return false
    }

    /// Move an item (tab or folder) under `newParent` at `index`. Folders may
    /// only live in pinned sections or favorites; dropping a folder into the
    /// today list unpacks it.
    func moveItem(_ id: UUID, to newParent: UUID, index: Int?, movingBlankWindow: Bool = false) {
        guard var it = items[id], items[newParent] != nil, id != newParent, !isDescendant(newParent, of: id) else { return }
        // A page can't change profile: nothing moves into or out of an incognito window.
        guard let destination = spaceID(ofItem: newParent), canMoveItem(id, toSpace: destination) else { return }
        // A Blank Window holds tabs only: nothing goes into its (hidden) favorites or pinned section.
        if isBlank(space: spaceID(ofItem: newParent)) {
            guard case .today? = rootContainerKind(newParent) else { return }
        }
        // Only tabs live inside a split; dropping onto a split adds a pane.
        if items[newParent]?.isSplit == true {
            if it.isTab { addToSplit(newParent, tabID: id, at: index) }
            return
        }
        let fromParent = it.parentID
        let newlyPinned = !isPinned(id) && isPinned(newParent)
        let movingLiveFolders = liveFolderRoots(under: id)
        let movingIDs = Set(movingLiveFolders.map(\.id))
        let destinationSpaces = Set(spaceIDs(ofItem: newParent))
        for folder in movingLiveFolders {
            guard let live = folder.liveFolder else { continue }
            if liveFolders.contains(where: { other in
                guard !movingIDs.contains(other.id), let otherLive = other.liveFolder,
                      !destinationSpaces.isDisjoint(with: spaceIDs(ofItem: other.id)) else { return false }
                if let plugin = live.plugin {
                    return otherLive.plugin?.id == plugin.id && otherLive.plugin?.settings == plugin.settings
                }
                guard otherLive.source == live.source else { return false }
                return live.source == .github || otherLive.serverURL.flatMap(GitLabLiveClient.serverURL) == live.serverURL.flatMap(GitLabLiveClient.serverURL)
            }) { return }
        }
        if !movingLiveFolders.isEmpty, case .today? = rootContainerKind(newParent) { return }
        let previousProfiles = Dictionary(uniqueKeysWithValues: movingLiveFolders.map { ($0.id, profileDirectoryName(item: $0.id)) })
        // A tab group lives at the top of Today and holds tabs and splits only (Arc's tabGroup items).
        if it.isTabGroup {
            guard case .today(let target)? = items[newParent]?.container,
                  movingBlankWindow || target == spaceID(ofItem: id) else { return }
        }
        if items[newParent]?.isTabGroup == true, !(it.isTab || it.isSplit) { return }
        // A live folder fills itself: nothing is dropped into it, and it never unpacks into Today.
        if liveFolder(containing: newParent) != nil, fromParent != newParent { return }
        if it.isLiveFolder, case .today? = rootContainerKind(newParent) { return }
        if fromParent != newParent, let from = fromParent, let live = liveFolder(containing: from) { hideLiveItem(id, in: live.id) }
        let oldIndex = fromParent.flatMap { items[$0]?.children.firstIndex(of: id) }
        let wasPinned = fromParent.map { if case .pinned? = rootContainerKind($0) { return true } else { return false } } ?? false
        let previousAskProfiles = askProfileOwnership(of: it.isTab ? [id] : tabs(under: id).map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        if it.isFolder, !it.isTabGroup, case .today? = rootContainerKind(newParent) {
            // Keep the source ancestry intact while moving children so private tabs retain
            // their window ownership. A nested folder can contribute several Today rows.
            var at = min(max(0, index ?? 0), items[newParent]!.children.count)
            for child in it.children {
                let countBefore = items[newParent]!.children.count
                moveItem(child, to: newParent, index: at)
                at += items[newParent]!.children.count - countBefore
            }
            if items[id]?.children.isEmpty == true {
                detach(id)
                items[id] = nil
            }
            touch()
            return
        }
        detach(id)
        it = items[id] ?? it
        var parent = items[newParent]!
        var at = index ?? parent.children.count
        if index != nil, fromParent == newParent, let old = oldIndex, old < at { at -= 1 }
        at = min(max(0, at), parent.children.count)
        parent.children.insert(id, at: at)
        items[newParent] = parent
        it.parentID = newParent
        if newlyPinned, var t = it.tab {
            t.makeCurrentPageHome()
            it.data = .tab(t)
        }
        items[id] = it
        for (folder, profile) in previousProfiles where profileDirectoryName(item: folder) != profile {
            invalidateLiveFolder(folder)
        }
        if newlyPinned, it.isSplit {
            // A pinned split keeps each pane's page as that pane's home.
            for c in it.children {
                guard var pane = items[c], var t = pane.tab else { continue }
                t.makeCurrentPageHome()
                pane.data = .tab(t)
                items[c] = pane
            }
        }
        if let from = fromParent, from != newParent { collapseSplitIfNeeded(from) }
        touch()
        if !wasPinned, it.isTab, it.title == nil, !isIncognito(item: id), case .pinned? = rootContainerKind(newParent) { tabPinned(id) }
    }

    /// Moves several items so they end up next to each other, in the given
    /// order, starting at `index` (appended when nil).
    func moveItems(_ ids: [UUID], to newParent: UUID, index: Int?) {
        guard var at = index ?? items[newParent]?.children.count else { return }
        for id in ids {
            let before = items[newParent]?.children.count ?? 0
            moveItem(id, to: newParent, index: at)
            if let children = items[newParent]?.children {
                if let position = children.firstIndex(of: id) {
                    at = position + 1
                } else {
                    // A folder dropped into Today contributes its children in place of its row.
                    at += children.count - before
                }
            }
        }
    }

    /// Items let go on a folder's row go in at the top, in their order, and the folder stays as
    /// it was (Arc 1.172, a real drag in an offline copy, 9 Nov 2026, #266). A closed folder keeps
    /// an open tab it took in sight under it, as when a folder closes around one.
    func dropIntoFolder(_ ids: [UUID], folder: UUID) {
        moveIntoFolder(ids, folder: folder, index: 0)
    }

    func moveIntoFolder(_ ids: [UUID], folder: UUID, index: Int?) {
        moveItems(ids, to: folder, index: index)
        for session in _prefs.windows {
            for tab in Set(session.selectedTabPerSpace.values) where ids.contains(where: { $0 == tab || isDescendant(tab, of: $0) }) {
                let ancestors = folderChain(of: tab)
                updateWindow(session.id) { $0.peek(tab: tab, in: ancestors) }
            }
        }
    }

    private func rootContainerKind(_ id: UUID) -> ContainerKind? { rootContainer(of: id) }

    // MARK: Split view (Arc: SidebarSplitViewData + WindowAction.SplitViewAction)

    /// The split item a tab is a pane of, if any.
    func splitContaining(_ tabID: UUID) -> SidebarItem? {
        guard let p = items[tabID]?.parentID, let parent = items[p], parent.isSplit else { return nil }
        return parent
    }

    var splitPaneLimit: Int { SplitPaneLimit.maximum(morePanes: settings.splitMorePanes) }

    /// The panes shown when `tabID` is selected: its split's children in pane order, or the tab itself.
    func paneTabIDs(for tabID: UUID) -> [UUID] {
        if let split = splitContaining(tabID) { return split.children.filter { items[$0]?.isTab == true } }
        return [tabID]
    }

    /// Panes shown in a space right now (the selected tab's split).
    func visiblePaneTabIDs(in spaceID: UUID, window: UUID? = nil) -> [UUID] {
        guard !isMakingSpace(window: window), let sel = selectedTabID(in: spaceID, window: window) else { return [] }
        return paneTabIDs(for: sel)
    }

    func canShareSplit(_ item: UUID, with anchor: UUID) -> Bool {
        guard let source = spaceID(ofItem: item), let destination = spaceID(ofItem: anchor) else { return false }
        if source == destination { return true }
        return !isIncognito(space: source) && !isIncognito(space: destination) &&
            profileDirectoryName(item: item) == profileDirectoryName(item: anchor)
    }

    /// Moving a live pane across Spaces also removes its selection from the old Space.
    private func updateSelectionsAfterSplitMove(_ tab: UUID, oldPanes: [UUID]) {
        for session in prefs.windows {
            for (space, selected) in session.selectedTabPerSpace where selected == tab && !isInSpace(tab, space) {
                let next = oldPanes.first { $0 != tab && isInSpace($0, space) }
                    ?? previousTab[session.id].flatMap { isInSpace($0, space) ? $0 : nil }
                updateWindow(session.id) { $0.selectedTabPerSpace[space] = next }
            }
        }
    }

    /// Put tabs into a new split, panes in the given order, at the place of
    /// `anchorID` (default: the first tab) in the sidebar. `inPlace` keeps a pinned anchor's split
    /// where the anchor is, with the tabs themselves as panes (a sidebar drop, `combineIntoSplit`).
    @discardableResult
    func createSplit(with tabIDs: [UUID], at anchorID: UUID? = nil, inPlace: Bool = false, window: UUID? = nil) -> SidebarItem? {
        guard let anchor = anchorID ?? tabIDs.first, tabIDs.contains(anchor), let first = items[anchor],
              Set(tabIDs).count == tabIDs.count else { return nil }
        let tabs = tabIDs.compactMap { items[$0] }
        // A menu can outlive a selected tab. Validate the entire selection before moving any pane.
        guard tabs.count == tabIDs.count, tabs.allSatisfy({ $0.isTab && canShareSplit($0.id, with: anchor) }) else { return nil }
        if let existing = splitContaining(first.id) {
            let additions = tabs.filter { $0.parentID != existing.id }
            guard additions.isEmpty || existing.children.count + additions.count <= splitPaneLimit else { return nil }
            for tab in additions { addToSplit(existing.id, tabID: tab.id, at: nil) }
            return items[existing.id]
        }
        guard tabs.count <= splitPaneLimit else { return nil }
        let previousAskProfiles = askProfileOwnership(of: tabs.map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        // Observed in Arc 1.170: splitting a favorite or pinned tab leaves it in
        // place and builds the split in Today from a copy of the page; a Today
        // tab moves into the split at its own slot.
        let space = focusedSpace(window: window)
        var parentID = first.parentID ?? space.todayContainerID
        var at = items[parentID]?.children.firstIndex(of: first.id) ?? 0
        if isPinned(first.id), !inPlace {
            parentID = (spaceID(ofItem: first.id, window: window).flatMap { spaces[$0] } ?? space).todayContainerID
            at = 0
        }
        var split = SidebarItem.split(parent: parentID)
        var s = SplitData()
        s.timeLastActiveAt = clock.now
        split.data = .split(s)
        items[split.id] = split
        var p = items[parentID]!
        p.children.insert(split.id, at: min(at, p.children.count))
        items[parentID] = p
        var paneIDs: [UUID] = []
        var anchorPane: UUID?
        let pinnedDestination = isPinned(parentID)
        for t in tabs {
            let paneID: UUID
            if isPinned(t.id), !inPlace, let data = t.tab {
                // Keep the pinned tab; the pane is a Today copy of its page.
                var copy = SidebarItem.tab(data.url, title: data.savedTitle, parent: split.id)
                copy.data = .tab({ var c = TabData(url: data.url, title: data.savedTitle); c.faviconKey = data.faviconKey; c.activeTabBeforeCreationID = t.id; return c }())
                items[copy.id] = copy
                paneID = copy.id
            } else {
                let oldPanes = splitContaining(t.id)?.children ?? []
                let enteringPinned = pinnedDestination && !isPinned(t.id)
                detach(t.id)
                if let previous = t.parentID { collapseSplitIfNeeded(previous) }
                var moved = items[t.id]!
                moved.parentID = split.id
                if enteringPinned, var page = moved.tab {
                    page.makeCurrentPageHome()
                    moved.data = .tab(page)
                }
                items[t.id] = moved
                updateSelectionsAfterSplitMove(t.id, oldPanes: oldPanes)
                paneID = t.id
            }
            items[split.id]!.children.append(paneID)
            paneIDs.append(paneID)
            if t.id == first.id { anchorPane = paneID }
        }
        if var sp = items[split.id], var sd = sp.split {
            sd.focusTabID = anchorPane ?? paneIDs.first
            sp.data = .split(sd)
            items[split.id] = sp
        }
        touch()
        return items[split.id]
    }

    /// A tab dropped on the middle of another tab's row (Arc: `draggedToCombineSplitCompatibleItems`,
    /// GitHub #191, #180): the two become one split in the target's place, so a drop on a pinned tab
    /// makes a pinned split, inside its folder if it has one. Both tabs move into it, the dropped
    /// one on the side it was dropped; nothing is copied. The dropped tab first moves next to the
    /// target the way any drop there would move it (pinning or unpinning it).
    @discardableResult
    func combineIntoSplit(_ draggedID: UUID, onto targetID: UUID, leading: Bool, window: UUID? = nil) -> SidebarItem? {
        guard draggedID != targetID, items[draggedID]?.isTab == true, let target = items[targetID], target.isTab,
              let parentID = target.parentID, canShareSplit(draggedID, with: targetID) else { return nil }
        if let split = splitContaining(targetID), let index = split.children.firstIndex(of: targetID) {
            guard let pane = addToSplit(split.id, tabID: draggedID, at: leading ? index : index + 1) else { return nil }
            selectTab(pane, window: window)
            return items[split.id]
        }
        if isFavorite(targetID) {
            guard let pane = insertSplitPane(draggedID, beside: targetID, at: leading ? 0 : 1, window: window) else { return nil }
            selectTab(pane, window: window)
            return splitContaining(pane)
        }
        if items[draggedID]?.parentID != parentID {
            moveItem(draggedID, to: parentID, index: items[parentID]?.children.firstIndex(of: targetID))
            guard items[draggedID]?.parentID == parentID else { return nil }
        }
        guard let split = createSplit(with: leading ? [draggedID, targetID] : [targetID, draggedID], at: targetID, inPlace: true, window: window) else { return nil }
        selectTab(draggedID, window: window)
        return items[split.id]
    }

    /// The pane that stands for `tabID` in its split (the tab itself, or the
    /// Today copy made for a pinned tab).
    func paneID(for tabID: UUID, in split: SidebarItem) -> UUID? {
        if split.children.contains(tabID) { return tabID }
        return split.children.first { items[$0]?.tab?.activeTabBeforeCreationID == tabID }
    }

    /// Arc's "Add Split View": an empty page becomes a new pane next to `tabID`
    /// (after it by default). Returns the new tab. `select: false` (an agent's split, #799) leaves the
    /// window as it is: the split shows when the user next picks it.
    @discardableResult
    func addEmptyPane(nextTo tabID: UUID, at index: Int? = nil, orientation: SplitOrientation? = nil, url: String = "", title: String = "", window: UUID? = nil, select: Bool = true) -> SidebarItem? {
        guard let anchor = items[tabID], anchor.isTab else { return nil }
        guard paneTabIDs(for: tabID).count < splitPaneLimit else { return nil }
        let split: SidebarItem
        if let s = splitContaining(tabID) { split = s } else if let s = createSplit(with: [tabID], window: window) { split = s } else { return nil }
        guard let anchorPane = paneID(for: tabID, in: items[split.id] ?? split),
              let idx = items[split.id]?.children.firstIndex(of: anchorPane) else { return nil }
        var tab = SidebarItem.tab(url, title: title, parent: split.id)
        var page = TabData(url: url, title: title)
        page.activeTabBeforeCreationID = tabID
        if !url.isEmpty, isPinned(split.id) { page.makeCurrentPageHome() }
        tab.data = .tab(page)
        items[tab.id] = tab
        var sp = items[split.id]!
        sp.insertChild(tab.id, at: index ?? (idx + 1), beside: anchorPane, along: orientation)
        items[split.id] = sp
        if select { selectTab(tab.id, window: window) } else { touch() }
        return tab
    }

    /// A page's "Open Link in Split View" (#257): the link opens in a new pane right after the
    /// page it was clicked in (`tabID`), in that tab's split or a new one, and is the open pane.
    /// Returns nil when the split has reached the configured limit.
    @discardableResult
    func openLinkInSplit(_ url: String, from tabID: UUID, window: UUID? = nil, select: Bool = true) -> SidebarItem? {
        guard items[tabID]?.isTab == true, paneTabIDs(for: tabID).count < splitPaneLimit else { return nil }
        return addEmptyPane(nextTo: tabID, url: url, window: window, select: select)
    }

    /// Join a tab to the anchor's split, creating the split if needed. A pinned tab may already
    /// have several copies there, so return the ID allocated for this insertion.
    func insertSplitPane(_ tabID: UUID, beside anchorID: UUID, at index: Int? = nil, replacing: UUID? = nil, orientation: SplitOrientation? = nil, window: UUID?) -> UUID? {
        guard tabID != anchorID, items[anchorID]?.isTab == true, items[tabID]?.isTab == true else { return nil }
        if let split = splitContaining(anchorID) {
            let adjacent = split.split?.arrangement != nil ? split.children.firstIndex(of: anchorID).map { $0 + 1 } : nil
            return addToSplit(split.id, tabID: tabID, at: index ?? adjacent, replacing: replacing, beside: anchorID, orientation: orientation)
        }
        guard replacing == nil else { return nil }
        let before = (index ?? 1) <= 0
        let order = before ? [tabID, anchorID] : [anchorID, tabID]
        guard let split = createSplit(with: order, at: anchorID, window: window) else { return nil }
        if let orientation, split.split?.orientation != orientation { flipSplitOrientation(split.id) }
        return before ? split.children.first : split.children.last
    }

    /// Add an existing tab as a pane of a split (Arc: onDropSidebarItem). A
    /// pinned or favorite tab stays where it is; a Today copy becomes the pane.
    /// At the configured limit, a drop can still replace an existing pane.
    @discardableResult
    func addToSplit(_ splitID: UUID, tabID: UUID, at index: Int?, replacing: UUID? = nil,
                    beside anchor: UUID? = nil, orientation: SplitOrientation? = nil) -> UUID? {
        guard var split = items[splitID], split.isSplit, var tab = items[tabID], tab.isTab, canShareSplit(tabID, with: splitID) else { return nil }
        if tab.parentID == splitID {
            if let index { moveWithinSplit(splitID, tabID: tabID, to: index) }
            return tabID
        }
        guard split.children.count < splitPaneLimit || replacing.map(split.children.contains) == true else { return nil }
        let previousAskProfiles = askProfileOwnership(of: [tabID])
        defer { notifyAskProfileChanges(previousAskProfiles) }
        let from = tab.parentID
        let oldPanes = splitContaining(tabID)?.children ?? []
        var paneID = tabID
        if isPinned(tabID), let data = tab.tab {
            var copy = SidebarItem.tab(data.url, title: data.savedTitle, parent: splitID)
            var page = TabData(url: data.url, title: data.savedTitle)
            page.faviconKey = data.faviconKey
            page.activeTabBeforeCreationID = tabID
            if isPinned(splitID) { page.makeCurrentPageHome() }
            copy.data = .tab(page)
            items[copy.id] = copy
            paneID = copy.id
        } else {
            if isPinned(splitID), var data = tab.tab {
                data.makeCurrentPageHome()
                tab.data = .tab(data)
            }
            detach(tabID)
            tab.parentID = splitID
            items[tabID] = tab
        }
        split = items[splitID]!
        let at = min(max(0, index ?? split.children.count), split.children.count)
        split.insertChild(paneID, at: at, beside: replacing ?? anchor, along: orientation)
        if let replacing, var layout = split.split, let share = layout.widthFactors[replacing] {
            layout.widthFactors[paneID] = share
            split.data = .split(layout)
        }
        items[splitID] = split
        if paneID == tabID, let from, from != splitID {
            collapseSplitIfNeeded(from)
            updateSelectionsAfterSplitMove(tabID, oldPanes: oldPanes)
        }
        touch()
        return paneID
    }

    func swapPanes(_ first: UUID, _ second: UUID, in splitID: UUID) {
        guard var split = items[splitID], split.isSplit, let i = split.children.firstIndex(of: first),
              let j = split.children.firstIndex(of: second) else { return }
        split.children.swapAt(i, j)
        items[splitID] = split
        touch()
    }

    func moveWithinSplit(_ splitID: UUID, tabID: UUID, to index: Int) {
        guard var split = items[splitID], let old = split.children.firstIndex(of: tabID) else { return }
        split.children.remove(at: old)
        var at = index
        if old < at { at -= 1 }
        split.children.insert(tabID, at: min(max(0, at), split.children.count))
        items[splitID] = split
        touch()
    }

    /// Take a pane out of its split: it goes right after the split in the
    /// sidebar (Arc: "Separate Tab from Split"). A split with one pane left
    /// dissolves.
    func separateFromSplit(_ tabID: UUID) {
        guard let split = splitContaining(tabID), let gp = split.parentID, var grand = items[gp],
              let splitIndex = grand.children.firstIndex(of: split.id), var tab = items[tabID] else { return }
        detach(tabID)
        tab.parentID = gp
        items[tabID] = tab
        grand = items[gp]!
        grand.children.insert(tabID, at: min(splitIndex + 1, grand.children.count))
        items[gp] = grand
        collapseSplitIfNeeded(split.id)
        touch()
    }

    func separateAll(_ splitID: UUID) {
        guard let split = items[splitID], split.isSplit else { return }
        for id in split.children.reversed() { separateFromSplit(id) }
    }

    /// Arc's Change Icon… on a split (#600): an emoji or a glyph, or `.none` to take it away.
    func setSplitIcon(_ splitID: UUID, _ icon: SpaceIcon) {
        guard var split = items[splitID], var s = split.split else { return }
        s.icon = icon
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    /// Arc's Reset Name and Icon: the split shows its panes again.
    func resetSplitNameAndIcon(_ splitID: UUID) {
        setSplitIcon(splitID, .none)
        rename(splitID, to: nil)
    }

    func setSplitWidthFactors(_ splitID: UUID, _ factors: [UUID: Double]) {
        guard var split = items[splitID], var s = split.split else { return }
        s.widthFactors = factors
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    func setSplitArrangement(_ tree: SplitArrangement, of splitID: UUID, panes: [UUID]) {
        guard var split = items[splitID], var data = split.split, split.children == panes, tree.paneCount == panes.count else { return }
        data.arrangement = tree
        data.orientation = tree.axis ?? data.orientation
        split.data = .split(data)
        items[splitID] = split
        touch()
    }

    func flipSplitOrientation(_ splitID: UUID) {
        guard var split = items[splitID], var s = split.split else { return }
        s.arrangement = s.arrangement?.transposed()
        s.orientation = s.orientation == .horizontal ? .vertical : .horizontal
        split.data = .split(s)
        items[splitID] = split
        touch()
    }

    /// Zero or one pane left: the split goes away and the pane takes its slot.
    private func collapseSplitIfNeeded(_ splitID: UUID) {
        guard var split = items[splitID], var data = split.split else { return }
        if split.children.count > 1 {
            data.widthFactors = data.widthFactors.filter { split.children.contains($0.key) }
            if let focused = data.focusTabID, !split.children.contains(focused) { data.focusTabID = split.children.first }
            if data != split.split {
                split.data = .split(data)
                items[splitID] = split
            }
            return
        }
        let sid = spaceID(ofItem: splitID)
        if let gp = split.parentID, var grand = items[gp] {
            let at = grand.children.firstIndex(of: splitID) ?? grand.children.count
            grand.children.removeAll { $0 == splitID }
            for c in split.children {
                if var child = items[c] {
                    child.parentID = gp
                    items[c] = child
                    grand.children.insert(c, at: min(at, grand.children.count))
                }
            }
            items[gp] = grand
        }
        items[splitID] = nil
        if let sid {
            for w in prefs.windows {
                if let sel = w.selectedTabPerSpace[sid], items[sel] == nil {
                    updateWindow(w.id) { $0.selectedTabPerSpace[sid] = split.children.first }
                }
            }
        }
    }

    func pinTab(_ id: UUID, window: UUID? = nil) {
        guard let sid = spaceID(ofItem: id, window: window), let space = spaces[sid] else { return }
        moveItem(id, to: space.pinnedContainerID, index: nil)
    }

    func unpinTab(_ id: UUID, window: UUID? = nil) {
        guard let sid = spaceID(ofItem: id, window: window), let space = spaces[sid] else { return }
        moveItem(id, to: space.todayContainerID, index: 0)
    }

    /// A pane pins and unpins its whole split.
    func togglePinned(_ id: UUID, window: UUID? = nil) {
        let id = splitContaining(id)?.id ?? id
        if isPinned(id) { unpinTab(id, window: window) } else { pinTab(id, window: window) }
    }

    /// A pane brings its whole split. The preview and the drop must agree on the actual tile.
    func favoriteItem(_ id: UUID, for spaceID: UUID) -> UUID? {
        guard let item = splitContaining(id) ?? items[id], item.isTab || item.isSplit,
              spaces[spaceID] != nil, !isBlank(space: spaceID),
              canMoveItem(item.id, toSpace: spaceID) else { return nil }
        return item.id
    }

    /// Resolve the whole drag before moving anything. Two selected panes can name the same tile.
    func favoriteItems(_ ids: [UUID], for spaceID: UUID) -> [UUID]? {
        var tiles: [UUID] = []
        var seen = Set<UUID>()
        for id in ids {
            guard let tile = favoriteItem(id, for: spaceID) else { return nil }
            if seen.insert(tile).inserted { tiles.append(tile) }
        }
        return tiles.isEmpty ? nil : tiles
    }

    /// Insert in the destination Space's Favorites. With no index the item goes last.
    @discardableResult
    func addToFavorites(_ id: UUID, in spaceID: UUID? = nil, at index: Int? = nil) -> Bool {
        guard let space = spaces[spaceID ?? self.spaceID(ofItem: id) ?? focusedSpaceID],
              let id = favoriteItem(id, for: space.id) else { return false }
        // A new favorite takes the tile color when every existing one shares it.
        let colors = Set(favoriteTabs(in: space).map { $0.tab?.tileColor })
        moveItem(id, to: space.favoritesContainerID, index: index)
        guard items[id]?.parentID == space.favoritesContainerID else { return false }
        if colors.count == 1, let color = colors.first!, items[id]?.tab?.tileColor == nil { setTileColor(color, for: [id]) }
        return true
    }

    /// The favorites' own tabs, not the panes of favorite splits.
    func favoriteTabs(in space: Space) -> [SidebarItem] { children(of: space.favoritesContainerID).filter(\.isTab) }

    func setTileColor(_ hex: String?, for ids: [UUID]) {
        for id in ids {
            guard var it = items[id], var t = it.tab else { continue }
            t.tileColor = hex
            it.data = .tab(t)
            items[id] = it
        }
        touch()
    }

    /// A duplicate, an archived tab, or an undoable Favorite can still reference the same image.
    func usesCustomIcon(_ key: String) -> Bool {
        items.values.contains { $0.tab?.customIconKey == key } ||
            archive.contains { $0.item.tab?.customIconKey == key } ||
            undoableRemovedFavorite?.items.contains { $0.tab?.customIconKey == key } == true
    }

    func setCustomIcon(_ key: String?, for id: UUID) {
        guard var it = items[id], var t = it.tab else { return }
        t.customIconKey = key
        it.data = .tab(t)
        items[id] = it
        touch()
    }

    func removeFromFavorites(_ id: UUID) {
        let id = splitContaining(id)?.id ?? id
        // Arc's Remove Favorite (1.171, shared favorites): the favorite is gone, not pinned or archived.
        if profileList(ofItem: id) != nil {
            removeFavorite(id)
            return
        }
        guard let space = spaceID(ofItem: id).flatMap({ spaces[$0] }) else { return }
        moveItem(id, to: space.pinnedContainerID, index: nil)
    }

    // MARK: Shared favorites (#154)

    /// Settings ▸ Tabs ▸ Share Favorites: Arc's favorites, one list per profile. On, each
    /// profile's spaces show its list, which takes in their own favorites (a page in two of them
    /// once); off, each space gets its own list again.
    func setFavoritesShared(_ on: Bool) {
        guard settings.sharedFavorites != on else { return }
        settings.sharedFavorites = on
        on ? shareFavorites() : unshareFavorites()
    }

    private func entries(_ container: UUID) -> [FavoritesSharing.Entry] {
        children(of: container).map { FavoritesSharing.Entry(id: $0.id, key: FavoritesSharing.key(of: $0, children: children(of: $0.id))) }
    }

    private func favoritesBySpace() -> [FavoritesSharing.SpaceFavorites] {
        orderedSpaces.map {
            FavoritesSharing.SpaceFavorites(spaceID: $0.id, profileID: $0.profileID, containerID: $0.favoritesContainerID,
                                            items: entries($0.favoritesContainerID))
        }
    }

    /// A profile's list, made empty when it has none (a space moving to a new profile).
    private func profileList(_ profileID: UUID?) -> UUID {
        if let l = profileFavorites.first(where: { $0.profileID == profileID }), items[l.containerID] != nil { return l.containerID }
        let c = SidebarItem.container(.favorites(spaceID: ContainerKind.sharedFavoritesSpaceID))
        items[c.id] = c
        profileFavorites.removeAll { $0.profileID == profileID }
        profileFavorites.append(ProfileFavorites(profileID: profileID, containerID: c.id))
        return c.id
    }

    private func isProfileList(_ container: UUID) -> Bool { profileFavorites.contains { $0.containerID == container } }

    /// Arc's Move to ▸ Profile on a favorite: it joins the end of that profile's list.
    func moveFavorite(_ id: UUID, toProfile profileID: UUID?) {
        let id = splitContaining(id)?.id ?? id
        guard let from = profileList(ofItem: id), from.profileID != profileID, profileID == nil || profile(profileID) != nil else { return }
        let previousAskProfiles = askProfileOwnership(of: items[id]?.isTab == true ? [id] : tabs(under: id).map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        reparent(id, to: profileList(profileID))
        touch()
    }

    private func remapTabLinks(_ item: SidebarItem, using replacements: [UUID: UUID]) {
        guard var tab = item.tab else { return }
        let opener = tab.referrerID.flatMap { replacements[$0] }
        let previous = tab.activeTabBeforeCreationID.flatMap { replacements[$0] }
        guard opener != nil || previous != nil else { return }
        if let opener { tab.referrerID = opener }
        if let previous { tab.activeTabBeforeCreationID = previous }
        items[item.id]?.data = .tab(tab)
    }

    /// Makes the sidebar match FavoritesSharing.share; nothing changes when it already does.
    private func shareFavorites() {
        let previousAskProfiles = askProfileOwnership(of: allTabs().filter { isFavorite($0.id) }.map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        profileFavorites.removeAll { items[$0.containerID] == nil }
        let lists = profileFavorites.map { FavoritesSharing.ProfileList($0, items: entries($0.containerID)) }
        let plan = FavoritesSharing.share(favoritesBySpace(), lists: lists)
        for c in plan.created { items[c] = SidebarItem.container(.favorites(spaceID: ContainerKind.sharedFavoritesSpaceID), id: c) }
        // Raw moves: a favorite keeps its home (moveItem would make the current page it).
        for m in plan.moves { reparent(m.item, to: m.container) }
        // A window that had a dropped duplicate open shows the kept one (a split's panes in order).
        var replaced: [UUID: UUID] = [:]
        for (dup, kept) in plan.duplicates {
            replaced[dup] = kept
            let keptPanes = items[kept]?.children ?? []
            for (i, pane) in (items[dup]?.children ?? []).enumerated() { replaced[pane] = keptPanes.indices.contains(i) ? keptPanes[i] : kept }
            detach(dup)
            func drop(_ id: UUID) {
                for c in items[id]?.children ?? [] { drop(c) }
                items[id] = nil
            }
            drop(dup)
        }
        for c in plan.dropped { items[c] = nil }
        var changed = !plan.created.isEmpty || !plan.moves.isEmpty || !plan.duplicates.isEmpty || !plan.dropped.isEmpty
        profileFavorites = plan.lists
        for (sid, c) in plan.containers where spaces[sid]?.favoritesContainerID != c {
            spaces[sid]?.favoritesContainerID = c
            changed = true
        }
        if !replaced.isEmpty {
            for tab in allTabs() { remapTabLinks(tab, using: replaced) }
            var windows = prefs.windows
            for i in windows.indices {
                for (sid, tid) in windows[i].selectedTabPerSpace { if let r = replaced[tid] { windows[i].selectedTabPerSpace[sid] = r } }
            }
            prefs.windows = windows
            for (w, tid) in previousTab { if let r = replaced[tid] { previousTab[w] = r } }
        }
        if changed { touch() }
    }

    /// Each space showing a list gets one of its own: the first takes the favorites and their
    /// pages, the others copies. A list no space shows stays with its profile for next time.
    private func unshareFavorites() {
        let previousAskProfiles = askProfileOwnership(of: allTabs().filter { isFavorite($0.id) }.map(\.id))
        defer { notifyAskProfileChanges(previousAskProfiles) }
        let splits = FavoritesSharing.unshare(favoritesBySpace(), lists: profileFavorites)
        guard !splits.isEmpty else { return }
        var windows = prefs.windows
        var own: [UUID: UUID] = [:]
        for s in splits {
            let c = SidebarItem.container(.favorites(spaceID: s.spaceID))
            items[c.id] = c
            own[s.spaceID] = c.id
        }
        // Copies first: the space that takes the favorites empties the list.
        for s in splits where !s.takes {
            var map: [UUID: UUID] = [:]
            for child in items[s.from]?.children ?? [] { copySubtree(child, into: own[s.spaceID]!, copies: &map) }
            // Back and Forward should still work in the Space that receives copies.
            let profile = profileDirectoryName(space: s.spaceID)
            for (source, copy) in map {
                guard let item = items[copy], item.isTab else { continue }
                remapTabLinks(item, using: map)
                if let history = PageHistoryStore.shared.load(source, profileDirectory: profile) {
                    PageHistoryStore.shared.save(history, for: copy, profileDirectory: profile, now: true)
                }
            }
            if !map.isEmpty, let space = spaces[s.spaceID] {
                for root in [space.todayContainerID, space.pinnedContainerID] {
                    for tab in tabs(under: root) { remapTabLinks(tab, using: map) }
                }
            }
            // A favorite open in this space stays open: it is now this space's copy.
            for i in windows.indices {
                windows[i].copyFolderDisclosure(map)
                if let sel = windows[i].selectedTabPerSpace[s.spaceID], let copy = map[sel] { windows[i].selectedTabPerSpace[s.spaceID] = copy }
            }
        }
        for s in splits where s.takes {
            for child in items[s.from]?.children ?? [] { reparent(child, to: own[s.spaceID]!) }
        }
        for s in splits { spaces[s.spaceID]?.favoritesContainerID = own[s.spaceID]! }
        let emptied = Set(splits.map(\.from))
        for c in emptied { items[c] = nil }
        profileFavorites.removeAll { emptied.contains($0.containerID) }
        // A favorite left open in a space that changed profile now belongs to one space.
        for i in windows.indices {
            for (sid, tid) in windows[i].selectedTabPerSpace where items[tid] != nil && !isInSpace(tid, sid) && profileList(ofItem: tid) == nil {
                windows[i].selectedTabPerSpace[sid] = nil
            }
        }
        prefs.windows = windows
        touch()
    }

    private func reparent(_ id: UUID, to parent: UUID) {
        guard var it = items[id] else { return }
        detach(id)
        it.parentID = parent
        items[id] = it
        items[parent]?.children.append(id)
    }

    /// `following`: the window that goes along to `sid`.
    func moveTab(_ id: UUID, toSpace sid: UUID, following: UUID? = nil) {
        moveTabs([id], toSpace: sid, following: following)
    }

    /// Items of one space, in sidebar order, moved together (picked tabs dropped on a space):
    /// favorites and pinned tabs join the end of their section, Today tabs lead the new Today,
    /// each keeping its order.
    func moveTabs(_ ids: [UUID], toSpace sid: UUID, following: UUID? = nil) {
        let ids = ids.filter { canMoveItem($0, toSpace: sid) }
        guard let space = spaces[sid], !ids.isEmpty else { return }
        let moved = Set(ids + ids.flatMap { tabs(under: $0).map(\.id) })
        // A shared Favorite can be selected in several Spaces before it changes profiles.
        var selections: [(window: UUID, space: UUID, tab: UUID, today: [UUID])] = []
        for session in prefs.windows {
            for (from, tab) in session.selectedTabPerSpace where from != sid && moved.contains(tab) {
                guard let source = spaces[from], isInSpace(tab, from) else { continue }
                let today = session.id == following ? [] : shownTabs(under: source.todayContainerID, window: session.id)
                selections.append((session.id, from, tab, today))
            }
        }
        // Favorites the space already shows (#154) stay where they are.
        var favorites: [UUID] = [], pinned: [UUID] = [], today: [UUID] = []
        for id in ids {
            if isFavorite(id) {
                if !isInSpace(id, sid) { favorites.append(id) }
            } else if isPinned(id) {
                pinned.append(id)
            } else {
                today.append(id)
            }
        }
        moveItems(favorites, to: space.favoritesContainerID, index: nil)
        moveItems(pinned, to: space.pinnedContainerID, index: nil)
        moveItems(today, to: space.todayContainerID, index: 0)
        // The window that goes along leaves nothing selected in the old space (Arc 1.171, Move to
        // Today in <space>); another window that had it open there picks the next tab, as on close.
        for (window, from, tab, today) in selections {
            guard !isInSpace(tab, from), isInSpace(tab, sid) else { continue }
            let list = today.contains(tab) ? today.filter { $0 == tab || !moved.contains($0) } : []
            let next = window == following ? nil : closeSuccessor(of: tab, in: from, window: window, list: list)
            updateWindow(window) { $0.selectedTabPerSpace[from] = next }
            if let next, focusedSpaceID(window: window) == from { noteShown(next, window: window) }
        }
    }

    /// Arc's command bar "Move to Today in <space>": the tab goes to that space and the
    /// window follows it there with the tab still selected. A pane brings its split along.
    @discardableResult
    func moveTabAndFollow(_ id: UUID, toSpace sid: UUID, window: UUID? = nil) -> Bool {
        let moving = splitContaining(id)?.id ?? id
        guard items[id]?.isTab == true, spaces[sid] != nil, spaceID(ofItem: moving, window: window) != sid else { return false }
        moveTab(moving, toSpace: sid, following: self.window(window).id)
        guard isInSpace(moving, sid) else { return false }
        focusSpace(sid, window: window)
        selectTab(id, window: window)
        return true
    }

    /// The sidebar's Move to: the tab the window has open (or its split) takes the window
    /// along, as in Arc (#86); any other tab moves on its own.
    func moveTab(_ id: UUID, toSpace sid: UUID, window: UUID?) {
        if let open = selectedTabID(window: window), open == id || splitContaining(open)?.id == id {
            moveTabAndFollow(open, toSpace: sid, window: window)
        } else {
            moveTab(id, toSpace: sid)
        }
    }

    /// A menu selection moves in sidebar order, following the open tab just once.
    func movePickedTabs(_ ids: [UUID], toSpace sid: UUID, window: UUID, from source: UUID? = nil) {
        let origin = source ?? focusedSpaceID(window: window)
        // The Space creation sheet can stay open while another window moves or closes a pick.
        guard !ids.isEmpty, ids.allSatisfy({ isInSpace($0, origin) }) else { return }
        guard let open = selectedTabID(in: origin, window: window) else {
            moveTabs(ids, toSpace: sid)
            return
        }
        let row = splitContaining(open)?.id ?? open
        guard ids.contains(open) || ids.contains(row) else {
            moveTabs(ids, toSpace: sid)
            return
        }
        var seen = Set<UUID>()
        let rows = ids.map { splitContaining($0)?.id == row ? row : $0 }.filter { seen.insert($0).inserted }
        moveTabs(rows, toSpace: sid, following: window)
        if isInSpace(open, sid) {
            focusSpace(sid, window: window)
            selectTab(open, window: window)
        }
    }

    // MARK: Folders

    @discardableResult
    func duplicateFolder(_ id: UUID) -> SidebarItem? {
        guard let original = items[id], original.isFolder, !original.isLiveFolder, !original.isTabGroup,
              let parent = original.parentID, let index = items[parent]?.children.firstIndex(of: id) else { return nil }
        var copies: [UUID: UUID] = [:]
        copySubtree(id, into: parent, copies: &copies)
        guard let duplicate = copies[id] else { return nil }
        detach(duplicate)
        items[parent]?.children.insert(duplicate, at: index + 1)
        for copy in copies.values {
            guard var tab = items[copy]?.tab else { continue }
            if let previous = tab.activeTabBeforeCreationID { tab.activeTabBeforeCreationID = copies[previous] ?? previous }
            if let referrer = tab.referrerID { tab.referrerID = copies[referrer] ?? referrer }
            tab.timeLastActiveAt = nil
            items[copy]?.isUnread = false
            items[copy]?.data = .tab(tab)
        }
        for session in _prefs.windows where session.expandedItems != nil { updateWindow(session.id) { $0.copyFolderDisclosure(copies) } }
        touch()
        return items[duplicate]
    }

    private struct FolderConversion {
        var folder: SidebarItem
        var parent: UUID
        var folderIndex: Int
        var source: UUID
        var space: Space
        var spaceIndex: Int
        var expandedIn: Set<UUID>
        var removedRoutes: [(offset: Int, element: LinkRoute)] = []
        var removedDefault: LinkDestination? = nil
        var peekedByWindow: [UUID: [UUID]]
        var selected: [UUID: UUID]
        var date: Date
    }

    @ObservationIgnored private var convertedFolders: [FolderConversion] = []
    @ObservationIgnored private var restoredFolders: [FolderConversion] = []
    @ObservationIgnored private var folderRedoTreeVersion = 0

    /// Move the original children, including open split panes, without changing a pin's home URL.
    @discardableResult
    func turnFolderIntoSpace(_ id: UUID, at index: Int, window: UUID) -> Space? {
        guard let folder = items[id], folder.isFolder, !folder.isLiveFolder, !folder.isTabGroup,
              let parent = folder.parentID, let folderIndex = items[parent]?.children.firstIndex(of: id),
              case .pinned(let sourceID)? = rootContainer(of: id), let source = spaces[sourceID],
              !isStandalone(space: sourceID), !isStandalone(window: window),
              prefs.windows.contains(where: { $0.id == window }) else { return nil }
        let space = Space(id: UUID(), title: folder.title ?? "", emoji: "", theme: SpaceTheme.presets[spaceOrder.count % SpaceTheme.presets.count],
                          favoritesContainerID: UUID(), pinnedContainerID: UUID(), todayContainerID: UUID(),
                          createdAt: clock.now, profileID: source.profileID, symbol: folder.folderSymbol?.spaceSymbol)
        let conversion = FolderConversion(folder: folder, parent: parent, folderIndex: folderIndex, source: sourceID,
                                          space: space, spaceIndex: index, expandedIn: [], peekedByWindow: [:], selected: [:], date: clock.now)
        restoredFolders.removeAll()
        applyFolderConversion(conversion, window: window)
        return spaces[space.id]
    }

    private func applyFolderConversion(_ conversion: FolderConversion, window: UUID) {
        var edit = conversion
        let folder = edit.folder, space = edit.space, sourceID = edit.source, id = folder.id
        let movedTabs = Set(tabs(under: id).map(\.id))
        let formerAncestors = folderChain(of: id)
        edit.expandedIn = Set(prefs.windows.filter { $0[folder: id] == .expanded }.map(\.id))
        edit.peekedByWindow = [:]
        for session in prefs.windows {
            let peeked = (formerAncestors + [id]).flatMap { session[folder: $0]?.peekedTabs ?? [] }.filter(movedTabs.contains)
            if !peeked.isEmpty { edit.peekedByWindow[session.id] = peeked }
        }
        edit.selected = [:]
        edit.date = clock.now
        insertEmptySpace(space, at: edit.spaceIndex)
        for child in folder.children { reparent(child, to: space.pinnedContainerID) }
        detach(id)
        items[id] = nil
        for session in prefs.windows {
            updateWindow(session.id) { state in
                state[folder: id] = nil
                for ancestor in formerAncestors {
                    guard case .peeked(let tabs) = state[folder: ancestor] else { continue }
                    let kept = tabs.filter { !movedTabs.contains($0) }
                    state[folder: ancestor] = kept.isEmpty ? nil : .peeked(kept)
                }
            }
            if let selected = session.selectedTabPerSpace[sourceID], movedTabs.contains(selected) {
                edit.selected[session.id] = selected
                let next = session.id == window ? nil : closeSuccessor(of: selected, in: sourceID, window: session.id, list: [])
                updateWindow(session.id) { state in
                    state.selectedTabPerSpace[sourceID] = next
                    state.selectedTabPerSpace[space.id] = selected
                }
                if session.id == window { noteShown(selected, window: session.id) }
                if let next, session.focusedSpaceID == sourceID { noteShown(next, window: session.id) }
            }
        }
        focusSpace(space.id, window: window)
        convertedFolders.append(edit)
        touch()
    }

    func canUndoFolderConversion(window: UUID, closedPeekAt: Date?) -> Bool {
        guard !isStandalone(window: window), let edit = convertedFolders.last,
              let space = spaces[edit.space.id], let source = spaces[edit.source],
              source.profileID == space.profileID, rootContainer(of: edit.parent) == .pinned(spaceID: source.id),
              items[edit.folder.id] == nil, items[space.todayContainerID]?.children.isEmpty == true,
              isProfileList(space.favoritesContainerID) || items[space.favoritesContainerID]?.children.isEmpty == true else { return false }
        // A newer close or tidy is a separate edit. Let the existing undo handler take it first.
        let inSpace = closedInSpace(focusedSpaceID(window: window)) ?? { _ in true }
        if let date = closedPeekAt, date > edit.date { return false }
        if let tidy = lastTidy, tidy.date > edit.date { return false }
        if let favorite = undoableRemovedFavorite, favorite.removedAt > edit.date,
           !settings.reopenClosedTabCurrentSpaceOnly || source.favoritesContainerID == favorite.container { return false }
        if let first = archive.first(where: { inSpace($0.id) }), first.archivedAt > edit.date { return false }
        return !closedPinnedTabs.contains { tab in
            tab.closedAt > edit.date && inSpace(tab.id) && isPinned(tab.id) && selectedTabID(window: window) != tab.id
        }
    }

    func undoFolderConversion(window: UUID, closedPeekAt: Date?) {
        guard canUndoFolderConversion(window: window, closedPeekAt: closedPeekAt), var edit = convertedFolders.popLast(),
              var parent = items[edit.parent], let space = spaces[edit.space.id] else { return }
        if items.treeChangeCount != folderRedoTreeVersion { restoredFolders.removeAll() }
        // Bring current pins back as they stand. Navigation, split resizing and reordering since
        // conversion must survive. The preflight keeps unrelated Today tabs and Favorites safe.
        var folder = edit.folder
        folder.children = []
        parent.children.insert(folder.id, at: min(edit.folderIndex, parent.children.count))
        items[parent.id] = parent
        items[folder.id] = folder
        for child in items[space.pinnedContainerID]?.children ?? [] { reparent(child, to: folder.id) }
        let inside = Set(tabs(under: folder.id).map(\.id))
        for session in prefs.windows {
            updateWindow(session.id) { state in
                if edit.expandedIn.contains(session.id) { state[folder: folder.id] = .expanded }
                for tab in edit.peekedByWindow[session.id] ?? [] where inside.contains(tab) {
                    state.peek(tab: tab, in: folderChain(of: tab))
                }
            }
            let inConverted = session.focusedSpaceID == space.id
            let selection = inConverted ? session.selectedTabPerSpace[space.id] : edit.selected[session.id]
            updateWindow(session.id) { state in
                state.selectedTabPerSpace[space.id] = nil
                if inConverted { state.focusedSpaceID = edit.source }
                if let selection, inside.contains(selection),
                   inConverted || state.selectedTabPerSpace[edit.source] == nil {
                    state.selectedTabPerSpace[edit.source] = selection
                }
            }
            if inConverted, let selection, inside.contains(selection) { noteShown(selection, window: session.id) }
        }
        edit.spaceIndex = spaceOrder.firstIndex(of: space.id) ?? edit.spaceIndex
        edit.folder = items[folder.id]!
        // Keep the private container ID for redo, even if this Space now uses shared Favorites.
        let privateFavorites = edit.space.favoritesContainerID
        edit.space = space
        edit.space.favoritesContainerID = privateFavorites
        edit.removedRoutes = settings.linkRoutes.enumerated().filter { $0.element.destination.targets(space: space.id) }
        edit.removedDefault = settings.defaultLinkDestination.targets(space: space.id) ? settings.defaultLinkDestination : nil
        deleteSpace(space.id)
        restoredFolders.append(edit)
        folderRedoTreeVersion = items.treeChangeCount
    }

    func canRedoFolderConversion(window: UUID) -> Bool {
        guard !isStandalone(window: window), folderRedoTreeVersion == items.treeChangeCount,
              let edit = restoredFolders.last, let source = spaces[edit.source],
              source.profileID == edit.space.profileID, spaces[edit.space.id] == nil, items[edit.folder.id] == edit.folder,
              rootContainer(of: edit.folder.id) == .pinned(spaceID: source.id) else { return false }
        return true
    }

    func redoFolderConversion(window: UUID) {
        guard canRedoFolderConversion(window: window), let edit = restoredFolders.popLast() else { return }
        applyFolderConversion(edit, window: window)
        for (index, route) in edit.removedRoutes where !settings.linkRoutes.contains(where: { $0.id == route.id }) {
            let insertion = min(index, settings.linkRoutes.count)
            settings.linkRoutes.insert(route, at: insertion)
        }
        if let destination = edit.removedDefault, settings.defaultLinkDestination == .mostRecentSpace {
            settings.defaultLinkDestination = destination
        }
        folderRedoTreeVersion = items.treeChangeCount
    }

    @discardableResult
    func createFolder(named name: String, in parent: UUID, index: Int? = nil, window: UUID? = nil) -> SidebarItem {
        var folder = SidebarItem.folder(name, parent: parent)
        folder.parentID = parent
        items[folder.id] = folder
        var p = items[parent]!
        p.children.insert(folder.id, at: min(index ?? p.children.count, p.children.count))
        items[parent] = p
        updateWindow(window) { $0[folder: folder.id] = .expanded }
        // A collapsed pinned list would hide the new folder (and its rename field).
        if case .pinned(let sid)? = rootContainer(of: parent), isPinnedCollapsed(sid, window: window) { togglePinnedCollapsed(sid, window: window) }
        touch()
        return folder
    }

    /// Drop a tab onto another: both go into a new folder at the target's
    /// place. Folders only live in pinned sections, so a Today target puts
    /// the folder at the end of its space's pinned list.
    @discardableResult
    func createFolder(combining targetID: UUID, with tabID: UUID, named name: String = "New Folder") -> SidebarItem? {
        createFolder(combining: targetID, with: [tabID], named: name)
    }

    @discardableResult
    func createFolder(combining targetID: UUID, with tabIDs: [UUID], named name: String = "New Folder") -> SidebarItem? {
        let tabIDs = tabIDs.filter { $0 != targetID && items[$0]?.isTab == true }
        guard !tabIDs.isEmpty, items[targetID]?.isTab == true,
              let parent = items[targetID]?.parentID, let sid = spaceID(ofItem: targetID), let space = spaces[sid] else { return nil }
        guard liveFolder(containing: parent) == nil else { return nil }
        let inPinned = rootContainer(of: targetID) == .pinned(spaceID: sid)
        let folder = createFolder(named: name, in: inPinned ? parent : space.pinnedContainerID,
                                  index: inPinned ? items[parent]?.children.firstIndex(of: targetID) : nil)
        moveItems([targetID] + tabIDs, to: folder.id, index: nil)
        return items[folder.id]
    }

    func setFolderIcon(_ style: FolderIconStyle?, for id: UUID) {
        guard var it = items[id], it.isFolder else { return }
        it.folderIcon = style
        items[id] = it
        touch()
    }

    func setFolderSymbol(_ symbol: FolderSymbol?, for id: UUID) {
        guard var item = items[id], item.isFolder, !item.isLiveFolder, !item.isTabGroup,
              item.folderSymbol != symbol else { return }
        item.folderSymbol = symbol
        items[id] = item
        touch()
    }

    /// A new folder at the top of the space's pinned list holding these tabs.
    @discardableResult
    func createFolder(with tabIDs: [UUID], named name: String = "New Folder", window: UUID? = nil) -> SidebarItem? {
        let space = focusedSpace(window: window)
        guard !isBlank(space: space.id), !tabIDs.isEmpty,
              tabIDs.allSatisfy({ items[$0]?.isTab == true && isInSpace($0, space.id) }) else { return nil }
        let folder = createFolder(named: name, in: space.pinnedContainerID, index: 0, window: window)
        moveItems(tabIDs, to: folder.id, index: nil)
        return items[folder.id] ?? folder
    }

    func deleteFolder(_ id: UUID) {
        guard let f = items[id], f.isFolder else { return }
        // A live folder's tabs are the service's items, not the user's: they go with it.
        if f.isLiveFolder {
            removeLiveTree(id)
            touch()
            return
        }
        archiveTabs(tabs(under: id).map(\.id), reason: .manual)
        // Nested folders left behind (now empty) go too.
        for c in children(of: id) where c.isFolder { deleteFolder(c.id) }
        for c in children(of: id) where c.isSplit { items[c.id] = nil }
        forgetFolderPresentation(of: id)
        detach(id)
        items[id] = nil
        forgetClosedPinnedTab(id)
        touch()
    }

    // Rows read their own expansion, collapse and selection through these. They depend on
    // the item's signal, not on `prefs`, which changes on every tab switch and window move;
    // `notifyItemReaders` signals the items whose state actually changed.

    /// A tab group is always open: it has a header, not a folder's disclosure (Arc's TabGroupHeaderCellView).
    func isExpanded(_ id: UUID, window: UUID? = nil) -> Bool {
        items[id]?.isTabGroup == true || untrackedWindow(window)[folder: id] == .expanded
    }

    /// The tabs a closed folder lists in this window, in sidebar order.
    func peekedTabs(in folder: UUID, window: UUID? = nil) -> [SidebarItem] {
        items.observe(folder)
        guard case .peeked(let ids) = untrackedWindow(window)[folder: folder] else { return [] }
        if ids.count == 1, let id = ids.first {
            guard let tab = items[id], tab.isTab, folderChain(of: id).contains(folder) else { return [] }
            return [tab]
        }
        let peeked = Set(ids)
        return tabs(under: folder).filter { peeked.contains($0.id) }
    }

    /// The tabs a container shows as rows, top to bottom: an open folder's, a closed folder's
    /// peeked ones, one pane per split (its focused one). Arc hands a close over to the row
    /// above or below among these, never to a tab hidden in a closed folder (#105).
    func shownTabs(under id: UUID, window: UUID? = nil) -> [UUID] {
        let selected = spaceID(ofItem: id, window: window).flatMap { selectedTabID(in: $0, window: window) }
        func walk(_ parent: UUID) -> [UUID] {
            children(of: parent).flatMap { child -> [UUID] in
                if child.isTab { return [child.id] }
                if child.isSplit { return [focusedPane(of: child, selected: selected)].compactMap { $0 } }
                guard child.isFolder else { return [] }
                return isExpanded(child.id, window: window) ? walk(child.id) : peekedTabs(in: child.id, window: window).map(\.id)
            }
        }
        return walk(id)
    }

    /// The folders an item sits in, outermost first.
    private func folderChain(of id: UUID) -> [UUID] {
        var out: [UUID] = []
        var p = items[id]?.parentID
        while let pid = p, let parent = items[pid] {
            if parent.isFolder && !parent.isTabGroup { out.insert(pid, at: 0) }
            p = parent.parentID
        }
        return out
    }

    /// The open tab of the window's focused space: what `isSelected` compares with, worked out once for a
    /// whole list (#618). It observes no item; the list reads every item it shows anyway.
    func openTabID(window: UUID?) -> UUID? { Self.openTab(in: untrackedWindow(window), firstSpace: spaceOrder.first) }

    /// Whether `id` is the open tab of the window's focused space, or of `space`.
    func isSelected(_ id: UUID, inSpace space: UUID? = nil, window: UUID?) -> Bool {
        items.observe(id)
        let w = untrackedWindow(window)
        if let space { return w.selectedTabPerSpace[space] == id }
        return Self.openTab(in: w, firstSpace: spaceOrder.first) == id
    }

    private func untrackedWindow(_ id: UUID?) -> WindowSession {
        let windows = _prefs.windows
        return windows.first { $0.id == (id ?? activeWindowID) } ?? windows.first { $0.id == activeWindowID } ?? windows[0]
    }

    private static func openTab(in w: WindowSession, firstSpace: UUID?) -> UUID? {
        (w.focusedSpaceID ?? firstSpace).flatMap { w.selectedTabPerSpace[$0] }
    }

    private func notifyItemReaders(of old: WindowPrefs) {
        let first = spaceOrder.first
        for w in prefs.windows {
            let was = old.windows.first { $0.id == w.id }
            if w.expandedItems != was?.expandedItems {
                let before = was?.expandedItems ?? [:], after = w.expandedItems ?? [:]
                for id in Set(before.keys).union(after.keys) where before[id] != after[id] { items.notify(id) }
            }
            if w.collapsedPinnedSpaces != was?.collapsedPinnedSpaces || w.dismissedFavoritesProfiles != was?.dismissedFavoritesProfiles {
                items.notify(w.id)
            }
            var changed: Set<UUID?> = []
            let before = was.flatMap { Self.openTab(in: $0, firstSpace: first) }, now = Self.openTab(in: w, firstSpace: first)
            if before != now { changed.formUnion([before, now]) }
            let oldPicks = was?.selectedTabPerSpace ?? [:]
            for space in Set(oldPicks.keys).union(w.selectedTabPerSpace.keys) where oldPicks[space] != w.selectedTabPerSpace[space] {
                changed.formUnion([oldPicks[space], w.selectedTabPerSpace[space]])
            }
            for case let id? in changed { items.notify(id) }
        }
    }
    func setExpanded(_ id: UUID, _ expanded: Bool, window: UUID? = nil) {
        let open = selectedTabID(window: window).flatMap { folderChain(of: $0).contains(id) ? $0 : nil }
        updateWindow(window) { $0[folder: id] = expanded ? .expanded : open.map { .peeked([$0]) } }
    }

    /// Arc's Collapse All Folders / Expand All Folders: every folder in the space, nested ones too.
    func setAllFoldersExpanded(_ expanded: Bool, inSpace sid: UUID, window: UUID? = nil) {
        guard let space = spaces[sid] else { return }
        var folders: [UUID] = []
        func walk(_ id: UUID) {
            for c in children(of: id) where c.isFolder && !c.isTabGroup { folders.append(c.id); walk(c.id) }
        }
        walk(space.pinnedContainerID)
        walk(space.todayContainerID)
        let tab = selectedTabID(window: window)
        let ancestors = Set(tab.map(folderChain(of:)) ?? [])
        updateWindow(window) { state in
            for folder in folders {
                state[folder: folder] = expanded ? .expanded : (ancestors.contains(folder) ? tab.map { .peeked([$0]) } : nil)
            }
        }
    }

    /// Arc's Reveal Tab in Sidebar (⌃Space): open the folders the tab sits in, and its space's
    /// pinned section when that is collapsed and the tab is in it.
    func revealInSidebar(_ id: UUID, window: UUID? = nil) {
        for f in folderChain(of: id) where !isExpanded(f, window: window) { setExpanded(f, true, window: window) }
        if case .pinned(let sid) = rootContainer(of: id), isPinnedCollapsed(sid, window: window) {
            togglePinnedCollapsed(sid, window: window)
        }
    }

    /// Arc's spacesWithCollapsedPinnedSections: clicking the space name hides its pinned tabs.
    func isPinnedCollapsed(_ spaceID: UUID, window: UUID? = nil) -> Bool {
        let session = untrackedWindow(window)
        items.observe(session.id)
        return session.collapsedPinnedSpaces?.contains(spaceID) == true
    }

    func togglePinnedCollapsed(_ spaceID: UUID, window: UUID? = nil) {
        let current = untrackedWindow(window)
        if current.collapsedPinnedSpaces?.contains(spaceID) != true {
            let open = current.selectedTabPerSpace[spaceID].flatMap { pinnedRow(of: $0, in: spaceID) }
            pinnedPeeks[current.id, default: [:]][spaceID] = PinnedPeek.collapsing(openPinnedRow: open)
        }
        updateWindow(window) { session in
            var collapsed = session.collapsedPinnedSpaces ?? []
            if collapsed.remove(spaceID) == nil { collapsed.insert(spaceID) }
            session.collapsedPinnedSpaces = collapsed.isEmpty ? nil : collapsed
        }
    }

    /// Arc's PersistedWindowState records topAppsEmptyStateDismissedForProfiles.
    func isFavoritesEmptyStateDismissed(in space: UUID, window: UUID?) -> Bool {
        let session = untrackedWindow(window)
        items.observe(session.id)
        return session.dismissedFavoritesProfiles?.contains(CommandBarProfileScope.key(profileID(space: space))) == true
    }

    func dismissFavoritesEmptyState(in space: UUID, window: UUID?) {
        let profile = CommandBarProfileScope.key(profileID(space: space))
        updateWindow(window) { session in
            var dismissed = session.dismissedFavoritesProfiles ?? []
            dismissed.insert(profile)
            session.dismissedFavoritesProfiles = dismissed
        }
    }

    // MARK: Live folders

    var liveFolders: [SidebarItem] { items.values.filter(\.isLiveFolder) }

    struct LiveRequestContext: Equatable {
        var plugin: LiveFolderPluginConfiguration?
        var source: LiveFolderSource
        var serverURL: String?
        var profile: String
        var attributes: GitHubLiveFilter.Attributes
        var version: UUID?
    }

    func liveRequestContext(_ id: UUID) -> LiveRequestContext? {
        guard let live = items[id]?.liveFolder else { return nil }
        return LiveRequestContext(plugin: live.plugin.map { config in
            LiveFolderPluginConfiguration(id: config.id, settings: config.settings, filters: config.filters,
                                          state: config.state, sessionOrigins: config.sessionOrigins)
        }, source: live.source, serverURL: live.serverURL,
                                  profile: profileDirectoryName(item: id), attributes: live.filter.attributes,
                                  version: liveFolderVersions[id])
    }

    private func liveFolderRoots(under id: UUID) -> [SidebarItem] {
        guard let item = items[id] else { return [] }
        if item.isLiveFolder { return [item] }
        return children(of: id).flatMap { liveFolderRoots(under: $0.id) }
    }

    private func invalidateLiveFolder(_ id: UUID) {
        liveFolderVersions[id] = UUID()
        for tab in tabs(under: id) where tab.tab.map({ t in t.liveItemURL.map { !LiveItemPage.shows(t.url, item: $0) } ?? true }) == true {
            if let sid = spaceID(ofItem: id), let today = spaces[sid]?.todayContainerID { moveItem(tab.id, to: today, index: nil) }
        }
        for child in items[id]?.children ?? [] { removeLiveTree(child) }
        updateLiveFolder(id) {
            $0.hiddenItems = []
            $0.lastFetch = nil
            $0.lastError = nil
            $0.ssoOrganizations = []
            $0.enterprise = nil
            $0.plugin?.snapshot = nil
            $0.plugin?.state = [:]
        }
        liveFolderChanged(id)
    }

    func liveFolder(containing id: UUID) -> SidebarItem? {
        var current: UUID? = id
        for _ in 0..<64 {
            guard let key = current, let item = items[key] else { return nil }
            if item.isLiveFolder { return item }
            current = item.parentID
        }
        return nil
    }

    /// The space's live folder for a source (Dia: one Pull Requests folder per space).
    /// Walks only the space's own lists, so a view that asks depends on those items alone.
    func liveFolder(_ source: LiveFolderSource, inSpace sid: UUID, serverURL: String? = nil) -> SidebarItem? {
        guard let space = spaces[sid] else { return nil }
        let server = serverURL.flatMap(GitLabLiveClient.serverURL)
        func find(under id: UUID) -> SidebarItem? {
            for c in children(of: id) where c.isFolder || c.isSplit {
                if let live = c.liveFolder, live.source == source,
                   serverURL == nil || (server != nil && live.serverURL.flatMap(GitLabLiveClient.serverURL) == server) { return c }
                if let found = find(under: c.id) { return found }
            }
            return nil
        }
        for root in [space.favoritesContainerID, space.pinnedContainerID, space.todayContainerID] {
            if let found = find(under: root) { return found }
        }
        return nil
    }

    func updateLiveFolder(_ id: UUID, _ change: (inout LiveFolderData) -> Void) {
        guard var live = items[id]?.liveFolder else { return }
        let previousFilters = live.plugin?.filters
        change(&live)
        if live.plugin?.snapshotFilters == nil, live.plugin?.filters != previousFilters {
            live.plugin?.snapshotFilters = previousFilters
        }
        items[id]?.liveFolder = live
        touch()
    }

    @discardableResult
    func createPluginFolder(_ configuration: LiveFolderPluginConfiguration, title: String, inSpace sid: UUID, legacySource: String? = nil) -> SidebarItem? {
        if let existing = liveFolders.first(where: { isInSpace($0.id, sid) && $0.liveFolder?.plugin?.id == configuration.id &&
            $0.liveFolder?.plugin?.settings == configuration.settings }) { return existing }
        guard let space = spaces[sid], !isStandalone(space: sid) else { return nil }
        let folder = createFolder(named: title, in: space.pinnedContainerID, index: 0)
        var live = LiveFolderData()
        live.plugin = configuration
        live.source = legacySource.flatMap(LiveFolderSource.init(rawValue:)) ?? .plugin
        items[folder.id]?.liveFolder = live
        touch()
        return items[folder.id]
    }

    func liveRepositories(_ id: UUID, fetched: [String]? = nil) -> [String] {
        guard let live = items[id]?.liveFolder else { return [] }
        let known = fetched ?? live.plugin?.snapshot?.items.compactMap(\.group)
            ?? children(of: id).compactMap { $0.tab?.liveItemURL.flatMap(live.repository) }
        var repositories: [String: String] = [:]
        for repository in known + live.filter.hiddenRepositories where repositories[repository.lowercased()] == nil {
            repositories[repository.lowercased()] = repository
        }
        return repositories.values.sorted { $0.lowercased() < $1.lowercased() }
    }

    /// A deleted row no longer belongs to any window. Only its own entry and its
    /// ancestors can contain presentation state for it.
    private func forgetFolderPresentation(of id: UUID) {
        let ancestors = folderChain(of: id)
        guard items[id]?.isFolder == true || !ancestors.isEmpty else { return }
        for session in _prefs.windows where session.expandedItems != nil {
            updateWindow(session.id) { state in
                state[folder: id] = nil
                state.removePeekedTab(id, from: ancestors)
            }
        }
    }

    private func removeLiveTree(_ id: UUID) {
        for child in items[id]?.children ?? [] { removeLiveTree(child) }
        forgetFolderPresentation(of: id)
        detach(id)
        items[id] = nil
        forgetClosedPinnedTab(id)
    }

    func applyPluginResults(_ snapshot: LiveFolderPluginSnapshot, to folderID: UUID, context: LiveRequestContext? = nil) {
        if let context, liveRequestContext(folderID) != context { return }
        guard var folder = items[folderID], var live = folder.liveFolder else { return }
        let hidden = Set(live.hiddenItems)
        let filtersChanged = live.plugin.map { config in
            config.snapshotFilters.map { Set($0) != Set(config.filters) } ?? false
        } ?? false
        let wanted = snapshot.items.filter { !hidden.contains($0.url) && !live.filter.isRepositoryHidden($0.group ?? "") }
        let groups = Dictionary(uniqueKeysWithValues: (live.plugin?.snapshot?.items ?? []).map { ($0.url, $0.group ?? "") })
        var existing: [String: UUID] = [:]
        for c in children(of: folderID) { if let u = c.tab?.liveItemURL { existing[u] = c.id } }
        let firstFill = live.lastFetch == nil || (live.lastError != nil && existing.isEmpty)
        var adoptable: [String: UUID] = [:]
        if wanted.contains(where: { existing[$0.url] == nil }),
           let sid = spaceID(ofItem: folderID), let space = spaces[sid] {
            for tab in children(of: space.todayContainerID) {
                if let url = tab.tab?.url, adoptable[url] == nil { adoptable[url] = tab.id }
            }
        }
        var order: [UUID] = []
        for pr in wanted {
            let subtitle = pr.subtitle
            if let id = existing.removeValue(forKey: pr.url) ?? adoptable.removeValue(forKey: pr.url),
               var it = items[id], var t = it.tab {
                if it.parentID != folderID {
                    detach(id)
                    it.parentID = folderID
                    t.savedURL = pr.url
                }
                t.savedTitle = pr.title
                t.liveItemURL = pr.url
                t.liveSubtitle = subtitle
                t.liveGoneAt = nil
                it.data = .tab(t)
                items[id] = it
                order.append(id)
            } else {
                var tab = SidebarItem.tab(pr.url, title: pr.title, parent: folderID)
                var t = TabData(url: pr.url, title: pr.title)
                t.liveItemURL = pr.url
                t.liveSubtitle = subtitle
                tab.data = .tab(t)
                tab.isUnread = !firstFill
                tab.createdAt = pr.createdAt ?? clock.now
                items[tab.id] = tab
                order.append(tab.id)
            }
        }
        let preserved = Set(snapshot.preservedGroups.map { $0.lowercased() })
        for id in existing.values {
            guard var it = items[id], var t = it.tab else { continue }
            let preservesGroup = t.liveItemURL.flatMap { groups[$0] }.map { preserved.contains($0.lowercased()) } ?? false
            let hiddenGroup = t.liveItemURL.flatMap { groups[$0] }.map { live.filter.isRepositoryHidden($0) } ?? false
            if hiddenGroup || (filtersChanged && !preservesGroup) {
                if let url = t.liveItemURL, LiveItemPage.shows(t.url, item: url) {
                    removeLiveTree(id)
                    for window in prefs.windows where window.selectedTabPerSpace.values.contains(id) {
                        updateWindow(window.id) { $0.selectedTabPerSpace = $0.selectedTabPerSpace.filter { $0.value != id } }
                    }
                } else if t.liveGoneAt != nil {
                    t.liveGoneAt = nil
                    it.data = .tab(t)
                    items[id] = it
                }
                continue
            }
            guard t.liveGoneAt == nil else { continue }
            if let url = t.liveItemURL, let group = groups[url], preserved.contains(group.lowercased()) { continue }
            t.liveGoneAt = clock.now
            it.data = .tab(t)
            items[id] = it
        }
        folder = items[folderID] ?? folder
        let orderedIDs = Set(order)
        folder.children = order + folder.children.filter { !orderedIDs.contains($0) && items[$0] != nil }
        live.lastFetch = clock.now
        live.lastError = nil
        var cached = snapshot
        let incoming = Set(snapshot.items.map(\.url))
        let retained = Set(folder.children.compactMap { items[$0]?.tab?.liveItemURL })
        cached.items += (live.plugin?.snapshot?.items ?? []).filter { !incoming.contains($0.url) && retained.contains($0.url) }
        live.plugin?.snapshot = cached
        let currentFilters = live.plugin?.filters
        live.plugin?.snapshotFilters = currentFilters
        folder.liveFolder = live
        items[folderID] = folder
        touch()
    }

    /// Live tabs whose pull request left the results longer than `age` ago go; one open in a
    /// window stays until it isn't.
    func expireLiveItems(olderThan age: TimeInterval) {
        let open = Set(prefs.windows.flatMap { $0.selectedTabPerSpace.values })
        var changed = false
        for folder in liveFolders {
            for c in tabs(under: folder.id) where !open.contains(c.id) {
                guard let tab = c.tab, let item = tab.liveItemURL, LiveItemPage.shows(tab.url, item: item),
                      let goneAt = tab.liveGoneAt, clock.now.timeIntervalSince(goneAt) >= age else { continue }
                detach(c.id)
                items[c.id] = nil
                changed = true
            }
        }
        if changed { touch() }
    }

    func applyLiveFailure(_ error: LiveFolderError, to folderID: UUID, context: LiveRequestContext? = nil) {
        if let context, liveRequestContext(folderID) != context { return }
        updateLiveFolder(folderID) {
            $0.lastFetch = clock.now
            $0.lastError = error
        }
    }

    /// Remembers a tab leaving its live folder so the next refresh doesn't bring it back;
    /// the tab itself becomes an ordinary one.
    private func hideLiveItem(_ id: UUID, in folderID: UUID) {
        guard var it = items[id], var t = it.tab, let url = t.liveItemURL, var live = items[folderID]?.liveFolder else { return }
        if !live.hiddenItems.contains(url) { live.hiddenItems.append(url) }
        // Arc keeps a short list; old pull requests are long closed.
        if live.hiddenItems.count > 200 { live.hiddenItems.removeFirst(live.hiddenItems.count - 200) }
        items[folderID]?.liveFolder = live
        t.liveItemURL = nil
        t.liveSubtitle = nil
        it.data = .tab(t)
        items[id] = it
    }

    // MARK: Archive

    func archiveTab(_ id: UUID, reason: ArchiveReason, window: UUID? = nil) { archiveTabs([id], reason: reason, window: window) }

    /// Deleting an Easel removes links to that document from open tabs and the Archive.
    func removeTabsForDeletedEasel(_ easel: UUID) {
        let tabs = allTabs().filter { $0.tab.flatMap { Easel.id(fromURL: $0.url) } == easel }
        let count = archive.count
        archive.removeAll { $0.item.tab.flatMap { Easel.id(fromURL: $0.url) } == easel }
        for tab in tabs { _ = archiveOne(tab.id, reason: nil, window: nil) }
        if !tabs.isEmpty || archive.count != count { touch() }
    }

    /// Archives `ids` in order, as archiveTab one by one would, with one save and one change for the
    /// lot. Clear Today, auto-archive, deleting a space and Archive Tabs Above/Below archive thousands
    /// at 5,000 tabs; a full touch() per tab (the document copied, empty groups pruned, a save) made
    /// them quadratic (#614).
    func archiveTabs<S: Sequence>(_ ids: S, reason: ArchiveReason, window: UUID? = nil) where S.Element == UUID {
        var archived = false
        for id in ids { archived = archiveOne(id, reason: reason, window: window) || archived }
        if archived { touch() }
    }

    /// One tab out to the archive, without the touch() that saves: archiveTabs does that once.
    private func archiveOne(_ id: UUID, reason: ArchiveReason?, window: UUID?) -> Bool {
        guard let it = items[id], it.isTab else { return false }
        // ⌘Z now brings this tab back, not the tidy before it (Arc's undo stack).
        lastTidy = nil
        let sid = spaceID(ofItem: id, window: window)
        let archivedProfileKey = CommandBarProfileScope.key(profileID(item: id))
        // A Space can keep a shared Favorite open after switching profiles, even though
        // its Favorites grid now shows a different list.
        let selectedIn = prefs.windows.flatMap { session in
            session.selectedTabPerSpace.compactMap { space, selected in
                selected == id ? (session.id, space) : nil
            }
        }
        let pinned = isPinned(id)
        let split = splitContaining(id)
        // A pane is archived as a tab. Remember the folder containing its split so
        // reopening it puts it beside the surviving split or the pane that replaces it.
        let row = split ?? it
        let folder = row.parentID.flatMap { items[$0]?.isFolder == true ? $0 : nil }
        let index = folder.flatMap { items[$0]?.children.firstIndex(of: row.id) }.map { split == nil ? $0 : $0 + 1 }
        // The Today list a close successor is picked from: walked only for a tab some window has selected (#614).
        var listed: [UUID: [UUID]] = [:]
        if !pinned {
            for (window, space) in selectedIn {
                if let container = spaces[space]?.todayContainerID { listed[window] = shownTabs(under: container, window: window) }
            }
        }
        // Closed out of a live folder: the item stays out (Arc: hiddenItems). The archive keeps
        // the live copy so ⇧⌘T can put it back.
        if let folder, let live = liveFolder(containing: folder) {
            hideLiveItem(id, in: live.id)
        }
        forgetFolderPresentation(of: id)
        detach(id)
        items[id] = nil
        forgetClosedPinnedTab(id)
        // Empty panes never had a page and incognito pages leave no trace: nothing for the Library.
        if let reason, !it.isEmptyTab, !isIncognito(space: sid) {
            var entry = ArchivedItem(archivedAt: clock.now, reason: reason, sourceSpaceID: sid, wasPinned: pinned, item: it,
                                     sourceFolderID: folder, sourceIndex: index)
            entry.sourceSpaceTitle = sid.flatMap { spaces[$0]?.title }
            entry.sourceProfileKey = archivedProfileKey
            archive.insert(entry, at: 0)
            if ArchiveLimit.overflow(archive.count) > 0 { archive.removeLast(ArchiveLimit.overflow(archive.count)) }
        }
        if !selectedIn.isEmpty {
            for (w, sid) in selectedIn {
                // Closing a pane keeps the split on screen: focus a neighbour pane. The split
                // still goes back to the tab shown before it (Arc).
                let kept = previousTab[w]
                let neighbour = split.flatMap { split -> UUID? in
                    guard let index = split.children.firstIndex(of: id), let remaining = items[split.id]?.children,
                          !remaining.isEmpty else { return nil }
                    return remaining[min(index, remaining.count - 1)]
                }
                let next = neighbour ?? closeSuccessor(of: id, in: sid, window: w, list: listed[w] ?? [])
                updateWindow(w) { $0.selectedTabPerSpace[sid] = next }
                guard focusedSpaceID(window: w) == sid else { continue }
                if split != nil { previousTab[w] = kept }
                if let next { noteShown(next, window: w) }
            }
        }
        if let split { collapseSplitIfNeeded(split.id) }
        return true
    }

    /// The tab shown once the selected `id` closes in window `w`: `list` is the space's Today
    /// tabs while `id` is still among them, empty for a pinned tab.
    private func closeSuccessor(of id: UUID, in sid: UUID, window w: UUID, list: [UUID]) -> UUID? {
        let back = previousTab[w].flatMap { isInSpace($0, sid) ? $0 : nil }
        return CloseSuccessor.next(closing: id, previous: back, hasPage: hasPage, list: list)
    }

    /// A pinned tab, favorite or pinned split closed (unloaded) while selected: the tab to show
    /// instead, if any.
    func closeSuccessor(ofPinned id: UUID, window w: UUID) -> UUID? {
        guard let sid = spaceID(ofItem: id, window: w) else { return nil }
        let back = previousTab[w].flatMap { isInSpace($0, sid) ? $0 : nil }
        return CloseSuccessor.afterPinned(closing: id, isSplit: splitContaining(id) != nil, previous: back, hasPage: hasPage)
    }

    private func archivedSourceSpace(for entry: ArchivedItem) -> Space? {
        guard let id = entry.sourceSpaceID, let space = spaces[id],
              entry.sourceProfileKey == nil || entry.sourceProfileKey == CommandBarProfileScope.key(space.profileID) else { return nil }
        return space
    }

    /// A Blank Window owns its Space. Ordinary Spaces and Little Arc entries use a normal window.
    func archiveRestoreWindow(for entry: ArchivedItem, from windowID: UUID?) -> UUID? {
        if let source = archivedSourceSpace(for: entry), let owner = source.standaloneWindowID,
           prefs.windows.contains(where: { $0.id == owner && $0.focusedSpaceID == source.id }) {
            return owner
        }
        let current = window(windowID).id
        if !isStandalone(window: current) { return current }
        let normal = prefs.windows.filter { !isStandalone(window: $0.id) }
        return normal.first { $0.id == lastNormalWindowID }?.id ?? normal.first?.id
    }

    func archiveRestoreSpace(for entry: ArchivedItem, window: UUID) -> UUID {
        let current = focusedSpaceID(window: window)
        if let source = archivedSourceSpace(for: entry), source.id == current || !isStandalone(space: source.id) {
            return source.id
        }
        if let profileKey = entry.sourceProfileKey, profileKey != CommandBarProfileScope.key(profileID(space: current)),
           let matching = orderedSpaces.first(where: { CommandBarProfileScope.key(profileID(space: $0.id)) == profileKey }) {
            return matching.id
        }
        return current
    }

    @discardableResult
    func restoreArchived(_ id: UUID, select: Bool = true, window: UUID? = nil) -> SidebarItem? {
        guard let idx = archive.firstIndex(where: { $0.id == id }),
              let targetWindow = archiveRestoreWindow(for: archive[idx], from: window) else { return nil }
        let entry = archive.remove(at: idx)
        var it = entry.item
        let sid = archiveRestoreSpace(for: entry, window: targetWindow)
        let space = spaces[sid]!
        // Back into the folder it was closed from, if that's still in the space.
        let folder = entry.sourceFolderID.flatMap { items[$0]?.isFolder == true && isInSpace($0, sid) ? $0 : nil }
        let parent = folder ?? (entry.wasPinned ? space.pinnedContainerID : space.todayContainerID)
        if let folder, let url = it.tab?.liveItemURL, items[folder]?.isLiveFolder == true {
            updateLiveFolder(folder) { $0.hiddenItems.removeAll { $0 == url } }
        } else if var t = it.tab, t.liveItemURL != nil {
            t.liveItemURL = nil
            t.liveSubtitle = nil
            t.liveGoneAt = nil
            it.data = .tab(t)
        }
        it.parentID = parent
        it.children = []
        it.isUnread = false
        items[it.id] = it
        var p = items[parent]!
        let index = folder != nil ? max(0, min(entry.sourceIndex ?? 0, p.children.count)) : entry.wasPinned ? p.children.count : 0
        p.children.insert(it.id, at: index)
        items[parent] = p
        if select { selectTab(it.id, window: targetWindow) } else { touch() }
        return it
    }

    @discardableResult
    func reopenLastArchived() -> SidebarItem? {
        guard let last = archive.first else { return nil }
        return restoreArchived(last.id)
    }

    // MARK: Closed pinned tabs (⌘W "Close and Keep Pinned")

    /// Pinned tabs (or favorites) closed while open, kept in the sidebar and unloaded.
    /// ⇧⌘T and ⌘Z reopen them, in reverse chronological order with archived tabs and Peek.
    private(set) var closedPinnedTabs: [ReopenClosedTab.ClosedPinnedTab] = []

    func recordClosedPinnedTab(
        _ id: UUID,
        url: String? = nil,
        title: String? = nil,
        paneStates: [ReopenClosedTab.PaneState] = [],
        sourceSpaceID: UUID? = nil,
        at date: Date? = nil
    ) {
        lastTidy = nil
        closedPinnedTabs.removeAll { $0.id == id }
        closedPinnedTabs.insert(
            ReopenClosedTab.ClosedPinnedTab(id: id, url: url, title: title, paneStates: paneStates, sourceSpaceID: sourceSpaceID, closedAt: date ?? clock.now),
            at: 0
        )
        if closedPinnedTabs.count > 50 { closedPinnedTabs.removeLast(closedPinnedTabs.count - 50) }
    }

    /// ⌘W or the minus on pinned tab `id` (Close and Keep Pinned): every pane of its split goes
    /// back to its pinned page. When it was the open tab, the pages the panes were on go on the
    /// stack ⇧⌘T takes from, so they come back where they were and not at home (#566). Returns
    /// the panes, for the windows to unload.
    @discardableResult
    func closePinnedTab(_ id: UUID, wasOpen: Bool, window: UUID? = nil) -> [UUID] {
        let panes = paneTabIDs(for: id)
        let focus = selectedTabID(window: window).flatMap { panes.contains($0) ? $0 : nil } ?? id
        let pages = panes.map { p in ReopenClosedTab.PaneState(id: p, url: items[p]?.tab?.url, title: items[p]?.tab?.savedTitle) }
        for p in panes { _ = resetPinnedTab(p, window: window) }
        if wasOpen {
            let page = pages.first { $0.id == focus } ?? pages.first
            recordClosedPinnedTab(focus, url: page?.url, title: page?.title, paneStates: pages,
                                  sourceSpaceID: spaceID(ofItem: id, window: window))
        }
        return panes
    }

    func forgetClosedPinnedTab(_ id: UUID) {
        closedPinnedTabs.removeAll { $0.id == id }
    }

    // MARK: Remove Favorite and ⌘Z (#806)

    /// The favorite Remove Favorite took off last, as it was: ⌘Z puts it back (Arc's undo).
    private struct RemovedFavorite {
        var id: UUID
        /// The favorite and, for a split, its panes.
        var items: [SidebarItem]
        var container: UUID
        var index: Int
        var removedAt: Date
        /// Remember the selected pane separately for each window and Space.
        var selected: [UUID: [UUID: UUID]]
    }

    @ObservationIgnored private var lastRemovedFavorite: RemovedFavorite?

    /// Arc's Remove Favorite: a shared favorite is deleted; a space's own goes to the archive, where
    /// Library can bring it back. Either way ⌘Z puts it back where it was (#806).
    func removeFavorite(_ id: UUID) {
        let id = splitContaining(id)?.id ?? id
        guard isFavorite(id), let it = items[id], let container = it.parentID,
              let index = items[container]?.children.firstIndex(of: id) else { return }
        var subtree: [SidebarItem] = []
        func walk(_ i: UUID) {
            guard let x = items[i] else { return }
            subtree.append(x)
            x.children.forEach(walk)
        }
        walk(id)
        let tabs = subtree.filter(\.isTab).map(\.id)
        let removedTabs = Set(tabs)
        var selected: [UUID: [UUID: UUID]] = [:]
        for w in prefs.windows {
            let selections = w.selectedTabPerSpace.filter { removedTabs.contains($0.value) }
            if !selections.isEmpty { selected[w.id] = selections }
        }
        if profileList(ofItem: id) != nil {
            for tab in tabs { _ = archiveOne(tab, reason: nil, window: nil) }
            touch()
        } else {
            archiveTabs(tabs, reason: .manual)
        }
        lastRemovedFavorite = RemovedFavorite(id: id, items: subtree, container: container, index: index,
                                              removedAt: clock.now, selected: selected)
    }

    /// The removal ⌘Z can still undo: none once the favorite is back (Library, sync) or its list went.
    private var undoableRemovedFavorite: RemovedFavorite? {
        guard let r = lastRemovedFavorite, items[r.container] != nil, r.items.allSatisfy({ items[$0.id] == nil }) else { return nil }
        return r
    }

    /// ⌘Z after Remove Favorite, when nothing was closed since (that comes back first, as in Arc's
    /// undo): the favorite goes back in its place in the favorites, with its colour, icon and panes,
    /// and out of the archive. Window `windowID` shows it again if it had it open.
    func undoRemoveFavorite(in windowID: UUID? = nil, peek: ReopenClosedTab.ClosedPeek? = nil) -> Bool {
        guard let r = undoableRemovedFavorite else {
            lastRemovedFavorite = nil
            return false
        }
        let w = self.window(windowID).id
        let here = focusedSpaceID(window: w)
        // "Reopen tabs from this Space only" (#601): a favorite another space lists waits for it.
        if settings.reopenClosedTabCurrentSpaceOnly, spaces[here]?.favoritesContainerID != r.container { return false }
        let decision = ReopenClosedTab.next(
            closedPinned: closedPinnedTabs, closedPeek: peek,
            archived: archive.map { ReopenClosedTab.ArchivedTab(id: $0.id, archivedAt: $0.archivedAt) },
            isPinnedTabAvailable: { [weak self] id in self?.items[id] != nil && self?.isPinned(id) == true },
            isTabSelected: { [weak self] id in id == self?.selectedTabID(window: w) },
            isInCurrentSpace: closedInSpace(here),
            removedFavorite: ReopenClosedTab.RemovedFavorite(id: r.id, removedAt: r.removedAt))
        guard decision?.restoration == .favorite(r.id) else { return false }
        lastRemovedFavorite = nil
        let ids = Set(r.items.map(\.id))
        archive.removeAll { ids.contains($0.id) }
        for var it in r.items {
            if it.id == r.id { it.parentID = r.container }
            items[it.id] = it
        }
        if var c = items[r.container] {
            c.insertChild(r.id, at: r.index)
            items[r.container] = c
        }
        if let t = r.selected[w]?[here] { selectTab(t, window: w) } else { touch() }
        return true
    }

    @discardableResult
    func reopenLastClosed(in windowID: UUID? = nil, peek: ReopenClosedTab.ClosedPeek? = nil,
                          restoreArchive: ((UUID) -> Bool)? = nil) -> ReopenClosedTab.Restoration? {
        let w = self.window(windowID).id
        let currentSelected = selectedTabID(window: w)
        // #601, not in Arc: only what was closed in the window's space, which ⇧⌘T then stays in.
        // An archived tab counts by the space it was closed from; a pinned tab or a Peek's tab by
        // the space that lists it now (a shared favorite is in every space on its profile).
        let isInCurrentSpace = closedInSpace(focusedSpaceID(window: w))
        guard let decision = ReopenClosedTab.next(
            closedPinned: closedPinnedTabs,
            closedPeek: peek,
            archived: archive.map { ReopenClosedTab.ArchivedTab(id: $0.id, archivedAt: $0.archivedAt) },
            isPinnedTabAvailable: { [weak self] id in
                guard let self else { return false }
                return items[id] != nil && isPinned(id)
            },
            isTabSelected: { id in id == currentSelected },
            isInCurrentSpace: isInCurrentSpace
        ) else { return nil }

        let previousPinned = closedPinnedTabs
        closedPinnedTabs = decision.remainingPinned

        switch decision.restoration {
        case .pinned(let id, let url, let title, let paneStates):
            // A pane may have been separated and navigated since this split closed.
            let currentPanes = paneTabIDs(for: id)
            for p in paneStates where currentPanes.contains(p.id) {
                if let u = p.url, !u.isEmpty, u != "about:blank" {
                    updateTab(p.id, url: u, title: p.title)
                }
            }
            if let url, !url.isEmpty, url != "about:blank" {
                updateTab(id, url: url, title: title)
            }
            let destination = settings.reopenClosedTabCurrentSpaceOnly ? focusedSpaceID(window: w) : previousPinned.first { $0.id == id }?.sourceSpaceID
            selectTab(id, window: w, in: destination)
        case .archived(let id):
            guard restoreArchive?(id) ?? (restoreArchived(id, window: w) != nil) else { return nil }
        case .peek, .favorite:
            break
        }
        return decision.restoration
    }

    /// Settings ▸ Tabs ▸ "Reopen tabs from this Space only" (#601): whether a closed tab is space
    /// `here`'s, nil with the setting off.
    private func closedInSpace(_ here: UUID) -> ((UUID) -> Bool)? {
        guard settings.reopenClosedTabCurrentSpaceOnly else { return nil }
        let archivedFrom = Dictionary(archive.map { ($0.id, $0.sourceSpaceID) }, uniquingKeysWith: { a, _ in a })
        return { [weak self] id in
            guard let self else { return false }
            if let from = archivedFrom[id] { return from == here }
            return isInSpace(id, here)
        }
    }

    func removeFromArchive(_ id: UUID) {
        archive.removeAll { $0.id == id }
        touch()
    }

    func clearArchive() {
        archive.removeAll()
        touch()
    }

    // MARK: Tab groups (Tidy Tabs)

    /// Spaces whose Today tabs the model is sorting: the divider draws its squiggle meanwhile.
    private(set) var tidyingSpaces: Set<UUID> = []
    /// Per space, Today's tabs already considered by Tidy; an unseen loose tab keeps it offered.
    /// Not saved, like Arc's.
    private(set) var tidiedTabs: [UUID: Set<UUID>] = [:]
    /// What ⌘Z puts back: the last tidy, until a tab closes or a group's header is used.
    @ObservationIgnored private var lastTidy: (spaceID: UUID, todayBefore: [UUID], moved: [(tab: UUID, group: UUID)], date: Date)?

    /// Today's top-level tabs, outside any group: what Tidy sorts.
    func looseTodayTabs(_ sid: UUID) -> [SidebarItem] {
        guard let space = spaces[sid] else { return [] }
        return children(of: space.todayContainerID).filter(\.isTab)
    }

    /// Request priority is separate from visible order: a fitted prefix must not starve unseen tabs.
    func tidyCandidates(_ sid: UUID) -> [SidebarItem] {
        TidyTabs.requestOrder(looseTabs: looseTodayTabs(sid).map(\.id), tidied: tidiedTabs[sid])
            .compactMap { items[$0] }
    }

    func tabGroups(in sid: UUID) -> [SidebarItem] {
        guard let space = spaces[sid] else { return [] }
        return children(of: space.todayContainerID).filter(\.isTabGroup)
    }

    /// Whether the divider offers Tidy now (the Apple Intelligence check is the caller's).
    func canTidy(_ sid: UUID) -> Bool {
        guard let space = spaces[sid], !isIncognito(space: sid) else { return false }
        // Read lazily, only as far as the answer needs (#618): the sidebar asks this on every rebuild.
        let today = space.todayContainerID
        let loose = (items[today]?.children ?? []).lazy.filter { self.items[$0]?.isTab == true }
        return TidyTabs.offers(todayTabs: lazyTabs(under: today), looseTabs: loose, tidied: tidiedTabs[sid])
    }

    /// The tabs under a container, depth first as `tabs(under:)` lists them, read one at a time.
    private func lazyTabs(under id: UUID) -> AnySequence<UUID> {
        AnySequence { () -> AnyIterator<UUID> in
            var stack: [IndexingIterator<[UUID]>] = [(self.items[id]?.children ?? []).makeIterator()]
            return AnyIterator {
                while !stack.isEmpty {
                    guard let next = stack[stack.count - 1].next() else { stack.removeLast(); continue }
                    guard let item = self.items[next] else { continue }
                    if item.isTab { return next }
                    if item.isFolder || item.isSplit { stack.append(item.children.makeIterator()) }
                }
                return nil
            }
        }
    }

    func setTidying(_ sid: UUID, _ on: Bool) {
        if on { tidyingSpaces.insert(sid) } else { tidyingSpaces.remove(sid) }
    }

    /// Sorts `tabIDs` (the loose tabs the model saw, in prompt order) as the plan says: new groups
    /// under the loose tabs left over, tabs joining groups Today already had. A plan that changes
    /// nothing still counts as a run, as Arc's did.
    func applyTidy(_ plan: TidyTabs.Plan, tabIDs: [UUID], in sid: UUID) {
        guard let space = spaces[sid] else { return }
        let today = space.todayContainerID
        if plan.newGroups.isEmpty && plan.joins.isEmpty { markTidied(sid, tabIDs: tabIDs); return }
        let before = items[today]?.children ?? []
        let looseOrder = Dictionary(uniqueKeysWithValues: looseTodayTabs(sid).enumerated().map { ($0.element.id, $0.offset) })
        func ids(_ indices: [Int]) -> [UUID] {
            indices.compactMap { tabIDs.indices.contains($0) ? tabIDs[$0] : nil }
                .filter { looseOrder[$0] != nil }.sorted { looseOrder[$0]! < looseOrder[$1]! }
        }
        var moved: [(tab: UUID, group: UUID)] = []
        // Match captured identities against live Today headers, never against their current indexes.
        for group in tabGroups(in: sid) {
            guard let indices = plan.joins[group.id] else { continue }
            let tabs = ids(indices)
            moveItems(tabs, to: group.id, index: nil)
            moved += tabs.map { ($0, group.id) }
        }
        // Prompt priority can differ from Today order; it must not reorder the resulting rows.
        let proposals = plan.newGroups.map { (name: $0.name, tabs: ids($0.tabs)) }
            .filter { !$0.tabs.isEmpty }
            .sorted { looseOrder[$0.tabs[0]]! < looseOrder[$1.tabs[0]]! }
        var newGroups: [UUID] = []
        for p in proposals {
            let tabs = p.tabs
            var g = SidebarItem.tabGroup(p.name, parent: today)
            g.createdAt = clock.now
            items[g.id] = g
            var t = items[today]!
            t.children.append(g.id)
            items[today] = t
            moveItems(tabs, to: g.id, index: nil)
            newGroups.append(g.id)
            moved += tabs.map { ($0, g.id) }
        }
        if var t = items[today] {
            let rest = t.children.filter { !newGroups.contains($0) }
            t.children = TidyTabs.order(today: rest, isGroup: { self.items[$0]?.isTabGroup == true }, grouped: [], newGroups: newGroups)
            items[today] = t
        }
        lastTidy = moved.isEmpty ? nil : (sid, before, moved, clock.now)
        markTidied(sid, tabIDs: tabIDs)
        touch()
    }

    /// The tabs a run sent stop offering Tidy, whatever came back (Arc hid it even after a run that
    /// grouped nothing); tabs the run had no room for still do.
    func markTidied(_ sid: UUID, tabIDs: [UUID]) {
        guard let space = spaces[sid] else { return }
        let surviving = Set(tabs(under: space.todayContainerID).map(\.id))
        tidiedTabs[sid] = (tidiedTabs[sid] ?? []).union(tabIDs).intersection(surviving)
    }

    private func invalidateTidySpace(_ sid: UUID) {
        tidyTabsSpaceRemoved(sid)
        tidyingSpaces.remove(sid)
        tidiedTabs[sid] = nil
    }

    /// ⌘Z after a tidy: the tabs it moved go back where they were, its new groups go with them.
    func undoTidy(in spaceID: UUID? = nil) -> Bool {
        guard let u = lastTidy, spaceID == nil || spaceID == u.spaceID,
              let space = spaces[u.spaceID] else { return false }
        lastTidy = nil
        let today = space.todayContainerID
        for (tab, group) in u.moved where items[tab]?.parentID == group && items[group]?.parentID == today {
            moveItem(tab, to: today, index: nil)
        }
        if var t = items[today] {
            let remaining = Set(t.children)
            let original = Set(u.todayBefore)
            t.children = t.children.filter { !original.contains($0) } + u.todayBefore.filter(remaining.contains)
            items[today] = t
        }
        tidiedTabs[u.spaceID] = nil
        touch()
        return true
    }

    /// Arc's "Remove header": the tabs stay where they are, loose.
    func removeGroupHeader(_ id: UUID) {
        guard let g = items[id], g.isTabGroup, let p = g.parentID, let at = items[p]?.children.firstIndex(of: id) else { return }
        lastTidy = nil
        moveItems(g.children, to: p, index: at)
        touch()
    }

    /// Arc's "Create Folder" on a group header: an open folder of that name leads the space's
    /// pinned tabs, holding the group's tabs (pinned now); the group goes.
    @discardableResult
    func folderFromGroup(_ id: UUID) -> SidebarItem? {
        guard let g = items[id], g.isTabGroup, let sid = spaceID(ofItem: id), let space = spaces[sid] else { return nil }
        lastTidy = nil
        let f = createFolder(named: g.title ?? "Folder", in: space.pinnedContainerID, index: 0)
        moveItems(g.children, to: f.id, index: nil)
        touch()
        return items[f.id]
    }

    /// A group whose last tab closed or moved out goes too (Arc never shows an empty header).
    private func pruneEmptyGroups() {
        for space in spaces.values {
            guard var t = items[space.todayContainerID] else { continue }
            let empty = t.children.filter { items[$0].map { $0.isTabGroup && $0.children.isEmpty } ?? false }
            guard !empty.isEmpty else { continue }
            t.children.removeAll { empty.contains($0) }
            items[t.id] = t
            for g in empty { items[g] = nil }
        }
    }

    /// Arc's Today tab menu "Archive Tabs Below": every Today row under this one (splits and
    /// groups with all their tabs). Pinned and favorite tabs don't offer it.
    func archiveTabsBelow(_ id: UUID, window: UUID? = nil) {
        guard let (rows, i) = todayRows(around: id) else { return }
        archiveRows(rows[(i + 1)...], window: window)
    }

    /// Arc 1.173.1's ⌥ row under Archive Tabs Below: every Today row over this one (#600).
    func archiveTabsAbove(_ id: UUID, window: UUID? = nil) {
        guard let (rows, i) = todayRows(around: id) else { return }
        archiveRows(rows[..<i], window: window)
    }

    /// Arc 1.173.1's ⌥ row under Archive Tab: every Today row but this one (#600).
    func archiveOtherTabs(_ id: UUID, window: UUID? = nil) {
        guard let (rows, i) = todayRows(around: id) else { return }
        archiveRows(rows[..<i] + rows[(i + 1)...], window: window)
    }

    /// Whether Archive Tabs Above / Below have rows to archive (Arc dims the row otherwise).
    func hasTodayTabs(above id: UUID) -> Bool { todayRows(around: id).map { $0.index > 0 } ?? false }
    func hasTodayTabs(below id: UUID) -> Bool { todayRows(around: id).map { $0.index < $0.rows.count - 1 } ?? false }

    /// The Today rows and the index of `id`'s row, for a Today tab (or a split in Today); nil otherwise.
    private func todayRows(around id: UUID) -> (rows: [UUID], index: Int)? {
        let row = splitContaining(id)?.id ?? id
        guard let parent = items[row]?.parentID, let sid = spaceID(ofItem: row), spaces[sid]?.todayContainerID == parent,
              let rows = items[parent]?.children, let i = rows.firstIndex(of: row) else { return nil }
        return (rows, i)
    }

    private func archiveRows<C: Collection>(_ rows: C, window: UUID?) where C.Element == UUID {
        archiveTabs(Array(rows).flatMap { row -> [UUID] in
            guard let r = items[row] else { return [] }
            return (r.isTab ? [r] : tabs(under: row)).map(\.id)
        }, reason: .manual, window: window)
    }

    /// Arc's Clear on Today (`TodayClear`): the tab each window has on screen in this space and
    /// the tabs in `playing` (the speaker's audible set) stay, with the split or group they're in.
    func clearToday(_ sid: UUID? = nil, playing: Set<UUID>, window: UUID? = nil) {
        let space = sid ?? focusedSpaceID(window: window)
        archiveTabs(todayClearing(space, playing: playing), reason: .clear, window: window)
    }

    /// Whether Clear on Today would archive anything now: the Tabs menu dims Clear Today when not
    /// (#622). It reads Today's rows one at a time and stops at the first Clear would take.
    func todayHasClearable(_ sid: UUID? = nil, playing: Set<UUID>) -> Bool {
        guard let space = spaces[sid ?? focusedSpaceID] else { return false }
        let selected = Set(prefs.windows.compactMap { $0.selectedTabPerSpace[space.id] })
        let rows = (items[space.todayContainerID]?.children ?? []).lazy.compactMap { self.items[$0] }.map { r in
            TodayClear.Row(id: r.id, tabs: r.isTab ? [r.id] : self.tabs(under: r.id).map(\.id))
        }
        return TodayClear.archivesAny(rows, selected: selected, playing: playing)
    }

    /// The tabs Clear on Today would archive now.
    func todayClearing(_ sid: UUID? = nil, playing: Set<UUID>) -> [UUID] {
        guard let space = spaces[sid ?? focusedSpaceID] else { return [] }
        let selected = Set(prefs.windows.compactMap { $0.selectedTabPerSpace[space.id] })
        let rows = children(of: space.todayContainerID).map { r in
            TodayClear.Row(id: r.id, tabs: r.isTab ? [r.id] : tabs(under: r.id).map(\.id))
        }
        return TodayClear.archived(rows, selected: selected, playing: playing)
    }

    /// Today tabs idle longer than their space's profile's timer are archived (Arc:
    /// ArchiveState+AutoArchive, autoArchiveTimeThreshold; per profile, #693). Returns how many went to the
    /// Archive, for Arc's "Auto archived N tabs" toast (AutoArchiveNotice): an empty or incognito tab leaves no
    /// entry there, so it isn't counted.
    @discardableResult
    func runAutoArchive() -> Int {
        var count = 0
        for space in orderedSpaces {
            let selections = prefs.windows.compactMap { $0.selectedTabPerSpace[space.id] }
            let selected = Set(selections.flatMap { paneTabIDs(for: $0) })
            let today = tabs(under: space.todayContainerID).map { AutoArchive.Tab(id: $0.id, lastActive: $0.tab?.timeLastActiveAt ?? $0.createdAt) }
            let due = AutoArchive.due(today, selected: selected, choice: settings.autoArchive(profileID: space.profileID), now: clock.now)
            if !isIncognito(space: space.id) { count += due.filter { items[$0]?.isEmptyTab == false }.count }
            archiveTabs(due, reason: .auto)
        }
        return count
    }

    /// A tab's "Archive tabs after", by its space's profile: a tab in the sidebar, or one in the Archive by the space it
    /// came from (SyncAutoArchive).
    func autoArchiveChoice(forTab id: UUID) -> AutoArchiveChoice {
        let sid = spaceID(ofItem: id) ?? archive.first { $0.id == id }?.sourceSpaceID
        return settings.autoArchive(profileID: sid.flatMap { spaces[$0]?.profileID })
    }

    /// The pass's archives, id → when, for the sync bundle (SyncAutoArchive.listed).
    var autoArchivedTabs: [(id: UUID, at: Date)] {
        archive.filter { $0.reason == .auto }.map { (id: $0.id, at: $0.archivedAt) }
    }

    /// Tabs the archive pass took that sync brought back to the sidebar leave the Archive (SyncAutoArchive).
    func forgetAutoArchived(_ ids: Set<UUID>) {
        guard !ids.isEmpty, archive.contains(where: { $0.reason == .auto && ids.contains($0.id) }) else { return }
        archive.removeAll { $0.reason == .auto && ids.contains($0.id) }
        touch()
    }

    // MARK: Spaces

    @discardableResult
    func createSpace(title: String, emoji: String, symbol: String? = nil, iconImage: Data? = nil, theme: SpaceTheme? = nil,
                     profileID: UUID? = nil, focus: Bool = true, importedArcSpaceID: String? = nil) -> Space {
        let t = theme ?? SpaceTheme.presets[spaceOrder.count % SpaceTheme.presets.count]
        let id = UUID()
        var space = Space(id: id, title: title, emoji: emoji, theme: t, favoritesContainerID: UUID(),
                          pinnedContainerID: UUID(), todayContainerID: UUID(), createdAt: clock.now,
                          profileID: profileID, symbol: symbol, iconImage: iconImage)
        space.importedArcSpaceID = importedArcSpaceID
        insertEmptySpace(space, at: spaceOrder.count)
        if focus, !isStandalone(window: nil) { updateWindow(nil) { $0.focusedSpaceID = id } }
        touch()
        return spaces[id] ?? space
    }

    private func insertEmptySpace(_ space: Space, at index: Int) {
        let id = space.id
        items[space.favoritesContainerID] = .container(.favorites(spaceID: id), id: space.favoritesContainerID)
        items[space.pinnedContainerID] = .container(.pinned(spaceID: id), id: space.pinnedContainerID)
        items[space.todayContainerID] = .container(.today(spaceID: id), id: space.todayContainerID)
        spaces[id] = space
        spaceOrder.insert(id, at: max(0, min(index, spaceOrder.count)))
        if settings.sharedFavorites { shareFavorites() }
    }

    func updateSpace(_ space: Space, committingTheme: Bool = false) {
        guard let previous = spaces[space.id] else { return }
        defer {
            if previous.profileID != space.profileID {
                NotificationCenter.default.post(name: AskOnPage.profileChangedNotification, object: self, userInfo: ["spaceID": space.id])
            }
        }
        if committingTheme || previous.theme != space.theme { storedThemes[space.id] = nil }
        spaces[space.id] = space
        touch()
    }

    /// A theme editor's change: drawn at once wherever the space shows, not written (Arc writes
    /// StorableSidebar.json when the editor commits). `endThemePreview` keeps or drops it.
    func previewTheme(_ theme: SpaceTheme, forSpace id: UUID) {
        guard var s = spaces[id] else { return }
        if storedThemes[id] == nil { storedThemes[id] = s.theme }
        s.theme = theme
        spaces[id] = s
    }

    /// The editor closed: `keep` writes the previewed theme, otherwise the stored one comes back.
    func endThemePreview(forSpace id: UUID, keep: Bool) {
        guard let stored = storedThemes.removeValue(forKey: id), var s = spaces[id] else { return }
        if keep {
            if s.theme != stored { touch() }
        } else if s.theme != stored {
            s.theme = stored
            spaces[id] = s
        }
    }

    func deleteSpace(_ id: UUID) {
        guard spaceOrder.count > 1, spaceOrder.contains(id), let space = spaces[id] else { return }
        invalidateTidySpace(id)
        if settings.linkRoutes.contains(where: { $0.destination.targets(space: id) }) {
            settings.linkRoutes.removeAll { $0.destination.targets(space: id) }
        }
        if settings.defaultLinkDestination.targets(space: id) { settings.defaultLinkDestination = .mostRecentSpace }
        // Keep the last visible name for older archive records and Spaces renamed since closure.
        for i in archive.indices where archive[i].sourceSpaceID == id && archive[i].sourceSpaceTitle != space.title {
            archive[i].sourceSpaceTitle = space.title
        }
        // A profile's favorites stay with the profile (Arc).
        let shared = isProfileList(space.favoritesContainerID)
        let favorites = shared ? [] : [space.favoritesContainerID]
        archiveTabs((favorites + [space.pinnedContainerID, space.todayContainerID]).flatMap { tabs(under: $0) }.map(\.id),
                    reason: .spaceDeleted)
        for c in (favorites + [space.pinnedContainerID]).flatMap({ children(of: $0) }) where c.isFolder { deleteFolder(c.id) }
        for c in favorites { items[c] = nil }
        items[space.pinnedContainerID] = nil
        items[space.todayContainerID] = nil
        spaces[id] = nil
        storedThemes[id] = nil
        spaceOrder.removeAll { $0 == id }
        var windows = prefs.windows
        for i in windows.indices {
            windows[i].selectedTabPerSpace[id] = nil
            windows[i].collapsedPinnedSpaces?.remove(id)
            if windows[i].focusedSpaceID == id { windows[i].focusedSpaceID = spaceOrder.first }
        }
        prefs.windows = windows
        touch()
    }

    /// Arc's "Export “<space>” into Folder": the space's favorites, pinned and Today items go into
    /// a folder named after it at the top of the target's pinned list, then the space is deleted
    /// (Arc logs it as "Space turned into folder"). Live folders fill themselves, so they go with it.
    @discardableResult
    func exportSpace(_ id: UUID, intoFolderIn target: UUID) -> SidebarItem? {
        // Incognito tabs never move into a saved space, nor out of their window (#413).
        guard id != target, !isIncognito(space: id), !isIncognito(space: target), let space = spaces[id], let dest = spaces[target],
              spaceOrder.count > 1 else { return nil }
        let sourceSelections = prefs.windows.filter { $0.focusedSpaceID == id }
        let folder = createFolder(named: space.title, in: dest.pinnedContainerID, index: 0)
        let moving = ((isProfileList(space.favoritesContainerID) ? [] : [space.favoritesContainerID]) + [space.pinnedContainerID, space.todayContainerID])
            .flatMap { children(of: $0) }
            .filter { !$0.isLiveFolder }
        for item in moving {
            // Today group headers cannot move into a folder. Keep their names and pages together.
            let row = item.isTabGroup ? folderFromGroup(item.id) : item
            if let row { moveItem(row.id, to: folder.id, index: nil) }
        }
        var windows = prefs.windows
        for session in sourceSelections {
            guard let i = windows.firstIndex(where: { $0.id == session.id }) else { continue }
            windows[i].focusedSpaceID = target
            if let tab = session.selectedTabPerSpace[id], isInSpace(tab, target) {
                windows[i].selectedTabPerSpace[target] = tab
                windows[i].peek(tab: tab, in: folderChain(of: tab))
            }
        }
        prefs.windows = windows
        deleteSpace(id)
        return items[folder.id]
    }

    // MARK: Profiles

    /// Temporary snapshots at actual profile/tree mutations, not a store-wide owner registry.
    private struct AskProfileOwnership: Equatable {
        let profileID: UUID?
        let path: String?
        let incognito: Bool
    }

    private func askProfileOwnership(of id: UUID) -> AskProfileOwnership? {
        guard items[id]?.isTab == true else { return nil }
        return AskProfileOwnership(profileID: profileID(item: id), path: profilePath(item: id), incognito: isIncognito(item: id))
    }

    private func askProfileOwnership(of ids: [UUID]) -> [UUID: AskProfileOwnership] {
        var result: [UUID: AskProfileOwnership] = [:]
        for id in Set(ids) { if let ownership = askProfileOwnership(of: id) { result[id] = ownership } }
        return result
    }

    private func notifyAskProfileChanges(_ previous: [UUID: AskProfileOwnership], spaces: Set<UUID> = []) {
        let tabs = Set(previous.keys.filter { previous[$0] != askProfileOwnership(of: $0) })
        guard !tabs.isEmpty || !spaces.isEmpty else { return }
        NotificationCenter.default.post(name: AskOnPage.profileChangedNotification, object: self,
                                        userInfo: ["tabIDs": tabs, "spaceIDs": spaces])
    }

    func profile(_ id: UUID?) -> BrowserProfile? { id.flatMap { p in profiles.first { $0.id == p } } }
    func spaces(usingProfile id: UUID?) -> [Space] { orderedSpaces.filter { $0.profileID == id } }

    /// The Chromium folder a tab's pages load in: its space's profile, or nil for the
    /// Default profile. An incognito tab's pages load in that profile's off-the-record one (#620).
    func profilePath(item id: UUID) -> String? {
        if let l = profileList(ofItem: id) {
            return profile(l.profileID).map { AppPaths.chromiumCache.appendingPathComponent($0.directoryName, isDirectory: true).path }
        }
        return spaceID(ofItem: id).flatMap { profilePath(space: $0) }
    }

    /// A shared favorite loads in its list's profile (#154): a space that changed profile with
    /// one open keeps showing it, in the profile it was opened in (Arc).
    func profileList(ofItem id: UUID) -> ProfileFavorites? {
        guard let root = rootContainerItem(of: id)?.id else { return nil }
        return profileFavorites.first { $0.containerID == root }
    }

    func profilePath(space sid: UUID) -> String? {
        profilePath(profile: spaces[sid]?.profileID)
    }

    /// A profile's Chromium folder, nil for Default (and for a profile that is gone).
    func profilePath(profile id: UUID?) -> String? {
        profile(id).map { AppPaths.chromiumCache.appendingPathComponent($0.directoryName, isDirectory: true).path }
    }

    /// The profile a page loads in, from its browser's folder (nil = Default).
    func profileID(path: String?) -> UUID? {
        guard let path else { return nil }
        return profiles.first { profilePath(profile: $0.id) == path }?.id
    }

    /// The profile a tab's pages load in: its shared-favorites list's, else its space's.
    func profileID(item id: UUID) -> UUID? {
        if let l = profileList(ofItem: id) { return profile(l.profileID)?.id }
        return spaceID(ofItem: id).flatMap(profileID(space:))
    }

    /// The profile a space's pages load in (nil = Default). An incognito space's is the profile whose
    /// off-the-record one it uses (#620).
    func profileID(space id: UUID) -> UUID? {
        profile(spaces[id]?.profileID)?.id
    }

    /// The Chromium profile folder ("Default" or "Profile <id>") a space's pages load in; an
    /// incognito space's is the one whose off-the-record profile it uses (#620).
    func profileDirectoryName(space id: UUID) -> String {
        guard let p = profile(spaces[id]?.profileID) else { return "Default" }
        return p.directoryName
    }

    func profileDirectoryName(item id: UUID) -> String {
        if let l = profileList(ofItem: id) { return profile(l.profileID)?.directoryName ?? "Default" }
        return spaceID(ofItem: id).map { profileDirectoryName(space: $0) } ?? "Default"
    }

    @discardableResult
    func matchingImportedProfile(browser: String, folder: String, name: String, excluding claimed: Set<String> = []) -> BrowserProfile? {
        profiles.first { $0.importedFolders?[browser] == folder }
            ?? profiles.first { $0.name == name && $0.importedFolders?[browser] == nil && !claimed.contains($0.directoryName) }
    }

    func importedProfile(browser: String, folder: String, name: String) -> BrowserProfile {
        let match = matchingImportedProfile(browser: browser, folder: folder, name: name)
        if let match, match.importedFolders?[browser] == folder { return match }
        let existing = match.flatMap { profile in profiles.firstIndex { $0.id == profile.id } }
        if existing == nil { _ = createProfile(name: name) }
        let index = existing ?? (profiles.count - 1)
        var folders = profiles[index].importedFolders ?? [:]
        folders[browser] = folder
        profiles[index].importedFolders = folders
        return profiles[index]
    }

    func createProfile(name: String) -> BrowserProfile {
        let p = BrowserProfile(id: UUID(), name: name)
        profiles.append(p)
        touch()
        return p
    }

    /// Renames profile `id`, Default (nil) too, as Arc does (#666). A name of only spaces does nothing.
    func renameProfile(_ id: UUID?, to typed: String) {
        guard let name = ProfileNames.cleaned(typed) else { return }
        if let id {
            guard let i = profiles.firstIndex(where: { $0.id == id }), profiles[i].name != name else { return }
            profiles[i].name = name
        } else {
            let stored = ProfileNames.stored(defaultProfileName: name)
            guard stored != defaultProfileName else { return }
            defaultProfileName = stored
        }
        touch()
        onProfileNamesChanged()
    }

    /// The name shown for profile `id` (nil: Default, "Default" until renamed, #666).
    func profileName(_ id: UUID?) -> String {
        ProfileNames.name(of: id, profiles: profiles, defaultProfileName: defaultProfileName)
    }

    /// Run after a profile is named or renamed: the app tells Chromium (ChromiumProfileNames).
    @ObservationIgnored var onProfileNamesChanged: () -> Void = {}

    /// Pages already open in the space load again in the new profile (BrowserManager). An
    /// incognito space takes none: its pages load off the record whatever it names (#413).
    func setProfile(_ profileID: UUID?, forSpace id: UUID) {
        guard var s = spaces[id], !isIncognito(space: id), s.profileID != profileID, profileID == nil || profile(profileID) != nil else { return }
        let previousProfiles = Dictionary(uniqueKeysWithValues: liveFolders.map { ($0.id, profileDirectoryName(item: $0.id)) })
        // Arc: favorites belong to the profile. The space shows its new profile's list and takes
        // nothing along; the old list stays with the old profile, shown or not. A favorite open in
        // the space stays open, in its own profile, though its tile is gone (Arc 1.171).
        if isProfileList(s.favoritesContainerID) { s.favoritesContainerID = profileList(profileID) }
        s.profileID = profileID
        spaces[id] = s
        NotificationCenter.default.post(name: AskOnPage.profileChangedNotification, object: self, userInfo: ["spaceID": id])
        for (folder, profile) in previousProfiles where profileDirectoryName(item: folder) != profile {
            invalidateLiveFolder(folder)
        }
        touch()
    }

    /// The space's own search engine by Chromium keyword (GitHub #306); nil searches the default.
    func setSearchEngine(_ keyword: String?, forSpace id: UUID) {
        let keyword = keyword?.isEmpty == true ? nil : keyword
        guard var s = spaces[id], s.searchEngine != keyword else { return }
        s.searchEngine = keyword
        spaces[id] = s
        touch()
    }

    /// Arc: only profiles no space uses can be deleted. Chromium may still hold the
    /// folder open, so it goes at the next launch (ProfileCleanup).
    func deleteProfile(_ id: UUID) {
        guard let p = profile(id), spaces.values.allSatisfy({ $0.profileID != id }) else { return }
        let previousAskProfiles = askProfileOwnership(of: profileFavorites.filter { $0.profileID == id }
            .flatMap { tabs(under: $0.containerID).map(\.id) })
        defer { notifyAskProfileChanges(previousAskProfiles) }
        profiles.removeAll { $0.id == id }
        for i in prefs.windows.indices where prefs.windows[i].dismissedFavoritesProfiles?.contains(id.uuidString) == true {
            prefs.windows[i].dismissedFavoritesProfiles?.remove(id.uuidString)
        }
        rankings.dataByProfile.removeValue(forKey: CommandBarProfileScope.key(id))
        rankingFile.save(rankings)
        // Its favorites go with it.
        for l in profileFavorites where l.profileID == id {
            func drop(_ id: UUID) {
                for c in items[id]?.children ?? [] { drop(c) }
                items[id] = nil
            }
            drop(l.containerID)
        }
        profileFavorites.removeAll { $0.profileID == id }
        settings.pendingSuggestionOptOuts?.remove(id.uuidString)
        settings.chatGPTSearches[DownloadLocation.key(profileID: id)] = nil
        settings.downloadLocations[DownloadLocation.key(profileID: id)] = nil
        settings.setNewDocumentApp(nil, profileID: id)
        ProfileCleanup.schedule(p.directoryName)
        touch()
    }

    func moveSpace(_ id: UUID, to index: Int) {
        guard let from = spaceOrder.firstIndex(of: id) else { return }
        spaceOrder.remove(at: from)
        spaceOrder.insert(id, at: min(max(0, index), spaceOrder.count))
        touch()
    }

    /// Two windows can have the same tab open; its page shows in the one in use
    /// (MainWindowController.refresh).
    func focusSpace(_ id: UUID, window: UUID? = nil) {
        let w = self.window(window).id
        guard spaces[id] != nil, id != focusedSpaceID(window: w), !isStandalone(window: w), !isStandalone(space: id) else { return }
        let previous = selectedTabID(window: w)
        updateWindow(w) { $0.focusedSpaceID = id }
        if let shown = selectedTabID(window: w), shown != previous {
            noteShown(shown, window: w)
            sidebarFile.save(document, delay: 2)
        }
        revision &+= 1
    }

    func focusSpace(offset: Int, window: UUID? = nil) {
        guard let idx = spaceOrder.firstIndex(of: focusedSpaceID(window: window)), spaceOrder.count > 1 else { return }
        let n = spaceOrder.count
        focusSpace(spaceOrder[((idx + offset) % n + n) % n], window: window)
    }

    // MARK: History and ranking signals

    /// A page loaded in `profile` (nil = Default): the command bar suggests it in that profile's spaces (#609).
    func recordVisit(url: String, title: String, profile: UUID?) {
        guard url.hasPrefix("http") else { return }
        var e = history[url] ?? HistoryEntry(url: url, title: title, lastVisit: clock.now, visitCount: 0)
        e.record(in: profile, at: clock.now, visitTitle: title)
        history[url] = e
        if history.count > 5000 {
            let drop = history.values.sorted { $0.lastVisit < $1.lastVisit }.prefix(history.count - 5000)
            for d in drop { history[d.url] = nil }
        }
        historyFile.save(Array(history.values), delay: 5)
    }

    /// History saved before #609 has no profiles, so every profile's bar suggested it: the profiles'
    /// own Chromium histories say whose each page was (CommandBarProfileScope.attributing, #729). Once,
    /// off the main thread, at launch; nothing changes if a profile's History can't be read.
    func attributeHistoryProfiles(chromium root: URL = AppPaths.chromiumCache, done: (@MainActor () -> Void)? = nil) {
        let old = history.filter { _, entry in
            entry.profiles == nil || ((entry.profiles?.count ?? 0) > 1 && entry.profileVisits == nil)
        }
        guard !old.isEmpty else { done?(); return }
        let folders = [(CommandBarProfileScope.key(nil), "Default")]
            + profiles.map { (CommandBarProfileScope.key($0.id), $0.directoryName) }
        DispatchQueue.global(qos: .utility).async {
            let recovered = Self.recoverHistoryProfiles(old, root: root, folders: folders)
            DispatchQueue.main.async { [weak self] in
                if let self {
                    // A visit or deletion during the read takes precedence over the snapshot.
                    for e in recovered where self.history[e.url] == old[e.url] { self.history[e.url] = e }
                    if !recovered.isEmpty { self.historyFile.save(Array(self.history.values), delay: 5) }
                }
                done?()
            }
        }
    }

    /// Recover only the legacy addresses this install still lists. Chromium's last_visit_time is
    /// microseconds since 1601. Older URL-only fixtures can establish membership without counts.
    nonisolated private static func recoverHistoryProfiles(_ old: [String: HistoryEntry], root: URL,
            folders: [(key: String, folder: String)]) -> [HistoryEntry] {
        var ownership: [String: Set<String>] = [:]
        var visits: [String: [String: HistoryEntry.ProfileVisits]] = [:]
        let urls = Array(old.keys)
        for (key, folder) in folders {
            ownership[key] = []
            let file = root.appendingPathComponent(folder, isDirectory: true).appendingPathComponent("History")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            guard let db = SQLiteSnapshot(copying: file) else { return [] }
            let columns = db.columns(of: "urls")
            guard columns.contains("url") else { return [] }
            let details = ["title", "visit_count", "typed_count", "last_visit_time"]
            let fields = details.allSatisfy(columns.contains) ? "url, " + details.joined(separator: ", ") : "url"
            for offset in stride(from: 0, to: urls.count, by: 300) {
                let chunk = Array(urls[offset..<min(offset + 300, urls.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
                for row in db.rows("SELECT \(fields) FROM urls WHERE url IN (\(placeholders))", strings: chunk) {
                    guard let url = row["url"] as? String else { continue }
                    ownership[key, default: []].insert(url)
                    if let time = row["last_visit_time"] as? Int64, let count = row["visit_count"] as? Int64,
                       let typed = row["typed_count"] as? Int64 {
                        visits[url, default: [:]][key] = .init(title: row["title"] as? String ?? "",
                            lastVisit: Date(timeIntervalSince1970: Double(time) / 1_000_000 - 11_644_473_600),
                            visitCount: Int(count), typedCount: Int(typed))
                    }
                }
            }
        }
        var entries = old
        for entry in CommandBarProfileScope.attributing(Array(old.values), chromiumURLs: ownership) { entries[entry.url] = entry }
        return entries.values.compactMap { entry in
            var recovered = entry
            if let profiles = entry.profiles, profiles.count > 1 {
                recovered.profileVisits = (visits[entry.url] ?? [:]).filter { profiles.contains($0.key) }
            }
            return recovered == old[entry.url] ? nil : recovered
        }
    }

    /// An address entered in the command bar in `profile` (typed, or an Open URL or visited-page row picked;
    /// not a search): counted on its page, as Chromium's typed_count, so ⌘T completes the site's name to it
    /// (TypedCompletion, #667). A page not visited yet gets its entry now; its visit comes as it loads.
    func recordTyped(url: String, profile: UUID?, window id: UUID? = nil) {
        guard url.hasPrefix("http"), !window(id).isIncognito else { return }
        let key = TypedCompletion.key(url)
        var e = history[key] ?? HistoryEntry(url: key, title: "", lastVisit: clock.now, visitCount: 0)
        e.record(in: profile, at: clock.now, visitTitle: nil)
        history[key] = e
        historyFile.save(Array(history.values), delay: 5)
    }

    func recordQuerySelection(query: String, target: String, profile: UUID?, window id: UUID?) {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !target.isEmpty, !window(id).isIncognito else { return }
        rankings[profile].recordSelection(q, target: target, at: clock.now)
        rankingFile.save(rankings)
    }

    /// Chrome's Delete browsing data deleted history: the command bar forgets it too, and the
    /// archive (Cra's History) drops the tabs closed in that time.
    func clearHistory(_ range: BrowsingDataClear.Range, profile: UUID?) {
        let key = CommandBarProfileScope.key(profile)
        var removedURLs = Set<String>()
        for (url, entry) in history {
            guard let scoped = entry.scoped(to: profile), range.contains(scoped.lastVisit) else { continue }
            history[url] = entry.removingVisits(in: profile)
            removedURLs.insert(url)
        }
        let onlyProfile = profiles.isEmpty && profile == nil
        rankings[profile].clearSelections(range, removedURLs: removedURLs)
        archive.removeAll { entry in
            guard range.contains(entry.archivedAt) else { return false }
            let owner = entry.sourceProfileKey ?? entry.sourceSpaceID.flatMap { self.spaces[$0] }.map { CommandBarProfileScope.key($0.profileID) }
            return owner == key || (owner == nil && onlyProfile)
        }
        historyFile.saveNow(Array(history.values))
        rankingFile.saveNow(rankings)
        archiveFile.saveNow(archive)
        touch()
        CraLog.note("history cleared (\(range == .allTime ? "all time" : "a time range"))")
    }

    /// Arc's Delete Suggestion in the command bar (#779): the page leaves `profile`'s history.json entry and the
    /// picks learned for it (CraCore SuggestionDeletion). The bar deletes it from the profile's Chromium history too.
    func deleteHistoryPage(_ url: String, profile: UUID?) {
        (history, rankings[profile]) = SuggestionDeletion.deleting(url, profile: profile, history: history, ranking: rankings[profile])
        historyFile.saveNow(Array(history.values))
        rankingFile.saveNow(rankings)
        touch()
    }

    func recordCommandUse(_ id: String, profile: UUID?, window: UUID?) {
        guard !self.window(window).isIncognito else { return }
        rankings[profile].recordCommandUse(id, at: clock.now)
        rankingFile.save(rankings)
    }
}
