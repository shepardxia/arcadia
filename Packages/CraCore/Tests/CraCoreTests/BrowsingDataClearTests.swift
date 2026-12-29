import CraCore
import Foundation
import Testing

/// Chrome's Delete browsing data dialog also clears the command bar's history.
struct BrowsingDataClearTests {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let history = BrowsingDataClear.historyDataType

    static let periods: [(Int, Double)] = [(6, 900), (0, 3600), (1, 86400), (2, 604_800), (3, 2_419_200)]

    @Test(arguments: periods)
    func recentPeriods(period: Int, seconds: Double) {
        #expect(BrowsingDataClear.historyRange(dataTypes: [history], timePeriod: period, now: now) == .since(now.addingTimeInterval(-seconds)))
    }

    @Test func allTimeAndOlderThan30Days() {
        #expect(BrowsingDataClear.historyRange(dataTypes: [history], timePeriod: 4, now: now) == .allTime)
        #expect(BrowsingDataClear.historyRange(dataTypes: [history], timePeriod: 5, now: now) == .before(now.addingTimeInterval(-30 * 86400)))
        #expect(BrowsingDataClear.historyRange(dataTypes: [history], timePeriod: 99, now: now) == nil)
    }

    /// Only cookies and cache: the command bar keeps its history.
    @Test func historyNotTicked() {
        #expect(BrowsingDataClear.historyRange(dataTypes: ["browser.clear_data.cookies", "browser.clear_data.cache"], timePeriod: 4, now: now) == nil)
    }

    /// What the page hands over: the message's arguments after the callback id.
    @Test func fromTheMessage() {
        let json = #"[["browser.clear_data.browsing_history","browser.clear_data.cookies"],1]"#
        #expect(BrowsingDataClear.historyRange(messageJSON: json, now: now) == .since(now.addingTimeInterval(-86400)))
        #expect(BrowsingDataClear.historyRange(messageJSON: #"[["browser.clear_data.cache"],4]"#, now: now) == nil)
        #expect(BrowsingDataClear.historyRange(messageJSON: "null", now: now) == nil)
        #expect(BrowsingDataClear.historyRange(messageJSON: #"[[],"x"]"#, now: now) == nil)
    }

    /// What the dialog's Delete data takes from the same folder's WebKit store, for the sites that open in Safari's engine
    /// (#1753, @tonibiocic's tests on 1.0, Discussion #1749): Clear Data… on a container left their cookies.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1753"))
    func webKitClearFollowsTheDialog() {
        let cookies = "browser.clear_data.cookies", cache = "browser.clear_data.cache"
        #expect(BrowsingDataClear.webKitClear(dataTypes: [cookies], timePeriod: 4, now: now)
                == .init(kinds: [.siteData], since: .distantPast))
        #expect(BrowsingDataClear.webKitClear(dataTypes: [cache, history], timePeriod: 0, now: now)
                == .init(kinds: [.cache], since: now.addingTimeInterval(-3600)))
        #expect(BrowsingDataClear.webKitClear(dataTypes: [cookies, cache, "browser.clear_data.hosted_apps_data"], timePeriod: 6, now: now)
                == .init(kinds: [.siteData, .cache], since: now.addingTimeInterval(-900)))
        // Site data of installed web apps is site data in WebKit too.
        #expect(BrowsingDataClear.webKitClear(dataTypes: ["browser.clear_data.hosted_apps_data"], timePeriod: 4, now: now)?.kinds == [.siteData])
        // Nothing WebKit keeps: history, downloads, autofill, site settings.
        #expect(BrowsingDataClear.webKitClear(dataTypes: [history, "browser.clear_data.download_history", "browser.clear_data.form_data",
                                                          "browser.clear_data.site_settings"], timePeriod: 4, now: now) == nil)
        // WebKit deletes what changed since a date, never only what's older: "Older than 30 days" leaves it, rather than take
        // the newer data the person meant to keep.
        #expect(BrowsingDataClear.webKitClear(dataTypes: [cookies], timePeriod: 5, now: now) == nil)
        #expect(BrowsingDataClear.webKitClear(dataTypes: [cookies], timePeriod: 99, now: now) == nil)
        #expect(BrowsingDataClear.webKitClear(messageJSON: #"[["browser.clear_data.cookies"],2]"#, now: now)
                == .init(kinds: [.siteData], since: now.addingTimeInterval(-604_800)))
        #expect(BrowsingDataClear.webKitClear(messageJSON: "null", now: now) == nil)
    }

    @Test func lastHourDropsWhatWasVisitedInIt() {
        let old = HistoryEntry(url: "https://old.example/", title: "Old", lastVisit: now.addingTimeInterval(-7200), visitCount: 3)
        let new = HistoryEntry(url: "https://new.example/", title: "New", lastVisit: now.addingTimeInterval(-60), visitCount: 1)
        let tab = UUID()
        let ranking = RankingData(recentlySwitchedToTabs: [tab: [now.addingTimeInterval(-7200), now.addingTimeInterval(-60)], UUID(): [now]],
                                  queriesToSelected: ["old": old.url, "new": new.url], commandUsage: ["settings": 2])
        let out = BrowsingDataClear.clearing(.since(now.addingTimeInterval(-3600)), on: nil, history: [old.url: old, new.url: new], ranking: ranking, ownsTab: { _ in true })
        #expect(Array(out.history.keys) == [old.url])
        #expect(out.ranking.queriesToSelected == ["old": old.url])
        #expect(out.ranking.recentlySwitchedToTabs == [tab: [now.addingTimeInterval(-7200)]])
        #expect(out.ranking.commandUsage == ["settings": 2])
    }

    /// All time also forgets picks of pages that are open tabs (not in history at all).
    @Test func allTimeClearsEverything() {
        let e = HistoryEntry(url: "https://a.example/", title: "A", lastVisit: now, visitCount: 9)
        let ranking = RankingData(recentlySwitchedToTabs: [UUID(): [now]], queriesToSelected: ["a": e.url, "yt": "https://www.youtube.com/"])
        let out = BrowsingDataClear.clearing(.allTime, on: nil, history: [e.url: e], ranking: ranking, ownsTab: { _ in true })
        #expect(out.history.isEmpty)
        #expect(out.ranking.queriesToSelected.isEmpty)
        #expect(out.ranking.recentlySwitchedToTabs.isEmpty)
    }

    @Test func olderThan30DaysKeepsRecentPages() {
        let old = HistoryEntry(url: "https://old.example/", title: "Old", lastVisit: now.addingTimeInterval(-40 * 86400), visitCount: 1)
        let new = HistoryEntry(url: "https://new.example/", title: "New", lastVisit: now, visitCount: 1)
        let out = BrowsingDataClear.clearing(.before(now.addingTimeInterval(-30 * 86400)), on: nil, history: [old.url: old, new.url: new], ranking: RankingData(), ownsTab: { _ in true })
        #expect(Array(out.history.keys) == [new.url])
    }

    /// Archived tabs show in the command bar ("Archived 7 days ago"): those closed in the range go.
    @Test func archivedTabsInTheRangeGo() {
        func archived(_ daysAgo: Double) -> ArchivedItem {
            ArchivedItem(archivedAt: now.addingTimeInterval(-daysAgo * 86400), reason: .manual, sourceSpaceID: nil, wasPinned: false,
                         item: .tab("https://\(Int(daysAgo)).example/", parent: nil))
        }
        let archive = [archived(0.01), archived(3), archived(8), archived(40)]
        #expect(BrowsingDataClear.keptArchive(archive, clearing: .since(now.addingTimeInterval(-7 * 86400)), on: nil, spaceProfile: { _ in nil }) == Array(archive[2...]))
        #expect(BrowsingDataClear.keptArchive(archive, clearing: .before(now.addingTimeInterval(-30 * 86400)), on: nil, spaceProfile: { _ in nil }) == Array(archive[..<3]))
        #expect(BrowsingDataClear.keptArchive(archive, clearing: .allTime, on: nil, spaceProfile: { _ in nil }).isEmpty)
    }

    /// Chrome deletes one profile's data; the others' history, picks and tab switches stay. Before, clearing one profile
    /// emptied the command bar of every profile.
    @Test(arguments: [BrowsingDataClear.Range.allTime, .since(Date(timeIntervalSince1970: 0))])
    func onlyTheClearedProfilesHistoryGoes(_ range: BrowsingDataClear.Range) {
        let work = UUID(), workKey = CommandBarProfileScope.key(work), home = CommandBarProfileScope.key(nil)
        func page(_ name: String, _ profiles: [String]?) -> HistoryEntry {
            var e = HistoryEntry(url: "https://\(name).example/", title: name, lastVisit: now, visitCount: 1)
            e.profiles = profiles
            return e
        }
        let pages = [page("home", [home]), page("work", [workKey]), page("both", [home, workKey]), page("old", nil)]
        let history = Dictionary(uniqueKeysWithValues: pages.map { ($0.url, $0) })
        let homeTab = UUID(), workTab = UUID()
        let ranking = RankingData(recentlySwitchedToTabs: [homeTab: [now], workTab: [now]],
                                  queriesToSelected: ["h": pages[0].url, "w": pages[1].url, "b": pages[2].url, "o": pages[3].url])
        let out = BrowsingDataClear.clearing(range, on: work, history: history, ranking: ranking, ownsTab: { $0 == workTab })
        #expect(Set(out.history.keys) == [pages[0].url, pages[2].url], "a page from before profiles were kept is in every bar, and goes")
        #expect(out.history[pages[2].url]?.profiles == [home], "a page of both stays the other's")
        #expect(out.ranking.queriesToSelected == ["h": pages[0].url])
        #expect(out.ranking.recentlySwitchedToTabs == [homeTab: [now]])
    }

    /// The archive is every profile's, with no copy anywhere else: only the cleared profile's tabs leave it.
    @Test func onlyTheClearedProfilesArchivedTabsGo() {
        let work = UUID(), homeSpace = UUID(), workSpace = UUID()
        func archived(_ name: String, from space: UUID?) -> ArchivedItem {
            ArchivedItem(archivedAt: now, reason: .manual, sourceSpaceID: space, wasPinned: false, item: .tab("https://\(name).example/", parent: nil))
        }
        let archive = [archived("home", from: homeSpace), archived("work", from: workSpace), archived("little", from: nil)]
        func left(on profile: UUID?) -> [ArchivedItem] {
            BrowsingDataClear.keptArchive(archive, clearing: .allTime, on: profile, spaceProfile: { $0 == workSpace ? .some(work) : .some(nil) })
        }
        #expect(left(on: work) == [archive[0]], "a Little Window's page of no known profile is in every bar, and goes")
        #expect(left(on: nil) == [archive[1]])
    }
}
