import Foundation

/// An address typed in the command bar, or left there by ⌘L and edited: the pages it begins are listed, whether or not
/// it has its `https://` (#2927). Arc's ⌘L lists other pages under the address in its field too. It reads the page's
/// whole address, which a row's own text cuts at 67 characters (ChromePageAddress.commandBarPreview).
public struct TypedAddress: Sendable, Equatable {
    /// The typed text lowercased, without its scheme and `www.`.
    let rest: String
    private let bytes: [UInt8]
    private let ascii: Bool

    /// Nil for anything but an address: words, a host without a scheme or a slash (CommandBarScore matches those), or
    /// `https://` alone.
    public init?(_ typed: String) {
        let text = typed.lowercased()
        guard !text.contains(" ") else { return nil }
        let web = Self.prefixLength(text.utf8)
        guard web.scheme > 0 || text.contains("/"), web.scheme > 0 || !text.contains("://") else { return nil }
        let rest = String(decoding: text.utf8.dropFirst(web.all), as: UTF8.self)
        guard !rest.isEmpty else { return nil }
        self.rest = rest
        bytes = Array(rest.utf8)
        ascii = bytes.allSatisfy { $0 < 0x80 }
    }

    /// Whether `url` is a web page whose address starts with the typed one.
    public func begins(_ url: String) -> Bool {
        // Typed in Unicode, as Cra shows such a host: the page's address has it in Punycode.
        var address = ascii ? url : ChromePageAddress.display(url)
        return address.withUTF8 { page in
            let web = Self.prefixLength(page)
            guard web.scheme > 0, page.count - web.all >= bytes.count else { return false }
            for i in bytes.indices where Self.lower(page[web.all + i]) != bytes[i] { return false }
            return true
        }
    }

    /// Whether every page this begins was begun by `earlier` too, so the hits of the letters before can serve.
    func extends(_ earlier: TypedAddress) -> Bool { rest.hasPrefix(earlier.rest) }

    private static func lower(_ b: UInt8) -> UInt8 { b >= 0x41 && b <= 0x5A ? b | 0x20 : b }

    /// How many bytes `http://` or `https://` takes, and that with a `www.` after it (or alone).
    private static func prefixLength(_ s: some Collection<UInt8>) -> (scheme: Int, all: Int) {
        func starts(_ prefix: StaticString, _ s: some Collection<UInt8>) -> Bool {
            prefix.withUTF8Buffer { p in s.count >= p.count && zip(s, p).allSatisfy { lower($0) == $1 } }
        }
        let scheme = starts("https://", s) ? 8 : starts("http://", s) ? 7 : 0
        return (scheme, scheme + (starts("www.", s.dropFirst(scheme)) ? 4 : 0))
    }
}
