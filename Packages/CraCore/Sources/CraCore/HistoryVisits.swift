import Foundation

/// Which addresses Cra's own history (history.json) keeps as pages for ⌘T, as Chromium's does for the profile's (#2928).
/// A link opened from Gmail goes through https://www.google.com/url?q=…, which only sends the page on: ⌘T offered that
/// address beside the page it led to. The engine leaves such addresses out of its search (engine/chromium/cra/history.mm).
public enum HistoryVisits {
    /// Whether a load that ended with HTTP `statusCode` (0: no HTTP) is a visit. Chromium hides an address that answered
    /// with an error from the omnibox until it loads well (HistoryTabHelper::CreateHistoryAddPageArgs).
    public static func counts(statusCode: Int) -> Bool {
        !(400..<600).contains(statusCode)
    }

    /// The visits of a row of another Chromium browser's `urls`, as SQL. Chromium counts a visit for every address of a
    /// redirect and marks the one it ended on (PAGE_TRANSITION_CHAIN_END), the only one chrome://history lists: an
    /// address that sent the page on at least half the time was no page, so it has none, as in the engine's search
    /// (SendsOn in history.mm). A row whose visits expired keeps its count: nothing says it was a redirect.
    /// `marksRedirects`: whether the database has the `visits` that say so.
    static func chromiumVisits(marksRedirects: Bool) -> String {
        guard marksRedirects else { return "visit_count" }
        return """
            CASE WHEN (SELECT SUM(CASE WHEN v.transition & 0x20000000 THEN -1 ELSE 1 END) FROM main.visits v WHERE v.url = urls.id) >= 0
              THEN 0 ELSE visit_count END
            """
    }

    /// The columns of `visits` that `chromiumVisits` reads.
    public static let redirectColumns: Set<String> = ["url", "transition"]
}
