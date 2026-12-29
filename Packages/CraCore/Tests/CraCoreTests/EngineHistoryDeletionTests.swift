import CraCore
import Foundation
import Testing

/// History an extension deletes stayed in the command bar (#2934): what the engine says of it, and what Cra forgets then.
@Suite struct EngineHistoryDeletionTests {
    private let now = Date(timeIntervalSince1970: 2_000_000)
    private func time(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }

    private func told(timed: Bool = true, begin: Double? = nil, end: Double? = nil, only: [String]? = nil, deleted: [String] = []) -> EngineHistoryDeletion? {
        EngineHistoryDeletion(timed: timed, begin: begin.map(time), end: end.map(time), only: only, deleted: deleted, now: now)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2934")) func whatAnExtensionDeletesIsForgotten() {
        // deleteAll, then deleteUrl.
        #expect(told() == .cleared(.allTime))
        #expect(told(timed: false, deleted: ["https://b.example/", "https://a.example/"]) == .pages(["https://a.example/", "https://b.example/"]))
        // deleteRange: ever, since, until, and a time that ended.
        #expect(told(begin: 0, end: 9_000_000) == .cleared(.allTime))
        #expect(told(begin: 1_000_000, end: 2_000_000) == .cleared(.since(time(1_000_000))))
        #expect(told(begin: 0, end: 1_000_000) == .cleared(.before(time(1_000_000))))
        #expect(told(begin: 1_000_000, end: 1_500_000, deleted: ["https://a.example/"])
            == .between(time(1_000_000), time(1_500_000), pages: ["https://a.example/"]))
    }

    /// A time cleared for some pages (Clear-Site-Data, a site's data): the others visited then stay.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2934")) func aTimeClearedForSomePagesIsThoseAlone() {
        #expect(told(only: ["https://a.example/"]) == .pages(["https://a.example/"]))
        #expect(told(begin: 1_000_000, only: ["https://b.example/"], deleted: ["https://a.example/"]) == .pages(["https://a.example/", "https://b.example/"]))
        #expect(told(only: []) == nil)
        #expect(told(timed: false) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2934")) func aTimeThatEndedAsksOfThePagesLastVisitedInIt() throws {
        let work = UUID()
        func entry(_ url: String, _ at: Double, _ profiles: [String]?) -> (String, HistoryEntry) {
            var e = HistoryEntry(url: url, title: "", lastVisit: time(at), visitCount: 1)
            e.profiles = profiles
            return (url, e)
        }
        let history = Dictionary(uniqueKeysWithValues: [
            entry("before", 999_999, ["default"]), entry("first", 1_000_000, ["default"]), entry("old", 1_200_000, nil),
            entry("end", 1_500_000, ["default"]), entry("work", 1_200_000, [work.uuidString]),
        ])
        let between = try #require(told(begin: 1_000_000, end: 1_500_000, deleted: ["gone"]))
        #expect(between.pages(in: history, on: nil) == ["first", "gone", "old"])
        #expect(between.pages(in: history, on: work) == ["gone", "old", "work"])
        #expect(EngineHistoryDeletion.pages(["gone"]).pages(in: history, on: nil) == ["gone"])
        #expect(EngineHistoryDeletion.cleared(.allTime).pages(in: history, on: nil).isEmpty)
    }
}
