import Foundation

/// The searches made on a site before, while Tab's site search is on (#2478), as in Arc (two recordings of 1.167.1): those
/// that begin with what is typed are above it, and the first of them completes it. Settings ▸ Design ▸ Command
/// bar ▸ "Past searches in site search" turns it off. They are read back from the addresses in the profile's history with
/// the site's own search address, so nothing more is kept, and what is deleted from history is gone here too.
public struct SiteSearchHistory: Equatable, Sendable {
    /// Where the site's search address holds the words.
    private enum Place: Equatable, Sendable {
        case parameter(String)
        case path(prefix: String, plusIsSpace: Bool)
        case fragment(prefix: String)
    }

    private let place: Place
    private let hosts: Set<String>
    private let port: Int?
    private let path: String

    /// Nil for a site whose searches can't be told from its other pages: words right after the host
    /// ("https://github.com/%s"), and ChatGPT, whose questions Arc lists nothing for.
    public init?(_ site: SiteSearch) {
        let mark = "cra0words0"
        guard site != ChatGPTCommandBar.site, let search = URLComponents(string: site.searchURL(mark)),
              let host = search.host?.lowercased(), !host.isEmpty else { return nil }
        // Chromium saves internationalized names in Punycode. The history can also hold their display spelling.
        let name = Self.bare(host)
        let ascii = Self.bare(search.encodedHost?.lowercased() ?? host)
        hosts = [name, "www." + name, ascii, "www." + ascii]
        port = Self.nonDefaultPort(search)
        let path = search.percentEncodedPath
        if let name = search.percentEncodedQueryItems?.first(where: { $0.value == mark })?.name {
            place = .parameter(name)
            self.path = Self.trimmed(path)
        } else if let at = path.range(of: mark), at.upperBound == path.endIndex || path[at.upperBound] == "/",
                  !Self.trimmed(String(path[..<at.lowerBound])).isEmpty {
            let prefix = String(path[..<at.lowerBound])
            // Maps rewrites spaces to + in its searches, places and directions. Match the search address, since a keyword can
            // be renamed or reused.
            let maps = prefix.hasPrefix("/maps/") && port == nil && Self.isGoogleMapsHost(name)
            place = .path(prefix: prefix, plusIsSpace: maps)
            self.path = ""
        } else if let fragment = search.percentEncodedFragment, let at = fragment.range(of: mark), at.lowerBound > fragment.startIndex {
            place = .fragment(prefix: String(fragment[..<at.lowerBound]))
            self.path = Self.trimmed(path)
        } else {
            return nil
        }
    }

    /// The words `address` searched the site for; nil when it isn't one of the site's searches.
    public func words(in address: String) -> String? {
        // Most of a history is on other sites: they go before the address is taken apart.
        guard let scheme = ["https://", "http://"].first(where: address.hasPrefix) else { return nil }
        let rest = address.dropFirst(scheme.count)
        guard hosts.contains(where: rest.hasPrefix),
              let page = URLComponents(string: address), let host = page.host?.lowercased(),
              hosts.contains(host), Self.nonDefaultPort(page) == port else { return nil }
        let raw: Substring?
        switch place {
        case .parameter(let name):
            guard Self.trimmed(page.percentEncodedPath) == path else { return nil }
            raw = page.percentEncodedQueryItems?.first { $0.name == name }?.value.map { Substring($0) }
        case .path(let prefix, _):
            guard page.percentEncodedPath.hasPrefix(prefix) else { return nil }
            raw = page.percentEncodedPath.dropFirst(prefix.count).prefix { $0 != "/" }
        case .fragment(let prefix):
            guard Self.trimmed(page.percentEncodedPath) == path, let fragment = page.percentEncodedFragment, fragment.hasPrefix(prefix) else { return nil }
            raw = fragment.dropFirst(prefix.count).prefix { $0 != "/" }
        }
        guard let raw else { return nil }
        // Replace + before percent decoding so %2B always stays a literal plus.
        let encoded: String
        switch place {
        case .path(_, false): encoded = String(raw)
        case .path, .parameter, .fragment: encoded = raw.replacingOccurrences(of: "+", with: " ")
        }
        guard let words = encoded.removingPercentEncoding?
            .split(whereSeparator: \.isWhitespace).joined(separator: " "), !words.isEmpty, words.count <= Self.longest else { return nil }
        return words
    }

    /// Maps also uses country domains such as google.ch and google.co.uk. A name like google.com.example isn't one.
    private static func isGoogleMapsHost(_ host: String) -> Bool {
        let domain = host.hasPrefix("maps.") ? String(host.dropFirst(5)) : host
        if domain == "google.com" { return true }
        guard domain.hasPrefix("google."), domain.split(separator: ".").last?.count == 2 else { return false }
        return SiteKey.site(of: "https://\(domain)") == domain
    }

    /// Keep HTTP and HTTPS history together, but not searches from another service on the same host.
    private static func nonDefaultPort(_ address: URLComponents) -> Int? {
        switch (address.scheme?.lowercased(), address.port) {
        case ("http", 80), ("https", 443): nil
        default: address.port
        }
    }

    /// Longer than this is a pasted text or an address of the site's own, not words to search for again.
    static let longest = 120

    /// The past searches round the typed row.
    public struct Rows: Equatable, Sendable {
        /// Above what is typed, the first of them completing it; empty leaves what is typed first.
        public var above: [String]
        /// Under what is typed.
        public var below: [String]

        public init(above: [String], below: [String]) {
            self.above = above
            self.below = below
        }
    }

    /// The past searches for `typed`, the field's text as it is, at most `limit`. Those that begin with it are above it
    /// when the field may complete (`completing`) and can write the rest of the newest after what is in it. Text searched before as it
    /// is stays first itself, so Return never makes a longer search of it.
    public func rows(typed: String, completing: Bool, pages: [(url: String, lastVisit: Date)], limit: Int) -> Rows {
        let wanted = Self.folded(typed.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        guard !wanted.isEmpty, limit > 0 else { return Rows(above: [], below: []) }
        // While reading the history, remember an exact search even if it falls outside the row limit.
        let exact = Self.folded(typed)
        var searchedBefore = false
        let typedWords = wanted.split(separator: " ")
        var found: [String: (words: String, begins: Bool, at: Date)] = [:]
        for page in pages {
            guard let words = words(in: page.url) else { continue }
            let key = Self.folded(words)
            if key == exact { searchedBefore = true }
            guard key != wanted, found[key].map({ page.lastVisit > $0.at }) ?? true else { continue }
            let begins = key.hasPrefix(wanted)
            let own = key.split(separator: " ")
            guard begins || typedWords.allSatisfy({ t in own.contains { UnspacedScript.finds(t, in: $0) } }) else { continue }
            found[key] = (words, begins, page.lastVisit)
        }
        let past = found.sorted { a, b in
            if a.value.begins != b.value.begins { return a.value.begins }
            if a.value.at != b.value.at { return a.value.at > b.value.at }
            return a.key < b.key
        }.prefix(limit)
        guard completing, !searchedBefore, let best = past.first?.value.words,
              best.count > typed.count, best.lowercased().hasPrefix(typed.lowercased()) else {
            return Rows(above: [], below: past.map(\.value.words))
        }
        let above = past.prefix { $0.value.begins }
        return Rows(above: above.map(\.value.words), below: past.dropFirst(above.count).map(\.value.words))
    }

    /// The past searches that `typed` starts, at most `limit`: first those that begin with it, then those where each
    /// typed word begins a word (or stands in one, in a script without spaces), the newest first in both. What is typed itself is left out (it has its own row), and a
    /// search made more than once is listed once, as it was last written.
    public func past(_ typed: String, pages: [(url: String, lastVisit: Date)], limit: Int) -> [String] {
        rows(typed: typed, completing: false, pages: pages, limit: limit).below
    }

    private static func folded(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func bare(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
    private static func trimmed(_ path: String) -> String { path.hasSuffix("/") ? String(path.dropLast()) : path }
}
