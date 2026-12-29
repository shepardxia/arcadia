import Foundation

/// Arc's Clear Browsing Data (Settings ▸ Profiles) opens Chrome's settings at Privacy and security,
/// where "Delete browsing data" is Chrome's dialog. Arc's command bar reads Chromium's history, so
/// what the dialog deletes leaves it (Arc 1.171, offline copy, 2 Nov 2026: after "Last 7 days" the
/// command bar listed no history for the deleted pages). Cra's command bar reads its own history
/// (history.json) and learned picks (commandbar.json), which follow the dialog: its delete sends
/// `chrome.send("clearBrowsingData", [callback, data types, time period])` (Chromium 156,
/// settings_clear_browsing_data_handler.cc), which Cra hears on the page. Reported on X,
/// 1 Nov 2026: cleared history kept showing in the command bar.
public enum BrowsingDataClear {
    public static let pageURL = "chrome://settings/clearBrowserData"
    /// browsing_data::prefs::kDeleteBrowsingHistory.
    public static let historyDataType = "browser.clear_data.browsing_history"

    public enum Range: Equatable {
        case allTime
        /// Visited at or after the date.
        case since(Date)
        /// Visited before the date.
        case before(Date)

        public func contains(_ date: Date) -> Bool {
            switch self {
            case .allTime: return true
            case .since(let d): return date.isAtOrAfter(d)
            case .before(let d): return date < d
            }
        }
    }

    /// The history the dialog deletes, or nil when history isn't among what it deletes.
    /// `timePeriod` is browsing_data::TimePeriod.
    public static func historyRange(dataTypes: [String], timePeriod: Int, now: Date) -> Range? {
        guard dataTypes.contains(historyDataType) else { return nil }
        return range(timePeriod: timePeriod, now: now)
    }

    /// What the dialog's Delete data takes from the same folder's WebKit store too (#1753): the sites that open in
    /// Safari's engine (docs/protected-media.md) keep their cookies and storage there, one store per Chromium folder
    /// (a profile's or a container's), so "Cookies and other site data" and "Cached images and files" empty both.
    public enum WebKitKind: Hashable, Sendable {
        /// Cookies, storage, databases, service workers, media keys: Chrome's SITE_DATA (and HOSTED_APPS_DATA).
        case siteData
        /// The disk and memory caches: Chrome's CACHE.
        case cache
    }

    public struct WebKitClear: Equatable, Sendable {
        public var kinds: Set<WebKitKind>
        /// WebKit removes what changed at or after this date (`removeData(ofTypes:modifiedSince:)`).
        public var since: Date
        public init(kinds: Set<WebKitKind>, since: Date) {
            self.kinds = kinds
            self.since = since
        }
    }

    /// The WebKit side of the dialog's Delete data, or nil when it deletes nothing WebKit keeps (history, downloads,
    /// autofill, site settings) or "Older than 30 days": WebKit can only delete what changed since a date, and taking
    /// newer data than the person picked would be worse than leaving the older.
    public static func webKitClear(dataTypes: [String], timePeriod: Int, now: Date) -> WebKitClear? {
        var kinds: Set<WebKitKind> = []
        if dataTypes.contains("browser.clear_data.cookies") || dataTypes.contains("browser.clear_data.hosted_apps_data") {
            kinds.insert(.siteData)
        }
        if dataTypes.contains("browser.clear_data.cache") { kinds.insert(.cache) }
        guard !kinds.isEmpty else { return nil }
        switch range(timePeriod: timePeriod, now: now) {
        case .allTime?: return WebKitClear(kinds: kinds, since: .distantPast)
        case .since(let d)?: return WebKitClear(kinds: kinds, since: d)
        case .before?, nil: return nil
        }
    }

    public static func webKitClear(messageJSON: String, now: Date) -> WebKitClear? {
        guard let (types, period) = arguments(messageJSON) else { return nil }
        return webKitClear(dataTypes: types, timePeriod: period, now: now)
    }

    /// browsing_data::TimePeriod as a range of dates.
    static func range(timePeriod: Int, now: Date) -> Range? {
        let day: TimeInterval = 86400
        switch timePeriod {
        case 0: return .since(now.addingTimeInterval(-3600))  // LAST_HOUR
        case 1: return .since(now.addingTimeInterval(-day))  // LAST_DAY
        case 2: return .since(now.addingTimeInterval(-7 * day))  // LAST_WEEK
        case 3: return .since(now.addingTimeInterval(-28 * day))  // FOUR_WEEKS
        case 4: return .allTime  // ALL_TIME
        case 5: return .before(now.addingTimeInterval(-30 * day))  // OLDER_THAN_30_DAYS
        case 6: return .since(now.addingTimeInterval(-15 * 60))  // LAST_15_MINUTES
        default: return nil
        }
    }

    /// The message's arguments after the callback id, as the page hands them over (JSON).
    public static func historyRange(messageJSON: String, now: Date) -> Range? {
        guard let (types, period) = arguments(messageJSON) else { return nil }
        return historyRange(dataTypes: types, timePeriod: period, now: now)
    }

    /// The data types and time period the page hands over.
    static func arguments(_ messageJSON: String) -> ([String], Int)? {
        guard let data = messageJSON.data(using: .utf8),
              let args = try? JSONSerialization.jsonObject(with: data) as? [Any], args.count == 2,
              let types = args[0] as? [String], let period = args[1] as? Int else { return nil }
        return (types, period)
    }

    /// History and learned signals without `range`. Cra keeps a page's last visit only, so a
    /// page last visited inside the range goes with all its visits. Learned picks of pages that
    /// went go too, all of them for all time, and so do tab switches inside the range.
    public static func clearing(_ range: Range, history: [String: HistoryEntry],
                                ranking: RankingData) -> (history: [String: HistoryEntry], ranking: RankingData) {
        let kept = history.filter { !range.contains($0.value.lastVisit) }
        var r = ranking
        r.clearSelections(range, removedURLs: Set(history.keys).subtracting(kept.keys))
        return (kept, r)
    }

    /// Only `profile`'s, the one whose data Chrome deleted: a page visited on others too stays theirs, and their pages,
    /// picks and tabs (`ownsTab` false) are left alone. An entry saved before Cra kept profiles is suggested on every
    /// one, and goes.
    public static func clearing(_ range: Range, on profile: UUID?, history: [String: HistoryEntry], ranking: RankingData,
                                ownsTab: (UUID) -> Bool) -> (history: [String: HistoryEntry], ranking: RankingData) {
        var kept = history
        var forgotten = Set<String>()
        for (url, entry) in history where range.contains(entry.lastVisit) && CommandBarProfileScope.suggests(entry, on: profile) {
            forgotten.insert(url)
            let others = (entry.profiles ?? []).filter { $0 != CommandBarProfileScope.key(profile) }
            if others.isEmpty { kept[url] = nil } else { kept[url]?.profiles = others }
        }
        var r = ranking
        r.queriesToSelected = r.queriesToSelected.filter { pick in
            // For all time, a pick of a page that is in no history (an open tab's) goes as well.
            !forgotten.contains(pick.value) && (range != .allTime || kept[pick.value] != nil)
        }
        for (tab, dates) in r.recentlySwitchedToTabs where ownsTab(tab) {
            let left = dates.filter { !range.contains($0) }
            r.recentlySwitchedToTabs[tab] = left.isEmpty ? nil : left
        }
        return (kept, r)
    }

    /// The archive without the tabs closed inside `range`. The command bar lists archived tabs
    /// ("Archived 7 days ago"), so they go with the history, as Chrome's recently closed tabs do.
    /// Reported on X, 2 Nov 2026: results from 7 or 8 days ago stayed after the history was cleared.
    /// Only those the bar suggests on `profile` go (CommandBarProfileScope); the other profiles' stay in the archive.
    public static func keptArchive(_ archive: [ArchivedItem], clearing range: Range, on profile: UUID?,
                                   spaceProfile: (UUID) -> UUID??) -> [ArchivedItem] {
        archive.filter { entry in
            !range.contains(entry.archivedAt) || !CommandBarProfileScope.suggests(entry, spaceProfile: spaceProfile, on: profile)
        }
    }
}

public extension RankingData {
    mutating func clearSelections(_ range: BrowsingDataClear.Range, removedURLs: Set<String>) {
        queriesToSelected = queriesToSelected.filter { query, target in
            range != .allTime && !removedURLs.contains(target) && querySelectedAt?[query].map(range.contains) != true
        }
        querySelectedAt = querySelectedAt?.filter { queriesToSelected[$0.key] != nil }
        recentlySwitchedToTabs = recentlySwitchedToTabs.mapValues { $0.filter { !range.contains($0) } }.filter { !$0.value.isEmpty }
    }
}
