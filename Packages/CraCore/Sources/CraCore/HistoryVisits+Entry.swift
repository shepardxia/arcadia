import Foundation

extension HistoryVisits {
    /// `entry` once its last visit is taken back: the page's script sent the tab on in its place (location.replace), so
    /// the visit goes on to the next page, as Chromium's does (HistoryBackend::AddPage). nil when nothing is left of it.
    /// An address typed in the bar keeps its entry, for the completion of what was typed (TypedCompletion).
    public static func takingBackVisit(_ entry: HistoryEntry) -> HistoryEntry? {
        var e = entry
        e.visitCount = max(0, e.visitCount - 1)
        return e.visitCount == 0 && (e.typedCount ?? 0) == 0 ? nil : e
    }
}

extension HistoryEntry {
    /// Whether ⌘T lists this address among the visited pages. One typed in the bar has its entry before it loads; when it
    /// only sent the page on, or answered with an error, it never was a page. The page it led to is listed instead.
    public var listsAsPage: Bool { visitCount > 0 }

    /// Whether the bar completes a site's name to this typed address (TypedCompletion). A pasted youtu.be link counts as
    /// typed there, and "youtu" completed to it, though it only leads to the video. A site's own address still completes
    /// wherever it leads: "gm" to gmail.com. So does one whose page loaded under another spelling, as "reddit.com/r/mac"
    /// does with www. and a slash (`isPage`: whether an address was a page).
    public func completesName(isPage: (String) -> Bool) -> Bool {
        if listsAsPage { return true }
        guard var c = URLComponents(string: url), let host = c.host else { return false }
        if c.path.isEmpty || c.path == "/", c.query == nil { return true }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = c.path.hasSuffix("/") ? String(c.path.dropLast()) : c.path
        for scheme in ["https", "http"] {
            for host in ["www." + bare, bare] {
                for path in [path, path + "/"] {
                    (c.scheme, c.host, c.path) = (scheme, host, path)
                    if let other = c.string, other != url, isPage(other) { return true }
                }
            }
        }
        return false
    }
}
