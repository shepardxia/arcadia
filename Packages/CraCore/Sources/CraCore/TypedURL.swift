import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What typed text means as an address: the command bar's rule for telling a URL from a search,
/// and the scheme it gets when it has none.
public enum TypedURL {
    private static let dottedHost = #"[\w\-]+(\.[\w\-]+)+\.?"#

    /// A dotted-quad IPv4 address (each octet 0...255), with optional port and path, query or fragment.
    private static func isIPv4(_ t: String) -> Bool {
        guard t.range(of: #"^(\d{1,3}\.){3}\d{1,3}(:\d+)?([/?#]\S*)?$"#, options: .regularExpression) != nil else {
            return false
        }
        let host = t.prefix { !"/:?#".contains($0) }
        return host.split(separator: ".").allSatisfy { UInt8($0) != nil }
    }

    /// The host of "go/docs" or "go/": one word with no dot, then a slash, as a company's link service or intranet has
    /// (#2344). nil for anything else; "24/7" has no letter in its host, so it names none.
    private static func oneWordHost(_ t: String) -> String? {
        guard t.range(of: #"^[\w\-]+/\S*$"#, options: .regularExpression) != nil else { return nil }
        let host = t.prefix { $0 != "/" }
        return host.contains { $0.isLetter } ? host.lowercased() : nil
    }

    /// Kinds of link whose text can be all digits, so what follows the colon is no port: "tel:123" is a number to call.
    private static let schemesWithDigits: Set<String> = ["tel", "sms", "callto", "facetime", "facetime-audio", "mailto", "about", "data",
                                                         "file", "javascript", "blob", "view-source"]

    /// "openwrt:8080" or "nas:5000/admin": a one-word host and a port, a device or a container on the local network, as
    /// Chromium's omnibox reads it (url_fixer.cc HasPort, #3039). "12:30" has no letter, and "a:99999" no port there is.
    /// Not localhost, which has its own rule.
    static func isOneWordHostWithPort(_ t: String) -> Bool {
        guard !isLocalhost(t), t.range(of: #"^[\w\-]+:\d{1,5}([/?#]\S*)?$"#, options: .regularExpression) != nil else { return false }
        let host = t.prefix { $0 != ":" }
        let port = t.dropFirst(host.count + 1).prefix { $0.isNumber }
        return host.contains { $0.isLetter } && !schemesWithDigits.contains(host.lowercased()) && (1...65535).contains(Int(port) ?? 0)
    }

    /// A dotted name only the local network answers for ("nas.local", "router.lan:8080/admin"): no public certificate
    /// exists for one, and Chromium's omnibox never adds HTTPS to it (autocomplete_input.cc ShouldUpgradeToHttps).
    /// "app.localhost" isn't one: it opens over HTTPS (#1248).
    private static func isLocalName(_ t: String) -> Bool {
        guard t.range(of: "^" + dottedHost + #"(:\d+)?([/?#].*)?$"#, options: .regularExpression) != nil else { return false }
        var host = t.prefix { !"/:?#".contains($0) }.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        return LinkSummaryPolicy.hasLocalNetworkSuffix(host)
    }

    /// The one-word hosts whose address was entered in the command bar in `profile`, from history's typed counts:
    /// `looksLikeURL`'s `typedHosts`. Clearing history forgets them.
    public static func typedHosts(in history: some Sequence<HistoryEntry>, on profile: UUID?) -> Set<String> {
        var hosts: Set<String> = []
        for e in history where (e.typedCount ?? 0) > 0 && CommandBarProfileScope.suggests(e, on: profile) {
            guard let host = URLComponents(string: e.url)?.host?.lowercased(), !host.contains("."), oneWordHost(host + "/") != nil else { continue }
            hosts.insert(host)
        }
        return hosts
    }

    /// `typedHosts`: the one-word hosts entered as an address before (`typedHosts(in:on:)`), read only for text that
    /// needs them. As in Chromium's omnibox (autocomplete_input.cc, history_url_provider.cc), "go/docs" is a search,
    /// as "and/or" is, until "go" was entered as an address once; a slash at the end always makes it one ("go/").
    public static func looksLikeURL(_ s: String, filePaths: Bool = true, typedHosts: @autoclosure () -> Set<String> = []) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        if filePaths && isFilePath(t) { return true }
        if t.isEmpty || t.contains(" ") { return false }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil { return true }
        if !isLocalhost(t), let host = oneWordHost(t) { return t.hasSuffix("/") || typedHosts().contains(host) }
        if isLocalhost(t) || isIPv6Address(t) || t.hasPrefix("about:") || t.hasPrefix("view-source:") || t.hasPrefix("data:") || t.hasPrefix("file:") { return true }
        if isIPv4(t) || isOneWordHostWithPort(t) { return true }
        // host.tld[.][:port][/path|?query|#frag]: Chromium opens a host with a known TLD whatever follows it
        // (autocomplete_input.cc), so "example.com?q=1", "example.com#top" and "example.com." are addresses.
        guard t.range(of: "^" + dottedHost + #"(:\d+)?([/?#]\S*)?$"#, options: .regularExpression) != nil else { return false }
        // A top-level domain is never all digits: "3.14" or "chapter-2.16" is a search, as in Chrome (#545).
        // IPv4 addresses matched above.
        let host = t.prefix { !"/:?#".contains($0) }
        let tld = host.split(separator: ".").last ?? ""
        return tld.count > 1 && tld.contains { $0.isLetter }
    }

    public static func fromInput(_ s: String, home: String = NSHomeDirectory()) -> String {
        // cra://settings is Chromium's chrome://settings, as Arc's arc:// is (#944).
        let t = ChromePageAddress.typed(s.trimmingCharacters(in: .whitespaces))
        if isFilePath(t) {
            let path = t.hasPrefix("~") ? home + t.dropFirst() : t
            return URL(fileURLWithPath: path, isDirectory: path.hasSuffix("/")).absoluteString
        }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil { return t }
        // Before the bare-scheme check: "localhost:3000" is a host and port, not a "localhost:" URL.
        // A one-word host answers on the local network or to an extension, over HTTP (#2344), and so
        // does a name on it ("nas.local", #2958).
        if isLocalhost(t) || isIPv6Address(t) || oneWordHost(t) != nil || isOneWordHostWithPort(t) || isIPv4(t) || isLocalName(t) {
            return "http://" + t
        }
        // Before the bare-scheme check: a dotted host and port opens over HTTPS (#1191).
        if t.range(of: "^" + dottedHost + #":\d+([/?#].*)?$"#, options: .regularExpression) != nil {
            return "https://" + t
        }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*:"#, options: .regularExpression) != nil { return t }
        return "https://" + t
    }
    /// Chrome's url_fixer treats absolute and home paths as file addresses (#900).
    private static func isFilePath(_ t: String) -> Bool {
        t.hasPrefix("/") || t == "~" || t.hasPrefix("~/")
    }
    private static func isLocalhost(_ input: String) -> Bool {
        input.range(of: #"^(?:[a-z0-9_-]+\.)*localhost\.?(:\d*)?([/?#].*)?$"#,
                    options: [.regularExpression, .caseInsensitive]) != nil
    }



    private static func isIPv6Address(_ input: String) -> Bool {
        guard input.first == "[", let end = input.firstIndex(of: "]") else { return false }
        var address = in6_addr()
        let literal = String(input[input.index(after: input.startIndex)..<end])
        guard inet_pton(AF_INET6, literal, &address) == 1 else { return false }
        let suffix = input[input.index(after: end)...].prefix { !"/?#".contains($0) }
        return suffix.isEmpty || (suffix.first == ":" && UInt16(suffix.dropFirst()) != nil)
    }

    /// Both choices are available in Arc. An unqualified dotted address with an
    /// unknown suffix starts on Search, unless the user supplied a URL scheme.
    public static func prefersSearch(forAddress input: String, registrySuffixes: Set<String>) -> Bool {
        let typedHost = input.prefix { !":/?#".contains($0) }
        guard typedHost.contains("."), !input.dropFirst(typedHost.count).hasPrefix("://"),
              let host = URL(string: "https://" + input)?.host,
              let suffix = host.lowercased().split(separator: ".").last, suffix.contains(where: \.isLetter)
        else { return false }
        switch suffix {
        case "test", "example", "internal", "local", "localhost": return false
        default: return !registrySuffixes.contains(String(suffix))
        }
    }

    /// The page a command bar "go to" row opens on Return. While the typed text is still what the
    /// row was made for, the row's own address. Text typed past it before the rows caught up (a comma
    /// after "example.com") opens only if it is an address itself; nil means search it (#512).
    public static func navigation(typed: String, rowURL: String?, rowIsForTyped: Bool, typedHosts: @autoclosure () -> Set<String> = []) -> String? {
        // A history row from Arc keeps its arc:// address: it opens the Chromium page too (#1768).
        if rowIsForTyped { return rowURL.map(ChromePageAddress.typed) ?? fromInput(typed) }
        return looksLikeURL(typed, typedHosts: typedHosts()) ? fromInput(typed) : nil
    }

    /// Arc's Edit Pinned URL dialog: the address a pinned tab or favorite gets from the typed text,
    /// or nil when it isn't one (a search, a script, a web address without a host).
    public static func pinnedDestination(_ s: String) -> String? {
        let input = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard looksLikeURL(input) else { return nil }
        let url = fromInput(input)
        guard let parsed = URL(string: url) else { return nil }
        if ["http", "https"].contains(parsed.scheme?.lowercased() ?? ""), parsed.host?.isEmpty != false { return nil }
        return url
    }
}
