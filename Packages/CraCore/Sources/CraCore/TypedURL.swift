import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What typed text means as an address: the command bar's rule for telling a URL from a search,
/// and the scheme it gets when it has none.
public enum TypedURL {

    public static func looksLikeURL(_ s: String, filePaths: Bool = true) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        if filePaths && isFilePath(t) { return true }
        if t.isEmpty || t.contains(" ") { return false }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil { return true }
        if isLocalhost(t) || isIPv6Address(t) || t.hasPrefix("about:") || t.hasPrefix("view-source:") || t.hasPrefix("data:") || t.hasPrefix("file:") { return true }
        if t.range(of: #"^(\d{1,3}\.){3}\d{1,3}(:\d+)?([/?#]\S*)?$"#, options: .regularExpression) != nil { return true }
        // host.tld[:port][/path]
        guard t.range(of: #"^[\w\-]+(\.[\w\-]+)+(:\d+)?([/?#]\S*)?$"#, options: .regularExpression) != nil else { return false }
        // A top-level domain is never all digits: "3.14" or "chapter-2.16" is a search, as in Chrome (#545).
        // IPv4 addresses matched above.
        let host = t.prefix { !"/:?#".contains($0) }
        let tld = host.split(separator: ".").last ?? ""
        return tld.contains { $0.isLetter }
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
        if isLocalhost(t) || isIPv6Address(t) || t.range(of: #"^(\d{1,3}\.){3}\d{1,3}(?:[:/?#]|$)"#, options: .regularExpression) != nil {
            return "http://" + t
        }
        // A dotted hostname followed by a port also matches the URL-scheme grammar.
        if t.range(of: #"^[\w-]+(\.[\w-]+)+:\d+(?:[/?#]|$)"#, options: .regularExpression) != nil { return "https://" + t }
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
    public static func navigation(typed: String, rowURL: String?, rowIsForTyped: Bool) -> String? {
        // A history row from Arc keeps its arc:// address: it opens the Chromium page too (#1768).
        if rowIsForTyped { return rowURL.map(ChromePageAddress.typed) ?? fromInput(typed) }
        return looksLikeURL(typed) ? fromInput(typed) : nil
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
