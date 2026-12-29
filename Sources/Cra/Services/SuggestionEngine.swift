import CraEngine
import Foundation

enum SuggestionKind: Equatable {
    case switchToTab(UUID)
    case archived(UUID)
    case history
    case navigate
    case search
    case askChatGPT
    case topDomain
    case command(String)
    case switchSpace(UUID)
    case moveToSpace(UUID)
    case revealFolder(UUID)
    case moveToFolder(UUID)
}

struct Suggestion: Identifiable, Equatable {
    let id: String
    let kind: SuggestionKind
    let title: String
    var subtitle: String
    let url: String?
    var faviconKey: String?
    let symbol: String?
    let trailing: String?
    var score: Double
    var spaceID: UUID? = nil
    var destinationName: String? = nil
    var actionUsageID: String? {
        switch kind {
        case .command(let command): return command
        case .switchSpace, .moveToSpace, .moveToFolder, .revealFolder: return id
        default: return nil
        }
    }
    /// Matched only as scattered letters ("pota" in "grænselandsPOrTAl"): listed after the
    /// search engine's suggestions, which Arc shows instead of such matches.
    var loose = false
    /// A search engine's suggestion that is an address (a `.history` row the user may never have visited).
    var fromSearchEngine = false
    /// A space's row: the space's name, drawn in a pill after "Focus on" with its icon, as Arc does.
    var pillName: String? = nil
    /// This row uses a newer Chromium title than the one used to index its deduplication keys.
    var updatedHistoryTitle = false
    /// A Max prompt belongs to the authenticated web session of the profile that submitted it.
    var keepsSearchProfile = false
    /// A site the user may never have been to, whose icon is not asked for (SiteIconQueue): anything but
    /// one of the user's tabs, archived tabs or visited pages.
    var isPresetSite: Bool {
        switch kind {
        case .switchToTab, .archived: return false
        case .history: return fromSearchEngine
        default: return true
        }
    }
    var tabID: UUID? {
        if case .switchToTab(let id) = kind { return id }
        return nil
    }
    var isPage: Bool {
        switch kind {
        case .switchToTab, .archived, .history, .navigate, .topDomain: return true
        default: return false
        }
    }
}

struct SuggestionResult {
    var items: [Suggestion] = []
    /// Host (or more) to complete the typed text to, e.g. "github.com".
    var inlineCompletion: String?
    /// The row that supplies `inlineCompletion` (listed first): a held list keeps the completion only while that
    /// row is listed (CraCore CommandBarRelist.completion).
    var completionRowID: String?
    /// What Tab scopes the bar to ("Search YouTube  Tab", "Search Tabs  Tab").
    var scopeAcceptsSpace = false
    var scope: CommandBarScope?
    var query: String = ""
}

/// What makes ⌘T feel like Arc: open tabs, archived tabs, history, the
/// typed URL or search, popular domains and commands, ranked with
/// recency/frequency/learned signals (Arc: CommandBarRanking*).
@MainActor
final class SuggestionEngine {
    unowned let store: SidebarStore
    unowned let bindings: KeyBindingRegistry
    let ownerWindowID: UUID?
    /// A Little Arc or Peek has a page to move even though it has no selected sidebar tab.
    var canPromotePage = false
    private var exclusions: CommandBarExclusions { CommandBarExclusions(sites: store.settings.commandBarExcludedSites) }
    private let remote = SearchSuggestions()
    /// The profile's whole Chromium history, beyond history.json's newest 5,000 pages (#730).
    private let chromium = ChromiumHistory()
    /// Arc's command bar always shows five rows; search suggestions make up what the
    /// tabs, history and commands don't fill, so the bar keeps its height while you type.
    /// More rows than that scroll behind them (CraCore CommandBarRowWindow, #805).
    static let maxRows = CommandBarRowWindow.visibleRows
    /// "Open in Safari's Engine" or "Open in Chromium" for the page in front, nil for no such command
    /// (#1203; MainWindowController.safariEngineCommandTitle).
    var safariEngineCommand: () -> String? = { nil }
    /// The extensions of the browser window's page in front, as Arc's "Extension: <name>" rows (ExtensionCommand, #1580).
    var extensionCommands: () -> [ExtensionCommand.Item] = { [] }

    init(store: SidebarStore, bindings: KeyBindingRegistry, ownerWindowID: UUID? = nil) {
        self.ownerWindowID = ownerWindowID
        self.store = store
        self.bindings = bindings
    }

    // MARK: Entry

    /// `spaceShown` is the space the bar's window shows, which "Switch to" leaves out: a Little
    /// Window's own target (#316); nil, the focused space.
    func suggestions(for rawQuery: String, mode: CommandBarMode, currentTabID: UUID?, spaceShown: UUID? = nil, folderSpace: UUID? = nil) -> SuggestionResult {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        // A typed chrome:// finds Chromium's pages, which show as cra:// (#944).
        let q = ChromePageAddress.query(query.lowercased())
        var result = SuggestionResult(query: query)
        barProfile = profile(spaceShown: spaceShown)
        if q.isEmpty {
            result.items = recentSuggestions(excluding: currentTabID)
            // Tab on the empty field lists the actions (Arc's typeTravel), with no hint at the end of it.
            result.scope = .actions
            return result
        }

        var items: [Suggestion] = []
        let literal = typedRows(query: query)
        let typed = literal.primary
        // One clock reading for the keystroke, not two per matching row (#617).
        now = Date()
        items.append(contentsOf: tabSuggestions(q, excluding: currentTabID))
        // Incognito: the window's own tabs, search and commands; nothing from the normal profile.
        if !incognito {
            items.append(contentsOf: archiveSuggestions(q))
            items.append(contentsOf: historySuggestions(q, openURLs: searchIndex.openURLs))
            items.append(contentsOf: topDomainSuggestions(q))
        }
        items.append(contentsOf: commandSuggestions(q, currentTabID: currentTabID, spaceShown: spaceShown))

        // Learned: the user picked this URL for this query before.
        if !incognito, let learned = store.ranking(for: barProfile).queriesToSelected[q] {
            for i in items.indices where items[i].url == learned || items[i].id == learned { items[i].score += 150 }
        }

        let excluded = exclusions
        items.removeAll { excluded.excludesSite($0.url) }
        items = dedupe(items)
        // Stable: equal scores keep their order (tabs, archive, history, domains, then commands
        // in menu order), so "clear" lists Clear Cache before Clear Cookies, as Arc does.
        // Sorted as indices, then the rows taken in that order once: sorting thousands of Suggestion values moved
        // each many times (#617). The same stable order.
        let order = items.indices.sorted { a, b in items[a].score != items[b].score ? items[a].score > items[b].score : a < b }
        items = order.map { items[$0] }

        // Arc's order: the row that supplies the inline completion comes first,
        // then what you typed, then everything else.
        var completion = incognito ? inlineCompletion(q, candidates: items)
            : typedCompletion(q, items: &items) ?? inlineCompletion(q, candidates: items)
        let endsInSpace = rawQuery.hasSuffix(" ")
        // Arc 1.171 lists a command the text names above it too: "sett" → Settings,
        // "clear" → Clear Cache and Refresh, "clear cook" → Clear Cookies and Refresh.
        let namedCommand: Bool
        if let top = items.first, case .command = top.kind, top.score >= 68 { namedCommand = true } else { namedCommand = false }
        // A space the text names, from wherever it ranked: "finan" → Focus on FINANCE (CraCore CommandBarRanking.firstRow).
        func spaceTitle(_ row: Suggestion) -> String? {
            if case .switchSpace(let id) = row.kind { return store.space(id)?.title }
            return nil
        }
        let space = CommandBarRanking.leadingSpace(q, endsInSpace: endsInSpace, in: items, spaceTitle: spaceTitle).flatMap { i in spaceTitle(items[i]).map { (index: i, name: $0) } }
        // A trailing space rejects the site's completion, as in Arc: the site stays listed, but Return searches.
        // A space the text names still leads with the completing row one down (#911).
        if endsInSpace, space == nil { completion = nil }
        switch CommandBarRanking.firstRow(rawQuery, space: space, completion: completion.flatMap { c in items.firstIndex { $0.id == c.candidateID } },
                                          command: namedCommand) {
        case .space(let lead):
            // The row that completed the text goes one row down, and the field completes nothing: Return goes to the space.
            let focus = items.remove(at: lead)
            let completing = completion.flatMap { c in items.firstIndex { $0.id == c.candidateID } }.map { items.remove(at: $0) }
            items.insert(contentsOf: [focus, completing, typed].compactMap { $0 }, at: 0)
            completion = nil
        case .completion(let idx):
            items.insert(items.remove(at: idx), at: 0)
            items.insert(typed, at: 1)
        case .command:
            items.insert(typed, at: 1)
        case .typed:
            items.insert(typed, at: 0)
        }
        if let at = items.firstIndex(where: { $0.id == typed.id }) {
            items = FolderMoveTarget.leading(items, query: q, typed: at) { if case .moveToFolder = $0.kind { true } else { false } }
        }
        if let alternate = literal.alternate, let index = items.firstIndex(where: { $0.id == typed.id }) {
            items.insert(alternate, at: index + 1)
        }
        if case .newTab = mode, let folderSpace, let space = store.space(folderSpace) {
            // The bar shows `maxRows` rows: a folder named as typed comes first, and otherwise at most one
            // whose name has a word starting with the query, so a letter or two never pushes the tabs out.
            let folders = folders(in: space)
            let named = folders.filter { $0.displayTitle.lowercased() == q }
            let begins = folders.filter { f in
                f.displayTitle.lowercased() != q && f.displayTitle.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.hasPrefix(q) }
            }
            let ranked = (named + begins.prefix(1)).map { folder in
                Suggestion(id: "reveal:\(folder.id)", kind: .revealFolder(folder.id), title: folder.displayTitle,
                           subtitle: "Folder", url: nil, symbol: "folder", trailing: "Show in Sidebar", score: 0)
            }
            let exact = !named.isEmpty
            items.insert(contentsOf: ranked, at: exact ? 0 : min(items.count, 2))
            if exact { completion = nil }
        }
        // Arc's AskGPTCandidateProvider counts literal spaces in the input and offers the
        // message after the second. Choosing it opens ChatGPT in the current profile.
        if case .search = typed.kind, rawQuery.lazy.filter({ $0 == " " }).prefix(2).count == 2,
           let chat = ChatGPTCommandSearch.shared.engine(profile: barProfile, store: store, keywords: engines.keywords),
           let index = items.firstIndex(where: { $0.id == typed.id }) {
            let ask = Suggestion(id: "askChatGPT", kind: .askChatGPT, title: query, subtitle: "",
                                 url: chat.searchURL(query), symbol: "bubble.left", trailing: "Ask ChatGPT",
                                 score: typed.score, keepsSearchProfile: true)
            items.insert(ask, at: index + 1)
        }
        // An exact alias wins even over a named folder or an already open tab. Keep search one arrow away.
        if let url = store.quickActions.url(for: rawQuery) {
            let action = Suggestion(id: "quickAction", kind: .navigate, title: query, subtitle: url, url: url,
                                    faviconKey: FaviconKey.sectionKey(for: url), symbol: "globe", trailing: "Quick Action", score: 0)
            items.removeAll { $0.id == typed.id }
            items.insert(contentsOf: [action, typed], at: 0)
            completion = nil
        } else if suggestionsEnabled {
            let at = items.firstIndex(where: \.loose) ?? items.count
            if at < Self.maxRows {
                items.insert(contentsOf: searchSuggestions(query, after: items).prefix(Self.maxRows - at), at: at)
            }
        }
        // Arc Max's ChatGPT in the Command Bar (#828): "Ask ChatGPT" for what is typed, third.
        if ChatGPTCommandBar.offersAskRow(query: query, enabled: store.settings.chatGPTInCommandBar, looksLikeURL: Self.looksLikeURL(query)) {
            let site = ChatGPTCommandBar.site
            items.insert(Suggestion(id: "askChatGPT", kind: .search, title: query, subtitle: "", url: site.searchURL(query),
                                    faviconKey: site.host, symbol: "magnifyingglass", trailing: ChatGPTCommandBar.ask, score: 0),
                         at: ChatGPTCommandBar.askRowIndex(rowCount: items.count))
        }
        // Rows are scored without their subtitles; only the ones listed get them (#617). The bar holds
        // Arc's MaxSuggestions and shows five, the rest a scroll away (#805).
        result.items = items.prefix(CommandBarRowWindow.rows(store.settings)).map(finished)
        result.inlineCompletion = completion?.text
        result.completionRowID = completion?.candidateID
        result.scopeAcceptsSpace = store.quickActions.invocation(for: rawQuery, currentURL: nil) == nil
        result.scope = TabSearchScope.isOffered(by: query) ? .tabs
            : SiteSearch.match(q, completion: completion?.text, keywords: engines.keywords,
                               sites: ChatGPTCommandBar.sites(enabled: store.settings.chatGPTInCommandBar)).map(CommandBarScope.site)
        return result
    }

    /// The bar scoped to a site (after Tab): one row, the typed text searched there.
    func suggestions(for rawQuery: String, in site: SiteSearch, completing: Bool = false, spaceShown: UUID? = nil) -> SuggestionResult {
        barProfile = profile(spaceShown: spaceShown)
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        var result = SuggestionResult(query: query)
        guard !query.isEmpty else { return result }
        result.items = [Suggestion(id: "typed", kind: .search, title: query, subtitle: site.rowCaption ?? "", url: site.searchURL(query),
                                   faviconKey: nil, symbol: "magnifyingglass", trailing: nil, score: 1000)]
        guard listsPastSearches, !exclusions.excludesSite(site.searchURL(query)), let history = SiteSearchHistory(site) else { return result }
        let pages = searchIndex.history.map { (url: $0.0.url, lastVisit: $0.0.lastVisit) }
            + chromium.rows(for: query, profile: barProfile).map { (url: $0.entry.url, lastVisit: $0.entry.lastVisit) }
        let past = history.rows(typed: rawQuery, completing: completing, pages: pages, limit: CommandBarRowWindow.rows(store.settings) - 1)
        func row(_ words: String) -> Suggestion {
            Suggestion(id: "past:\(words)", kind: .search, title: words, subtitle: "", url: site.searchURL(words), faviconKey: nil,
                       symbol: "magnifyingglass", trailing: nil, score: 0)
        }
        if let first = past.above.first {
            result.items.insert(contentsOf: past.above.map(row), at: 0)
            result.inlineCompletion = first
            result.completionRowID = result.items[0].id
        }
        result.items += past.below.map(row)
        return result
    }

    /// Whether a site search lists the searches made there before (#2478). An incognito window suggests nothing from
    /// the normal profile.
    var listsPastSearches: Bool { store.settings.siteSearchHistory && !incognito }

    /// The bar scoped to a space's open tabs ("%" Tab): its favorites, pinned and today tabs but
    /// the one in front, and nothing from history, the archive or the network.
    func suggestions(for rawQuery: String, inTabsOf spaceID: UUID, currentTabID: UUID?) -> SuggestionResult {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        // A typed chrome:// finds Chromium's pages, which show as cra:// (#944).
        let q = ChromePageAddress.query(query.lowercased())
        var result = SuggestionResult(query: query)
        let excluded = exclusions
        let tabs = store.visibleTabs(in: spaceID).filter { $0.id != currentTabID && $0.tab != nil && !excluded.excludesSite($0.tab?.url) }
        let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ranked = TabSearchScope.rank(tabs.map { tab in
            TabSearchScope.Candidate(id: tab.id, score: q.isEmpty ? 0 : textScore(q, title: tab.displayTitle, url: tab.tab?.url ?? ""),
                                     lastActive: tab.tab?.timeLastActiveAt)
        }, typed: !q.isEmpty)
        result.items = ranked.prefix(CommandBarRowWindow.maxSuggestions).compactMap { byID[$0] }.map { tab in
            Suggestion(id: "tab:\(tab.id)", kind: .switchToTab(tab.id), title: tab.displayTitle, subtitle: Self.humanURL(tab.tab?.url ?? ""),
                       url: tab.tab?.url, faviconKey: tab.tab?.iconKey, symbol: nil, trailing: "Switch to Tab", score: 0, spaceID: spaceID)
        }
        return result
    }

    /// The bar scoped to actions (Tab on the empty field, Arc's typeTravel): commands, space
    /// switches and moves, with recent executions first until the user types.
    func suggestions(forActionsMatching rawQuery: String, currentTabID: UUID?, spaceShown: UUID? = nil) -> SuggestionResult {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        // A typed chrome:// finds Chromium's pages, which show as cra:// (#944).
        let q = ChromePageAddress.query(query.lowercased())
        var result = SuggestionResult(query: query)
        let usage = incognito ? RankingData() : store.ranking(for: profile(spaceShown: spaceShown))
        let rows = actionRows(q, currentTabID: currentTabID, spaceShown: spaceShown).filter { row in
            if case .command(let id) = row.suggestion.kind { return ActionSearchScope.lists(actionID: id) }
            return true
        }
        let ranked = ActionSearchScope.rank(rows.indices.map {
            ActionSearchScope.Candidate(id: $0, score: rows[$0].suggestion.score, uses: rows[$0].uses,
                                        lastExecution: rows[$0].suggestion.actionUsageID.flatMap { usage.commandExecutions?[$0]?.last })
        }, typed: !q.isEmpty)
        result.items = ranked.prefix(CommandBarRowWindow.maxSuggestions).map { rows[$0].suggestion }
        return result
    }

    func recordActionSelection(_ suggestion: Suggestion?, query: String, profile: UUID?, window: UUID?) {
        guard let suggestion, let id = suggestion.actionUsageID else { return }
        store.recordQuerySelection(query: query, target: suggestion.id, profile: profile, window: window)
        // Menu commands count all executions through AppDelegate, including their keyboard shortcuts.
        if case .command = suggestion.kind { return }
        store.recordCommandUse(id, profile: profile, window: window)
    }

    // MARK: Search index

    /// What scoring needs from a title and a URL. Worked out per keystroke for every tab,
    /// archived tab and history entry (a URL parse each) it held up typing in the command bar.
    /// A row's text for scoring, prepared once per bar opening (CraCore CommandBarScore, #617).
    typealias Searchable = CommandBarScore.Key

    private struct SearchIndex {
        let storeRevision: Int
        var tabs: [(SidebarItem, Searchable)] = []
        var archive: [(ArchivedItem, Searchable)] = []
        var history: [(HistoryEntry, Searchable)] = []
        var openURLs: Set<String> = []
        /// The profile its archive and history rows are limited to (#609).
        var profile: UUID?
        /// Each row's CommandBarDedupe keys, by its row id: an address parsed once per opening, not per keystroke.
        var dedupeKeys: [String: [String]] = [:]
        /// Each row's Suggestion id ("tab:<uuid>"…), made once per opening, in the order of `tabs`, `archive`, `history`.
        var tabIDs: [String] = [], archiveIDs: [String] = [], historyIDs: [String] = []
        /// The visited pages whose address was entered in the bar, for TypedCompletion (#667), with their entries.
        var typedPages: [TypedCompletion.Page] = []
        var typedEntries: [String: HistoryEntry] = [:]
    }

    private var folderRows: (space: UUID, itemChanges: Int, rows: [SidebarItem])?


    private func folders(in space: Space) -> [SidebarItem] {
        guard !store.isLocked(space: space.id) else { return [] }
        let itemChanges = store.items.changeCount
        if let folderRows, folderRows.space == space.id, folderRows.itemChanges == itemChanges { return folderRows.rows }
        var rows: [SidebarItem] = []
        func collect(in parent: UUID) {
            for folder in store.children(of: parent) where folder.isFolder && !folder.isTabGroup {
                rows.append(folder)
                collect(in: folder.id)
            }
        }
        collect(in: space.pinnedContainerID)
        collect(in: space.todayContainerID)
        folderRows = (space.id, itemChanges, rows)
        return rows
    }

    private var index: SearchIndex?
    /// The profile of the space the bar is in: its archive and history rows are that profile's (#609).
    /// A Little Window keeps its own profile when its destination Space changes.
    var context: (space: UUID, profile: UUID?, incognito: Bool)? {
        didSet {
            if oldValue?.profile != context?.profile || oldValue?.incognito != context?.incognito {
                resetIndex()
            } else if oldValue?.space != context?.space {
                spaceChanged()
                enginesRead = nil
            }
        }
    }
    private var barProfile: UUID?

    var searchSpace: UUID { context?.space ?? store.focusedSpaceID(window: ownerWindowID) }

    private func displayedSpace(of tab: UUID) -> UUID? {
        store.isInSpace(tab, searchSpace) ? searchSpace : store.spaceID(ofItem: tab, window: ownerWindowID)
    }

    private func profile(spaceShown: UUID?) -> UUID? {
        if let context { return context.profile }
        return store.profileID(space: spaceShown ?? searchSpace)
    }

    /// What the index is made of, read on the main thread: the rows and the text their keys come from.
    private struct IndexRows {
        let storeRevision: Int
        let tabs: [SidebarItem], archive: [ArchivedItem], history: [HistoryEntry]
        let profile: UUID?
        let text: [(title: String, url: String)]
        /// Each row's id, address and title as its Suggestion has them, for its dedupe keys.
        let rowIDs: [(id: String, url: String, title: String)]
    }

    private func indexRows(profile: UUID?) -> IndexRows {
        let tabs = commandBarTabs().filter { $0.tab != nil }
        let archive = incognito ? [] : Array(store.shownArchive.filter { $0.item.tab != nil && suggests($0, on: profile) })
        let history = incognito ? [] : store.history.values.compactMap { $0.scoped(to: profile) }
        return IndexRows(storeRevision: store.revision, tabs: tabs, archive: archive, history: history, profile: profile,
                         text: tabs.map { ($0.displayTitle, $0.tab!.url) } + archive.map { ($0.item.displayTitle, $0.item.tab!.url) }
                               + history.map { ($0.title, $0.url) },
                         rowIDs: tabs.map { ("tab:\($0.id)", $0.tab!.url, $0.displayTitle) }
                               + archive.map { ("arch:\($0.id)", $0.item.tab!.url, $0.item.displayTitle) }
                               + history.map { ("hist:\($0.url)", $0.url, $0.title.isEmpty ? Self.humanURL($0.url) : $0.title) })
    }

    /// The index's per-row work, done off the main thread when the bar opens: search keys and dedupe keys.
    nonisolated private static func rowKeys(_ rows: (text: [(title: String, url: String)], ids: [(id: String, url: String, title: String)]))
        -> (keys: [Searchable], dedupe: [String: [String]]) {
        let keys = searchables(rows.text)
        var dedupe: [String: [String]] = [:]
        dedupe.reserveCapacity(rows.ids.count)
        for r in rows.ids { dedupe[r.id] = CommandBarDedupe.keys(id: r.id, url: r.url, title: r.title) }
        return (keys, dedupe)
    }

    private static func index(_ rows: IndexRows, keys: (keys: [Searchable], dedupe: [String: [String]])) -> SearchIndex {
        var i = SearchIndex(storeRevision: rows.storeRevision)
        i.dedupeKeys = keys.dedupe
        let keys = keys.keys
        let ids = rows.rowIDs.map(\.id), nt = rows.tabs.count, na = rows.archive.count
        i.tabIDs = Array(ids[0..<nt]); i.archiveIDs = Array(ids[nt..<(nt + na)]); i.historyIDs = Array(ids[(nt + na)...])
        let t = rows.tabs.count, a = rows.archive.count
        i.tabs = Array(zip(rows.tabs, keys[0..<t]))
        i.archive = Array(zip(rows.archive, keys[t..<(t + a)]))
        i.history = Array(zip(rows.history, keys[(t + a)...]))
        i.openURLs = Set(rows.tabs.compactMap { $0.tab?.url })
        i.profile = rows.profile
        let listed = Set(rows.history.lazy.filter(\.listsAsPage).map(\.url))
        for h in rows.history {
            guard let n = h.typedCount, n > 0, h.completesName(isPage: listed.contains), let page = TypedCompletion.Page(url: h.url, typedCount: n) else { continue }
            i.typedPages.append(page)
            i.typedEntries[h.url] = h
        }
        return i
    }

    /// An archived tab is suggested on the profile of the space it was closed in (#609).
    private func suggests(_ entry: ArchivedItem, on profile: UUID?) -> Bool {
        CommandBarProfileScope.suggests(entry, spaceProfile: { store.liveProfile(space: $0) }, on: profile)
    }

    /// Which opening of the bar an index is for: one built for an earlier opening is dropped.
    func evictCachedIndex() { indexGeneration &+= 1; index = nil }
    private var indexGeneration = 0

    /// The bar opened: its rows are read now and their keys built off the main thread (on every core), so the
    /// first keystroke finds the index ready (#617). A keystroke before it is ready builds it then, as before.
    func prepareIndex() {
        guard index == nil else { return }
        let rows = indexRows(profile: profile(spaceShown: nil)), generation = indexGeneration, work = (text: rows.text, ids: rows.rowIDs)
        DispatchQueue.global(qos: .userInitiated).async {
            let keys = Self.rowKeys(work)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.indexGeneration == generation, self.index == nil else { return }
                    self.index = Self.index(rows, keys: keys)
                }
            }
        }
    }

    /// Built when the bar opens (prepareIndex) or on its first keystroke, kept until it closes.
    private var searchIndex: SearchIndex {
        if let index, index.profile == barProfile, index.storeRevision == store.revision { return index }
        let rows = indexRows(profile: barProfile)
        // The keys (lowercasing, words, bytes, the host) are built on every core at once (#617).
        let i = Self.index(rows, keys: Self.rowKeys((text: rows.text, ids: rows.rowIDs)))
        index = i
        return i
    }

    /// Arc's Delete Suggestion (#779): a visited page's row leaves the bar's profile's history, Cra's and Chromium's.
    /// false for a row that isn't a visited page's (CraCore SuggestionDeletion).
    @discardableResult
    func delete(_ s: Suggestion) -> Bool {
        guard !incognito, let url = SuggestionDeletion.page(rowID: s.id) else { return false }
        store.deleteHistoryPage(url, profile: barProfile)
        let deleted = CraEngineRuntime.deleteHistoryURL(url, profilePath: store.profilePath(profile: barProfile))
        CraLog.note("command bar deleted a visited page\(deleted ? "" : " (Chromium's history not loaded)")")
        chromium.forget(url)
        index = nil
        indexGeneration &+= 1
        return true
    }

    /// The window's space changed under the open bar (#721): the index holds the old space's tabs when the
    /// bar searches only the window's space, so the next listing reads them again.
    func spaceChanged() {
        folderRows = nil
        index = nil
        indexGeneration &+= 1
    }

    /// The command bar opened or closed: what it searches may have changed since.
    func resetIndex() {
        folderRows = nil
        index = nil
        indexGeneration &+= 1
        enginesRead = nil
        remote.reset()
        chromium.reset()
    }

    // MARK: Search engines

    private var enginesRead: (default: ChromiumSearchEngine, keywords: [ChromiumSearchEngine])?

    func refreshSearchEngines() { enginesRead = nil }

    func watchSearchEngines(onChange: @escaping @MainActor () -> Void) -> DispatchSourceFileSystemObject? {
        SearchEngines.shared.watchKeywords(profilePath: store.profilePath(profile: profile(spaceShown: nil))) { [weak self] in
            guard let self, let previous = self.enginesRead else { return }
            self.enginesRead = nil
            if self.engines != previous { onChange() }
        }
    }

    /// Chromium's, in the window's space's profile (an incognito window's are its Default's),
    /// cached while the bar is open. The default is the space's own engine where it has one (#306).
    private var engines: (default: ChromiumSearchEngine, keywords: [ChromiumSearchEngine]) {
        if let enginesRead { return enginesRead }
        let space = searchSpace
        let profile = store.profilePath(profile: profile(spaceShown: space))
        let keywords = SearchEngines.shared.keywords(profilePath: profile)
        // A profile that never picked how keyword shortcuts start takes Arc's Tab alone as the bar opens (#944).
        _ = SearchEngines.shared.spaceTriggers(profilePath: profile)
        let fallback = SearchEngines.shared.defaultEngine(profilePath: profile, legacy: store.settings.searchEngine)
        let own = ChromiumSearchEngine.forSpace(keyword: store.space(space)?.searchEngine, default: fallback, among: keywords)
        let read = (SearchEngines.shared.withKagiSession(own, profilePath: profile), keywords)
        enginesRead = read
        return read
    }

    /// The engine whose keyword `before` is, when Space typed after it should scope the bar to it (#944): Chromium's
    /// keyword shortcuts take Space as well as Tab unless the profile's settings page says Tab alone.
    func spaceScope(before: String, after: String, typed: Bool) -> SiteSearch? {
        let triggers = SearchEngines.shared.spaceTriggers(profilePath: store.profilePath(space: store.focusedSpaceID))
        return SiteSearch.spaceMatch(before: before, after: after, typed: typed, keywords: engines.keywords, spaceTriggers: triggers)
    }

    var suggestionsEnabled: Bool {
        SearchEngines.shared.suggestionsEnabled(profile: profile(spaceShown: nil), store: store)
    }

    /// Where typed text that isn't an address is searched.
    var searchEngine: ChromiumSearchEngine { engines.default }

    func searchURL(_ text: String) -> String { engines.default.searchURL(text) }

    /// Asks the search engine about `rawQuery`; `done` runs when its answer is in, to list again.
    func fetchSearchSuggestions(for rawQuery: String, done: @escaping @MainActor () -> Void) {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        guard suggestionsEnabled, !query.isEmpty, !query.contains("://"), store.quickActions.url(for: rawQuery) == nil else {
            remote.reset()
            return
        }
        remote.fetch(query, engine: searchEngine, done: done)
    }

    /// cra://debug?commandBarAnswer: the search engine's answer for `rawQuery` arrives now, to the request held for it.
    func debugSearchAnswer(for rawQuery: String, texts: [String]) -> Bool {
        remote.debugAnswer(rawQuery.trimmingCharacters(in: .whitespaces), texts: texts)
    }

    /// Asks the bar's profile's Chromium history about `rawQuery` (#730); `done` runs when its answer is in,
    /// to list again. Not in an incognito window, which suggests nothing from the normal profile.
    func fetchHistory(for rawQuery: String, spaceShown: UUID? = nil, done: @escaping @MainActor () -> Void) {
        guard !incognito else { return }
        let profile = profile(spaceShown: spaceShown)
        chromium.fetch(rawQuery, profile: profile, profilePath: store.profilePath(profile: profile), done: done)
    }

    /// The engine's suggestions not already listed, as search rows (or site rows).
    private func searchSuggestions(_ query: String, after items: [Suggestion]) -> [Suggestion] {
        let engine = searchEngine
        let titles = Set(items.map { $0.title.lowercased() })
        let urls = Set(items.compactMap(\.url))
        return remote.items(for: query, engine: engine).compactMap { r in
            let t = r.text.lowercased()
            guard t != query.lowercased(), !titles.contains(t) else { return nil }
            guard let url = r.url else {
                return Suggestion(id: "sugg:\(t)", kind: .search, title: r.text, subtitle: "", url: engine.searchURL(r.text),
                                  faviconKey: nil, symbol: "magnifyingglass", trailing: nil, score: 0)
            }
            guard !urls.contains(url), !exclusions.excludesSite(url) else { return nil }
            return Suggestion(id: "sugg:\(url)", kind: .history, title: r.text, subtitle: "", url: url,
                              faviconKey: FaviconKey.sectionKey(for: url), symbol: "globe", trailing: nil, score: 0, fromSearchEngine: true)
        }
    }

    // MARK: Typed text

    func isAddress(_ typed: String) -> Bool { store.isAddress(typed, profile: barProfile) }

    static func looksLikeURL(_ s: String) -> Bool { TypedURL.looksLikeURL(s) }

    static func urlFromInput(_ s: String) -> String { TypedURL.fromInput(s) }

    private func typedRows(query: String) -> (primary: Suggestion, alternate: Suggestion?) {
        let address = isAddress(query)
        let searchFirst = !address || TypedURL.prefersSearch(forAddress: query, registrySuffixes: PopularDomains.registrySuffixes)
        let engine = searchEngine
        let search = Suggestion(id: searchFirst ? "typed" : "typedSearch", kind: .search, title: query, subtitle: "Search \(engine.name)",
                                url: engine.searchURL(query), symbol: "magnifyingglass", trailing: nil, score: 1000)
        guard address else { return (search, nil) }
        let url = Self.urlFromInput(query)
        let navigate = Suggestion(id: searchFirst ? "typedAddress" : "typed", kind: .navigate, title: query, subtitle: "Open URL", url: url,
                                  faviconKey: FaviconKey.key(for: url), symbol: "globe", trailing: nil, score: 1000)
        return searchFirst ? (search, navigate) : (navigate, search)
    }

    // MARK: Sources

    /// The command bar is open in an incognito window (it acts on the window in use).
    var incognito: Bool { context?.incognito ?? store.window(ownerWindowID).isIncognito }

    /// The "New …" command the bar offers: the focused space's profile's choice (#375).
    var newDocumentApp: NewDocumentApp? {
        store.settings.newDocumentCommand(profileID: profile(spaceShown: nil), incognito: incognito)
    }

    private func tabSuggestions(_ q: String, excluding current: UUID?) -> [Suggestion] {
        var out: [Suggestion] = []
        let index = searchIndex, query = CommandBarScore.Query(q)
        let switches = incognito ? [:] : store.ranking(for: barProfile).recentlySwitchedToTabs
        for (n, (tab, key)) in index.tabs.enumerated() where tab.id != current {
            guard let t = tab.tab else { continue }
            var score = Self.score(query, key, url: t.url)
            let loose = score < Self.looseBelow && !(tab.title?.lowercased().hasPrefix(q) ?? false)
            if let custom = tab.title?.lowercased(), custom.hasPrefix(q) { score += 40 }
            if score < 30 { continue }
            score += recencyBoost(t.timeLastActiveAt)
            score += Double(CommandBarRanking.recentSwitches(switches[tab.id], now: now)) * 3
            // Its space, pin and subtitle come in `finished`, for the rows shown (#617).
            out.append(Suggestion(id: index.tabIDs[n], kind: .switchToTab(tab.id), title: tab.displayTitle, subtitle: "",
                                  url: t.url, faviconKey: t.iconKey, symbol: nil, trailing: "Switch to Tab", score: score, loose: loose))
        }
        return out
    }

    /// Below this a text score means only scattered letters matched (`fuzzy`).
    private static let looseBelow = 50.0

    private func archiveSuggestions(_ q: String) -> [Suggestion] {
        var out: [Suggestion] = []
        let index = searchIndex, query = CommandBarScore.Query(q)
        for (n, (entry, key)) in index.archive.enumerated() {
            guard let t = entry.item.tab else { continue }
            let text = Self.score(query, key, url: t.url)
            var score = text * 0.85
            if score < 30 { continue }
            score += recencyBoost(entry.archivedAt) * 0.5
            out.append(Suggestion(id: index.archiveIDs[n], kind: .archived(entry.id), title: entry.item.displayTitle, subtitle: "",
                                  url: t.url, faviconKey: t.iconKey, symbol: nil, trailing: nil, score: score,
                                  loose: text < Self.looseBelow))
        }
        return out
    }

    private func historySuggestions(_ q: String, openURLs: Set<String>) -> [Suggestion] {
        var out: [Suggestion] = []
        let index = searchIndex, query = CommandBarScore.Query(q)
        var engineRows = Dictionary(uniqueKeysWithValues: chromium.rows(for: q, profile: barProfile).map { ($0.entry.url, $0) })
        func append(_ h: HistoryEntry, key: Searchable, id: String, updatedTitle: Bool = false) {
            let text = Self.score(query, key, url: h.url)
            var score = text * 0.8
            guard h.listsAsPage, score >= 30 else { return }
            score += min(Double(h.visitCount), 20) * 1.5 + recencyBoost(h.lastVisit) * 0.6
            out.append(Suggestion(id: id, kind: .history, title: h.title.isEmpty ? Self.humanURL(h.url) : h.title,
                                  subtitle: "", url: h.url, faviconKey: nil,
                                  symbol: "clock", trailing: nil, score: score, loose: text < Self.looseBelow,
                                  updatedHistoryTitle: updatedTitle))
        }
        for (n, (entry, localKey)) in index.history.enumerated() where !openURLs.contains(entry.url) {
            var h = entry, key = localKey
            if let engine = engineRows.removeValue(forKey: h.url) {
                if !engine.entry.title.isEmpty && (h.title.isEmpty || engine.entry.lastVisit >= h.lastVisit) {
                    h.title = engine.entry.title
                    key = engine.key
                }
                h.visitCount = max(h.visitCount, engine.entry.visitCount)
                h.lastVisit = max(h.lastVisit, engine.entry.lastVisit)
            }
            append(h, key: key, id: index.historyIDs[n], updatedTitle: h.title != entry.title)
        }
        for row in chromium.rows(for: q, profile: barProfile) where engineRows[row.entry.url] != nil && !openURLs.contains(row.entry.url) {
            append(row.entry, key: row.key, id: "hist:\(row.entry.url)")
        }
        return out
    }

    private func topDomainSuggestions(_ q: String) -> [Suggestion] {
        guard !q.contains(" ") else { return [] }
        var out: [Suggestion] = []
        for (rank, site) in PopularDomains.list.enumerated() {
            let d = site.domain
            guard d.hasPrefix(q) || site.siteName.lowercased().hasPrefix(q) else { continue }
            let url = "https://\(d)/"
            out.append(Suggestion(id: "top:\(d)", kind: .topDomain, title: site.siteName, subtitle: "Open URL", url: url,
                                  faviconKey: FaviconKey.sectionKey(for: url), symbol: "globe", trailing: nil,
                                  score: 72 - Double(rank) * 0.1))
        }
        return out
    }

    private func commandSuggestions(_ q: String, currentTabID: UUID?, spaceShown: UUID?) -> [Suggestion] {
        guard q.count >= 2 else { return [] }
        return actionRows(q, currentTabID: currentTabID, spaceShown: spaceShown).map { row in
            var s = row.suggestion
            s.score += Double(min(row.uses, 10)) * 2
            return s
        }
    }

    /// Commands, space switches and moves the text names (all of them with nothing typed), each
    /// scored by its name alone, with how often it was run from the bar.
    private func actionRows(_ q: String, currentTabID: UUID?, spaceShown: UUID?) -> [(suggestion: Suggestion, uses: Int)] {
        let usage = incognito ? [:] : store.ranking(for: profile(spaceShown: spaceShown)).commandUsage
        var out: [(suggestion: Suggestion, uses: Int)] = []
        func nameScore(_ name: String, triggers: [String]) -> Double {
            let n = name.lowercased()
            if n.hasPrefix(q) { return 80 }
            if n.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 68 }
            if triggers.contains(where: { $0.hasPrefix(q) }) { return 70 }
            if n.contains(q) { return 50 }
            return 0
        }
        let cards = store.settings.folderCards
        let pageURL = currentTabID.flatMap { store.item($0)?.tab?.url }
        for a in bindings.actions where a.inCommandBar && TabGroupEdits.offers(action: a.id, cards: cards) {
            if let ownerWindowID, !store.allowsSidebarCommand(a.id, window: ownerWindowID) { continue }
            if a.id == PageWatchCommand.id, !PageWatchCommand.offered(url: pageURL, incognito: incognito) { continue }
            // On cards New Folder is New Group (TabGroupEdits.commandName).
            let lock = store.lockState(space: searchSpace)
            guard SpaceLockCommand.offers(a.id, state: lock, standalone: store.isStandalone(space: searchSpace)) else { continue }
            let name = SpaceLockCommand.name(a.id, name: TabGroupEdits.commandName(a.id, name: a.name, cards: cards), state: lock)
            let s = nameScore(name, triggers: a.triggers)
            guard s > 0 else { continue }
            out.append((Suggestion(id: "cmd:\(a.id)", kind: .command(a.id), title: name, subtitle: "Command",
                                   url: nil, faviconKey: nil, symbol: a.symbol ?? "command", trailing: a.primary?.display, score: s),
                        usage[a.id] ?? 0))
        }
        // The profile's "New documents" app as one command, "New Google Doc" (Arc, #375); none while it's "——".
        if let doc = newDocumentApp {
            let s = nameScore(doc.commandName, triggers: doc.triggers)
            if s > 0 {
                let id = NewDocumentApp.commandID
                out.append((Suggestion(id: "cmd:\(id)", kind: .command(id), title: doc.commandName, subtitle: "Command",
                                       url: nil, faviconKey: nil, symbol: "doc.badge.plus", trailing: nil, score: s),
                            usage[id] ?? 0))
            }
        }
        if let title = safariEngineCommand() {
            let s = nameScore(title, triggers: SafariEngineCommand.triggers)
            if s > 0 {
                let id = SafariEngineCommand.id
                out.append((Suggestion(id: "cmd:\(id)", kind: .command(id), title: title, subtitle: "Command",
                                       url: nil, faviconKey: nil, symbol: "safari", trailing: nil, score: s),
                            usage[id] ?? 0))
            }
        }
        let movePrefix: String
        if let currentTabID, store.isFavorite(currentTabID) { movePrefix = "Move Tab to" }
        else if let currentTabID, store.isPinned(currentTabID) { movePrefix = "Move to Pinned in" }
        else { movePrefix = "Move to Today in" }
        let canSwitchSpace = ownerWindowID.map { !store.isStandalone(window: $0) } ?? true
        // Arc's "Replace Pin with Current Page" (#1537): the tab in front, a pin away from its pinned page.
        if let id = currentTabID, let tab = store.item(id)?.tab,
           ReplacePinCommand.offered(pinned: store.isPinned(id), liveItem: tab.liveItemURL != nil, url: tab.url, savedURL: tab.savedURL) {
            let s = nameScore(ReplacePinCommand.title, triggers: ReplacePinCommand.triggers)
            if s > 0 {
                let cid = ReplacePinCommand.id
                out.append((Suggestion(id: "cmd:\(cid)", kind: .command(cid), title: ReplacePinCommand.title, subtitle: "Command",
                                       url: nil, faviconKey: nil, symbol: ReplacePinCommand.symbol, trailing: nil, score: s),
                            usage[cid] ?? 0))
            }
        }
        // Arc's "Extension: <name>" for each extension turned on in the page's profile (#1580): Return runs its action. Only
        // with a page to run it on (not in a Little Window's bar, which asks with no tab).
        if currentTabID != nil {
            for e in ExtensionCommand.offered(extensionCommands()) {
                let title = ExtensionCommand.title(name: e.name)
                let s = ExtensionCommand.score(query: q, name: e.name)
                guard s > 0 else { continue }
                let id = ExtensionCommand.commandID(e.extensionID)
                out.append((Suggestion(id: "cmd:\(id)", kind: .command(id), title: title, subtitle: "Extension", url: nil,
                                       faviconKey: ExtensionCommand.iconKey(e.extensionID), symbol: "puzzlepiece.extension",
                                       trailing: nil, score: s),
                            usage[id] ?? 0))
            }
        }
        for space in incognito ? [] : store.orderedSpaces {
            // Arc's "Focus on <space>", the space in a pill (CommandBarSpaceRow).
            let title = CommandBarSpaceRow.title(space: space.title)
            // Typed words that start the name's words ("lo s", LONG SPACE NEME) find the row as a word of its title does.
            let s = max(nameScore(title, triggers: [space.title.lowercased()]), CommandBarRanking.namesSpace(q, name: space.title) ? 68 : 0)
            if canSwitchSpace && s > 0 && space.id != (spaceShown ?? searchSpace) {
                var row = Suggestion(id: "space:\(space.id)", kind: .switchSpace(space.id), title: title,
                                     subtitle: "Space", url: nil, faviconKey: nil, symbol: nil, trailing: nil, score: s)
                row.pillName = space.title
                out.append((row, usage[row.id] ?? 0))
            }
            if (currentTabID != nil || canPromotePage), space.id != (spaceShown ?? searchSpace) {
                let title = "\(movePrefix) \(space.title)"
                let m = nameScore(title, triggers: ["move tab to " + space.title.lowercased()])
                if m > 0 {
                    out.append((Suggestion(id: "move:\(space.id)", kind: .moveToSpace(space.id), title: title,
                                           subtitle: "Space", url: nil, faviconKey: nil, symbol: "arrow.right.square", trailing: nil, score: m - 5, destinationName: space.title), usage["move:\(space.id)"] ?? 0))
                }
            }
        }
        if currentTabID != nil {
            let kind = TabGroupEdits.containerName(cards: store.settings.folderCards)
            let spaces = incognito ? [] : store.orderedSpaces.filter { !store.isLocked(space: $0.id) }
            for target in FolderMoveTarget.all(in: spaces, children: { self.store.children(of: $0) }) {
                let m = target.score(query: q)
                if m > 0 {
                    out.append((Suggestion(id: "folder:\(target.folderID)", kind: .moveToFolder(target.folderID), title: target.title,
                                           subtitle: kind, url: nil, faviconKey: nil, symbol: "folder", trailing: nil, score: m - 5, spaceID: target.spaceID,
                                           loose: m < FolderMoveTarget.looseBelow), usage["folder:\(target.folderID)"] ?? 0))
                }
            }
        }
        return out
    }

    /// The open tabs ⌘T searches: the profile's, or the window's space's with Settings ▸ Advanced
    /// "Search only the current space’s tabs" (#307). A tab open in another space
    /// then doesn't hide its history row either.
    private func commandBarTabs() -> [SidebarItem] {
        if store.settings.commandBarCurrentSpaceOnly { return store.visibleTabs(in: searchSpace) }
        return store.profileTabs(fromSpace: searchSpace)
    }

    private func recentSuggestions(excluding current: UUID?) -> [Suggestion] {
        // The latest without sorting every tab (#617): seven, or as many as the bar lists (#1333).
        let excluded = exclusions
        let tabs = CommandBarRanking.mostRecent(commandBarTabs().lazy.filter { $0.id != current && !excluded.excludesSite($0.tab?.url) },
                                                count: max(7, CommandBarRowWindow.recentRows(store.settings))) {
            $0.tab?.timeLastActiveAt ?? .distantPast
        }
        var out: [Suggestion] = tabs.map { tab in
            let sid = displayedSpace(of: tab.id)
            return Suggestion(id: "tab:\(tab.id)", kind: .switchToTab(tab.id), title: tab.displayTitle,
                              subtitle: [sid.flatMap { store.space($0)?.title } ?? "", Self.humanURL(tab.tab?.url ?? "")].filter { !$0.isEmpty }.joined(separator: " · "),
                              url: tab.tab?.url, faviconKey: tab.tab?.iconKey, symbol: nil, trailing: "Switch to Tab", score: 0, spaceID: sid)
        }
        for entry in store.shownArchive.lazy.filter({ self.suggests($0, on: self.barProfile) && !excluded.excludesSite($0.item.tab?.url) }).prefix(incognito ? 0 : 2) {
            guard let t = entry.item.tab else { continue }
            out.append(Suggestion(id: "arch:\(entry.id)", kind: .archived(entry.id), title: entry.item.displayTitle,
                                  subtitle: Self.humanURL(t.url), url: t.url, faviconKey: t.iconKey,
                                  symbol: nil, trailing: nil, score: 0))
        }
        return out
    }

    // MARK: Scoring

    /// 0...100 from how well the query matches a title and a URL.
    func textScore(_ q: String, title: String, url: String) -> Double {
        Self.score(CommandBarScore.Query(q), Self.searchable(title: title, url: url), url: url)
    }

    /// Keys for many rows, in order, built in parallel chunks.
    nonisolated static func searchables(_ rows: [(title: String, url: String)]) -> [Searchable] {
        guard rows.count > 512 else { return rows.map { searchable(title: $0.title, url: $0.url) } }
        let chunks = min(ProcessInfo.processInfo.activeProcessorCount, 8)
        var parts = [[Searchable]](repeating: [], count: chunks)
        parts.withUnsafeMutableBufferPointer { out in
            let out = out
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                let lo = rows.count * c / chunks, hi = rows.count * (c + 1) / chunks
                out[c] = rows[lo..<hi].map { searchable(title: $0.title, url: $0.url) }
            }
        }
        return parts.flatMap { $0 }
    }

    /// What the old Searchable kept: the title and human address lowercased, the host from the address.
    nonisolated static func searchable(title: String, url: String) -> Searchable {
        Searchable(title: title.lowercased(), url: SuggestionEngine.humanURL(url).lowercased(), host: (URL(string: url)?.host ?? "").lowercased())
    }

    /// The match score (CraCore CommandBarScore: on bytes for ASCII text, #617, and before Characters for any other).
    /// The query is prepared once per keystroke, not once per row.
    private static func score(_ query: CommandBarScore.Query, _ key: Searchable, url: String) -> Double { CommandBarScore.score(query, key, url: url) }

    /// The keystroke's clock reading (`suggestions(for:)` sets it once per query).
    private var now = Date()

    private func recencyBoost(_ date: Date?) -> Double {
        CommandBarRanking.recencyBoost(age: date.map { now.timeIntervalSince($0) })
    }


    static func relative(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }


    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    /// A scored row as the bar shows it: a tab's space, pin and address, an archived tab's age, space and
    /// address, a visited page's address. Only the rows shown are finished: dedupe, ranking and the inline
    /// completion read none of this, and at 5,000 tabs a short query matched thousands of rows (#617).
    private func finished(_ s: Suggestion) -> Suggestion {
        guard s.subtitle.isEmpty else { return s }
        var s = s
        switch s.kind {
        case .switchToTab(let id) where s.id.hasPrefix("tab:"):
            let sid = displayedSpace(of: id)
            let spaceName = sid.flatMap { store.space($0)?.title } ?? ""
            s.spaceID = sid
            s.subtitle = [spaceName, store.isPinned(id) ? "Pinned" : "", Self.humanURL(s.url ?? "")].filter { !$0.isEmpty }.joined(separator: " · ")
        case .archived(let id) where s.id.hasPrefix("arch:"):
            guard let entry = store.shownArchive.first(where: { $0.id == id }) else { break }
            let spaceName = entry.sourceSpaceID.flatMap { store.space($0)?.title } ?? ""
            s.spaceID = spaceName.isEmpty ? nil : entry.sourceSpaceID
            s.subtitle = ["Archived \(Self.relative(entry.archivedAt))", spaceName, Self.humanURL(s.url ?? "")].filter { !$0.isEmpty }.joined(separator: " · ")
        case .history where s.id.hasPrefix("hist:"):
            s.subtitle = Self.humanURL(s.url ?? "")
            s.faviconKey = s.url.flatMap { FaviconKey.sectionKey(for: $0) }
        default: break
        }
        return s
    }

    private func dedupe(_ items: [Suggestion]) -> [Suggestion] {
        let rows = items.map { s -> CommandBarDedupe.Row in
            let isCommand: Bool
            if case .command = s.kind { isCommand = true } else { isCommand = false }
            // A tab's, archived tab's or visited page's keys come from the index (#617).
            let keys = isCommand || s.updatedHistoryTitle ? nil : searchIndex.dedupeKeys[s.id]
            return CommandBarDedupe.Row(keys: keys ?? CommandBarDedupe.keys(id: s.id, url: isCommand ? nil : s.url, title: s.title),
                                        score: s.score, isOpenTab: s.tabID != nil)
        }
        return CommandBarDedupe.kept(rows).map { kept in
            var s = items[kept.index]
            s.score = kept.score
            return s
        }
    }

    /// Arc's (Chromium's) completion of a site's name (#667): to the address typed most on that site, its
    /// row first. An open tab on that very page is the row, so Return switches to it; otherwise the
    /// visited page's, made here if dedupe kept another row for it (an archived tab: Return opens the
    /// page, as Arc's does). nil when nothing on a matching site was typed.
    private func typedCompletion(_ q: String, items: inout [Suggestion]) -> (text: String, candidateID: String)? {
        guard !Self.looksLikeURL(q) || !q.contains("/") else { return nil }
        let index = searchIndex
        let remoteTyped = chromium.rows(for: q, profile: barProfile).compactMap { row -> TypedCompletion.Page? in
            guard let count = row.entry.typedCount, count > (index.typedEntries[row.entry.url]?.typedCount ?? 0) else { return nil }
            return TypedCompletion.Page(url: row.entry.url, typedCount: count)
        }
        var pages = index.typedPages
        if !remoteTyped.isEmpty {
            let replaced = Set(remoteTyped.map(\.url))
            pages.removeAll { replaced.contains($0.url) }
            pages.append(contentsOf: remoteTyped)
        }
        guard let lead = TypedCompletion.lead(for: q, pages: pages, excluding: exclusions) else { return nil }
        let page = CommandBarDedupe.comparableURL(lead.url)
        func on(_ s: Suggestion) -> Bool {
            (index.dedupeKeys[s.id]?.first ?? s.url.map(CommandBarDedupe.comparableURL)) == page
        }
        if let tab = items.first(where: { $0.tabID != nil && on($0) }) { return (lead.completion, tab.id) }
        if let row = items.first(where: { $0.kind == .history && on($0) }) { return (lead.completion, row.id) }
        guard let entry = index.typedEntries[lead.url] ?? chromium.rows(for: q, profile: barProfile).first(where: { $0.entry.url == lead.url })?.entry else { return nil }
        items.removeAll { if case .archived = $0.kind { return on($0) } else { return false } }
        let row = Suggestion(id: "hist:\(entry.url)", kind: .history, title: entry.title.isEmpty ? Self.humanURL(entry.url) : entry.title,
                             subtitle: "", url: entry.url, faviconKey: nil, symbol: "clock", trailing: nil, score: 100)
        items.append(row)
        return (lead.completion, row.id)
    }

    private func inlineCompletion(_ q: String, candidates: [Suggestion]) -> (text: String, candidateID: String)? {
        guard !q.isEmpty, !q.contains(" "), !Self.looksLikeURL(q) || !q.contains("/") else { return nil }
        let firstCharacter = q.count == 1
        func completion(_ c: Suggestion) -> String? {
            let requiresHomepage = c.score < 90 && c.kind != .topDomain
            if requiresHomepage {
                // History gives a domain prefix at least 95 × 0.8 before visit bonuses.
                guard c.score >= 76 else { return nil }
                switch c.kind {
                case .history, .archived: break
                default: return nil
                }
            }
            guard let url = c.url, let address = URL(string: url), let host = address.host?.lowercased() else { return nil }
            if requiresHomepage {
                guard address.scheme == "https" || address.scheme == "http",
                      address.path.isEmpty || address.path == "/",
                      address.port == nil, address.user == nil, address.password == nil,
                      address.query == nil, address.fragment == nil else { return nil }
            }
            let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if bare.hasPrefix(q) && bare != q { return bare }
            if !firstCharacter && host.hasPrefix(q) && host != q { return host }
            return nil
        }
        guard let best = candidates.lazy.compactMap({ c in completion(c).map { (text: $0, candidateID: c.id) } }).first else { return nil }
        // An open tab on the completed host leads, so Return switches to it rather than opening the
        // site again from history, and completes to its whole address (Arc 1.171: "semrush" →
        // semrush.com/projects for a tab on www.semrush.com/projects/).
        if let tab = candidates.first(where: { $0.tabID != nil && completion($0) == best.text }), let url = tab.url {
            let address = CommandBarDedupe.completionAddress(url)
            return (address.lowercased().hasPrefix(q) && address.count > q.count ? address : best.text, tab.id)
        }
        return best
    }

    // MARK: Formatting

    /// Rows truncate to their available width. Matching and completion need the entire address.
    nonisolated static func humanURL(_ url: String) -> String {
        // Chromium's pages read cra://, as Arc's read arc:// (#944).
        var s = ChromePageAddress.display(url)
        for p in ["https://www.", "http://www.", "https://", "http://"] where s.hasPrefix(p) { s = String(s.dropFirst(p.count)); break }
        if s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

/// What Tab scopes the bar to, a pill before the field until Backspace on the empty field or
/// Escape (Arc's ScopedSearchType).
enum CommandBarScope: Equatable {
    /// Arc's Site Search: "youtube" Tab searches YouTube.
    case site(SiteSearch)
    /// The open tabs of the window's space (#49).
    case tabs
    /// Arc's typeTravel: Tab on the empty field lists the browser's actions (#195).
    case actions

    var name: String {
        switch self {
        case .site(let site): return site.name
        case .tabs: return TabSearchScope.name
        case .actions: return ActionSearchScope.name
        }
    }

    /// The hint at the field's end while Tab offers the scope: "Search YouTube", ChatGPT's "Ask ChatGPT" (#828).
    var hint: String {
        if case .site(let site) = self { return site.hint }
        return "Search \(name)"
    }
}

enum PopularDomains {
    /// Top-level labels from the public suffix list in Arc 1.174's DomainParser bundle.
    static let registrySuffixes: Set<String> = {
        guard let file = Bundle.main.url(forResource: "RegistrySuffixes", withExtension: "txt"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Set(text.split(whereSeparator: \.isNewline).map(String.init))
    }()

    struct Site: Decodable {
        let domain: String
        let siteName: String
    }
    static let list: [Site] = {
        guard let url = Bundle.main.url(forResource: "TopDomains", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let sites = try? JSONDecoder().decode([Site].self, from: data) else { return [] }
        return sites
    }()
}
