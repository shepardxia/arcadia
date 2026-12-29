import CraCore
import Foundation
import SQLite3
import Testing

/// ⌘T doesn't suggest an address that only sent the page on, nor one that answered with an error (#2928).
struct HistoryVisitsTests {
    private func entry(_ url: String, visits: Int, typed: Int? = nil) -> HistoryEntry {
        var e = HistoryEntry(url: url, title: "Page", lastVisit: Date(timeIntervalSince1970: 1_760_000_000), visitCount: visits)
        e.typedCount = typed
        return e
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2928"), arguments: [
        (0, true), (200, true), (204, true), (304, true), (399, true), (400, false), (404, false), (503, false), (599, false),
    ])
    func anErrorIsNoVisit(status: Int, counts: Bool) {
        #expect(HistoryVisits.counts(statusCode: status) == counts)
    }

    /// The only visit takes the entry with it; other visits and a typed address stay, with everything else as it was.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2928"))
    func aPageThatSentTheTabOnLosesThatVisit() {
        let hop = "https://www.google.com/url?q=https://github.com/crabrowser/cra"
        #expect(HistoryVisits.takingBackVisit(entry(hop, visits: 1)) == nil)
        #expect(HistoryVisits.takingBackVisit(entry(hop, visits: 0)) == nil)
        #expect(HistoryVisits.takingBackVisit(entry(hop, visits: 4)) == entry(hop, visits: 3))
        #expect(HistoryVisits.takingBackVisit(entry(hop, visits: 1, typed: 2)) == entry(hop, visits: 0, typed: 2))
    }

    /// An address that never was a page isn't listed, a site's own ("youtu.be") neither; every visited page is.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2928"), arguments: [
        ("https://www.google.com/url?q=https://github.com/crabrowser/cra", 0, false),
        ("https://example.com/gone", 0, false),
        ("https://example.com/?next=%2Fhome", 0, false),
        ("https://youtu.be/", 0, false),
        ("https://youtu.be/KQ6zr6kCPj8", 0, false),
        ("https://www.google.com/url?q=https://github.com/crabrowser/cra", 1, true),
        ("https://example.com/page", 3, true),
    ])
    func onlyPagesAreListed(url: String, visits: Int, listed: Bool) {
        #expect(entry(url, visits: visits, typed: 1).listsAsPage == listed)
    }

    /// "youtu" completed to a pasted youtu.be link, which only leads to the video. What a site's name completes to is a
    /// page, the same page under another spelling (typed "reddit.com/r/mac", loaded with www. and a slash), or a site's
    /// own address, wherever it leads ("gmail.com").
    @Test(.bug("https://github.com/crabrowser/cra/issues/2928"), arguments: [
        ("https://youtu.be/KQ6zr6kCPj8", 0, false),
        ("https://www.google.com/url?q=https://github.com/crabrowser/cra", 0, false),
        ("https://youtu.be/KQ6zr6kCPj8", 1, true),
        ("https://gmail.com/", 0, true),
        ("https://gmail.com", 0, true),
        ("https://reddit.com/r/mac", 0, true),
        ("http://www.reddit.com/r/mac/", 0, true),
        ("https://reddit.com/r/macapps", 0, false),
    ])
    func aSitesNameCompletesToAPageOrItsOwnAddress(url: String, visits: Int, completes: Bool) {
        let pages: Set = ["https://www.reddit.com/r/mac/", "https://www.youtube.com/watch?v=KQ6zr6kCPj8"]
        #expect(entry(url, visits: visits, typed: 1).completesName(isPage: pages.contains) == completes)
    }

    /// Another browser's history keeps every address of a redirect as visited, and marks the visit the chain ended on.
    /// The import brings those that sent the page on without visits, as if typed here.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2928"))
    func theImportKnowsWhichAddressesSentThePageOn() {
        var db: OpaquePointer?
        sqlite3_open(":memory:", &db)
        defer { sqlite3_close(db) }
        let end = 0x2000_0000
        let made = sqlite3_exec(db, """
            CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER,
                               last_visit_time INTEGER, hidden INTEGER);
            CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, transition INTEGER);
            INSERT INTO urls VALUES (1, 'https://youtu.be/a', 'Video', 2, 2, 5, 0), (2, 'https://www.youtube.com/watch?v=a', 'Video', 2, 0, 4, 0),
              (3, 'https://gmail.com/', 'Inbox', 9, 9, 3, 0), (4, 'https://expired.example/', 'Old', 6, 1, 2, 0),
              (5, 'https://mostly.example/', 'Mostly a page', 3, 1, 1, 0);
            INSERT INTO visits (url, transition) VALUES (1, 1), (1, 1), (2, \(end)), (2, \(end | 0x4000_0000)), (3, 1), (3, \(end)),
              (5, 1), (5, \(end)), (5, \(end - 0x8000_0000));
            """, nil, nil, nil)
        #expect(made == SQLITE_OK)
        func visits(_ sql: String) -> [String: Int] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(statement) }
            var out: [String: Int] = [:]
            while sqlite3_step(statement) == SQLITE_ROW {
                for i in 0..<sqlite3_column_count(statement) where String(cString: sqlite3_column_name(statement, i)) == "visit_count" {
                    out[String(cString: sqlite3_column_text(statement, 0))] = Int(sqlite3_column_int(statement, i))
                }
            }
            return out
        }
        let typed = visits(ImportedTypedHistory.query(marksRedirects: true))
        #expect(typed == ["https://youtu.be/a": 0, "https://gmail.com/": 0, "https://expired.example/": 6, "https://mostly.example/": 3],
                "typed addresses all come, the ones that sent the page on without visits; no visit left says nothing")
        #expect(visits(ImportedVisitHistory.query(marksRedirects: true)).filter { $0.value > 0 }.keys.sorted()
                == ["https://expired.example/", "https://mostly.example/", "https://www.youtube.com/watch?v=a"])
        #expect(visits(ImportedTypedHistory.query(marksRedirects: false))["https://youtu.be/a"] == 2, "a history without the marks, as it counts them")

        #expect(sqlite3_exec(db, WholeHistoryImport.copyChromium(into: "main", marksRedirects: true), nil, nil, nil) == SQLITE_OK)
        #expect(visits(WholeHistoryImport.engineQuery).keys.sorted()
                == ["https://expired.example/", "https://mostly.example/", "https://www.youtube.com/watch?v=a"], "and the whole history's")
    }
}
