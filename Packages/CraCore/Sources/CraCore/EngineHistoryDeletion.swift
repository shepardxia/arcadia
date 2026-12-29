import Foundation

/// What the engine says was deleted of a profile's Chromium history, on Chrome's own pages or by an extension
/// (chrome.history.deleteUrl, deleteRange and deleteAll, GitHub #2934). Cra hears of the first from the pages too
/// (DeletedHistoryPages, BrowsingDataClear): hearing of a deletion twice changes nothing more.
public enum EngineHistoryDeletion: Equatable {
    /// All of it, or all since or before a time, as Delete browsing data clears it.
    case cleared(BrowsingDataClear.Range)
    /// A time that ended before now, its end left out, and the pages that had no other visit. A page that has one stays,
    /// so what Chromium has left decides (DeletedHistoryPages).
    case between(Date, Date, pages: [String])
    /// These pages, which may have visits left too.
    case pages([String])

    /// - Parameters:
    ///   - timed: a time was cleared, from `begin` to `end`; nil for no limit on that side.
    ///   - only: the pages it was cleared for; nil for every page.
    ///   - deleted: the pages Chromium has nothing left of. It lists none when it deletes everything.
    /// Nil when nothing in it is Cra's to forget.
    public init?(timed: Bool, begin: Date?, end: Date?, only: [String]?, deleted: [String], now: Date) {
        guard timed, only == nil else {
            let pages = Set(deleted).union(timed ? only ?? [] : [])
            guard !pages.isEmpty else { return nil }
            self = .pages(pages.sorted())
            return
        }
        // An extension that means "ever" may count from 1970 (chrome.history's times are milliseconds since then).
        let from = begin.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
        let to = end.flatMap { $0 < now ? $0 : nil }
        switch (from, to) {
        case (nil, nil): self = .cleared(.allTime)
        case (let from?, nil): self = .cleared(.since(from))
        case (nil, let to?): self = .cleared(.before(to))
        case (let from?, let to?): self = .between(from, to, pages: deleted.sorted())
        }
    }

    /// The pages to ask Chromium about, of those in Cra's `history`: the ones named, and for a time that ended, the ones
    /// `profile` last visited in it. Empty when a whole range goes without asking.
    public func pages(in history: [String: HistoryEntry], on profile: UUID?) -> [String] {
        switch self {
        case .cleared: return []
        case .pages(let urls): return urls
        case .between(let from, let to, let urls):
            let inside = history.values.filter { $0.lastVisit.isAtOrAfter(from) && $0.lastVisit < to && CommandBarProfileScope.suggests($0, on: profile) }
            return Set(urls).union(inside.map(\.url)).sorted()
        }
    }
}
