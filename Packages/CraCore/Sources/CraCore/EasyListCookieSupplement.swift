import Foundation

/// The catalog's EasyList Cookie List publishes some of its selectors in a second file.
/// Only this subscription and this filename opt in. No URL comes from a downloaded list.
public struct EasyListCookieSupplement {
    static let address = "https://secure.fanboy.co.nz/fanboy-cookiemonster.txt"
    private static let filename = "easylist_cookie_specific_uBO.txt"
    public let url: URL
    private let main: String
    private let directive: Range<String.Index>

    public init?(address: String, text: String) {
        guard address == Self.address, let parent = URL(string: address) else { return nil }
        let lines = FilterConditions.active(text.split(whereSeparator: \.isNewline)).lines
        guard let line = lines.first(where: { $0.trimmingCharacters(in: .whitespaces) == "!#include " + Self.filename }) else { return nil }
        url = parent.deletingLastPathComponent().appendingPathComponent(Self.filename)
        main = text
        directive = line.startIndex..<line.endIndex
    }

    /// A server error can also arrive as a successful response. Keep the previous copy if
    /// the companion supplies no usable page rules. Never follow another include.
    public func inserting(_ companion: String) -> String? {
        let extra = DesktopHidingRules.read(companion, address: Self.address, fetched: .distantPast)
        guard !extra.hidingRules.isEmpty else { return nil }
        return main.replacingCharacters(in: directive, with: companion)
    }
}
